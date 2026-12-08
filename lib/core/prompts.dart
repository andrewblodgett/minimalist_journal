/// The daily writing prompt.
///
/// The prompt for a given day is chosen by hashing the date, so every device shows
/// the same prompt all day without having to talk to each other. To use your own
/// prompts, put a `prompts.txt` (one per line, `#` for comments) in the journal
/// folder; it syncs.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;

const promptsFile = 'prompts.txt';

List<String> parsePrompts(String text) => [
  for (final line in const LineSplitter().convert(text))
    if (line.trim().isNotEmpty && !line.trim().startsWith('#')) line.trim(),
];

/// Your own prompts from the journal folder if there are any, else [bundled].
List<String> loadPrompts(String? vaultRoot, String bundled) {
  if (vaultRoot != null) {
    final custom = File('$vaultRoot/$promptsFile');
    if (custom.existsSync()) {
      final prompts = parsePrompts(custom.readAsStringSync());
      if (prompts.isNotEmpty) return prompts;
    }
  }
  return parsePrompts(bundled);
}

/// The prompt for a calendar day (year, month, day as on the wall clock).
String promptFor(DateTime day, List<String> prompts) {
  String two(int n) => n.toString().padLeft(2, '0');
  final iso = '${day.year.toString().padLeft(4, '0')}-${two(day.month)}-${two(day.day)}';
  final digest = sha256.convert(utf8.encode(iso)).bytes;
  // The first 8 bytes as a big-endian unsigned integer, modulo the count. Dart's
  // int is signed 64-bit, so reduce byte by byte to stay exact.
  var remainder = 0;
  for (final byte in digest.take(8)) {
    remainder = (remainder * 256 + byte) % prompts.length;
  }
  return prompts[remainder];
}
