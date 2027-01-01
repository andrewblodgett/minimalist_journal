/// Numbers about your writing. Every function here is pure: entries in, numbers out.
///
/// Two laws describe your vocabulary, both straight lines on log-log axes:
///
/// - Zipf's law: the r-th most frequent word appears about C / r^s times, so
///   log f = log C - s log r. Natural language usually gives s near 1. It is fitted
///   by maximum likelihood, and tested (see power_law.dart).
/// - Heaps' law: after n words you have used about V(n) = K n^β distinct words,
///   so log V = log K + β log n, with β typically between 0.4 and 0.6. Unlike the
///   plain type-token ratio (distinct / total), β does not shrink just because
///   you wrote more. It is fitted by least squares, with its R².
library;

import 'dart:math' as math;

import 'entry.dart';
import 'forms.dart';
import 'moment.dart';
import 'power_law.dart';
import 'relations.dart';
import 'text.dart';

/// Common English function words, left out of the personal dictionary (not the fits).
final stopwords =
    '''
  a about above after again against all am an and any are aren't as at be because been
  before being below between both but by can can't cannot could couldn't did didn't do
  does doesn't doing don't down during each few for from further get got had hadn't has
  hasn't have haven't having he he'd he'll he's her here here's hers herself him himself
  his how how's i i'd i'll i'm i've if in into is isn't it it's its itself just let's me
  more most much mustn't my myself no nor not now of off on once only or other ought our
  ours ourselves out over own really same shan't she she'd she'll she's should shouldn't
  so some still such than that that's the their theirs them themselves then there there's
  these they they'd they'll they're they've this those through to too under until up
  us very was wasn't we we'd we'll we're we've were weren't what what's when when's where
  where's which while who who's whom why why's will with won't would wouldn't you you'd
  you'll you're you've your yours yourself yourselves also even like one two get go going
  gonna yeah ok okay oh
'''
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toSet();

/// A year of weeks, plus the partly finished current one.
const calendarWeeks = 53;

/// A calendar day, as a UTC-flagged midnight so arithmetic ignores daylight saving.
typedef Day = DateTime;

/// The day an entry was written, on the wall clock where it was written.
Day dayOf(Moment moment) {
  final wall = moment.wall;
  return DateTime.utc(wall.year, wall.month, wall.day);
}

/// The entries from the same day of earlier years as [day], in their order.
List<Entry> onThisDay(List<Entry> entries, Day day) => [
  for (final entry in entries)
    if (dayOf(entry.created) case Day(:final year, month: final m, day: final d)
        when year < day.year && m == day.month && d == day.day)
      entry,
];

Day addDays(Day day, int days) => day.add(Duration(days: days));

// --- totals -------------------------------------------------------------------

class Totals {
  const Totals({
    required this.entries,
    required this.words,
    required this.daysWritten,
    required this.meanWords,
    required this.medianWords,
    required this.longest,
  });

  final int entries;
  final int words;
  final int daysWritten;
  final double meanWords;
  final double medianWords;
  final Entry? longest;
}

Totals totals(List<Entry> entries) {
  final counts = [for (final entry in entries) entry.words];
  return Totals(
    entries: entries.length,
    words: counts.fold(0, (sum, n) => sum + n),
    daysWritten: {for (final entry in entries) dayOf(entry.created)}.length,
    meanWords: counts.isEmpty ? 0 : counts.reduce((a, b) => a + b) / counts.length,
    medianWords: median(counts),
    longest: entries.isEmpty ? null : entries.reduce((a, b) => b.words > a.words ? b : a),
  );
}

double median(List<num> values) {
  if (values.isEmpty) return 0;
  final sorted = [...values]..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle].toDouble()
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

// --- streaks and time ---------------------------------------------------------

class Streaks {
  const Streaks(this.current, this.longest);
  final int current;
  final int longest;
}

/// Runs of consecutive days with at least one entry. Today's streak is still alive
/// if you wrote yesterday: it only breaks once a whole day passes without writing.
Streaks streaks(Set<Day> days, Day today) {
  var longest = 0, run = 0;
  Day? previous;
  for (final day in days.toList()..sort()) {
    run = previous != null && day.difference(previous).inDays == 1 ? run + 1 : 1;
    longest = math.max(longest, run);
    previous = day;
  }
  var current = 0;
  var day = days.contains(today) ? today : addDays(today, -1);
  while (days.contains(day)) {
    current++;
    day = addDays(day, -1);
  }
  return Streaks(current, longest);
}

