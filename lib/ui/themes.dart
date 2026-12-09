/// The color themes as Flutter colors. The themes themselves, and the contrast
/// checks that keep them readable, are in core/themes.dart.
library;

import 'dart:ui';

import '../core/themes.dart' as core;

class ThemeColors {
  ThemeColors(core.Theme theme)
    : name = theme.name,
      ground = _opaque(theme.ground),
      ink = _opaque(theme.ink),
      detail = _opaque(theme.detail),
      faint = _opaque(theme.faint),
      rule = _opaque(theme.rule),
      mark = _opaque(theme.mark),
      slip = _opaque(theme.slip),
      shades = [for (final shade in core.sequentialScale(theme)) _opaque(shade)],
      isDark = theme.isDark;

  factory ThemeColors.named(String name) =>
      ThemeColors(core.themes[name] ?? core.themes[core.defaultTheme]!);

  final String name;

  /// Page background.
  final Color ground;

  /// Entry text, and anything that must stand out.
  final Color ink;

  /// Dates, counts, labels.
  final Color detail;

  /// Hints and placeholders.
  final Color faint;

  /// Hairlines, borders, and the hover background of buttons.
  final Color rule;

  /// Search matches, and the selected row of a list.
  final Color mark;

  /// The underline under a word that looks misspelled.
  final Color slip;

  /// Shades for amounts in charts, from nothing (the rule color) to the most
  /// (ink): one hue, light to dark.
  final List<Color> shades;

  final bool isDark;

  /// The close button's hover color, the one warm accent desktops agree on.
  Color get closeHover => const Color(0xFFC4453C);

  static Color _opaque(int rgb) => Color(0xFF000000 | rgb);
}
