import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/prompts.dart';
import 'package:journal/core/search.dart';
import 'package:journal/core/text.dart';

void main() {
  test('word count and tokenize', () {
    const text = "Don't panic — it's 3 o'clock, well-known fact.";
    expect(wordCount(text), 8);
    expect(tokenize(text), ["don't", 'panic', "it's", "o'clock", 'well-known', 'fact']);
    expect(tokenize('Curly ’quotes’ don’t matter'), ['curly', 'quotes', "don't", 'matter']);
    // Dart lowercases İ to a plain i (Python gave i + a combining dot).
    expect(tokenize('İstanbul’s café — naïve, ÉTÉ x2 _under_'), [
      "istanbul's", 'café', 'naïve', 'été', 'x', 'under', //
    ]);
  });

  test('the word scanners agree with their regular expressions', () {
    const samples = [
      "Don't panic — it's 3 o'clock, well-known fact.",
      'Curly ’quotes’ don’t matter, nor do -dashes- or trailing\' marks\'',
      'İstanbul’s café — naïve, ÉTÉ x2 _under_ Ⅻ² ÆØÅ',
      'Ελληνικά, русский, 日本語のテキスト, עברית, العربية',
      'emoji 🙂 between words, and 𝔉𝔯𝔞𝔨𝔱𝔲𝔯 outside the BMP',
      'tabs\tand\nnew lines\u00a0no-break\u2003em space\u3000ideographic',
      "a--b a'-b a' 'b -a- a-'b x'y-z",
      '',
      '   ',
    ];
    for (final text in samples) {
      final expected = [
        for (final match in wordPattern.allMatches(text.replaceAll(rightSingleQuote, "'")))
          match.group(0)!.toLowerCase(),
      ];
      expect(tokenize(text), expected, reason: text);
      final trimmed = text.trim();
      expect(wordCount(text), trimmed.isEmpty ? 0 : trimmed.split(RegExp(r'\s+')).length);
    }
  });

  test('preview takes the first non-blank line', () {
    expect(preview('\n\n  Hello there  \nsecond'), 'Hello there');
    expect(preview('x' * 200, limit: 10), '${'x' * 9}…');
  });

  test('search requires every term', () {
    final entries = [
      Entry.create(body: 'Eigenvalues are real'),
      Entry.create(body: 'Real coffee'),
      Entry.create(body: 'tea'),
    ];
    expect(search(entries, 'real').map((e) => e.body), ['Eigenvalues are real', 'Real coffee']);
    expect(search(entries, 'REAL coffee').map((e) => e.body), ['Real coffee']);
    expect(search(entries, '  '), entries);
  });

  test('quoted phrases, and an unbalanced quote', () {
    expect(parseQuery('"symmetric matrix" proof'), ['symmetric matrix', 'proof']);
    expect(parseQuery('"oops'), ['"oops']);
    expect(parseQuery("don't stop"), ["don't", 'stop']);
  });

  test('match spans merge overlaps', () {
    expect(matchSpans('banana', 'ban nan'), [(0, 5)]);
    expect(matchSpans('Real real', 'real'), [(0, 4), (5, 9)]);
  });

  test('snippets', () {
    final (first, firstSpans) = snippet('First line.\n\nSecond line.');
    expect((first, firstSpans.length), ('First line. Second line.', 0));
    expect(snippet('word ' * 100, limit: 22).$1, 'word word word word…');
    final body =
        '${List.filled(60, 'filler').join(' ')} the lighthouse keeper '
        '${List.filled(60, 'more').join(' ')}';
    final (text, spans) = snippet(body, query: 'lighthouse', limit: 80);
    expect(text, startsWith('…'));
    expect(text, endsWith('…'));
    expect(text.substring(spans.single.$1, spans.single.$2), 'lighthouse');
    final (rain, rainSpans) = snippet('Rain again. rain all day.', query: 'RAIN');
    expect([for (final (s, e) in rainSpans) rain.substring(s, e)], ['Rain', 'rain']);
  });

  test('the daily prompt is the same one the Python app chose', () {
    final prompts = loadPrompts(null, File('assets/prompts.txt').readAsStringSync());
    expect(prompts.length, greaterThanOrEqualTo(50));
    expect(
      promptFor(DateTime.utc(2026, 12, 6), prompts),
      'What is worrying you, and how likely is it really?',
    );
    expect(
      promptFor(DateTime.utc(2024, 2, 29), prompts),
      'Describe your walk, commute, or route today in detail.',
    );
    expect(
      promptFor(DateTime.utc(2030, 1, 1), prompts),
      'What is a small kindness you saw or did?',
    );
  });

  test('your own prompts file in the journal folder wins', () {
    final root = Directory.systemTemp.createTempSync('prompts-').path;
    File('$root/prompts.txt').writeAsStringSync('# mine\nOnly prompt\n');
    expect(loadPrompts(root, 'Bundled'), ['Only prompt']);
  });
}
