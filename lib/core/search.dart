/// Keyword search: every term must appear, case-insensitively. "Quoted phrases" stay whole.
library;

import 'entry.dart';
import 'text.dart';

/// Split a query into terms. Single or double quotes keep a phrase together; a
/// query with an unbalanced quote (often just an apostrophe, as in "don't") is
/// split on spaces instead.
List<String> parseQuery(String query) {
  final terms = <String>[];
  final current = StringBuffer();
  String? quote;
  for (final char in query.split('')) {
    if (quote != null) {
      if (char == quote) {
        quote = null;
      } else {
        current.write(char);
      }
    } else if (char == '"' || char == "'") {
      quote = char;
    } else if (char.trim().isEmpty) {
      if (current.isNotEmpty) terms.add(current.toString());
      current.clear();
    } else {
      current.write(char);
    }
  }
  if (quote != null) return query.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  if (current.isNotEmpty) terms.add(current.toString());
  return terms.map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
}

RegExp _pattern(String term) => RegExp(RegExp.escape(term), caseSensitive: false, unicode: true);

/// Entries containing every term, in the text or a later note, in their original order (newest first).
List<Entry> search(List<Entry> entries, String query) {
  final patterns = parseQuery(query).map(_pattern).toList();
  if (patterns.isEmpty) return entries;
  return [
    for (final entry in entries)
      if (patterns.every((pattern) => pattern.hasMatch(entry.allText))) entry,
  ];
}

/// A range of characters, [start, end).
typedef Span = (int, int);

/// Character ranges to highlight, merged where they overlap.
List<Span> matchSpans(String text, String query) {
  final spans = [
    for (final term in parseQuery(query))
      for (final match in _pattern(term).allMatches(text)) (match.start, match.end),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  final merged = <Span>[];
  for (final (start, end) in spans) {
    if (merged.isNotEmpty && start <= merged.last.$2) {
      final (lastStart, lastEnd) = merged.removeLast();
      merged.add((lastStart, end > lastEnd ? end : lastEnd));
    } else {
      merged.add((start, end));
    }
  }
  return merged;
}

const ellipsis = '…';

/// A one-paragraph preview of [text] for the entry list, and the ranges to highlight.
///
/// Line breaks become spaces. With no match (or no query) the preview is the
/// start of the entry; otherwise it starts a little before the first match, at a
/// word boundary, so the match is visible. Highlight ranges are relative to the
/// returned preview.
(String, List<Span>) snippet(String text, {String query = '', int limit = 200}) {
  final flat = flatten(text);
  final spans = query.isEmpty ? <Span>[] : matchSpans(flat, query);

  var start = 0;
  final leadIn = limit ~/ 4;
  if (spans.isNotEmpty && spans.first.$1 > leadIn) {
    start = flat.lastIndexOf(' ', spans.first.$1 - leadIn) + 1;
  }
  var end = flat.length;
  if (end - start > limit) {
    final cut = flat.lastIndexOf(' ', start + limit);
    end = cut > start ? cut : start + limit;
  }

  final prefix = start > 0 ? ellipsis : '';
  final suffix = end < flat.length ? ellipsis : '';
  final shift = prefix.length - start;
  final visible = [
    for (final (s, e) in spans)
      if (s < end && e > start) ((s > start ? s : start) + shift, (e < end ? e : end) + shift),
  ];
  return ('$prefix${flat.substring(start, end)}$suffix', visible);
}

/// A preview of [text] that starts at character [from], for an entry found by
/// meaning: it shows the passage that matched rather than the entry's start.
String snippetFrom(String text, int from, {int limit = 200}) {
  final (preview, _) = snippet(text.substring(from), limit: limit);
  return text.substring(0, from).trim().isEmpty ? preview : '$ellipsis$preview';
}
