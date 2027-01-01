/// The trash: where a deleted entry waits for [keptInTrash] before it is gone.
///
/// Both an entry you delete and one that sync says was deleted on another device
/// come here, so neither a slip nor a stolen sync token can destroy one at once.
/// Files keep their names and stay encrypted. The folder is this device's own:
/// it is never synced.
library;

import 'dart:io';

import 'files.dart';

const trashDir = 'trash';
const keptInTrash = Duration(days: 30);

/// Move the file at [path] in the journal folder [root] to its trash. A file's
/// modification time there is when it was deleted.
void moveToTrash(String root, String path, {DateTime? now}) {
  final file = File('$root/$path');
  final name = path.substring(path.lastIndexOf('/') + 1);
  Directory('$root/$trashDir').createSync(recursive: true);
  file.setLastModifiedSync(now ?? DateTime.now());
  file.renameSync('$root/$trashDir/${_unusedName(root, name, file)}');
}

/// [name], or [name] with part of the file's SHA where the trash already holds
/// another version under that name.
String _unusedName(String root, String name, File file) {
  if (!File('$root/$trashDir/$name').existsSync()) return name;
  return conflictCopyName(name, blobSha(file.readAsBytesSync()));
}

List<File> trashedFiles(String root) {
  final folder = Directory('$root/$trashDir');
  return folder.existsSync() ? folder.listSync().whereType<File>().toList() : const [];
}

/// Delete what has been in the trash for longer than [keptInTrash].
void emptyOldTrash(String root, {DateTime? now}) {
  final cutoff = (now ?? DateTime.now()).subtract(keptInTrash);
  for (final file in trashedFiles(root)) {
    if (file.lastModifiedSync().isBefore(cutoff)) file.deleteSync();
  }
}
