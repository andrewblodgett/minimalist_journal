/// The totals at the top of the Numbers page.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/dates.dart';
import '../../core/stats.dart';
import '../app_state.dart';
import '../format.dart';
import '../tips.dart';
import '../typography.dart';

class Headline extends StatelessWidget {
  const Headline({super.key, required this.report, required this.app});

  final Report report;
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final totals = report.totals, streaks = report.streaks;
    final longest = totals.longest;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 48,
          runSpacing: 28,
          children: [
            _Figure(thousands(totals.entries), 'entries'),
            _Figure(thousands(totals.words), 'words'),
            _Figure(
              thousands(totals.daysWritten),
              'days written',
              about: 'Days with at least one entry.',
            ),
            _Figure(
              thousands(totals.medianWords.round()),
              'words in a typical entry',
              about:
                  'The median: half your entries are shorter. '
                  'The mean is ${thousands(totals.meanWords.round())} words.',
            ),
            _Figure(
              thousands(streaks.current),
              'days in a row, now',
              about:
                  'Days in a row with an entry, up to today, '
                  'or up to yesterday while today is still blank.',
            ),
            _Figure(
              thousands(streaks.longest),
              'days in a row, at most',
              about: 'Your longest run of days with an entry.',
            ),
          ],
        ),
        if (longest != null) ...[
          const SizedBox(height: 24),
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'The longest entry is ${wordsLabel(longest.words)}, from '
                '${fullDate(longest.created.wall)}.',
                style: look.type.small,
              ),
              TextLink('Open it', onTap: () => app.openEntry(longest), style: look.type.small),
            ],
          ),
        ],
      ],
    );
  }
}

/// A headline number with what it counts underneath, and more on hover.
class _Figure extends StatelessWidget {
  const _Figure(this.value, this.label, {this.about});

  final String value;
  final String label;
  final String? about;

  @override
  Widget build(BuildContext context) {
    final figure = SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: JournalType.of(context).figureLarge),
          const SizedBox(height: 2),
          Text(label, style: Look.of(context).type.small),
        ],
      ),
    );
    return about == null ? figure : Tipped(about!, child: figure);
  }
}
