// Later notes, locking by itself, search filters, on this day, place names, and
// trackers that move together, as they work in the app.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show EditableText;
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/config.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/core/relations.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/auto_lock.dart';
import 'package:journal/ui/journal.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/numbers/relations.dart';
import 'package:journal/ui/shell.dart';

import 'test_app.dart';

const _mood = TrackerField(id: 'mood', label: 'Mood', kind: FieldKind.scale);
const _slept = TrackerField(id: 'slept', label: 'Slept well', kind: FieldKind.checkbox);

Entry _daysAgo(int days, String body, {Map<String, Object?>? trackers, Location? location}) {
  final now = DateTime.now();
  return Entry.create(
    body: body,
    at: Moment(now.subtract(Duration(days: days)), now.timeZoneOffset),
    trackers: trackers,
    location: location,
  );
}

Future<void> _open(WidgetTester tester, AppState app, Entry entry) async {
  app.openEntry(app.journal.entries.firstWhere((e) => e.id == entry.id));
  await tester.pump();
  await tester.pump();
}

Finder _fieldWithHint(String hint) =>
    find.byWidgetPredicate((widget) => widget is PlainField && widget.hint == hint);

const _noteHint = 'What do you think of it now?';

void main() {
  group('later notes', () {
    final old = _daysAgo(10, 'I will surely fail the exam.');
    final recent = _daysAgo(0, 'Still today.');

    testWidgets('a note is added under an old entry, dated, and leaves the text alone', (
      tester,
    ) async {
      final app = await showApp(tester, entries: [old, recent]);
      await unlock(tester, app);
      await _open(tester, app, recent);
      expect(_fieldWithHint(_noteHint), findsNothing, reason: 'it can still be changed itself');

      await _open(tester, app, old);
      expect(find.text('Add note'), findsNothing);
      await tester.enterText(_fieldWithHint(_noteHint), 'I passed.');
      await tester.pump();
      await tester.tap(find.text('Add note'));
      await tester.pump();

      final stored = app.journal.unlocked!.load(old.id);
      expect(stored.body, old.body);
      expect(stored.laterNotes.single.text, 'I passed.');
      expect(find.text('I passed.'), findsOneWidget);
      expect(app.editor.noteDraft.text, isEmpty);
    });

    testWidgets('a note being written is saved by leaving the entry', (tester) async {
      final app = await showApp(tester, entries: [old, recent]);
      await unlock(tester, app);
      await _open(tester, app, old);
      await tester.enterText(_fieldWithHint(_noteHint), 'Half a thought');
      await _open(tester, app, recent);
      expect(app.journal.unlocked!.load(old.id).laterNotes.single.text, 'Half a thought');
      expect(app.journal.unlocked!.load(recent.id).laterNotes, isEmpty);
      expect(app.editor.noteDraft.text, isEmpty);
    });

    testWidgets('a note can be taken back for a day', (tester) async {
      final now = Moment.now();
      final lastWeek = Moment(now.utc.subtract(const Duration(days: 7)), now.offset);
      final noted = old.copyWith(laterNotes: [LaterNote(lastWeek, 'old'), LaterNote(now, 'new')]);
      final app = await showApp(tester, entries: [noted]);
      await unlock(tester, app);
      await _open(tester, app, noted);
      await tester.ensureVisible(find.text('Remove'));
      await tester.tap(find.text('Remove'));
      await tester.pump();
      await tester.tap(find.text('Click again to remove it'));
      await tester.pump();
      expect(app.journal.unlocked!.load(old.id).laterNotes.single.text, 'old');
      expect(find.text('Remove'), findsNothing);
    });

    testWidgets('a note that could not be saved is kept and tried again', (tester) async {
      final app = await showApp(tester, entries: [old, recent]);
      await unlock(tester, app);
      await _open(tester, app, old);
      final folder = Directory(app.journal.vault!.entriesPath);
      final aside = folder.renameSync('${folder.path}-aside');
      File(folder.path).createSync();
      await tester.enterText(_fieldWithHint(_noteHint), 'Precious');
      expect(app.editor.save(), isFalse);
      await _open(tester, app, recent);
      expect(app.editor.entry!.id, old.id, reason: 'nothing else opens until it is saved');

      File(folder.path).deleteSync();
      aside.renameSync(folder.path);
      expect(app.editor.save(), isTrue);
      expect(app.journal.unlocked!.load(old.id).laterNotes.single.text, 'Precious');
    });

    testWidgets('search finds words in a note', (tester) async {
      final noted = old.copyWith(laterNotes: [LaterNote(Moment.now(), 'Zeugma.')]);
      final app = await showApp(tester, entries: [noted, recent]);
      await unlock(tester, app);
      app.searchAll();
      app.shell.sidebarQuery.text = 'zeugma';
      await tester.pumpAndSettle();

      expect(find.text('1 entry match'), findsOneWidget);
    });
  });

  group('locking by itself', () {
    testWidgets('locks once unused for as long as the settings say', (tester) async {
      final app = await showApp(tester);
      var now = DateTime(2026);
      var locks = 0;
      final autoLock = AutoLock(app.journal, lock: () => locks++, now: () => now);
      await unlock(tester, app);
      app.journal.changeConfig(app.journal.config.lockingWhenIdle(const Duration(minutes: 5)));

      now = now.add(const Duration(minutes: 4));
      autoLock.used();
      now = now.add(const Duration(minutes: 4));
      await tester.pump(AutoLock.checkEvery);
      expect(locks, 0, reason: 'used four minutes ago');
      now = now.add(const Duration(minutes: 1));
      await tester.pump(AutoLock.checkEvery);
      expect(locks, 1);

      app.journal.changeConfig(app.journal.config.lockingWhenIdle(null));
      await tester.pump(AutoLock.checkEvery * 3);
      expect(locks, 1, reason: 'turned off');
      autoLock.dispose();
    });

    testWidgets('locks when the computer sleeps, only if asked to', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      final sleeps = StreamController<void>();
      app.autoLock.listenForSleep(sleeps.stream);
      sleeps.add(null);
      await tester.pump();
      expect(app.journal.isLocked, isFalse);
      app.journal.changeConfig(app.journal.config.copyWith(lockOnSleep: true));
      sleeps.add(null);
      await tester.pump();
      expect(app.journal.isLocked, isTrue);
      app.autoLock.dispose();
    });

    testWidgets('locking saves the page, and closes what lists entries', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      app.editor.focus.requestFocus();
      await tester.pump();
      await typeInEditor(tester, app, 'Mid sentence');
      app.shell.openSheet(Sheet.quickOpen);
      await tester.pump();
      app.lock();
      await tester.pump();
      expect(app.shell.sheet, isNull);
      expect(app.editor.controller.text, isEmpty);
      await unlock(tester, app);
      expect(app.journal.entries.map((e) => e.body), contains('Mid sentence'));
    });

    testWidgets('locking leaves tracker answers on a page not yet begun', (tester) async {
      final app = await showApp(tester, form: const TrackerForm([_mood]));
      await unlock(tester, app);
      app.editor.setTracker('mood', 4);
      app.lock();
      expect(app.editor.trackers, {'mood': 4});
    });

    test('this computer remembers the choice', () {
      const config = Config(
        lockWhenIdle: Duration(minutes: 15),
        lockOnSleep: true,
        syncRepo: 'a/b',
      );
      for (final kept in [
        Config.fromJson(config.toJson()),
        config.copyWith(sidebarPinned: true),
        config.withoutSync(),
        config.withoutHome(),
      ]) {
        expect((kept.lockWhenIdle, kept.lockOnSleep), (const Duration(minutes: 15), true));
      }
      expect(config.lockingWhenIdle(null).lockWhenIdle, isNull);
      expect(config.withoutSync().syncing, isFalse);
    });
  });

  testWidgets('the sidebar takes filters, and says how it read them', (tester) async {
    final app = await showApp(
      tester,
      entries: [
        _daysAgo(1, 'A good day.', trackers: {'mood': 5}),
        _daysAgo(2, 'A bad day.', trackers: {'mood': 1}),
        _daysAgo(3, 'A bad night.', trackers: {'mood': 2}),
      ],
      form: const TrackerForm([_mood]),
    );
    await unlock(tester, app);
    app.searchAll();
    await tester.pumpAndSettle();
    expect(find.textContaining('mood>=3'), findsOneWidget, reason: 'the hint names your tracker');
    app.shell.sidebarQuery.text = 'mood<=2';
    await tester.pumpAndSettle();
    expect(find.text('Mood at most 2'), findsOneWidget);
    expect(find.text('2 entries match'), findsOneWidget);
    app.shell.sidebarQuery.text = 'night mood<=2';
    await tester.pumpAndSettle();
    expect(find.text('1 entry match'), findsOneWidget);
  });

  testWidgets('on this day lists earlier years, by key and by link', (tester) async {
    final today = DateTime.now();
    final lastYear = Moment.wall(today.year - 4, today.month, today.day, 12);
    final app = await showApp(
      tester,
      entries: [
        Entry.create(body: 'Four years ago.', at: lastYear),
        _daysAgo(40, 'Another day.'),
      ],
    );
    await unlock(tester, app);
    app.newEntry();
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyD, shift: true));
    await tester.pumpAndSettle();
    expect(find.textContaining('in earlier years'), findsOneWidget);
    expect(find.textContaining('Four years ago.'), findsOneWidget);
    expect(find.textContaining('Another day.'), findsNothing);

    await tester.tap(find.text('Show all'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Another day.'), findsOneWidget);
    await tester.tap(find.text('1 entry on this day in earlier years'));
    await tester.pumpAndSettle();
    expect(app.shell.listFilter, isA<OnThisDayFilter>());
  });

  testWidgets('the stamp names the town, once the towns are read', (tester) async {
    const boulder = Location(lat: 40.0076, lon: -105.2659, source: Location.home);
    final entry = _daysAgo(0, 'At the library.', location: boulder);
    final app = await showApp(tester, entries: [entry]);
    await unlock(tester, app);
    await _open(tester, app, entry);
    expect(find.text('40.0076, −105.2659 · home'), findsOneWidget);
    await tester.runAsync(app.placeNamer.load);
    await tester.pump();
    expect(find.text('Boulder, CO · home'), findsOneWidget);
  });

  testWidgets('what a scale means is written in Settings and shown in an entry', (tester) async {
    final app = await showApp(tester, form: const TrackerForm([_mood]));
    await unlock(tester, app);
    app.shell.showSettings(SettingsSection.trackers);
    await tester.pump();
    final meaning = find.byWidgetPredicate(
      (widget) => widget is BoxedField && (widget.hint ?? '').startsWith('What the numbers mean'),
    );
    await tester.enterText(
      find.descendant(of: meaning, matching: find.byType(EditableText)),
      '3 = an ordinary day ',
    );
    await tester.pump(formSaveDelay);
    expect(app.journal.form.fields.single.meaning, '3 = an ordinary day');

    app.showPage(JournalPage.write);
    await tester.pump();
    expect(find.text('3 = an ordinary day'), findsOneWidget);
  });

  testWidgets('trackers that move together are listed on Numbers', (tester) async {
    final random = math.Random(5);
    var slept = true;
    final entries = [
      for (var day = 120; day > 0; day--)
        _daysAgo(
          day,
          'Day $day.',
          trackers: {
            'mood': (slept ? 4 : 2) + random.nextInt(2),
            if (slept = random.nextBool()) 'slept': true,
          },
        ),
    ];
    final app = await showApp(tester, entries: entries, form: const TrackerForm([_slept, _mood]));
    await unlock(tester, app);
    app.showPage(JournalPage.numbers);
    await settleReport(tester, app);
    expect(
      find.text('On days with “Slept well” checked, “Mood” tends to be higher the next day.'),
      findsOneWidget,
    );
  });

  test('a relation is put in words for each kind of tracker', () {
    Relation relation(TrackerField first, TrackerField second, double rho, int lag) =>
        Relation(first: first, second: second, lag: lag, rho: rho, p: 0.001, days: 100);
    expect(
      describeRelation(relation(_mood, _slept, -0.4, 0)),
      'When “Mood” is higher, “Slept well” is checked less often that day.',
    );
  });
}
