/// The current look (colors, type, glass, corners, spacing) handed down the
/// widget tree, so a widget asks `Look.of(context)` instead of being passed
/// settings.
library;

import 'package:flutter/widgets.dart';

import '../desktop/cosmic_theme.dart';
import 'look_settings.dart';
import 'named_themes.dart';
import 'palette.dart';
import 'type_scale.dart';

/// Gives the families to try for characters a font lacks.
typedef FontFallback = List<String> Function(String family);

/// For fonts that are whole.
List<String> noFontFallback(String family) => const [];

class Look {
  /// The look [settings] ask for on [desktop], for things drawn straight on
  /// the window. [blurred] is whether the compositor is blurring what is
  /// behind it; without that there is no glass. Where the desktop does not say
  /// whether it is dark, [platformDark] does.
  factory Look(
    LookSettings settings, {
    DesktopTheme desktop = DesktopTheme.unknown,
    bool blurred = false,
    bool platformDark = true,
    FontFallback fontFallback = noFontFallback,
  }) {
    final followsCosmic = settings.followsCosmic(desktop);
    final ({double window, double panel}) opacity;
    final Map<Surface, Palette> palettes;
    if (followsCosmic) {
      final glass = desktop.glass;
      opacity = blurred && glass != null
          ? (window: glass.windowOpacity, panel: glass.panelOpacity)
          : (window: 1, panel: 1);
      palettes = {
        for (final surface in Surface.values)
          surface: cosmicPalette(
            desktop.colors!,
            surface: surface,
            windowOpacity: opacity.window,
            panelOpacity: opacity.panel,
          ),
      };
    } else {
      // These themes have no panels, so nothing is ever drawn at the second.
      opacity = (window: blurred ? settings.glassOpacity : 1, panel: 1);
      final name = settings.source == LookSource.oneTheme
          ? settings.theme
          : (desktop.isDark ?? platformDark)
          ? settings.darkTheme
          : settings.lightTheme;
      final palette = (namedThemes[name] ?? namedThemes[defaultDarkTheme]!).palette(
        accent: settings.accent,
        desktopAccent: desktop.accent,
      );
      palettes = {for (final surface in Surface.values) surface: palette};
    }
    final size = settings.interfaceSize != desktopSize
        ? settings.interfaceSize
        : followsCosmic
        ? cosmicTextSize
        : otherTextSize;
    final font = followsCosmic
        ? desktop.interfaceFont
        : settings.interfaceFont == systemFont
        ? null
        : settings.interfaceFont;
    return Look._(
      surface: Surface.window,
      palettes: palettes,
      types: {
        for (final MapEntry(key: surface, value: palette) in palettes.entries)
          surface: TypeScale(
            family: font,
            codeFamily: desktop.codeFont ?? 'monospace',
            size: size,
            colors: palette,
            likeCosmic: followsCosmic,
            fallback: font == null ? const [] : fontFallback(font),
          ),
      },
      font: font,
      codeFont: desktop.codeFont,
      interfaceSize: size,
      windowOpacity: opacity.window,
      panelOpacity: opacity.panel,
      corners: desktop.corners ?? CornerRadii.round,
      density: followsCosmic ? desktop.density ?? Density.standard : settings.density,
      headerDensity: followsCosmic ? desktop.headerDensity ?? Density.standard : null,
    );
  }

  Look._({
    required this.surface,
    required this._palettes,
    required this._types,
    required this._font,
    required this._codeFont,
    required this._interfaceSize,
    required this.windowOpacity,
    required this.panelOpacity,
    required this.corners,
    required this.density,
    required this._headerDensity,
  });

  /// What this look is for drawing on.
  final Surface surface;

  final Map<Surface, Palette> _palettes;
  final Map<Surface, TypeScale> _types;
  final String? _font;
  final String? _codeFont;
  final double _interfaceSize;

  /// The colors that can be read on [surface].
  Palette get colors => _palettes[surface]!;

  TypeScale get type => _types[surface]!;

  /// How solid the window's background is, and a panel's: 1 without glass.
  final double windowOpacity;
  final double panelOpacity;

  /// As COSMIC's roundness setting has them.
  final CornerRadii corners;

  final Density density;

  /// Null where the look is not COSMIC's.
  final Density? _headerDensity;

  /// Whether this is COSMIC's own look, and not a theme chosen instead of it.
  bool get isCosmic => _headerDensity != null;

  /// The height of a window's title bar: with COSMIC's look, its header's.
  double get titleBarHeight => switch (_headerDensity) {
    null => 42,
    Density.compact => 39,
    Density.standard || Density.spacious => 47,
  };

  /// How high a button is, at least.
  double get controlHeight => density.large;

  /// Whether the desktop shows through the window.
  bool get isGlass => windowOpacity < 1;

  /// The window's background.
  Color get background => colors.ground.withValues(alpha: windowOpacity);

  /// A panel's background, to be drawn over the window's.
  Color get panelBackground => colors.panel.withValues(alpha: panelOpacity);

  /// The background of a card on the window or a panel, such as a group of
  /// settings. Where the window is glass it is as clear as the window.
  Color get cardBackground => colors.raised.withValues(alpha: windowOpacity);

  /// This look, for things drawn on [surface].
  Look on(Surface surface) => Look._(
    surface: surface,
    palettes: _palettes,
    types: _types,
    font: _font,
    codeFont: _codeFont,
    interfaceSize: _interfaceSize,
    windowOpacity: windowOpacity,
    panelOpacity: panelOpacity,
    corners: corners,
    density: density,
    headerDensity: _headerDensity,
  );

  bool isSameAs(Look other) =>
      other.surface == surface &&
      other.colors == colors &&
      other._font == _font &&
      other._codeFont == _codeFont &&
      other._interfaceSize == _interfaceSize &&
      other.windowOpacity == windowOpacity &&
      other.panelOpacity == panelOpacity &&
      other.corners == corners &&
      other.density == density &&
      other._headerDensity == _headerDensity;

  static Look of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LookScope>()!.look;
}

class LookScope extends InheritedWidget {
  const LookScope({super.key, required this.look, required super.child});

  final Look look;

  @override
  bool updateShouldNotify(LookScope oldWidget) => !look.isSameAs(oldWidget.look);
}
