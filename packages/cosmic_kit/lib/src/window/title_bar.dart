/// The bar at the top of the window, in place of the desktop's title bar: drag
/// its empty parts to move the window, double-click them to maximize.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../look/contrast.dart';
import '../look/look.dart';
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

  /// Under the pointer or keyboard focus: COSMIC's middle gray, a fifth opaque,
  /// which shows on light and dark alike.
  static const highlight = Color(0x33636363);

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

/// A page's name in the bar, underlined while it is the page showing. It looks
/// and is spaced as the menus in COSMIC's headers are. Outside a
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
      builder: (context, hovered, focused) {
        final style =
            titleBarStyle ??
            look.type.text.copyWith(
              color: selected || hovered || focused ? look.colors.ink : look.colors.detail,
            );
        return Container(
          height: look.titleBarHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: titleBarStyle != null && (hovered || focused) ? TitleBarStyle.highlight : null,
            border: Border(
              bottom: BorderSide(
                color: selected && enabled ? look.colors.accent : const Color(0x00000000),
                width: 1.5,
              ),
            ),
          ),
          child: Text(label, style: enabled ? style : style.copyWith(color: look.colors.faint)),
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
              _WindowButton(
                CosmicIcon.minimize,
                color,
                onTap: window.minimize,
                tooltip: 'Minimize',
              ),
              _WindowButton(
                maximized ? CosmicIcon.restore : CosmicIcon.maximize,
                color,
                onTap: window.toggleMaximize,
                tooltip: maximized ? 'Restore' : 'Maximize',
              ),
              _WindowButton(CosmicIcon.close, color, onTap: onClose, tooltip: 'Close'),
            ],
          ),
        );
      },
    );
  }
}

class _WindowButton extends StatelessWidget {
  const _WindowButton(this.icon, this.color, {required this.onTap, required this.tooltip});

  final CosmicIcon icon;
  final Color color;
  final VoidCallback onTap;
  final String tooltip;

  static const _width = 32.0;

  @override
  Widget build(BuildContext context) {
    // As round as COSMIC's roundness setting makes it, up to a circle.
    final radius = math.min(Look.of(context).corners.button, _width / 2);
    return Clickable(
      onTap: onTap,
      tooltip: tooltip,
      builder: (context, hovered, focused) => Container(
        width: _width,
        height: _width,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: hovered || focused ? TitleBarStyle.highlight : null,
        ),
        child: CosmicIconView(icon, color: color),
      ),
    );
  }
}
