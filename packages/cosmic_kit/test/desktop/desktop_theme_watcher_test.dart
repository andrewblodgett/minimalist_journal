import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late String config, system;

  void put(String base, String id, int version, String key, String text) {
    File('$base/cosmic/$id/v$version/$key')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('cosmic_kit');
    config = '${root.path}/config';
    system = '${root.path}/share';
  });

  tearDown(() => root.deleteSync(recursive: true));

  DesktopThemeWatcher watcher() => DesktopThemeWatcher(configHome: config, dataDirs: [system]);

  test('without COSMIC, nothing is known', () {
    expect(watcher().theme, DesktopTheme.unknown);
  });

  test("the user's settings win over the system's, from the newest version", () {
    put(system, 'com.system76.CosmicTheme.Mode', 1, 'is_dark', 'true');
    put(system, 'com.system76.CosmicTheme.Light', 1, 'accent', '(base: "#111111FF")');
    put(
      system,
      'com.system76.CosmicTheme.Light',
      1,
      'corner_radii',
      '(radius_xs: (4.0), radius_s: (8.0), radius_m: (16.0), radius_xl: (160.0))',
    );
    put(config, 'com.system76.CosmicTheme.Mode', 1, 'is_dark', 'false');
    put(config, 'com.system76.CosmicTheme.Light', 1, 'accent', '(base: "#222222FF")');
    put(config, 'com.system76.CosmicTheme.Light', 2, 'accent', '(base: "#333333FF")');

    final theme = watcher().theme;
    expect(theme.isDark, isFalse);
    expect(theme.accent, const Color(0xFF333333));
    // Never changed by the user: the system's default.
    expect(theme.corners, CornerRadii.round);
  });

  test("the headers' size comes from the toolkit's settings", () {
    put(config, 'com.system76.CosmicTk', 1, 'header_size', 'Compact');
    expect(watcher().theme.headerDensity, Density.compact);
  });

  test('a change in COSMIC is noticed', () async {
    put(config, 'com.system76.CosmicTheme.Mode', 1, 'is_dark', 'true');
    put(config, 'com.system76.CosmicTheme.Dark', 1, 'accent', '(base: "#111111FF")');
    final desktop = watcher()..watch();
    addTearDown(desktop.dispose);
    expect(desktop.theme.accent, const Color(0xFF111111));

    final changed = Completer<void>();
    desktop.addListener(() {
      if (!changed.isCompleted) changed.complete();
    });
    put(config, 'com.system76.CosmicTheme.Dark', 1, 'accent', '(base: "#444444FF")');
    await changed.future.timeout(const Duration(seconds: 5));
    expect(desktop.theme.accent, const Color(0xFF444444));
  });

  test('a setting changed for the first time, making its folder, is noticed', () async {
    Directory('$config/cosmic').createSync(recursive: true);
    final desktop = watcher()..watch();
    addTearDown(desktop.dispose);
    expect(desktop.theme.isDark, isNull);

    final changed = Completer<void>();
    desktop.addListener(() {
      if (desktop.theme.isDark == false && !changed.isCompleted) changed.complete();
    });
    put(config, 'com.system76.CosmicTheme.Mode', 1, 'is_dark', 'false');
    await changed.future.timeout(const Duration(seconds: 5));
  });

  test('what an older version of COSMIC left behind is not read', () {
    put(config, 'com.system76.CosmicTheme.Dark', 1, 'accent', '(base: "#111111FF")');
    put(config, 'com.system76.CosmicTheme.Dark', 2, 'spacing', '(space_m: 24)');
    expect(watcher().theme.accent, isNull);
    expect(watcher().theme.density, Density.standard);
  });

  test('the font is found where COSMIC kept it before it was part of the theme', () {
    put(config, 'com.system76.CosmicTk', 1, 'interface_font', '(family: "Fira Sans")');
    expect(watcher().theme.interfaceFont, 'Fira Sans');
    put(config, 'com.system76.CosmicTheme.Dark', 2, 'font', '(family: "Open Sans")');
    expect(watcher().theme.interfaceFont, 'Open Sans');
  });
}
