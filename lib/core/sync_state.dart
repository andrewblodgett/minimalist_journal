/// What this device holds, and what it and GitHub both held after the last sync
/// (the base of sync's three-way comparison).
library;

import 'dart:convert';
import 'dart:io';

import 'files.dart';
import 'sync_plan.dart';
import 'vault.dart';

const stateFile = '.sync_state.json';

/// The blob SHA of every synced file in [root]. Safe to run in another isolate: a
/// file deleted in the meantime counts as not there.
Map<String, String> localFiles(String root) {
  final files = <String, String>{};
  for (final name in syncedFiles) {
    final file = File('$root/$name');
    if (_shaOf(file) case final sha?) files[name] = sha;
  }
  final entries = Directory('$root/$entriesDir');
  if (entries.existsSync()) {
    final paths = entries.listSync().whereType<File>().map((f) => f.path).toList()..sort();
    for (final path in paths.where((p) => p.endsWith('.json'))) {
      final name = path.substring(path.lastIndexOf('/') + 1);
      if (_shaOf(File(path)) case final sha?) files['$entriesDir/$name'] = sha;
    }
  }
  return files;
}

String? _shaOf(File file) {
  try {
    return blobSha(file.readAsBytesSync());
  } on PathNotFoundException {
    return null;
  }
}

class SyncState {
  const SyncState({this.remote, this.commit, this.files = const {}});

  /// The repository and branch these files were agreed with ([GitHubRemote.name]).
  /// Null in a file written before this was recorded.
  final String? remote;
  final String? commit;
  final Map<String, String> files;
}

/// The base for a sync with [remote]. What was agreed with another repository or
/// branch says nothing about this one: read as a base, it would make every file
/// this one lacks look deleted.
SyncState loadState(String root, String remote) {
  const none = SyncState();
  try {
    final record = jsonDecode(File('$root/$stateFile').readAsStringSync());
    if (record is! Map<String, Object?>) return none;
    final agreedWith = record['remote'] as String?;
    if (agreedWith != null && agreedWith != remote) return none;
    final files = record['files'];
    return SyncState(
      remote: agreedWith,
      commit: record['commit'] as String?,
      files: files is Map ? files.cast<String, String>() : const {},
    );
  } on FileSystemException {
    return none;
  } on FormatException {
    return none;
  }
}

void saveState(String root, SyncState state) => writeAtomicString(
  '$root/$stateFile',
  const JsonEncoder.withIndent(' ')
      .convert({'remote': state.remote, 'commit': state.commit, 'files': state.files}),
);
