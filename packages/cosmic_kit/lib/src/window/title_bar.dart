/// The bar at the top of the window, in place of the desktop's title bar: drag
/// its empty parts to move the window, double-click them to maximize.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import '../widgets/clickable.dart';
import '../widgets/text.dart';
import 'app_window.dart';
import 'cosmic_icon.dart';

const titleBarHeight = 42.0;

class TitleBar extends StatelessWidget {
  const TitleBar({super.key, required this.window, required this.child});

  final AppWindow window;

  /// What is in the bar, [WindowButtons] included, so an app can put them
  /// wherever its layout needs.
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: titleBarHeight,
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
        Positioned.fill(child: child),
        const Positioned(left: 0, right: 0, bottom: 0, child: Hairline()),
      ],
    ),
  );
}

/// Minimize, maximize and close, with COSMIC's own icons, sizes and colors (from
/// libcosmic's header bar): in the accent color while the window is in front, in
/// the text's color while it is not.
class WindowButtons extends StatefulWidget {
  const WindowButtons({super.key, required this.window, required this.onClose});

  final AppWindow window;

  /// Closing goes through the app, which may have something to save first.
  final VoidCallback onClose;

  /// The room between two buttons, and past the last.
  static const _gap = 8.0, _edge = 7.0;

  @override
  State<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<WindowButtons> {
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
    final window = widget.window;
    final colors = Look.of(context).colors;
    final color = _inFront ? colors.accentText : colors.ink;
    return ListenableBuilder(
      listenable: window,
      builder: (context, _) {
        final maximized = window.state.maximized;
        return Padding(
          padding: const EdgeInsets.only(right: WindowButtons._edge),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: WindowButtons._gap,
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
              _WindowButton(CosmicIcon.close, color, onTap: widget.onClose, tooltip: 'Close'),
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

  /// COSMIC's highlight under the pointer: a middle gray, a fifth opaque, which
  /// shows on light and dark alike.
  static const _highlight = Color(0x33636363);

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
          color: hovered || focused ? _highlight : null,
        ),
        child: CosmicIconView(icon, color: color),
      ),
    );
  }
}
