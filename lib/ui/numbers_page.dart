/// The Numbers page: totals and streaks, when and how much you write, where
/// you wrote, your trackers, your own dictionary, and two classic laws of word
/// statistics fitted to your writing.
///
/// The page draws a finished [Report], which [ReportKeeper] makes off the
/// interface's thread and keeps between visits.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import '../core/entry.dart';
import '../core/forms.dart';
import '../core/geo.dart';
import '../core/map_data.dart';
import '../core/stats.dart';
import '../core/text.dart';
import 'app_state.dart';
import 'charts.dart';
import 'content_column.dart';
import 'format.dart';
import 'map_view.dart';
import 'report_keeper.dart';
import 'shell.dart';
import 'tips.dart';
import 'typography.dart';

const _noteWidth = 600.0;
const _topWordsShown = 20;
const _newWordsShown = 40;
const _wordColumn = 160.0;
const _countColumn = 72.0;

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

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
              _Headline(report: report, app: app),
              _Section('The last year', [_Year(report: report)]),
              _Section('When you write', [_Hours(report: report)]),
              _Section('Where you wrote', [_Where(app: app)]),
              if (report.trackers.isNotEmpty)
                _Section('Trackers', [
                  for (final summary in report.trackers) _TrackerSummary(summary),
                ]),
              _Section('Your words', [_TopWords(report: report, onWord: _lookUp)]),
              _Section('New this month', [_NewWords(report: report, onWord: _lookUp)]),
              _Section('Look up a word', key: _lookupKey, [
                SizedBox(
                  width: 280,
                  child: BoxedField(
                    controller: _lookupField,
                    hint: 'a word, then Enter',
                    onSubmitted: (typed) => _lookUp(typed, reveal: false),
                  ),
                ),
                if (_word != null) _WordOverTime(_word!, _usage, report),
              ]),
              _Section('Vocabulary', [_Vocabulary(report: report)]),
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

/// A sentence of explanation, kept to a readable width.
class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: _noteWidth),
    child: Text(text, style: Look.of(context).type.small),
  );
}

/// A fixed-width chart that scrolls sideways in a window narrower than it.
class _Wide extends StatelessWidget {
  const _Wide(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SingleChildScrollView(scrollDirection: Axis.horizontal, child: child);
}

// --- headline figures ---------------------------------------------------------

class _Headline extends StatelessWidget {
  const _Headline({required this.report, required this.app});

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

// --- the last year: words a week over a calendar of days ----------------------

class _Year extends StatelessWidget {
  const _Year({required this.report});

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

        return _Wide(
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
                          (row * step + cell / 2, _weekdays[row].substring(0, 3)),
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

// --- weekday by hour ------------------------------------------------------------

class _Hours extends StatelessWidget {
  const _Hours({required this.report});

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
        '${_weekdays[day]}s between ${hourName(hour)} and ${hourName((hour + 1) % 24)}';

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(constraints.maxWidth, chartWidth);
        final hourStep = ((width - rowLabelWidth) / 24).floorToDouble();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Wide(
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
                              _weekdays[day].substring(0, 3),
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
            _Note(
              'You most often start writing on ${slot(busiestDay, busiestHour)}. '
              'Times are local to where each entry was written.',
            ),
          ],
        );
      },
    );
  }
}

// --- where you wrote ------------------------------------------------------------

class _Where extends StatefulWidget {
  const _Where({required this.app});

  final AppState app;

  @override
  State<_Where> createState() => _WhereState();
}

class _WhereState extends State<_Where> {
  List<Entry>? _madeFrom;
  List<MapDot> _dots = const [];

  /// The same list of dots while the entries stay the same, so the map keeps
  /// its merged dots.
  List<MapDot> _dotsFor(List<Entry> entries) {
    if (!identical(entries, _madeFrom)) {
      _madeFrom = entries;
      _dots = [
        for (final entry in entries)
          if (entry.location case final spot?)
            MapDot(entry.id, project(spot.lat, spot.lon), entry.created),
      ];
    }
    return _dots;
  }

