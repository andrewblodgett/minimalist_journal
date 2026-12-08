// Capture end to end: a phone pairs, writes, and sends; the computer syncs and
// can read what the phone wrote; the phone itself never holds anything readable.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/capture.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/settings.dart';
import 'package:journal/core/sync.dart';
import 'package:journal/core/vault.dart';

import 'fake_github.dart';

const _passphrase = 'a passphrase for the capture tests';

crypto.KdfParams _quickKdf() =>
    crypto.KdfParams(salt: crypto.randomBytes(16), memoryKib: 256, iterations: 1, lanes: 1);

Matcher _syncError(String containing) =>
    throwsA(isA<SyncError>().having((e) => e.message, 'message', contains(containing)));

List<int> _pairingRecord(Map<String, Object?> changes) => utf8.encode(
  jsonEncode({
    'kind': pairingKind,
    'version': pairingVersion,
    'repo': 'me/vault',
    'branch': 'main',
    'token': 't',
    'public_key': crypto.b64encode(List.filled(crypto.publicKeySize, 1)),
    'forms_key': crypto.b64encode(List.filled(32, 2)),
    ...changes,
  }),
);

void main() {
  late FakeGitHub github;
  late String folder;
  late UnlockedVault desktop;
  late CaptureStore phone;
  final remotes = <GitHubRemote>[];

  GitHubRemote remote() {
    final made = github.remote();
    remotes.add(made);
    return made;
  }

  final form = TrackerForm([
    TrackerField.create('took meds', FieldKind.checkbox),
    TrackerField.create('mood', FieldKind.scale),
  ]);

  setUp(() async {
    github = await FakeGitHub.start();
    folder = Directory.systemTemp.createTempSync('capture-test-').path;

    // A computer with a journal, already synced to the repository.
    desktop = await Vault.create('$folder/desktop', _passphrase, kdf: _quickKdf());
    desktop.save(Entry.create(body: 'written on the computer'));
    saveSettings(desktop.root, const Settings(theme: 'paper'));
    saveForm(desktop.root, formsKeyFromSeed(desktop.seed), form);
    await syncVault(desktop.root, remote());

    phone = CaptureStore('$folder/phone/capture');
    phone.pair(
      Pairing.forJournal(desktop, repo: github.repo, branch: 'main', token: github.token).toJson(),
    );
  });

  tearDown(() async {
    for (final remote in remotes) {
      remote.close();
    }
    remotes.clear();
    await github.close();
    Directory(folder).deleteSync(recursive: true);
  });

  group('pairing', () {
    test('a pairing file round-trips with both keys', () {
      expect(phone.isPaired(), isTrue);
      expect(phone.pairing().publicKey, desktop.publicKey);
      expect(phone.pairing().fingerprint, desktop.fingerprint);
      expect(phone.pairing().formsKey, formsKeyFromSeed(desktop.seed));
    });

    final bad = <String, List<int>>{
      'not JSON': utf8.encode('not json'),
      'another kind of file': utf8.encode('{"kind": "something else"}'),
      'a version-1 file, which had no forms key': _pairingRecord({'version': 1}),
      'a version from the future': _pairingRecord({'version': 99}),
      'a repository name that is not one': _pairingRecord({'repo': 'not a repo'}),
      'a key that is not base64': _pairingRecord({'public_key': '%%% not base64'}),
      'a key of the wrong size': _pairingRecord({'public_key': 'AAAA'}),
      'no forms key': _pairingRecord({'forms_key': null}),
      'no token': _pairingRecord({'token': ''}),
    };
    for (final MapEntry(key: name, value: data) in bad.entries) {
      test('refuses $name', () {
        final store = CaptureStore('$folder/other');
        expect(() => store.pair(data), throwsA(isA<PairingError>()));
        expect(store.isPaired(), isFalse);
      });
    }
  });

  group('writing and sending', () {
    test("the phone's entries reach the computer", () async {
      final entry = Entry.create(body: 'written on the phone');
      phone.saveDraft(entry);
      expect(phone.waiting(), isEmpty); // a draft is not sent while it is being written
      phone.finish(entry.id);
      expect(phone.waiting(), hasLength(1));

      final report = await sendOutbox(phone, remote());

      expect(report.sent, 1);
      expect(phone.waiting(), isEmpty);
      expect(github.files(), contains('$entriesDir/${entry.id}.json'));
      await syncVault(desktop.root, remote());
      expect(desktop.load(entry.id).body, 'written on the phone');
    });

    test('the phone keeps only ciphertext', () {
      phone.saveDraft(Entry.create(body: 'a secret only the computer may read'));
      for (final file in Directory(phone.root).listSync(recursive: true).whereType<File>()) {
        expect(
          utf8.decode(file.readAsBytesSync(), allowMalformed: true),
          isNot(contains('secret')),
        );
      }
    });

    test('the phone downloads settings and the form, never entries', () async {
      await sendOutbox(phone, remote());

      expect(loadSettings(phone.root).theme, 'paper');
      expect(phone.form().active.map((field) => field.label), ['took meds', 'mood']);
      expect(Directory('${phone.root}/$entriesDir').existsSync(), isFalse);
      final names = Directory(phone.root).listSync(recursive: true).map((f) => f.path);
      expect(names.where((name) => name.endsWith(headerFile)), isEmpty);
    });

    test('the form stays encrypted on the phone', () async {
      await sendOutbox(phone, remote());
      final sealed = File('${phone.root}/$formsFile').readAsStringSync();
      expect(sealed, isNot(contains('took meds')));
    });

    test('each autosave replaces the draft', () async {
      final entry = Entry.create(body: 'first words');
      phone
        ..saveDraft(entry)
        ..saveDraft(entry.edited('first words, and more'))
        ..finish(entry.id);
      expect((await sendOutbox(phone, remote())).sent, 1);
    });

    test('drafts left by a closed app are sent', () async {
      phone.saveDraft(Entry.create(body: 'the app was closed mid-sentence'));
      expect(phone.finishLeftoverDrafts(), 1);
      expect((await sendOutbox(phone, remote())).sent, 1);
    });

    test('a discarded draft is never sent', () async {
      final entry = Entry.create(body: 'typed then deleted');
      phone
        ..saveDraft(entry)
        ..discardDraft(entry.id);
      expect(phone.finishLeftoverDrafts(), 0);
      expect((await sendOutbox(phone, remote())).summary(), 'nothing to send');
    });

    test('an entry already sent is not sent again', () async {
      // The app can stop between a send landing and deleting its copies.
      final entry = Entry.create(body: 'sent once');
      phone
        ..saveDraft(entry)
        ..finish(entry.id);
      final staleCopy = File(phone.waiting().single).readAsBytesSync();
      await sendOutbox(phone, remote());
      final commits = github.commitCount();

      File('${phone.outboxDir}/${entry.id}.json').writeAsBytesSync(staleCopy);
      expect((await sendOutbox(phone, remote())).sent, 0);
      expect(github.commitCount(), commits);
      expect(phone.waiting(), isEmpty);
    });

    test('being offline keeps everything waiting', () async {
      final entry = Entry.create(body: 'no signal');
      phone
        ..saveDraft(entry)
        ..finish(entry.id);
      final unreachable = GitHubRemote(
        github.repo,
        github.token,
        api: Uri.parse('http://127.0.0.1:9'),
      );
      remotes.add(unreachable);

      await expectLater(sendOutbox(phone, unreachable), throwsA(isA<Offline>()));
      expect(phone.waiting(), hasLength(1));
    });

    test('a different journal in the repository is refused', () async {
      final other = await Vault.create('$folder/other', 'another journal', kdf: _quickKdf());
      github.pushDirectly(headerFile, File('${other.root}/$headerFile').readAsBytesSync());
      final entry = Entry.create(body: 'must not be sent');
      phone
        ..saveDraft(entry)
        ..finish(entry.id);

      await expectLater(sendOutbox(phone, remote()), _syncError('different journal'));
      expect(phone.waiting(), hasLength(1));
    });

    test('an empty repository is refused', () async {
      final empty = await FakeGitHub.start();
      addTearDown(empty.close);
      final store = CaptureStore('$folder/fresh')
        ..pair(
          Pairing.forJournal(
            desktop,
            repo: empty.repo,
            branch: 'main',
            token: empty.token,
          ).toJson(),
        );
      final emptyRemote = empty.remote();
      remotes.add(emptyRemote);

      await expectLater(sendOutbox(store, emptyRemote), _syncError('no journal yet'));
    });

    test('a push from the computer in the middle of a send is retried', () async {
      final entry = Entry.create(body: 'racing the computer');
      phone
        ..saveDraft(entry)
        ..finish(entry.id);
      github.beforeRefUpdate = () =>
          github.pushDirectly('entries/from-computer.json', utf8.encode('{}'));

      expect((await sendOutbox(phone, remote())).sent, 1);
      expect(
        github.files().keys,
        containsAll(['entries/${entry.id}.json', 'entries/from-computer.json']),
      );
    });
  });
}
