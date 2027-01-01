// When the journal syncs, and what it says about it.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/config.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/github.dart';
import 'package:journal/core/sync.dart';
import 'package:journal/core/sync_plan.dart';
import 'package:journal/core/vault.dart';
import 'package:journal/ui/sync_controller.dart';

import '../core/fake_github.dart';
import 'test_app.dart' show passphrase, quickKdf;

void main() {
  late Directory folder;
  late FakeGitHub github;
  late UnlockedVault vault;
  late SyncController sync;
  late Future<void> Function(SyncReport) afterSync;

  SyncController controllerFor(GitHubRemote Function() remote) => SyncController(
    root: () => folder.path,
    config: () => Config(syncRepo: github.repo),
    changeConfig: (_) {},
    environment: {tokenVariable: github.token},
    beforeSync: () {},
    afterSync: (report) => afterSync(report),
    remoteFor: (_, _, _) => remote(),
  );

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('journal-sync-');
    github = await FakeGitHub.start();
    vault = await Vault.create(folder.path, passphrase, kdf: quickKdf);
    afterSync = (_) async {};
    sync = controllerFor(github.remote);
  });

  tearDown(() async {
    sync.dispose();
    await github.close();
    folder.deleteSync(recursive: true);
  });

  /// A synced journal of [count] entries, all of which GitHub then loses.
  Future<void> loseOnGitHub(int count) async {
    for (var i = 0; i < count; i++) {
      vault.save(Entry.create(body: 'Entry $i.'));
    }
    await sync.syncNow();
    expect(sync.status, isA<Synced>());
    github.deleteDirectly(github.files().keys.where(isEntryPath).toList());
  }

  int entriesHere() => Directory(vault.entriesPath).listSync().length;

  test('entries saved are unsynced until a sync sends them', () async {
    vault.save(Entry.create(body: 'Hello.'));
    sync.changed();
    expect(sync.unsyncedChanges, isTrue);
    await sync.syncNow();
    expect(sync.unsyncedChanges, isFalse);
    expect(sync.status, isA<Synced>());
  });

  test('without a network it says so and waits', () async {
    final offline = controllerFor(
      () => GitHubRemote(github.repo, github.token, api: Uri.parse('http://127.0.0.1:9')),
    );
    addTearDown(offline.dispose);
    await offline.syncNow();
    expect(offline.status, isA<WaitingForNetwork>());
  });

  test('a failure nobody foresaw does not leave it syncing for ever', () async {
    afterSync = (_) => throw StateError('unforeseen');
    await sync.syncNow();
    expect(sync.status, isA<SyncFailed>());
    afterSync = (_) async {};
    await sync.syncNow();
    expect(sync.status, isA<Synced>());
  });

  test('when GitHub lost many entries it asks, and sending them again is an answer', () async {
    await loseOnGitHub(8);
    await sync.syncNow();
    expect(sync.status, isA<SyncNeedsAnswer>());
    expect(entriesHere(), 8);

    await sync.syncNow(missing: MissingEntries.sendAgain);
    expect(sync.status, isA<Synced>());
    expect(entriesHere(), 8);
    expect(github.files().keys.where(isEntryPath), hasLength(8));
  });

  test('so is deleting them here too', () async {
    await loseOnGitHub(8);
    await sync.syncNow();
    await sync.syncNow(missing: MissingEntries.deleteHere);
    expect(sync.status, isA<Synced>());
    expect(entriesHere(), 0);
    expect((await vault.loadTrash()).length, 8);
  });
}
