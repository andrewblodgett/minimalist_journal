import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/config.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/vault.dart';
import 'package:journal/platform/window.dart';
import 'package:journal/ui/app.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/commands.dart';
import 'package:journal/ui/editor_session.dart';
import 'package:journal/ui/journal.dart';
import 'package:journal/ui/keys.dart';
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
/// all, as at first launch), shown in a 1200 × 800 window.
Future<AppState> _showApp(WidgetTester tester, {bool journalExists = true}) async {
  final folder = Directory.systemTemp.createTempSync('journal-ui-');
  addTearDown(() => folder.deleteSync(recursive: true));
  final places = Places(
    data: folder.path,
    config: '${folder.path}/config',
    cache: '${folder.path}/cache',
  );
  if (journalExists) {
    await tester.runAsync(() async {
      final vault = await Vault.create('${folder.path}/vault', _passphrase, kdf: _quickKdf);
      vault.save(Entry.create(body: 'An entry about the river.'));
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
}
