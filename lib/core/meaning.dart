/// Search by meaning: finding entries about what a query is about, whether or
/// not they share its words ("times I felt anxious about work" finds the entry
/// about dreading tomorrow's interview).
///
/// Each entry is cut into passages of at most [passageTokens] tokens, along
/// paragraph lines where it can be, and the model (lib/core/bert.dart) turns
/// each passage into a unit vector. A query becomes a vector the same way
/// (after an instruction, for models trained with one). How close
/// an entry is to the query is the largest dot product (cosine similarity)
/// between the query's vector and any of its passages' vectors.
///
/// The same scores find entries related to one another: an entry's passages,
/// averaged into one direction ([EntryVectors.whole]), serve as the query.
///
/// Embedding takes about a second per passage, so the vectors are kept between
/// runs, sealed with a key derived from the journal's seed like the unlock
/// cache: they say a great deal about the text. Each entry's vectors are
/// stored with a digest of the text they came from, so an edited entry is
/// embedded again, and with the model's name, so a different model starts
/// afresh.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' show max, sqrt;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import 'bert.dart';
import 'crypto.dart' as crypto;
import 'entry.dart';
import 'safetensors.dart';
import 'wordpiece.dart';

/// The longest passage, in tokens, counting [CLS] and [SEP]. The model reads
/// up to 512, but attention's cost grows with the square of the length, and a
/// shorter passage pins a match to a paragraph rather than a whole entry.
const passageTokens = 256;

/// The model and its tokenizer, from the folder tool/build_search_model.dart
/// writes.
class Embedder {
  Embedder(this.tokenizer, this.encoder, {this.queryPrefix = ''});

  factory Embedder.load(String folder) {
    final file = Safetensors.read(File('$folder/model.safetensors').readAsBytesSync());
    return Embedder(
      WordPiece.fromVocabFile(File('$folder/vocab.txt').readAsStringSync()),
      BertEncoder.fromSafetensors(file),
      queryPrefix: file.metadata['query_prefix'] ?? '',
    );
  }

  /// True when [folder] holds a model.
  static bool isIn(String folder) =>
      File('$folder/model.safetensors').existsSync() && File('$folder/vocab.txt').existsSync();

  final WordPiece tokenizer;
  final BertEncoder encoder;

  /// What the model was trained to see before a query (and not before a
  /// passage), if anything.
  final String queryPrefix;

  EntryVectors embedText(String text) {
    final passages = passagesOf(text);
    return EntryVectors(
      textKey(text),
      [for (final passage in passages) passage.start],
      [for (final passage in passages) encoder.embed(passage.ids)],
    );
  }

  Float32List embedQuery(String query) {
    final ids = tokenizer.tokenize('$queryPrefix$query');
    final room = encoder.maxTokens - 2;
    return encoder.embed([
      tokenizer.start,
      ...ids.length > room ? ids.sublist(0, room) : ids,
      tokenizer.end,
    ]);
  }

  List<Passage> passagesOf(String text) => splitIntoPassages(tokenizer, text);
}

/// The text cut into passages of at most [maxTokens] tokens: whole paragraphs
/// packed together, and a paragraph longer than that cut into pieces.
List<Passage> splitIntoPassages(WordPiece tokenizer, String text, {int maxTokens = passageTokens}) {
  final room = maxTokens - 2; // for [CLS] and [SEP]
  final passages = <Passage>[];
  var ids = <int>[];
  var start = 0;

  void finish() {
    if (ids.isNotEmpty) passages.add(Passage(start, [tokenizer.start, ...ids, tokenizer.end]));
    ids = [];
  }

  var offset = 0;
  for (final line in text.split('\n')) {
    final lineStart = offset;
    offset += line.length + 1;
    final tokens = tokenizer.tokenize(line);
    if (tokens.isEmpty) continue;
    if (ids.length + tokens.length > room) finish();
    if (ids.isEmpty) start = lineStart;
    if (tokens.length <= room) {
      ids.addAll(tokens);
      continue;
    }
    for (var from = 0; from < tokens.length; from += room) {
      ids = tokens.sublist(from, (from + room).clamp(0, tokens.length));
      start = lineStart;
      if (from + room < tokens.length) finish();
    }
  }
  finish();
  return passages;
}

class Passage {
  const Passage(this.start, this.ids);

  /// Where it starts in the text, in characters.
  final int start;
  final List<int> ids;
}

/// A digest of an entry's text, to tell when it has changed.
String textKey(String text) => sha256.convert(utf8.encode(text)).toString().substring(0, 32);

/// One entry's passages: where each starts, and its vector.
class EntryVectors {
  const EntryVectors(this.textKey, this.starts, this.vectors);

  final String textKey;
  final List<int> starts;
  final List<Float32List> vectors;

  /// What the entry is about as a whole: the mean of its passages' vectors,
  /// scaled back to length 1 so that it scores like any one of them.
  Float32List get whole {
    final sum = Float32List(vectors.first.length);
    for (final vector in vectors) {
      for (var i = 0; i < sum.length; i++) {
        sum[i] += vector[i];
      }
    }
    final length = sqrt(_dot(sum, sum));
    for (var i = 0; i < sum.length; i++) {
      sum[i] /= length;
    }
    return sum;
  }
}

class MeaningMatch {
  const MeaningMatch(this.entryId, this.score, this.passageStart);

  final String entryId;

  /// The cosine similarity of the query and the closest passage, -1 to 1.
  final double score;

