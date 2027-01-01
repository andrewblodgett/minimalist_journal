/// When you write: the last year day by day, and the week hour by hour.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/dates.dart';
import '../../core/stats.dart';
import '../charts.dart';
import '../format.dart';
import 'parts.dart';

class YearSection extends StatelessWidget {
  const YearSection({super.key, required this.report});

  final Report report;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final weeks = calendarColumns(report.today);
    final days = [
      for (final week in weeks)
        for (final day in week) ?day,
    ];
    int wordsOn(Day day) => report.daily[day] ?? 0;
    final thresholds = intensityThresholds(days.map(wordsOn));
    final daysWritten = days.where((day) => wordsOn(day) > 0).length;
    final yearWords = days.fold(0, (sum, day) => sum + wordsOn(day));

    return LayoutBuilder(
      builder: (context, constraints) {
        // The weeks narrow to fit the column, down to days still worth
        // telling apart; narrower than that, the calendar scrolls sideways.
        final step = ((constraints.maxWidth - rowLabelWidth) / weeks.length).floorToDouble().clamp(
          _narrowestDay,
          cellStep,
        );
        final cell = step - markGap;
        final width = rowLabelWidth + weeks.length * step;

        final monthLabels = <(double, String)>[];
        var lastLabelled = -3;
        for (final (index, week) in weeks.indexed) {
          final first = week.where((day) => day != null && day.day == 1).firstOrNull;
          if (first != null && index - lastLabelled >= 3) {
            monthLabels.add((rowLabelWidth + index * step, shortMonth(first)));
            lastLabelled = index;
          }
        }

        return WideChart(
          SizedBox(
            width: width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ColumnChart(
                  step: step,
                  values: [
                    for (final (monday, words) in report.weekly)
                      (words, 'Week of ${monday.day} ${monthName(monday)}: ${wordsLabel(words)}'),
                  ],
                ),
                const SizedBox(height: 10),
                PlacedLabels(labels: monthLabels, width: width),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PlacedLabels(
                      vertical: true,
                      width: 7 * step,
                      labels: [
                        for (final row in [0, 2, 4])
                          (row * step + cell / 2, weekdayNames[row].substring(0, 3)),
                      ],
                    ),
                    HeatGrid(
                      cellWidth: cell,
                      cellHeight: cell,
                      columns: [
                        for (final week in weeks)
                          [
                            for (final day in week)
                              if (day == null)
                                null
                              else
                                (
                                  intensityLevel(wordsOn(day), thresholds),
                                  '${fullDate(day)}: '
                                      '${wordsOn(day) > 0 ? wordsLabel(wordsOn(day)) : 'nothing written'}',
                                ),
                          ],
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const SizedBox(width: rowLabelWidth),
                    Expanded(
                      child: Text(
                        '${thousands(daysWritten)} days written, ${wordsLabel(yearWords)}',
                        style: look.type.small,
                      ),
                    ),
                    const ShadeKey(),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The narrowest a day may get in the year calendar, gap included.
const _narrowestDay = 6.0;

class HoursSection extends StatelessWidget {
  const HoursSection({super.key, required this.report});

  final Report report;

  static const _rowHeight = 14.0;

  @override
  Widget build(BuildContext context) {
    final grid = report.times;
    final thresholds = intensityThresholds([for (final row in grid) ...row]);
    var (busiestDay, busiestHour) = (0, 0);
    for (var day = 0; day < 7; day++) {
      for (var hour = 0; hour < 24; hour++) {
        if (grid[day][hour] > grid[busiestDay][busiestHour]) {
          (busiestDay, busiestHour) = (day, hour);
        }
      }
    }
    String slot(int day, int hour) =>
        '${weekdayNames[day]}s between ${hourName(hour)} and ${hourName((hour + 1) % 24)}';

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(constraints.maxWidth, chartWidth);
        final hourStep = ((width - rowLabelWidth) / 24).floorToDouble();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WideChart(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PlacedLabels(
                        vertical: true,
                        width: 7 * (_rowHeight + markGap),
                        labels: [
                          for (var day = 0; day < 7; day++)
                            (
                              day * (_rowHeight + markGap) + _rowHeight / 2,
                              weekdayNames[day].substring(0, 3),
                            ),
                        ],
                      ),
                      HeatGrid(
                        cellWidth: hourStep - markGap,
                        cellHeight: _rowHeight,
                        columns: [
                          for (var hour = 0; hour < 24; hour++)
                            [
                              for (var day = 0; day < 7; day++)
                                (
                                  intensityLevel(grid[day][hour], thresholds),
                                  '${slot(day, hour)}: ${entriesLabel(grid[day][hour])}',
                                ),
                            ],
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  PlacedLabels(
                    width: width,
                    labels: [
                      for (final hour in [0, 6, 12, 18])
                        (rowLabelWidth + hour * hourStep, hourName(hour)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            NumbersNote(
              'You most often start writing on ${slot(busiestDay, busiestHour)}. '
              'Times are local to where each entry was written.',
            ),
          ],
        );
      },
    );
  }
}
