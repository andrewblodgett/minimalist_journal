/// Everything the desktop app knows about the journal: where it is, whether it
/// is unlocked, its entries, settings and tracker form, where you are, and sync.
///
/// Writing never needs the passphrase: saving seals an entry to the journal's
/// public key. Unlocking is needed to read entries (the sidebar, the Numbers
/// page) and the tracker form.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/config.dart';
import '../core/crypto.dart' as crypto;
import '../core/dates.dart';
import '../core/entry.dart';
import '../core/forms.dart';
import '../core/geo.dart';
import '../core/moment.dart';
import '../core/prompts.dart';
import '../core/settings.dart';
import '../core/sync.dart';
import '../core/vault.dart';
import '../platform/keychain.dart' as keychain;
import '../platform/location.dart';

const syncEvery = Duration(minutes: 15);

/// How long after the last save sync waits, so a burst of autosaves is one sync.
const syncAfterSaving = Duration(minutes: 1);

/// How long closing the window waits for a last sync.
const syncOnCloseLimit = Duration(seconds: 6);

/// How far from home a fix must be before the app asks whether you moved.
const movedAwayKm = 25.0;

/// How recent a phone's GPS fix must be to count as where you are now.
const recentPhoneFix = Duration(days: 3);

/// An environment variable that supplies the sync token on a computer without a
/// keychain.
const tokenVariable = 'JOURNAL_GITHUB_TOKEN';

class Journal extends ChangeNotifier {
  Journal({
    required this.places,
    required this.bundledPrompts,
    Map<String, String>? environment,
    this.whereAmI = geoclueLocation,
    this.remoteFor = GitHubRemote.new,
  }) : _environment = environment ?? Platform.environment,
       config = loadConfig(places) {
    final root = this.root;
    vault = Vault.exists(root) ? Vault.open(root) : null;
    settings = loadSettings(root);
    prompts = loadPrompts(root, bundledPrompts);
  }

  final Places places;
  final String bundledPrompts;

  /// Asks the location service where this computer is (GeoClue, unless a test
  /// says otherwise).
  final Future<Location?> Function() whereAmI;

  /// How to reach the repository to sync with (tests give a stand-in).
  final GitHubRemote Function(String repo, String token, {String branch}) remoteFor;
  final Map<String, String> _environment;

  Config config;
  String get root => config.vaultRoot(places);

  /// Null until a journal exists here (first launch, or a new computer before
  /// its first sync).
  Vault? vault;

  /// Null while locked.
  UnlockedVault? unlocked;
  bool get isLocked => unlocked == null;

  /// Newest first; empty while locked.
  List<Entry> entries = const [];

  /// Entry files that could not be decrypted.
  List<String> unreadable = const [];

  late Settings settings;
  late List<String> prompts;

  /// The tracker form; empty while locked, since it is encrypted.
  TrackerForm form = const TrackerForm();

  // --- creating and unlocking ---

  /// Start a new journal here.
  Future<void> create(String passphrase) async {
    final created = await Vault.create(root, passphrase);
    vault = Vault.open(root);
    saveSettings(root, settings);
    await _finishUnlock(created);
  }

  /// Unlock with the key this computer remembers, if it does. Answers whether
  /// it worked.
  Future<bool> unlockWithRemembered() async {
    final vault = this.vault;
    if (vault == null || !isLocked) return !isLocked;
    final seed = await keychain.recallSeed(vault.fingerprint);
    if (seed == null) return false;
    try {
      await _finishUnlock(vault.unlockWithSeed(seed));
      return true;
    } on crypto.DecryptionError {
      await keychain.forgetSeed(vault.fingerprint); // it belongs to another journal
      return false;
    }
  }

  /// Throws [crypto.WrongPassphrase].
  Future<void> unlock(String passphrase, {bool remember = false}) async {
    final opened = await vault!.unlock(passphrase);
    if (remember) await keychain.rememberSeed(opened.fingerprint, opened.seed);
    await _finishUnlock(opened);
  }

  /// Forget the key until the next unlock. Writing still works.
  void lock() {
    unlocked = null;
    entries = const [];
    unreadable = const [];
    form = const TrackerForm();
    notifyListeners();
  }

  Future<bool> get remembersKey async =>
      vault != null && await keychain.recallSeed(vault!.fingerprint) != null;

  /// Answers false when no keyring would keep the key.
  Future<bool> setRemembered(bool remember) async {
    final opened = unlocked;
    if (opened == null) return false;
    if (remember) return keychain.rememberSeed(opened.fingerprint, opened.seed);
    await keychain.forgetSeed(opened.fingerprint);
    return true;
  }

  Future<void> changePassphrase(String passphrase) async {
    await unlocked!.changePassphrase(passphrase);
    vault = Vault.open(root);
    _savesMade++;
    _scheduleSync(soon: true);
    notifyListeners();
  }

