/// The Numbers page's charts, painted directly.
///
/// They follow the same rules:
///
/// - Amounts use one sequential scale of shades ([Palette.shades]), from
///   the rule color for nothing to ink for the most. A chart shows a single
///   series, so it needs no legend; its heading names it.
/// - Text is set in the text inks, never in a data shade.
/// - Marks are thin and 2 px apart; bars are rounded only at their data end
///   and stand square on the baseline.
/// - Labels are selective (a few months, a few hours, the largest value), and
///   every mark tells its exact value on hover, over an area at least as big
///   as the mark itself.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../core/stats.dart';
import 'format.dart';
import 'tips.dart';
import 'typography.dart';

/// One day in the calendar, and the space between neighbouring marks.
const cellSize = 11.0;
const markGap = 2.0;
const cellStep = cellSize + markGap;

/// The column of row labels to the left of a chart.
const rowLabelWidth = 40.0;

/// Wide enough for a year of weeks beside its row labels.
const chartWidth = rowLabelWidth + calendarWeeks * cellStep;

const _barRadius = Radius.circular(2);

/// The style of axis labels: small figures in the faint ink, set tight so
/// they can be placed to the pixel.
TextStyle axisStyle(BuildContext context) =>
    JournalType.of(context).figureSmall.copyWith(color: Look.of(context).colors.faint, height: 1);

// --- marks --------------------------------------------------------------------

/// One filled shape of a [MarkChart], with what it stands for.
class Mark {
  Mark(this.shape, this.color, this.tip, {Rect? hit}) : hit = hit ?? shape.outerRect;

  final RRect shape;
  final Color color;
  final String tip;

  /// Where the mark answers the pointer: at least the shape itself.
  final Rect hit;
}

/// Filled shapes that tell their values on hover, and can be clicked.
class MarkChart extends StatefulWidget {
  const MarkChart({super.key, required this.size, required this.marks, this.onTap});

  final Size size;
  final List<Mark> marks;

  /// Called with the index of the mark clicked.
  final ValueChanged<int>? onTap;

  @override
  State<MarkChart> createState() => _MarkChartState();
}

class _MarkChartState extends State<MarkChart> {
  int? _hovered;

  int? _markAt(Offset position) {
    final marks = widget.marks;
    for (var i = 0; i < marks.length; i++) {
      if (marks[i].hit.contains(position)) return i;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    Widget chart = CustomPaint(
      size: widget.size,
      painter: _MarkPainter(widget.marks, _hovered, Look.of(context).colors.ink),
    );
    if (onTap != null) {
      chart = GestureDetector(
        onTapUp: (details) {
          final index = _markAt(details.localPosition);
          if (index != null) onTap(index);
        },
        child: chart,
      );
    }
    return TipLayer(
      cursor: onTap != null && _hovered != null ? SystemMouseCursors.click : MouseCursor.defer,
      tipAt: (position) {
        final index = _markAt(position);
        return index == null ? null : Tip(widget.marks[index].tip, widget.marks[index].hit);
      },
      onChanged: (tip) =>
          setState(() => _hovered = tip == null ? null : _markAt(tip.anchor.center)),
      child: chart,
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.marks, this.hovered, this.outline);

  final List<Mark> marks;
  final int? hovered;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint();
    for (final mark in marks) {
      canvas.drawRRect(mark.shape, fill..color = mark.color);
    }
    final index = hovered;
    if (index != null && index < marks.length) {
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = outline;
      canvas.drawRRect(marks[index].shape.inflate(1), stroke);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.marks != marks || old.hovered != hovered || old.outline != outline;
}

// --- bars over time -----------------------------------------------------------

/// Bars standing on a baseline, one per value, [step] apart: words a week, a
/// word's uses a month. The largest value is labelled at the left. An empty
/// period keeps a one-pixel tick, so the baseline still reads, and every bar
/// answers the pointer over the chart's full height.
class ColumnChart extends StatelessWidget {
  const ColumnChart({
    super.key,
    required this.values,
    required this.step,
    this.height = 64,
    this.onTap,
  });

  final List<(int, String)> values;
  final double step;
  final double height;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final most = values.fold(0, (most, value) => math.max(most, value.$1));
    final width = math.max(step - markGap, 1.0);
    final marks = [
      for (final (index, (value, tip)) in values.indexed)
        Mark(
          value == 0
              ? RRect.fromLTRBR(index * step, height - 1, index * step + width, height, Radius.zero)
              : RRect.fromLTRBAndCorners(
                  index * step,
                  height - math.max(height * value / most, 2),
                  index * step + width,
                  height,
                  topLeft: _barRadius,
                  topRight: _barRadius,
                ),
          value == 0 ? look.colors.rule : look.colors.shades[3],
          tip,
          hit: Rect.fromLTWH(index * step, 0, step, height),
        ),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: rowLabelWidth - 8,
          // A long number shrinks to fit: on two lines it would not read as one.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topRight,
            child: Text(thousands(most), style: axisStyle(context)),
          ),
        ),
        const SizedBox(width: 8),
        MarkChart(size: Size(values.length * step, height), marks: marks, onTap: onTap),
      ],
    );
  }
}

