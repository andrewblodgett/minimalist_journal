import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/core/stats.dart';

const _denver = Duration(hours: -7);

Entry _on(int year, int month, int day, String body, {int hour = 21}) =>
    Entry.create(body: body, at: Moment.wall(year, month, day, hour, 0, 0, _denver));

void main() {
  test('totals', () {
    final entries = [
      _on(2026, 12, 1, 'one two'),
      _on(2026, 12, 1, 'three'),
      _on(2026, 12, 3, 'a b c d'),
    ];
    final t = totals(entries);
    expect((t.entries, t.words, t.daysWritten), (3, 7, 2));
    expect(t.meanWords, closeTo(7 / 3, 1e-9));
    expect(t.medianWords, 2);
    expect(t.longest!.body, 'a b c d');
  });

  test('streaks: today stays alive until a whole day passes', () {
    final today = DateTime.utc(2026, 12, 8);
    Set<Day> days(List<int> offsets) => {for (final o in offsets) addDays(today, -o)};
    expect(streaks(days([0, 1, 2]), today).current, 3);
    expect(streaks(days([1, 2]), today).current, 2);
    expect(streaks(days([2, 3]), today).current, 0);
    expect(streaks(days([10, 11, 12, 13, 0]), today).longest, 4);
    expect(streaks({}, today).current, 0);
  });

  test('a late-night entry counts on the day it was written there', () {
    // 11 pm in Denver is already the next day in UTC.
    final entry = _on(2026, 12, 7, 'late', hour: 23);
    expect(dayOf(entry.created), DateTime.utc(2026, 12, 7));
  });

  test('calendar ends with this week and blanks the future', () {
    final columns = calendarColumns(DateTime.utc(2026, 12, 9)); // a Wednesday
    expect(columns.length, calendarWeeks);
    expect(columns.last.first, DateTime.utc(2026, 12, 7));
    expect(columns.last.sublist(3), everyElement(isNull));
  });

  test('intensity matches Python quantiles and uses every shade', () {
    expect(intensityThresholds([1, 2, 3, 4, 5, 6, 7, 8, 9, 100]), [3.25, 5.5, 7.75]);
    expect(intensityThresholds([5, 7, 9, 13, 20, 21, 40]), [8.0, 13.0, 20.5]);
    expect(intensityThresholds([3, 3, 8]), [3]);
    final values = [0, 1, 2, 3, 4, 5, 6, 7, 1000];
    final cuts = intensityThresholds(values);
    final levels = [for (final v in values) intensityLevel(v, cuts)];
    expect(levels.first, 0);
    expect(levels.skip(1).toSet(), {1, 2, 3, 4});
  });

  test('dictionary skips function words and tracks first and last use', () {
    final entries = [
      _on(2026, 1, 1, 'The river was cold'),
      _on(2026, 2, 1, 'the river again, the river'),
    ];
    final stats = wordStats(tokenizeEntries(entries));
    final top = dictionary(stats);
    expect(top.first.word, 'river');
    expect(top.first.count, 3);
    expect(top.map((s) => s.word), isNot(contains('the')));
    expect(stats['river']!.firstUsed, entries[0].created);
    expect(stats['river']!.lastUsed, entries[1].created);
  });

  test('monthly usage fills quiet months with zero', () {
    final series = monthlyUsage([_on(2026, 1, 5, 'rain'), _on(2026, 3, 5, 'rain rain')], 'Rain');
    expect(series.map((p) => p.$2), [1, 0, 2]);
  });

  test('fit line recovers an exact line', () {
    final line = fitLine([for (var x = 0; x < 5; x++) (x.toDouble(), 2 + 3.0 * x)])!;
    expect(line.slope, closeTo(3, 1e-9));
    expect(line.intercept, closeTo(2, 1e-9));
    expect(line.rSquared, closeTo(1, 1e-9));
  });

  test('Zipf and Heaps fits recover known exponents', () {
    for (final exponent in [0.8, 1.0, 1.2]) {
      final counts = {
        for (var rank = 1; rank < 3000; rank++)
          'w$rank': (200000 / math.pow(rank, exponent)).round(),
      };
      final fit = zipfFit(counts)!;
      expect(fit.exponent, closeTo(exponent, 0.03));
      expect(fit.plausibility, greaterThan(0.1));
    }
    for (final beta in [0.45, 0.6]) {
      const k = 4.0;
      final tokens = <String>[];
      var distinct = 0;
      for (var n = 1; n <= 200000; n++) {
        if ((k * math.pow(n, beta)).ceil() > distinct) {
          distinct++;
          tokens.add('w$distinct');
        } else {
          tokens.add('w1');
        }
      }
      final fit = heapsFit(tokens)!;
      expect(fit.beta, closeTo(beta, 0.02));
      expect(fit.k, closeTo(k, k * 0.2));
    }
    expect(zipfFit({'a': 5, 'b': 2}), isNull);
    expect(heapsFit(['a', 'b', 'c']), isNull);
  });

  test('report gathers everything, and handles nothing', () {
    final now = Moment.wall(2026, 12, 8, 12, 0, 0, _denver);
    final r = report([_on(2026, 12, 7, 'hello world'), _on(2026, 11, 2, 'older words here')], now);
    expect(r.totals.entries, 2);
    expect(r.streaks.current, 1);
    expect(r.newThisMonth.map((s) => s.word).toSet(), {'hello', 'world'});
    expect(r.startedThisMonth, isFalse);
    final empty = report([], now);
    expect(empty.totals.entries, 0);
    expect(empty.zipf, isNull);
  });

  test('tracker summaries add up each kind of field', () {
    const walked = TrackerField(id: 'walk', label: 'Walked', kind: FieldKind.checkbox);
    const mood = TrackerField(id: 'mood', label: 'Mood', kind: FieldKind.scale);
    const weather = TrackerField(
      id: 'sky',
      label: 'Weather',
      kind: FieldKind.choice,
      options: ['sun', 'rain'],
    );
    const note = TrackerField(id: 'note', label: 'Note', kind: FieldKind.text);
    const unused = TrackerField(id: 'none', label: 'Never used', kind: FieldKind.number);
    Entry on(int day, Map<String, Object?> trackers) => Entry.create(
      body: 'words',
      at: Moment.wall(2026, 12, day, 21, 0, 0, _denver),
      trackers: trackers,
    );
    final entries = [
      on(1, {}), // before the first answer, so not counted against the checkbox
      on(2, {'walk': true, 'mood': 2, 'sky': 'sun'}),
      on(2, {'mood': 4, 'sky': 'gone'}), // an option since removed is left out
      on(3, {'walk': false, 'sky': 'rain', 'note': 'first'}),
      on(4, {'sky': 'sun', 'note': 'second'}),
    ];
    final summaries = trackerSummaries(entries, [walked, mood, weather, note, unused]);
    expect(summaries.map((s) => s.field.id), ['walk', 'mood', 'sky', 'note']);

    final checks = summaries[0] as CheckboxSummary;
    expect((checks.checked.length, checks.written.length), (1, 3));
    expect(checks.share, closeTo(1 / 3, 1e-9));

    final moods = summaries[1] as ValueSummary;
    expect(moods.daily, [(DateTime.utc(2026, 12, 2), 3.0)]);

    expect((summaries[2] as ChoiceSummary).counts, [('sun', 2), ('rain', 1)]);
    expect((summaries[3] as TextSummary).recent.map((r) => r.$2), ['second', 'first']);
  });
}
