import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures.dart';

void main() {
  test("by default everything is COSMIC's", () {
    final look = Look(const LookSettings(), desktop: darkTheme, blurred: true);
    expect(look.colors.name, cosmicPaletteName);
    expect(look.background.a, closeTo(0.49, 0.005));
    expect(look.panelBackground.a, closeTo(0.79, 0.005));
    expect(look.type.text.fontFamily, 'Open Sans');
    expect(look.density, Density.compact);
  });

  test('where nothing is blurred, nothing is see-through', () {
    final look = Look(const LookSettings(), desktop: darkTheme);
    expect(look.isGlass, isFalse);
    expect(look.background.a, 1);
    expect(look.panelBackground.a, 1);
  });

  test('on another desktop, a light or dark theme as the desktop is', () {
    Look look({required bool dark}) => Look(const LookSettings(), platformDark: dark);
    expect(look(dark: true).colors.name, defaultDarkTheme);
    expect(look(dark: false).colors.name, defaultLightTheme);
  });

  test('a theme of your own takes its glass, font and density from the settings', () {
    const settings = LookSettings(
      source: LookSource.oneTheme,
      theme: 'forest',
      glassOpacity: 0.7,
      interfaceFont: 'Inter',
      density: Density.spacious,
    );
    final look = Look(
      settings,
      desktop: darkTheme,
      blurred: true,
      fontFallback: (family) => ['$family Ext'],
    );
    expect(look.colors.name, 'forest');
    expect(look.background.a, closeTo(0.7, 0.005));
    expect(look.type.text.fontFamily, 'Inter');
    expect(look.type.text.fontFamilyFallback, ['Inter Ext']);
    expect(look.density, Density.spacious);
  });

  group('glass', () {
    const settings = LookSettings();
    test('goes while maximized, unless COSMIC keeps it', () {
      expect(settings.wantsGlass(darkTheme, maximized: false), isTrue);
      expect(settings.wantsGlass(darkTheme, maximized: true), isFalse);
      final kept = darkThemeWith({'frosted_maximized_apps': 'true'});
      expect(settings.wantsGlass(kept, maximized: true), isTrue);
    });

    test('is off where COSMIC has it off for windows, or has none', () {
      for (final windows in ['false', null]) {
        final theme = darkThemeWith({'frosted_windows': windows});
        expect(settings.wantsGlass(theme, maximized: false), isFalse);
      }
    });

    test('is yours to choose with a theme of your own', () {
      const own = LookSettings(source: LookSource.oneTheme, glass: false);
      expect(own.wantsGlass(darkTheme, maximized: false), isFalse);
      expect(own.copyWith(glass: true).wantsGlass(darkTheme, maximized: true), isTrue);
    });
  });

  test('settings come back from their file as they were', () {
    const settings = LookSettings(
      source: LookSource.oneTheme,
      interfaceSize: 17,
      theme: 'forest',
      accent: 'teal',
      glass: false,
      glassOpacity: 0.7,
      interfaceFont: 'Inter',
      density: Density.compact,
    );
    expect(LookSettings.fromJson(settings.toJson()), settings);
  });

  test("text is the size of COSMIC's own, unless you choose another", () {
    double? size(LookSettings settings, DesktopTheme desktop) =>
        Look(settings, desktop: desktop).type.text.fontSize;
    expect(size(const LookSettings(), darkTheme), 14);
    expect(size(const LookSettings(), DesktopTheme.unknown), 15);
    expect(size(const LookSettings(interfaceSize: 17), darkTheme), 17);
  });

  test('a size saved before it could be COSMIC’s is kept only if it was chosen', () {
    expect(LookSettings.fromJson({'interfaceSize': 16.0}).interfaceSize, desktopSize);
    expect(LookSettings.fromJson({'interfaceSize': 17.0}).interfaceSize, 17);
    expect(LookSettings.fromJson({'textSize': 16.0}).interfaceSize, 16);
  });

  test('settings that make no sense keep their defaults', () {
    const odd = {'source': 'moon', 'theme': 7, 'textSize': 900, 'density': null};
    expect(LookSettings.fromJson(odd), const LookSettings());
    expect(LookSettings.fromJson('garbage'), const LookSettings());
  });
}
