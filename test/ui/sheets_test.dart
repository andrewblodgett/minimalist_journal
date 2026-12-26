// The overlays under the top bar: they take the keyboard from the entry behind
// them, the pickers' highlight, and trying themes on.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/look.dart';
import 'package:journal/ui/palette.dart';
import 'package:journal/ui/shell.dart';

import 'test_app.dart';

/// Let a sheet build and take the keyboard.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Future<AppState> _showOpenEntry(WidgetTester tester) async {
  final app = await showApp(tester, entries: [startedAgo(const Duration(hours: 1), 'Hello')]);
  await unlock(tester, app);
  app.openEntry(app.journal.entries.single);
  await _settle(tester);
  expect(app.editor.focus.hasFocus, isTrue);
  return app;
}

/// Run a command the way a person would: from the command palette.
Future<void> _runFromPalette(WidgetTester tester, String title) async {
  await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyP, shift: true));
  await _settle(tester);
  await tester.enterText(
    find.descendant(of: find.byType(CommandPicker), matching: find.byType(EditableText)),
    title,
  );
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _settle(tester);
}

/// The title of the row the highlight is on.
String _highlighted(WidgetTester tester) {
  final row = tester
      .widgetList<Container>(
        find.descendant(of: find.byType(CommandPicker), matching: find.byType(Container)),
      )
      .singleWhere((container) => container.color != null);
  return tester
      .widgetList<Text>(find.descendant(of: find.byWidget(row), matching: find.byType(Text)))
      .first
      .data!;
}

void main() {
  for (final (title, sheet) in const [
    ('Keyboard shortcuts', Sheet.cheatSheet),
    ('Delete this entry', Sheet.confirmDelete),
  ]) {
    testWidgets('"$title" takes the keyboard, and Esc gives it back', (tester) async {
      final app = await _showOpenEntry(tester);
      await _runFromPalette(tester, title);
      expect(app.shell.sheet, sheet);
      expect(app.editor.focus.hasFocus, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(app.shell.sheet, isNull);
      expect(app.editor.focus.hasFocus, isTrue);
    });
  }

  testWidgets('Tab stays among the delete question\'s buttons', (tester) async {
    final app = await _showOpenEntry(tester);
    app.confirmDelete();
    await _settle(tester);
    for (var presses = 0; presses < 5; presses++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(focused.findAncestorWidgetOfExactType<ConfirmDelete>(), isNotNull);
    }
    // The fifth press is back on the first button, "Keep it".
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    expect(app.shell.sheet, isNull);
    expect(app.journal.entries, hasLength(1));
  });

  testWidgets('the delete question counts one word as "1 word"', (tester) async {
    final app = await _showOpenEntry(tester);
    app.confirmDelete();
    await _settle(tester);
    expect(find.textContaining('1 word.'), findsOneWidget);
  });

  testWidgets('a pointer lying still leaves the highlight to the arrow keys', (tester) async {
    final app = await showApp(tester);
    app.shell.openSheet(Sheet.commands);
    await _settle(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 200));
    addTearDown(mouse.removePointer);
    await tester.pump();

    final reached = <String>{};
    for (var presses = 0; presses < 25; presses++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await _settle(tester);
      reached.add(_highlighted(tester));
    }
    expect(reached, hasLength(25), reason: 'each press moves on by one');

    await mouse.moveBy(const Offset(0, 1));
    await tester.pump();
    final lit = _highlighted(tester);
    await mouse.moveBy(const Offset(0, 30));
    await tester.pump();
    expect(_highlighted(tester), isNot(lit), reason: 'moving the pointer moves it too');
  });

  group('the theme picker', () {
    String shown(WidgetTester tester) =>
        Look.of(tester.element(find.byType(ThemePicker))).settings.theme;

    Future<(AppState, String)> tryNext(WidgetTester tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      final before = app.journal.settings.theme;
      app.shell.openSheet(Sheet.themes);
      await _settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(shown(tester), isNot(before));
      expect(app.journal.settings.theme, before, reason: 'only tried on');
      return (app, before);
    }

    testWidgets('keeps the theme picked', (tester) async {
      final (app, _) = await tryNext(tester);
      final tried = shown(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      expect(app.journal.settings.theme, tried);
      expect(app.shell.themePreview.value, isNull);
    });

    testWidgets('goes back when closed any other way', (tester) async {
      final (app, before) = await tryNext(tester);
      await tester.tapAt(const Offset(60, 700)); // outside it
      await _settle(tester);
      expect(app.shell.sheet, isNull);
      expect(app.shell.themePreview.value, isNull);
      expect(app.journal.settings.theme, before);

      app.shell.openSheet(Sheet.themes);
      await _settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.comma)); // to Settings
      await tester.pump();
      expect(app.shell.page, JournalPage.settings);
      expect(app.shell.themePreview.value, isNull);
      expect(app.journal.settings.theme, before);
    });
  });
}
