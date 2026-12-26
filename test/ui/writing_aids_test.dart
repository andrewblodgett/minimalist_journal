import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/shell.dart';
import 'package:journal/ui/writing_aids.dart';

import 'test_app.dart';

/// Entries that make "the climbing gym with Sam" a phrase you often write.
final _climbing = [
  for (var i = 0; i < 4; i++) Entry.create(body: 'After work I went to the climbing gym with Sam.'),
];

/// The journal unlocked, and a blank page in the editor.
Future<AppState> _write(WidgetTester tester, {List<Entry>? entries}) async {
  final app = await showApp(tester, writingAids: true, entries: entries);
  await unlock(tester, app);
  app.newEntry();
  app.editor.focus.requestFocus();
  await tester.pump();
  return app;
}

/// Save, and let the entries be learned again, so no timer is left running.
Future<void> _finish(WidgetTester tester, AppState app) async {
  app.editor.save();
  await tester.pump(WordKnowledge.relearnAfter);
}

String _text(AppState app) => app.editor.controller.text;

Finder _editor(AppState app) =>
    find.byWidgetPredicate((w) => w is EditableText && w.controller == app.editor.controller);

/// The text as the editor draws it, the suggestion included.
String _drawn(WidgetTester tester, AppState app) => app.editor.controller
    .buildTextSpan(context: tester.element(_editor(app)), withComposing: false)
    .toPlainText();

/// The words the editor draws with a wavy underline.
List<String> _underlined(WidgetTester tester, AppState app) {
  final drawn = app.editor.controller.buildTextSpan(
    context: tester.element(_editor(app)),
    withComposing: false,
  );
  return [
    for (final piece in drawn.children ?? const <InlineSpan>[])
      if (piece is TextSpan && piece.style?.decorationStyle == TextDecorationStyle.wavy)
        piece.text!,
  ];
}

