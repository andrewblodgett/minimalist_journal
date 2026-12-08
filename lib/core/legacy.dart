/// Reading journals written by the first version of this app.
///
/// Version 1 stored each entry as `entry_YYYY-MM-DD_HH-MM.json` holding
/// `{"salt": <hex>, "data": <Fernet token>}`, with the key derived by
/// PBKDF2-SHA256 (50,000 iterations) from the password. Earlier still, entries
/// were plaintext `.txt` files. Both hold text shaped like:
///
///     Date: 2025-11-16 14:05:33
///     Location: <address>
///
///     <body>
///
/// The address becomes the entry's `place`; there is no offline way to turn it
/// into coordinates, so these entries get no dot on the map.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' show Hmac, sha256;
import 'package:cryptography/cryptography.dart' show Mac, MacAlgorithm, SecretBox, SecretKeyData;
import 'package:cryptography/dart.dart' show DartAesCbc, DartHmac, DartPbkdf2;

import 'entry.dart';
import 'moment.dart';
import 'vault.dart';

const legacyIterations = 50000;
final _filenameDate = RegExp(r'entry_(\d{4}-\d{2}-\d{2})_(\d{2})-(\d{2})');

/// The old password does not open these files.
class WrongOldPassword implements Exception {
  const WrongOldPassword();
}

class LegacyEntry {
  const LegacyEntry(this.source, this.created, this.body, this.place);
  final String source;
  final Moment created;
  final String body;
  final String? place;

  String get fingerprint => legacyFingerprint(created, body);
}

/// Identifies the same entry found twice: a .txt original and its .json copy, or
/// an old entry that an earlier import already brought into the new journal.
String legacyFingerprint(Moment created, String body) {
  final w = created.wall;
  String two(int n) => n.toString().padLeft(2, '0');
  final minute = '${w.year}-${two(w.month)}-${two(w.day)} ${two(w.hour)}:${two(w.minute)}';
  return sha256.convert(utf8.encode('$minute\n${body.trim()}')).toString();
}

class LegacyScan {
  final entries = <LegacyEntry>[];

  /// Read fine, but the same as an entry above.
  final duplicates = <String>[];

  /// Unreadable files, left untouched.
  final failed = <String>[];

  List<String> get readableFiles => [for (final e in entries) e.source, ...duplicates];
}

/// Decrypt a Fernet token (AES-128-CBC, then HMAC-SHA256 over the rest).
Future<String> decryptLegacy(List<int> data, String password) async {
  final record = jsonDecode(utf8.decode(data)) as Map<String, Object?>;
  final salt = _hex(record['salt']! as String);
  final derived = await DartPbkdf2(
    macAlgorithm: DartHmac.sha256(),
    iterations: legacyIterations,
    bits: 256,
  ).deriveKeyFromPassword(password: password, nonce: salt);
  final key = await derived.extractBytes();
  final signingKey = key.sublist(0, 16), encryptionKey = key.sublist(16);

  final token = base64Url.decode(base64Url.normalize(record['data']! as String));
  if (token.length < 57 || token[0] != 0x80) throw const FormatException('not a Fernet token');
  final signed = token.sublist(0, token.length - 32);
  final mac = Hmac(sha256, signingKey).convert(signed).bytes;
  if (!_constantTimeEquals(mac, token.sublist(token.length - 32))) throw const WrongOldPassword();

  final clear = await const DartAesCbc.with128bits(macAlgorithm: MacAlgorithm.empty).decrypt(
    SecretBox(token.sublist(25, token.length - 32), nonce: token.sublist(9, 25), mac: Mac.empty),
    secretKey: SecretKeyData(encryptionKey),
  );
  return utf8.decode(clear);
}

List<int> _hex(String text) => [
  for (var i = 0; i < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16),
];

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

/// Naive times in the old files are local time, as the Python app read them.
Moment _localMoment(DateTime naive) => Moment(naive, naive.timeZoneOffset);

Moment? dateFromFilename(String name) {
  final match = _filenameDate.firstMatch(name);
  if (match == null) return null;
  return _localMoment(DateTime.parse('${match[1]}T${match[2]}:${match[3]}'));
}

/// Split the old "Date / Location" header from the body.
(Moment, String, String?) parseLegacyText(String text, Moment fallback) {
  final lines = text.split('\n');
  if (lines.length >= 3 && lines[0].startsWith('Date: ') && lines[1].startsWith('Location: ')) {
    Moment created;
    try {
      created = _localMoment(DateTime.parse(lines[0].substring(6).trim()));
    } on FormatException {
      created = fallback;
    }
    final place = lines[1].substring(10).trim();
    var body = lines.sublist(2).join('\n');
    if (body.startsWith('\n')) body = body.substring(1);
    return (created, body, place.isEmpty ? null : place);
  }
  return (fallback, text, null);
}

