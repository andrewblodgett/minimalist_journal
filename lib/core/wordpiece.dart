/// The search model's tokenizer: uncased BERT's WordPiece, as Hugging Face's
/// `tokenizers` library runs it, so a text gets exactly the token ids the model
/// was trained on.
///
/// Three steps, each matching its counterpart in `tokenizers`:
///
/// 1. Normalize (BertNormalizer): drop control characters, turn whitespace into
///    spaces, put spaces around CJK ideographs, strip accents, lowercase.
/// 2. Split (BertPreTokenizer): on whitespace, and every punctuation mark on
///    its own.
/// 3. WordPiece: each word becomes the longest vocabulary pieces that spell
///    it, left to right, later pieces marked "##"; a word that cannot be
///    spelled, or is over 100 characters, is [UNK].
library;

import 'accent_folds.dart';

class WordPiece {
  WordPiece(this.vocabulary)
    : _ids = {for (var id = 0; id < vocabulary.length; id++) vocabulary[id]: id} {
    unknown = _ids['[UNK]']!;
    start = _ids['[CLS]']!;
    end = _ids['[SEP]']!;
  }

  /// From `vocab.txt`: one token per line, its line number its id.
  factory WordPiece.fromVocabFile(String text) => WordPiece(
    text.split('\n').map((line) => line.trimRight()).toList()..removeWhere((line) => line.isEmpty),
  );

  /// Every token, by id.
  final List<String> vocabulary;
  final Map<String, int> _ids;
  late final int unknown;

  /// The ids that open and close every sequence: [CLS] and [SEP].
  late final int start;
  late final int end;

  static const maxWordLength = 100;

  /// The text's token ids, without [CLS] and [SEP].
  List<int> tokenize(String text) => [for (final word in words(text)) ..._pieces(word)];

  /// The model's input for [text]: [CLS], its tokens, [SEP].
  List<int> encode(String text) => [start, ...tokenize(text), end];

  /// Steps 1 and 2: the normalized words and punctuation marks.
  static List<String> words(String text) {
    final normal = _normalize(text);
    return [
      for (final chunk in normal.split(' '))
        if (chunk.isNotEmpty) ..._splitPunctuation(chunk),
    ];
  }

  List<int> _pieces(String word) {
    final chars = word.runes.toList();
    if (chars.length > maxWordLength) return [unknown];
    final pieces = <int>[];
    var from = 0;
    while (from < chars.length) {
      int? found;
      var to = chars.length;
      for (; to > from; to--) {
        final piece = String.fromCharCodes(chars, from, to);
        found = _ids[from == 0 ? piece : '##$piece'];
        if (found != null) break;
      }
      if (found == null) return [unknown];
      pieces.add(found);
      from = to;
    }
    return pieces;
  }
}

// --- step 1: normalize ---

/// Removed outright: NUL, U+FFFD, and Unicode's "other" characters (controls,
/// format characters, unassigned and private-use code points) except tab and
/// the line breaks, which count as whitespace.
final _control = RegExp(r'[\u0000�]|(?![\t\n\r])\p{C}', unicode: true);
final _whitespace = RegExp(r'\p{White_Space}', unicode: true);
final _nonspacingMark = RegExp(r'\p{Mn}', unicode: true);

String _normalize(String text) {
  final cleaned = text.replaceAll(_control, '').replaceAll(_whitespace, ' ');
  final out = StringBuffer();
  for (final char in cleaned.runes) {
    if (_isCjkIdeograph(char)) {
      out
        ..write(' ')
        ..writeCharCode(char)
        ..write(' ');
    } else {
      out.write(_withoutAccents(char));
    }
  }
  return out.toString().replaceAll(_nonspacingMark, '').toLowerCase();
}

/// The character as it is after Unicode decomposition with its accents
/// dropped. Lone combining marks are removed afterwards, with the marks
/// decomposition leaves behind.
String _withoutAccents(int char) {
  if (char >= _hangulFirst && char <= _hangulLast) return _hangulJamo(char);
  return accentFolds[char] ?? String.fromCharCode(char);
}

// Hangul syllables decompose by formula into two or three jamo (Unicode
// chapter 3.12), none of them marks, so a syllable becomes its jamo.
const _hangulFirst = 0xAC00;
const _hangulLast = 0xD7A3;
const _leadingBase = 0x1100;
const _vowelBase = 0x1161;
const _trailingBase = 0x11A7;
const _vowelCount = 21;
const _trailingCount = 28;

String _hangulJamo(int syllable) {
  final index = syllable - _hangulFirst;
  final leading = _leadingBase + index ~/ (_vowelCount * _trailingCount);
  final vowel = _vowelBase + (index % (_vowelCount * _trailingCount)) ~/ _trailingCount;
  final trailing = index % _trailingCount;
  return String.fromCharCodes([leading, vowel, if (trailing != 0) _trailingBase + trailing]);
}

/// The blocks BERT treats as Chinese characters, each made a word of its own.
bool _isCjkIdeograph(int char) =>
    (char >= 0x4E00 && char <= 0x9FFF) ||
    (char >= 0x3400 && char <= 0x4DBF) ||
    (char >= 0x20000 && char <= 0x2A6DF) ||
    (char >= 0x2A700 && char <= 0x2B73F) ||
    (char >= 0x2B740 && char <= 0x2B81F) ||
    (char >= 0x2B820 && char <= 0x2CEAF) ||
    (char >= 0xF900 && char <= 0xFAFF) ||
    (char >= 0x2F800 && char <= 0x2FA1F);

// --- step 2: split ---

/// ASCII punctuation (which includes symbols such as \$ and +) and Unicode's
/// punctuation classes.
final _punctuation = RegExp(r'[!-/:-@\[-`{-~]|\p{P}', unicode: true);

/// The chunk cut around each punctuation mark, each mark a piece of its own.
List<String> _splitPunctuation(String chunk) {
  final pieces = <String>[];
  var from = 0;
  for (final mark in _punctuation.allMatches(chunk)) {
    if (mark.start > from) pieces.add(chunk.substring(from, mark.start));
    pieces.add(mark[0]!);
    from = mark.end;
  }
  if (from < chunk.length) pieces.add(chunk.substring(from));
  return pieces;
}
