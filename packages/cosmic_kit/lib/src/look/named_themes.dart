/// The color themes an app can wear instead of COSMIC's, and the accent colors
/// that go with them.
library;

import 'dart:ui';

import 'contrast.dart';
import 'palette.dart';

/// A theme by its five essential colors. The rest of its palette is worked
/// out from them.
class NamedTheme {
  const NamedTheme(
    this.name,
    this.label, {
    required this.ground,
    required this.ink,
    required this.detail,
    required this.faint,
    this.error = const Color(0xFFB5654F),
  });

  final String name;
  final String label;
  final Color ground;
  final Color ink;
  final Color detail;
  final Color faint;
  final Color error;

  bool get isDark => ground.computeLuminance() < 0.2;

  /// The theme with accent color [accent] (one of [accents]). [desktopAccent]
  /// is the desktop's own, for the accent called 'desktop'.
  Palette palette({String accent = defaultAccent, Color? desktopAccent}) {
    final accentColor = accentOn(accent, desktopAccent: desktopAccent);
    return Palette(
      name: name,
      ground: ground,
      panel: ground,
      raised: ground,
      ink: ink,
      detail: detail,
      faint: faint,
      accent: accentColor,
      onAccent: contrastRatio(ground, accentColor) >= contrastRatio(ink, accentColor)
          ? ground
          : ink,
      accentText: accentColor,
      rule: mix(ground, ink, 0.15),
      mark: mix(ground, ink, 0.22),
      error: _readable(error),
      warning: _readable(const Color(0xFFD9962B)),
      success: _readable(const Color(0xFF5DA34A)),
      accentHover: mix(accentColor, ground, 0.15),
      button: ink.withValues(alpha: 0.12),
      buttonHover: ink.withValues(alpha: 0.2),
      track: mix(ground, ink, 0.4),
      knob: ground,
    );
  }

  /// The accent [name] as it is drawn on this theme: ink for none, or for the
  /// desktop's while that is unknown.
  Color accentOn(String name, {Color? desktopAccent}) {
    final color = name == desktopAccentName ? desktopAccent : accents[name]?.color;
    return color == null ? ink : _readable(color);
  }

  Color _readable(Color color) => readable(
    color,
    ink: ink,
    isReadable: (candidate) => contrastRatio(candidate, ground) >= minimumContrast.faint,
  );
}

/// Every theme by name, in the order settings pages list them. A test checks
/// that each passes [minimumContrast].
final namedThemes = <String, NamedTheme>{for (final theme in _themes) theme.name: theme};

const defaultDarkTheme = 'black';
const defaultLightTheme = 'paper';

const _themes = [
  NamedTheme(
    'black',
    'Black',
    ground: Color(0xFF000000),
    ink: Color(0xFFEEEBE5),
    detail: Color(0xFFB8B4AC),
    faint: Color(0xFF9E9A92),
  ),
  NamedTheme(
    'night',
    'Night',
    ground: Color(0xFF0E1116),
    ink: Color(0xFFE6EDF3),
    detail: Color(0xFFB4BDC7),
    faint: Color(0xFF9AA4AF),
  ),
  NamedTheme(
    'dim',
    'Dim',
    ground: Color(0xFF1B1B1A),
    ink: Color(0xFFE4E0D8),
    detail: Color(0xFFBDB9B1),
    faint: Color(0xFFA6A29A),
  ),
  NamedTheme(
    'gruvbox',
    'Gruvbox',
    ground: Color(0xFF282828),
    ink: Color(0xFFEBDBB2),
    detail: Color(0xFFD5C4A1),
    faint: Color(0xFFBDAE93),
    error: Color(0xFFFB4934),
  ),
  NamedTheme(
    'solarized-dark',
    'Solarized dark',
    ground: Color(0xFF002B36),
    ink: Color(0xFFEEE8D5),
    detail: Color(0xFFC5CCC9),
    faint: Color(0xFFA7B4B4),
    error: Color(0xFFDC322F),
  ),
  NamedTheme(
    'contrast',
    'High contrast',
    ground: Color(0xFF000000),
    ink: Color(0xFFFFFFFF),
    detail: Color(0xFFE6E6E6),
    faint: Color(0xFFD0D0D0),
    error: Color(0xFFFF5555),
  ),
  NamedTheme(
    'paper',
    'Paper',
    ground: Color(0xFFF4F1EA),
    ink: Color(0xFF161513),
    detail: Color(0xFF45423D),
    faint: Color(0xFF5A5650),
    error: Color(0xFFA8452C),
  ),
  NamedTheme(
    'sepia',
    'Sepia',
    ground: Color(0xFFF1E7D0),
    ink: Color(0xFF2B2116),
    detail: Color(0xFF4A3D2E),
    faint: Color(0xFF5C4E3B),
    error: Color(0xFFA8452C),
  ),
  NamedTheme(
    'solarized-light',
    'Solarized light',
    ground: Color(0xFFFDF6E3),
    ink: Color(0xFF073642),
    detail: Color(0xFF2F4F57),
    faint: Color(0xFF43626A),
    error: Color(0xFFDC322F),
  ),
  NamedTheme(
    'slate',
    'Slate',
    ground: Color(0xFF1E2329),
    ink: Color(0xFFE3E8EE),
    detail: Color(0xFFBCC4CD),
    faint: Color(0xFFA3ACB7),
  ),
  NamedTheme(
    'forest',
    'Forest',
    ground: Color(0xFF17201B),
    ink: Color(0xFFE2EADF),
    detail: Color(0xFFBAC6B7),
    faint: Color(0xFFA1AE9E),
  ),
  NamedTheme(
    'mist',
    'Mist',
    ground: Color(0xFFE9EDF1),
    ink: Color(0xFF14191F),
    detail: Color(0xFF39424C),
    faint: Color(0xFF4B5560),
  ),
  NamedTheme(
    'linen',
    'Linen',
    ground: Color(0xFFFAF7F2),
    ink: Color(0xFF1A1815),
    detail: Color(0xFF45403A),
    faint: Color(0xFF5A544C),
  ),
];

/// The accent that is the desktop's own, whatever it is.
const desktopAccentName = 'desktop';

/// No accent: ink.
const defaultAccent = 'ink';

/// The accents offered, by name. One without a color is explained by its name:
/// see [defaultAccent] and [desktopAccentName].
const accents = <String, ({String label, Color? color})>{
  defaultAccent: (label: 'None', color: null),
  desktopAccentName: (label: 'COSMIC', color: null),
  'blue': (label: 'Blue', color: Color(0xFF4A8FE0)),
  'teal': (label: 'Teal', color: Color(0xFF2BA39A)),
  'green': (label: 'Green', color: Color(0xFF5DA34A)),
  'amber': (label: 'Amber', color: Color(0xFFD9962B)),
  'rose': (label: 'Rose', color: Color(0xFFD9577A)),
  'violet': (label: 'Violet', color: Color(0xFF9A72DB)),
};
