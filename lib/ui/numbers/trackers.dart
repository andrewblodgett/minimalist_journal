/// Your trackers, each summed up to suit its kind.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/dates.dart';
import '../../core/forms.dart';
import '../../core/stats.dart';
import '../charts.dart';
import '../format.dart';
import '../typography.dart';
import 'parts.dart';

class TrackerSummary extends StatelessWidget {
  const TrackerSummary(this.summary, {super.key});

  final FieldSummary summary;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final field = summary.field;
    final title = field.archived ? '${field.label} (archived)' : field.label;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: look.type.text),
          const SizedBox(height: 8),
          switch (summary) {
            CheckboxSummary() => _Checks(summary as CheckboxSummary),
            ValueSummary() => _Values(summary as ValueSummary),
            ChoiceSummary() => _Choices(summary as ChoiceSummary),
            TextSummary() => _Answers(summary as TextSummary),
          },
        ],
      ),
    );
  }
}

/// A checkbox: the share of days it was checked, and the last half year.
class _Checks extends StatelessWidget {
  const _Checks(this.summary);

  final CheckboxSummary summary;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final shades = look.colors.shades;
    final weeks = calendarColumns(addDays(summary.written.last, 0), weeks: 26);
    HeatCell? cell(Day? day) {
      if (day == null) return null;
      if (summary.checked.contains(day)) return (4, '${fullDate(day)}: checked');
      if (summary.written.contains(day)) return (1, '${fullDate(day)}: not checked');
      return (0, '${fullDate(day)}: no entry');
    }

    Widget swatch(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: cellSize,
          height: cellSize,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 6),
        Text(label, style: look.type.small),
      ],
    );

    return Wrap(
      spacing: 40,
      runSpacing: 16,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 220,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${(summary.share * 100).round()}%', style: JournalType.of(context).figureLarge),
              Text(
                'checked on ${thousands(summary.checked.length)} of the '
                '${thousands(summary.written.length)} days you wrote since '
                '${plainDate(summary.since)}',
                style: look.type.small,
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HeatGrid(
              cellWidth: cellSize,
              cellHeight: cellSize,
              columns: [
                for (final week in weeks) [for (final day in week) cell(day)],
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              children: [swatch(shades[4], 'checked'), swatch(shades[1], 'wrote, not checked')],
            ),
          ],
        ),
      ],
    );
  }
}

/// A scale or a number: its average and a line over time.
class _Values extends StatelessWidget {
  const _Values(this.summary);

  final ValueSummary summary;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final field = summary.field;
    final unit = field.unit.isEmpty ? '' : ' ${field.unit}';
    String value(double v) => '${plainNumber(v)}$unit';
    final isScale = field.kind == FieldKind.scale;
    var low = isScale ? field.low.toDouble() : summary.lowest;
    var high = isScale ? field.high.toDouble() : summary.highest;
    if (high <= low) (low, high) = (low - 1, high + 1);
    final range = isScale ? ' on a scale of ${field.low} to ${field.high}' : '';
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Averages ${value(summary.mean)}$range over ${daysLabel(summary.daily.length)}, '
            'from ${value(summary.lowest)} to ${value(summary.highest)}.'
            '${summary.daily.length >= ValueLine.smoothFrom ? ' Each dot is a day; the line '
                      'follows the average of the week around it.' : ''}',
            style: look.type.small,
          ),
          const SizedBox(height: 10),
          ValueLine(
            points: summary.daily,
            low: low,
            high: high,
            width: math.min(constraints.maxWidth, chartWidth),
            describe: (day, v, week) =>
                '${fullDate(day)}: ${value(v)}'
                '${week == null ? '' : ', ${value(week)} over the week around it'}',
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: rowLabelWidth),
            child: SizedBox(
              width: math.min(constraints.maxWidth, chartWidth) - rowLabelWidth,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(plainDate(summary.daily.first.$1), style: axisStyle(context)),
                  if (summary.daily.length > 1)
                    Text(plainDate(summary.daily.last.$1), style: axisStyle(context)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A choice: how often each option was picked.
class _Choices extends StatelessWidget {
  const _Choices(this.summary);

  final ChoiceSummary summary;

  @override
  Widget build(BuildContext context) {
    final total = summary.counts.fold(0, (sum, option) => sum + option.$2);
    final most = summary.counts.fold(1, (most, option) => math.max(most, option.$2));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (option, count) in summary.counts)
          BarRow(
            label: option,
            count: count,
            fraction: count / most,
            tip: '$option: ${entriesLabel(count)}, ${(100 * count / math.max(total, 1)).round()}%',
          ),
      ],
    );
  }
}

/// Short text: the latest answers.
class _Answers extends StatelessWidget {
  const _Answers(this.summary);

  final TextSummary summary;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Answered on ${daysLabel(summary.answeredDays)}. The latest:', style: look.type.small),
        const SizedBox(height: 6),
        for (final (day, answer) in summary.recent)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${plainDate(day)}   ',
                    style: JournalType.of(context).figureSmall,
                  ),
                  TextSpan(text: answer, style: look.type.text),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
