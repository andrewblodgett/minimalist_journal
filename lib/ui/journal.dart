/// Everything the desktop app knows about the journal: where it is, whether it
/// is unlocked, its entries, settings and tracker form, and where you are. Keeping
/// it in step with GitHub is [Journal.sync]'s.
///
/// Writing never needs the passphrase: saving seals an entry to the journal's
/// public key. Unlocking is needed to read entries (the sidebar, the Numbers
/// page) and to change the tracker form. Once it has been unlocked on this computer,
/// the form is shown while locked too.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/config.dart';
import '../core/crypto.dart' as crypto;
import '../core/entry.dart';
import '../core/files.dart';
import '../core/forms.dart';
import '../core/geo.dart';
import '../core/legacy.dart';
import '../core/prompts.dart';
import '../core/settings.dart';
import '../core/sync.dart';
import '../core/trash.dart';
import '../core/vault.dart';
import '../platform/keychain.dart' as keychain;
import '../platform/location.dart';
import 'sync_controller.dart';

/// How long after the last change to the tracker form it is saved, so typing a
/// question is not a save for every letter.
const formSaveDelay = Duration(seconds: 1);

/// How far from home a fix must be before the app asks whether you moved.
const movedAwayKm = 25.0;

/// How recent a phone's GPS fix must be to count as where you are now.
const recentPhoneFix = Duration(days: 3);

class Journal extends ChangeNotifier {
  Journal({
    required this.places,
    required this.bundledPrompts,
    Map<String, String>? environment,
    this.whereAmI = geoclueLocation,
  }) : config = loadConfig(places) {
    sync = SyncController(
      root: () => this.root,
      config: () => config,
      changeConfig: changeConfig,
      environment: environment ?? Platform.environment,
      beforeSync: savePending,
      afterSync: _takeIn,
    );
    final root = this.root;
    _tryToSave(() => emptyOldTrash(root));
    vault = Vault.exists(root) ? Vault.open(root) : null;
    _settings = loadSettings(root);
    prompts = loadPrompts(root, bundledPrompts);
    _loadForm();
  }

  final Places places;
  final String bundledPrompts;

  /// Asks the location service where this computer is (GeoClue, unless a test
  /// says otherwise).
  final Future<Location?> Function() whereAmI;

  late final SyncController sync;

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

  /// The settings in use: the saved ones, or a preview of others.
  Settings get settings => _previewed ?? _settings;
  late Settings _settings;
  Settings? _previewed;
  late List<String> prompts;

  /// The tracker form; empty until the journal is first unlocked on this computer,
  /// which then keeps the key that opens it.
  TrackerForm form = const TrackerForm();

  /// True when the form's file cannot be read. [form] is empty then, and saving
  /// one keeps the damaged file beside the new one.
  bool get formDamaged => _formDamaged;
  bool _formDamaged = false;
  Timer? _formSave;

  /// Why the last thing written here could not be saved, or null when it was.
  String? get saveProblem => _saveProblem;
  String? _saveProblem;

  /// Run [write], which writes to this device's disk. Answers whether it worked;
  /// [saveProblem] says why not.
  bool _tryToSave(void Function() write) {
    try {
      write();
      _saveProblem = null;
      return true;
    } on FileSystemException catch (error) {
      _saveProblem = error.osError?.message ?? error.message;
      notifyListeners();
      return false;
    }
  }

  /// Something in the journal folder changed here: tell sync, and the app.
  void _changed({bool urgent = false}) {
    sync.changed(urgent: urgent);
    notifyListeners();
  }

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
    savePending();
    _formSave = null;
    unlocked = null;
    entries = const [];
    unreadable = const [];
    _loadForm();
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

  /// Throws [crypto.WrongPassphrase] unless [current] is the passphrase now.
  Future<void> changePassphrase({required String current, required String changed}) async {
    final opened = await vault!.unlock(current);
    await opened.changePassphrase(changed);
    _useHeaderOnDisk();
    _changed(urgent: true);
  }

  /// After the key was wrapped anew: the same key, so the journal stays unlocked.
  void _useHeaderOnDisk() {
    final fresh = Vault.open(root);
    vault = fresh;
    final opened = unlocked;
    if (opened != null) {
      unlocked = fresh.unlockWithSeed(opened.seed)..cachePath = opened.cachePath;
    }
  }

  Future<void> _finishUnlock(UnlockedVault opened) async {
    opened.cachePath = '${places.cache}/unlock-${opened.fingerprint}.sealed';
    unlocked = opened;
    _keepFormsKey(opened);
    _loadForm();
    await reload();
  }

  /// Read the entries again, after a sync or an import.
  Future<void> reload() async {
    final opened = unlocked;
    if (opened == null) return;
    final result = await opened.loadAll();
    if (isLocked) return; // locked in the meantime: what was read must not stay
    entries = result.entries;
    unreadable = result.unreadable;
    notifyListeners();
  }

  /// Read the entries in the trash, latest deleted first.
  Future<List<TrashedEntry>> loadTrash() async => await unlocked?.loadTrash() ?? const [];

  Future<void> restore(List<TrashedEntry> trashed) async {
    for (final entry in trashed) {
      vault!.restore(entry.file);
    }
    _changed();
    await reload();
  }

  /// Save what was read from the first version's files, and answer how it went.
  Future<ImportResult> bringIn(LegacyScan scan) async {
    final result = importLegacy(unlocked!, entries, scan);
    _changed();
    await reload();
    return result;
  }

