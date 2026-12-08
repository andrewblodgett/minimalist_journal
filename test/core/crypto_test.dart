import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/crypto.dart' as crypto;

Uint8List _hex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16),
]);

String _toHex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List _flip(Uint8List data, int index) => Uint8List.fromList(data)..[index] ^= 1;

void main() {
  final vectors =
      (jsonDecode(File('test/data/xwing_noble_vectors.json').readAsStringSync())
              as Map<String, dynamic>)['vectors']
          as List<dynamic>;

  test('X-Wing matches an independent implementation (@noble/post-quantum)', () {
    for (final vector in vectors.cast<Map<String, dynamic>>()) {
      final seed = _hex(vector['seed'] as String);
      expect(_toHex(crypto.publicKeyFromSeed(seed)), vector['public_key']);
      final shared = crypto.decapsulate(seed, _hex(vector['ciphertext'] as String));
      expect(_toHex(shared), vector['shared_secret']);
    }
  });

  test('encapsulate then decapsulate agree, and encapsulation is randomized', () {
    final key = crypto.PrivateKey.fromSeed(crypto.generateSeed());
    final (shared, ciphertext) = crypto.encapsulate(key.publicKey);
    expect(ciphertext.length, crypto.kemCiphertextSize);
    expect(key.decapsulate(ciphertext), shared);
    final (again, _) = crypto.encapsulate(key.publicKey);
    expect(again, isNot(shared));
  });

  test('seal round trip', () {
    final key = crypto.PrivateKey.fromSeed(crypto.generateSeed());
    final sealed = crypto.seal(key.publicKey, utf8.encode('dear diary'), utf8.encode('ad'));
    expect(utf8.decode(crypto.openSealed(key, sealed, utf8.encode('ad'))), 'dear diary');
  });

  test('any flipped bit is rejected', () {
    final key = crypto.PrivateKey.fromSeed(crypto.generateSeed());
    final sealed = crypto.seal(key.publicKey, utf8.encode('dear diary'), utf8.encode('ad'));
    final ad = utf8.encode('ad');
    for (final position in [0, -1]) {
      int at(Uint8List data) => position % data.length;
      final variants = [
        crypto.Sealed(
          _flip(sealed.kemCiphertext, at(sealed.kemCiphertext)),
          sealed.nonce,
          sealed.ciphertext,
        ),
        crypto.Sealed(
          sealed.kemCiphertext,
          _flip(sealed.nonce, at(sealed.nonce)),
          sealed.ciphertext,
        ),
        crypto.Sealed(
          sealed.kemCiphertext,
          sealed.nonce,
          _flip(sealed.ciphertext, at(sealed.ciphertext)),
        ),
      ];
      for (final tampered in variants) {
        expect(() => crypto.openSealed(key, tampered, ad), throwsA(isA<crypto.DecryptionError>()));
      }
    }
  });

  test('wrong associated data or wrong key is rejected', () {
    final key = crypto.PrivateKey.fromSeed(crypto.generateSeed());
    final sealed = crypto.seal(key.publicKey, utf8.encode('x'), utf8.encode('entry-1'));
    expect(
      () => crypto.openSealed(key, sealed, utf8.encode('entry-2')),
      throwsA(isA<crypto.DecryptionError>()),
    );
    final other = crypto.PrivateKey.fromSeed(crypto.generateSeed());
    expect(
      () => crypto.openSealed(other, sealed, utf8.encode('entry-1')),
      throwsA(isA<crypto.DecryptionError>()),
    );
  });

  test('passphrase wrap round trip and wrong passphrase', () async {
    final seed = crypto.generateSeed();
    // Small Argon2id parameters keep the test quick; the format is the same.
    final params = crypto.KdfParams(
      salt: crypto.randomBytes(16),
      memoryKib: 256,
      iterations: 1,
      lanes: 1,
    );
    final wrapped = await crypto.wrapSeed(seed, 'correct horse battery staple', params);
    expect(await crypto.unwrapSeed(wrapped, 'correct horse battery staple', params), seed);
    await expectLater(
      crypto.unwrapSeed(wrapped, 'correct horse battery stapler', params),
      throwsA(isA<crypto.WrongPassphrase>()),
    );
  });
}
