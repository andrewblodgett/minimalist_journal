/// Getting your journal out as readable Markdown.
///
/// The export is plaintext by design: it is for reading elsewhere or archiving
/// somewhere you trust. (The GitHub repo, still encrypted, is the backup.)
library;

import 'dart:convert';
import 'dart:io';

import 'dates.dart';
import 'entry.dart';

/// 2026-12-06-2114-3f2a9c1e.md: sorts by date, and the id part keeps names unique.
String markdownName(Entry entry) {
  final wall = entry.created.wall;
  final time = '${wall.hour.toString().padLeft(2, '0')}${wall.minute.toString().padLeft(2, '0')}';
  return '${isoDay(wall)}-$time-${entry.id.substring(0, 8)}.md';
}

String toMarkdown(Entry entry, {Map<String, String> trackerLabels = const {}}) {
  final front = [
    '---',
    'created: ${entry.created.toIso()}',
    'modified: ${entry.modified.toIso()}',
    'words: ${entry.words}',
    if (entry.prompt != null && entry.prompt!.isNotEmpty) 'prompt: ${jsonEncode(entry.prompt)}',
    if (entry.location case final location?) ...[
      'latitude: ${location.lat}',
      'longitude: ${location.lon}',
    ],
    if (entry.place != null) 'place: ${jsonEncode(entry.place)}',
    for (final MapEntry(:key, :value) in entry.trackers.entries)
      '${jsonEncode(trackerLabels[key] ?? key)}: ${jsonEncode(value)}',
    '---',
  ];
  final notes = [
    for (final note in entry.laterNotes)
      '\n## Later, ${fullDate(note.at.wall)}\n\n${note.text.trimRight()}\n',
  ];
  return '${front.join('\n')}\n\n${entry.body.trimRight()}\n${notes.join()}';
}

/// Write every entry into [folder], oldest first. Returns the files written.
List<String> exportMarkdown(
  List<Entry> entries,
  String folder, {
  Map<String, String> trackerLabels = const {},
}) {
  Directory(folder).createSync(recursive: true);
  return [
    for (final entry in [...entries]..sort((a, b) => a.created.compareTo(b.created)))
      (File(
        '$folder/${markdownName(entry)}',
      )..writeAsStringSync(toMarkdown(entry, trackerLabels: trackerLabels))).path,
  ];
}
