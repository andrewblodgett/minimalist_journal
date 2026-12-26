import 'dart:io';

import 'package:cosmic_kit/cosmic_kit.dart';

/// The text of a file of the dark theme in fixtures/dark, which is laid out
/// and valued as COSMIC wrote it (theme version 2).
String? darkThemeFile(String name) {
  final file = File('test/fixtures/dark/$name');
  return file.existsSync() ? file.readAsStringSync() : null;
}

final darkTheme = DesktopTheme.parse(isDark: true, read: darkThemeFile);

/// The dark theme with the files in [changes] in place of its own.
DesktopTheme darkThemeWith(Map<String, String?> changes, {bool isDark = true}) =>
    DesktopTheme.parse(
      isDark: isDark,
      read: (name) => changes.containsKey(name) ? changes[name] : darkThemeFile(name),
    );