// --- heat grids ---------------------------------------------------------------

/// One cell of a [HeatGrid]: its shade (0 for nothing, up to 4) and its tip.
typedef HeatCell = (int level, String tip);

/// Cells in columns, shaded by amount: a year of days, a week of hours.
/// A null cell is left blank (a day still to come).
class HeatGrid extends StatelessWidget {
  const HeatGrid({
    super.key,
    required this.columns,
    required this.cellWidth,
    required this.cellHeight,
  });

  final List<List<HeatCell?>> columns;
  final double cellWidth;
  final double cellHeight;

  @override
  Widget build(BuildContext context) {
    final shades = Look.of(context).colors.shades;
    final rows = columns.fold(0, (most, column) => math.max(most, column.length));
    final marks = <Mark>[
      for (final (x, column) in columns.indexed)
        for (final (y, cell) in column.indexed)
          if (cell != null)
            Mark(
              RRect.fromLTRBR(
                x * (cellWidth + markGap),
                y * (cellHeight + markGap),
                x * (cellWidth + markGap) + cellWidth,
                y * (cellHeight + markGap) + cellHeight,
                _barRadius,
              ),
              shades[cell.$1.clamp(0, shades.length - 1)],
              cell.$2,
            ),
    ];
    return MarkChart(
      size: Size(
        columns.length * (cellWidth + markGap) - markGap,
        rows * (cellHeight + markGap) - markGap,
      ),
      marks: marks,
    );
  }
}

/// less ▢▢▢▢▢ more
class ShadeKey extends StatelessWidget {
  const ShadeKey({super.key});

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('less', style: look.type.small),
        const SizedBox(width: 6),
        for (final shade in look.colors.shades)
          Padding(
            padding: const EdgeInsets.only(right: markGap),
            child: Container(
              width: cellSize,
              height: cellSize,
              decoration: BoxDecoration(
                color: shade,
                borderRadius: const BorderRadius.all(_barRadius),
              ),
            ),
          ),
        const SizedBox(width: 4),
        Text('more', style: look.type.small),
      ],
    );
  }
}

// --- labels -------------------------------------------------------------------

/// Axis labels at chosen distances along a chart.
class PlacedLabels extends StatelessWidget {
  const PlacedLabels({super.key, required this.labels, required this.width, this.vertical = false});

  /// Each label's distance from the start, and its text.
  final List<(double, String)> labels;

  /// The chart's width (or, for [vertical] labels, its height).
  final double width;

  /// Down the left side, each label centred on its distance, instead of along
  /// the bottom starting at it.
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final style = axisStyle(context);
    final size = style.fontSize!;
    return SizedBox(
      width: vertical ? rowLabelWidth : width,
      height: vertical ? width : size + 2,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final (at, text) in labels)
            Positioned(
              left: vertical ? 0 : at,
              top: vertical ? at - size / 2 : 0,
              child: Text(text, style: style, softWrap: false),
            ),
        ],
      ),
    );
  }
}

