import 'dart:async';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final said = <String>[];
  late BuildContext page;
  late FocusNode field;

  /// An app with a focused field, to open things over.
  Future<void> show(WidgetTester tester) async {
    said.clear();
    await tester.pumpWidget(const SizedBox());
    field = FocusNode();
    addTearDown(field.dispose);
    await tester.pumpWidget(
      CosmicApp(
        title: 'Test',
        window: AppWindow(),
        desktop: DesktopThemeWatcher.fixed(DesktopTheme.unknown),
        settings: const LookSettings(),
        child: Builder(
          builder: (context) {
            page = context;
            return Focus(focusNode: field, autofocus: true, child: const SizedBox.expand());
          },
        ),
      ),
    );
    await tester.pump();
    expect(field.hasPrimaryFocus, isTrue);
  }

  Future<void> openMenu(WidgetTester tester) async {
    await show(tester);
    unawaited(
      showMenuAt(page, const Offset(20, 20), [
        [MenuItem('First', () => said.add('first')), const MenuItem('Not now', null)],
        [MenuItem('Last', () => said.add('last'))],
      ]),
    );
    await tester.pump();
  }

  testWidgets('a choice closes the menu, acts, and gives the keyboard back', (tester) async {
    await openMenu(tester);
    await tester.tap(find.text('Last'));
    await tester.pump();
    expect(said, ['last']);
    expect(find.byType(MenuPanel), findsNothing);
    expect(field.hasPrimaryFocus, isTrue);
  });

  testWidgets('the arrow keys pass over what cannot be chosen', (tester) async {
    await openMenu(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(said, ['last']);
  });

  testWidgets('Escape and a click outside choose nothing', (tester) async {
    await openMenu(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(MenuPanel), findsNothing);

    await openMenu(tester);
    await tester.tapAt(const Offset(700, 500));
    await tester.pump();
    expect(find.byType(MenuPanel), findsNothing);
    expect(said, isEmpty);
  });

  testWidgets('a question gives the answer clicked, or the default with Return', (tester) async {
    for (final (answer, act) in [
      (0, () => tester.tap(find.text('Keep'))),
      (1, () => tester.sendKeyEvent(LogicalKeyboardKey.enter)),
      (null, () => tester.sendKeyEvent(LogicalKeyboardKey.escape)),
    ]) {
      await show(tester);
      final asked = ask(
        page,
        title: 'Delete it?',
        detail: 'There is no undo.',
        answers: ['Keep', 'Delete'],
        defaultAnswer: 1,
      );
      await tester.pump();
      await act();
      await tester.pump();
      expect(await asked, answer);
    }
  });

  testWidgets('a double click is told from two slow ones', (tester) async {
    await show(tester);
    await tester.pumpWidget(
      Center(
        child: Clickable(
          onTap: () => said.add('click'),
          onDoubleTap: () => said.add('double'),
          onSecondaryTap: (_) => said.add('right'),
          builder: (context, _, _) => const SizedBox.square(dimension: 50),
        ),
      ),
    );
    await tester.tap(find.byType(Clickable));
    await tester.tap(find.byType(Clickable));
    expect(said, ['click', 'double']);
    await tester.tap(find.byType(Clickable), buttons: 2);
    expect(said.last, 'right');
  });
}
