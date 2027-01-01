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

/// [child], running [onTap] on a click (see [ClickRecognizer]),
/// [onMiddleClick] on a click of the middle button, and [onSecondaryTap] on one
/// of the right button.
class ClickDetector extends StatelessWidget {
  const ClickDetector({
    super.key,
    required this.onTap,
    this.onMiddleClick,
    this.onSecondaryTap,
    required this.child,
  });

  final VoidCallback? onTap;
  final VoidCallback? onMiddleClick;
  final void Function(Offset position)? onSecondaryTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    gestures: {
      ClickRecognizer: GestureRecognizerFactoryWithHandlers<ClickRecognizer>(
        () => ClickRecognizer(debugOwner: this),
        (recognizer) => recognizer
          ..onTap = onTap
          ..onTertiaryTapUp = onMiddleClick == null ? null : ((_) => onMiddleClick!())
          ..onSecondaryTapUp = onSecondaryTap == null
              ? null
              : (details) => onSecondaryTap!(details.globalPosition),
      ),
    },
    child: child,
  );
}

/// Gives [builder] whether the pointer is over it or it has keyboard focus,
/// and runs [onTap] on a click, Enter or Space. To a screen reader it is a button,
/// named by the words in it or by [label].
class Clickable extends StatefulWidget {
  const Clickable({
    super.key,
    required this.onTap,
    required this.builder,
    this.tooltip,
    this.onMiddleClick,
    this.onDoubleTap,
    this.onSecondaryTap,
    this.canFocus = true,
    this.label,
    this.selected,
    this.toggled,
    this.checked,
  });

  final VoidCallback? onTap;

  /// The second click of two in quick succession, in place of a second [onTap].
  final VoidCallback? onDoubleTap;

  /// A right click, given where on the screen it was.
  final void Function(Offset position)? onSecondaryTap;

  /// False for something the Tab key passes over.
  final bool canFocus;

  /// A click with the middle button (the wheel), if it does something.
  final VoidCallback? onMiddleClick;
  final Widget Function(BuildContext context, bool hovered, bool focused) builder;
  final String? tooltip;

  /// What a screen reader calls it, where it has no words of its own.
  final String? label;

  /// For a screen reader: whether it is the one chosen of several.
  final bool? selected;

  /// For a screen reader: a switch, and whether it is on.
  final bool? toggled;

  /// For a screen reader: a checkbox, and whether it is ticked.
  final bool? checked;

  @override
  State<Clickable> createState() => _ClickableState();
}

class _ClickableState extends State<Clickable> {
  bool _hovered = false;
  bool _focused = false;
  DateTime? _lastTap;

  /// Without a node that refuses the keyboard, one that takes it is made.
  FocusNode? _neverFocused;

  static FocusNode _makeNeverFocused() => FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void dispose() {
    _neverFocused?.dispose();
    super.dispose();
  }

  void _tap() {
    final now = DateTime.now(), last = _lastTap;
    final onDoubleTap = widget.onDoubleTap;
    if (onDoubleTap != null && last != null && now.difference(last) < kDoubleTapTimeout) {
      _lastTap = null;
      onDoubleTap();
    } else {
      _lastTap = now;
      widget.onTap!();
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Semantics(
      container: true,
      button: widget.toggled == null && widget.checked == null,
      // The choice made may do nothing when clicked, but is not out of use.
      enabled: enabled || (widget.selected ?? false),
      selected: widget.selected,
      toggled: widget.toggled,
      checked: widget.checked,
      label: widget.label,
      tooltip: widget.tooltip,
      onTap: widget.onTap,
      child: FocusableActionDetector(
        enabled: enabled,
        focusNode: widget.canFocus ? null : (_neverFocused ??= _makeNeverFocused()),
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowHoverHighlight: (on) => setState(() => _hovered = on),
        onShowFocusHighlight: (on) => setState(() => _focused = on),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call()),
        },
        child: ClickDetector(
          onTap: enabled ? _tap : null,
          onMiddleClick: widget.onMiddleClick,
          onSecondaryTap: widget.onSecondaryTap,
          child: widget.builder(context, _hovered && enabled, _focused),
        ),
      ),
    );
  }
}
