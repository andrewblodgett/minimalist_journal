/// All cryptography for the journal, in three layers.
///
/// 1. **X-Wing** (draft-connolly-cfrg-xwing-kem): a hybrid key-encapsulation
///    mechanism combining ML-KEM-768 (NIST FIPS 203, post-quantum) with X25519
///    (classical). The combined secret stays safe as long as either half is
///    unbroken.
/// 2. **Sealing** a message to a public key: X-Wing gives a fresh shared
///    secret, HKDF-SHA256 turns it into a one-time key, ChaCha20-Poly1305
///    encrypts. Sealing needs only the public key, which is why the journal can
///    write entries (and the phone can capture them) without being unlocked.
/// 3. **Passphrase wrapping** of the vault's 32-byte private seed: Argon2id
///    derives a key from the passphrase, ChaCha20-Poly1305 encrypts the seed.
///
/// ML-KEM, SHA3 and SHAKE come from `pqcrypto`; X25519, ChaCha20-Poly1305 and
/// Argon2id from `cryptography`. This file only wires them together, following
/// the X-Wing draft exactly, and is byte-compatible with the first (Python)
/// version of this app.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart'
    show
        SecretKeyData,
        SecretBox,
        Mac,
        SecretBoxAuthenticationError,
        SimplePublicKey,
        SimpleKeyPairData,
        KeyPairType,
        SecretKey;
import 'package:cryptography/dart.dart' show DartChacha20, DartX25519, DartArgon2id;
import 'package:pqcrypto/pqcrypto.dart' show KyberKem, KyberLevel, hmacSha256, sha3256, shake256;

// --- Sizes (bytes) ------------------------------------------------------------

const seedSize = 32;
const mlkemPublicKeySize = 1184;
const mlkemCiphertextSize = 1088;
const x25519Size = 32;
const publicKeySize = mlkemPublicKeySize + x25519Size; // 1216
const kemCiphertextSize = mlkemCiphertextSize + x25519Size; // 1120
const nonceSize = 12;
const _macSize = 16;

