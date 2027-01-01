/// Fitting a power law to how often words are used, and asking whether one fits.
///
/// Zipf's law says the r-th most used word is used about C / r^s times. Said of the
/// counts instead of the ranks, the chance that a word is used n times falls as
/// n^-α, with α = 1 + 1/s. That is a distribution, so it can be fitted by maximum
/// likelihood: choose the α that makes the counts you have most likely. A straight
/// line through a log-log plot is the older way, but its R² is close to 1 for plenty
/// of things that are not power laws, so it says little.
///
/// The method is Clauset, Shalizi and Newman's ("Power-law distributions in empirical
/// data", SIAM Review 51, 2009). The law is fitted to words used at least [PowerLaw.from]
/// times, since rare words rarely follow it, with the cut-off that fits best. Then made-up
/// counts are drawn from the fitted law and fitted the same way: [plausibility] is how
/// often they fit as badly as yours.
library;

import 'dart:math' as math;

/// The fewest words a law is fitted to.
const fewestInTail = 50;

/// How many of the smallest counts are tried as the cut-off.
const _cutoffsTried = 30;

const _simulations = 100;

class PowerLaw {
  const PowerLaw({
    required this.alpha,
    required this.from,
    required this.tail,
    required this.distance,
  });

  /// α in p(n) ∝ n^-α.
  final double alpha;

  /// The smallest count the law was fitted to.
  final int from;

  /// How many of the counts are at least [from].
  final int tail;

  /// The largest gap between the share of counts that are at least n and what the law
  /// says it should be, over every n (Kolmogorov and Smirnov's distance).
  final double distance;
}

/// The power law that fits [counts] best, or null when there are too few.
PowerLaw? fitPowerLaw(List<int> counts) {
  final levels = _levels(counts);
  PowerLaw? best;
  for (var i = 0; i < math.min(_cutoffsTried, levels.length - 1); i++) {
    if (levels[i].atLeast < fewestInTail) break;
    final fit = _fitFrom(levels.sublist(i));
    if (best == null || fit.distance < best.distance) best = fit;
  }
  return best;
}

/// How often counts that truly follow [law] fit it as badly as [counts] do. Under 0.1
/// means [counts] probably do not follow a power law; above, that they could.
double plausibility(List<int> counts, PowerLaw law, {int simulations = _simulations}) {
  final random = math.Random(0); // the same answer at every visit
  final body = [
    for (final count in counts)
      if (count < law.from) count,
  ];
  final sampler = _Sampler(law);
  final tailShare = law.tail / counts.length;
  var asBad = 0;
  for (var i = 0; i < simulations; i++) {
    final simulated = [
      for (var j = 0; j < counts.length; j++)
        // Below the cut-off the law says nothing, so there your own counts are redrawn.
        body.isEmpty || random.nextDouble() < tailShare
            ? sampler.draw(random)
            : body[random.nextInt(body.length)],
    ];
    final fit = fitPowerLaw(simulated);
    if (fit != null && fit.distance >= law.distance) asBad++;
  }
  return asBad / simulations;
}

/// One value among the counts: how many have it, and how many have it or more.
typedef _Level = ({int value, int same, int atLeast});

/// Every different value in [counts], smallest first.
List<_Level> _levels(List<int> counts) {
  final same = <int, int>{};
  for (final count in counts) {
    same[count] = (same[count] ?? 0) + 1;
  }
  var left = counts.length;
  return [
    for (final value in same.keys.toList()..sort())
      (value: value, same: same[value]!, atLeast: (left -= same[value]!) + same[value]!),
  ];
}

/// The likeliest law for the counts in [levels], all of which it covers.
PowerLaw _fitFrom(List<_Level> levels) {
  final from = levels.first.value, tail = levels.first.atLeast;
  final sumOfLogs = levels.fold(0.0, (sum, level) => sum + level.same * math.log(level.value));
  double logLikelihood(double alpha) =>
      -tail * math.log(hurwitzZeta(alpha, from)) - alpha * sumOfLogs;
  final alpha = _maximum(logLikelihood, 1.01, 8);

  final total = hurwitzZeta(alpha, from);
  double expectedAtLeast(int value) => hurwitzZeta(alpha, value) / total;
  var distance = 0.0;
  for (final level in levels) {
    // The observed share steps down just after a value that occurs, so the gap is
    // widest at it or right after it.
    final atLeast = level.atLeast / tail, above = (level.atLeast - level.same) / tail;
    distance = math.max(distance, (atLeast - expectedAtLeast(level.value)).abs());
    distance = math.max(distance, (above - expectedAtLeast(level.value + 1)).abs());
  }
  return PowerLaw(alpha: alpha, from: from, tail: tail, distance: distance);
}

/// Where [f], which rises to one peak and falls, is largest between [low] and [high]:
/// golden-section search.
double _maximum(double Function(double) f, double low, double high) {
  final golden = (math.sqrt(5) - 1) / 2;
  var left = high - golden * (high - low), right = low + golden * (high - low);
  var atLeft = f(left), atRight = f(right);
  while (high - low > 1e-5) {
    if (atLeft > atRight) {
      high = right;
      (right, atRight) = (left, atLeft);
      left = high - golden * (high - low);
      atLeft = f(left);
    } else {
      low = left;
      (left, atLeft) = (right, atRight);
      right = low + golden * (high - low);
      atRight = f(right);
    }
  }
  return (low + high) / 2;
}

/// ζ(s, q), the sum of (q + k)^-s over k = 0, 1, 2, …: the first terms one by one, and
/// the rest by the Euler-Maclaurin formula.
double hurwitzZeta(double s, int q) {
  const addedUp = 10; // from here on the formula is good to about ten digits
  var sum = 0.0;
  var n = q;
  for (; n < addedUp; n++) {
    sum += math.pow(n, -s);
  }
  final term = math.pow(n, -s).toDouble();
  final correction = s / (12 * n) - s * (s + 1) * (s + 2) / (720 * math.pow(n, 3));
  return sum + term * (n / (s - 1) + 0.5 + correction);
}

/// Draws counts from a power law.
class _Sampler {
  _Sampler(this.law) {
    final total = hurwitzZeta(law.alpha, law.from);
    var sum = 0.0;
    for (var i = 0; i < _tableSize; i++) {
      sum += math.pow(law.from + i, -law.alpha) / total;
      _upTo.add(sum);
    }
  }

  static const _tableSize = 2000;

  final PowerLaw law;

  /// The chance of a count up to each of the first [_tableSize].
  final _upTo = <double>[];

  int draw(math.Random random) {
    final u = random.nextDouble();
    if (u >= _upTo.last) return _farOut(u);
    var low = 0, high = _tableSize - 1;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_upTo[middle] > u) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    return law.from + low;
  }

  /// Past the table the steps between counts are so fine that the continuous law does.
  int _farOut(double u) {
    final reach = math.pow((1 - _upTo.last) / (1 - u), 1 / (law.alpha - 1));
    return ((law.from + _tableSize) * math.min(reach, 1e9)).floor();
  }
}
