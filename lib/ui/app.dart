/// The desktop app's root: the window's frame, the one top bar, the page
/// under it, and the overlays (palette, quick open…) over both.
library;

import 'package:flutter/widgets.dart';

import 'app_state.dart';
import 'look.dart';
import 'numbers_page.dart';
import 'palette.dart';
import 'settings_page.dart';
import 'shell.dart';
import 'top_bar.dart';
import 'welcome_page.dart';
import 'widgets.dart';
import 'window_frame.dart';
import 'write_page.dart';

class JournalApp extends StatelessWidget {
  const JournalApp({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) => WidgetsApp(
    title: 'Journal',
    color: const Color(0xFF000000),
    debugShowCheckedModeBanner: false,
    builder: (context, _) => ListenableBuilder(
      listenable: Listenable.merge([app.journal, app.window, app.shell.themePreview]),
      builder: (context, _) {
        final settings = app.journal.settings.copyWith(theme: app.shell.themePreview.value);
        final look = Look(settings, frosted: app.window.frosted);
        return LookScope(
          look: look,
          child: DefaultTextStyle(
            style: look.type.label,
            child: ScrollConfiguration(
              behavior: const JournalScrollBehavior(),
              // Text selection needs an Overlay for its handles and menu, and
              // this app has no Navigator to provide one.
              child: Overlay.wrap(child: _Content(app: app)),
            ),
          ),
        );
      },
    ),
  );
}

class _Content extends StatelessWidget {
  const _Content({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) => FocusScope(
    // Keys a focused widget did not handle arrive here. Being a scope, it also
    // keeps focus when a text field lets go of it, so commands still work.
    onKeyEvent: (node, event) => app.onKey(event),
    child: WindowFrame(
      window: app.window,
      // Moving the mouse anywhere ends typing, bringing back what faded,
      // the top bar included.
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerHover: (_) => app.editor.stopTyping(),
        child: Stack(
          children: [
            Column(
              children: [
                TopBar(app: app),
                Expanded(child: _Page(app: app)),
              ],
            ),
            SheetLayer(app: app),
          ],
        ),
      ),
    ),
  );
}

class _Page extends StatelessWidget {
  const _Page({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.shell, app.journal]),
    builder: (context, _) {
      if (app.journal.vault == null) return WelcomePage(app: app);
      return switch (app.shell.page) {
        JournalPage.write => WritePage(app: app),
        JournalPage.numbers => NumbersPage(app: app),
        JournalPage.settings => SettingsPage(app: app),
      };
    },
  );
}