  void deleteForever(TrashedEntry trashed) {
    if (trashed.file.existsSync()) _tryToSave(trashed.file.deleteSync);
  }

  /// The key that opens the tracker form: the unlocked journal's, or the one this
  /// computer kept when the journal was last unlocked.
  List<int>? get _formsKey {
    final opened = unlocked, vault = this.vault;
    if (opened != null) return formsKeyFromSeed(opened.seed);
    return vault == null ? null : recallFormsKey(places.formsKeyFile(vault.fingerprint));
  }

  void _keepFormsKey(UnlockedVault opened) {
    final path = places.formsKeyFile(opened.fingerprint);
    final key = formsKeyFromSeed(opened.seed);
    if (sameBytes(recallFormsKey(path) ?? const [], key)) return;
    try {
      rememberFormsKey(path, key);
    } on FileSystemException {
      // Nothing you wrote is at stake: the form only stays hidden while locked.
    }
  }

  void _loadForm() {
    final key = _formsKey;
    try {
      form = key == null ? const TrackerForm() : loadForm(root, key);
      _formDamaged = false;
    } on crypto.DecryptionError {
      form = const TrackerForm();
      _formDamaged = true;
    }
  }

  // --- changes made here ---

  /// Save an entry the editor has open (see [Vault.saveEdit]). Answers the new
  /// file's blob SHA, or null when it could not be saved ([saveProblem]). The
  /// editor then takes note of it, and calls [entrySaved].
  String? writeEntry(Entry entry, String? onDisk) {
    String? sha;
    _tryToSave(() => sha = vault!.saveEdit(entry, onDisk));
    return sha;
  }

  /// Keep the list in step with what the editor wrote.
  void entrySaved(Entry entry) {
    if (!isLocked) {
      entries = [
        for (final e in entries)
          if (e.id != entry.id) e,
        entry,
      ]..sort((a, b) => b.created.compareTo(a.created));
    }
    _changed();
  }

  /// Move an entry to the trash. Answers whether it worked.
  bool deleteEntry(String id) {
    if (!_tryToSave(() => vault?.delete(id))) return false;
    entries = [
      for (final e in entries)
        if (e.id != id) e,
    ];
    _changed();
    return true;
  }

  void changeSettings(Settings changed) {
    _previewed = null;
    _settings = changed.clamped();
    if (Directory(root).existsSync() && _tryToSave(() => saveSettings(root, _settings))) {
      sync.changed();
    }
    notifyListeners();
  }

  /// Show other settings without saving them, until [endPreview] or the next
  /// [changeSettings].
  void previewSettings(Settings settings) {
    _previewed = settings.clamped();
    notifyListeners();
  }

  void endPreview() {
    if (_previewed == null) return;
    _previewed = null;
    notifyListeners();
  }

  void changeForm(TrackerForm changed) {
    if (isLocked) return;
    form = changed;
    _formSave?.cancel();
    _formSave = Timer(formSaveDelay, savePending);
    notifyListeners();
  }

  /// Write out changes still waiting to be saved: the tracker form's. Answers
  /// whether nothing is waiting any more.
  bool savePending() {
    final opened = unlocked;
    if (_formSave == null || opened == null) return true;
    _formSave!.cancel();
    final saved = _tryToSave(() {
      if (_formDamaged) _setFormAside('.damaged');
      saveForm(root, formsKeyFromSeed(opened.seed), form);
    });
    if (!saved) return false; // still waiting: the next change, or a sync, tries again
    _formSave = null;
    _formDamaged = false;
    _changed();
    return true;
  }

  void _setFormAside(String suffix) {
    final file = File('$root/$formsFile');
    if (file.existsSync()) file.renameSync('${file.path}$suffix');
  }

  void changeConfig(Config changed) {
    config = changed;
    _tryToSave(() => saveConfig(places, changed));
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

  void setHome(Location? home) =>
      changeConfig(home == null ? config.withoutHome() : config.copyWith(home: home));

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
      final right = entry.copyWith(location: spot.withSource(Location.home));
      if (!_tryToSave(() => opened.save(right))) break;
      moved++;
    }
    if (moved > 0) {
      _changed();
      unawaited(reload());
    }
    return moved;
  }

  // --- sync ---

  /// Refresh whatever a sync changed underneath the app.
  Future<void> _takeIn(SyncReport report) async {
    if ((report.downloaded.contains(headerFile) || vault == null) && Vault.exists(root)) {
      _useHeaderOnDisk();
    }
    if (report.downloaded.contains(settingsFile)) _settings = loadSettings(root);
    if (report.downloaded.contains(promptsFile)) prompts = loadPrompts(root, bundledPrompts);
    if (report.downloaded.contains(formsFile)) _takeInForm();
    if (report.changedEntriesHere) {
      await reload();
      _checkPhoneFixes();
    }
    notifyListeners();
  }

  /// Another computer's form came in. If this one's was being changed too, sync's
  /// rule for two changed files holds: theirs wins, and ours is set aside.
  void _takeInForm() {
    final opened = unlocked;
    if (_formSave != null && opened != null) {
      _formSave!.cancel();
      _formSave = null;
      final ours = sealForm(formsKeyFromSeed(opened.seed), form);
      _tryToSave(() => writeAtomic('$root/$formsFile$localConflictSuffix', ours));
    }
    _loadForm();
  }

  @override
  void dispose() {
    savePending();
    _formSave?.cancel();
    sync.dispose();
    super.dispose();
  }
}
