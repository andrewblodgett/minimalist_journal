"""All cryptography for the journal, in three layers.

1. **X-Wing** (draft-connolly-cfrg-xwing-kem): a hybrid key-encapsulation mechanism
   combining ML-KEM-768 (NIST FIPS 203, post-quantum) with X25519 (classical).
   The combined secret stays safe as long as either half is unbroken.
2. **Sealing** a message to a public key: X-Wing gives a fresh shared secret,
   HKDF-SHA256 turns it into a one-time key, ChaCha20-Poly1305 encrypts.
   Sealing needs only the public key, which is why the journal can write
   entries without being unlocked.
3. **Passphrase wrapping** of the vault's 32-byte private seed: Argon2id derives a
   key from the passphrase, ChaCha20-Poly1305 encrypts the seed.

Every primitive comes from the `cryptography` package; this module only wires them
together, following the X-Wing draft exactly.
"""

from __future__ import annotations

import base64
import hashlib
import os
import unicodedata
from dataclasses import dataclass

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric.mlkem import (
    MLKEM768PrivateKey,
    MLKEM768PublicKey,
)
from cryptography.hazmat.primitives.asymmetric.x25519 import (
    X25519PrivateKey,
    X25519PublicKey,
)
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives.kdf.argon2 import Argon2id
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

# --- Sizes (bytes) -----------------------------------------------------------------

SEED_SIZE = 32
MLKEM_PUBLIC_KEY_SIZE = 1184
MLKEM_CIPHERTEXT_SIZE = 1088
X25519_SIZE = 32
PUBLIC_KEY_SIZE = MLKEM_PUBLIC_KEY_SIZE + X25519_SIZE  # 1216
KEM_CIPHERTEXT_SIZE = MLKEM_CIPHERTEXT_SIZE + X25519_SIZE  # 1120
NONCE_SIZE = 12

# The X-Wing domain separator, the six ASCII characters \.//^\ (0x5c2e2f2f5e5c).
_XWING_LABEL = b"\\.//^\\"

# Context strings keep keys for different purposes independent of each other.
_ENTRY_KEY_INFO = b"minimalist-journal/entry-key/v2"
_SEED_WRAP_AD = b"minimalist-journal/vault-seed/v2"


class DecryptionError(Exception):
    """Ciphertext failed authentication: wrong key, or the data was altered."""


class WrongPassphrase(DecryptionError):
    """The passphrase does not unlock this vault."""


# --- Layer 1: X-Wing ---------------------------------------------------------------


@dataclass(frozen=True)
class PrivateKey:
    """Both halves of an X-Wing private key, derived from the 32-byte seed.

    Deriving them (X-Wing's GenerateKeyPairDerand) costs more than the rest of opening an
    entry put together, so an unlocked vault derives them once and keeps this object.
    """

    mlkem: MLKEM768PrivateKey
    x25519: X25519PrivateKey
    x25519_public: bytes
    public_key: bytes

    @classmethod
    def from_seed(cls, seed: bytes) -> PrivateKey:
        if len(seed) != SEED_SIZE:
            raise ValueError(f"seed must be {SEED_SIZE} bytes")
        expanded = hashlib.shake_256(seed).digest(96)
        mlkem = MLKEM768PrivateKey.from_seed_bytes(expanded[0:64])
        x25519 = X25519PrivateKey.from_private_bytes(expanded[64:96])
        x25519_public = x25519.public_key().public_bytes_raw()
        public_key = mlkem.public_key().public_bytes_raw() + x25519_public
        return cls(mlkem, x25519, x25519_public, public_key)

    def decapsulate(self, kem_ciphertext: bytes) -> bytes:
        """Recover the shared secret from a KEM ciphertext."""
        if len(kem_ciphertext) != KEM_CIPHERTEXT_SIZE:
            raise DecryptionError("KEM ciphertext has the wrong length")
        ct_mlkem = kem_ciphertext[:MLKEM_CIPHERTEXT_SIZE]
        ct_x25519 = kem_ciphertext[MLKEM_CIPHERTEXT_SIZE:]

        # ML-KEM decapsulation never fails outright: a bad ciphertext yields a
        # pseudorandom secret ("implicit rejection"), which the AEAD then rejects.
        ss_mlkem = self.mlkem.decapsulate(ct_mlkem)
        try:
            ss_x25519 = self.x25519.exchange(X25519PublicKey.from_public_bytes(ct_x25519))
        except ValueError as error:  # a low-order point gives an all-zero secret
            raise DecryptionError("invalid X25519 share") from error
        return _combine(ss_mlkem, ss_x25519, ct_x25519, self.x25519_public)


def _combine(ss_mlkem: bytes, ss_x25519: bytes, ct_x25519: bytes, pk_x25519: bytes) -> bytes:
    """The X-Wing combiner: hash both shared secrets with the X25519 transcript."""
    return hashlib.sha3_256(ss_mlkem + ss_x25519 + ct_x25519 + pk_x25519 + _XWING_LABEL).digest()


def generate_seed() -> bytes:
    """A fresh private seed. Everything secret about a vault is derived from it."""
    return os.urandom(SEED_SIZE)


