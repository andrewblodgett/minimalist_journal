// How the pages are laid out: the entry sidebar that hides until the pointer
// reaches the window's left edge, and the one content column every page
// shares.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/dates.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/content_column.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/shell.dart';

import 'test_app.dart';

final _riverEntry = find.text('An entry about the river.', findRichText: true);

/// Let the sidebar slide, and hide if the pointer has left: a frame to start
/// the animation's clock, then long enough for it and the hiding delay.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

/// Whether the sidebar is out where it can be seen, not just built.
bool _sidebarOut(WidgetTester tester) {
  final entries = _riverEntry.evaluate();
  return entries.isNotEmpty && tester.getTopLeft(_riverEntry).dx >= 0;
}

void main() {
  group('the entry sidebar', () {
    testWidgets('stays out while locked, then hides until the pointer reaches the left edge', (
      tester,
    ) async {
      final app = await showApp(tester);
      expect(find.text('Passphrase'), findsOneWidget, reason: 'the unlock field is findable');

      await unlock(tester, app);
      await _settle(tester);
      expect(_riverEntry, findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(700, 400));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(2, 400));
      await _settle(tester);
      expect(_sidebarOut(tester), isTrue);

      await mouse.moveTo(const Offset(150, 400)); // over the list
      await _settle(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(_sidebarOut(tester), isTrue, reason: 'it stays while the pointer is over it');

      await mouse.moveTo(const Offset(800, 400));
      await _settle(tester);
      expect(_riverEntry, findsNothing);
    });

    testWidgets('slides over the text rather than pushing it aside', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      await _settle(tester);
      final date = find.text(fullDate(DateTime.now()));
      final before = tester.getTopLeft(date);

      app.shell.openSidebar();
      await _settle(tester);
      expect(_sidebarOut(tester), isTrue);
      expect(tester.getTopLeft(date), before);
    });

    testWidgets('comes out from the keyboard and goes when the keyboard leaves it', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      await _settle(tester);

      await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyE, shift: true));
      await _settle(tester);
      expect(_sidebarOut(tester), isTrue);
      expect(app.shell.sidebarListFocus.hasFocus, isTrue);

      await press(tester, const Keystroke(LogicalKeyboardKey.escape));
      await _settle(tester);
      expect(app.editor.focus.hasFocus, isTrue);
      expect(_riverEntry, findsNothing);
    });

    testWidgets('Ctrl+B pins it beside the text, where it stays', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyB));
      await tester.pump(const Duration(seconds: 2));
      expect(_sidebarOut(tester), isTrue);

      await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyB));
      await _settle(tester);
      expect(_riverEntry, findsNothing);
    });
  });

  group('the content column', () {
    /// Where each page's content starts: the Write page's date, and the other
    /// pages' headings.
    Future<List<double>> leftEdges(WidgetTester tester, AppState app) async {
      final edges = <double>[tester.getTopLeft(find.text(fullDate(DateTime.now()))).dx];
      for (final page in [JournalPage.numbers, JournalPage.settings]) {
        app.showPage(page);
        await tester.pump();
        for (var i = 0; i < 300 && app.reports.updating; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        final heading = find.descendant(
          of: find.byType(ColumnPage),
          matching: find.text(page.title),
        );
        edges.add(tester.getTopLeft(heading).dx);
      }
      app.showPage(JournalPage.write);
      await tester.pump();
      return edges;
    }

    testWidgets('lines up Write, Numbers and Settings, and follows Column width', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      await _settle(tester);

      final edges = await leftEdges(tester, app);
      expect(edges.toSet(), hasLength(1), reason: 'all three start at $edges');

      final settings = app.journal.settings;
      app.journal.changeSettings(settings.copyWith(columnWidth: settings.columnWidth - 10));
      await tester.pump();
      final narrower = await leftEdges(tester, app);
      expect(narrower.toSet(), hasLength(1), reason: 'all three start at $narrower');
      expect(narrower.first, greaterThan(edges.first), reason: 'a narrower column moves in');
    });
  });
}
