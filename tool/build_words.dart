// Builds the English word list the editor's spelling and completion use, and
// writes it to assets/words/english.txt in the format Lexicon.parse reads
// (lib/core/words.dart). Run it once, and again only to change the list;
// commit what it writes.
//
// It takes three files, which this fetches from Ubuntu's archive and PyPI:
//
//     mkdir -p build/words && cd build/words
//     apt-get download wamerican wamerican-large
//     for d in wamerican*.deb; do dpkg-deb -x "$d" .; done
//     pip download --no-deps wordfreq==3.1.1 && unzip -o wordfreq-*.whl
//     cd ../.. && dart run tool/build_words.dart
//
// What is a word comes from SCOWL, the word lists spell checkers are built on
// (wamerican is its size 50 list, wamerican-large its size 70). How common
// each word is comes from wordfreq, which counts words across subtitles,
// books, Wikipedia, the web and social media. The list holds:
//
//   * every SCOWL 50 word;
//   * the SCOWL 70 words that turn up at least once in ten million words
//     (Zipf 2), leaving out its obscure ones;
//   * the words wordfreq finds at least once in three hundred thousand (Zipf
//     3.5) that SCOWL lacks ("ok", "lol", "gameplay"), except the ones that
//     look like slips: a contraction without its apostrophe ("dont"), or a
//     word one slip from a SCOWL word thirty times as common ("alot");
//   * a few words a journal needs that both lists lack ("journaling").
//
// Possessives ("dog's") are left out, since the checker accepts any listed word
// with 's, except the common ones whose frequency helps prediction ("it's").
// So are single letters other than "a" and "I", and acronyms rarer than Zipf
// 3.5, which would otherwise hide short slips.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:journal/core/words.dart' show slipsFrom;

const downloads = 'build/words';
const output = 'assets/words/english.txt';

/// wordfreq's levels are centibels: a word at level N makes up 10^(-N/100) of
/// text. Zipf is 9 - N/100.
int levelForZipf(double zipf) => ((9 - zipf) * 100).round();

final commonEnough = levelForZipf(2); // for SCOWL 70's extra words
final commonInText = levelForZipf(3.5); // for wordfreq's own, possessives, acronyms

/// Words a journal uses that neither list has.
const journalWords = ['journaling', 'journaled', 'journaler', 'journalers'];

void main() {
  final level = readWordfreq('$downloads/wordfreq/data/large_en.msgpack.gz');
  final standard = readLines('$downloads/usr/share/dict/american-english');
  final large = readLines('$downloads/usr/share/dict/american-english-large');

  int levelOf(String word) => level[word.toLowerCase()] ?? 800;

  final chosen = <String>{
    ...standard,
    for (final word in large)
      if (levelOf(word) <= commonEnough) word,
  };
  final scowl = {for (final word in large) word.toLowerCase()};
  bool isContractionWithoutApostrophe(String word) =>
      [for (var i = 1; i < word.length; i++) "${word.substring(0, i)}'${word.substring(i)}"]
          .any(scowl.contains);
  bool isSlipOfCommonerWord(String word) =>
      word.length >= 4 &&
      slipsFrom(word).keys
          .any((meant) => scowl.contains(meant) && levelOf(meant) <= levelOf(word) - 150);
  final plainWord = RegExp(r"^[a-z]+(?:['-][a-z]+)*$");
  for (final MapEntry(key: word, value: wordLevel) in level.entries) {
    if (wordLevel > commonInText || scowl.contains(word) || word.length < 3) continue;
    if (!plainWord.hasMatch(word)) continue;
    if (isContractionWithoutApostrophe(word) || isSlipOfCommonerWord(word)) continue;
    chosen.add(word);
  }
  chosen.addAll(journalWords);

  bool isAcronym(String word) =>
      word.length > 1 && word == word.toUpperCase() && word != word.toLowerCase();
  chosen.removeWhere(
    (word) =>
        (word.length == 1 && word != 'a' && word != 'I') ||
        (word.endsWith("'s") && levelOf(word) > commonInText) ||
        (isAcronym(word) &&
            (levelOf(word) > commonInText || isContractionWithoutApostrophe(word.toLowerCase()))),
  );

  // One spelling per word: lowercase if the lists have it so, which means any
  // capitals are fine; otherwise a name's ("Sam") before an acronym's ("SAM").
  int capitals(String word) => word == word.toLowerCase()
      ? 0
      : word.substring(1) == word.substring(1).toLowerCase()
      ? 1
      : word == word.toUpperCase()
      ? 3
      : 2;
  final spelling = <String, String>{};
  for (final word in chosen) {
    final lower = word.toLowerCase();
    final current = spelling[lower];
    if (current == null ||
        capitals(word) < capitals(current) ||
        (capitals(word) == capitals(current) && word.compareTo(current) < 0)) {
      spelling[lower] = word;
    }
  }

  final ordered = spelling.values.toList()
    ..sort((a, b) {
      final byLevel = levelOf(a).compareTo(levelOf(b));
      return byLevel != 0 ? byLevel : a.compareTo(b);
    });
  final out = StringBuffer();
  int? current;
  for (final word in ordered) {
    if (levelOf(word) != current) {
      current = levelOf(word);
      out.writeln('@$current');
    }
    out.writeln(word);
  }
  File(output)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(out.toString());
  stdout.writeln('${ordered.length} words written to $output');
}

