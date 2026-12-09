import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/config.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/core/vault.dart';
import 'package:journal/platform/window.dart';
import 'package:journal/ui/app.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/commands.dart';
import 'package:journal/ui/editor_session.dart';
import 'package:journal/ui/journal.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/map_view.dart';
import 'package:journal/ui/shell.dart';
import 'package:journal/ui/top_bar.dart';

/// Small Argon2id parameters keep tests quick; the format is the same.
final _quickKdf = crypto.KdfParams(
  salt: crypto.randomBytes(16),
  memoryKib: 256,
  iterations: 1,
  lanes: 1,
);

const _passphrase = 'correct horse';

/// The desktop app on a journal in a temporary folder (or on no journal at
/// all, as at first launch), shown in a 1200 × 800 window. The journal holds
/// [entries] (one about a river, unless given) and [form].
Future<AppState> _showApp(
  WidgetTester tester, {
  bool journalExists = true,
  List<Entry>? entries,
  TrackerForm form = const TrackerForm(),
}) async {
  final folder = Directory.systemTemp.createTempSync('journal-ui-');
  addTearDown(() => folder.deleteSync(recursive: true));
  final places = Places(
    data: folder.path,
    config: '${folder.path}/config',
    cache: '${folder.path}/cache',
  );
  if (journalExists) {
    await tester.runAsync(() async {
      final root = '${folder.path}/vault';
      final vault = await Vault.create(root, _passphrase, kdf: _quickKdf);
      for (final entry in entries ?? [Entry.create(body: 'An entry about the river.')]) {
        vault.save(entry);
      }
      saveForm(root, formsKeyFromSeed(vault.seed), form);
    });
  }
  final journal = Journal(
    places: places,
    bundledPrompts: 'What happened today?\n',
    environment: const {},
    whereAmI: () async => null,
  );
  final app = AppState(
    journal: journal,
    editor: EditorSession(journal),
    shell: Shell(),
    window: AppWindow(),
  );
  tester.view
    ..physicalSize = const Size(1200, 800)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(JournalApp(app: app));
  await tester.pump();
  return app;
}

Future<void> _unlock(WidgetTester tester, AppState app) async {
  await tester.runAsync(() => app.journal.unlock(_passphrase));
  await tester.pump();
}

/// Press [stroke] as a person would: modifiers down, the key, modifiers up.
Future<void> _press(WidgetTester tester, Keystroke stroke) async {
  final modifiers = [
    if (stroke.control) LogicalKeyboardKey.controlLeft,
    if (stroke.shift) LogicalKeyboardKey.shiftLeft,
    if (stroke.alt) LogicalKeyboardKey.altLeft,
  ];
  for (final modifier in modifiers) {
    await tester.sendKeyDownEvent(modifier);
  }
  await tester.sendKeyEvent(stroke.key);
  for (final modifier in modifiers.reversed) {
    await tester.sendKeyUpEvent(modifier);
  }
  await tester.pump();
}

Future<void> _pressBinding(WidgetTester tester, Binding binding) async {
  await _press(tester, binding.first);
  if (binding.second != null) await _press(tester, binding.second!);
}

/// What the top bar shows: where it is, and every piece of text in it.
String _describeTopBar(WidgetTester tester) {
  final bar = find.byType(TopBar);
  expect(bar, findsOneWidget);
  final texts = [
    for (final element in find.descendant(of: bar, matching: find.byType(Text)).evaluate())
      (element.widget as Text).data,
  ];
  return '${tester.getRect(bar)} $texts';
}

void main() {
  testWidgets('the top bar is the same on every page, locked or not', (tester) async {
    final app = await _showApp(tester);
    final seen = <String>{_describeTopBar(tester)};
    await _unlock(tester, app);
    for (final page in [...JournalPage.values, JournalPage.write]) {
      app.showPage(page);
      await tester.pump();
      seen.add(_describeTopBar(tester));
    }
    expect(seen, hasLength(1), reason: 'The bar changed: $seen');
  });

  testWidgets('first launch shows the same top bar too', (tester) async {
    await _showApp(tester, journalExists: false);
    expect(find.text('Start writing'), findsOneWidget);
    expect(_describeTopBar(tester), contains('[Write, Numbers, Settings, Jump to an entry…'));
  });

  testWidgets('every command answers to its keys, and only its own', (tester) async {
    final app = await _showApp(tester);
    await _unlock(tester, app);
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
      for (final binding in command.keys) {
        ran.clear();
        await _pressBinding(tester, binding);
        expect(ran, [command.id], reason: '${binding.label} should run ${command.id}');
      }
      for (final binding in command.textFieldKeys) {
        ran.clear();
        await _pressBinding(tester, binding);
        expect(ran, isEmpty, reason: '${binding.label} belongs to the text field');
      }
    }
    await tester.pump(autosaveDelay); // the text field's own keys edited the entry
  });

  testWidgets('keys change what the window shows', (tester) async {
    final app = await _showApp(tester);
    await _unlock(tester, app);

    await _press(tester, const Keystroke.ctrl(LogicalKeyboardKey.digit2));
    expect(app.shell.page, JournalPage.numbers);
    expect(find.text('Numbers'), findsWidgets);

    await _press(tester, const Keystroke.ctrl(LogicalKeyboardKey.comma));
    expect(app.shell.page, JournalPage.settings);

    await _press(tester, const Keystroke.ctrl(LogicalKeyboardKey.digit1));
    expect(app.shell.page, JournalPage.write);
    expect(app.shell.sidebarOpen, isTrue);
    await _press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyB));
    expect(app.shell.sidebarOpen, isFalse);

    final size = app.journal.settings.textSize;
    await _press(tester, const Keystroke.ctrl(LogicalKeyboardKey.equal));
    expect(app.journal.settings.textSize, size + 1);

    await _press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyK));
    expect(app.shell.pendingChord, 'Ctrl+K');
    await _press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyS));
    expect(app.shell.sheet, Sheet.cheatSheet);
    expect(find.text('ENTRIES'), findsOneWidget);
  });

  testWidgets('quick open finds an entry by its words and opens it', (tester) async {
    final app = await _showApp(tester);
    await _unlock(tester, app);
    await _press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyP));
    expect(app.shell.sheet, Sheet.quickOpen);
    await tester.enterText(find.byType(EditableText).last, 'river');
    await tester.pump();
    await _press(tester, const Keystroke(LogicalKeyboardKey.enter));
    expect(app.shell.sheet, isNull);
    expect(app.editor.controller.text, 'An entry about the river.');
  });

  testWidgets('the text sits in the middle of the window, and the whole page takes a click', (
    tester,
  ) async {
    final app = await _showApp(tester);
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
    final app = await _showApp(tester);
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
    final app = await _showApp(
      tester,
      entries: entries,
      form: const TrackerForm([slept, mood, ran, sky, note]),
    );
    await _unlock(tester, app);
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
    expect(app.shell.placeFilter?.ids, hasLength(3));
    expect(find.textContaining('3 entries near 40.0150'), findsOneWidget);
    await tester.tap(find.text('Show all'));
    await tester.pump();
    expect(app.shell.placeFilter, isNull);
  });
}
