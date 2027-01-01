/// The bar at the top of the window, in place of the desktop's title bar: drag
/// its empty parts to move the window, double-click them to maximize.
library;

import 'package:flutter/widgets.dart';

import '../look/contrast.dart';
import '../look/look.dart';
import '../widgets/buttons.dart';
import '../widgets/clickable.dart';
import '../widgets/text.dart';
import 'app_window.dart';
import 'cosmic_icon.dart';

/// How things in a [TitleBar] look, as in COSMIC's own headers: what can be
/// clicked is in the accent color while the window is in front, and everything
/// is gray while it is not.
@immutable
class TitleBarStyle {
  const TitleBarStyle({required this.control, required this.text});

  factory TitleBarStyle._of(Look look, {required bool inFront}) {
    final colors = look.colors;
    final behind = look.isCosmic ? mix(colors.ground, colors.ink, 0.5) : colors.faint;
    final base = look.isCosmic ? look.type.text.copyWith(fontSize: _cosmicSize) : look.type.text;
    return TitleBarStyle(
      control: base.copyWith(color: inFront ? colors.accentText : behind),
      text: base.copyWith(color: inFront ? colors.ink : behind),
    );
  }

  /// The size of the text in COSMIC's headers.
  static const _cosmicSize = 14.0;

  /// Menus, tabs and buttons.
  final TextStyle control;

  /// Whatever only says something.
  final TextStyle text;

  /// Null outside a [TitleBar].
  static TitleBarStyle? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TitleBarScope>()?.style;

  static TitleBarStyle of(BuildContext context) => maybeOf(context)!;

  @override
  bool operator ==(Object other) =>
      other is TitleBarStyle && other.control == control && other.text == text;

  @override
  int get hashCode => Object.hash(control, text);
}

class _TitleBarScope extends InheritedWidget {
  const _TitleBarScope({required this.style, required super.child});

  final TitleBarStyle style;

  @override
  bool updateShouldNotify(_TitleBarScope old) => old.style != style;
}

class TitleBar extends StatefulWidget {
  const TitleBar({super.key, required this.window, required this.child});

  final AppWindow window;

  /// What is in the bar, [WindowButtons] included, so an app can put them
  /// wherever its layout needs. It finds its colors in [TitleBarStyle.of].
  final Widget child;

  @override
  State<TitleBar> createState() => _TitleBarState();
}

class _TitleBarState extends State<TitleBar> {
  late final AppLifecycleListener _lifecycle;
  bool _inFront = true;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _inFront = state == null || state == AppLifecycleState.resumed;
    // On the Linux desktop "resumed" means the window has focus.
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) => setState(() => _inFront = state == AppLifecycleState.resumed),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final window = widget.window;
    return SizedBox(
      height: look.titleBarHeight,
      child: Stack(
        children: [
          // Behind everything: the part that moves the window.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => window.startMove(),
              onDoubleTap: window.toggleMaximize,
            ),
          ),
          Positioned.fill(
            child: _TitleBarScope(
              style: TitleBarStyle._of(look, inFront: _inFront),
              child: widget.child,
            ),
          ),
          // COSMIC's headers run into the window with no line between.
          if (!look.isCosmic) const Positioned(left: 0, right: 0, bottom: 0, child: Hairline()),
        ],
      ),
    );
  }
}

/// A page's name in the bar, marked while it is the page showing as COSMIC marks
/// its tabs: tinted, underlined and in heavier text. Outside a
/// [TitleBar] it is in the page's colors.
class BarTab extends StatelessWidget {
  const BarTab({
    super.key,
    required this.label,
    required this.selected,
    this.enabled = true,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final titleBarStyle = TitleBarStyle.maybeOf(context)?.control;
    return Clickable(
      onTap: enabled ? onTap : null,
      selected: selected && enabled,
      builder: (context, hovered, focused) {
        final showing = selected && enabled;
        final pointedAt = titleBarStyle != null && (hovered || focused);
        final style =
            titleBarStyle ??
            look.type.text.copyWith(
              color: selected || hovered || focused ? look.colors.ink : look.colors.detail,
            );
        return Container(
          height: look.titleBarHeight,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: pointedAt || (showing && look.isCosmic) ? textButtonHover : clear,
            borderRadius: look.isCosmic
                ? BorderRadius.vertical(top: Radius.circular(look.corners.field))
                : null,
          ),
          // A border cannot be on one side of a box with round corners.
          foregroundDecoration: showing
              ? BoxDecoration(
                  border: Border(bottom: BorderSide(color: look.colors.accent, width: 1.5)),
                )
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          child: Text(
            label,
            style: style.copyWith(
              color: enabled ? null : look.colors.faint,
              fontWeight: showing && look.isCosmic ? FontWeight.w600 : null,
            ),
          ),
        );
      },
    );
  }
}

/// Minimize, maximize and close, with COSMIC's own icons, sizes and spacing
/// (from libcosmic's header bar). Goes in a [TitleBar].
class WindowButtons extends StatelessWidget {
  const WindowButtons({super.key, required this.window, required this.onClose});

  final AppWindow window;

  /// Closing goes through the app, which may have something to save first.
  final VoidCallback onClose;

  /// The room past the last button.
  static const _edge = 7.0;

  @override
  Widget build(BuildContext context) {
    final color = TitleBarStyle.of(context).control.color!;
    return ListenableBuilder(
      listenable: window,
      builder: (context, _) {
        final maximized = window.state.maximized;
        return Padding(
          padding: const EdgeInsets.only(right: _edge),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Look.of(context).density.extraSmall,
            children: [
              IconButton(
                CosmicIcon.minimize,
                color: color,
                onTap: window.minimize,
                tooltip: 'Minimize',
              ),
              IconButton(
                maximized ? CosmicIcon.restore : CosmicIcon.maximize,
                color: color,
                onTap: window.toggleMaximize,
                tooltip: maximized ? 'Restore' : 'Maximize',
              ),
              IconButton(CosmicIcon.close, color: color, onTap: onClose, tooltip: 'Close'),
            ],
          ),
        );
      },
    );
  }
}
