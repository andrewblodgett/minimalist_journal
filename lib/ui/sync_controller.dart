/// Keeps the journal in step with GitHub in the background, and says how that is
/// going. What a sync does is in core/sync.dart; this decides when.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/config.dart';
import '../core/dates.dart';
import '../core/github.dart';
import '../core/moment.dart';
import '../core/sync.dart';
import '../platform/keychain.dart' as keychain;

const syncEvery = Duration(minutes: 15);

/// How long after the last save sync waits, so a burst of autosaves is one sync.
const syncAfterSaving = Duration(minutes: 1);

/// How long closing the window waits for a last sync.
const syncOnCloseLimit = Duration(seconds: 6);

/// An environment variable that supplies the sync token on a computer without a
/// keychain.
const tokenVariable = 'JOURNAL_GITHUB_TOKEN';

sealed class SyncStatus {
  const SyncStatus();

  /// A few words for the top bar; empty when there is nothing to say.
  String get label;

  /// A sentence or more, for Settings and the tooltip.
  String get detail => '${label[0].toUpperCase()}${label.substring(1)}.';
}

/// Sync is not set up, or has not run yet.
class NeverSynced extends SyncStatus {
  const NeverSynced();
  @override
  String get label => '';
  @override
  String get detail => '';
}

class Syncing extends SyncStatus {
  const Syncing();
  @override
  String get label => 'syncing';
}

class Synced extends SyncStatus {
  const Synced(this.at, {this.setAside = const []});
  final Moment at;

  /// Files set aside because both sides changed them (see [SyncReport.setAside]).
  final List<String> setAside;

  @override
  String get label => 'synced ${clockTime(at.wall)}';

  @override
  String get detail => setAside.isEmpty
      ? super.detail
      : '${super.detail} Another computer changed the same files, and its version was '
            'kept. Yours is in the journal folder: ${setAside.join(', ')}.';
}

class WaitingForNetwork extends SyncStatus {
  const WaitingForNetwork();
  @override
  String get label => 'offline';
}

class SyncFailed extends SyncStatus {
  const SyncFailed(this.detail);
  @override
  String get label => 'sync failed';
  @override
  final String detail;
}

/// Stopped until someone says what to do with the entries GitHub lost (see
/// [MissingEntries]).
class SyncNeedsAnswer extends SyncFailed {
  const SyncNeedsAnswer(super.detail);
}

class SyncController extends ChangeNotifier {
  SyncController({
    required this.root,
    required this.config,
    required this.changeConfig,
    required this.environment,
    required this.beforeSync,
    required this.afterSync,
    this.remoteFor = _gitHub,
  });

  final String Function() root;
  final Config Function() config;
  final void Function(Config) changeConfig;
  final Map<String, String> environment;

  /// Writes out anything still waiting to be saved.
  final void Function() beforeSync;

  /// Takes in whatever the sync changed in the journal folder.
  final Future<void> Function(SyncReport) afterSync;

  /// Makes the client for a repository: GitHub's, unless a test says otherwise.
  final GitHubRemote Function(String repo, String token, String branch) remoteFor;

  static GitHubRemote _gitHub(String repo, String token, String branch) =>
      GitHubRemote(repo, token, branch: branch);

  bool get configured => config().syncing;

  SyncStatus get status => _status;
  SyncStatus _status = const NeverSynced();

  int _changesMade = 0;
  int _changesSynced = 0;
  bool get unsyncedChanges => _changesMade != _changesSynced;

  bool _running = false;
  Timer? _soon;
  Timer? _regularly;

  /// Start syncing in the background: now, every [syncEvery], and shortly
  /// after each change.
  void start() {
    _regularly?.cancel();
    if (!configured) return;
    _regularly = Timer.periodic(syncEvery, (_) => syncNow());
    unawaited(syncNow());
  }

  /// Something in the journal folder changed here.
  void changed({bool urgent = false}) {
    _changesMade++;
    if (!configured) return;
    _soon?.cancel();
    _soon = Timer(urgent ? Duration.zero : syncAfterSaving, syncNow);
  }

  Future<void> syncNow({MissingEntries missing = MissingEntries.askIfMany}) async {
    if (!configured || _running) return;
    _running = true;
    _show(const Syncing());
    try {
      beforeSync();
      final changesIncluded = _changesMade;
      final report = await _sync(missing);
      _changesSynced = changesIncluded;
      await afterSync(report);
      _show(Synced(Moment.now(), setAside: report.setAside));
    } on Offline {
      _show(const WaitingForNetwork());
    } on EntriesMissing catch (error) {
      _show(SyncNeedsAnswer(error.message));
    } on SyncError catch (error) {
      _show(SyncFailed(error.message));
    } on FileSystemException catch (error) {
      _show(SyncFailed('Sync could not read or write ${error.path}.'));
    } catch (error) {
      // Nothing here should be able to leave the bar saying "syncing" for ever.
      _show(SyncFailed('Sync stopped unexpectedly: $error'));
    } finally {
      _running = false;
    }
  }

  Future<SyncReport> _sync(MissingEntries missing) async {
    final token = await this.token();
    if (token == null) {
      throw const SyncError('No GitHub token is stored for sync. Set one in Settings.');
    }
    final remote = remoteFor(config().syncRepo, token, config().syncBranch);
    try {
      return await syncVault(root(), remote, missing: missing);
    } finally {
      remote.close();
    }
  }

  /// Let a running sync finish, then send what it did not include, within
  /// [syncOnCloseLimit].
  Future<void> syncBeforeClosing() async {
    if (!configured) return;
    Future<void> finish() async {
      while (_running) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (unsyncedChanges) await syncNow();
    }

    await finish().timeout(syncOnCloseLimit, onTimeout: () {});
  }

  /// Set up sync with a repository and token: checks access first, and
  /// throws [SyncError] if the repository will not do.
  Future<void> connect(String repo, String token, {String branch = 'main'}) async {
    final remote = remoteFor(repo, token, branch);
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
    changeConfig(config().copyWith(syncRepo: repo, syncBranch: branch));
    start();
  }

  Future<void> disconnect() async {
    await keychain.forgetToken(config().syncRepo);
    _regularly?.cancel();
    _soon?.cancel();
    changeConfig(config().withoutSync());
    _show(const NeverSynced());
  }

  /// The token sync uses, or null when none is stored.
  Future<String?> token() async =>
      environment[tokenVariable] ?? await keychain.loadToken(config().syncRepo);

  void _show(SyncStatus status) {
    if (_disposed) return;
    _status = status;
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _regularly?.cancel();
    _soon?.cancel();
    super.dispose();
  }
}
