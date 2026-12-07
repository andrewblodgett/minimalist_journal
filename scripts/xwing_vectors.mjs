// Generates X-Wing test vectors with @noble/post-quantum, an independent
// JavaScript implementation, so tests/test_crypto.py can check that our Python
// X-Wing (src/journal/crypto.py) agrees with it byte for byte.
//
// Run from a folder where `npm install @noble/post-quantum@0.5.2` has been done:
//   node xwing_vectors.mjs > tests/data/xwing_noble_vectors.json
//
// Reverse check: pass a JSON file of {seed, ciphertext} pairs produced by our
// Python code as the first argument, and this prints noble's shared secrets.

import { XWing } from '@noble/post-quantum/hybrid.js';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';

const hex = (bytes) => Buffer.from(bytes).toString('hex');
const unhex = (text) => new Uint8Array(Buffer.from(text, 'hex'));
const derive = (label, length) => {
  // Deterministic "randomness" so the vectors are reproducible.
  const out = Buffer.alloc(length);
  for (let i = 0; i * 32 < length; i++) {
    createHash('sha256').update(`${label}/${i}`).digest().copy(out, i * 32);
  }
  return new Uint8Array(out);
};

const input = process.argv[2];
if (input) {
  const pairs = JSON.parse(readFileSync(input, 'utf8'));
  const secrets = pairs.map(({ seed, ciphertext }) =>
    hex(XWing.decapsulate(unhex(ciphertext), unhex(seed))),
  );
  console.log(JSON.stringify(secrets, null, 2));
} else {
  const vectors = [];
  for (let i = 0; i < 3; i++) {
    const seed = derive(`journal-xwing-seed-${i}`, 32);
    const randomness = derive(`journal-xwing-eseed-${i}`, 64);
    const { publicKey } = XWing.keygen(seed);
    // Hex the key first: noble's encapsulate() zeroes the buffer it is given.
    const publicKeyHex = hex(publicKey);
    const { cipherText, sharedSecret } = XWing.encapsulate(publicKey, randomness);
    vectors.push({
      seed: hex(seed),
      public_key: publicKeyHex,
      ciphertext: hex(cipherText),
      shared_secret: hex(sharedSecret),
    });
  }
  console.log(JSON.stringify({ source: '@noble/post-quantum 0.5.2 XWing', vectors }, null, 2));
}
