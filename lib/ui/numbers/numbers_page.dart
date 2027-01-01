/// The Numbers page: totals and streaks, when and how much you write, where
/// you wrote, your trackers, your own dictionary, and two classic laws of word
/// statistics fitted to your writing.
///
/// The page draws a finished [Report], which [ReportKeeper] makes off the
/// interface's thread and keeps between visits. Each section is in a file of this
/// folder.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/stats.dart';
import '../../core/text.dart';
import '../app_state.dart';
import '../content_column.dart';
import '../report_keeper.dart';
import '../typography.dart';
import 'headline.dart';
import 'places.dart';
import 'relations.dart';
import 'times.dart';
import 'trackers.dart';
import 'vocabulary.dart';
import 'words.dart';

class NumbersPage extends StatefulWidget {
  const NumbersPage({super.key, required this.app});

  final AppState app;

  @override
  State<NumbersPage> createState() => _NumbersPageState();
}

class _NumbersPageState extends State<NumbersPage> {
  final _lookupKey = GlobalKey();
  final _lookupField = TextEditingController();

  /// The word looked up, and its uses month by month once counted.
  String? _word;
  List<(Day, int)>? _usage;

  AppState get app => widget.app;

  @override
  void dispose() {
    _lookupField.dispose();
    super.dispose();
  }

  /// Show [typed]'s first word over time, and bring the lookup into view.
  Future<void> _lookUp(String typed, {bool reveal = true}) async {
    final words = tokenize(typed);
    if (words.isEmpty) return;
    final word = words.first;
    _lookupField.text = word;
    setState(() {
      _word = word;
      _usage = null;
    });
    final usage = await ReportKeeper.monthlyUsageOf(app.journal.entries, word);
    if (!mounted || _word != word) return;
    setState(() => _usage = usage);
    final section = _lookupKey.currentContext;
    if (reveal && section != null && section.mounted) {
      await Scrollable.ensureVisible(section, duration: const Duration(milliseconds: 300));
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.journal, app.reports]),
      builder: (context, _) {
        final journal = app.journal;
        if (journal.isLocked) {
          return _Message(
            'Your numbers are locked.',
            action: TextLink('Unlock', onTap: app.focusUnlock),
          );
        }
        final report = app.reports.reportFor(journal.entries, journal.form);
        if (report == null) return const _Message('Counting…');
        if (report.totals.entries == 0) {
          return const _Message('No entries yet, so nothing to count.');
        }
        return ColumnPage(
          journal: journal,
          bottom: 96,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('Numbers', style: JournalType.of(context).heading),
                  const SizedBox(width: 16),
                  if (app.reports.updating) Text('counting again…', style: look.type.small),
                ],
              ),
              const SizedBox(height: 28),
              Headline(report: report, app: app),
              _Section('The last year', [YearSection(report: report)]),
              _Section('When you write', [HoursSection(report: report)]),
              _Section('Where you wrote', [PlacesSection(app: app)]),
              if (report.trackers.isNotEmpty)
                _Section('Trackers', [
                  for (final summary in report.trackers) TrackerSummary(summary),
                ]),
              if (report.trackers.length > 1)
                _Section('Trackers together', [RelationsSection(relations: report.relations)]),
              _Section('Your words', [TopWords(report: report, onWord: _lookUp)]),
              _Section('New this month', [NewWords(report: report, onWord: _lookUp)]),
              _Section('Look up a word', key: _lookupKey, [
                SizedBox(
                  width: 280,
                  child: BoxedField(
                    controller: _lookupField,
                    hint: 'a word, then Enter',
                    onSubmitted: (typed) => _lookUp(typed, reveal: false),
                  ),
                ),
                if (_word != null) WordOverTime(_word!, _usage, report),
              ]),
              _Section('Vocabulary', [VocabularySection(report: report)]),
            ],
          ),
        );
      },
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(text, style: JournalType.of(context).lead),
        if (action != null) ...[const SizedBox(height: 14), action!],
      ],
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.children, {super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 52),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(title),
        const SizedBox(height: 8),
        const Hairline(),
        const SizedBox(height: 18),
        for (final (index, child) in children.indexed) ...[
          if (index > 0) const SizedBox(height: 18),
          child,
        ],
      ],
    ),
  );
}
