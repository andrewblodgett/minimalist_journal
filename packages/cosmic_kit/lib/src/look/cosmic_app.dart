/// The root of an app: its window's frame, and the look, kept up to date with
/// the desktop and the app's settings.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../desktop/desktop_theme_watcher.dart';
import '../widgets/scrolling.dart';
import '../window/app_window.dart';
import '../window/cosmic_icon.dart';
import '../window/window_frame.dart';
import 'look.dart';
import 'look_settings.dart';

class CosmicApp extends StatefulWidget {
  const CosmicApp({
    super.key,
    required this.title,
    required this.window,
    required this.desktop,
    required this.settings,
    this.fontFallback,
    required this.child,
  });

  /// Gives the window its glass, corners and buttons ahead of time. Awaited
  /// before runApp, it has them from its first frame.
  static Future<void> prepare({
    required AppWindow window,
    required DesktopThemeWatcher desktop,
    required LookSettings settings,
  }) async {
    final icons = CosmicIcon.loadAll();
    await window.connect();
    final radius = desktop.theme.corners?.window;
    if (radius != null) await window.setCornerRadius(radius);
    await window.setBlur(settings.wantsGlass(desktop.theme, maximized: window.state.maximized));
    await icons;
  }

  final String title;
  final AppWindow window;
  final DesktopThemeWatcher desktop;

  /// Rebuild with others to change the look.
  final LookSettings settings;

  /// For fonts the app bundles in several files.
  final FontFallback? fontFallback;
  final Widget child;

  @override
  State<CosmicApp> createState() => _CosmicAppState();
}

class _CosmicAppState extends State<CosmicApp> {
  late final _changes = Listenable.merge([widget.window, widget.desktop]);

  /// What the window was last asked for, to ask again only for a change.
  double? _askedCornerRadius;
  bool? _askedBlur;

  @override
  void initState() {
    super.initState();
    _changes.addListener(_changed);
    widget.desktop.watch();
    unawaited(widget.window.connect());
    _askWindow();
  }

  @override
  void didUpdateWidget(CosmicApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    assert(
      oldWidget.window == widget.window && oldWidget.desktop == widget.desktop,
      'An app has one window and one desktop for as long as it runs.',
    );
    _askWindow();
  }

  @override
  void dispose() {
    _changes.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    setState(() {});
    _askWindow();
  }

  bool get _wantsGlass =>
      widget.settings.wantsGlass(widget.desktop.theme, maximized: widget.window.state.maximized);

  /// Asks the window for the corners and the blur the look needs.
  void _askWindow() {
    final radius = widget.desktop.theme.corners?.window;
    if (radius != null && radius != _askedCornerRadius) {
      _askedCornerRadius = radius;
      unawaited(widget.window.setCornerRadius(radius));
    }
    if (_wantsGlass != _askedBlur) {
      _askedBlur = _wantsGlass;
      unawaited(widget.window.setBlur(_wantsGlass));
    }
  }

  @override
  Widget build(BuildContext context) => WidgetsApp(
    title: widget.title,
    color: const Color(0xFF000000),
    debugShowCheckedModeBanner: false,
    builder: (context, _) {
      final look = Look(
        widget.settings,
        desktop: widget.desktop.theme,
        blurred: widget.window.blurred && _wantsGlass,
        platformDark: MediaQuery.platformBrightnessOf(context) == Brightness.dark,
        fontFallback: widget.fontFallback ?? noFontFallback,
      );
      return LookScope(
        look: look,
        child: DefaultTextStyle(
          style: look.type.text,
          child: ScrollConfiguration(
            behavior: const QuietScrollBehavior(),
            // Text fields and tips need an Overlay, which would otherwise
            // come from a Navigator.
            child: Overlay.wrap(
              child: WindowFrame(window: widget.window, child: widget.child),
            ),
          ),
        ),
      );
    },
  );
}
