// How the pages are laid out: the entry sidebar that hides until the pointer
// reaches the window's left edge, and the one content column every page
// shares.

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ClipRect, ColoredBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/dates.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/content_column.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/shell.dart';
import 'package:journal/ui/sidebar.dart';

import 'test_app.dart';

final _riverEntry = find.text('An entry about the river.', findRichText: true);

/// Let the sidebar slide, and hide if the pointer has left: a frame to start
/// the animation's clock, then long enough for it and the hiding delay.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _loadFont(String family, String file) =>
    (FontLoader(family)..addFont(rootBundle.load('assets/fonts/$file.ttf'))).load();

/// Whether the sidebar is out where it can be seen, not just built.
bool _sidebarOut(WidgetTester tester) {
  final entries = _riverEntry.evaluate();
  return entries.isNotEmpty && tester.getTopLeft(_riverEntry).dx >= 0;
}

void main() {
  group('the entry sidebar', () {
    testWidgets('hides until the pointer reaches the left edge, locked or not', (tester) async {
      final app = await showApp(tester);
      await _settle(tester);
      final passphrase = find.text('Passphrase');
      expect(passphrase, findsNothing, reason: 'the passphrase field is out of sight too');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(700, 400));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(2, 400));
      await _settle(tester);
      expect(passphrase, findsOneWidget);
      await mouse.moveTo(const Offset(700, 400));
      await _settle(tester);
      expect(passphrase, findsNothing);

      // The bar says the journal is locked, and leads to the field.
      await tester.tap(find.text('locked'));
      await _settle(tester);
      expect(passphrase, findsOneWidget);
      expect(app.unlockFocus.hasFocus, isTrue);

      // Unlocked, the keyboard goes back to the text, and the sidebar goes.
      // The test unlocks on real time, so the hiding delay runs on it too.
      await unlock(tester, app);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      await _settle(tester);
      expect(app.editor.focus.hasFocus, isTrue);
      expect(_riverEntry, findsNothing);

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

    testWidgets('is clear whether it slid out or is pinned, with no text under it', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      await _settle(tester);
      final behind = find.ancestor(of: _riverEntry, matching: find.byType(ColoredBox));
      final editor = find.byWidgetPredicate(
        (widget) => widget is ClipRect && widget.clipper != null,
      );
      double editorStart() {
        final clip = tester.widget<ClipRect>(editor).clipper!;
        return tester.getTopLeft(editor).dx + clip.getClip(tester.getSize(editor)).left;
      }

      expect(editorStart(), 0);
      app.shell.openSidebar();
      await _settle(tester);
      final backgrounds = behind.evaluate().length;
      final edge = editorStart();
      expect(edge, greaterThanOrEqualTo(sidebarWidth));

      app.toggleSidebarPin();
      await _settle(tester);
      expect(behind.evaluate().length, backgrounds);
      expect(editorStart(), edge);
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

    testWidgets('fits its rows at every interface size and density', (tester) async {
      // The test font's letters are all an em wide, too wide to tell.
      await _loadFont('Newsreader', 'newsreader-latin-normal');
      await _loadFont('Monaspace Xenon', 'monaspace-xenon-latin-normal');
      final app = await showApp(tester);
      await unlock(tester, app);
      await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyB));
      await _settle(tester);
      final settings = app.journal.settings;
      for (final size in interfaceSizes) {
        for (final density in Density.values) {
          final look = settings.look.copyWith(interfaceSize: size, density: density);
          app.journal.changeSettings(settings.copyWith(look: look));
          await tester.pump();
          expect(tester.takeException(), isNull, reason: 'at $size, $density');
          expect(_riverEntry, findsOneWidget);
        }
      }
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
        await settleReport(tester, app);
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

    testWidgets('dragging its edge sets Column width, on any page, within 35 to 120', (
      tester,
    ) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      await _settle(tester);
      final grip = find.byType(ColumnGrip);

      final original = app.journal.settings.columnWidth;
      for (final page in [JournalPage.write, JournalPage.settings]) {
        // The test font draws every glyph an em wide, so start from a width
        // that leaves the column room to grow in the 1200 px window.
        const before = 40;
        app.journal.changeSettings(app.journal.settings.copyWith(columnWidth: before));
        app.showPage(page);
        await tester.pump();
        final start = tester.getCenter(grip);
        final drag = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
        await drag.moveBy(const Offset(20, 0));
        await tester.pump();
        await drag.moveBy(const Offset(60, 0));
        await tester.pump();
        expect(app.journal.settings.columnWidth, greaterThan(before), reason: '$page');
        expect(
          tester.getCenter(grip).dx,
          closeTo(start.dx + 80, 6),
          reason: 'on $page the edge follows the pointer',
        );
        expect(find.text('${app.journal.settings.columnWidth} characters'), findsOneWidget);

        await drag.moveBy(const Offset(2000, 0));
        await tester.pump();
        expect(app.journal.settings.columnWidth, 120);
        await drag.moveBy(const Offset(-4000, 0));
        await tester.pump();
        expect(app.journal.settings.columnWidth, 35);
        await drag.up();
        await tester.pump();
      }
      app.journal.changeSettings(app.journal.settings.copyWith(columnWidth: original));
    });

    testWidgets('its grip stays inside the window when the column fills it', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      await _settle(tester);
      app.journal.changeSettings(app.journal.settings.copyWith(columnWidth: 120));
      await tester.pump();
      final grip = tester.getRect(find.byType(ColumnGrip));
      expect(grip.right, lessThanOrEqualTo(1200));

      final drag = await tester.startGesture(grip.center, kind: PointerDeviceKind.mouse);
      await drag.moveBy(const Offset(-200, 0));
      await tester.pump();
      expect(app.journal.settings.columnWidth, lessThan(120));
      await drag.up();
    });
  });

  testWidgets('every page fits the smallest window', (tester) async {
    await _loadFont('Newsreader', 'newsreader-latin-normal');
    await _loadFont('Monaspace Xenon', 'monaspace-xenon-latin-normal');
    final app = await showApp(tester);
    await unlock(tester, app);
    tester.view.physicalSize = const Size(520, 360); // as in linux/runner/main.cc
    for (final page in JournalPage.values) {
      app.showPage(page);
      await _settle(tester); // an overflow would fail the test
      expect(tester.getBottomRight(find.byType(WindowButtons)).dx, closeTo(520, 12));
    }
  });
}
