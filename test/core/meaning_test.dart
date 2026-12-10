// Search by meaning without the model: float16 and 8-bit storage, cutting
// entries into passages, deciding what needs embedding, ranking, and the
// sealed cache. (test/core/search_model_test.dart covers the model itself.)

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/meaning.dart';
import 'package:journal/core/safetensors.dart';
import 'package:journal/core/wordpiece.dart';

/// A vector pointing along [axis] in a small space, which is all ranking needs.
Float32List _axis(int axis, {int size = 4}) => Float32List(size)..[axis] = 1;

void main() {
  group('float16', () {
    test('round-trips values float16 can hold, rounding ties to even', () {
      final exact = <double, int>{
        0.0: 0x0000,
        1.0: 0x3C00,
        -2.0: 0xC000,
        65504.0: 0x7BFF, // the largest finite value
        6.103515625e-05: 0x0400, // the smallest normal value
        5.960464477539063e-08: 0x0001, // the smallest subnormal value
      };
      for (final MapEntry(key: value, value: bits) in exact.entries) {
        expect(doubleToHalf(value), bits, reason: '$value');
        expect(halfToDouble(bits), value);
      }
      expect(doubleToHalf(0.1), 0x2E66);
      expect(doubleToHalf(1 + 1 / 2048), 0x3C00, reason: 'a tie rounds to the even neighbour');
      expect(doubleToHalf(1 + 3 / 2048), 0x3C02);
      expect(doubleToHalf(1e6), 0x7C00, reason: 'too large becomes infinity');
      expect(doubleToHalf(1e-9), 0x0000, reason: 'too small becomes zero');
    });
  });

  test('the compact form keeps every weight within half a step of its row', () {
    final random = Random(7);
    final matrix = Float32List.fromList([
      for (var i = 0; i < 6 * 8; i++) random.nextDouble() - 0.5,
    ]);
    final bias = Float32List.fromList([0.25, -1.5, 3, 0]);
    final file = Safetensors(
      {
        'w': Tensor([6, 8], matrix),
        'b': Tensor([4], bias),
      },
      metadata: {'pooling': 'mean'},
    );
    final read = Safetensors.read(file.writeCompact());

    expect(read.metadata['pooling'], 'mean');
    expect(read.tensors.keys, unorderedEquals(['w', 'b']), reason: 'the scales are folded in');
    expect(read['b'].values, bias);
    expect(read['w'].shape, [6, 8]);
    for (var row = 0; row < 6; row++) {
      final values = matrix.sublist(row * 8, row * 8 + 8);
      final step = values.map((v) => v.abs()).reduce(max) / 127;
      for (var i = 0; i < 8; i++) {
        expect(read['w'].values[row * 8 + i], closeTo(values[i], step / 2 + 1e-7));
      }
    }
  });

  group('passages', () {
    // A vocabulary in which every word is one token.
    final tokenizer = WordPiece([
      '[PAD]',
      '[UNK]',
      '[CLS]',
      '[SEP]',
      for (final word in 'one two three four five six seven eight nine ten'.split(' ')) word,
    ]);
    List<List<String>> words(List<Passage> passages) => [
      for (final passage in passages) [for (final id in passage.ids) _wordOf(tokenizer, id)],
    ];

    test('paragraphs are packed together while they fit', () {
      const text = 'one two\nthree four\n\nfive six';
      final passages = splitIntoPassages(tokenizer, text, maxTokens: 6);
      expect(words(passages), [
        ['[CLS]', 'one', 'two', 'three', 'four', '[SEP]'],
        ['[CLS]', 'five', 'six', '[SEP]'],
      ]);
      expect(passages.map((p) => p.start), [0, text.indexOf('five')]);
    });

    test('a paragraph too long for one passage is cut into pieces', () {
      const text = 'nine\none two three four five six seven';
      final passages = splitIntoPassages(tokenizer, text, maxTokens: 5);
      expect(words(passages), [
        ['[CLS]', 'nine', '[SEP]'],
        ['[CLS]', 'one', 'two', 'three', '[SEP]'],
        ['[CLS]', 'four', 'five', 'six', '[SEP]'],
        ['[CLS]', 'seven', '[SEP]'],
      ]);
    });

    test('a blank entry has no passages', () {
      expect(splitIntoPassages(tokenizer, ' \n\n  '), isEmpty);
    });
  });

  group('index', () {
    final river = Entry.create(body: 'the river');
    final work = Entry.create(body: 'the deadline');

    MeaningIndex indexOf(Map<Entry, List<Float32List>> vectors) => MeaningIndex('model', {
      for (final MapEntry(key: entry, value: passages) in vectors.entries)
        entry.id: EntryVectors(textKey(entry.body), [
          for (var i = 0; i < passages.length; i++) i * 10,
        ], passages),
    });

    test('an entry needs embedding when it is new or its text has changed', () {
      final index = indexOf({
        river: [_axis(0)],
      });
      final edited = river.copyWith(body: 'the river at night');
      expect(index.stale([river, work]).map((e) => e.id), [work.id]);
      expect(index.stale([edited]).map((e) => e.id), [river.id]);
    });

    test('ranks entries by their closest passage, leaving out those below the floor', () {
      final index = indexOf({
        river: [_axis(0), _axis(1)],
        work: [_axis(2)],
      });
      final query = Float32List.fromList([0, 0.8, 0.6, 0]);
      final ranked = index.rank(query);
      expect(ranked.map((m) => m.entryId), [river.id, work.id]);
      expect(ranked.first.score, closeTo(0.8, 1e-6));
      expect(ranked.first.passageStart, 10, reason: 'the second passage matched');
      expect(index.rank(query, floor: 0.7).map((m) => m.entryId), [river.id]);
      expect(index.rank(query, limit: 1), hasLength(1));
    });

    test('lists only entries that stand out from the median entry', () {
      // Twelve entries, all at 0.5 from the query but one at 0.9.
      final query = Float32List.fromList([1, 0]);
      Float32List at(double score) => Float32List.fromList([score, sqrt(1 - score * score)]);
      final alike = [for (var i = 0; i < 11; i++) Entry.create(body: 'entry $i')];
      final index = indexOf({
        for (final entry in alike) entry: [at(0.5)],
        river: [at(0.9)],
      });
      expect(index.rank(query, margin: 0.1).map((m) => m.entryId), [river.id]);

      final allAlike = indexOf({
        for (final entry in alike) entry: [at(0.5)],
      });
      expect(allAlike.rank(query, margin: 0.1), isEmpty, reason: 'nothing stands out');
      expect(
        allAlike.rank(query, margin: 0.1, medianFrom: 20),
        hasLength(10),
        reason: 'too few entries to trust the median; only the limit applies',
      );
    });

    test('an entry as a whole points between its passages, and can be left out', () {
      final index = indexOf({
        river: [_axis(0), _axis(1)],
        work: [_axis(1)],
      });
      final whole = index.entries[river.id]!.whole;
      expect(whole, [closeTo(sqrt1_2, 1e-6), closeTo(sqrt1_2, 1e-6), 0, 0]);

      final ranked = index.rank(whole, except: river.id);
      expect(ranked.map((m) => m.entryId), [work.id], reason: 'not the entry itself');
      expect(ranked.single.score, closeTo(sqrt1_2, 1e-6));
    });

    test('keepOnly forgets entries that are gone', () {
      final index = indexOf({
        river: [_axis(0)],
        work: [_axis(1)],
      })..keepOnly([work.id]);
      expect(index.entries.keys, [work.id]);
    });

    test('the cache opens with the same seed and model, and not otherwise', () {
      final seed = crypto.randomBytes(32);
      final index = indexOf({
        river: [_axis(0), _axis(3)],
      });
      final sealed = index.seal(seed);

      final opened = MeaningIndex.open(seed, sealed, 'model');
      expect(opened.entries[river.id]!.textKey, textKey(river.body));
      expect(opened.entries[river.id]!.starts, [0, 10]);
      expect(opened.entries[river.id]!.vectors, [_axis(0), _axis(3)]);

      expect(MeaningIndex.open(seed, sealed, 'another model').entries, isEmpty);
      expect(MeaningIndex.open(crypto.randomBytes(32), sealed, 'model').entries, isEmpty);
      expect(MeaningIndex.open(seed, [1, 2, 3], 'model').entries, isEmpty);
    });
  });
}

String _wordOf(WordPiece tokenizer, int id) => tokenizer.vocabulary[id];
