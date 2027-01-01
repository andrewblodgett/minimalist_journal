import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/relations.dart';
import 'package:journal/core/stats.dart';

final _first = DateTime.utc(2026);

/// A tracker with one value a day.
ValueSummary _tracker(String label, List<double> values) => ValueSummary(
  TrackerField(id: label, label: label, kind: FieldKind.number),
  [for (final (day, value) in values.indexed) (addDays(_first, day), value)],
);

double _normal(math.Random random) =>
    math.sqrt(-2 * math.log(1 - random.nextDouble())) * math.cos(2 * math.pi * random.nextDouble());

/// A series whose days each keep [carry] of the day before.
List<double> _drifting(math.Random random, int days, double carry) {
  var value = _normal(random);
  return [
    for (var i = 0; i < days; i++)
      value = carry * value + math.sqrt(1 - carry * carry) * _normal(random),
  ];
}

void main() {
  test('sleep that lifts the next day’s mood is found, with its lag', () {
    final random = math.Random(1);
    final sleep = _drifting(random, 200, 0.2);
    final mood = [
      _normal(random),
      for (var i = 0; i < 199; i++) 0.7 * sleep[i] + 0.7 * _normal(random),
    ];
    final relations = trackerRelations([_tracker('Sleep', sleep), _tracker('Mood', mood)]);
    expect(relations.tested, 3, reason: 'the same day, and each a day before the other');
    final best = relations.found.first;
    expect((best.first.label, best.second.label, best.lag), ('Sleep', 'Mood', 1));
    expect(best.rho, greaterThan(0.5));
    expect(best.days, 199);
  });

  test('a plain tie is still found among many trackers', () {
    final random = math.Random(3);
    final sleep = _drifting(random, 120, 0.2);
    final relations = trackerRelations([
      _tracker('Sleep', sleep),
      _tracker('Energy', [for (final hours in sleep) hours + 0.1 * _normal(random)]),
      for (var i = 0; i < 10; i++) _tracker('Unrelated $i', _drifting(random, 120, 0.2)),
    ]);
    expect(relations.tested, 198);
    final best = relations.found.first;
    expect((best.first.label, best.second.label, best.lag), ('Sleep', 'Energy', 0));
  });

  test('lasting moods that have nothing to do with each other are rarely tied', () {
    final random = math.Random(2);
    var byBlocks = 0, byFormula = 0;
    const trials = 200, days = 180;
    for (var i = 0; i < trials; i++) {
      final a = _drifting(random, days, 0.8), b = _drifting(random, days, 0.8);
      final result = correlate([for (var d = 0; d < days; d++) (a[d], b[d])], shuffles: 200)!;
      if (result.p <= 0.05) byBlocks++;
      if (result.rho.abs() * math.sqrt(days) > 1.96) byFormula++;
    }
    expect(byBlocks / trials, lessThan(0.15));
    expect(byFormula / trials, greaterThan(0.25), reason: 'why the days are shuffled in weeks');
  });

  test('ρ ranks: any rising curve is 1, and ties share a place', () {
    final rising = [for (var i = 0; i < 70; i++) (i.toDouble(), math.exp(i / 10))];
    expect(correlate(rising)!.rho, closeTo(1, 1e-9));
    expect(correlate([for (final (x, y) in rising) (x, -y)])!.rho, closeTo(-1, 1e-9));
    expect(correlate([for (final (x, _) in rising) (x, 3)]), isNull, reason: 'it never changes');
  });

  test('too few days are not tested', () {
    final few = [for (var i = 0; i < fewestPairedDays - 1; i++) i.toDouble()];
    expect(trackerRelations([_tracker('A', few), _tracker('B', few)]).tested, 0);
  });

  test('a missing day breaks no pair but its own', () {
    final a = {_first: 1.0, addDays(_first, 1): 2.0, addDays(_first, 3): 4.0};
    final b = {addDays(_first, 1): 10.0, addDays(_first, 4): 40.0};
    expect(pairDays(a, b, lag: 1), [(1.0, 10.0), (4.0, 40.0)]);
    expect(pairDays(a, b, lag: 0), [(2.0, 10.0)]);
  });
}