Map<Day, int> dailyWords(Iterable<Entry> entries) {
  final words = <Day, int>{};
  for (final entry in entries) {
    final day = dayOf(entry.created);
    words[day] = (words[day] ?? 0) + entry.words;
  }
  return words;
}

/// The Monday of the week holding [day].
Day weekStart(Day day) => addDays(day, -(day.weekday - DateTime.monday));

/// Columns of Monday-to-Sunday dates for a heatmap, oldest week first, ending
/// with the week holding today. Days after today are null.
List<List<Day?>> calendarColumns(Day today, {int weeks = calendarWeeks}) {
  final first = addDays(weekStart(today), -7 * (weeks - 1));
  return [
    for (var week = 0; week < weeks; week++)
      [
        for (var offset = 0; offset < 7; offset++)
          if (addDays(first, 7 * week + offset).isAfter(today))
            null
          else
            addDays(first, 7 * week + offset),
      ],
  ];
}

/// Words written in each of the last [weeks] weeks (Mondays), oldest first.
List<(Day, int)> weeklyWords(Iterable<Entry> entries, Day today, {int weeks = 52}) {
  final first = addDays(weekStart(today), -7 * (weeks - 1));
  final byWeek = <Day, int>{};
  for (final entry in entries) {
    final monday = weekStart(dayOf(entry.created));
    if (!monday.isBefore(first)) byWeek[monday] = (byWeek[monday] ?? 0) + entry.words;
  }
  return [
    for (var week = 0; week < weeks; week++)
      (addDays(first, 7 * week), byWeek[addDays(first, 7 * week)] ?? 0),
  ];
}

/// Entries started in each hour of each weekday: 7 rows (Monday first) of 24.
List<List<int>> writingTimes(Iterable<Entry> entries) {
  final grid = List.generate(7, (_) => List.filled(24, 0));
  for (final entry in entries) {
    final wall = entry.created.wall;
    grid[wall.weekday - 1][wall.hour]++;
  }
  return grid;
}

/// Cut points that split the non-zero values into [steps] equal-sized groups
/// (quantiles), so a heatmap uses all its shades even when one day dwarfs the
/// rest. A value v gets level 1 + (number of thresholds below v); zero stays 0.
List<double> intensityThresholds(Iterable<int> values, {int steps = 4}) {
  final positive = values.where((v) => v > 0).toList()..sort();
  if (positive.length < steps) {
    final distinct = positive.toSet().toList()..sort();
    return [for (final v in distinct.take(math.max(0, distinct.length - 1))) v.toDouble()];
  }
  // Python's statistics.quantiles(method="inclusive").
  final m = positive.length - 1;
  return [
    for (var i = 1; i < steps; i++)
      (positive[i * m ~/ steps] * (steps - (i * m) % steps) +
              positive[math.min(i * m ~/ steps + 1, m)] * ((i * m) % steps)) /
          steps,
  ];
}

int intensityLevel(int value, List<double> thresholds) =>
    value <= 0 ? 0 : 1 + thresholds.where((cut) => value > cut).length;

// --- the personal dictionary --------------------------------------------------

class WordStat {
  WordStat(this.word, this.count, this.firstUsed, this.lastUsed);
  final String word;
  int count;
  final Moment firstUsed;
  Moment lastUsed;
}

/// Each entry with its words, oldest first. Tokenizing is the slowest part of the
/// numbers, so [report] does it once and hands the result to everything else.
typedef TokenizedEntries = List<(Entry, List<String>)>;

TokenizedEntries tokenizeEntries(Iterable<Entry> entries) => [
  for (final entry in entries.toList()..sort((a, b) => a.created.compareTo(b.created)))
    (entry, tokenize(entry.body)),
];

/// Every word you have used, with how often and when first and last.
Map<String, WordStat> wordStats(TokenizedEntries written) {
  final found = <String, WordStat>{};
  for (final (entry, tokens) in written) {
    for (final word in tokens) {
      final stat = found[word];
      if (stat == null) {
        found[word] = WordStat(word, 1, entry.created, entry.created);
      } else {
        stat
          ..count += 1
          ..lastUsed = entry.created;
      }
    }
  }
  return found;
}

