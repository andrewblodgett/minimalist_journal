import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/power_law.dart';

void main() {
  test('the zeta function at known values', () {
    expect(hurwitzZeta(2, 1), closeTo(math.pi * math.pi / 6, 1e-8));
    expect(hurwitzZeta(4, 1), closeTo(math.pow(math.pi, 4) / 90, 1e-8));
    expect(hurwitzZeta(2, 3), closeTo(math.pi * math.pi / 6 - 1 - 1 / 4, 1e-8));
  });

  test('a true power law is recovered and believed', () {
    final random = math.Random(3);
    for (final alpha in [1.8, 2.2]) {
      final total = hurwitzZeta(alpha, 1);
      int draw() {
        var left = random.nextDouble() * total;
        var count = 1;
        while ((left -= math.pow(count, -alpha)) > 0 && count < 1000000) {
          count++;
        }
        return count;
      }

      final counts = [for (var i = 0; i < 3000; i++) draw()];
      final law = fitPowerLaw(counts)!;
      expect(law.alpha, closeTo(alpha, 0.1));
      expect(plausibility(counts, law), greaterThan(0.1));
    }
  });

  test('counts that only look straight on a log-log plot are not believed', () {
    final random = math.Random(4);
    final counts = [
      for (var i = 0; i < 4000; i++)
        1 + (math.log(1 - random.nextDouble()) / math.log(0.9)).floor(), // geometric
    ];
    expect(plausibility(counts, fitPowerLaw(counts)!), lessThan(0.1));
  });

  test('too few words, or all used alike, are not fitted', () {
    expect(fitPowerLaw([5, 3, 2, 1]), isNull);
    expect(fitPowerLaw(List.filled(500, 1)), isNull);
  });
}
