/// Whether your trackers move together: on the same day, or one a day ahead of the
/// other ("does sleep go with the next day's mood?").
///
/// Each pair gets Spearman's rank correlation ρ, which asks only whether one tends
/// to be high when the other is, not whether they lie on a line.
///
/// How often would chance alone give a ρ that large? The usual formula assumes every
/// day is independent of the last, and days are not: a good mood often lasts. So
/// chance is simulated instead. One tracker's days are cut into weeks, the weeks are
/// shuffled, and ρ is worked out again, thousands of times ([_shufflesFor]). That breaks
/// any tie between the two trackers but keeps each one's own runs of similar days. The
/// p-value is the share of shuffles with a ρ at least as large. A pair that chance keeps
/// matching is not worth thousands of shuffles, so its shuffling stops early, which
/// leaves p sound (Besag and Clifford, "Sequential Monte Carlo p-values", 1991).
///
/// Testing many pairs finds "significant" ones by luck, so Holm's method sets the bar
/// by how many were tried: the chance of even one false find stays under
/// [falseFindRate].
///
/// None of this says that one thing causes the other.
library;

import 'dart:math' as math;

import 'forms.dart';
import 'stats.dart';

/// Days shuffled together.
const blockDays = 7;

/// Pairs with fewer days than this, eight weeks, are not tested: there would be too
/// few blocks to shuffle.
const fewestPairedDays = 8 * blockDays;

const falseFindRate = 0.05;

const _fewestShuffles = 2000;

/// How many shuffles may do as well as a pair that only just stands out.
const _luckyShuffles = 5;

/// Once this many shuffles have done as well as the real days, p is known well enough.
const _enoughMatches = 50;

/// The most times to shuffle each of [pairings] pairs. The smallest p that n shuffles
/// can give is 1 / (n + 1), while Holm's bar falls to [falseFindRate] / [pairings], so
/// more pairs need more shuffles or none could ever pass.
int _shufflesFor(int pairings) =>
    math.max(_fewestShuffles, (_luckyShuffles * pairings / falseFindRate).ceil());

/// Two trackers compared: [first] on a day with [second] [lag] days later.
class Relation {
  const Relation({
    required this.first,
    required this.second,
    required this.lag,
    required this.rho,
    required this.p,
    required this.days,
  });

  final TrackerField first;
  final TrackerField second;
  final int lag;

  /// Spearman's ρ, from -1 to 1.
  final double rho;
  final double p;

  /// How many pairs of days it was worked out from.
  final int days;
}

class Relations {
  const Relations({required this.found, required this.tested});

  /// The pairs that stand out from chance, surest first.
  final List<Relation> found;

  /// How many pairs had enough days to test.
  final int tested;
}

Relations trackerRelations(List<FieldSummary> summaries) {
  final series = [
    for (final summary in summaries)
      if (_daily(summary) case final days?) (summary.field, days),
  ];
  final pairings = [
    for (final (i, (first, firstDays)) in series.indexed)
      for (final (j, (second, secondDays)) in series.indexed)
        for (final lag in [0, 1])
          // On the same day, A with B is B with A.
          if (i < j || (i != j && lag > 0))
            if (pairDays(firstDays, secondDays, lag: lag) case final pairs
                when pairs.length >= fewestPairedDays)
              (first: first, second: second, lag: lag, pairs: pairs),
  ];
  final shuffles = _shufflesFor(pairings.length);
  final tested = [
    for (final (:first, :second, :lag, :pairs) in pairings)
      if (correlate(pairs, shuffles: shuffles) case (:final rho, :final p)?)
        Relation(first: first, second: second, lag: lag, rho: rho, p: p, days: pairs.length),
  ];
  return Relations(found: _standOut(tested), tested: tested.length);
}

/// A tracker as one number a day, or null for a kind that is not a number.
Map<Day, double>? _daily(FieldSummary summary) => switch (summary) {
  CheckboxSummary(:final written, :final checked) => {
    for (final day in written) day: checked.contains(day) ? 1 : 0,
  },
  ValueSummary(:final daily) => {for (final (day, value) in daily) day: value},
  ChoiceSummary() || TextSummary() => null,
};

/// The values of [first] on each day with those of [second] [lag] days later, for the
/// days that have both, oldest first.
List<(double, double)> pairDays(
  Map<Day, double> first,
  Map<Day, double> second, {
  required int lag,
}) => [
  for (final day in first.keys.toList()..sort())
    if (second[addDays(day, lag)] case final later?) (first[day]!, later),
];

/// Spearman's ρ for [pairs] (in the order of their days) and its p-value, or null
/// when either side never changes. Shuffles at most [shuffles] times.
({double rho, double p})? correlate(
  List<(double, double)> pairs, {
  int shuffles = _fewestShuffles,
}) {
  final first = _standardized(_ranks([for (final (a, _) in pairs) a]));
  final second = _standardized(_ranks([for (final (_, b) in pairs) b]));
  if (first == null || second == null) return null;

  /// ρ, with the blocks of [second] taken in [order].
  double rhoWith(List<int> order) {
    var sum = 0.0;
    var at = 0;
    for (final block in order) {
      final start = block * blockDays;
      final end = math.min(start + blockDays, second.length);
      for (var i = start; i < end; i++) {
        sum += first[at++] * second[i];
      }
    }
    return sum / first.length;
  }

  final order = List.generate((pairs.length / blockDays).ceil(), (block) => block);
  final rho = rhoWith(order);
  // The same shuffles every time, so the page says the same thing at every visit.
  final random = math.Random(0);
  final threshold = rho.abs() - 1e-12; // a rounding error is not a smaller ρ
  var asLarge = 0;
  for (var done = 1; done <= shuffles; done++) {
    order.shuffle(random);
    if (rhoWith(order).abs() >= threshold) asLarge++;
    if (asLarge == _enoughMatches) return (rho: rho, p: asLarge / done);
  }
  // The order the days really came in is one of the possible shuffles too.
  return (rho: rho, p: (asLarge + 1) / (shuffles + 1));
}

/// Each value's place in the sorted order, from 1; equal values share the middle of
/// theirs.
List<double> _ranks(List<double> values) {
  final order = List.generate(values.length, (i) => i)
    ..sort((a, b) => values[a].compareTo(values[b]));
  final ranks = List.filled(values.length, 0.0);
  for (var start = 0; start < order.length;) {
    var end = start + 1;
    while (end < order.length && values[order[end]] == values[order[start]]) {
      end++;
    }
    for (var i = start; i < end; i++) {
      ranks[order[i]] = (start + 1 + end) / 2;
    }
    start = end;
  }
  return ranks;
}

/// [values] shifted and scaled to mean 0 and variance 1, or null when they are all
/// the same.
List<double>? _standardized(List<double> values) {
  final mean = values.reduce((a, b) => a + b) / values.length;
  final variance = values.fold(0.0, (sum, v) => sum + (v - mean) * (v - mean)) / values.length;
  if (variance == 0) return null;
  final deviation = math.sqrt(variance);
  return [for (final value in values) (value - mean) / deviation];
}

/// Holm's method: the surest of m pairs has to beat 0.05 / m, the next 0.05 / (m - 1),
/// and so on, stopping at the first that does not.
List<Relation> _standOut(List<Relation> tested) {
  final surest = [...tested]..sort((a, b) => a.p.compareTo(b.p));
  return [
    for (final (_, relation) in surest.indexed.takeWhile(
      (pair) => pair.$2.p <= falseFindRate / (surest.length - pair.$1),
    ))
      relation,
  ];
}
