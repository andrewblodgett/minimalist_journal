/// The small label that says exactly what the pointer is over in a chart or on
/// the map: "Week of 3 March: 1,204 words".
///
/// A chart gives [TipLayer] a function from a pointer position to a [Tip]; the
/// layer follows the pointer and floats the tip above the thing it describes,
/// on the window's overlay so no scroll view or neighbour can clip it.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'look.dart';

class Tip {
  const Tip(this.text, this.anchor);

  final String text;

  /// The mark the tip describes, in the chart's own coordinates. The tip sits
  /// above it, or below when there is no room above.
  final Rect anchor;

  @override
  bool operator ==(Object other) => other is Tip && other.text == text && other.anchor == anchor;

  @override
  int get hashCode => Object.hash(text, anchor);
}

class TipLayer extends StatefulWidget {
  const TipLayer({
    super.key,
    required this.tipAt,
    required this.child,
    this.onChanged,
    this.cursor = MouseCursor.defer,
  });

  /// What to say with the pointer at a point of [child], or null for nothing.
  final Tip? Function(Offset position) tipAt;

  /// Told when the tip changes, for a chart that also highlights the mark.
  final ValueChanged<Tip?>? onChanged;

  final MouseCursor cursor;
  final Widget child;

  @override
  State<TipLayer> createState() => _TipLayerState();
}

class _TipLayerState extends State<TipLayer> {
  final _portal = OverlayPortalController();
  Tip? _tip;

  void _show(Tip? tip) {
    if (tip == _tip) return;
    setState(() => _tip = tip);
    if (tip == null) {
      _portal.hide();
    } else {
      _portal.show();
    }
    widget.onChanged?.call(tip);
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: _buildTip,
    // A press or a scroll can change what is under the pointer (the map pans
    // and zooms), so the tip waits for the next movement.
    child: Listener(
      onPointerDown: (_) => _show(null),
      onPointerSignal: (_) => _show(null),
      child: MouseRegion(
        cursor: widget.cursor,
        onHover: (event) => _show(widget.tipAt(event.localPosition)),
        onExit: (_) => _show(null),
        child: widget.child,
      ),
    ),
  );

  Widget _buildTip(BuildContext context) {
    final tip = _tip;
    final chart = this.context.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (tip == null || chart == null || overlay == null || !chart.attached) {
      return const SizedBox.shrink();
    }
    final anchor = MatrixUtils.transformRect(chart.getTransformTo(overlay), tip.anchor);
    final look = Look.of(this.context);
    return IgnorePointer(
      child: CustomSingleChildLayout(
        delegate: _Placement(anchor),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 320),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: look.colors.ground,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: look.colors.rule),
            boxShadow: const [
              BoxShadow(color: Color(0x22000000), blurRadius: 10, offset: Offset(0, 3)),
            ],
          ),
          child: Text(tip.text, style: look.type.caption.copyWith(color: look.colors.ink)),
        ),
      ),
    );
  }
}

/// Centred over the anchor and clear of it by [_gap], kept inside the window.
class _Placement extends SingleChildLayoutDelegate {
  _Placement(this.anchor);

  final Rect anchor;
  static const _gap = 6.0;
  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    final above = anchor.top - _gap - child.height;
    final y = above >= _margin ? above : anchor.bottom + _gap;
    final x = anchor.center.dx - child.width / 2;
    return Offset(
      x.clamp(_margin, math.max(_margin, size.width - child.width - _margin)),
      y.clamp(_margin, math.max(_margin, size.height - child.height - _margin)),
    );
  }

  @override
  bool shouldRelayout(_Placement old) => old.anchor != anchor;
}

/// [child] with [text] as its tip anywhere over it, for a figure or a row.
class Tipped extends StatelessWidget {
  const Tipped(this.text, {super.key, required this.child});

  final String text;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      TipLayer(tipAt: (_) => Tip(text, Offset.zero & (context.size ?? Size.zero)), child: child);
}
