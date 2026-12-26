/// Following the COSMIC desktop's theme as it changes: its files are read at
/// startup and again whenever COSMIC writes them.
///
/// COSMIC keeps each setting in a file of its own, at
/// `~/.config/cosmic/<id>/v<version>/<key>`, falling back to the system's
/// defaults under /usr/share/cosmic.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'cosmic_theme.dart';
import 'ron.dart';

const _modeId = 'com.system76.CosmicTheme.Mode';
const _darkId = 'com.system76.CosmicTheme.Dark';
const _lightId = 'com.system76.CosmicTheme.Light';

/// Where the headers' size is kept, and the fonts were before they became part
/// of the theme.
const _toolkitId = 'com.system76.CosmicTk';

/// How long after a change to wait for the rest: COSMIC writes a theme as
/// several files, one after another.
const _settle = Duration(milliseconds: 150);

class DesktopThemeWatcher extends ChangeNotifier {
  /// Reads from [configHome]/cosmic, falling back to [dataDirs]/cosmic for
  /// what the user has not changed.
  DesktopThemeWatcher({required String this.configHome, required this.dataDirs}) {
    _theme = _read();
  }

  /// The user's config folder and the system's data folders, from the
  /// environment as the XDG spec defines them. Knows nothing except on Linux.
  factory DesktopThemeWatcher.standard() {
    if (!Platform.isLinux) return DesktopThemeWatcher.fixed(DesktopTheme.unknown);
    final env = Platform.environment;
    final dataDirs = (env['XDG_DATA_DIRS'] ?? '').split(':').where((dir) => dir.isNotEmpty);
    return DesktopThemeWatcher(
      configHome: env['XDG_CONFIG_HOME'] ?? '${env['HOME']}/.config',
      dataDirs: dataDirs.isEmpty ? const ['/usr/local/share', '/usr/share'] : dataDirs.toList(),
    );
  }

  /// One that always gives [theme] (tests, the gallery, a phone).
  DesktopThemeWatcher.fixed(DesktopTheme theme)
    : configHome = null,
      dataDirs = const [],
      _theme = theme;

  final String? configHome;
  final List<String> dataDirs;

  DesktopTheme get theme => _theme;
  late DesktopTheme _theme;

  /// The folders being watched, by path.
  final _watching = <String, StreamSubscription<FileSystemEvent>>{};
  Timer? _settling;

  /// Starts noticing changes. Without COSMIC's config folder (another
  /// desktop) there is nothing to watch.
  void watch() {
    if (configHome != null) _watchFolders();
  }

  /// Watches every folder a theme setting can be written in. Folders, not a
  /// recursive watch, which is not dependable on Linux; so a change also
  /// watches any folder that has appeared since (COSMIC makes a config's
  /// folder the first time you change it).
  void _watchFolders() {
    final cosmic = Directory('$configHome/cosmic');
    if (!cosmic.existsSync()) return;
    final folders = [cosmic.path];
    for (final id in [_modeId, _darkId, _lightId, _toolkitId]) {
      final config = Directory('${cosmic.path}/$id');
      if (!config.existsSync()) continue;
      folders.add(config.path);
      for (final version in _versions(config)) {
        folders.add('${config.path}/v$version');
      }
    }
    for (final folder in folders) {
      _watching[folder] ??= Directory(folder).watch().listen(
        (_) => _changed(),
        onError: (Object error) => debugPrint('watching $folder: $error'),
      );
    }
  }

  void _changed() {
    _settling?.cancel();
    _settling = Timer(_settle, () {
      _watchFolders();
      final theme = _read();
      if (theme == _theme) return;
      _theme = theme;
      notifyListeners();
    });
  }

  DesktopTheme _read() {
    final isDark = switch (_file(_modeId, 'is_dark')) {
      final text? => ronBool(text),
      null => null,
    };
    // Each mode has its own theme; with the mode unknown, dark is COSMIC's
    // default.
    final themeId = isDark ?? true ? _darkId : _lightId;
    final theme = DesktopTheme.parse(isDark: isDark, read: (file) => _file(themeId, file));
    String? toolkitFont(String key) => switch (_file(_toolkitId, key)) {
      final text? => parseFontFamily(text),
      null => null,
    };
    return theme.withToolkit(
      interfaceFont: theme.interfaceFont ?? toolkitFont('interface_font'),
      codeFont: theme.codeFont ?? toolkitFont('monospace_font'),
      headerDensity: Density.values
          .asNameMap()[_file(_toolkitId, 'header_size')?.trim().toLowerCase()],
    );
  }

  /// The text of setting [key] of config [id]: the user's, else the system's
  /// default. Null if neither. Only the newest version of a config is read, as
  /// COSMIC leaves the files of older ones behind, out of date.
  String? _file(String id, String key) {
    for (final base in [configHome!, ...dataDirs]) {
      final config = Directory('$base/cosmic/$id');
      final versions = _versions(config);
      if (versions.isEmpty) continue;
      try {
        return File('${config.path}/v${versions.first}/$key').readAsStringSync();
      } on FileSystemException {
        continue; // never changed by the user: the system's default
      }
    }
    return null;
  }

  /// The versions under [folder] (its v1, v2… folders), newest first.
  List<int> _versions(Directory folder) {
    try {
      return [
        for (final entry in folder.listSync())
          if (RegExp(r'/v(\d+)$').firstMatch(entry.path) case final match?) int.parse(match[1]!),
      ]..sort((a, b) => b.compareTo(a));
    } on FileSystemException {
      return const [];
    }
  }

  @override
  void dispose() {
    _settling?.cancel();
    for (final watching in _watching.values) {
      unawaited(watching.cancel());
    }
    super.dispose();
  }
}