/// The X-Wing domain separator, the six ASCII characters \.//^\ (0x5c2e2f2f5e5c).
final _xwingLabel = Uint8List.fromList(r'\.//^\'.codeUnits);

// Context strings keep keys for different purposes independent of each other.
final _entryKeyInfo = utf8.encode('minimalist-journal/entry-key/v2');
final _seedWrapAd = utf8.encode('minimalist-journal/vault-seed/v2');

final _mlkem = KyberKem(KyberLevel.kem768);
const _x25519 = DartX25519();
const _aead = DartChacha20.poly1305Aead();
final _random = Random.secure();

/// Ciphertext failed authentication: wrong key, or the data was altered.
class DecryptionError implements Exception {
  const DecryptionError(this.message);
  final String message;
  @override
  String toString() => 'DecryptionError: $message';
}

/// The passphrase does not unlock this vault.
class WrongPassphrase extends DecryptionError {
  const WrongPassphrase() : super('that passphrase does not unlock this journal');
}

Uint8List randomBytes(int length) =>
    Uint8List.fromList(List<int>.generate(length, (_) => _random.nextInt(256)));

Uint8List _concat(List<List<int>> parts) {
  final out = BytesBuilder(copy: false);
  for (final part in parts) {
    out.add(part);
  }
  return out.takeBytes();
}

// --- Layer 1: X-Wing ----------------------------------------------------------

/// Both halves of an X-Wing private key, derived from the 32-byte seed.
///
/// Deriving them (X-Wing's GenerateKeyPairDerand) costs more than the rest of
/// opening an entry put together, so an unlocked vault derives them once and
/// keeps this object.
class PrivateKey {
  PrivateKey._(this._mlkemSecret, this._x25519Secret, this.x25519Public, this.publicKey);

  factory PrivateKey.fromSeed(List<int> seed) {
    if (seed.length != seedSize) {
      throw ArgumentError('seed must be $seedSize bytes');
    }
    final expanded = shake256(Uint8List.fromList(seed), 96);
    // ML-KEM's key generation takes d‖z (64 bytes); X25519 takes the last 32.
    final (mlkemPublic, mlkemSecret) = _mlkem.generateKeyPair(expanded.sublist(0, 64));
    final x25519Secret = expanded.sublist(64, 96);
    final x25519Public = _x25519Exchange(x25519Secret, _basePoint);
    return PrivateKey._(
      mlkemSecret,
      x25519Secret,
      x25519Public,
      _concat([mlkemPublic, x25519Public]),
    );
  }

  final Uint8List _mlkemSecret;
  final Uint8List _x25519Secret;
  final Uint8List x25519Public;
  final Uint8List publicKey;

  /// Recover the shared secret from a KEM ciphertext.
  Uint8List decapsulate(List<int> kemCiphertext) {
    if (kemCiphertext.length != kemCiphertextSize) {
      throw const DecryptionError('KEM ciphertext has the wrong length');
    }
    final ciphertext = Uint8List.fromList(kemCiphertext);
    final ctMlkem = ciphertext.sublist(0, mlkemCiphertextSize);
    final ctX25519 = ciphertext.sublist(mlkemCiphertextSize);

    // ML-KEM decapsulation never fails outright: a bad ciphertext yields a
    // pseudorandom secret ("implicit rejection"), which the AEAD then rejects.
    final ssMlkem = _mlkem.decapsulate(_mlkemSecret, ctMlkem);
    final ssX25519 = _x25519Exchange(_x25519Secret, ctX25519);
    return _combine(ssMlkem, ssX25519, ctX25519, x25519Public);
  }
}

/// The X25519 generator, u = 9: exchanging with it gives a public key.
final _basePoint = Uint8List(32)..[0] = 9;

Uint8List _x25519Exchange(List<int> privateKey, List<int> publicKey) {
  final secret = _x25519.sharedSecretSync(
    keyPairData: SimpleKeyPairData(
      privateKey,
      publicKey: SimplePublicKey(_basePoint, type: KeyPairType.x25519),
      type: KeyPairType.x25519,
    ),
    remotePublicKey: SimplePublicKey(publicKey, type: KeyPairType.x25519),
  );
  final bytes = Uint8List.fromList((secret as SecretKeyData).bytes);
  // A low-order point gives an all-zero secret; X-Wing requires rejecting it.
  if (bytes.every((byte) => byte == 0)) {
    throw const DecryptionError('invalid X25519 share');
  }
  return bytes;
}

/// The X-Wing combiner: hash both shared secrets with the X25519 transcript.
Uint8List _combine(List<int> ssMlkem, List<int> ssX25519, List<int> ctX25519, List<int> pkX25519) =>
    sha3256(_concat([ssMlkem, ssX25519, ctX25519, pkX25519, _xwingLabel]));

/// A fresh private seed. Everything secret about a vault is derived from it.
Uint8List generateSeed() => randomBytes(seedSize);

Uint8List publicKeyFromSeed(List<int> seed) => PrivateKey.fromSeed(seed).publicKey;

/// Return (sharedSecret, kemCiphertext) for the holder of [publicKey].
(Uint8List, Uint8List) encapsulate(List<int> publicKey) {
  if (publicKey.length != publicKeySize) {
    throw ArgumentError('public key must be $publicKeySize bytes');
  }
  final key = Uint8List.fromList(publicKey);
  final pkMlkem = key.sublist(0, mlkemPublicKeySize);
  final pkX25519 = key.sublist(mlkemPublicKeySize);

  final (ctMlkem, ssMlkem) = _mlkem.encapsulate(pkMlkem);

  final ephemeral = randomBytes(x25519Size);
  final ctX25519 = _x25519Exchange(ephemeral, _basePoint);
  final ssX25519 = _x25519Exchange(ephemeral, pkX25519);

  final sharedSecret = _combine(ssMlkem, ssX25519, ctX25519, pkX25519);
  return (sharedSecret, _concat([ctMlkem, ctX25519]));
}

/// Recover the shared secret from a KEM ciphertext using the private seed.
Uint8List decapsulate(List<int> seed, List<int> kemCiphertext) =>
    PrivateKey.fromSeed(seed).decapsulate(kemCiphertext);

// --- Layer 2: sealing messages ------------------------------------------------

/// One encrypted message. Its associated data is authenticated but not stored here.
class Sealed {
  const Sealed(this.kemCiphertext, this.nonce, this.ciphertext);
  final Uint8List kemCiphertext;
  final Uint8List nonce;

  /// The encrypted message followed by its 16-byte Poly1305 tag, the layout
  /// Python's `ChaCha20Poly1305` uses.
  final Uint8List ciphertext;
}

/// HKDF-SHA256 (RFC 5869) with an empty salt, for one 32-byte output block.
Uint8List hkdfSha256(List<int> inputKey, List<int> info) {
  final pseudorandomKey = hmacSha256(Uint8List(32), Uint8List.fromList(inputKey));
  return hmacSha256(
    pseudorandomKey,
    _concat([
      info,
      [1],
    ]),
  );
}

Uint8List aeadEncrypt(
  List<int> key,
  List<int> nonce,
  List<int> plaintext,
  List<int> associatedData,
) {
  final box = _aead.encryptSync(
    plaintext,
    secretKey: SecretKeyData(key),
    nonce: nonce,
    aad: associatedData,
  );
  return _concat([box.cipherText, box.mac.bytes]);
}

Uint8List aeadDecrypt(
  List<int> key,
  List<int> nonce,
  List<int> ciphertext,
  List<int> associatedData,
) {
  if (ciphertext.length < _macSize) {
    throw const DecryptionError('ciphertext is too short');
  }
  final split = ciphertext.length - _macSize;
  try {
    return Uint8List.fromList(
      _aead.decryptSync(
        SecretBox(ciphertext.sublist(0, split), nonce: nonce, mac: Mac(ciphertext.sublist(split))),
        secretKey: SecretKeyData(key),
        aad: associatedData,
      ),
    );
  } on SecretBoxAuthenticationError {
    throw const DecryptionError('message failed authentication');
  }
}

/// Encrypt [plaintext] so that only the holder of the private seed can read it.
Sealed seal(List<int> publicKey, List<int> plaintext, List<int> associatedData) {
  final (sharedSecret, kemCiphertext) = encapsulate(publicKey);
  final nonce = randomBytes(nonceSize);
  final key = hkdfSha256(sharedSecret, _entryKeyInfo);
  return Sealed(kemCiphertext, nonce, aeadEncrypt(key, nonce, plaintext, associatedData));
}

/// Decrypt a sealed message; throws [DecryptionError] if anything was altered.
Uint8List openSealed(PrivateKey key, Sealed sealed, List<int> associatedData) {
  final sharedSecret = key.decapsulate(sealed.kemCiphertext);
  final messageKey = hkdfSha256(sharedSecret, _entryKeyInfo);
  return aeadDecrypt(messageKey, sealed.nonce, sealed.ciphertext, associatedData);
}

// --- Layer 3: passphrase wrapping ---------------------------------------------

/// Argon2id parameters, stored beside the wrapped seed so they can be raised later.
class KdfParams {
  const KdfParams({
    required this.salt,
    this.memoryKib = 64 * 1024,
    this.iterations = 3,
    this.lanes = 4,
  });

  factory KdfParams.fresh() => KdfParams(salt: randomBytes(16));

  final Uint8List salt;
  final int memoryKib;
  final int iterations;
  final int lanes;
}

/// Passphrases are used as typed. (The Python app normalized them to Unicode
/// NFC; Linux and Android keyboards already produce NFC text, so the bytes agree.)
Future<Uint8List> derivePassphraseKey(String passphrase, KdfParams params) async {
  final argon2 = DartArgon2id(
    parallelism: params.lanes,
    memory: params.memoryKib,
    iterations: params.iterations,
    hashLength: 32,
  );
  final key = await argon2.deriveKey(
    secretKey: SecretKey(utf8.encode(passphrase)),
    nonce: params.salt,
  );
  return Uint8List.fromList(await key.extractBytes());
}

class WrappedSeed {
  const WrappedSeed(this.nonce, this.ciphertext);
  final Uint8List nonce;
  final Uint8List ciphertext;
}

Future<WrappedSeed> wrapSeed(List<int> seed, String passphrase, KdfParams params) async {
  final key = await derivePassphraseKey(passphrase, params);
  final nonce = randomBytes(nonceSize);
  return WrappedSeed(nonce, aeadEncrypt(key, nonce, seed, _seedWrapAd));
}

Future<Uint8List> unwrapSeed(WrappedSeed wrapped, String passphrase, KdfParams params) async {
  final key = await derivePassphraseKey(passphrase, params);
  try {
    return aeadDecrypt(key, wrapped.nonce, wrapped.ciphertext, _seedWrapAd);
  } on DecryptionError {
    throw const WrongPassphrase();
  }
}

// --- Encoding helpers for JSON files ------------------------------------------

String b64encode(List<int> data) => base64.encode(data);

Uint8List b64decode(String text) => base64.decode(text);