List<String> readLines(String path) =>
    File(path).readAsLinesSync().where((line) => line.isNotEmpty).toList();

/// wordfreq's frequency file: gzipped MessagePack holding a list whose first
/// item is a header and whose item i + 1 lists the words at level i.
Map<String, int> readWordfreq(String path) {
  final data = MessagePack(gzip.decode(File(path).readAsBytesSync())).read() as List;
  final level = <String, int>{};
  for (var i = 1; i < data.length; i++) {
    for (final word in data[i] as List) {
      level.putIfAbsent(word as String, () => i - 1);
    }
  }
  return level;
}

/// Just enough of a MessagePack reader for wordfreq's file: maps, lists,
/// strings, small integers, booleans and nil.
class MessagePack {
  MessagePack(List<int> bytes) : _bytes = ByteData.sublistView(Uint8List.fromList(bytes));

  final ByteData _bytes;
  var _at = 0;

  int _byte() => _bytes.getUint8(_at++);

  int _uint(int size) {
    var value = 0;
    for (var i = 0; i < size; i++) {
      value = (value << 8) | _byte();
    }
    return value;
  }

  Object? read() {
    final tag = _byte();
    if (tag <= 0x7f) return tag;
    if (tag >= 0x80 && tag <= 0x8f) return _map(tag & 0x0f);
    if (tag >= 0x90 && tag <= 0x9f) return _list(tag & 0x0f);
    if (tag >= 0xa0 && tag <= 0xbf) return _string(tag & 0x1f);
    return switch (tag) {
      0xc0 => null,
      0xc2 => false,
      0xc3 => true,
      0xcc => _uint(1),
      0xcd => _uint(2),
      0xce => _uint(4),
      0xd9 => _string(_uint(1)),
      0xda => _string(_uint(2)),
      0xdb => _string(_uint(4)),
      0xdc => _list(_uint(2)),
      0xdd => _list(_uint(4)),
      0xde => _map(_uint(2)),
      0xdf => _map(_uint(4)),
      _ => throw FormatException('MessagePack type 0x${tag.toRadixString(16)} is not handled'),
    };
  }

  List<Object?> _list(int length) => [for (var i = 0; i < length; i++) read()];

  Map<Object?, Object?> _map(int length) => {for (var i = 0; i < length; i++) read(): read()};

  String _string(int length) {
    final text = utf8.decode(Uint8List.sublistView(_bytes, _at, _at + length));
    _at += length;
    return text;
  }
}
