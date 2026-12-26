import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/capture.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/core/settings.dart';
import 'package:journal/core/vault.dart';
import 'package:journal/ui/commands.dart';
import 'package:journal/ui/editor_session.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/look.dart';
import 'package:journal/ui/map_view.dart';
import 'package:journal/ui/qr_view.dart';
import 'package:journal/ui/shell.dart';
import 'package:journal/ui/top_bar.dart';
import 'package:journal/ui/widgets.dart' show Button;

import 'test_app.dart';

/// What the top bar shows: where it is, and every piece of text in it.
/// The bar's place and words, leaving out its status, which changes by
/// design: it says how sync went, or that the journal is locked.
String _describeTopBar(WidgetTester tester) {
  final bar = find.byType(TopBar);
  expect(bar, findsOneWidget);
  final texts = [
    for (final element in find.descendant(of: bar, matching: find.byType(Text)).evaluate())
      (element.widget as Text).data,
  ]..removeWhere((text) => text == null || text.isEmpty || text == _lockedStatus);
  return '${tester.getRect(bar)} $texts';
}

const _lockedStatus = 'locked';
final _barSaysLocked = find.descendant(of: find.byType(TopBar), matching: find.text(_lockedStatus));

void main() {
  testWidgets('the top bar is the same on every page, locked or not', (tester) async {
    final app = await showApp(tester);
    expect(_barSaysLocked, findsOneWidget);
    final seen = <String>{_describeTopBar(tester)};
    await unlock(tester, app);
    expect(_barSaysLocked, findsNothing);
    for (final page in [...JournalPage.values, JournalPage.write]) {
      app.showPage(page);
      await tester.pump();
      seen.add(_describeTopBar(tester));
    }
    expect(seen, hasLength(1), reason: 'The bar changed: $seen');
  });

  testWidgets('first launch shows the same top bar too', (tester) async {
    await showApp(tester, journalExists: false);
    expect(find.text('Start writing'), findsOneWidget);
    expect(_describeTopBar(tester), contains('[Write, Numbers, Settings, Jump to an entry…'));
  });

  testWidgets('every command answers to its keys, and only its own', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    app.openEntry(app.journal.entries.first);
    app.editor.openFind(); // so the find commands are available
    app.editor.focus.requestFocus();
    await tester.pump();

    // Record what runs instead of running it, so every command sees the same state.
    final ran = <String>[];
    for (final (index, command) in app.commands.indexed) {
      app.commands[index] = Command(
        id: command.id,
        title: command.title,
        group: command.group,
        keys: command.keys,
        textFieldKeys: command.textFieldKeys,
        available: command.available,
        run: command.run == null ? null : () => ran.add(command.id),
      );
    }

    for (final command in app.commands) {
      // Commands for a passing moment (a suggestion showing, a fix just made)
      // are tried in writing_aids_test.dart, where that moment is set up.
      final keys = command.isAvailable ? command.keys : const <Binding>[];
      for (final binding in keys) {
        ran.clear();
        await pressBinding(tester, binding);
        expect(ran, [command.id], reason: '${binding.label} should run ${command.id}');
      }
      for (final binding in command.textFieldKeys) {
        ran.clear();
        await pressBinding(tester, binding);
        expect(ran, isEmpty, reason: '${binding.label} belongs to the text field');
      }
    }
    await tester.pump(autosaveDelay); // the text field's own keys edited the entry
  });

  testWidgets('keys change what the window shows', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);

    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.digit2));
    expect(app.shell.page, JournalPage.numbers);
    expect(find.text('Numbers'), findsWidgets);

    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.comma));
    expect(app.shell.page, JournalPage.settings);

    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.digit1));
    expect(app.shell.page, JournalPage.write);
    expect(app.shell.sidebarPinned, isFalse);
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyB));
    expect(app.shell.sidebarPinned, isTrue);
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyB));
    expect(app.shell.sidebarPinned, isFalse);

    final size = app.journal.settings.textSize;
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.equal));
    expect(app.journal.settings.textSize, size + 1);

    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyK));
    expect(app.shell.pendingChord, 'Ctrl+K');
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyS));
    expect(app.shell.sheet, Sheet.cheatSheet);
    expect(find.text('ENTRIES'), findsOneWidget);
  });

  testWidgets('quick open finds an entry by its words and opens it', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyP));
    expect(app.shell.sheet, Sheet.quickOpen);
    await tester.enterText(find.byType(EditableText).last, 'river');
    await tester.pump();
    await press(tester, const Keystroke(LogicalKeyboardKey.enter));
    expect(app.shell.sheet, isNull);
    expect(app.editor.controller.text, 'An entry about the river.');
  });

  testWidgets('the text sits in the middle of the window, and the whole page takes a click', (
    tester,
  ) async {
    final app = await showApp(tester);
    tester.view.physicalSize = const Size(1800, 800);
    final settings = app.journal.settings;
    app.journal.changeSettings(settings.copyWith(textSize: 14, columnWidth: 45));
    app.editor.controller.text = 'first line\nsecond line';
    await tester.pump();

    final text = find.byWidgetPredicate(
      (widget) => widget is EditableText && widget.controller == app.editor.controller,
    );
    final box = tester.getRect(text);
    expect(box.center.dx, moreOrLessEquals(900, epsilon: 1), reason: 'centred on the window');

    final line = box.height / 2;
    TextSelection selection() => app.editor.controller.selection;
    await tester.tapAt(Offset(box.left - 30, box.top + line * 1.5));
    expect(selection(), const TextSelection.collapsed(offset: 11), reason: 'start of line two');
    await tester.tapAt(Offset(box.right + 30, box.top + line * 0.5));
    expect(selection(), const TextSelection.collapsed(offset: 10), reason: 'end of line one');
    await tester.tapAt(Offset(box.right + 30, box.bottom + 150));
    expect(selection(), const TextSelection.collapsed(offset: 22), reason: 'end of the text');
    expect(app.editor.focus.hasFocus, isTrue);
    app.editor.save(); // and so end the autosave timer
  });

  testWidgets('the Unlock link on a locked page leads to the passphrase', (tester) async {
    final app = await showApp(tester);
    app.showPage(JournalPage.numbers);
    await tester.pump();
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    await tester.pump();
    expect(app.shell.page, JournalPage.write);
    expect(app.unlockFocus.hasFocus, isTrue);
  });

  testWidgets('the Numbers page counts, summarizes trackers, and maps places', (tester) async {
    const slept = TrackerField(id: 'slept', label: 'Slept well', kind: FieldKind.checkbox);
    const mood = TrackerField(id: 'mood', label: 'Mood', kind: FieldKind.scale);
    const ran = TrackerField(id: 'ran', label: 'Ran', kind: FieldKind.number, unit: 'km');
    const sky = TrackerField(
      id: 'sky',
      label: 'Weather',
      kind: FieldKind.choice,
      options: ['sun', 'rain'],
    );
    const note = TrackerField(id: 'note', label: 'Note', kind: FieldKind.text);
    const boulder = Location(lat: 40.015, lon: -105.2705, source: Location.gps);
    final now = DateTime.now();
    final entries = [
      for (var day = 1; day <= 6; day++)
        Entry.create(
          body: 'Walked by the river and thought about the river again, day $day.',
          at: Moment(now.subtract(Duration(days: day)), now.timeZoneOffset),
          location: day.isEven ? boulder : null,
          trackers: {'slept': day.isOdd, 'mood': day % 5 + 1, 'ran': day * 1.5, 'sky': 'sun'},
        ),
      Entry.create(body: 'Rain all day.', trackers: {'sky': 'rain', 'note': 'umbrella'}),
    ];
    final app = await showApp(
      tester,
      entries: entries,
      form: const TrackerForm([slept, mood, ran, sky, note]),
    );
    await unlock(tester, app);
    app.showPage(JournalPage.numbers);
    await tester.pump();
    for (var i = 0; i < 300 && app.reports.updating; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(app.reports.updating, isFalse, reason: 'the report never arrived');
    expect(find.text('THE LAST YEAR'), findsOneWidget);
    for (final field in ['Slept well', 'Mood', 'Ran', 'Weather', 'Note']) {
      expect(find.text(field), findsOneWidget);
    }
    expect(find.text('43%'), findsOneWidget, reason: 'slept well on 3 of the 7 days since');

    // The three entries with coordinates are one dot, in the middle of the map
    // it opens fitted to them. Clicking it lists them alone in the sidebar.
    final map = find.byType(MapView);
    await tester.ensureVisible(map);
    await tester.pump();
    await tester.tapAt(tester.getCenter(map));
    await tester.pump();
    await tester.pump();
    expect(app.shell.page, JournalPage.write);
    expect((app.shell.listFilter! as PlaceFilter).ids, hasLength(3));
    expect(find.textContaining('3 entries near 40.0150'), findsOneWidget);
    await tester.tap(find.text('Show all'));
    await tester.pump();
    expect(app.shell.listFilter, isNull);
  });

  testWidgets('Settings shows a pairing code for this journal only after a click', (tester) async {
    final app = await showApp(tester, syncRepo: 'me/journal-sync');
    await unlock(tester, app);
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.comma));
    expect(find.byType(QrView), findsNothing);

    final show = find.text('Show the pairing code');
    await tester.ensureVisible(show);
    await tester.pump();
    await tester.tap(show);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero)); // the token lookup
    await tester.pump();

    final code = PairingCode.parse(tester.widget<QrView>(find.byType(QrView)).text);
    expect(code.repo, 'me/journal-sync');
    expect(code.token, syncToken);
    expect(code.keyDigest, publicKeyDigest(app.journal.unlocked!.publicKey));
    expect(code.formsKey, formsKeyFromSeed(app.journal.unlocked!.seed));

    await tester.tap(find.text('Hide the code'));
    await tester.pump();
    expect(find.byType(QrView), findsNothing);
    await tester.pumpWidget(const SizedBox());
    app.journal.dispose(); // stops the sync timers
  });

  testWidgets('the bar does not say "locked" before there is a journal', (tester) async {
    await showApp(tester, journalExists: false);
    expect(find.text('locked'), findsNothing);
  });

  testWidgets('locking clears what was searched for', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    app.shell.sidebarQuery.text = 'river';
    app.editor
      ..openFind()
      ..setFindQuery('river');
    app.lock();
    await tester.pump();
    expect(app.shell.sidebarQuery.text, isEmpty);
    expect(app.editor.findQuery, isEmpty);
  });

  testWidgets('a button with a tooltip shows it under the pointer', (tester) async {
    await showApp(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1170, 20));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(1178, 20));
    await tester.pump();
    expect(find.text('Close'), findsOneWidget);
    await mouse.moveTo(const Offset(600, 400));
    await tester.pump();
    expect(find.text('Close'), findsNothing);
  });

  testWidgets('a disabled primary button can be read', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: LookScope(
          look: Look(const Settings()),
          child: const Center(child: Button('Unlocking…', primary: true, onTap: null)),
        ),
      ),
    );
    final ground = Look(const Settings()).colors.ground;
    expect(tester.widget<Text>(find.text('Unlocking…')).style!.color, isNot(ground));
  });
}
