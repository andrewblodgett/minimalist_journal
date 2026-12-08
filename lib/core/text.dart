/// Small text utilities shared by the editor, search, and stats.
library;

/// The curly apostrophe phone keyboards insert.
const rightSingleQuote = '’';

/// A "word" for vocabulary purposes: letters, optionally joined by an apostrophe
/// (don't, o'clock) or hyphen (well-known). Digits and punctuation are ignored.
/// (Letter-like numerals such as Ⅻ and ² count as letters, as they did in Python.)
final _word = RegExp(r"[\p{L}\p{Nl}\p{No}]+(?:['’-][\p{L}\p{Nl}\p{No}]+)*", unicode: true);

final _whitespace = RegExp(r'\s+', unicode: true);

/// Words as a reader would count them: runs of non-space characters.
int wordCount(String text) {
  final trimmed = text.trim();
  return trimmed.isEmpty ? 0 : trimmed.split(_whitespace).length;
}

/// Lowercase words for search and vocabulary statistics.
List<String> tokenize(String text) => [
  for (final match in _word.allMatches(text.replaceAll(rightSingleQuote, "'")))
    match.group(0)!.toLowerCase(),
];

/// Collapse every run of whitespace (line breaks included) to one space.
String flatten(String text) => text.trim().split(_whitespace).join(' ');

/// The first non-blank line of an entry, trimmed to [limit] characters for lists.
String preview(String text, {int limit = 160}) {
  final firstLine = text
      .split('\n')
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => '');
  if (firstLine.length <= limit) return firstLine;
  return '${firstLine.substring(0, limit - 1).trimRight()}…';
}