// --- the laws of word frequency -----------------------------------------------

/// The (log x, log y) points a line was fitted to, with the line through them.
/// The axes are marked at powers of ten and labelled with the plain numbers.
class LogLogPlot extends StatefulWidget {
  const LogLogPlot({
    super.key,
    required this.fit,
    required this.describe,
    required this.width,
    this.height = 220,
  });

  final PlotLine fit;

  /// What a point (in log10 coordinates) stands for, for its tip.
  final String Function(double x, double y) describe;
  final double width;
  final double height;

  @override
  State<LogLogPlot> createState() => _LogLogPlotState();
}

class _LogLogPlotState extends State<LogLogPlot> {
  int? _hovered;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final frame = _PlotFrame(widget.fit, Size(widget.width, widget.height), axisStyle(context));
    int? pointAt(Offset position) {
      int? nearest;
      var best = 12.0;
      for (final (index, (x, y)) in widget.fit.points.indexed) {
        final distance = (frame.at(x, y) - position).distance;
        if (distance < best) (best, nearest) = (distance, index);
      }
      return nearest;
    }

    return TipLayer(
      tipAt: (position) {
        final index = pointAt(position);
        if (index == null) return null;
        final (x, y) = widget.fit.points[index];
        return Tip(widget.describe(x, y), Rect.fromCircle(center: frame.at(x, y), radius: 4));
      },
      onChanged: (tip) =>
          setState(() => _hovered = tip == null ? null : pointAt(tip.anchor.center)),
      child: CustomPaint(
        size: Size(widget.width, widget.height),
        painter: _LogLogPainter(frame, widget.fit, look, _hovered),
      ),
    );
  }
}

/// Where things go in a log-log plot.
class _PlotFrame {
  _PlotFrame(PlotLine fit, this.size, this.style) {
    final xs = [for (final (x, _) in fit.points) x];
    final ys = [for (final (_, y) in fit.points) y];
    xLow = xs.reduce(math.min).floor();
    xHigh = math.max(xs.reduce(math.max).ceil(), xLow + 1);
    yLow = ys.reduce(math.min).floor();
    yHigh = math.max(ys.reduce(math.max).ceil(), yLow + 1);
    final widest = [for (var e = yLow; e <= yHigh; e++) _measure(decadeLabel(e)).width]
        .reduce(math.max);
    left = widest + 2 * tick + 4;
    right = size.width - _measure(decadeLabel(xHigh)).width / 2 - 4;
  }

  final Size size;
  final TextStyle style;
  static const tick = 4.0;
  static const top = 8.0;
  late final int xLow, xHigh, yLow, yHigh;
  late final double left, right;
  double get bottom => size.height - 24;

  /// Label every so many powers of ten along the bottom, so that none runs into
  /// the next.
  int get xLabelEvery {
    final apart = (right - left) / (xHigh - xLow);
    return ((_measure(decadeLabel(xHigh)).width + 8) / apart).ceil();
  }

  Offset at(double x, double y) => Offset(
    left + (x - xLow) / (xHigh - xLow) * (right - left),
    bottom - (y - yLow) / (yHigh - yLow) * (bottom - top),
  );

  Size _measure(String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }
}

/// 1, 10, 100, 1,000, 10,000
String decadeLabel(int exponent) => thousands(math.pow(10, exponent).round());

class _LogLogPainter extends CustomPainter {
  _LogLogPainter(this.frame, this.fit, this.look, this.hovered);

  final _PlotFrame frame;
  final PlotLine fit;
  final Look look;
  final int? hovered;

