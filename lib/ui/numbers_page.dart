/// The Numbers page: what you have written, in figures.
///
/// For now the headline figures; the charts, the map of where you wrote, and
/// the tracker summaries come next.
library;

import 'package:flutter/widgets.dart';

import '../core/moment.dart';
import '../core/stats.dart';
import 'app_state.dart';
import 'format.dart';
import 'look.dart';
import 'typography.dart';
import 'widgets.dart';

class NumbersPage extends StatelessWidget {
  const NumbersPage({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return ListenableBuilder(
      listenable: app.journal,
      builder: (context, _) {
        final journal = app.journal;
        if (journal.isLocked) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Your numbers are locked.', style: look.type.lead),
                const SizedBox(height: 14),
                TextLink('Unlock', onTap: app.focusUnlock),
              ],
            ),
          );
        }
        final entries = journal.entries;
        final sums = totals(entries);
        final run = streaks({for (final e in entries) dayOf(e.created)}, dayOf(Moment.now()));
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(32, 40, 32, 80),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Numbers', style: look.type.heading),
                  const SizedBox(height: 28),
                  Wrap(
                    spacing: 48,
                    runSpacing: 28,
                    children: [
                      _Figure(thousands(sums.entries), 'entries'),
                      _Figure(thousands(sums.words), 'words'),
                      _Figure(thousands(sums.daysWritten), 'days written'),
                      _Figure(thousands(sums.medianWords.round()), 'words in a typical entry'),
                      _Figure(thousands(run.current), 'days in a row, now'),
                      _Figure(thousands(run.longest), 'days in a row, at most'),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A headline number with what it counts underneath.
class _Figure extends StatelessWidget {
  const _Figure(this.value, this.label);

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return SizedBox(
      width: 220,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: look.type.figureLarge),
          const SizedBox(height: 2),
          CapsText(label),
        ],
      ),
    );
  }
}
