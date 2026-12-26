import 'dart:ui';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures.dart';

void main() {
  test("a theme's own colors are read, not those of the components in it", () {
    final colors = darkTheme.colors!;
    expect(colors.background, const Color(0xFF0F0F0F));
    expect(colors.primary, const Color(0xFF1B1B1B));
    expect(colors.component, const Color(0xFF222222));
    expect(colors.text, const Color(0xFFFFFFFF));
    expect(colors.accent, const Color(0xFFC5412E));
    expect(colors.onAccent, const Color(0xFFFFFFFF));
  });

  test("controls have COSMIC's own colors, or ones worked out where it says none", () {
    final colors = darkTheme.colors!;
    expect(colors.button, const Color(0x409E9E9E));
    expect(colors.accentHover, const Color(0xFFB14839));
    expect((colors.track, colors.knob), (const Color(0xFF808080), const Color(0xFF161616)));

    final older = darkThemeWith({'button': null, 'accent_button': null, 'palette': null}).colors!;
    expect(older.onAccent, const Color(0xFF000000));
    final palette = cosmicPalette(older, surface: Surface.window);
    expect(palette.button.a, inExclusiveRange(0, 1));
    expect(palette.track, isNot(palette.ground));
  });

  test("glass is as solid as COSMIC's own windows and panels", () {
    final glass = darkTheme.glass!;
    expect(glass.windows, isTrue);
    expect(glass.maximizedWindows, isFalse);
    expect(glass.windowOpacity, closeTo(0.49, 0.005));
    expect(glass.panelOpacity, closeTo(0.79, 0.005));
  });

  test('text in the accent color is the lighter one COSMIC made, or the accent if none', () {
    expect(darkTheme.colors!.accentText, isNot(darkTheme.colors!.accent));
    for (final none in [null, 'None']) {
      final colors = darkThemeWith({'accent_text': none}).colors!;
      expect(colors.accentText, colors.accent);
    }
  });

  test('a theme missing a color gives no colors, rather than half of them', () {
    final theme = darkThemeWith({'primary': 'garbage'});
    expect(theme.colors, isNull);
    expect(theme.corners, isNotNull);
  });

  test('a COSMIC from before frosted windows says nothing of glass', () {
    expect(darkThemeWith({'frosted_windows': null}).glass, isNull);
  });

  test('font, density and corners', () {
    expect(darkTheme.interfaceFont, 'Open Sans');
    expect(darkTheme.codeFont, 'Monaspace Neon');
    expect(darkTheme.density, Density.compact);
    expect(darkTheme.corners, CornerRadii.round);
    expect(CornerRadii.round.window, 12);
  });

  test("density is told from COSMIC's spaces", () {
    for (final density in Density.values) {
      expect(Density.parse('(space_m: ${density.medium.round()})'), density);
    }
    expect(Density.parse('()'), isNull);
  });

  test('square windows stay square', () {
    const square = CornerRadii(extraSmall: 2, small: 2, medium: 2, extraLarge: 2);
    expect(square.window, 2);
  });

  test('colors are read in each of the ways COSMIC writes them', () {
    expect(parseColor('"#63D0DF"'), const Color(0xFF63D0DF));
    expect(parseColor('"#63d0df80"'), const Color(0x8063D0DF));
    final channels = parseColor('(red: 0.3882353, green: 0.8156863, blue: 0.8745098)')!;
    expect(channels.toARGB32(), 0xFF63D0DF);
    expect(parseColor('oops'), isNull);
  });
}