  Future<void> _finishUnlock(UnlockedVault opened) async {
    opened.cachePath = '${places.cache}/unlock-${opened.fingerprint}.sealed';
    unlocked = opened;
    _loadForm();
    await reload();
  }

  /// Read the entries again, after a sync or an import.
  Future<void> reload() async {
    final opened = unlocked;
    if (opened == null) return;
    final result = await opened.loadAll();
    if (isLocked) return; // locked while they were being read
    entries = result.entries;
    unreadable = result.unreadable;
    notifyListeners();
  }

  void _loadForm() {
    final opened = unlocked;
    if (opened == null) return;
    try {
      form = loadForm(root, formsKeyFromSeed(opened.seed));
    } on crypto.DecryptionError {
      form = const TrackerForm();
    }
  }

  // --- changes made here ---

  /// Keep the list in step with what the editor wrote.
  void entrySaved(Entry entry) {
    _savesMade++;
    if (!isLocked) {
      entries = [
        for (final e in entries)
          if (e.id != entry.id) e,
        entry,
      ]..sort((a, b) => b.created.compareTo(a.created));
    }
    _scheduleSync();
    notifyListeners();
  }

  void entryDeleted(String id) {
    vault?.delete(id);
    entries = [
      for (final e in entries)
        if (e.id != id) e,
    ];
    _savesMade++;
    _scheduleSync();
    notifyListeners();
  }

  void changeSettings(Settings changed) {
    settings = changed.clamped();
    if (Directory(root).existsSync()) {
      saveSettings(root, settings);
      _savesMade++;
      _scheduleSync();
    }
    notifyListeners();
  }

  void changeForm(TrackerForm changed) {
    final opened = unlocked;
    if (opened == null) return;
    form = changed;
    saveForm(root, formsKeyFromSeed(opened.seed), changed);
    _savesMade++;
    _scheduleSync();
    notifyListeners();
  }

  void changeConfig(Config changed) {
    config = changed;
    saveConfig(places, changed);
    notifyListeners();
  }

  // --- where you are ---

  /// Where to stamp a new entry: GeoClue's answer, else the home spot, else
  /// nothing. A GeoClue fix also tells whether you seem to have moved.
  Future<Location?> locate() async {
    final fix = await whereAmI();
    if (fix != null) _compareWithHome(fix);
    return fix ?? config.home?.withSource(Location.home);
  }

  /// How far from home you seem to be, when that is over [movedAwayKm] and you
  /// have not said "not now".
  double? get awayFromHomeKm => _awayFromHomeKm;
  double? _awayFromHomeKm;
  Location? _seenAway;

  void _compareWithHome(Location here) {
    final home = config.home;
    if (home == null) return;
    final away = distanceKm(home, here);
    if (away > movedAwayKm) {
      _awayFromHomeKm = away;
      _seenAway = here;
      notifyListeners();
    }
  }

  /// A synced phone entry with a recent GPS fix is as good as GeoClue.
  void _checkPhoneFixes() {
    final cutoff = DateTime.now().toUtc().subtract(recentPhoneFix);
    for (final entry in entries) {
      if (entry.created.utc.isBefore(cutoff)) break; // newest first
      final fix = entry.location;
      if (fix != null && fix.source == Location.gps) {
        _compareWithHome(fix);
        return;
      }
    }
  }

  void moveHomeHere() {
    final here = _seenAway;
    if (here != null) {
      changeConfig(
        config.copyWith(
          home: Location(lat: here.lat, lon: here.lon, source: Location.manual),
        ),
      );
    }
    notMovedHome();
  }

  void notMovedHome() {
    _awayFromHomeKm = null;
    notifyListeners();
  }

  void setHome(Location? home) {
    changeConfig(
      home == null
          ? Config(
              vaultPath: config.vaultPath,
              syncRepo: config.syncRepo,
              syncBranch: config.syncBranch,
            )
          : config.copyWith(home: home),
    );
  }

  /// Give every entry stamped "home" between the days [from] and [to]
  /// (inclusive) the spot [spot]. Answers how many changed.
  int moveHomeStamped(DateTime from, DateTime to, Location spot) {
    final opened = unlocked;
    if (opened == null) return 0;
    var moved = 0;
    for (final entry in entries) {
      final wall = entry.created.wall;
      final day = DateTime.utc(wall.year, wall.month, wall.day);
      final stampedHome = entry.location?.source == Location.home;
      if (!stampedHome || day.isBefore(from) || day.isAfter(to)) continue;
      opened.save(entry.copyWith(location: spot.withSource(Location.home)));
      moved++;
    }
    if (moved > 0) {
      _savesMade++;
      _scheduleSync();
      unawaited(reload());
    }
    return moved;
  }

  // --- sync ---

  bool get syncConfigured => config.syncing;