int _byCountThenWord(WordStat a, WordStat b) =>
    a.count != b.count ? b.count.compareTo(a.count) : a.word.compareTo(b.word);

/// Your most used words, leaving out common function words.
List<WordStat> dictionary(Map<String, WordStat> stats, {int limit = 50}) =>
    (stats.values.where((stat) => !stopwords.contains(stat.word)).toList()..sort(_byCountThenWord))
        .take(limit)
        .toList();

/// Words used for the first time at or after [since], most used first.
List<WordStat> newWords(Map<String, WordStat> stats, Moment since) =>
    stats.values.where((stat) => !stat.firstUsed.isBefore(since)).toList()..sort(_byCountThenWord);

/// How often [word] appears in each month, from your first entry to your last,
/// months without it included as zero.
List<(Day, int)> monthlyUsage(Iterable<Entry> entries, String word) {
  final sorted = entries.toList()..sort((a, b) => a.created.compareTo(b.created));
  if (sorted.isEmpty) return [];
  final target = word.toLowerCase();
  Day monthOf(Entry entry) {
    final day = dayOf(entry.created);
    return DateTime.utc(day.year, day.month);
  }

  final counts = <Day, int>{};
  for (final entry in sorted) {
    final month = monthOf(entry);
    counts[month] = (counts[month] ?? 0) + tokenize(entry.body).where((t) => t == target).length;
  }
  final series = <(Day, int)>[];
  for (
    var month = monthOf(sorted.first);
    !month.isAfter(monthOf(sorted.last));
    month = DateTime.utc(month.year, month.month + 1)
  ) {
    series.add((month, counts[month] ?? 0));
  }
  return series;
}

// --- vocabulary math ----------------------------------------------------------

class Vocabulary {
  const Vocabulary(this.tokens, this.distinct, this.hapax);
  final int tokens;
  final int distinct;

  /// Words used exactly once.
  final int hapax;

  double get typeTokenRatio => tokens == 0 ? 0 : distinct / tokens;
  double get hapaxShare => distinct == 0 ? 0 : hapax / distinct;
}

Vocabulary vocabulary(Map<String, int> counts) => Vocabulary(
  counts.values.fold(0, (sum, n) => sum + n),
  counts.length,
  counts.values.where((n) => n == 1).length,
);

/// y = intercept + slope · x, and the points it is drawn among.
class PlotLine {
  const PlotLine(this.slope, this.intercept, this.points);
  final double slope;
  final double intercept;
  final List<(double, double)> points;
}

/// A line fitted to its points by least squares, with its R².
class LineFit extends PlotLine {
  const LineFit(super.slope, super.intercept, this.rSquared, super.points);
  final double rSquared;
}

LineFit? fitLine(List<(double, double)> points) {
  if (points.length < 3) return null;
  final xs = [for (final (x, _) in points) x];
  final ys = [for (final (_, y) in points) y];
  if (xs.toSet().length < 2 || ys.toSet().length < 2) return null;
  final n = points.length;
  final meanX = xs.reduce((a, b) => a + b) / n;
  final meanY = ys.reduce((a, b) => a + b) / n;
  var sxx = 0.0, syy = 0.0, sxy = 0.0;
  for (var i = 0; i < n; i++) {
    final dx = xs[i] - meanX, dy = ys[i] - meanY;
    sxx += dx * dx;
    syy += dy * dy;
    sxy += dx * dy;
  }
  final slope = sxy / sxx;
  final r = sxy / math.sqrt(sxx * syy);
  return LineFit(slope, meanY - slope * meanX, r * r, points);
}

/// Integers from [start] to [limit], spaced evenly on a log scale. Sampling this
/// way stops the long tail of a distribution from outweighing its head in a fit.
List<int> geometricPositions(int limit, {int start = 1, double ratio = 1.2}) {
  final positions = <int>[];
  for (var value = start.toDouble(); value <= limit; value *= ratio) {
    final position = value.round();
    if (positions.isEmpty || position != positions.last) positions.add(position);
  }
  if (positions.isNotEmpty && positions.last != limit) positions.add(limit);
  return positions;
}

double _log10(num x) => math.log(x) / math.ln10;

class ZipfFit {
  const ZipfFit({
    required this.exponent,
    required this.error,
    required this.fewestUses,
    required this.plausibility,
    required this.line,
  });

