/// The words you use most, the new ones, and one looked up.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/dates.dart';
import '../../core/stats.dart';
import '../charts.dart';
import '../format.dart';
import 'parts.dart';

const _topWordsShown = 20;
const _newWordsShown = 40;

class TopWords extends StatelessWidget {
  const TopWords({super.key, required this.report, required this.onWord});

  final Report report;
  final ValueChanged<String> onWord;

  @override
  Widget build(BuildContext context) {
    final words = report.topWords.take(_topWordsShown).toList();
    if (words.isEmpty) return const NumbersNote('Not enough writing yet to rank your words.');
    final most = words.first.count;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final stat in words)
          BarRow(
            label: stat.word,
            count: stat.count,
            fraction: stat.count / most,
            tip:
                'First used ${plainDate(stat.firstUsed.wall)}, '
                'last used ${plainDate(stat.lastUsed.wall)}',
            onTap: () => onWord(stat.word),
          ),
        const SizedBox(height: 12),
        const NumbersNote(
          'Your most used words, leaving out common ones like “the” and “because”. '
          'Choose one to see it over time.',
        ),
      ],
    );
  }
}

class NewWords extends StatelessWidget {
  const NewWords({super.key, required this.report, required this.onWord});

  final Report report;
  final ValueChanged<String> onWord;

  @override
  Widget build(BuildContext context) {
    if (report.startedThisMonth) {
      return const NumbersNote('Your journal began this month, so every word is new.');
    }
    final fresh = report.newThisMonth;
    if (fresh.isEmpty) return const NumbersNote('No new words yet this month.');
    final look = Look.of(context);
    final noun = fresh.length == 1 ? 'word' : 'words';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NumbersNote('${thousands(fresh.length)} $noun you used for the first time this month.'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            for (final stat in fresh.take(_newWordsShown))
              TextLink(stat.word, style: look.type.text, onTap: () => onWord(stat.word)),
          ],
        ),
      ],
    );
  }
}

/// One word's uses, month by month.
class WordOverTime extends StatelessWidget {
  const WordOverTime(this.word, this.usage, this.report, {super.key});

  final String word;
  final List<(Day, int)>? usage;
  final Report report;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final stat = report.words[word];
    if (stat == null) return NumbersNote('You haven’t used “$word” yet.');
    final usage = this.usage;
    final times = stat.count == 1 ? 'once' : '${thousands(stat.count)} times';
    final summary = Text(
      '“$word”: $times, first on ${fullDate(stat.firstUsed.wall)}, '
      'last on ${fullDate(stat.lastUsed.wall)}.',
      style: look.type.text,
    );
    if (usage == null || usage.isEmpty) return summary;
    return LayoutBuilder(
      builder: (context, constraints) =>
          _chart(look, summary, usage, math.min(constraints.maxWidth, chartWidth)),
    );
  }

  Widget _chart(Look look, Widget summary, List<(Day, int)> usage, double width) {
    final step = ((width - rowLabelWidth) / usage.length).floorToDouble().clamp(3.0, 26.0);
    String monthTip((Day, int) month) {
      final (day, count) = month;
      return '${monthName(day)} ${day.year}: '
          '${count == 1 ? 'once' : '${thousands(count)} times'}';
    }

    final first = usage.first.$1, last = usage.last.$1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        summary,
        const SizedBox(height: 14),
        WideChart(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ColumnChart(
                step: step,
                values: [for (final month in usage) (month.$2, monthTip(month))],
              ),
              const SizedBox(height: 8),
              PlacedLabels(
                width: rowLabelWidth + usage.length * step + 80,
                labels: [
                  (rowLabelWidth, '${shortMonth(first)} ${first.year}'),
                  if (usage.length > 1)
                    (rowLabelWidth + (usage.length - 1) * step, '${shortMonth(last)} ${last.year}'),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
