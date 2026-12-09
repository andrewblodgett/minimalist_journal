/// Spelling and word prediction: the model behind the editor's underlines,
/// autocorrect and Tab completion. It all runs here, offline; nothing you write
/// goes anywhere to be checked.
///
/// Three parts:
///
/// * [Lexicon], the bundled list of English words and how common each one is
///   (assets/words/english.txt, written by tool/build_words.dart).
/// * [Usage], what your own entries teach: how often you use each word, and
///   which words tend to follow which (counts of word pairs and triples, an
///   n-gram model). It is learned in memory from the unlocked entries and never
///   saved anywhere.
/// * [LanguageModel], which puts the two together to answer the editor's
///   questions: is this word spelled right, what else might it be, is the fix
///   plain enough to make without asking, and how might this word or phrase end.
///
/// Corrections follow the "noisy channel" idea: the word you meant, c, is the
/// one that makes P(c) · P(typed | c) largest, where P(c) is how common c is
/// (in English and in your entries) and P(typed | c) is how likely the slip
/// from c to what you typed is (a missed apostrophe is very likely, two
/// neighbouring keys swapped fairly likely, an unrelated letter much less).
library;

import 'dart:convert';
import 'dart:math' as math;

import 'text.dart';

// --- the word list ---

/// The bundled English words, with how common each is.
class Lexicon {
  Lexicon._(this._words, this._sorted);

  /// Reads the word list. It is a word per line, most common first; a line
  /// "@N" says the words after it each make up about 10^(-N/100) of English
  /// text (N is in centibels, as wordfreq counts). A word is written as it is
  /// spelled: lowercase, or with the capitals a name or acronym needs.
  factory Lexicon.parse(String text) {
    final words = <String, _Word>{};
    var level = rarestLevel;
    for (final line in const LineSplitter().convert(text)) {
      if (line.isEmpty) continue;
      if (line.startsWith('@')) {
        level = int.parse(line.substring(1));
        continue;
      }
      words.putIfAbsent(line.toLowerCase(), () => _Word(line, level));
    }
    return Lexicon._(words, words.keys.toList()..sort());
  }

  static final empty = Lexicon._(const {}, const []);

  /// The level given to words the frequency data has never seen.
  static const rarestLevel = 800;

  final Map<String, _Word> _words;

  /// The lowercase forms, in order, for finding words by how they start.
  final List<String> _sorted;

  int get length => _words.length;

  bool contains(String lower) => _words.containsKey(lower);

  /// How the list spells [lower]: "monday" is "Monday", "nasa" is "NASA".
  String? spelling(String lower) => _words[lower]?.spelling;

  /// The share of English text that is this word, or 0 for one not listed.
  double frequency(String lower) {
    final word = _words[lower];
    return word == null ? 0 : math.pow(10, -word.level / 100).toDouble();
  }

  /// Lowercase words that start with [prefix] (itself included).
  Iterable<String> startingWith(String prefix) => _withPrefix(_sorted, prefix);
}

class _Word {
  const _Word(this.spelling, this.level);

  final String spelling;
  final int level;
}

/// The run of [sorted] that starts with [prefix], found by binary search.
Iterable<String> _withPrefix(List<String> sorted, String prefix) sync* {
  var low = 0, high = sorted.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (sorted[middle].compareTo(prefix) < 0) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  for (var i = low; i < sorted.length && sorted[i].startsWith(prefix); i++) {
    yield sorted[i];
  }
}

// --- what your entries teach ---

/// Word and phrase counts learned from a journal's entries.
class Usage {
  Usage._(this._uses, this._entriesWith, this._next, this._spellings, this.total)
    : _sorted = _uses.keys.toList()..sort();

