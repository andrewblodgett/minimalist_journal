/// The desktop app's root: the window's frame, the one top bar, the page
/// under it, and the overlays (palette, quick open…) over both.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/fonts.dart';
import 'app_state.dart';
import 'numbers/numbers_page.dart';
import 'palette.dart';
import 'settings/settings_page.dart';
import 'shell.dart';
import 'top_bar.dart';
import 'typography.dart';
import 'welcome_page.dart';
import 'write_page.dart';

class JournalApp extends StatelessWidget {
  const JournalApp({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.journal,
    builder: (context, _) => CosmicApp(
      title: 'Journal',
      window: app.window,
      desktop: app.desktop,
      settings: app.journal.settings.look,
      fontFallback: extendedFamilies,
      child: SettingsScope(
        settings: app.journal.settings,
        child: _Content(app: app),
      ),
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
    child: _Usage(
      app: app,
      child: Stack(
        children: [
          Column(
            children: [
              TopBar(app: app),
              Expanded(
                child: Panel(rounded: false, clear: true, child: _Page(app: app)),
              ),
            ],
          ),
          SheetLayer(app: app),
        ],
      ),
    ),
  );
}

/// Notices the keyboard and the pointer being used anywhere in the window, which puts
/// off locking. Moving the mouse also ends typing, bringing back what faded, the top
/// bar included.
class _Usage extends StatefulWidget {
  const _Usage({required this.app, required this.child});

  final AppState app;
  final Widget child;

  @override
  State<_Usage> createState() => _UsageState();
}

class _UsageState extends State<_Usage> {
  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    app.autoLock.used();
    return false; // only noticed, not handled
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => app.autoLock.used(),
    onPointerSignal: (_) => app.autoLock.used(),
    onPointerHover: (_) {
      app.autoLock.used();
      app.editor.stopTyping();
    },
    child: widget.child,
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
