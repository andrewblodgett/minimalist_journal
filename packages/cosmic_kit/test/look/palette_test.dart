import 'dart:ui';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures.dart';

/// COSMIC's default light colors, near enough.
const _light = DesktopColors(
  background: Color(0xFFE3D5C5),
  primary: Color(0xFFF7E8D8),
  secondary: Color(0xFFFFF8F0),
  text: Color(0xFF000000),
  accent: Color(0xFFB6174B),
  onAccent: Color(0xFFFFFFFF),
  accentText: Color(0xFFB6174B),
  destructive: Color(0xFF9B0000),
  warning: Color(0xFF6B4A00),
  success: Color(0xFF00572C),
);

void main() {
  test('every named theme can be read, with every accent', () {
    for (final theme in namedThemes.values) {
      for (final accent in accents.keys) {
        final palette = theme.palette(accent: accent, desktopAccent: const Color(0xFFC5412E));
        double contrast(Color color) => contrastRatio(color, palette.ground);
        final reason = '${theme.name} with $accent';
        expect(contrast(palette.ink), greaterThanOrEqualTo(minimumContrast.ink), reason: reason);
        expect(contrast(palette.detail), greaterThanOrEqualTo(minimumContrast.detail));
        for (final color in [
          palette.faint,
          palette.accentText,
          palette.error,
          palette.warning,
          palette.success,
        ]) {
          expect(contrast(color), greaterThanOrEqualTo(minimumContrast.faint), reason: reason);
        }
        expect(contrastRatio(palette.onAccent, palette.accent), greaterThanOrEqualTo(4.5));
      }
    }
  });

  test('text on a panel can be read whatever the wallpaper', () {
    for (final colors in [darkTheme.colors!, _light]) {
      const windowOpacity = 0.49, panelOpacity = 0.79;
      final palette = cosmicPalette(
        colors,
        surface: Surface.panel,
        windowOpacity: windowOpacity,
        panelOpacity: panelOpacity,
      );
      final worst = worstBackdrop(
        colors,
        surface: Surface.panel,
        windowOpacity: windowOpacity,
        panelOpacity: panelOpacity,
      );
      for (final color in [
        palette.ink,
        palette.detail,
        palette.faint,
        palette.error,
        palette.warning,
        palette.success,
      ]) {
        expect(contrastRatio(color, worst), greaterThanOrEqualTo(minimumGlassContrast));
      }
    }
  });

  test('a panel keeps three different inks', () {
    final palette = cosmicPalette(
      darkTheme.colors!,
      surface: Surface.panel,
      windowOpacity: 0.49,
      panelOpacity: 0.79,
    );
    expect({palette.ink, palette.detail, palette.faint}, hasLength(3));
  });

  test('thin glass has no gray text; without glass it does', () {
    final colors = darkTheme.colors!;
    final glass = cosmicPalette(colors, surface: Surface.window, windowOpacity: 0.49);
    expect([glass.detail, glass.faint], everyElement(colors.text));
    final solid = cosmicPalette(colors, surface: Surface.window);
    expect(solid.detail, isNot(colors.text));
  });

  test("the accent, and the one to write in, are exactly COSMIC's", () {
    for (final surface in Surface.values) {
      final palette = cosmicPalette(darkTheme.colors!, surface: surface, windowOpacity: 0.49);
      expect(palette.accent, const Color(0xFFC5412E));
      expect(palette.accentText, darkTheme.colors!.accentText);
    }
  });
}