  /// Learns from each text in [texts] (one per entry).
  ///
  /// Words count as following one another only within a phrase: separated by
  /// spaces alone, with no punctuation or line break between them. Pairs and
  /// triples seen only once are dropped, as too little to predict from, which
  /// also keeps the model small.
  factory Usage.learn(Iterable<String> texts) {
    final uses = <String, int>{};
    final entriesWith = <String, int>{};
    final next = <String, Map<String, int>>{};
    // How often each word is written mid-sentence, and with a capital.
    final midSentence = <String, int>{}, capitalized = <String, String>{};
    final capitals = <String, int>{};
    var total = 0;
    for (final text in texts) {
      final seen = <String>{};
      String? before, last; // the two words before this one in its phrase
      for (final word in words(text)) {
        if (!word.joinsPrevious) before = last = null;
        final lower = word.lower;
        total++;
        uses[lower] = (uses[lower] ?? 0) + 1;
        if (seen.add(lower)) entriesWith[lower] = (entriesWith[lower] ?? 0) + 1;
        if (!startsSentence(text, word.start)) {
          midSentence[lower] = (midSentence[lower] ?? 0) + 1;
          if (word.text[0] != word.text[0].toLowerCase()) {
            capitals[lower] = (capitals[lower] ?? 0) + 1;
            capitalized[lower] = word.text.replaceAll(rightSingleQuote, "'");
          }
        }
        if (last != null) {
          _count(next, last, lower);
          if (before != null) _count(next, '$before $last', lower);
        }
        before = last;
        last = lower;
      }
    }
    for (final context in next.keys.toList()) {
      final followers = next[context]!..removeWhere((_, count) => count < 2);
      if (followers.isEmpty) next.remove(context);
    }
    final spellings = {
      for (final MapEntry(key: lower, value: written) in capitalized.entries)
        if (2 * capitals[lower]! >= midSentence[lower]!) lower: written,
    };
    return Usage._(uses, entriesWith, next, spellings, total);
  }

  static final empty = Usage._(const {}, const {}, const {}, const {}, 0);

  final Map<String, int> _uses;
  final Map<String, int> _entriesWith;

  /// For each context (one word, or two separated by a space), how often each
  /// word followed it.
  final Map<String, Map<String, int>> _next;
  final List<String> _sorted;

  /// The capitals you give a word mid-sentence, at least half the time: a name.
  final Map<String, String> _spellings;

  /// Words in all the entries together.
  final int total;

  /// How you write [lower] mid-sentence, if usually with a capital ("Kayla").
  String? spelling(String lower) => _spellings[lower];

  int uses(String lower) => _uses[lower] ?? 0;

  /// How many entries use [lower] at least once.
  int entriesWith(String lower) => _entriesWith[lower] ?? 0;

  /// The share of your writing that is [lower].
  double frequency(String lower) => total == 0 ? 0 : uses(lower) / total;

  /// How often each word followed [context]: one word, or two separated by a
  /// space, lowercase.
  Map<String, int> following(String context) => _next[context] ?? const {};

  Iterable<String> startingWith(String prefix) => _withPrefix(_sorted, prefix);
}

void _count(Map<String, Map<String, int>> next, String context, String word) {
  final followers = next.putIfAbsent(context, () => {});
  followers[word] = (followers[word] ?? 0) + 1;
}

/// One word of a text, and where it is.
class WordAt {
  const WordAt(this.start, this.end, this.text, {required this.joinsPrevious});

  final int start, end;

  /// As written.
  final String text;

  /// Whether only spaces separate it from the word before, so the two are in
  /// one phrase.
  final bool joinsPrevious;

  /// Lowercase, with a curly apostrophe made straight: the form looked up.
  String get lower => text.replaceAll(rightSingleQuote, "'").toLowerCase();
}

/// The words of [text], in order.
List<WordAt> words(String text) {
  final found = <WordAt>[];
  var previousEnd = -1;
  forEachWord(text, (start, end) {
    final joins = previousEnd >= 0 && _onlySpaces(text, previousEnd, start);
    found.add(WordAt(start, end, text.substring(start, end), joinsPrevious: joins));
    previousEnd = end;
  });
  return found;
}

bool _onlySpaces(String text, int start, int end) {
  for (var i = start; i < end; i++) {
    final c = text.codeUnitAt(i);
    if (c != 0x20 && c != 0x09 && c != 0xA0) return false;
  }
  return true;
}

/// Whether a word at [start] begins a sentence: nothing but space before it,
/// or a full stop, question or exclamation mark, or line break.
bool startsSentence(String text, int start) {
  for (var i = start - 1; i >= 0; i--) {
    final c = text[i];
    if (c == ' ' || c == '\t' || c == '"' || c == '“' || c == '(') continue;
    return c == '.' || c == '!' || c == '?' || c == '\n';
  }
  return true;
}

// --- slips of the hand ---

/// The keys around each letter on a QWERTY keyboard.
final Map<String, Set<String>> keyNeighbours = () {
  const rows = ['qwertyuiop', 'asdfghjkl', 'zxcvbnm'];
  const stagger = [0.0, 0.25, 0.75]; // how far each row sits right of the one above
  final neighbours = <String, Set<String>>{};
  for (var r = 0; r < rows.length; r++) {
    for (var i = 0; i < rows[r].length; i++) {
      final around = neighbours.putIfAbsent(rows[r][i], () => {});
      for (var s = 0; s < rows.length; s++) {
        if ((s - r).abs() > 1) continue;
        for (var j = 0; j < rows[s].length; j++) {
          final apart = (j + stagger[s] - (i + stagger[r])).abs();
          if ((s == r && apart == 1) || (s != r && apart < 1)) around.add(rows[s][j]);
        }
      }
    }
  }
  return neighbours;
}();