def public_key_from_seed(seed: bytes) -> bytes:
    return PrivateKey.from_seed(seed).public_key


def encapsulate(public_key: bytes) -> tuple[bytes, bytes]:
    """Return (shared_secret, kem_ciphertext) for the holder of `public_key`."""
    if len(public_key) != PUBLIC_KEY_SIZE:
        raise ValueError(f"public key must be {PUBLIC_KEY_SIZE} bytes")
    pk_mlkem = public_key[:MLKEM_PUBLIC_KEY_SIZE]
    pk_x25519 = public_key[MLKEM_PUBLIC_KEY_SIZE:]

    ss_mlkem, ct_mlkem = MLKEM768PublicKey.from_public_bytes(pk_mlkem).encapsulate()

    ephemeral = X25519PrivateKey.generate()
    ct_x25519 = ephemeral.public_key().public_bytes_raw()
    ss_x25519 = ephemeral.exchange(X25519PublicKey.from_public_bytes(pk_x25519))

    shared_secret = _combine(ss_mlkem, ss_x25519, ct_x25519, pk_x25519)
    return shared_secret, ct_mlkem + ct_x25519


def decapsulate(seed: bytes, kem_ciphertext: bytes) -> bytes:
    """Recover the shared secret from a KEM ciphertext using the private seed."""
    return PrivateKey.from_seed(seed).decapsulate(kem_ciphertext)


# --- Layer 2: sealing messages -----------------------------------------------------


@dataclass(frozen=True)
class Sealed:
    """One encrypted message. `associated_data` is authenticated but not stored here."""

    kem_ciphertext: bytes
    nonce: bytes
    ciphertext: bytes


def _message_key(shared_secret: bytes) -> bytes:
    hkdf = HKDF(algorithm=hashes.SHA256(), length=32, salt=None, info=_ENTRY_KEY_INFO)
    return hkdf.derive(shared_secret)


def seal(public_key: bytes, plaintext: bytes, associated_data: bytes) -> Sealed:
    """Encrypt `plaintext` so that only the holder of the private seed can read it."""
    shared_secret, kem_ciphertext = encapsulate(public_key)
    nonce = os.urandom(NONCE_SIZE)
    ciphertext = ChaCha20Poly1305(_message_key(shared_secret)).encrypt(
        nonce, plaintext, associated_data
    )
    return Sealed(kem_ciphertext, nonce, ciphertext)


def open_sealed(key: PrivateKey, sealed: Sealed, associated_data: bytes) -> bytes:
    """Decrypt a sealed message; raises DecryptionError if anything was altered."""
    shared_secret = key.decapsulate(sealed.kem_ciphertext)
    try:
        return ChaCha20Poly1305(_message_key(shared_secret)).decrypt(
            sealed.nonce, sealed.ciphertext, associated_data
        )
    except InvalidTag as error:
        raise DecryptionError("entry failed authentication") from error


# --- Layer 3: passphrase wrapping --------------------------------------------------


@dataclass(frozen=True)
class KdfParams:
    """Argon2id parameters, stored beside the wrapped seed so they can be raised later."""

    salt: bytes
    memory_kib: int = 64 * 1024
    iterations: int = 3
    lanes: int = 4

    @classmethod
    def fresh(cls) -> KdfParams:
        return cls(salt=os.urandom(16))


def _normalize(passphrase: str) -> bytes:
    # NFC so the same passphrase typed on a phone keyboard and a desktop keyboard
    # produces the same bytes, even when accented letters are composed differently.
    return unicodedata.normalize("NFC", passphrase).encode("utf-8")


def derive_passphrase_key(passphrase: str, params: KdfParams) -> bytes:
    kdf = Argon2id(
        salt=params.salt,
        length=32,
        iterations=params.iterations,
        lanes=params.lanes,
        memory_cost=params.memory_kib,
    )
    return kdf.derive(_normalize(passphrase))


@dataclass(frozen=True)
class WrappedSeed:
    nonce: bytes
    ciphertext: bytes


def wrap_seed(seed: bytes, passphrase: str, params: KdfParams) -> WrappedSeed:
    key = derive_passphrase_key(passphrase, params)
    nonce = os.urandom(NONCE_SIZE)
    return WrappedSeed(nonce, ChaCha20Poly1305(key).encrypt(nonce, seed, _SEED_WRAP_AD))


def unwrap_seed(wrapped: WrappedSeed, passphrase: str, params: KdfParams) -> bytes:
    key = derive_passphrase_key(passphrase, params)
    try:
        return ChaCha20Poly1305(key).decrypt(wrapped.nonce, wrapped.ciphertext, _SEED_WRAP_AD)
    except InvalidTag as error:
        raise WrongPassphrase("that passphrase does not unlock this journal") from error


# --- Encoding helpers for JSON files -----------------------------------------------


def b64encode(data: bytes) -> str:
    return base64.b64encode(data).decode("ascii")


def b64decode(text: str) -> bytes:
    return base64.b64decode(text.encode("ascii"), validate=True)
