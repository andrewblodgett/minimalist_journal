/// Syncing the journal folder with a private GitHub repository. Only ciphertext
/// leaves the device: entries and the tracker form are encrypted, and settings and
/// prompts are not secret.
///
/// How a sync works:
///
/// 1. Read the remote branch: its head commit and the git blob SHA of every file.
/// 2. Compute the same SHAs for the local files (`sha1("blob <size>\0" + bytes)`,
///    so no git binary is needed) and load the base: what both sides held after
///    the last sync.
/// 3. Decide each file with a three-way comparison ([planSync]): a side that
///    differs from the base has changed; if only one side changed, its version
///    wins; if both changed, nothing is thrown away.
/// 4. Send every remote change as ONE commit (a tree, a commit, then moving the
///    branch). Moving the branch fails if another device pushed in the meantime,
///    so a sync either lands completely or not at all; then it simply starts over.
/// 5. Write downloads locally and record the new base in `.sync_state.json`.
///
/// Being offline just means the next sync has more to do: there is no queue to lose.
///
/// File writes here are synchronous and run on the app's main isolate, like the
/// editor's saves, so a check-then-replace can never interleave with an autosave.
library;

import 'dart:io';

import 'files.dart';
import 'github.dart';
import 'sync_plan.dart';
import 'sync_state.dart';
import 'vault.dart';

/// Kept on this device only, never synced.
const localConflictSuffix = '.local-conflict';
const maxAttempts = 3;

class SyncReport {
  int uploaded = 0;
  final downloaded = <String>[];
  int deletedHere = 0;
  int deletedThere = 0;
  int keptBoth = 0;

  /// Local copies of settings, prompts or the form, set aside.
  final setAside = <String>[];

  bool get changedEntriesHere => downloaded.any(isEntryPath) || keptBoth > 0 || deletedHere > 0;

  bool get changedOtherFilesHere => downloaded.any((path) => !isEntryPath(path));

  String summary() {
    final parts = [
      if (uploaded + deletedThere > 0) 'sent ${uploaded + deletedThere}',
      if (downloaded.length + deletedHere > 0) 'received ${downloaded.length + deletedHere}',
      if (keptBoth > 0) '$keptBoth edited on two devices, both versions kept',
    ];
    return parts.isEmpty ? 'already up to date' : parts.join(', ');
  }
}

/// Bring [root] and the remote branch into step. Retries if another device
/// pushes at the same moment.
Future<SyncReport> syncVault(String root, GitHubRemote remote, {String device = 'desktop'}) async {
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      return await _syncOnce(root, remote, device);
    } on RemoteMoved {
      continue;
    }
  }
  throw const SyncError('Another device kept syncing at the same moment; try again shortly.');
}

Future<SyncReport> _syncOnce(String root, GitHubRemote remote, String device) async {
  final snapshot = await remote.snapshot();
  final state = loadState(root);
  final local = localFiles(root);
  await _refuseADifferentJournal(root, remote, local, snapshot);

  final plan = planSync(local, snapshot.files, state.files);
  final report = SyncReport();
  List<int> read(String path) => File('$root/$path').readAsBytesSync();

  // Remote side first, as one commit. Nothing local has changed if this fails.
  final changes = <String, List<int>?>{};
  for (final path in plan.upload) {
    changes[path] = read(path);
    report.uploaded++;
  }
  for (final path in plan.deleteRemote) {
    changes[path] = null;
    report.deletedThere++;
  }
  for (final path in plan.keepBoth) {
    changes[conflictPath(path, local[path]!)] = read(path);
    report.keptBoth++;
  }
  var head = snapshot.head;
  if (changes.isNotEmpty) head = await remote.commit(head, changes, 'Sync from $device');
  final agreed = <String, String?>{
    ...snapshot.files,
    for (final MapEntry(key: path, value: data) in changes.entries)
      path: data == null ? null : blobSha(data),
  };

  // Fetch everything to write here before touching any local file.
  final fetch = [...plan.download, ...plan.keepBoth, ...plan.keepRemote];
  final incoming = fetch.isEmpty
      ? <String, List<int>>{}
      : await remote.download(snapshot.head!, {
          for (final path in fetch) path: snapshot.files[path]!,
        });

  // Then the local side, with no await from here on: an autosave cannot land
  // between checking a file and replacing it.
  for (final path in plan.keepBoth) {
    writeAtomic('$root/${conflictPath(path, local[path]!)}', read(path));
    _writeIfUnchanged(root, path, local[path], incoming[path]!);
    report.downloaded.add(path);
  }
  for (final path in plan.keepRemote) {
    writeAtomic('$root/$path$localConflictSuffix', read(path));
    report.setAside.add('$path$localConflictSuffix');
    _writeIfUnchanged(root, path, local[path], incoming[path]!);
    report.downloaded.add(path);
  }
  for (final path in plan.download) {
    if (_writeIfUnchanged(root, path, local[path], incoming[path]!)) report.downloaded.add(path);
  }
  for (final path in plan.deleteLocal) {
    final target = File('$root/$path');
    if (target.existsSync() && blobSha(target.readAsBytesSync()) == local[path]) {
      target.deleteSync();
      report.deletedHere++;
    }
  }

  saveState(
    root,
    SyncState(
      commit: head,
      files: {for (final MapEntry(:key, :value) in agreed.entries) key: ?value},
    ),
  );
  return report;
}

/// Replace a local file only if it still holds what the plan saw. If it was
/// edited since, the edit is kept and the next sync sends it.
bool _writeIfUnchanged(String root, String path, String? expected, List<int> data) {
  final target = File('$root/$path');
  final current = target.existsSync() ? blobSha(target.readAsBytesSync()) : null;
  if (current != expected) return false;
  writeAtomic(target.path, data);
  return true;
}

/// Two journals must never be mixed in one repository: compare public keys.
Future<void> _refuseADifferentJournal(
  String root,
  GitHubRemote remote,
  Map<String, String> local,
  Snapshot snapshot,
) async {
  final theirs = snapshot.files[headerFile];
  if (!local.containsKey(headerFile) || theirs == null || local[headerFile] == theirs) return;
  final mine = VaultHeader.fromJson(File('$root/$headerFile').readAsBytesSync());
  final other = VaultHeader.fromJson(await remote.blob(theirs));
  if (!sameBytes(mine.publicKey, other.publicKey)) {
    throw SyncError(
      '${remote.repo} holds a different journal. Nothing was changed on either side.',
    );
  }
}