const _letters = 'abcdefghijklmnopqrstuvwxyz';
const _vowels = 'aeiou';

bool _near(String a, String b) => keyNeighbours[a]?.contains(b) ?? false;

/// Every string one slip away from [typed] (lowercase), each with how likely
/// that slip is if the string is what was meant: P(typed | meant).
///
/// The four slips are the Damerau edits: a letter too many, a letter missing,
/// a letter wrong, two letters swapped. Their likelihoods are rough figures
/// for how people type, not measurements; what matters is their order.
Map<String, double> slipsFrom(String typed) {
  final meant = <String, double>{};
  void add(String word, double likelihood) {
    if (word.isEmpty || word == typed) return;
    if ((meant[word] ?? 0) < likelihood) meant[word] = likelihood;
  }

  final n = typed.length;
  for (var i = 0; i < n; i++) {
    final letter = typed[i];
    final left = i > 0 ? typed[i - 1] : '';
    final right = i + 1 < n ? typed[i + 1] : '';
    // A letter too many: a key pressed twice, or its neighbour caught too.
    final extra = letter == left || letter == right
        ? 0.1
        : _near(letter, left) || _near(letter, right)
        ? 0.05
        : 0.02;
    add(typed.substring(0, i) + typed.substring(i + 1), extra);
    // Two letters swapped.
    if (right.isNotEmpty) {
      add(typed.substring(0, i) + right + letter + typed.substring(i + 2), 0.1);
    }
    // A letter wrong: the key next to it, or one vowel for another.
    for (final other in _letters.split('')) {
      if (other == letter) continue;
      final wrong = _near(letter, other)
          ? 0.1
          : _vowels.contains(letter) && _vowels.contains(other)
          ? 0.05
          : 0.01;
      add(typed.substring(0, i) + other + typed.substring(i + 1), wrong);
    }
  }
  // A letter missing. A left-out apostrophe ("dont") is the likeliest slip of all.
  for (var i = 0; i <= n; i++) {
    final before = typed.substring(0, i), after = typed.substring(i);
    if (i > 0 && i < n) add("$before'$after", 1);
    for (final missing in _letters.split('')) {
      final doubled = (i > 0 && typed[i - 1] == missing) || (i < n && typed[i] == missing);
      add(before + missing + after, doubled ? 0.1 : 0.03);
    }
  }
  return meant;
}

// --- the two together ---

/// A prediction for the text after the caret: [word] finishes the word being
/// typed (or is a whole next word, after a space), and [following] are words
/// likely to come after it.
class Completion {
  const Completion(this.word, [this.following = const []]);

  final String word;
  final List<String> following;

  /// What to show after [typed], the part of the word already typed.
  String after(String typed) =>
      word.substring(typed.length) + following.map((next) => ' $next').join();
}

class LanguageModel {
  /// [accepted] is the words you told the editor to leave alone this session,
  /// shared with the model that replaces this one when the entries change.
  LanguageModel(this.lexicon, [Usage? usage, Set<String>? accepted])
    : usage = usage ?? Usage.empty,
      _accepted = accepted ?? {};

  final Lexicon lexicon;
  final Usage usage;

  final Set<String> _accepted;
  final _learned = <String, bool>{};

  /// How sure completion must be of a word before offering it.
  static const offerWordAt = 0.4;

  /// How sure it must be of each word after that, and how many times you must
  /// have written the phrase.
  static const offerNextAt = 0.6;
  static const phraseSeen = 3;
  static const longestPhrase = 3;

  /// How many times likelier the best fix must be than the next before it is
  /// made without asking.
  static const plainMargin = 10.0;

  /// Slips so common, and so plainly meant as something else, that they are
  /// fixed although the shorter ones are too short to judge and "cant" and
  /// "wont" are words themselves.
  static const plainSlips = {
    'i': 'I',
    'im': "I'm",
    'ive': "I've",
    'cant': "can't",
    'wont': "won't",
  };

  void accept(String word) => _accepted.add(_lowerOf(word));