  /// Where that passage starts in the entry's text.
  final int passageStart;
}

/// The vectors of every entry embedded so far.
class MeaningIndex {
  MeaningIndex(this.model, [Map<String, EntryVectors>? entries]) : entries = entries ?? {};

  /// Which model made the vectors (its source, from the file's metadata).
  final String model;
  final Map<String, EntryVectors> entries;

  /// The entries with no vectors yet, or vectors of a different text.
  List<Entry> stale(List<Entry> current) => [
    for (final entry in current)
      if (entries[entry.id]?.textKey != textKey(entry.body)) entry,
  ];

  /// Drops the vectors of entries no longer in the journal.
  void keepOnly(Iterable<String> ids) {
    final keep = ids.toSet();
    entries.removeWhere((id, _) => !keep.contains(id));
  }

  /// The [limit] entries closest to [query], closest first.
  ///
  /// An entry is left out when its score is below [floor], or when it stands
  /// less than [margin] above the median entry. The second rule matters because
  /// a small model scores everything somewhat alike: a query like "hello" is
  /// about as close to every entry, so none stands out and none is listed. The
  /// median is only trusted from [medianFrom] entries up.
  ///
  /// The entry [except], if given, is left out, median included.
  List<MeaningMatch> rank(
    Float32List query, {
    int limit = 10,
    double floor = -1,
    double margin = 0,
    int medianFrom = 10,
    String? except,
  }) {
    final matches = <MeaningMatch>[];
    for (final MapEntry(key: id, value: entry) in entries.entries) {
      if (id == except) continue;
      MeaningMatch? best;
      for (var i = 0; i < entry.vectors.length; i++) {
        final score = _dot(query, entry.vectors[i]);
        if (best == null || score > best.score) best = MeaningMatch(id, score, entry.starts[i]);
      }
      if (best != null) matches.add(best);
    }
    matches.sort((a, b) => b.score.compareTo(a.score));
    var least = floor;
    if (matches.length >= medianFrom) {
      least = max(least, _median([for (final match in matches) match.score]) + margin);
    }
    final kept = matches.takeWhile((match) => match.score >= least).toList();
    return kept.length > limit ? kept.sublist(0, limit) : kept;
  }

  // --- the sealed cache ---

  static final _keyInfo = utf8.encode('minimalist-journal/meaning-cache-key/v1');
  static final _associatedData = utf8.encode('minimalist-journal/meaning-cache/v1');

  /// Layout: 12-byte nonce, then the sealed JSON. Vectors are stored as their
  /// float32 bytes in this machine's byte order (the cache never leaves it).
  List<int> seal(List<int> seed) {
    final plaintext = utf8.encode(
      jsonEncode({
        'v': 1,
        'model': model,
        'entries': {
          for (final MapEntry(key: id, value: entry) in entries.entries)
            id: {
              'text': entry.textKey,
              'starts': entry.starts,
              'vectors': [
                for (final vector in entry.vectors)
                  base64.encode(
                    vector.buffer.asUint8List(vector.offsetInBytes, vector.lengthInBytes),
                  ),
              ],
            },
        },
      }),
    );
    final nonce = crypto.randomBytes(crypto.nonceSize);
    final key = crypto.hkdfSha256(seed, _keyInfo);
    return [...nonce, ...crypto.aeadEncrypt(key, nonce, plaintext, _associatedData)];
  }

  /// The index sealed in [data], or an empty one when it was made by another
  /// model or cannot be read.
  static MeaningIndex open(List<int> seed, List<int> data, String model) {
    try {
      final key = crypto.hkdfSha256(seed, _keyInfo);
      final nonce = data.sublist(0, crypto.nonceSize);
      final plaintext = crypto.aeadDecrypt(
        key,
        nonce,
        data.sublist(crypto.nonceSize),
        _associatedData,
      );
      final record = jsonDecode(utf8.decode(plaintext)) as Map<String, Object?>;
      if (record['v'] != 1 || record['model'] != model) return MeaningIndex(model);
      return MeaningIndex(model, {
        for (final MapEntry(key: id, value: value)
            in (record['entries']! as Map<String, Object?>).entries)
          id: _readEntry(value! as Map<String, Object?>),
      });
    } on Object {
      return MeaningIndex(model); // damaged, or sealed with another seed: start afresh
    }
  }

  static EntryVectors _readEntry(Map<String, Object?> record) =>
      EntryVectors(record['text']! as String, (record['starts']! as List).cast<int>(), [
        for (final vector in record['vectors']! as List)
          Float32List.view(Uint8List.fromList(base64.decode(vector as String)).buffer),
      ]);
}

double _dot(Float32List a, Float32List b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

/// The middle of [sorted] (sorted either way), or the mean of the two middle
/// values when there is an even number.
double _median(List<double> sorted) {
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

/// The model's name as recorded in its file, read without loading the
/// weights; null when the file is missing or not a model.
String? modelName(String folder) {
  final file = File('$folder/model.safetensors');
  if (!file.existsSync()) return null;
  final handle = file.openSync();
  try {
    final length = ByteData.sublistView(handle.readSync(8)).getUint64(0, Endian.little);
    final header = jsonDecode(utf8.decode(handle.readSync(length))) as Map<String, Object?>;
    final metadata = header['__metadata__'] as Map<String, Object?>?;
    return metadata?['source'] as String?;
  } on Object {
    return null;
  } finally {
    handle.closeSync();
  }
}
