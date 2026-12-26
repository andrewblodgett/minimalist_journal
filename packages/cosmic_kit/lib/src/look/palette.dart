/// The colors of a theme, by the job each does.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../desktop/cosmic_theme.dart';
import 'contrast.dart';

/// The contrast each kind of text must reach against the surface it is on.
/// Well above the WCAG minimum, since interface text is small.
const minimumContrast = (ink: 10.0, detail: 7.5, faint: 6.0);

/// The contrast text must keep on glass whatever is behind the window: the
/// WCAG minimum for text.
const minimumGlassContrast = 4.5;

/// What something is drawn on, which decides which text colors can be read.
enum Surface {
  /// The window itself: glass, where the desktop is frosted.
  window,

  /// A panel on it: glass too, but more solid.
  panel,

  /// Something raised over the rest, such as a menu. Always solid.
  raised,
}

@immutable
class Palette {
  const Palette({
    required this.name,
    required this.ground,
    required this.panel,
    required this.raised,
    required this.ink,
    required this.detail,
    required this.faint,
    required this.accent,
    required this.onAccent,
    required this.accentText,
    required this.rule,
    required this.mark,
    required this.error,
    required this.warning,
    required this.success,
    required this.accentHover,
    required this.button,
    required this.buttonHover,
    required this.track,
    required this.knob,
  });

  final String name;

  /// The window's background.
  final Color ground;

  /// Panels, sidebars and cards. A theme that sets everything straight on the
  /// window has this the same as [ground] (see [hasPanels]).
  final Color panel;

  /// Menus, tooltips and whatever else lies over the page; also cards on it.
  final Color raised;

  /// What you read or act on.
  final Color ink;

  /// About something else: dates, counts, labels.
  final Color detail;

  /// Hints and placeholders.
  final Color faint;

  /// Fills and underlines: the main button, the page showing, the choice
  /// made. Exactly the color chosen, so not for text (see [accentText]).
  final Color accent;

  /// Text on a fill of [accent].
  final Color onAccent;

  /// Text and small icons in the accent color.
  final Color accentText;

  /// Hairlines and borders.
  final Color rule;

  /// Search matches, and the selected row of a list.
  final Color mark;

  final Color error;
  final Color warning;
  final Color success;

  /// [accent] under the pointer.
  final Color accentHover;

  /// A plain button's fill, see-through, and as it is under the pointer.
  final Color button;
  final Color buttonHover;

  /// A switch that is off, a slider's unfilled part, a scrollbar.
  final Color track;

  /// The round part of a switch.
  final Color knob;

  /// Laid over a row of a list or menu under the pointer.
  Color get hover => ink.withValues(alpha: 0.1);

  bool get isDark => ground.computeLuminance() < 0.2;

  bool get hasPanels => panel != ground;

  /// Whether an accent color is set at all.
  bool get hasAccent => accent != ink;

  /// Shades for amounts in charts, from nothing (the rule color) to the most
  /// (ink): one hue, light to dark.
  List<Color> get shades => [
    for (var step = 0; step <= _shadeSteps; step++) mix(rule, ink, step / _shadeSteps),
  ];

  static const _shadeSteps = 4;

  List<Object> get _values => [
    name,
    ground,
    panel,
    raised,
    ink,
    detail,
    faint,
    accent,
    onAccent,
    accentText,
    rule,
    mark,
    error,
    warning,
    success,
    accentHover,
    button,
    buttonHover,
    track,
    knob,
  ];

  @override
  bool operator ==(Object other) => other is Palette && listEquals(other._values, _values);

  @override
  int get hashCode => Object.hashAll(_values);
}

/// The name of the palette that is COSMIC's own.
const cosmicPaletteName = 'cosmic';

/// COSMIC's [colors] as a palette for things drawn on [surface], where the
/// window and its panels are as solid as [windowOpacity] and [panelOpacity]
/// say (1 when they are not glass).
///
/// COSMIC has one text color. The two quieter ones are worked out from it, and
/// each is only as quiet as stays readable on [surface], whatever wallpaper is
/// behind the glass. On thin glass that can leave no room for gray at all, and
/// then all three are the same. The accent COSMIC writes in is used as it is,
/// so that headers match those of COSMIC's own apps.
Palette cosmicPalette(
  DesktopColors colors, {
  required Surface surface,
  double windowOpacity = 1,
  double panelOpacity = 1,
}) {
  final base = switch (surface) {
    Surface.window => colors.background,
    Surface.panel => colors.primary,
    Surface.raised => colors.component,
  };
  final worst = worstBackdrop(
    colors,
    surface: surface,
    windowOpacity: windowOpacity,
    panelOpacity: panelOpacity,
  );
  Color text(Color color, double contrast) => readable(
    color,
    ink: colors.text,
    isReadable: (candidate) =>
        contrastRatio(candidate, base) >= contrast &&
        contrastRatio(candidate, worst) >= minimumGlassContrast,
  );
  return Palette(
    name: cosmicPaletteName,
    ground: colors.background,
    panel: colors.primary,
    raised: colors.component,
    ink: colors.text,
    detail: text(mix(colors.text, base, 0.25), minimumContrast.detail),
    faint: text(mix(colors.text, base, 0.4), minimumContrast.faint),
    accent: colors.accent,
    onAccent: colors.onAccent,
    accentText: colors.accentText,
    rule: mix(base, colors.text, 0.2),
    mark: mix(base, colors.text, 0.22),
    error: text(colors.destructive, minimumContrast.faint),
    warning: text(colors.warning, minimumContrast.faint),
    success: text(colors.success, minimumContrast.faint),
    accentHover: colors.accentHover ?? mix(colors.accent, colors.background, 0.15),
    button: colors.button ?? colors.text.withValues(alpha: 0.15),
    buttonHover: colors.buttonHover ?? colors.text.withValues(alpha: 0.25),
    track: colors.track ?? mix(colors.background, colors.text, 0.45),
    knob: colors.knob ?? colors.background,
  );
}

/// The color [surface] comes to with the worst possible wallpaper behind the
/// glass: white behind a dark theme, black behind a light one. Real ones are
/// kinder, and blurred.
Color worstBackdrop(
  DesktopColors colors, {
  required Surface surface,
  required double windowOpacity,
  required double panelOpacity,
}) {
  final isDark = colors.background.computeLuminance() < colors.text.computeLuminance();
  final wallpaper = isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  final window = Color.alphaBlend(colors.background.withValues(alpha: windowOpacity), wallpaper);
  return switch (surface) {
    Surface.window => window,
    Surface.panel => Color.alphaBlend(colors.primary.withValues(alpha: panelOpacity), window),
    Surface.raised => colors.component,
  };
}
