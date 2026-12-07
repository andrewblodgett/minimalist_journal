import json
from pathlib import Path

import pytest

from journal import crypto

VECTORS = json.loads((Path(__file__).parent / "data" / "xwing_noble_vectors.json").read_text())


@pytest.mark.parametrize("vector", VECTORS["vectors"])
def test_xwing_matches_independent_implementation(vector):
    """Vectors from @noble/post-quantum's X-Wing (see scripts/xwing_vectors.mjs)."""
    seed = bytes.fromhex(vector["seed"])
    assert crypto.public_key_from_seed(seed).hex() == vector["public_key"]
    shared = crypto.decapsulate(seed, bytes.fromhex(vector["ciphertext"]))
    assert shared.hex() == vector["shared_secret"]


def test_encapsulate_then_decapsulate_agree():
    seed = crypto.generate_seed()
    shared, ciphertext = crypto.encapsulate(crypto.public_key_from_seed(seed))
    assert len(ciphertext) == crypto.KEM_CIPHERTEXT_SIZE
    assert crypto.decapsulate(seed, ciphertext) == shared


def test_a_kept_private_key_decapsulates_like_the_seed():
    seed = crypto.generate_seed()
    key = crypto.PrivateKey.from_seed(seed)
    shared, ciphertext = crypto.encapsulate(key.public_key)
    assert key.decapsulate(ciphertext) == crypto.decapsulate(seed, ciphertext) == shared


def test_encapsulation_is_randomized():
    public_key = crypto.public_key_from_seed(crypto.generate_seed())
    assert crypto.encapsulate(public_key) != crypto.encapsulate(public_key)


def test_seal_round_trip():
    seed = crypto.generate_seed()
    sealed = crypto.seal(crypto.public_key_from_seed(seed), b"dear diary", b"ad")
    assert crypto.open_sealed(crypto.PrivateKey.from_seed(seed), sealed, b"ad") == b"dear diary"


def _flip(data: bytes, index: int) -> bytes:
    return data[:index] + bytes([data[index] ^ 1]) + data[index + 1 :]


@pytest.mark.parametrize("field", ["kem_ciphertext", "nonce", "ciphertext"])
@pytest.mark.parametrize("position", [0, -1])
def test_any_flipped_bit_is_rejected(field, position):
    seed = crypto.generate_seed()
    sealed = crypto.seal(crypto.public_key_from_seed(seed), b"dear diary", b"ad")
    original = getattr(sealed, field)
    flipped = _flip(original, position % len(original))
    tampered = crypto.Sealed(**{**sealed.__dict__, field: flipped})
    with pytest.raises(crypto.DecryptionError):
        crypto.open_sealed(crypto.PrivateKey.from_seed(seed), tampered, b"ad")


def test_wrong_associated_data_is_rejected():
    seed = crypto.generate_seed()
    sealed = crypto.seal(crypto.public_key_from_seed(seed), b"dear diary", b"entry-1")
    with pytest.raises(crypto.DecryptionError):
        crypto.open_sealed(crypto.PrivateKey.from_seed(seed), sealed, b"entry-2")


def test_wrong_seed_is_rejected():
    sealed = crypto.seal(crypto.public_key_from_seed(crypto.generate_seed()), b"x", b"ad")
    with pytest.raises(crypto.DecryptionError):
        crypto.open_sealed(crypto.PrivateKey.from_seed(crypto.generate_seed()), sealed, b"ad")


def test_passphrase_wrap_round_trip_and_wrong_passphrase():
    seed = crypto.generate_seed()
    params = crypto.KdfParams.fresh()
    wrapped = crypto.wrap_seed(seed, "correct horse battery staple", params)
    assert crypto.unwrap_seed(wrapped, "correct horse battery staple", params) == seed
    with pytest.raises(crypto.WrongPassphrase):
        crypto.unwrap_seed(wrapped, "correct horse battery stapler", params)


def test_passphrase_is_unicode_normalized():
    seed = crypto.generate_seed()
    params = crypto.KdfParams.fresh()
    composed, decomposed = "café au lait", "café au lait"
    wrapped = crypto.wrap_seed(seed, composed, params)
    assert crypto.unwrap_seed(wrapped, decomposed, params) == seed
