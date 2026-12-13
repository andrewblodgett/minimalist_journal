// Search by meaning in the app, with a stand-in for the model: what gets
// embedded and when, the sealed cache, failures, the sidebar's "Close in
// meaning" list, the entries related to an open one, and the setting. (test/core/meaning_test.dart covers the
// index; test/core/search_model_test.dart the model itself.)

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Row;
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/config.dart';
import 'package:journal/core/dates.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/meaning.dart';
import 'package:journal/core/vault.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/journal.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/meaning_search.dart';
import 'package:journal/ui/shell.dart';
import 'package:journal/ui/widgets.dart' show Toggle;

import 'test_app.dart';

/// A stand-in for the model: each paragraph points along the topic its words
/// belong to, so these lists decide what is close in meaning.
class TopicModel implements Embedding {
  static const topics = [
    ['work', 'job', 'office', 'deadline'],
    ['river', 'water', 'swim'],
    ['soup', 'dinner', 'cook'],
  ];

  /// How many texts it has been asked to embed.
  int texts = 0;

  Float32List vectorOf(String text) {
    final vector = Float32List(topics.length + 1);
    for (final word in RegExp(r'\p{L}+', unicode: true).allMatches(text.toLowerCase())) {
      for (final (axis, words) in topics.indexed) {
        if (words.any(word[0]!.startsWith)) vector[axis]++;
      }
    }
    if (vector.every((value) => value == 0)) vector[topics.length] = 1; // about none of them
    final length = sqrt(vector.fold(0.0, (sum, value) => sum + value * value));
    for (var i = 0; i < vector.length; i++) {
      vector[i] /= length;
    }
    return vector;
  }

  @override
  Future<EntryVectors> text(String text) async {
    texts++;
    final starts = [0, for (final gap in '\n\n'.allMatches(text)) gap.end];
    final ends = [...starts.skip(1), text.length];
    return EntryVectors(textKey(text), starts, [
      for (var i = 0; i < starts.length; i++) vectorOf(text.substring(starts[i], ends[i])),
    ]);
  }

  @override
  Future<Float32List> query(String query) async => vectorOf(query);

  @override
  void close() {}
}

final work = Entry.create(body: 'Work was fine today.');
final deadline = Entry.create(body: 'Cooked soup tonight.\n\nThe office deadline wore me down.');
final river = Entry.create(body: 'We walked by the river.');

