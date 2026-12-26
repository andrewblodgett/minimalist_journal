// What the page does while you type: the top bar fades (if Settings says so)
// and the text's scrollbar stays out of sight until the mouse moves, and
// typewriter scrolling keeps the line being typed halfway down the pane.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/shell.dart';
import 'package:journal/ui/top_bar.dart';
import 'package:journal/ui/widgets.dart' show JournalScrollbar;

import 'test_app.dart';

/// How visible the top bar is, from 0 to 1.
double _barOpacity(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(
      find.descendant(of: find.byType(TopBar), matching: find.byType(AnimatedOpacity)).first,
    )
    .opacity;

final _hiddenScrollbars = find.byWidgetPredicate((w) => w is JournalScrollbar && w.hidden);

/// Type a whole line at once, as one keystroke would add a character.
Future<void> _typeLine(WidgetTester tester, AppState app, String line) async {
  final text = '${app.editor.controller.text}$line\n';
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    ),
  );
  await tester.pump(); // lays out the new line, then scrolls
  await tester.pump(const Duration(milliseconds: 200));
}

/// Let the autosave, two seconds after typing stops, happen before the test ends.
Future<void> _letItSave(WidgetTester tester) => tester.pump(const Duration(seconds: 3));

void main() {
  testWidgets('the top bar fades while you type, until the mouse moves', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    expect(_barOpacity(tester), 1);

    await typeInEditor(tester, app, 'Hello');
    expect(_barOpacity(tester), 0);
    expect(_hiddenScrollbars, findsOneWidget, reason: "the text's scrollbar is out of sight too");

    // Over the faded bar itself, which is outside the page.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 20));
    await mouse.moveTo(const Offset(610, 20));
    await tester.pump();
    expect(_barOpacity(tester), 1);
    expect(_hiddenScrollbars, findsNothing);

    app.journal.changeSettings(app.journal.settings.copyWith(fadeTopBar: false));
    await typeInEditor(tester, app, ' again');
    expect(app.editor.typing, isTrue);
    expect(_barOpacity(tester), 1, reason: 'Settings turned it off');
    await mouse.removePointer();
    await _letItSave(tester);
  });

  testWidgets('the top bar comes back on another page', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    await typeInEditor(tester, app, 'Hello');
    expect(_barOpacity(tester), 0);
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.comma));
    await tester.pump();
    expect(app.shell.page, JournalPage.settings);
    expect(_barOpacity(tester), 1);
  });

  group('typewriter scrolling', () {
    late AppState app;

    final pane = find
        .ancestor(of: find.byType(EditableText), matching: find.byType(SingleChildScrollView))
        .first;

    /// Where the caret's line is, as a fraction of the way down the pane.
    double caretHeight(WidgetTester tester) {
      final editor = tester.state<EditableTextState>(
        find.byWidgetPredicate((w) => w is EditableText && w.focusNode == app.editor.focus),
      );
      final text = editor.renderEditable;
      final caret = text.getLocalRectForCaret(app.editor.controller.selection.extent);
      final rect = tester.getRect(pane);
      return (text.localToGlobal(caret.center).dy - rect.top) / rect.height;
    }

    double scrolled(WidgetTester tester) =>
        tester.widget<SingleChildScrollView>(pane).controller!.offset;

    testWidgets('keeps the line being typed halfway down the pane', (tester) async {
      app = await showApp(tester);
      await unlock(tester, app);
      app.journal.changeSettings(app.journal.settings.copyWith(typewriter: true));
      await tester.pump();

      // Near the top of an entry the text cannot scroll down any further, so
      // the line sits higher.
      await _typeLine(tester, app, 'The first line.');
      expect(caretHeight(tester), lessThan(0.5));
      expect(scrolled(tester), 0);

      for (var line = 2; line <= 40; line++) {
        await _typeLine(tester, app, 'Line $line of a long entry.');
        if (line >= 20) expect(caretHeight(tester), closeTo(0.5, 0.03), reason: 'line $line');
      }

      // Turned off, the page stays put and the line moves down again.
      app.journal.changeSettings(app.journal.settings.copyWith(typewriter: false));
      final before = scrolled(tester);
      for (var line = 41; line <= 45; line++) {
        await _typeLine(tester, app, 'Line $line of a long entry.');
      }
      expect(scrolled(tester), before);
      expect(caretHeight(tester), greaterThan(0.65));
      await _letItSave(tester);
    });
  });
}
