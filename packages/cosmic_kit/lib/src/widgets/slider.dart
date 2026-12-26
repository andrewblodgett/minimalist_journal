/// A slider for a value within a range.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../look/look.dart';

/// A horizontal slider for a value between [min] and [max]: drag or click the
/// track, or use Left and Right (by [step]) while it has focus.
class ValueSlider extends StatefulWidget {
  const ValueSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.onChanged,
    this.autofocus = false,
  });

  final double value;
  final double min;
  final double max;
  final double step;
  final ValueChanged<double> onChanged;
  final bool autofocus;

  static const height = 24.0;
  static const thumbRadius = 10.0;

  @override
  State<ValueSlider> createState() => _ValueSliderState();
}

class _ValueSliderState extends State<ValueSlider> {
  bool _focused = false;

  double get _fraction => (widget.value - widget.min) / (widget.max - widget.min);

  void _setFromPosition(double dx, double width) {
    final track = width - 2 * ValueSlider.thumbRadius;
    final fraction = ((dx - ValueSlider.thumbRadius) / track).clamp(0.0, 1.0);
    _set(widget.min + fraction * (widget.max - widget.min));
  }

  void _set(double value) {
    final stepped = (value / widget.step).round() * widget.step;
    final clamped = stepped.clamp(widget.min, widget.max).toDouble();
    if (clamped != widget.value) widget.onChanged(clamped);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;
    _set(widget.value + direction * widget.step);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Look.of(context).colors;
    return Focus(
      autofocus: widget.autofocus,
      onKeyEvent: _onKey,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) => _setFromPosition(details.localPosition.dx, width),
              onHorizontalDragUpdate: (details) =>
                  _setFromPosition(details.localPosition.dx, width),
              child: CustomPaint(
                size: Size(width, ValueSlider.height),
                painter: _SliderPainter(
                  fraction: _fraction,
                  track: colors.track,
                  filled: colors.accent,
                  thumb: colors.accent,
                  ring: _focused ? colors.ink : null,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SliderPainter extends CustomPainter {
  _SliderPainter({
    required this.fraction,
    required this.track,
    required this.filled,
    required this.thumb,
    required this.ring,
  });

  final double fraction;
  final Color track;
  final Color filled;
  final Color thumb;

  /// Around the thumb, while it has the keyboard.
  final Color? ring;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = ValueSlider.thumbRadius;
    final y = size.height / 2;
    final x = radius + fraction * (size.width - 2 * radius);
    final line = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(Offset(radius, y), Offset(size.width - radius, y), line..color = track)
      ..drawLine(Offset(radius, y), Offset(x, y), line..color = filled)
      ..drawCircle(Offset(x, y), radius, Paint()..color = thumb);
    if (ring case final ring?) {
      canvas.drawCircle(
        Offset(x, y),
        radius,
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_SliderPainter old) =>
      old.fraction != fraction ||
      old.track != track ||
      old.filled != filled ||
      old.thumb != thumb ||
      old.ring != ring;
}
