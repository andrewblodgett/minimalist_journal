/// What the COSMIC desktop's theme says, in the parts the apps follow.
///
/// COSMIC keeps each part in a file of its own (see desktop_theme_watcher.dart
/// for where), and this file makes sense of their text. The files hold the
/// finished values COSMIC's own apps draw with, transparency included, so
/// nothing here repeats how COSMIC works them out.
library;

import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'ron.dart';

/// What the apps take from the desktop. Each part is null where the desktop
/// did not say: it is not COSMIC, or an older one, or a file did not parse.
@immutable
class DesktopTheme {
  const DesktopTheme({
    this.isDark,
    this.accent,
    this.colors,
    this.glass,
    this.corners,
    this.density,
    this.headerDensity,
    this.interfaceFont,
  });

  /// None of it known.
  static const unknown = DesktopTheme();

  /// [read] gives the text of one of the theme's files by name, or null
  /// where there is no such file.
  factory DesktopTheme.parse({required bool? isDark, required String? Function(String file) read}) {
    T? parsed<T>(String file, T? Function(String text) parse) => switch (read(file)) {
      final text? => parse(text),
      null => null,
    };
    return DesktopTheme(
      isDark: isDark,
      accent: parsed('accent', _baseColor),
      colors: DesktopColors.parse(parsed),
      glass: DesktopGlass.parse(parsed),
      corners: parsed('corner_radii', CornerRadii.parse),
      density: parsed('spacing', Density.parse),
      interfaceFont: parsed('font', parseFontFamily),
    );
  }

  final bool? isDark;

  final Color? accent;

  final DesktopColors? colors;

  /// Whether windows are frosted glass, and how solid; null on a COSMIC too
  /// old to have it.
  final DesktopGlass? glass;

  final CornerRadii? corners;
  final Density? density;

  /// How tall COSMIC has windows' headers, which it sets apart from [density].
  final Density? headerDensity;

  /// The font family of COSMIC's own apps.
  final String? interfaceFont;

  /// This theme with what COSMIC keeps outside it, in its toolkit's settings.
  DesktopTheme withToolkit({String? interfaceFont, Density? headerDensity}) => DesktopTheme(
    isDark: isDark,
    accent: accent,
    colors: colors,
    glass: glass,
    corners: corners,
    density: density,
    headerDensity: headerDensity,
    interfaceFont: interfaceFont,
  );

  @override
  bool operator ==(Object other) =>
      other is DesktopTheme &&
      other.isDark == isDark &&
      other.accent == accent &&
      other.colors == colors &&
      other.glass == glass &&
      other.corners == corners &&
      other.density == density &&
      other.headerDensity == headerDensity &&
      other.interfaceFont == interfaceFont;

  @override
  int get hashCode =>
      Object.hash(isDark, accent, colors, glass, corners, density, headerDensity, interfaceFont);
}

/// Reads one of the theme's files with [parse]; null where there is no such file.
typedef ThemeFileReader = T? Function<T>(String file, T? Function(String text) parse);

/// COSMIC's colors, all opaque. It layers three: the window's [background],
/// [primary] on it (a sidebar, a card), and [secondary] on that.
@immutable
class DesktopColors {
  const DesktopColors({
    required this.background,
    required this.primary,
    required this.secondary,
    required this.text,
    required this.accent,
    required this.onAccent,
    required this.accentText,
    required this.destructive,
    required this.warning,
    required this.success,
  });

  final Color background;
  final Color primary;
  final Color secondary;

  final Color text;

  final Color accent;

  /// Text on a fill of the accent color.
  final Color onAccent;

  /// The accent as COSMIC writes text in it: lightened or darkened where the
  /// accent itself would be hard to read. The accent where it would not.
  final Color accentText;

  final Color destructive;
  final Color warning;
  final Color success;

  /// Null unless every color is known, so a palette is never half COSMIC's.
  static DesktopColors? parse(ThemeFileReader parsed) {
    final background = parsed('background', _baseColor);
    final primary = parsed('primary', _baseColor);
    final secondary = parsed('secondary', _baseColor);
    final text = parsed('background', (text) => _colorField(text, 'on'));
    final accent = parsed('accent', _baseColor);
    final onAccent = parsed('accent', (text) => _colorField(text, 'on'));
    final destructive = parsed('destructive', _baseColor);
    final warning = parsed('warning', _baseColor);
    final success = parsed('success', _baseColor);
    if (background == null ||
        primary == null ||
        secondary == null ||
        text == null ||
        accent == null ||
        onAccent == null ||
        destructive == null ||
        warning == null ||
        success == null) {
      return null;
    }
    return DesktopColors(
      background: background.withValues(alpha: 1),
      primary: primary.withValues(alpha: 1),
      secondary: secondary.withValues(alpha: 1),
      text: text.withValues(alpha: 1),
      accent: accent.withValues(alpha: 1),
      onAccent: onAccent.withValues(alpha: 1),
      accentText: parsed('accent_text', _optionalColor) ?? accent.withValues(alpha: 1),
      destructive: destructive.withValues(alpha: 1),
      warning: warning.withValues(alpha: 1),
      success: success.withValues(alpha: 1),
    );
  }

  List<Object> get _values => [
    background,
    primary,
    secondary,
    text,
    accent,
    onAccent,
    accentText,
    destructive,
    warning,
    success,
  ];

  @override
  bool operator ==(Object other) => other is DesktopColors && listEquals(other._values, _values);

  @override
  int get hashCode => Object.hashAll(_values);
}

