/// Crash-safe file writing, git's name for a file's contents, and UUIDs.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Digest, sha1;

/// Write [data] to [path] so readers see either the old file or the new one, never half.
///
/// The bytes go to a temporary file in the same folder, are flushed to disk, and the
/// temporary file is then renamed over the target (a rename within one filesystem is
/// atomic). A crash at any point leaves the previous version intact. Because the
/// rename always creates a new inode, any rewrite is visible in the file's stat.
///
/// A [private] file is made readable by you alone (mode 600) before anything is
/// written to it: for files that hold a token.
void writeAtomic(String path, List<int> data, {bool private = false}) {
  final target = File(path);
  target.parent.createSync(recursive: true);
  final name = target.uri.pathSegments.last;
  final temp = File('${target.parent.path}/.$name.${_randomSuffix()}.tmp');
  try {
    final handle = temp.openSync(mode: FileMode.writeOnly);
    if (private) Process.runSync('chmod', ['600', temp.path]);
    try {
      handle.writeFromSync(data);
      handle.flushSync();
    } finally {
      handle.closeSync();
    }
    temp.renameSync(path);
  } catch (_) {
    if (temp.existsSync()) temp.deleteSync();
    rethrow;
  }
}

void writeAtomicString(String path, String text) => writeAtomic(path, utf8.encode(text));

String _randomSuffix() => Random().nextInt(1 << 32).toRadixString(36);

/// The SHA git (and so GitHub) gives a file with these bytes. Sync compares files by
/// it, and the editor uses it to notice that sync replaced the entry it has open.
String blobSha(List<int> data) {
  late Digest digest;
  final sink = sha1.startChunkedConversion(
    ChunkedConversionSink<Digest>.withCallback((digests) {
      digest = digests.single;
    }),
  );
  sink
    ..add(ascii.encode('blob ${data.length}\u0000'))
    ..add(data)
    ..close();
  return digest.toString();
}

/// The file name for a second version of the entry stored in [fileName], where
/// [sha] is the blob SHA of that version.
String conflictCopyName(String fileName, String sha) {
  final stem = fileName.endsWith('.json') ? fileName.substring(0, fileName.length - 5) : fileName;
  return '$stem.conflict-${sha.substring(0, 8)}.json';
}

bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A random (version 4) UUID.
String uuid4() {
  final random = Random.secure();
  final bytes = Uint8List.fromList(List.generate(16, (_) => random.nextInt(256)));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  return _formatUuid(bytes);
}

/// A name-based (version 5, SHA-1) UUID: the same namespace and name always give
/// the same id, which is what lets two devices agree on a converted conflict copy.
String uuid5(String namespace, String name) {
  final namespaceBytes = _parseUuid(namespace);
  final digest = sha1.convert([...namespaceBytes, ...utf8.encode(name)]).bytes;
  final bytes = Uint8List.fromList(digest.sublist(0, 16));
  bytes[6] = (bytes[6] & 0x0f) | 0x50;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  return _formatUuid(bytes);
}

Uint8List _parseUuid(String uuid) {
  final hex = uuid.replaceAll('-', '');
  return Uint8List.fromList([
    for (var i = 0; i < 32; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

String _formatUuid(Uint8List bytes) {
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}