  @override
  void paint(Canvas canvas, Size size) {
    final colors = look.colors;
    final rule = Paint()
      ..color = colors.rule
      ..strokeWidth = 1;
    final f = frame;
    canvas
      ..drawLine(Offset(f.left, f.bottom), Offset(f.right, f.bottom), rule)
      ..drawLine(Offset(f.left, _PlotFrame.top), Offset(f.left, f.bottom), rule);
    for (var e = f.xLow; e <= f.xHigh; e += f.xLabelEvery) {
      final x = f.at(e.toDouble(), f.yLow.toDouble()).dx;
      canvas.drawLine(Offset(x, f.bottom), Offset(x, f.bottom + _PlotFrame.tick), rule);
      paintLabel(canvas, decadeLabel(e), f.style, Offset(x, f.bottom + 8), const Alignment(0, -1));
    }
    for (var e = f.yLow; e <= f.yHigh; e++) {
      final y = f.at(f.xLow.toDouble(), e.toDouble()).dy;
      canvas.drawLine(Offset(f.left - _PlotFrame.tick, y), Offset(f.left, y), rule);
      paintLabel(canvas, decadeLabel(e), f.style, Offset(f.left - 8, y), const Alignment(1, 0));
    }

    final xs = [for (final (x, _) in fit.points) x];
    final from = xs.reduce(math.min), to = xs.reduce(math.max);
    // A line fitted to some of the points can pass far from the others.
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(f.left, _PlotFrame.top, f.right, f.bottom))
      ..drawLine(
        f.at(from, fit.intercept + fit.slope * from),
        f.at(to, fit.intercept + fit.slope * to),
        Paint()
          ..color = colors.ink
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      )
      ..restore();
    for (final (index, (x, y)) in fit.points.indexed) {
      paintDot(canvas, f.at(x, y), index == hovered ? 5 : 3.5, colors.detail, colors.panel);
    }
  }

  @override
  bool shouldRepaint(_LogLogPainter old) =>
      old.fit != fit || old.hovered != hovered || old.look != look;
}

// --- a tracker over time ------------------------------------------------------

/// A scale's or a number's value on each day it was answered, as a line over
/// time, with a crosshair and the exact value under the pointer.
///
/// Daily answers are noisy, so from [smoothFrom] days on each day becomes a
/// small dot and the line follows the average of the week around it.
class ValueLine extends StatefulWidget {
  const ValueLine({
    super.key,
    required this.points,
    required this.low,
    required this.high,
    required this.describe,
    required this.width,
    this.height = 120,
  });

  static const smoothFrom = 21;

  final List<(Day, double)> points;

  /// The value axis runs from [low] to [high].
  final double low;
  final double high;

  /// A day's tip, given its value and (once smoothed) its week's average.
  final String Function(Day day, double value, double? weekAverage) describe;
  final double width;
  final double height;

  @override
  State<ValueLine> createState() => _ValueLineState();
}

class _ValueLineState extends State<ValueLine> {
  int? _hovered;
  static const _labels = rowLabelWidth;
  static const _top = 6.0, _bottom = 6.0;

  bool get _smoothed => widget.points.length >= ValueLine.smoothFrom;

  /// For each day, the average of the days answered within three days of it.
  late List<double> _weekAverages = _averages();

  @override
  void didUpdateWidget(ValueLine old) {
    super.didUpdateWidget(old);
    if (!identical(old.points, widget.points)) _weekAverages = _averages();
  }

  List<double> _averages() {
    final points = widget.points;
    return [
      for (final (day, _) in points)
        () {
          final week = [
            for (final (other, value) in points)
              if (other.difference(day).inDays.abs() <= 3) value,
          ];
          return week.reduce((a, b) => a + b) / week.length;
        }(),
    ];
  }

  Offset _at(Day day, double value) {
    final first = widget.points.first.$1, last = widget.points.last.$1;
    final span = math.max(last.difference(first).inDays, 1);
    final across = widget.points.length == 1 ? 0.5 : day.difference(first).inDays / span;
    final up = (value - widget.low) / math.max(widget.high - widget.low, 1e-9);
    return Offset(
      _labels + across * (widget.width - _labels - 4),
      _top + (1 - up) * (widget.height - _top - _bottom),
    );
  }

