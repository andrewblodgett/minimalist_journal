/// The words that appear under something the pointer rests on.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import 'surfaces.dart';

/// Shows [message] in a small raised box under the pointer's widget while
/// the pointer rests on it.
class HoverTip extends StatefulWidget {
  const HoverTip({super.key, required this.message, required this.child});

  static const delay = Duration(milliseconds: 500);

  final String message;
  final Widget child;

  @override
  State<HoverTip> createState() => _HoverTipState();
}

class _HoverTipState extends State<HoverTip> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _enter() {
    if (widget.message.isEmpty) return;
    _timer?.cancel();
    _timer = Timer(HoverTip.delay, () {
      if (mounted) _portal.show();
    });
  }

  void _exit() {
    _timer?.cancel();
    _portal.hide();
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return MouseRegion(
      onEnter: (_) => _enter(),
      onExit: (_) => _exit(),
      child: CompositedTransformTarget(
        link: _link,
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (context) => CompositedTransformFollower(
            link: _link,
            targetAnchor: Alignment.bottomLeft,
            offset: const Offset(0, 6),
            child: Align(
              alignment: Alignment.topLeft,
              child: IgnorePointer(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: LookScope(
                    look: look,
                    child: Raised(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      child: Text(widget.message),
                    ),
                  ),
                ),
              ),
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