void main() {
  group('in the background', () {
    late Journal journal;

    setUp(() async {
      final folder = Directory.systemTemp.createTempSync('journal-meaning-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final vault = await Vault.create('${folder.path}/vault', passphrase, kdf: quickKdf);
      for (final entry in [work, deadline, river]) {
        vault.save(entry);
      }
      journal = Journal(
        places: Places(
          data: folder.path,
          config: '${folder.path}/config',
          cache: '${folder.path}/cache',
        ),
        bundledPrompts: '',
        whereAmI: () async => null,
      );
      addTearDown(journal.dispose);
    });

    MeaningSearch searchWith(Future<Embedding> Function(String folder) startWorker) {
      final folder = Directory.systemTemp.createTempSync('journal-model-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final meaning = MeaningSearch(
        journal,
        modelFolder: standInModelFolder(folder.path),
        startWorker: startWorker,
      );
      addTearDown(meaning.dispose);
      return meaning;
    }

    Future<void> settled(MeaningSearch meaning) async {
      for (var waited = 0; !meaning.ready || meaning.indexing; waited++) {
        if (waited > 400) fail('never settled: ${meaning.status}');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('reads each entry once, keeping what it learned sealed between unlocks', () async {
      final model = TopicModel();
      final meaning = searchWith((_) async => model);
      expect(meaning.status, 'Ready when the journal is unlocked.');

      await journal.unlock(passphrase);
      await settled(meaning);
      expect(model.texts, 3);
      expect(meaning.status, 'Ready: 3 entries read.');
      expect((await meaning.search('my job')).map((m) => m.entryId), {work.id, deadline.id});

      final cache = Directory(journal.places.cache)
          .listSync()
          .whereType<File>()
          .singleWhere((file) => file.uri.pathSegments.last.startsWith('meaning-'));
      expect(cache.path, endsWith('.sealed'));
      expect(String.fromCharCodes(cache.readAsBytesSync()), isNot(contains(river.id)));

      journal.lock();
      expect(meaning.ready, isFalse, reason: 'locking drops the vectors');
      expect(await meaning.search('my job'), isEmpty);

      await journal.unlock(passphrase);
      await settled(meaning);
      expect(model.texts, 3, reason: 'the cache had them all');
      expect(await meaning.search('swimming'), [
        isA<MeaningMatch>().having((m) => m.entryId, 'entry', river.id),
      ]);
    });

    test('a model that fails says why, and is not tried again until the next unlock', () async {
      var starts = 0;
      final meaning = searchWith((_) async {
        starts++;
        throw StateError('no weights');
      });
      await journal.unlock(passphrase);
      for (var waited = 0; !meaning.status.contains('stopped'); waited++) {
        if (waited > 400) fail('never failed: ${meaning.status}');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(meaning.status, 'Search by meaning stopped: Bad state: no weights');
      expect(await meaning.search('my job'), isEmpty);

      journal.changeSettings(journal.settings.copyWith(checkSpelling: false));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(starts, 1);

      journal.lock();
      await journal.unlock(passphrase);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(starts, 2);
    });
  });

  group('on the pages', () {
    Future<void> searchFor(WidgetTester tester, AppState app, String query) async {
      await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyF, shift: true));
      await tester.pump(const Duration(milliseconds: 200)); // the sidebar slides out
      app.shell.sidebarQuery.text = query;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // the pause before asking
      await tester.pump();
    }

    testWidgets('entries close in meaning come after those with the words', (tester) async {
      final app = await showApp(
        tester,
        entries: [work, deadline, river],
        meaningModel: TopicModel(),
      );
      await unlock(tester, app);
      await settleMeaning(tester, app.meaning!);

      await searchFor(tester, app, 'work');
      expect(find.text('1 entry match · 1 close in meaning'), findsOneWidget);
      expect(find.text('CLOSE IN MEANING'), findsOneWidget);
      // Its preview starts at the paragraph that matched, under its full date.
      expect(find.text('…The office deadline wore me down.', findRichText: true), findsOneWidget);
      expect(find.text(plainDate(deadline.created.wall)), findsOneWidget);
      expect(find.text('We walked by the river.', findRichText: true), findsNothing);

      // The arrow keys go through the words' matches, then into the close ones.
      await press(tester, const Keystroke(LogicalKeyboardKey.arrowDown));
      await press(tester, const Keystroke(LogicalKeyboardKey.arrowDown));
      await press(tester, const Keystroke(LogicalKeyboardKey.enter));
      expect(app.editor.entry?.id, deadline.id);

      await searchFor(tester, app, 'my job');
      expect(find.text('None with these words · 2 close in meaning'), findsOneWidget);
      stopMeaning(app);
    });

    testWidgets('a search about nothing in the journal lists nothing', (tester) async {
      final app = await showApp(tester, entries: [work, river], meaningModel: TopicModel());
      await unlock(tester, app);
      await settleMeaning(tester, app.meaning!);

      await searchFor(tester, app, 'hello');
      expect(find.text('Nothing matches.'), findsOneWidget);
      expect(find.text('CLOSE IN MEANING'), findsNothing);
      stopMeaning(app);
    });

    testWidgets('entries close in meaning to the open one show only when asked for', (
      tester,
    ) async {
      final app = await showApp(
        tester,
        entries: [work, deadline, river],
        meaningModel: TopicModel(),
      );
      await unlock(tester, app);
      await settleMeaning(tester, app.meaning!);
      const related = Keystroke.ctrl(LogicalKeyboardKey.keyR, shift: true);
      final date = plainDate(work.created.wall); // the three share a day

      app.openEntry(work);
      await tester.pump();
      expect(find.textContaining('in meaning to'), findsNothing, reason: 'nothing until asked');

      await press(tester, related);
      await tester.pump(const Duration(milliseconds: 200)); // the sidebar slides out
      expect(find.text('1 entry close in meaning to $date'), findsOneWidget);
      // The deadline entry, from its passage nearest to work; not work itself,
      // nor the river.
      expect(find.text('…The office deadline wore me down.', findRichText: true), findsOneWidget);
      expect(find.text('We walked by the river.', findRichText: true), findsNothing);

      // The list has the keyboard, so Enter opens the entry.
      await press(tester, const Keystroke(LogicalKeyboardKey.enter));
      expect(app.editor.entry?.id, deadline.id);

      // Half of that one is about soup, so work, at 0.71, is under the floor.
      await press(tester, related);
      expect(find.text('Close in meaning to $date'), findsOneWidget);
      expect(find.text('Nothing else stands out as close.'), findsOneWidget);

      // Back in the text, the sidebar hides and takes the list with it.
      await press(tester, const Keystroke(LogicalKeyboardKey.escape));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(app.shell.sidebarShown, isFalse);
      expect(app.shell.listFilter, isNull);

      app.journal.changeSettings(app.journal.settings.copyWith(searchByMeaning: false));
      await tester.pump();
      await press(tester, related);
      expect(app.shell.listFilter, isNull, reason: 'search by meaning is off');
      stopMeaning(app);
    });

    testWidgets('Settings shows where it stands and can turn it off', (tester) async {
      final app = await showApp(
        tester,
        entries: [work, deadline, river],
        meaningModel: TopicModel(),
      );
      await unlock(tester, app);
      await settleMeaning(tester, app.meaning!);
      app.showPage(JournalPage.settings);
      await tester.pump();
      expect(find.textContaining('Ready: 3 entries read.'), findsOneWidget);

      final row = find.ancestor(of: find.text('Search by meaning'), matching: find.byType(Row));
      final toggle = find.descendant(of: row.first, matching: find.byType(Toggle));
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pump();
      expect(app.journal.settings.searchByMeaning, isFalse);
      expect(find.textContaining('Off.'), findsOneWidget);

      app.showPage(JournalPage.write);
      await tester.pump();
      await searchFor(tester, app, 'work');
      expect(find.text('CLOSE IN MEANING'), findsNothing);
      expect(find.text('1 entry match'), findsOneWidget);
      stopMeaning(app);
    });
  });
}