/// COSMIC's frosted glass, as it applies to apps' windows. How strong the blur
/// is belongs to the compositor: an app can only ask for blur, not how much.
@immutable
class DesktopGlass {
  const DesktopGlass({
    required this.windows,
    required this.maximizedWindows,
    required this.windowOpacity,
    required this.panelOpacity,
  });

  /// Whether windows are glass at all.
  final bool windows;

  /// Whether they stay glass while maximized.
  final bool maximizedWindows;

  /// How solid the window's background is, from 0 (clear) to 1.
  final double windowOpacity;

  /// How solid a panel on it is.
  final double panelOpacity;

  static DesktopGlass? parse(ThemeFileReader parsed) {
    final windows = parsed('frosted_windows', ronBool);
    final window = parsed('transparent_background', _baseColor);
    final panel = parsed('transparent_primary', _baseColor);
    if (windows == null || window == null || panel == null) return null;
    return DesktopGlass(
      windows: windows,
      maximizedWindows: parsed('frosted_maximized_apps', ronBool) ?? false,
      windowOpacity: window.a,
      panelOpacity: panel.a,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DesktopGlass &&
      other.windows == windows &&
      other.maximizedWindows == maximizedWindows &&
      other.windowOpacity == windowOpacity &&
      other.panelOpacity == panelOpacity;

  @override
  int get hashCode => Object.hash(windows, maximizedWindows, windowOpacity, panelOpacity);
}

/// COSMIC's corner sizes, which its "Roundness" setting (round, slightly
/// round, square) sets all at once.
@immutable
class CornerRadii {
  const CornerRadii({
    required this.extraSmall,
    required this.small,
    required this.medium,
    required this.extraLarge,
  });

  /// COSMIC's default, for other desktops.
  static const round = CornerRadii(extraSmall: 4, small: 8, medium: 16, extraLarge: 160);

  final double extraSmall;
  final double small;
  final double medium;

  /// So large when round that a button gets fully round ends.
  final double extraLarge;

  /// The window's corners, as COSMIC's apps round theirs: a little more than
  /// [small], unless the style is square.
  double get window => small < 4 ? small : small + 4;

  /// Buttons, and the highlight behind an icon.
  double get button => extraLarge;

  /// Panels, menus and cards.
  double get panel => small;

  /// Fields, and the highlight behind a row.
  double get field => extraSmall;

  /// Each radius is four numbers, one per corner. COSMIC rounds all four
  /// alike, so this takes the first.
  static CornerRadii? parse(String text) {
    final fields = ronFields(text);
    double? radius(String name) => switch (ronItems(fields[name] ?? '')) {
      [final first, ...] => double.tryParse(first),
      _ => null,
    };
    final extraSmall = radius('radius_xs');
    final small = radius('radius_s');
    final medium = radius('radius_m');
    final extraLarge = radius('radius_xl');
    if (extraSmall == null || small == null || medium == null || extraLarge == null) return null;
    return CornerRadii(
      extraSmall: extraSmall,
      small: small,
      medium: medium,
      extraLarge: extraLarge,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CornerRadii &&
      other.extraSmall == extraSmall &&
      other.small == small &&
      other.medium == medium &&
      other.extraLarge == extraLarge;

  @override
  int get hashCode => Object.hash(extraSmall, small, medium, extraLarge);
}

/// COSMIC's "Interface density": how much room things are given.
enum Density {
  compact(extraSmall: 4, small: 8, medium: 16, large: 24),
  standard(extraSmall: 8, small: 16, medium: 24, large: 32),
  spacious(extraSmall: 12, small: 24, medium: 32, large: 48);

  const Density({
    required this.extraSmall,
    required this.small,
    required this.medium,
    required this.large,
  });

  /// Between parts of one thing (COSMIC's space_xxs).
  final double extraSmall;

  /// Between things that belong together (space_s).
  final double small;

  /// Between groups, and around a panel's contents (space_m).
  final double medium;

  /// Between sections (space_l).
  final double large;

  /// COSMIC saves the spaces themselves, not the density's name, and tells
  /// the densities apart by the medium one, as here.
  static Density? parse(String text) {
    final medium = double.tryParse(ronFields(text)['space_m'] ?? '');
    if (medium == null) return null;
    return Density.values.firstWhere(
      (density) => medium <= density.medium,
      orElse: () => Density.spacious,
    );
  }
}

/// The family of a font file, `(family: "Open Sans", weight: Normal, …)`.
String? parseFontFamily(String text) => ronString(ronFields(text)['family'] ?? '');

/// A color as COSMIC writes it: "#RRGGBB" or "#RRGGBBAA" in quotes, or a
/// struct of channels from 0 to 1, `(red: 0.39, green: 0.82, blue: 0.85)`.
Color? parseColor(String text) {
  final hex = RegExp(r'^#([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$').firstMatch(ronString(text) ?? '');
  if (hex != null) {
    final alpha = int.parse(hex[2] ?? 'FF', radix: 16);
    return Color(alpha << 24 | int.parse(hex[1]!, radix: 16));
  }
  final fields = ronFields(text);
  double? channel(String name) => double.tryParse(fields[name] ?? '')?.clamp(0.0, 1.0);
  final red = channel('red'), green = channel('green'), blue = channel('blue');
  if (red == null || green == null || blue == null) return null;
  return Color.from(alpha: channel('alpha') ?? 1, red: red, green: green, blue: blue);
}

Color? _colorField(String text, String name) => parseColor(ronFields(text)[name] ?? '');

Color? _baseColor(String text) => _colorField(text, 'base');

Color? _optionalColor(String text) => switch (ronSome(text)) {
  final color? => parseColor(color),
  null => null,
};
