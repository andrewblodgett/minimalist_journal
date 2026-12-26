/// How an app looks, as its settings page changes it and its settings file
/// keeps it.
library;

import 'package:flutter/foundation.dart';

import '../desktop/cosmic_theme.dart';
import 'named_themes.dart';

/// Where an app's look comes from.
enum LookSource {
  /// COSMIC, in everything: colors, glass, font and density. On a desktop that
  /// is not COSMIC, the same as [lightOrDark].
  cosmic,

  /// The chosen light theme while the desktop is light, the dark one while it
  /// is dark.
  lightOrDark,

  /// One theme, whatever the desktop does.
  oneTheme,
}

/// Use the desktop's own font instead of a named one.
const systemFont = 'System';

/// Take the size of interface text from the desktop's own apps.
const desktopSize = 0.0;

/// What [desktopSize] comes to: on COSMIC, exactly what its apps use.
const cosmicTextSize = 14.0;
const otherTextSize = 15.0;

/// The steps settings pages offer.
const interfaceSizes = [desktopSize, 14.0, 15.0, 16.0, 17.0, 18.0];
const glassOpacities = [0.6, 0.7, 0.78, 0.86, 0.94];

@immutable
class LookSettings {
  const LookSettings({
    this.source = LookSource.cosmic,
    this.interfaceSize = desktopSize,
    this.theme = defaultDarkTheme,
    this.lightTheme = defaultLightTheme,
    this.darkTheme = defaultDarkTheme,
    this.accent = defaultAccent,
    this.glass = true,
    this.glassOpacity = 0.86,
    this.interfaceFont = systemFont,
    this.density = Density.standard,
  });

  /// Reads what [toJson] wrote. Anything missing or not recognized takes its
  /// value from [defaults].
  factory LookSettings.fromJson(Object? json, {LookSettings defaults = const LookSettings()}) {
    final fields = json is Map ? json : const <Object?, Object?>{};
    T pick<T>(String key, T fallback, [bool Function(T)? allowed]) {
      final value = fields[key];
      return value is T && (allowed == null || allowed(value)) ? value : fallback;
    }

    double number(String key, double fallback, List<double> allowed) =>
        pick<num>(key, fallback, (value) => allowed.contains(value.toDouble())).toDouble();
    T choice<T extends Enum>(String key, List<T> values, T fallback) =>
        values.asNameMap()[fields[key]] ?? fallback;

    return LookSettings(
      source: choice('source', LookSource.values, defaults.source),
      interfaceSize: number(
        'textSize',
        _olderSize(fields) ?? defaults.interfaceSize,
        interfaceSizes,
      ),
      theme: pick('theme', defaults.theme, namedThemes.containsKey),
      lightTheme: pick('lightTheme', defaults.lightTheme, namedThemes.containsKey),
      darkTheme: pick('darkTheme', defaults.darkTheme, namedThemes.containsKey),
      accent: pick('accent', defaults.accent, accents.containsKey),
      glass: pick('glass', defaults.glass),
      glassOpacity: number('glassOpacity', defaults.glassOpacity, glassOpacities),
      interfaceFont: pick('interfaceFont', defaults.interfaceFont),
      density: choice('density', Density.values, defaults.density),
    );
  }

  /// The size as it was saved before it could be the desktop's: always a
  /// number, which was 15 or 16 unless you chose another.
  static double? _olderSize(Map<Object?, Object?> fields) => switch (fields['interfaceSize']) {
    15 || 16 => null,
    final num size when interfaceSizes.contains(size.toDouble()) => size.toDouble(),
    _ => null,
  };

  Map<String, Object?> toJson() => {
    'source': source.name,
    'textSize': interfaceSize,
    'theme': theme,
    'lightTheme': lightTheme,
    'darkTheme': darkTheme,
    'accent': accent,
    'glass': glass,
    'glassOpacity': glassOpacity,
    'interfaceFont': interfaceFont,
    'density': density.name,
  };

  LookSettings copyWith({
    LookSource? source,
    double? interfaceSize,
    String? theme,
    String? lightTheme,
    String? darkTheme,
    String? accent,
    bool? glass,
    double? glassOpacity,
    String? interfaceFont,
    Density? density,
  }) => LookSettings(
    source: source ?? this.source,
    interfaceSize: interfaceSize ?? this.interfaceSize,
    theme: theme ?? this.theme,
    lightTheme: lightTheme ?? this.lightTheme,
    darkTheme: darkTheme ?? this.darkTheme,
    accent: accent ?? this.accent,
    glass: glass ?? this.glass,
    glassOpacity: glassOpacity ?? this.glassOpacity,
    interfaceFont: interfaceFont ?? this.interfaceFont,
    density: density ?? this.density,
  );

  final LookSource source;

  /// The size of interface text, or [desktopSize]; the rest of the interface
  /// scales with it. Yours to set even when COSMIC sets the rest, as it has no
  /// such setting.
  final double interfaceSize;

  // The rest is for when the look is not COSMIC's.

  /// The theme for [LookSource.oneTheme].
  final String theme;

  /// The themes for [LookSource.lightOrDark].
  final String lightTheme;
  final String darkTheme;

  final String accent;

  /// Frosted glass, where the desktop can blur.
  final bool glass;

  /// How solid the glass is.
  final double glassOpacity;

  /// A font family, or [systemFont].
  final String interfaceFont;

  final Density density;

  /// Whether the look is COSMIC's: it is asked for, and [desktop] has it.
  bool followsCosmic(DesktopTheme desktop) => source == LookSource.cosmic && desktop.colors != null;

  /// Whether the window should be glass, now that it is [maximized] or not.
  bool wantsGlass(DesktopTheme desktop, {required bool maximized}) {
    if (!followsCosmic(desktop)) return glass;
    final desktopGlass = desktop.glass;
    if (desktopGlass == null || !desktopGlass.windows) return false;
    return !maximized || desktopGlass.maximizedWindows;
  }

  @override
  bool operator ==(Object other) => other is LookSettings && mapEquals(other.toJson(), toJson());

  @override
  int get hashCode => Object.hashAll(toJson().values);
}
