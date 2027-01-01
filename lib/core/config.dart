/// Where things live on this device, and the small per-device configuration file.
///
/// The locations match the Python app's on Linux, so an existing journal, sync
/// setup and config carry over untouched:
///
///     ~/.local/share/minimalist-journal/vault     the journal
///     ~/.local/share/minimalist-journal/fonts     your own fonts
///     ~/.local/share/minimalist-journal/forms-key-…   opens the tracker form while locked
///     ~/.config/minimalist-journal/config.json    this file
///     ~/.cache/minimalist-journal/                the unlock cache
library;

import 'dart:convert';
import 'dart:io';

import 'entry.dart';
import 'files.dart';

const appName = 'minimalist-journal';

/// The three folders the app uses on this device.
class Places {
  const Places({required this.data, required this.config, required this.cache});

  /// Linux's XDG folders (honouring XDG_*_HOME, as the Python app did).
  factory Places.linux([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    final home = env['HOME'] ?? '/tmp';
    String xdg(String name, String fallback) {
      final value = env[name];
      return value != null && value.isNotEmpty ? value : '$home/$fallback';
    }

    return Places(
      data: '${xdg('XDG_DATA_HOME', '.local/share')}/$appName',
      config: '${xdg('XDG_CONFIG_HOME', '.config')}/$appName',
      cache: '${xdg('XDG_CACHE_HOME', '.cache')}/$appName',
    );
  }

  final String data;
  final String config;
  final String cache;

  String get configFile => '$config/config.json';

  /// Drop .ttf or .otf files here to make them selectable in Settings.
  String get userFonts => '$data/fonts';

  /// Where this computer keeps the forms key of the journal with [fingerprint]. Not
  /// beside the configuration, which people share, nor in the journal, which syncs.
  String formsKeyFile(String fingerprint) => '$data/forms-key-$fingerprint';
}

/// Per-device settings that are not part of the journal itself.
class Config {
  const Config({
    this.vaultPath = '',
    this.syncRepo = '',
    this.syncBranch = 'main',
    this.home,
    this.sidebarPinned = false,
    this.lockWhenIdle,
    this.lockOnSleep = false,
  });

  /// Empty means the default location.
  final String vaultPath;

  /// "owner/name" of the private GitHub repo, empty when not syncing.
  final String syncRepo;
  final String syncBranch;

  /// Where this computer is, for entries written when the location service has
  /// no answer. Kept on the device (never synced), since it is your address.
  final Location? home;

  /// Whether the entry sidebar stays beside the text on this screen.
  final bool sidebarPinned;

  /// How long this computer goes unused before the journal locks, or null for
  /// never.
  final Duration? lockWhenIdle;

  /// Whether the journal locks when this computer goes to sleep.
  final bool lockOnSleep;

  String vaultRoot(Places places) {
    final override = Platform.environment['JOURNAL_VAULT'];
    if (override != null && override.isNotEmpty) return override;
    return vaultPath.isNotEmpty ? vaultPath : '${places.data}/vault';
  }

  bool get syncing => syncRepo.isNotEmpty;

  Config copyWith({
    String? vaultPath,
    String? syncRepo,
    String? syncBranch,
    Location? home,
    bool? sidebarPinned,
    bool? lockOnSleep,
  }) => _with(
    vaultPath: vaultPath,
    syncRepo: syncRepo,
    syncBranch: syncBranch,
    home: home ?? this.home,
    sidebarPinned: sidebarPinned,
    lockWhenIdle: lockWhenIdle,
    lockOnSleep: lockOnSleep,
  );

  Config withoutSync() => copyWith(syncRepo: '', syncBranch: 'main');

  Config withoutHome() => _with(home: null, lockWhenIdle: lockWhenIdle);

  Config lockingWhenIdle(Duration? idle) => _with(home: home, lockWhenIdle: idle);

  /// The one place that copies every field. Those that can be null have to be given,
  /// since null cannot mean "as it was" for them.
  Config _with({
    required Location? home,
    required Duration? lockWhenIdle,
    String? vaultPath,
    String? syncRepo,
    String? syncBranch,
    bool? sidebarPinned,
    bool? lockOnSleep,
  }) => Config(
    vaultPath: vaultPath ?? this.vaultPath,
    syncRepo: syncRepo ?? this.syncRepo,
    syncBranch: syncBranch ?? this.syncBranch,
    home: home,
    sidebarPinned: sidebarPinned ?? this.sidebarPinned,
    lockWhenIdle: lockWhenIdle,
    lockOnSleep: lockOnSleep ?? this.lockOnSleep,
  );

  Map<String, Object> toJson() => {
    'vault_path': vaultPath,
    'sync_repo': syncRepo,
    'sync_branch': syncBranch,
    if (home != null) 'home': home!.toJson(),
    'sidebar_pinned': sidebarPinned,
    if (lockWhenIdle != null) 'lock_when_idle_minutes': lockWhenIdle!.inMinutes,
    'lock_on_sleep': lockOnSleep,
  };

  static Config fromJson(Map<String, Object?> json) {
    String text(String key, String fallback) =>
        json[key] is String ? json[key]! as String : fallback;
    return Config(
      vaultPath: text('vault_path', ''),
      syncRepo: text('sync_repo', ''),
      syncBranch: text('sync_branch', 'main'),
      home: Location.fromJson(json['home']),
      sidebarPinned: json['sidebar_pinned'] == true,
      lockWhenIdle: switch (json['lock_when_idle_minutes']) {
        final int minutes when minutes > 0 => Duration(minutes: minutes),
        _ => null,
      },
      lockOnSleep: json['lock_on_sleep'] == true,
    );
  }
}

Config loadConfig(Places places) {
  try {
    final json = jsonDecode(File(places.configFile).readAsStringSync());
    return json is Map<String, Object?> ? Config.fromJson(json) : const Config();
  } on FileSystemException {
    return const Config();
  } on FormatException {
    return const Config();
  }
}

void saveConfig(Places places, Config config) => writeAtomicString(
  places.configFile,
  const JsonEncoder.withIndent('  ').convert(config.toJson()),
);
