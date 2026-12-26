/// The window's own frame, since the desktop draws none: the background (see-
/// through when it is glass), rounded corners and a hairline border while the
/// window floats, and edges that resize it.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../look/look.dart';
import 'app_window.dart';

/// How far in from the edge a drag resizes the window.
const _edge = 6.0;
const _corner = 14.0;

class WindowFrame extends StatelessWidget {
  const WindowFrame({super.key, required this.window, required this.child});

  final AppWindow window;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return ListenableBuilder(
      listenable: window,
      builder: (context, _) {
        final state = window.state;
        final radius = BorderRadius.circular(state.cornerRadius);
        final floating = state.cornerRadius > 0;
        return ClipRRect(
          borderRadius: radius,
          child: DecoratedBox(
            decoration: BoxDecoration(color: look.background, borderRadius: radius),
            position: DecorationPosition.background,
            child: Stack(
              children: [
                Positioned.fill(child: child),
                if (floating)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          border: Border.all(color: look.colors.rule),
                        ),
                      ),
                    ),
                  ),
                if (state.resizable) ..._resizeEdges(),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _resizeEdges() {
    Widget grip(ResizeEdge edge, MouseCursor cursor) => MouseRegion(
      cursor: cursor,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (event.buttons == kPrimaryMouseButton) window.startResize(edge);
        },
      ),
    );
    return [
      Positioned(
        left: _corner,
        right: _corner,
        top: 0,
        height: _edge,
        child: grip(ResizeEdge.top, SystemMouseCursors.resizeUpDown),
      ),
      Positioned(
        left: _corner,
        right: _corner,
        bottom: 0,
        height: _edge,
        child: grip(ResizeEdge.bottom, SystemMouseCursors.resizeUpDown),
      ),
      Positioned(
        top: _corner,
        bottom: _corner,
        left: 0,
        width: _edge,
        child: grip(ResizeEdge.left, SystemMouseCursors.resizeLeftRight),
      ),
      Positioned(
        top: _corner,
        bottom: _corner,
        right: 0,
        width: _edge,
        child: grip(ResizeEdge.right, SystemMouseCursors.resizeLeftRight),
      ),
      Positioned(
        left: 0,
        top: 0,
        width: _corner,
        height: _corner,
        child: grip(ResizeEdge.topLeft, SystemMouseCursors.resizeUpLeftDownRight),
      ),
      Positioned(
        right: 0,
        top: 0,
        width: _corner,
        height: _corner,
        child: grip(ResizeEdge.topRight, SystemMouseCursors.resizeUpRightDownLeft),
      ),
      Positioned(
        left: 0,
        bottom: 0,
        width: _corner,
        height: _corner,
        child: grip(ResizeEdge.bottomLeft, SystemMouseCursors.resizeUpRightDownLeft),
      ),
      Positioned(
        right: 0,
        bottom: 0,
        width: _corner,
        height: _corner,
        child: grip(ResizeEdge.bottomRight, SystemMouseCursors.resizeUpLeftDownRight),
      ),
    ];
  }
}