  /// s in f(r) = C / r^s.
  final double exponent;

  /// The standard error of [exponent].
  final double error;

  /// The law was fitted to words used at least this often.
  final int fewestUses;

  /// How often words that truly follow the law would fit it as badly as yours (see
  /// power_law.dart). Under 0.1, Zipf's law is probably not what yours follow.
  final double plausibility;

  /// In log10 space: x = log rank, y = log frequency.
  final PlotLine line;
}

/// Fit Zipf's law to how often each word is used, by maximum likelihood.
ZipfFit? zipfFit(Map<String, int> counts) {
  final frequencies = counts.values.toList()..sort((a, b) => b.compareTo(a));
  final law = fitPowerLaw(frequencies);
  if (law == null) return null;
  final exponent = 1 / (law.alpha - 1);
  return ZipfFit(
    exponent: exponent,
    error: exponent / math.sqrt(law.tail),
    fewestUses: law.from,
    plausibility: plausibility(frequencies, law),
    // The law fixes the slope. The line goes through the last word it was fitted to:
    // the one ranked [law.tail], used [law.from] times.
    line: PlotLine(-exponent, _log10(law.from) + exponent * _log10(law.tail), [
      for (final rank in geometricPositions(frequencies.length))
        (_log10(rank), _log10(frequencies[rank - 1])),
    ]),
  );
}

class HeapsFit {
  const HeapsFit(this.k, this.beta, this.rSquared, this.line);
  final double k;
  final double beta;
  final double rSquared;

  /// In log10 space: x = log words written, y = log distinct words.
  final LineFit line;
}

/// Fit log distinct-words-so-far against log words-so-far, reading your entries
/// in the order you wrote them.
HeapsFit? heapsFit(List<String> tokensInOrder, {int start = 10}) {
  if (tokensInOrder.length < start * 10) return null;
  final seen = <String>{};
  final growth = <int>[];
  for (final token in tokensInOrder) {
    seen.add(token);
    growth.add(seen.length);
  }
  final line = fitLine([
    for (final n in geometricPositions(tokensInOrder.length, start: start))
      (_log10(n), _log10(growth[n - 1])),
  ]);
  return line == null
      ? null
      : HeapsFit(math.pow(10, line.intercept).toDouble(), line.slope, line.rSquared, line);
}

// --- tracker summaries --------------------------------------------------------

/// What one tracker field's answers add up to, for the Numbers page.
sealed class FieldSummary {
  const FieldSummary(this.field, this.answeredDays);
  final TrackerField field;

  /// Days with at least one answer to this field.
  final int answeredDays;
}

/// A checkbox: on how many of the days you wrote it was checked.
class CheckboxSummary extends FieldSummary {
  const CheckboxSummary(super.field, super.answeredDays, this.checked, this.written, this.since);

  /// Days with an entry where it was checked.
  final Set<Day> checked;

  /// Days with an entry, from the first day the field was answered. A day you
  /// wrote but left it unchecked counts as not checked.
  final Set<Day> written;
  final Day since;

  double get share => written.isEmpty ? 0 : checked.length / written.length;
}

/// A scale or a number: its value on each day answered, oldest first. A day
/// answered in several entries gets their mean.
class ValueSummary extends FieldSummary {
  ValueSummary(TrackerField field, this.daily) : super(field, daily.length);
  final List<(Day, double)> daily;

  double get mean => daily.fold(0.0, (sum, day) => sum + day.$2) / daily.length;
  double get lowest => daily.map((day) => day.$2).reduce(math.min);
  double get highest => daily.map((day) => day.$2).reduce(math.max);
}

/// A choice: how many entries picked each option, in the field's own order.
/// Answers naming an option since removed are left out, as everywhere else.
class ChoiceSummary extends FieldSummary {
  const ChoiceSummary(super.field, super.answeredDays, this.counts);
  final List<(String, int)> counts;
}

/// Short text: the most recent answers, newest first.
class TextSummary extends FieldSummary {
  const TextSummary(super.field, super.answeredDays, this.recent);
  final List<(Day, String)> recent;
}

/// A summary of each field that has been answered at least once, in the
/// form's order.
List<FieldSummary> trackerSummaries(List<Entry> entries, List<TrackerField> fields) {
  final oldestFirst = entries.toList()..sort((a, b) => a.created.compareTo(b.created));
  return [for (final field in fields) ?_summarize(field, oldestFirst)];
}

