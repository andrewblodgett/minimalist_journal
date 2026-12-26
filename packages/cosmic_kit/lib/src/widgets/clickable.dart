/// Things that can be clicked, which every button and link is built from.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// A click that counts even if the mouse moves a little while the button is
/// down, as a browser's links do.
///
/// A plain tap loses to anything else that wants the press: in a post, text
/// selection, which takes over once the mouse moves 2 pixels, so a link
/// clicked with a slight wobble did nothing. This claims a mouse press at
/// once instead, and still lets go if the mouse moves too far (about 18
/// pixels: then it was a drag). A touch press is not claimed, so a drag that
/// starts on a link still scrolls on a touchscreen.
class ClickRecognizer extends TapGestureRecognizer {
  ClickRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (event.kind == PointerDeviceKind.mouse) {
      resolvePointer(event.pointer, GestureDisposition.accepted);
    }
  }
}

/// [child], running [onTap] on a click (see [ClickRecognizer]), and
/// [onMiddleClick] on a click of the middle button.
class ClickDetector extends StatelessWidget {
  const ClickDetector({super.key, required this.onTap, this.onMiddleClick, required this.child});

  final VoidCallback? onTap;
  final VoidCallback? onMiddleClick;
  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    gestures: {
      ClickRecognizer: GestureRecognizerFactoryWithHandlers<ClickRecognizer>(
        () => ClickRecognizer(debugOwner: this),
        (recognizer) => recognizer
          ..onTap = onTap
          ..onTertiaryTapUp = onMiddleClick == null ? null : (_) => onMiddleClick!(),
      ),
    },
    child: child,
  );
}

/// Gives [builder] whether the pointer is over it or it has keyboard focus,
/// and runs [onTap] on a click, Enter or Space.
class Clickable extends StatefulWidget {
  const Clickable({
    super.key,
    required this.onTap,
    required this.builder,
    this.tooltip,
    this.onMiddleClick,
  });

  final VoidCallback? onTap;

  /// A click with the middle button (the wheel), if it does something.
  final VoidCallback? onMiddleClick;
  final Widget Function(BuildContext context, bool hovered, bool focused) builder;
  final String? tooltip;

  @override
  State<Clickable> createState() => _ClickableState();
}

class _ClickableState extends State<Clickable> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    Widget result = FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onShowHoverHighlight: (on) => setState(() => _hovered = on),
      onShowFocusHighlight: (on) => setState(() => _focused = on),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call()),
      },
      child: ClickDetector(
        onTap: widget.onTap,
        onMiddleClick: widget.onMiddleClick,
        child: widget.builder(context, _hovered && enabled, _focused),
      ),
    );
    final tip = widget.tooltip;
    if (tip != null) result = Semantics(tooltip: tip, child: result);
    return result;
  }
}