/// Whether any of [folders] holds encrypted (`.json`) old entries.
bool hasEncrypted(List<String> folders) => folders.any(
  (folder) =>
      Directory(folder).existsSync() &&
      Directory(folder).listSync().any((f) => f.path.endsWith('.json')),
);

/// Read every old entry in [folders]. Duplicates (same minute and text) appear once.
/// Throws [WrongOldPassword] when the password opens none of the encrypted files.
Future<LegacyScan> scanLegacy(List<String> folders, String? password) async {
  final files = [
    for (final folder in folders)
      if (Directory(folder).existsSync())
        ...(Directory(folder).listSync().whereType<File>().map((f) => f.path).toList()..sort())
            .where((path) => path.endsWith('.json') || path.endsWith('.txt')),
  ];
  final texts = await _readAll(files, password);
  final scan = LegacyScan();
  final seen = <String>{};
  var opened = 0;
  for (final path in files) {
    final text = texts[path];
    if (text == null) {
      scan.failed.add(path);
      continue;
    }
    if (path.endsWith('.json')) opened++;
    final name = path.substring(path.lastIndexOf('/') + 1);
    final fallback = dateFromFilename(name) ?? _localMoment(File(path).lastModifiedSync());
    final (created, body, place) = parseLegacyText(text, fallback);
    final entry = LegacyEntry(path, created, body, place);
    if (seen.add(entry.fingerprint)) {
      scan.entries.add(entry);
    } else {
      scan.duplicates.add(path);
    }
  }
  final encrypted = files.where((p) => p.endsWith('.json')).length;
  if (encrypted > 0 && opened == 0 && password != null) throw const WrongOldPassword();
  scan.entries.sort((a, b) => a.created.compareTo(b.created));
  return scan;
}

/// Each file's text, or no key for files that could not be read. PBKDF2 with
/// 50,000 rounds per file is slow in pure Dart, so files are spread over isolates.
Future<Map<String, String>> _readAll(List<String> files, String? password) async {
  final workers = math.max(1, math.min(Platform.numberOfProcessors, 8));
  final batches = List.generate(
    workers,
    (i) => [for (var j = i; j < files.length; j += workers) files[j]],
  );
  final results = await Future.wait([
    for (final batch in batches)
      if (batch.isNotEmpty) Isolate.run(() => _readBatch(batch, password)),
  ]);
  return {for (final result in results) ...result};
}

Future<Map<String, String>> _readBatch(List<String> paths, String? password) async {
  final texts = <String, String>{};
  for (final path in paths) {
    try {
      if (path.endsWith('.json')) {
        if (password == null) continue;
        texts[path] = await decryptLegacy(File(path).readAsBytesSync(), password);
      } else {
        texts[path] = File(path).readAsStringSync();
      }
    } catch (_) {
      continue; // wrong password, damaged file, not UTF-8: reported as failed
    }
  }
  return texts;
}

class ImportResult {
  const ImportResult({required this.imported, required this.alreadyThere});
  final int imported;
  final int alreadyThere;
}

/// Bring the scanned entries into [vault], skipping any already there. Every
/// imported entry is decrypted again and compared with the original before this
/// returns, so the originals can be deleted safely afterwards.
ImportResult importLegacy(UnlockedVault vault, List<Entry> current, LegacyScan scan) {
  final alreadyThere = {for (final e in current) legacyFingerprint(e.created, e.body)};
  final toImport = [
    for (final old in scan.entries)
      if (!alreadyThere.contains(old.fingerprint)) old,
  ];
  final mismatched = <String>[];
  for (final old in toImport) {
    final entry = Entry(
      id: Entry.create().id,
      created: old.created,
      modified: old.created,
      body: old.body,
      place: old.place,
    );
    vault.save(entry);
    final copy = vault.load(entry.id);
    if (copy.body != old.body || copy.created != old.created) mismatched.add(old.source);
  }
  if (mismatched.isNotEmpty) {
    throw StateError('These entries did not read back correctly: ${mismatched.join(', ')}');
  }
  return ImportResult(
    imported: toImport.length,
    alreadyThere: scan.entries.length - toImport.length,
  );
}

/// Where the first version of the app kept its entries, if they are still there.
List<String> findLegacyFolders(String home) => [
  for (final candidate in [
    '$home/minimalist_journal/saved_entries',
    '$home/minimalist_journal/test_entries',
    '$home/saved_entries',
  ])
    if (Directory(candidate).existsSync() &&
        Directory(candidate)
            .listSync()
            .any((f) => f.path.endsWith('.json') || f.path.endsWith('.txt')))
      candidate,
];
