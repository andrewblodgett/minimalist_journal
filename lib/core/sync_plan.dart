/// What gets synced, and deciding what to do with each file. Pure, so it can be
/// tested exhaustively.
library;

import 'files.dart';
import 'forms.dart';
import 'prompts.dart';
import 'settings.dart';
import 'vault.dart';

const syncedFiles = [headerFile, settingsFile, promptsFile, formsFile];

/// Files the app writes and never deletes. One that is missing was lost rather
/// than deleted, so it is copied back. (`prompts.txt` is yours: deleting it is how
/// you go back to the prompts that come with the app.)
const essentialFiles = {headerFile, settingsFile, formsFile};

bool isEntryPath(String path) {
  final parts = path.split('/');
  return parts.length == 2 && parts[0] == entriesDir && parts[1].endsWith('.json');
}

bool isSyncedPath(String path) => syncedFiles.contains(path) || isEntryPath(path);

/// Where this device's version of an entry goes when both sides changed it.
/// The vault later re-saves it as a separate entry with its own id.
String conflictPath(String path, String localSha) {
  final slash = path.lastIndexOf('/');
  return '${path.substring(0, slash)}/${conflictCopyName(path.substring(slash + 1), localSha)}';
}

class SyncPlan {
  final upload = <String>[];
  final download = <String>[];
  final deleteRemote = <String>[];
  final deleteLocal = <String>[];

  /// Entries changed on both sides.
  final keepBoth = <String>[];

  /// Other files changed on both sides.
  final keepRemote = <String>[];
}

/// Decide every file from its SHA here (L), there (R), and at the last sync (B).
///
/// - L equals R: already in step.
/// - Only one side differs from B: that side's version (or deletion) wins.
/// - One of the [essentialFiles] is never deleted: the side that lost it gets it back.
/// - Both changed and one side deleted the file: the edit wins over the deletion.
/// - Both edited an entry: both versions are kept as separate entries.
/// - Both edited another file: GitHub's version wins, and this device's version
///   is set aside next to it with a `.local-conflict` suffix.
SyncPlan planSync(
  Map<String, String?> local,
  Map<String, String?> remote,
  Map<String, String?> base,
) {
  final plan = SyncPlan();
  final paths = {...local.keys, ...remote.keys, ...base.keys}.toList()..sort();
  for (final path in paths) {
    final mine = local[path], theirs = remote[path], before = base[path];
    if (mine == theirs) continue;
    if (essentialFiles.contains(path) && (mine == null || theirs == null)) {
      (mine == null ? plan.download : plan.upload).add(path);
    } else if (mine == before) {
      (theirs == null ? plan.deleteLocal : plan.download).add(path);
    } else if (theirs == before) {
      (mine == null ? plan.deleteRemote : plan.upload).add(path);
    } else if (mine == null) {
      plan.download.add(path);
    } else if (theirs == null) {
      plan.upload.add(path);
    } else if (isEntryPath(path)) {
      plan.keepBoth.add(path);
    } else {
      plan.keepRemote.add(path);
    }
  }
  return plan;
}
