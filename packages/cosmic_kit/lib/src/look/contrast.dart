/// The WCAG contrast math that keeps every palette readable.
library;

import 'dart:math' as math;
import 'dart:ui';

/// (lighter + 0.05) / (darker + 0.05), of the two colors' luminances, from 1
/// (the same) to 21 (black on white). 4.5 is the WCAG AA minimum for text.
/// Both colors are taken as opaque.
double contrastRatio(Color a, Color b) {
  final first = a.computeLuminance(), second = b.computeLuminance();
  return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05);
}

/// The color [fraction] of the way from [start] to [end].
Color mix(Color start, Color end, double fraction) => Color.lerp(start, end, fraction)!;

/// [color] moved toward [ink] in small steps, just until [isReadable]. It is
/// [ink] itself if no step before it is.
Color readable(Color color, {required Color ink, required bool Function(Color) isReadable}) {
  const steps = 20;
  for (var step = 0; step < steps; step++) {
    final candidate = mix(color, ink, step / steps);
    if (isReadable(candidate)) return candidate;
  }
  return ink;
}