  int? _nearest(Offset position) {
    if (position.dx < _labels - 8) return null;
    int? nearest;
    var best = double.infinity;
    for (final (index, (day, value)) in widget.points.indexed) {
      final distance = (_at(day, value).dx - position.dx).abs();
      if (distance < best) (best, nearest) = (distance, index);
    }
    return nearest;
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final points = widget.points;
    final days = [for (final (day, value) in points) _at(day, value)];
    return TipLayer(
      tipAt: (position) {
        final index = _nearest(position);
        if (index == null) return null;
        final (day, value) = points[index];
        return Tip(
          widget.describe(day, value, _smoothed ? _weekAverages[index] : null),
          Rect.fromCircle(center: days[index], radius: 5),
        );
      },
      onChanged: (tip) =>
          setState(() => _hovered = tip == null ? null : _nearest(tip.anchor.center)),
      child: CustomPaint(
        size: Size(widget.width, widget.height),
        painter: _ValueLinePainter(
          days: days,
          line: _smoothed
              ? [for (final (index, (day, _)) in points.indexed) _at(day, _weekAverages[index])]
              : days,
          smoothed: _smoothed,
          hovered: _hovered,
          look: look,
          axisStyle: axisStyle(context),
          labels: (_trim(widget.high), _trim(widget.low)),
          top: _top,
          bottom: widget.height - _bottom,
        ),
      ),
    );
  }
}

/// 4, 6.5: a value without a needless ".0".
String _trim(double value) =>
    value == value.roundToDouble() ? thousands(value.round()) : value.toStringAsFixed(1);

class _ValueLinePainter extends CustomPainter {
  _ValueLinePainter({
    required this.days,
    required this.line,
    required this.smoothed,
    required this.hovered,
    required this.look,
    required this.axisStyle,
    required this.labels,
    required this.top,
    required this.bottom,
  });

  /// Where each day's value falls, and where the line runs.
  final List<Offset> days;
  final List<Offset> line;
  final bool smoothed;
  final int? hovered;
  final Look look;
  final TextStyle axisStyle;
  final (String, String) labels;
  final double top;
  final double bottom;

  @override
  void paint(Canvas canvas, Size size) {
    final colors = look.colors;
    final style = axisStyle;
    final rule = Paint()
      ..color = colors.rule
      ..strokeWidth = 1;
    const left = rowLabelWidth;
    canvas
      ..drawLine(Offset(left, top), Offset(size.width, top), rule)
      ..drawLine(Offset(left, bottom), Offset(size.width, bottom), rule);
    paintLabel(canvas, labels.$1, style, Offset(left - 8, top), const Alignment(1, 0));
    paintLabel(canvas, labels.$2, style, Offset(left - 8, bottom), const Alignment(1, 0));

    final index = hovered;
    if (index != null) {
      final x = days[index].dx;
      canvas.drawLine(Offset(x, top), Offset(x, bottom), rule..color = colors.faint);
    }
    if (smoothed) {
      final dot = Paint()..color = colors.shades[2];
      for (final day in days) {
        canvas.drawCircle(day, 2, dot);
      }
    }
    if (line.length > 1) {
      canvas.drawPath(
        Path()..addPolygon(line, false),
        Paint()
          ..color = colors.shades[3]
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    if (!smoothed) {
      for (final day in days) {
        paintDot(canvas, day, 4, colors.shades[3], colors.panel);
      }
    }
    if (index != null) paintDot(canvas, days[index], 4.5, colors.ink, colors.panel);
  }

  @override
  bool shouldRepaint(_ValueLinePainter old) =>
      old.days != days || old.hovered != hovered || old.look != look;
}

// --- painting helpers ---------------------------------------------------------

/// A filled dot with a 2 px ring of the background around it, so dots that
/// overlap stay distinct.
void paintDot(Canvas canvas, Offset center, double radius, Color fill, Color ring) {
  canvas
    ..drawCircle(center, radius + 2, Paint()..color = ring)
    ..drawCircle(center, radius, Paint()..color = fill);
}

/// [text] placed so that [align] of its box (-1 left or top, 1 right or
/// bottom) sits at [at].
void paintLabel(Canvas canvas, String text, TextStyle style, Offset at, Alignment align) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(
    canvas,
    at - Offset((align.x + 1) / 2 * painter.width, (align.y + 1) / 2 * painter.height),
  );
  painter.dispose();
}
