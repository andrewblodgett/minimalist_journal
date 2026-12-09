/// Color themes, and the WCAG contrast math that keeps every one of them readable.
///
/// Colors are 0xRRGGBB integers so this file needs no Flutter; the interface turns
/// them into `Color`s.
library;

import 'dart:math' as math;

class Theme {
  const Theme({
    required this.name,
    required this.label,
    required this.ground,
    required this.ink,
    required this.detail,
    required this.faint,
    required this.rule,
    required this.mark,
    required this.slip,
  });

  final String name;
  final String label;

  /// Page background.
  final int ground;

  /// Entry text.
  final int ink;

  /// Dates, counts, labels.
  final int detail;

  /// Prompts and hints; still must pass 4.5:1.
  final int faint;

  /// Hairlines between rows (decorative, no contrast requirement).
  final int rule;

  /// Search-match highlight background.
  final int mark;

  /// The wavy underline under a word that looks misspelled: a muted red, the
  /// color spell checkers have taught everyone to read (decorative, like rule).
  final int slip;

  Map<String, int> get textColors => {'ink': ink, 'detail': detail, 'faint': faint};

  bool get isDark => relativeLuminance(ground) < 0.2;
}

const themes = <String, Theme>{
  'black': Theme(
    name: 'black',
    label: 'Black',
    ground: 0x000000,
    ink: 0xE9E6E0,
    detail: 0x8E8B85,
    faint: 0x78756F,
    rule: 0x2A2927,
    mark: 0x3B3934,
    slip: 0xB5654F,
  ),
  'dim': Theme(
    name: 'dim',
    label: 'Dim',
    ground: 0x1B1B1A,
    ink: 0xDAD6CE,
    detail: 0x9A968F,
    faint: 0x8A867F,
    rule: 0x33322F,
    mark: 0x45433E,
    slip: 0xC0735C,
  ),
  'paper': Theme(
    name: 'paper',
    label: 'Paper',
    ground: 0xF4F1EA,
    ink: 0x1A1917,
    detail: 0x5F5C56,
    faint: 0x6B6760,
    rule: 0xDCD7CC,
    mark: 0xE3DDCF,
    slip: 0xA8452C,
  ),
};

const defaultTheme = 'black';

/// The color [fraction] of the way from [start] to [end], mixing each sRGB channel.
int mix(int start, int end, double fraction) {
  int channel(int shift) {
    final a = (start >> shift) & 0xFF, b = (end >> shift) & 0xFF;
    return (a + (b - a) * fraction).round();
  }

  return (channel(16) << 16) | (channel(8) << 8) | channel(0);
}

/// Shades for a heatmap or bars: index 0 (nothing) is the rule color, and each
/// step moves evenly toward the ink color, which is the most.
List<int> sequentialScale(Theme theme, {int steps = 4}) => [
  theme.rule,
  for (var step = 1; step <= steps; step++) mix(theme.rule, theme.ink, step / steps),
];

/// sRGB channel (0-255) to linear light, as defined by WCAG 2.
double _linear(int value) {
  final c = value / 255;
  return c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
}

double relativeLuminance(int color) =>
    0.2126 * _linear((color >> 16) & 0xFF) +
    0.7152 * _linear((color >> 8) & 0xFF) +
    0.0722 * _linear(color & 0xFF);

/// (L_lighter + 0.05) / (L_darker + 0.05); 4.5 is the WCAG AA minimum for body text.
double contrastRatio(int foreground, int background) {
  final a = relativeLuminance(foreground), b = relativeLuminance(background);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}