void main() {
  testWidgets('a plain slip is fixed after its word, and Backspace puts it back', (tester) async {
    final app = await _write(tester);
    await typeInEditor(tester, app, 'Yesterday i saw teh');
    expect(_text(app), 'Yesterday I saw teh');
    await typeInEditor(tester, app, ' ');
    expect(_text(app), 'Yesterday I saw the ');

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(_text(app), 'Yesterday I saw teh', reason: 'as typed, less the space');
    await typeInEditor(tester, app, ' film, dont.\n');
    expect(
      _text(app),
      "Yesterday I saw teh film, don't.\n",
      reason: 'a word put back is left alone; punctuation waits for the space',
    );
    await _finish(tester, app);
  });

  testWidgets('Ctrl+Z straight after a fix undoes only the fix', (tester) async {
    final app = await _write(tester);
    await typeInEditor(tester, app, 'I dont ');
    expect(_text(app), "I don't ");
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyZ));
    expect(_text(app), 'I dont ');
    expect(app.editor.aids.canUndoFix, isFalse, reason: 'the next Ctrl+Z is the usual undo');
    await _finish(tester, app);
  });

  testWidgets('names, capitals and addresses are left alone', (tester) async {
    final app = await _write(tester);
    const typed = 'Met Jakob at github.com/teh, and said TEH twice. ';
    await typeInEditor(tester, app, typed);
    expect(_text(app), typed);
    expect(_underlined(tester, app), isNot(contains('teh')));
    expect(_underlined(tester, app), isNot(contains('TEH')));
    await _finish(tester, app);
  });

  testWidgets('an unsure word is underlined once the caret leaves it, and Ctrl+. fixes it', (
    tester,
  ) async {
    final app = await _write(tester);
    await typeInEditor(tester, app, 'Our new adress');
    expect(_underlined(tester, app), isEmpty, reason: 'it may not be finished');
    await typeInEditor(tester, app, ' is');
    expect(_text(app), 'Our new adress is', reason: 'address or dress: too close to call');
    expect(_underlined(tester, app), ['adress']);

    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.period));
    await tester.pump(); // the menu takes the keys
    expect(find.byType(FixMenu), findsOneWidget);
    expect(find.text('address'), findsOneWidget);
    expect(find.text('Leave it'), findsOneWidget);
    expect(app.editor.aids.offer!.fixes.first, 'address');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(_text(app), 'Our new address is');
    expect(find.byType(FixMenu), findsNothing);
    expect(app.editor.focus.hasFocus, isTrue);
    expect(app.editor.controller.selection.baseOffset, _text(app).length);
    expect(_underlined(tester, app), isEmpty);
    await _finish(tester, app);
  });

  testWidgets('a right-click on an underlined word offers its fixes', (tester) async {
    final app = await _write(tester);
    await typeInEditor(tester, app, 'Not sure wich one.');
    expect(_underlined(tester, app), ['wich']);

    final text = tester.state<EditableTextState>(_editor(app)).renderEditable;
    final word = text
        .getBoxesForSelection(const TextSelection(baseOffset: 9, extentOffset: 13))
        .first
        .toRect();
    await tester.tapAt(
      text.localToGlobal(word.center),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(find.text('which'), findsOneWidget);
    expect(find.text('Leave it'), findsOneWidget);
    expect(find.text('Select all'), findsOneWidget, reason: 'the usual choices follow');

    await tester.tap(find.text('which'));
    await tester.pump();
    expect(_text(app), 'Not sure which one.');
    expect(find.byType(MenuPanel), findsNothing);
    await _finish(tester, app);
  });

  testWidgets('the rest of a word or phrase shows after the caret, and Tab takes it', (
    tester,
  ) async {
    final app = await _write(tester, entries: _climbing);
    final aids = app.editor.aids;
    await typeInEditor(tester, app, 'Then the clim');
    expect(aids.suggestion, 'bing gym with Sam');
    expect(_drawn(tester, app), 'Then the climbing gym with Sam');

    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.arrowRight));
    expect(_text(app), 'Then the climbing');
    expect(aids.suggestion, ' gym with Sam');

    await typeInEditor(tester, app, ' g');
    expect(aids.suggestion, 'ym with Sam', reason: 'typing what it says keeps the rest');

    await press(tester, const Keystroke(LogicalKeyboardKey.escape));
    expect(aids.suggestion, isNull);
    expect(_text(app), 'Then the climbing g');

    await typeInEditor(tester, app, 'ym ');
    expect(aids.suggestion, 'with Sam', reason: 'the next words of a habit');
    await press(tester, const Keystroke(LogicalKeyboardKey.tab));
    expect(_text(app), 'Then the climbing gym with Sam');
    expect(aids.suggestion, isNull);
    expect(app.editor.focus.hasFocus, isTrue);
    await _finish(tester, app);
  });

  testWidgets('your phrases are learned on unlocking and forgotten on locking', (tester) async {
    final app = await showApp(tester, writingAids: true, entries: _climbing);
    app.editor.focus.requestFocus();
    await tester.pump();
    await typeInEditor(tester, app, 'the clim');
    expect(app.editor.aids.suggestion ?? '', isNot(contains('gym')));

    await unlock(tester, app);
    app.editor.focus.requestFocus();
    await tester.pump();
    expect(app.editor.aids.suggestion, 'bing gym with Sam');

    app.lock();
    await tester.pump();
    expect(app.editor.aids.suggestion ?? '', isNot(contains('gym')));
    await _finish(tester, app);
  });

  testWidgets('the Writing switches in Settings turn each aid off', (tester) async {
    final app = await _write(tester, entries: _climbing);
    app.showPage(JournalPage.settings);
    await tester.pump();
    for (final label in ['Spelling', 'Suggestions']) {
      final row = find.ancestor(of: find.text(label), matching: find.byType(Row)).first;
      final toggle = find.descendant(of: row, matching: find.byType(Toggle));
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pump();
    }
    expect(app.journal.settings.checkSpelling, isFalse);
    expect(app.journal.settings.suggestWords, isFalse);

    app.showPage(JournalPage.write);
    await tester.pump();
    app.editor.focus.requestFocus();
    await tester.pump();
    await typeInEditor(tester, app, 'I saw teh clim');
    expect(_text(app), 'I saw teh clim');
    expect(_underlined(tester, app), isEmpty);
    expect(app.editor.aids.suggestion, isNull);
    await _finish(tester, app);
  });
}
