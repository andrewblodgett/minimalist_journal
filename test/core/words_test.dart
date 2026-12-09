import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/words.dart';

/// The real word list, as the app bundles it.
final english = Lexicon.parse(File('assets/words/english.txt').readAsStringSync());

void main() {
  group('the word list', () {
    test('reads levels, spellings and prefixes', () {
      final lexicon = Lexicon.parse('@127\nthe\n@300\nMonday\nNASA\nmonth\n@400\nthere\n');
      expect(lexicon.length, 5);
      expect(lexicon.spelling('monday'), 'Monday');
      expect(lexicon.frequency('the'), closeTo(0.0537, 0.0001)); // 10^-1.27
      expect(lexicon.frequency('nope'), 0);
      expect(lexicon.startingWith('th').toList(), ['the', 'there']);
      expect(lexicon.startingWith('mon').toList(), ['monday', 'month']);
    });

    test('the bundled list is ranked and leaves out common slips', () {
      expect(english.length, greaterThan(70000));
      expect(english.frequency('the'), greaterThan(english.frequency('cat')));
      for (final word in ['the', "don't", 'journaling', 'ok']) {
        expect(english.contains(word), isTrue, reason: word);
      }
      for (final slip in ['teh', 'dont', 'alot', 'recieve', 'definately']) {
        expect(english.contains(slip), isFalse, reason: slip);
      }
      expect(english.spelling('i'), 'I');
      expect(english.spelling('sam'), 'Sam', reason: "a name's capitals before an acronym's");
    });
  });

  group('slips', () {
    test('neighbouring keys are the ones around a letter', () {
      expect(keyNeighbours['s'], {'w', 'e', 'a', 'd', 'z', 'x'});
      expect(keyNeighbours['p'], {'o', 'l'});
    });

    test('rank a missed apostrophe and a swap above an unrelated letter', () {
      final slips = slipsFrom('dont');
      expect(slips["don't"], 1);
      expect(slipsFrom('teh')['the'], 0.1);
      expect(slipsFrom('cat')['bat'], lessThan(slipsFrom('cat')['vat']!)); // v is next to c
    });
  });

  group('spelling', () {
    final model = LanguageModel(english);

    test('knows words, possessives, hyphenations and capitals', () {
      for (final word in [
        'the',
        'The',
        'THE',
        "dog's",
        "James's",
        'well-known',
        'Monday',
        'OK',
        'ok',
      ]) {
        expect(model.knows(word), isTrue, reason: word);
      }
      for (final word in ['teh', 'monday', 'i', 'recieve', 'wellknwn']) {
        expect(model.knows(word), isFalse, reason: word);
      }
    });

    test('fixes plain slips as you type', () {
      String? fix(String typed, {bool startsSentence = false}) =>
          model.plainFix(typed, startsSentence: startsSentence);
      expect(fix('teh'), 'the');
      expect(fix('Teh', startsSentence: true), 'The');
      expect(fix('dont'), "don't");
      expect(fix('i'), 'I');
      expect(fix('im'), "I'm");
      expect(fix('Im', startsSentence: true), "I'm");
      expect(fix("i'm"), "I'm");
      expect(fix('recieve'), 'receive');
      expect(fix('definately'), 'definitely');
      expect(fix('monday'), 'Monday');
    });

    test('leaves alone what it cannot be sure of', () {
      String? fix(String typed, {bool startsSentence = false}) =>
          model.plainFix(typed, startsSentence: startsSentence);
      expect(fix('the'), isNull, reason: 'a word');
      expect(fix('fo'), isNull, reason: 'too short to judge');
      expect(fix('Jakob'), isNull, reason: 'a name, mid-sentence');
      expect(fix('TEH'), isNull, reason: 'shouting');
      expect(fix('xqzv'), isNull, reason: 'nothing near it');
    });

    test('suggests likely words for an unknown one', () {
      expect(model.suggestions('beautful'), contains('beautiful'));
      expect(model.suggestions('Freind').first, 'Friend');
      expect(model.suggestions('wierd').take(2), contains('weird'));
    });

    test('a word you accept is left alone for the session', () {
      final model = LanguageModel(english);
      expect(model.plainFix('teh', startsSentence: false), 'the');
      model.accept('teh');
      expect(model.knows('teh'), isTrue);
      expect(model.plainFix('teh', startsSentence: false), isNull);
    });
  });

  group('learning from entries', () {
    test('counts words, the entries using them, and phrases', () {
      final usage = Usage.learn([
        'We went to the lake. Then we went to the lake again!',
        'We went to the market, and then home.',
      ]);
      expect(usage.uses('went'), 3);
      expect(usage.entriesWith('lake'), 1);
      expect(usage.following('went to'), {'the': 3});
      expect(usage.following('the'), {'lake': 2});
      // Punctuation ends a phrase: "market, and" is not a pair.
      expect(usage.following('market'), isEmpty);
    });

    test('a word used in two entries becomes yours, unless it is a slip', () {
      final usage = Usage.learn([
        'Kayla came over. teh cat slept.',
        'Kayla and I made dinner. ${'the ' * 40}teh end.',
      ]);
      final model = LanguageModel(english, usage);
      expect(model.knows('Kayla'), isTrue);
      expect(model.knows('teh'), isFalse, reason: 'used far less than "the"');
    });

    test('completes a word from your entries and English, and goes on with your phrases', () {
      final usage = Usage.learn([
        for (var i = 0; i < 4; i++) 'After work I went to the climbing gym with Sam.',
      ]);
      final model = LanguageModel(english, usage);

      final word = model.complete(['the'], 'clim');
      expect(word?.word, 'climbing');
      expect(word?.following, ['gym', 'with', 'Sam']);
      expect(word?.after('clim'), 'bing gym with Sam');

      final next = model.complete(['went', 'to'], '');
      expect(next?.word, 'the');

      expect(model.complete([], 'c'), isNull, reason: 'one letter is too little to go on');
      expect(model.complete(['the'], 'climbing'), isNull, reason: 'already finished');
    });

    test('offers nothing it is unsure of', () {
      final model = LanguageModel(english);
      expect(model.complete([], 'co'), isNull, reason: 'could, come, course…');
      expect(model.complete(['the'], ''), isNull, reason: 'no phrases learned');
    });
  });

  test('finds words, phrases and sentence starts', () {
    const text = 'Hello there. "Well," she said';
    final found = words(text);
    expect([for (final w in found) w.text], ['Hello', 'there', 'Well', 'she', 'said']);
    expect([for (final w in found) w.joinsPrevious], [false, true, false, false, true]);
    expect(startsSentence(text, found[2].start), isTrue);
    expect(startsSentence(text, found[3].start), isFalse);
    expect(startsSentence(text, 0), isTrue);
  });
}