FieldSummary? _summarize(TrackerField field, List<Entry> oldestFirst) {
  final answers = [
    for (final entry in oldestFirst)
      if (field.accept(entry.trackers[field.id]) case final value?) (dayOf(entry.created), value),
  ];
  if (answers.isEmpty) return null;
  final answeredDays = {for (final (day, _) in answers) day}.length;
  switch (field.kind) {
    case FieldKind.checkbox:
      final since = answers.first.$1;
      return CheckboxSummary(
        field,
        answeredDays,
        {
          for (final (day, value) in answers)
            if (value == true) day,
        },
        {
          for (final entry in oldestFirst)
            if (!dayOf(entry.created).isBefore(since)) dayOf(entry.created),
        },
        since,
      );
    case FieldKind.scale || FieldKind.number:
      final byDay = <Day, List<double>>{};
      for (final (day, value) in answers) {
        (byDay[day] ??= []).add((value as num).toDouble());
      }
      return ValueSummary(field, [
        for (final MapEntry(key: day, value: values) in byDay.entries)
          (day, values.reduce((a, b) => a + b) / values.length),
      ]);
    case FieldKind.choice:
      final counts = {for (final option in field.options) option: 0};
      for (final (_, value) in answers) {
        counts[value as String] = counts[value]! + 1;
      }
      return ChoiceSummary(field, answeredDays, [
        for (final MapEntry(:key, :value) in counts.entries) (key, value),
      ]);
    case FieldKind.text:
      return TextSummary(field, answeredDays, [
        for (final (day, value) in answers.reversed.take(5)) (day, value as String),
      ]);
  }
}

// --- everything the Numbers page shows ----------------------------------------

class Report {
  const Report({
    required this.today,
    required this.monthStart,
    required this.firstEntry,
    required this.totals,
    required this.streaks,
    required this.daily,
    required this.weekly,
    required this.times,
    required this.words,
    required this.topWords,
    required this.newThisMonth,
    required this.vocabulary,
    required this.zipf,
    required this.heaps,
    required this.trackers,
    required this.relations,
  });

  final Day today;

  /// The first moment of this month, for "new words this month".
  final Moment monthStart;
  final Moment? firstEntry;
  final Totals totals;
  final Streaks streaks;
  final Map<Day, int> daily;
  final List<(Day, int)> weekly;
  final List<List<int>> times;
  final Map<String, WordStat> words;
  final List<WordStat> topWords;
  final List<WordStat> newThisMonth;
  final Vocabulary vocabulary;
  final ZipfFit? zipf;
  final HeapsFit? heaps;
  final List<FieldSummary> trackers;

  /// Which of them move together.
  final Relations relations;

  /// True while every word is "new this month", which makes that list meaningless.
  bool get startedThisMonth => firstEntry != null && !firstEntry!.isBefore(monthStart);
}

/// Compute every number at once. [fields] are the tracker form's fields, for
/// their summaries.
Report report(List<Entry> entries, Moment now, {List<TrackerField> fields = const []}) {
  final written = tokenizeEntries(entries);
  final words = wordStats(written);
  final counts = {for (final MapEntry(:key, :value) in words.entries) key: value.count};
  final daily = dailyWords(entries);
  final wall = now.wall;
  final today = DateTime.utc(wall.year, wall.month, wall.day);
  final monthStart = Moment(DateTime.utc(wall.year, wall.month).subtract(now.offset), now.offset);
  final trackers = trackerSummaries(entries, fields);
  return Report(
    today: today,
    monthStart: monthStart,
    firstEntry: entries.isEmpty
        ? null
        : entries.map((e) => e.created).reduce((a, b) => a.isBefore(b) ? a : b),
    totals: totals(entries),
    streaks: streaks(daily.keys.toSet(), today),
    daily: daily,
    weekly: weeklyWords(entries, today, weeks: calendarWeeks),
    times: writingTimes(entries),
    words: words,
    topWords: dictionary(words, limit: 30),
    newThisMonth: newWords(words, monthStart),
    vocabulary: vocabulary(counts),
    zipf: zipfFit(counts),
    heaps: heapsFit([for (final (_, tokens) in written) ...tokens]),
    trackers: trackers,
    relations: trackerRelations(trackers),
  );
}
