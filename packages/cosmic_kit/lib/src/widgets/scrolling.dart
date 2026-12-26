/// How things scroll, and the scrollbar.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../look/look.dart';

/// Thin scrollbars in the theme's colors, and drag-to-scroll with a mouse off
/// (a desktop selects text by dragging).
class QuietScrollBehavior extends ScrollBehavior {
  const QuietScrollBehavior({this.hidden = false});

  /// Keeps the scrollbar out of sight (while reading, with the chrome faded).
  final bool hidden;

  @override
  Set<PointerDeviceKind> get dragDevices => {PointerDeviceKind.touch, PointerDeviceKind.trackpad};

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    if (details.direction == AxisDirection.left || details.direction == AxisDirection.right) {
      return child;
    }
    return QuietScrollbar(controller: details.controller, hidden: hidden, child: child);
  }

  @override
  bool shouldNotify(QuietScrollBehavior oldDelegate) => hidden != oldDelegate.hidden;
}

/// The scrollbar: a thin thumb that shows while scrolling. [hidden]
/// keeps it out of sight (the thumb turns clear rather than going away, so the
/// scroll view under it keeps its place).
class QuietScrollbar extends StatelessWidget {
  const QuietScrollbar({
    super.key,
    required this.controller,
    required this.child,
    this.hidden = false,
  });

  final ScrollController? controller;
  final Widget child;
  final bool hidden;

  static const _thickness = 8.0;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return RawScrollbar(
      controller: controller,
      thumbColor: hidden ? const Color(0x00000000) : look.colors.track.withValues(alpha: 0.7),
      radius: Radius.circular(look.corners.panel.clamp(0, _thickness / 2)),
      thickness: _thickness,
      minThumbLength: 36,
      crossAxisMargin: 2,
      child: child,
    );
  }
}
