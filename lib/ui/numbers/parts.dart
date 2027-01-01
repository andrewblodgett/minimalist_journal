/// What the sections of the Numbers page share.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../charts.dart';
import '../format.dart';
import '../tips.dart';
import '../typography.dart';

const _noteWidth = 600.0;
const _wordColumn = 160.0;
const _countColumn = 72.0;

const weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// A sentence of explanation, kept to a readable width.
class NumbersNote extends StatelessWidget {
  const NumbersNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: _noteWidth),
    child: Text(text, style: Look.of(context).type.small),
  );
}

/// A fixed-width chart that scrolls sideways in a window narrower than it.
class WideChart extends StatelessWidget {
  const WideChart(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SingleChildScrollView(scrollDirection: Axis.horizontal, child: child);
}

/// "1 day", "41 days"
String daysLabel(int count) => '${thousands(count)} day${count == 1 ? '' : 's'}';

/// 4, 6.5: a number without a needless ".0".
String plainNumber(double value) =>
    value == value.roundToDouble() ? thousands(value.round()) : value.toStringAsFixed(1);

/// A label, a bar for its share of the largest, and its count; [onTap] makes
/// the row a link.
class BarRow extends StatelessWidget {
  const BarRow({
    super.key,
    required this.label,
    required this.count,
    required this.fraction,
    required this.tip,
    this.onTap,
  });

  final String label;
  final int count;
  final double fraction;
  final String tip;
  final VoidCallback? onTap;

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    Widget row(bool hovered) => SizedBox(
      height: 24,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final room =
              math.min(constraints.maxWidth, chartWidth) - _wordColumn - _countColumn - 2 * _gap;
          final bar = math.max(room * fraction, 2.0); // a little of it always shows
          return Row(
            children: [
              SizedBox(
                width: _wordColumn,
                child: Text(
                  label,
                  style: look.type.text.copyWith(color: hovered ? look.colors.ink : null),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: _gap),
              Container(
                width: bar,
                height: cellSize - 2,
                decoration: BoxDecoration(
                  color: hovered ? look.colors.ink : look.colors.shades[3],
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(2)),
                ),
              ),
              SizedBox(width: math.max(room - bar, 0) + _gap),
              SizedBox(
                width: _countColumn,
                child: Text(
                  thousands(count),
                  style: JournalType.of(context).figure,
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          );
        },
      ),
    );
    final onTap = this.onTap;
    return Tipped(
      tip,
      child: onTap == null
          ? row(false)
          : Clickable(
              onTap: onTap,
              builder: (context, hovered, focused) => row(hovered || focused),
            ),
    );
  }
}