  /// Whether [word] (as typed) is spelled right.
  bool knows(String word) {
    if (word.length == 1) return word == 'a' || word == 'A' || word == 'I';
    final lower = _lowerOf(word);
    if (_accepted.contains(lower)) return true;
    final spelling = lexicon.spelling(lower);
    if (spelling != null && _caseFits(word, spelling)) return true;
    if (_isLearned(lower)) return true;
    if (spelling != null) return false; // listed, but with a capital
    // Possessives and "'s" contractions: the dog's, it's.
    if (lower.endsWith("'s")) return knows(word.substring(0, word.length - 2));
    if (lower.endsWith("s'")) return knows(word.substring(0, word.length - 1));
    // well-known, mother-in-law: each part a word.
    if (lower.contains('-')) return word.split('-').every((part) => part.isEmpty || knows(part));
    return false;
  }

  /// A word you have used in two or more entries is yours, unless it looks
  /// like a slip of a word you use far more (a "teh" among a thousand "the"s).
  bool _isLearned(String lower) => _learned[lower] ??=
      usage.entriesWith(lower) >= 2 &&
      !slipsFrom(lower).keys
          .any((meant) => lexicon.contains(meant) && usage.uses(meant) >= 10 * usage.uses(lower));

  /// A word written in lowercase needs a capital if the list always gives it
  /// one ("monday"), unless it is an acronym, which people write either way.
  static bool _caseFits(String typed, String spelling) {
    final needsCapital = spelling != spelling.toLowerCase();
    final acronym = spelling == spelling.toUpperCase();
    return !needsCapital || acronym || typed != typed.toLowerCase();
  }

  /// How common [lower] is, in English and in your writing together.
  double _commonness(String lower) => lexicon.frequency(lower) + usage.frequency(lower);

  /// Words [typed] might have been meant as, likeliest first, spelled as
  /// [typed] is capitalized.
  List<String> suggestions(String typed, {int limit = 5}) {
    final scored = _fixesFor(typed);
    if (scored.length < limit && typed.length <= 10) {
      // Two slips away, for a word with few close neighbours. (Longer words
      // have too many such strings to try while you wait.)
      final further = <String, double>{};
      for (final MapEntry(key: step, value: first) in slipsFrom(_lowerOf(typed)).entries) {
        for (final MapEntry(key: meant, value: second) in slipsFrom(step).entries) {
          if (!_isWord(meant)) continue;
          final score = first * second * _commonness(meant);
          if (score > (further[meant] ?? 0)) further[meant] = score;
        }
      }
      for (final MapEntry(:key, :value) in further.entries) {
        scored.putIfAbsent(key, () => value);
      }
    }
    final ranked = scored.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return [for (final entry in ranked.take(limit)) _inCaseOf(typed, _spell(entry.key))];
  }

  /// The fix for [typed] if it is plain enough to make as you type, or null.
  ///
  /// Plain means: a word long enough to judge (three letters or more), whose
  /// likeliest meaning is [plainMargin] times likelier than any other. A
  /// capitalized word mid-sentence is left alone, since it is probably a name.
  String? plainFix(String typed, {required bool startsSentence}) {
    final lower = _lowerOf(typed);
    if (_accepted.contains(lower)) return null;
    final shouting = typed.length > 1 && typed == typed.toUpperCase();
    final slip = plainSlips[lower];
    if (slip != null && !shouting) return _inCaseOf(typed, slip);
    if (knows(typed)) return null;
    final capitalized = typed != lower;
    if (capitalized && (!startsSentence || shouting)) return null;
    final scored = _fixesFor(typed);
    if (scored.isEmpty) return null;
    final ranked = scored.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked.first;
    final caseOnly = best.key == lower;
    if (!caseOnly && typed.length < 3) return null;
    if (ranked.length > 1 && best.value < plainMargin * ranked[1].value) return null;
    return _inCaseOf(typed, _spell(best.key));
  }

  /// Words one slip from [typed] (lowercase), each scored P(c) · P(typed | c).
  /// A word that is right but for a capital ("monday") counts as the
  /// likeliest slip of all.
  Map<String, double> _fixesFor(String typed) {
    final lower = _lowerOf(typed);
    final scored = <String, double>{};
    if (lexicon.contains(lower)) scored[lower] = 2 * _commonness(lower);
    for (final MapEntry(key: meant, value: likelihood) in slipsFrom(lower).entries) {
      if (_isWord(meant)) scored[meant] = likelihood * _commonness(meant);
    }
    return scored;
  }

  bool _isWord(String lower) => lexicon.contains(lower) || _isLearned(lower);

  /// How to write [lower]: with the capitals you give it, or else the list does.
  String _spell(String lower) => usage.spelling(lower) ?? lexicon.spelling(lower) ?? lower;