  void _open(List<MapDot> dots) {
    final middle = unproject((
      x: dots.map((dot) => dot.point.x).reduce((a, b) => a + b) / dots.length,
      y: dots.map((dot) => dot.point.y).reduce((a, b) => a + b) / dots.length,
    ));
    final near = coordinatesLabel(
      Location(lat: middle.lat, lon: middle.lon, source: Location.manual),
    );
    widget.app.showPlace(
      PlaceFilter('${entriesLabel(dots.length)} near $near', {for (final dot in dots) dot.id}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.app.journal.entries;
    final dots = _dotsFor(entries);
    final namedOnly = entries.where((e) => e.location == null && e.place != null).length;
    final notes = [
      if (dots.isEmpty)
        'No entries carry coordinates yet. New ones are stamped with where you write them.'
      else
        '${entriesLabel(dots.length)} with coordinates. Scroll to zoom, drag to move, and '
            'click a dot to list its entries.',
      if (namedOnly > 0)
        '${entriesLabel(namedOnly)} from the first version of the journal '
            '${namedOnly == 1 ? 'has' : 'have'} only a place name, so '
            '${namedOnly == 1 ? 'it is' : 'they are'} not on the map.',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MapView(dots: dots, onOpen: _open),
        const SizedBox(height: 12),
        _Note(notes.join(' ')),
      ],
    );
  }
}

// --- trackers -------------------------------------------------------------------

class _TrackerSummary extends StatelessWidget {
  const _TrackerSummary(this.summary);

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
    String value(double v) => '${_plain(v)}$unit';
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
            'Averages ${value(summary.mean)}$range over ${_days(summary.daily.length)}, '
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
          _BarRow(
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
        Text('Answered on ${_days(summary.answeredDays)}. The latest:', style: look.type.small),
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

/// "1 day", "41 days"
String _days(int count) => '${thousands(count)} day${count == 1 ? '' : 's'}';

/// 4, 6.5: a number without a needless ".0".
String _plain(double value) =>
    value == value.roundToDouble() ? thousands(value.round()) : value.toStringAsFixed(1);

// --- your words -----------------------------------------------------------------

/// A label, a bar for its share of the largest, and its count; [onTap] makes
/// the row a link.
class _BarRow extends StatelessWidget {
  const _BarRow({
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

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    Widget row(bool hovered) => SizedBox(
      height: 24,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final room = math.min(constraints.maxWidth, chartWidth) - _wordColumn - _countColumn - 24;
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
              const SizedBox(width: 12),
              Container(
                width: math.max(room * fraction, 2),
                height: cellSize - 2,
                decoration: BoxDecoration(
                  color: hovered ? look.colors.ink : look.colors.shades[3],
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(2)),
                ),
              ),
              SizedBox(width: room * (1 - fraction) + 12),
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

class _TopWords extends StatelessWidget {
  const _TopWords({required this.report, required this.onWord});

  final Report report;
  final ValueChanged<String> onWord;

  @override
  Widget build(BuildContext context) {
    final words = report.topWords.take(_topWordsShown).toList();
    if (words.isEmpty) return const _Note('Not enough writing yet to rank your words.');
    final most = words.first.count;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final stat in words)
          _BarRow(
            label: stat.word,
            count: stat.count,
            fraction: stat.count / most,
            tip:
                'First used ${plainDate(stat.firstUsed.wall)}, '
                'last used ${plainDate(stat.lastUsed.wall)}',
            onTap: () => onWord(stat.word),
          ),
        const SizedBox(height: 12),
        const _Note(
          'Your most used words, leaving out common ones like “the” and “because”. '
          'Choose one to see it over time.',
        ),
      ],
    );
  }
}

class _NewWords extends StatelessWidget {
  const _NewWords({required this.report, required this.onWord});

  final Report report;
  final ValueChanged<String> onWord;

  @override
  Widget build(BuildContext context) {
    if (report.startedThisMonth) {
      return const _Note('Your journal began this month, so every word is new.');
    }
    final fresh = report.newThisMonth;
    if (fresh.isEmpty) return const _Note('No new words yet this month.');
    final look = Look.of(context);
    final noun = fresh.length == 1 ? 'word' : 'words';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Note('${thousands(fresh.length)} $noun you used for the first time this month.'),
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
class _WordOverTime extends StatelessWidget {
  const _WordOverTime(this.word, this.usage, this.report);

  final String word;
  final List<(Day, int)>? usage;
  final Report report;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final stat = report.words[word];
    if (stat == null) return _Note('You haven’t used “$word” yet.');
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
        _Wide(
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

// --- vocabulary and the two laws --------------------------------------------------

class _Vocabulary extends StatelessWidget {
  const _Vocabulary({required this.report});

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
          '${zipf.exponent.toStringAsFixed(2)}    R² ${zipf.rSquared.toStringAsFixed(3)}',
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
        const _Note(
          'The share of different words always falls as you write more, so it only '
          'compares fairly between stretches of equal length. The Heaps exponent is the '
          'length-free way to say the same thing.',
        ),
        const SizedBox(height: 28),
        if (zipf == null && heaps == null)
          const _Note(
            'Zipf’s and Heaps’ laws need a few hundred words before they can be fitted. '
            'Keep writing.',
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final width = math.min((constraints.maxWidth - 48) / 2, 400.0);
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
                          'Most English prose has s near 1. Fitted to words used at least '
                          'twice.',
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
