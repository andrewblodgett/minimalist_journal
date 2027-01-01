/// How rich your vocabulary is, and the two laws fitted to it.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/stats.dart';
import '../charts.dart';
import '../format.dart';
import '../typography.dart';
import 'parts.dart';

class VocabularySection extends StatelessWidget {
  const VocabularySection({super.key, required this.report});

  final Report report;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final vocabulary = report.vocabulary;
    final zipf = report.zipf, heaps = report.heaps;
    final rows = [
      ('Words written', thousands(vocabulary.tokens)),
      ('Different words', thousands(vocabulary.distinct)),
      ('Different words per word written', vocabulary.typeTokenRatio.toStringAsFixed(3)),
      (
        'Words used only once',
        '${thousands(vocabulary.hapax)} (${(vocabulary.hapaxShare * 100).round()}% of '
            'different words)',
      ),
      if (zipf != null)
        (
          'Zipf exponent s',
          '${zipf.exponent.toStringAsFixed(2)} ± ${zipf.error.toStringAsFixed(2)}    '
              'p ${zipf.plausibility.toStringAsFixed(2)}',
        ),
      if (heaps != null)
        (
          'Heaps exponent b',
          '${heaps.beta.toStringAsFixed(2)}    K ${heaps.k.toStringAsFixed(1)}    '
              'R² ${heaps.rSquared.toStringAsFixed(3)}',
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (name, value) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SizedBox(width: 300, child: Text(name, style: look.type.small)),
                Flexible(child: Text(value, style: JournalType.of(context).figure)),
              ],
            ),
          ),
        const SizedBox(height: 10),
        const NumbersNote(
          'The share of different words always falls as you write more, so it only '
          'compares fairly between stretches of equal length. The Heaps exponent is the '
          'length-free way to say the same thing.',
        ),
        const SizedBox(height: 28),
        if (zipf == null && heaps == null)
          const NumbersNote(
            'Zipf’s and Heaps’ laws need a few hundred words before they can be fitted. '
            'Keep writing.',
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              // Side by side, unless that leaves too little to read a plot by.
              final half = (constraints.maxWidth - 48) / 2;
              final width = math.min(half < 220 ? constraints.maxWidth : half, 400.0);
              return Wrap(
                spacing: 48,
                runSpacing: 36,
                children: [
                  if (zipf != null)
                    _Law(
                      title: 'Times used, against rank',
                      width: width,
                      plot: LogLogPlot(
                        fit: zipf.line,
                        width: width,
                        describe: (x, y) =>
                            'Word ${thousands(math.pow(10, x).round())} by use: '
                            'used ${thousands(math.pow(10, y).round())} times',
                      ),
                      formula:
                          'log f = ${zipf.line.intercept.toStringAsFixed(2)} − '
                          '${zipf.exponent.toStringAsFixed(2)} log r',
                      explanation:
                          'Zipf’s law: your r-th most used word appears about C / r^s times. '
                          'Most English prose has s near 1. Fitted by maximum likelihood to '
                          'words used at least ${_times(zipf.fewestUses)}. ${_verdict(zipf)}',
                    ),
                  if (heaps != null)
                    _Law(
                      title: 'Different words, against words written',
                      width: width,
                      plot: LogLogPlot(
                        fit: heaps.line,
                        width: width,
                        describe: (x, y) =>
                            'After ${thousands(math.pow(10, x).round())} words: '
                            '${thousands(math.pow(10, y).round())} different',
                      ),
                      formula:
                          'log V = ${heaps.line.intercept.toStringAsFixed(2)} + '
                          '${heaps.beta.toStringAsFixed(2)} log n',
                      explanation:
                          'Heaps’ law: after n words you have used about K · n^b different '
                          'ones. The higher b is, the more new words you keep reaching for.',
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

String _times(int count) => switch (count) {
  1 => 'once',
  2 => 'twice',
  _ => '$count times',
};

/// What the test of Zipf's law says, in words. 0.1 is where its authors draw the line.
String _verdict(ZipfFit zipf) {
  final percent = (zipf.plausibility * 100).round();
  final share =
      'made-up words that follow the law exactly fit it this badly '
      '${percent == 0 ? 'less than 1' : percent}% of the time (p)';
  return zipf.plausibility < 0.1
      ? 'Yours probably do not follow it: $share.'
      : 'Yours could well follow it: $share.';
}

class _Law extends StatelessWidget {
  const _Law({
    required this.title,
    required this.width,
    required this.plot,
    required this.formula,
    required this.explanation,
  });

  final String title;
  final double width;
  final Widget plot;
  final String formula;
  final String explanation;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: look.type.text),
          const SizedBox(height: 10),
          plot,
          const SizedBox(height: 6),
          Text(formula, style: JournalType.of(context).figureSmall),
          const SizedBox(height: 6),
          Text(explanation, style: look.type.small),
        ],
      ),
    );
  }
}