  /// How the rest of the word being typed, and perhaps a few words after it,
  /// would likely go, or null if nothing is likely enough to offer.
  ///
  /// [before] is the words before it in its phrase (the last two are used),
  /// lowercase; [typed] is the start of the word, as written, or empty right
  /// after a space.
  Completion? complete(List<String> before, String typed) {
    final context = before.length > 2 ? before.sublist(before.length - 2) : before;
    final String word;
    if (typed.isEmpty) {
      final next = _nextWord(context);
      if (next == null) return null;
      word = _spell(next);
    } else {
      if (typed.length < 2) return null;
      final best = _likeliestWordFrom(context, _lowerOf(typed));
      if (best == null || best.length < typed.length + 2) return null;
      word = _inCaseOf(typed, _spell(best));
    }
    final following = <String>[];
    var phrase = [...context, word.toLowerCase()];
    while (following.length < longestPhrase) {
      final next = _nextWord(phrase.sublist(math.max(0, phrase.length - 2)));
      if (next == null) break;
      following.add(_spell(next));
      phrase = [...phrase, next];
    }
    return Completion(word, following);
  }

  /// The likeliest word that starts with [prefix], if likely enough.
  ///
  /// Each word's chance is a blend (interpolation) of four estimates, from the
  /// most particular to the most general: how often it followed the two words
  /// before in your entries, how often it followed the one word before, how
  /// often you use it, and how common it is in English. Estimates with no
  /// evidence drop out and the rest share their weight.
  String? _likeliestWordFrom(List<String> context, String prefix) {
    final candidates = {...usage.startingWith(prefix), ...lexicon.startingWith(prefix)};
    if (candidates.isEmpty) return null;
    final estimates = _estimators(context);
    String? best;
    var bestChance = 0.0, sum = 0.0;
    for (final candidate in candidates) {
      final chance = _blend(estimates, candidate);
      sum += chance;
      if (chance > bestChance) (best, bestChance) = (candidate, chance);
    }
    return sum > 0 && bestChance / sum >= offerWordAt ? best : null;
  }

  /// The word most likely to come after [context] in your writing, if you
  /// have written this phrase often enough and nearly always go on the same way.
  String? _nextWord(List<String> context) {
    if (context.isEmpty) return null;
    final last = usage.following(context.last);
    final seen = last.values.fold(0, (a, b) => a + b);
    if (seen < phraseSeen) return null;
    final estimates = _estimators(context, phrasesOnly: true);
    String? best;
    var bestChance = 0.0;
    for (final candidate in {...last.keys, ...usage.following(context.join(' ')).keys}) {
      final chance = _blend(estimates, candidate);
      if (chance > bestChance) (best, bestChance) = (candidate, chance);
    }
    return bestChance >= offerNextAt ? best : null;
  }

  /// The estimates [_blend] mixes, with their weights. [phrasesOnly] leaves
  /// out the two that ignore what came before, for predicting a whole next word.
  List<_Estimate> _estimators(List<String> context, {bool phrasesOnly = false}) {
    _Estimate after(String key, double weight) {
      final counts = usage.following(key);
      final seen = counts.values.fold(0, (a, b) => a + b);
      return _Estimate(weight, seen == 0 ? null : (w) => (counts[w] ?? 0) / seen);
    }

    return [
      if (context.length == 2) after(context.join(' '), 0.4),
      if (context.isNotEmpty) after(context.last, 0.3),
      if (!phrasesOnly) ...[
        _Estimate(0.2, usage.total == 0 ? null : usage.frequency),
        _Estimate(0.1, lexicon.frequency),
      ],
    ].where((estimate) => estimate.chance != null).toList();
  }

  static double _blend(List<_Estimate> estimates, String word) {
    final weight = estimates.fold(0.0, (sum, e) => sum + e.weight);
    if (weight == 0) return 0;
    return estimates.fold(0.0, (sum, e) => sum + e.weight * e.chance!(word)) / weight;
  }
}

class _Estimate {
  const _Estimate(this.weight, this.chance);

  final double weight;

  /// Null when there is no evidence for it.
  final double Function(String word)? chance;
}

String _lowerOf(String word) => word.replaceAll(rightSingleQuote, "'").toLowerCase();

/// [spelling] capitalized the way [typed] is: "Teh" gives "The", "TEH" gives
/// "THE", and a name keeps its capital however it was typed.
String _inCaseOf(String typed, String spelling) {
  final letters = typed.replaceAll(RegExp(r'[^\p{L}]', unicode: true), '');
  if (letters.length > 1 && letters == letters.toUpperCase()) return spelling.toUpperCase();
  if (typed.isNotEmpty && typed[0] != typed[0].toLowerCase()) {
    return spelling[0].toUpperCase() + spelling.substring(1);
  }
  return spelling;
}
