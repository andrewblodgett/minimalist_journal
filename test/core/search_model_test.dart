// The search model against an independent reference: token ids from Hugging
// Face's `tokenizers`, and embeddings from the model's own ONNX export run by
// ONNX Runtime (tool/search_model/reference.py wrote the fixture). Then how
// well it ranks made-up journal entries for queries labelled with the entries
// they should find (test/data/search_quality.json).
//
// These need the model, which is not in the repository. CI fetches it with
// `dart run tool/build_search_model.dart`; without it they are skipped.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/bert.dart';
import 'package:journal/core/meaning.dart';
import 'package:journal/core/safetensors.dart';
import 'package:journal/core/wordpiece.dart';

final _modelDir = Platform.environment['SEARCH_MODEL_DIR'] ?? 'build/search-model';
final _present =
    File('$_modelDir/model.safetensors').existsSync() && File('$_modelDir/vocab.txt').existsSync();
final _skip = _present ? false : 'no search model in $_modelDir';

class _Reference {
  _Reference(Map<String, Object?> record)
    : text = record['text']! as String,
      ids = (record['ids']! as List).cast<int>(),
      embedding = Float32List.fromList([
        for (final v in record['embedding']! as List) (v as num).toDouble(),
      ]);

  final String text;
  final List<int> ids;
  final Float32List embedding;
}

double _dot(List<double> a, List<double> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

void main() {
  final references = [
    for (final record
        in jsonDecode(File('test/data/search_model_reference.json').readAsStringSync()) as List)
      _Reference(record as Map<String, Object?>),
  ];

  group('tokenizer', () {
    late WordPiece tokenizer;
    setUpAll(() {
      if (_present) {
        tokenizer = WordPiece.fromVocabFile(File('$_modelDir/vocab.txt').readAsStringSync());
      }
    });

    for (final reference in references) {
      final name = reference.text.length > 40
          ? '${reference.text.substring(0, 40)}…'
          : reference.text;
      test('matches Hugging Face on "$name"', () {
        expect(tokenizer.encode(reference.text), reference.ids);
      }, skip: _skip);
    }
  });

  group('encoder', () {
    late BertEncoder encoder;
    setUpAll(() {
      if (_present) {
        final file = Safetensors.read(File('$_modelDir/model.safetensors').readAsBytesSync());
        encoder = BertEncoder.fromSafetensors(file);
      }
    });

    test('matches ONNX Runtime closely despite the 8-bit weights', () {
      for (final reference in references) {
        final embedding = encoder.embed(reference.ids);
        expect(embedding, hasLength(384));
        expect(_dot(embedding, reference.embedding), greaterThan(0.995), reason: reference.text);
      }
    }, skip: _skip);
  });

  test('ranks labelled journal entries as well as the original model', () {
    final quality = jsonDecode(
      File('test/data/search_quality.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final embedder = Embedder.load(_modelDir);
    final index = MeaningIndex('test');
    for (final MapEntry(key: id, value: text)
        in (quality['entries']! as Map<String, Object?>).entries) {
      index.entries[id] = embedder.embedText(text! as String);
    }
    var reciprocalRanks = 0.0, first = 0, inTopThree = 0;
    final queries = (quality['queries']! as Map<String, Object?>).cast<String, List<Object?>>();
    for (final MapEntry(key: query, value: relevant) in queries.entries) {
      final ranked = index.rank(embedder.embedQuery(query), limit: index.entries.length);
      final rank = ranked.indexWhere((match) => relevant.contains(match.entryId));
      reciprocalRanks += 1 / (rank + 1);
      if (rank == 0) first++;
      if (rank < 3) inTopThree++;
    }
    // ONNX Runtime with the original weights: MRR 0.904, 20 first, 23 in the
    // top three (tool/search_model/compare.py).
    expect(reciprocalRanks / queries.length, greaterThan(0.88));
    expect(first, greaterThanOrEqualTo(19));
    expect(inTopThree, greaterThanOrEqualTo(22));
  }, skip: _skip);
}
