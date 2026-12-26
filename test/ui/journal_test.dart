// What the app knows about the journal while other things go on: a sync that
// goes wrong in an unexpected way, and locking while entries are being read.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/config.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/sync.dart';
import 'package:journal/core/vault.dart';
import 'package:journal/ui/journal.dart';

/// Answers with something sync does not expect.
class _GarbledRemote extends GitHubRemote {
  _GarbledRemote(super.repo, super.token);

  @override
  Future<Snapshot> snapshot() async => throw const FormatException('not JSON');
}

void main() {
  late Directory folder;
  late Journal journal;
  late UnlockedVault vault;
  final kdf = crypto.KdfParams(
    salt: crypto.randomBytes(16),
    memoryKib: 256,
    iterations: 1,
    lanes: 1,
  );

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('journal-test-');
    final places = Places(
      data: folder.path,
      config: '${folder.path}/config',
      cache: '${folder.path}/cache',
    );
    saveConfig(places, const Config(syncRepo: 'me/journal'));
    vault = await Vault.create('${folder.path}/vault', 'a passphrase', kdf: kdf);
    vault.save(Entry.create(body: 'private'));
    journal = Journal(
      places: places,
      bundledPrompts: '',
      environment: {tokenVariable: 'a token'},
      remoteFor: (repo, token, {branch = 'main'}) => _GarbledRemote(repo, token),
    );
  });

  tearDown(() {
    journal.dispose();
    folder.deleteSync(recursive: true);
  });

  test('a sync that fails in an unexpected way says so, and the next one runs', () async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final statuses = <String>[];
      void note() => statuses.add(journal.syncStatus);
      journal.addListener(note);
      await journal.syncNow();
      journal.removeListener(note);
      expect(statuses.first, 'syncing');
      expect(journal.syncStatus, 'Sync failed: FormatException: not JSON');
      expect(journal.syncFailed, isTrue);
    }
  });

  test('locking while the entries are being read leaves none in memory', () async {
    await journal.unlock('a passphrase');
    expect(journal.entries, hasLength(1));
    vault.save(Entry.create(body: 'arrived by sync'));
    final reading = journal.reload();
    journal.lock();
    await reading;
    expect(journal.entries, isEmpty);
  });
}
