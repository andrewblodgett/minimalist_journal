/// What this device holds, and what it and GitHub both held after the last sync
/// (the base of sync's three-way comparison).
library;

import 'dart:convert';
import 'dart:io';

import 'files.dart';
import 'sync_plan.dart';
import 'vault.dart';

const stateFile = '.sync_state.json';

Map<String, String> localFiles(String root) {
  final files = <String, String>{};
  for (final name in syncedFiles) {
    final file = File('$root/$name');
    if (file.existsSync()) files[name] = blobSha(file.readAsBytesSync());
  }
  final entries = Directory('$root/$entriesDir');
  if (entries.existsSync()) {
    final paths = entries.listSync().whereType<File>().map((f) => f.path).toList()..sort();
    for (final path in paths.where((p) => p.endsWith('.json'))) {
      files['$entriesDir/${path.substring(path.lastIndexOf('/') + 1)}'] = blobSha(
        File(path).readAsBytesSync(),
      );
    }
  }
  return files;
}

class SyncState {
  const SyncState({this.commit, this.files = const {}});
  final String? commit;
  final Map<String, String> files;
}

SyncState loadState(String root) {
  try {
    final record = jsonDecode(File('$root/$stateFile').readAsStringSync()) as Map<String, Object?>;
    final files = record['files'];
    return SyncState(
      commit: record['commit'] as String?,
      files: files is Map ? files.cast<String, String>() : const {},
    );
  } on FileSystemException {
    return const SyncState();
  } on FormatException {
    return const SyncState();
  }
}

void saveState(String root, SyncState state) => writeAtomicString(
  '$root/$stateFile',
  const JsonEncoder.withIndent(' ').convert({'commit': state.commit, 'files': state.files}),
);