  /// "synced 9:14", "syncing", "offline", or why it failed; empty when sync is
  /// not set up.
  String get syncStatus => _syncStatus;
  String _syncStatus = '';
  bool get syncFailed => _syncFailed;
  bool _syncFailed = false;

  bool _syncing = false;
  int _savesMade = 0;
  int _savesSynced = 0;
  bool get unsyncedChanges => _savesMade != _savesSynced;
  Timer? _syncSoon;
  Timer? _syncTimer;

  /// Start syncing in the background: now, every [syncEvery], and shortly
  /// after each save.
  void startSyncing() {
    _syncTimer?.cancel();
    if (!syncConfigured) return;
    _syncTimer = Timer.periodic(syncEvery, (_) => syncNow());
    unawaited(syncNow());
  }

  void _scheduleSync({bool soon = false}) {
    if (!syncConfigured) return;
    _syncSoon?.cancel();
    _syncSoon = Timer(soon ? Duration.zero : syncAfterSaving, syncNow);
  }

  Future<String?> _token() async =>
      _environment[tokenVariable] ?? await keychain.loadToken(config.syncRepo);

  Future<void> syncNow() async {
    if (!syncConfigured || _syncing) return;
    _syncing = true;
    final savesIncluded = _savesMade;
    _setSyncStatus('syncing', failed: false);
    GitHubRemote? remote;
    try {
      final token = await _token();
      if (token == null) {
        throw const SyncError('No GitHub token is stored for sync. Set one in Settings.');
      }
      remote = remoteFor(config.syncRepo, token, branch: config.syncBranch);
      final report = await syncVault(root, remote);
      _savesSynced = savesIncluded;
      await _takeIn(report);
      _setSyncStatus('synced ${clockTime(Moment.now().wall)}', failed: false);
    } on Offline {
      _setSyncStatus('offline', failed: false);
    } on SyncError catch (error) {
      _setSyncStatus(error.message, failed: true);
    } on FileSystemException catch (error) {
      _setSyncStatus('Sync could not write ${error.path}.', failed: true);
    } catch (error) {
      // Nothing may leave the status at "syncing", as if it were still going.
      _setSyncStatus('Sync failed: $error', failed: true);
    } finally {
      remote?.close();
      _syncing = false;
    }
  }

  /// Let a running sync finish, then send what it did not include, within
  /// [syncOnCloseLimit].
  Future<void> syncBeforeClosing() async {
    if (!syncConfigured) return;
    Future<void> finish() async {
      while (_syncing) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (unsyncedChanges) await syncNow();
    }

    await finish().timeout(syncOnCloseLimit, onTimeout: () {});
  }

  /// Refresh whatever a sync changed underneath the app.
  Future<void> _takeIn(SyncReport report) async {
    if ((report.downloaded.contains(headerFile) || vault == null) && Vault.exists(root)) {
      final fresh = Vault.open(root);
      vault = fresh;
      final opened = unlocked;
      if (opened != null) {
        // A passphrase changed elsewhere: same key, newly wrapped.
        final cache = opened.cachePath;
        unlocked = fresh.unlockWithSeed(opened.seed)..cachePath = cache;
      }
    }
    if (report.downloaded.contains(settingsFile)) settings = loadSettings(root);
    if (report.downloaded.contains(promptsFile)) prompts = loadPrompts(root, bundledPrompts);
    if (report.downloaded.contains(formsFile)) _loadForm();
    if (report.changedEntriesHere) {
      await reload();
      _checkPhoneFixes();
    }
    notifyListeners();
  }

  void _setSyncStatus(String status, {required bool failed}) {
    _syncStatus = status;
    _syncFailed = failed;
    notifyListeners();
  }

  /// Set up sync with a repository and token: checks access first, and
  /// throws [SyncError] if the repository will not do.
  Future<void> connectSync(String repo, String token, {String branch = 'main'}) async {
    final remote = remoteFor(repo, token, branch: branch);
    try {
      await remote.checkAccess();
    } finally {
      remote.close();
    }
    if (!await keychain.storeToken(repo, token)) {
      throw const SyncError(
        'The token could not be kept in the keychain. Is a keyring (GNOME Keyring, KWallet) running?',
      );
    }
    changeConfig(config.copyWith(syncRepo: repo, syncBranch: branch));
    startSyncing();
  }

  Future<void> disconnectSync() async {
    await keychain.forgetToken(config.syncRepo);
    _syncTimer?.cancel();
    _syncSoon?.cancel();
    changeConfig(config.withoutSync());
    _setSyncStatus('', failed: false);
  }

  /// The token sync uses, for writing a pairing file.
  Future<String?> syncToken() => _token();

  @override
  void dispose() {
    _syncTimer?.cancel();
    _syncSoon?.cancel();
    super.dispose();
  }
}
