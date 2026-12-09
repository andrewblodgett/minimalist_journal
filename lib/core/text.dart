/// Small text utilities shared by the editor, search, and stats.
library;

/// The curly apostrophe phone keyboards insert.
const rightSingleQuote = '’';

/// A "word" for vocabulary purposes: letters, optionally joined by an apostrophe
/// (don't, o'clock) or hyphen (well-known). Digits and punctuation are ignored.
/// (Letter-like numerals such as Ⅻ and ² count as letters, as they did in Python.)
///
/// This pattern is the definition; [tokenize] follows it with a hand-written
/// scan, because Dart's Unicode regular expressions are slow enough to matter
/// across a million words. A test holds the two to the same answers.
final wordPattern = RegExp(r"[\p{L}\p{Nl}\p{No}]+(?:['’-][\p{L}\p{Nl}\p{No}]+)*", unicode: true);

final _whitespace = RegExp(r'\s+', unicode: true);

/// Words as a reader would count them: runs of non-space characters.
int wordCount(String text) {
  var count = 0;
  var inWord = false;
  for (var i = 0; i < text.length; i++) {
    final space = _isSpace(text.codeUnitAt(i));
    if (!space && !inWord) count++;
    inWord = !space;
  }
  return count;
}

/// The characters `\s` matches in a Dart regular expression.
bool _isSpace(int c) =>
    (c >= 0x09 && c <= 0x0D) ||
    c == 0x20 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

/// Lowercase words for search and vocabulary statistics, as [wordPattern]
/// finds them, with curly apostrophes made straight.
List<String> tokenize(String text) {
  final words = <String>[];
  forEachWord(text, (start, end) {
    final word = text.substring(start, end);
    words.add(
      (word.contains(rightSingleQuote) ? word.replaceAll(rightSingleQuote, "'") : word)
          .toLowerCase(),
    );
  });
  return words;
}

/// Calls [found] with where each word in [text] starts and ends, as
/// [wordPattern] finds them.
void forEachWord(String text, void Function(int start, int end) found) {
  var i = 0;
  while (i < text.length) {
    var step = _letterAt(text, i);
    if (step == 0) {
      i++;
      continue;
    }
    final start = i;
    while (step > 0) {
      i += step;
      step = _letterAt(text, i);
    }
    // An apostrophe or hyphen continues the word only if a letter follows it.
    while (i < text.length && _isJoiner(text.codeUnitAt(i))) {
      step = _letterAt(text, i + 1);
      if (step == 0) break;
      i++;
      while (step > 0) {
        i += step;
        step = _letterAt(text, i);
      }
    }
    found(start, i);
  }
}

bool _isJoiner(int c) => c == 0x27 || c == 0x2019 || c == 0x2D; // ' ’ -

/// How many UTF-16 code units the letter at [i] takes (2 for one outside the
/// Basic Multilingual Plane, written as a surrogate pair), or 0 if there is no
/// letter there.
int _letterAt(String text, int i) {
  if (i >= text.length) return 0;
  final unit = text.codeUnitAt(i);
  if (unit < 0x80) return (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A) ? 1 : 0;
  final isHigh = unit >= 0xD800 && unit <= 0xDBFF;
  if (isHigh && i + 1 < text.length) {
    final low = text.codeUnitAt(i + 1);
    if (low >= 0xDC00 && low <= 0xDFFF) {
      final codePoint = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00);
      return _isLetter(codePoint) ? 2 : 0;
    }
  }
  return _isLetter(unit) ? 1 : 0;
}

final _letter = RegExp(r'[\p{L}\p{Nl}\p{No}]', unicode: true);
final _isLetterCache = <int, bool>{};

/// Asks the pattern about each character once, and remembers.
bool _isLetter(int codePoint) =>
    _isLetterCache[codePoint] ??= _letter.hasMatch(String.fromCharCode(codePoint));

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
