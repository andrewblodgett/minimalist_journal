// Sync is tested two ways: the three-way decision as a pure function, and whole
// syncs between real vault folders through a fake GitHub served on 127.0.0.1.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/files.dart';
import 'package:journal/core/github.dart';
import 'package:journal/core/sync.dart';
import 'package:journal/core/sync_plan.dart';
import 'package:journal/core/sync_state.dart';
import 'package:journal/core/tar.dart';
import 'package:journal/core/vault.dart';

import 'fake_github.dart';

const _passphrase = 'a passphrase for the sync tests';

/// Small Argon2id parameters keep tests quick; the format is the same.
crypto.KdfParams _quickKdf() =>
    crypto.KdfParams(salt: crypto.randomBytes(16), memoryKib: 256, iterations: 1, lanes: 1);

Future<UnlockedVault> _create(String root, [String passphrase = _passphrase]) =>
    Vault.create(root, passphrase, kdf: _quickKdf());

Future<UnlockedVault> _unlock(String root) => Vault.open(root).unlock(_passphrase);

Future<List<String>> _bodies(UnlockedVault vault) async =>
    (await vault.loadAll()).entries.map((entry) => entry.body).toList()..sort();

Matcher _syncError(String containing) =>
    throwsA(isA<SyncError>().having((e) => e.message, 'message', contains(containing)));

void main() {
  group('the decision table', () {
    test('blob SHAs match git', () {
      // `printf 'hello\n' | git hash-object --stdin`
      expect(blobSha(utf8.encode('hello\n')), 'ce013625030ba8dba906f756967f9e9ca394464a');
    });

    test('only journal files are synced', () {
      expect(isSyncedPath('vault.json'), isTrue);
      expect(isSyncedPath('settings.json'), isTrue);
      expect(isSyncedPath('forms.sealed'), isTrue);
      expect(isSyncedPath('entries/abc.json'), isTrue);
      expect(isSyncedPath('entries/abc.conflict-1234abcd.json'), isTrue);
      expect(isSyncedPath('.sync_state.json'), isFalse);
      expect(isSyncedPath('README.md'), isFalse);
      expect(isSyncedPath('entries/.abc.json.123.tmp'), isFalse);
      expect(isSyncedPath('settings.json$localConflictSuffix'), isFalse);
    });

    // (here, there, at the last sync) -> what happens to an entry
    const cases = <(String?, String?, String?, String?)>[
      ('a', 'a', null, null), // same on both sides
      ('a', null, null, 'upload'), // new here
      (null, 'a', null, 'download'), // new there
      ('b', 'a', 'a', 'upload'), // edited here
      ('a', 'b', 'a', 'download'), // edited there
      (null, 'a', 'a', 'deleteRemote'), // deleted here
      ('a', null, 'a', 'deleteLocal'), // deleted there
      (null, 'b', 'a', 'download'), // deleted here, edited there: keep the edit
      ('b', null, 'a', 'upload'), // edited here, deleted there: keep the edit
      ('b', 'c', 'a', 'keepBoth'), // edited on both sides
      ('b', 'c', null, 'keepBoth'), // created on both sides with different text
    ];
    for (final (local, remote, base, expected) in cases) {
      test('here $local, there $remote, before $base: ${expected ?? 'nothing'}', () {
        const path = 'entries/x.json';
        Map<String, String?> side(String? sha) => sha == null ? {} : {path: sha};
        final plan = planSync(side(local), side(remote), side(base));
        final decided = {
          'upload': plan.upload,
          'download': plan.download,
          'deleteRemote': plan.deleteRemote,
          'deleteLocal': plan.deleteLocal,
          'keepBoth': plan.keepBoth,
          'keepRemote': plan.keepRemote,
        }.entries.where((e) => e.value.contains(path)).map((e) => e.key);
        expect(decided, expected == null ? isEmpty : [expected]);
      });
    }

    test('a file the app needs is never deleted, only copied back', () {
      for (final path in ['vault.json', 'settings.json', 'forms.sealed']) {
        expect(planSync({path: 'a'}, {}, {path: 'a'}).upload, [path]);
        expect(planSync({}, {path: 'a'}, {path: 'a'}).download, [path]);
      }
      expect(planSync({'prompts.txt': 'a'}, {}, {'prompts.txt': 'a'}).deleteLocal, ['prompts.txt']);
    });

    test('settings edited on both sides keep the remote version', () {
      final plan = planSync({'settings.json': 'b'}, {'settings.json': 'c'}, {'settings.json': 'a'});
      expect(plan.keepRemote, ['settings.json']);
    });
  });

  group('whole syncs', () {
    late FakeGitHub github;
    late String folder;
    final remotes = <GitHubRemote>[];

    setUp(() async {
      github = await FakeGitHub.start();
      folder = Directory.systemTemp.createTempSync('sync-test-').path;
    });

    tearDown(() async {
      for (final remote in remotes) {
        remote.close();
      }
      remotes.clear();
      await github.close();
      Directory(folder).deleteSync(recursive: true);
    });

    GitHubRemote remote({String? token}) {
      final made = github.remote(token: token);
      remotes.add(made);
      return made;
    }

    Future<SyncReport> sync(String root) => syncVault(root, remote());

    Future<UnlockedVault> journalWith(String root, int count) async {
      final vault = await _create(root);
      for (var n = 0; n < count; n++) {
        vault.save(Entry.create(body: 'entry $n'));
      }
      return vault;
    }

    /// As someone with a stolen token could, or a mistake on the website.
    Future<void> deleteOnGitHub(Iterable<String> paths) async {
      final direct = remote();
      final head = (await direct.snapshot()).head;
      await direct.commit(head, {for (final path in paths) path: null}, 'Delete');
    }

    test('the first sync sends everything as one commit', () async {
      final root = '$folder/desktop';
      final vault = await _create(root);
      for (final text in ['one', 'two', 'three']) {
        vault.save(Entry.create(body: text));
      }

      final report = await sync(root);

      expect(report.uploaded, 4); // vault.json and three entries
      final stored = github.files();
      expect(stored, contains('README.md'));
      expect(stored.keys.where((path) => path.startsWith('entries/')), hasLength(3));
      expect(github.commitCount(), 2); // the README that starts the repo, then the sync
      expect((await sync(root)).summary(), 'already up to date');
    });

    test('a second computer gets the whole journal', () async {
      final desktop = '$folder/desktop';
      final vault = await _create(desktop);
      final entry = Entry.create(body: 'written on the desktop');
      vault.save(entry);
      await sync(desktop);

      final laptop = '$folder/laptop';
      await sync(laptop);

      expect((await _unlock(laptop)).load(entry.id).body, 'written on the desktop');
    });

    test('edits and deletions travel both ways', () async {
      final a = '$folder/a', b = '$folder/b';
      final vaultA = await _create(a);
      final keep = Entry.create(body: 'keep me'), drop = Entry.create(body: 'delete me');
      vaultA
        ..save(keep)
        ..save(drop);
      await sync(a);
      await sync(b);
      final vaultB = await _unlock(b);

      vaultB
        ..save(keep.edited('kept, and edited on b'))
        ..delete(drop.id);
      await sync(b);
      final report = await sync(a);

      expect(report.deletedHere, 1);
      expect(vaultA.load(keep.id).body, 'kept, and edited on b');
      expect(File(vaultA.pathFor(drop.id)).existsSync(), isFalse);
    });

    test('an entry deleted elsewhere goes to the trash here', () async {
      final a = '$folder/a', b = '$folder/b';
      final vaultA = await _create(a);
      final entry = Entry.create(body: 'deleted on b');
      vaultA.save(entry);
      await sync(a);
      await sync(b);
      (await _unlock(b)).delete(entry.id);
      await sync(b);
      await sync(a);

      expect(vaultA.entryPaths(), isEmpty);
      expect((await vaultA.loadTrash()).single.entry.body, 'deleted on b');
      expect(github.files().keys.where((path) => path.contains('trash')), isEmpty);
    });

    group('when GitHub lost entries', () {
      test('moving to a new, empty repository sends everything there', () async {
        final root = '$folder/desktop';
        final vault = await journalWith(root, 3);
        await sync(root);
        final other = await FakeGitHub.start('me/another-vault');
        addTearDown(other.close);
        final newRemote = other.remote();
        remotes.add(newRemote);

        await syncVault(root, newRemote);

        expect(vault.entryPaths(), hasLength(3));
        expect(other.files().keys.where(isEntryPath), hasLength(3));
      });

      test('a branch that does not exist yet gets everything', () async {
        final root = '$folder/desktop';
        final vault = await journalWith(root, 3);
        await sync(root);
        final branch = GitHubRemote(github.repo, github.token, branch: 'other', api: github.api);
        remotes.add(branch);

        await syncVault(root, branch);

        expect(vault.entryPaths(), hasLength(3));
        expect(github.files('other').keys.where(isEntryPath), hasLength(3));
      });

      test('a journal that is gone altogether stops the sync, however small', () async {
        final root = '$folder/desktop';
        final vault = await journalWith(root, 1);
        await sync(root);
        await deleteOnGitHub(github.files().keys.toList());

        await expectLater(sync(root), throwsA(isA<EntriesMissing>()));
        expect(Vault.exists(root), isTrue);
        expect(vault.entryPaths(), hasLength(1));
      });

      for (final (choice, left) in [
        (MissingEntries.sendAgain, fewDeletions + 2),
        (MissingEntries.deleteHere, 1),
      ]) {
        test('many missing at once wait for an answer: ${choice.name}', () async {
          final root = '$folder/desktop';
          final vault = await journalWith(root, fewDeletions + 2);
          await sync(root);
          await deleteOnGitHub(github.files().keys.where(isEntryPath).skip(1).toList());

          await expectLater(sync(root), throwsA(isA<EntriesMissing>()));
          expect(vault.entryPaths(), hasLength(fewDeletions + 2));

          await syncVault(root, remote(), missing: choice);
          expect(vault.entryPaths(), hasLength(left));
          expect(github.files().keys.where(isEntryPath), hasLength(left));
          expect((await sync(root)).summary(), 'already up to date');
        });
      }

      test('a base saved before repositories were recorded still counts', () async {
        final root = '$folder/desktop';
        final vault = await journalWith(root, 2);
        await sync(root);
        final state = File('$root/$stateFile');
        final record = jsonDecode(state.readAsStringSync()) as Map<String, Object?>;
        state.writeAsStringSync(jsonEncode(record..remove('remote')));
        final gone = vault.entryPaths().first.split('/').last;
        await deleteOnGitHub(['entries/$gone']);

        expect((await sync(root)).deletedHere, 1);
      });
    });

    test('an entry edited on two devices keeps both versions', () async {
      final a = '$folder/a', b = '$folder/b';
      final vaultA = await _create(a);
      final entry = Entry.create(body: 'the original');
      vaultA.save(entry);
      await sync(a);
      await sync(b);
      final vaultB = await _unlock(b);

      vaultA.save(entry.edited('edited on a'));
      vaultB.save(entry.edited('edited on b'));
      await sync(a);
      final report = await sync(b);

      expect(report.keptBoth, 1);
      expect(await _bodies(vaultB), ['edited on a', 'edited on b']);
      // After b settles the copy into its own entry and syncs, a ends up with both too.
      await sync(b);
      await sync(a);
      expect(await _bodies(await _unlock(a)), ['edited on a', 'edited on b']);
    });

    test('two devices settling the same conflict copy end with one entry each', () async {
      final a = '$folder/a', b = '$folder/b';
      final vaultA = await _create(a);
      final entry = Entry.create(body: 'the original');
      vaultA.save(entry);
      await sync(a);
      await sync(b);
      final vaultB = await _unlock(b);
      vaultA.save(entry.edited('edited on a'));
      vaultB.save(entry.edited('edited on b'));
      await sync(a);
      await sync(b);
      await sync(a); // now both hold the conflict copy

      await vaultA.loadAll(); // each device settles the copy before syncing again
      await vaultB.loadAll();
      for (var round = 0; round < 2; round++) {
        await sync(a);
        await sync(b);
      }

      for (final vault in [vaultA, vaultB]) {
        expect(await _bodies(vault), ['edited on a', 'edited on b']);
      }
    });

    test('a settings conflict sets the local version aside', () async {
      final a = '$folder/a', b = '$folder/b';
      await _create(a);
      File('$a/settings.json').writeAsStringSync(jsonEncode({'theme': 'black'}));
      await sync(a);
      await sync(b);

      File('$a/settings.json').writeAsStringSync(jsonEncode({'theme': 'paper'}));
      File('$b/settings.json').writeAsStringSync(jsonEncode({'theme': 'dim'}));
      await sync(a);
      final report = await sync(b);

      expect(jsonDecode(File('$b/settings.json').readAsStringSync())['theme'], 'paper');
      final aside = File('$b/settings.json$localConflictSuffix');
      expect(jsonDecode(aside.readAsStringSync())['theme'], 'dim');
      expect(report.setAside, ['settings.json$localConflictSuffix']);
    });

    test('a push from elsewhere in the middle of a sync is retried', () async {
      final root = '$folder/desktop';
      final vault = await _create(root);
      await sync(root);
      vault.save(Entry.create(body: 'from the desktop'));
      github.beforeRefUpdate = () => github.pushDirectly('entries/phone.json', utf8.encode('{}'));

      final report = await sync(root);

      expect(report.uploaded, 1);
      expect(github.files(), contains('entries/phone.json'));
      expect(File('$root/entries/phone.json').existsSync(), isTrue);
    });

    test('a repository holding another journal is refused', () async {
      final mine = '$folder/mine', theirs = '$folder/theirs';
      await _create(theirs, "someone else's passphrase");
      await sync(theirs);
      await _create(mine);
      final before = github.refs['main'];

      await expectLater(sync(mine), _syncError('different journal'));
      expect(github.refs['main'], before);
    });

    test('being offline changes nothing', () async {
      final root = '$folder/desktop';
      await _create(root);
      // Nothing listens on the discard port.
      final unreachable = GitHubRemote(
        github.repo,
        github.token,
        api: Uri.parse('http://127.0.0.1:9'),
      );
      remotes.add(unreachable);

      await expectLater(syncVault(root, unreachable), throwsA(isA<Offline>()));
      expect(File('$root/$stateFile').existsSync(), isFalse);
    });

    test('an answer that stops halfway is given up on', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response
          ..contentLength = 1000
          ..write('{"object"');
        await request.response.flush(); // and nothing after it
      });
      final stalling = GitHubRemote(
        github.repo,
        github.token,
        api: Uri.parse('http://127.0.0.1:${server.port}'),
        patience: const Duration(milliseconds: 200),
      );
      remotes.add(stalling);

      await expectLater(stalling.snapshot(), throwsA(isA<Offline>()));
    });

    test("a network's sign-in page is not mistaken for GitHub", () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) => (request.response..write('<html>Sign in</html>')).close());
      final portal = GitHubRemote(
        github.repo,
        github.token,
        api: Uri.parse('http://127.0.0.1:${server.port}'),
      );
      remotes.add(portal);

      await expectLater(portal.snapshot(), _syncError('sign in'));
    });

    test('a bad token and a public repository are explained', () async {
      await expectLater(remote(token: 'wrong').checkAccess(), _syncError('refused the token'));
      github.private = false;
      await expectLater(remote().checkAccess(), _syncError('public'));
    });

    test('a local edit made during a sync is not overwritten', () async {
      final a = '$folder/a', b = '$folder/b';
      final vaultA = await _create(a);
      final entry = Entry.create(body: 'v1');
      vaultA.save(entry);
      await sync(a);
      await sync(b);
      final vaultB = await _unlock(b);
      vaultB.save(entry.edited('v2 from b'));
      await sync(b);

      // While a is downloading, after it has looked at its files, its editor
      // autosaves again.
      github.whileFetchingBlob = () => vaultA.save(entry.edited('v3 typed on a during the sync'));
      await sync(a);

      expect(vaultA.load(entry.id).body, 'v3 typed on a during the sync');
      await sync(a); // the next sync sends that edit
      await sync(b);
      expect(vaultB.load(entry.id).body, 'v3 typed on a during the sync');
    });

    group('many files at once', () {
      const many = treeBatchFiles + 50;

      Future<List<Entry>> journalWithManyEntries(String root, [int count = many]) async {
        final vault = await _create(root);
        final entries = [for (var n = 0; n < count; n++) Entry.create(body: 'entry number $n')];
        entries.forEach(vault.save);
        return entries;
      }

      test('a big first sync takes a handful of requests', () async {
        final root = '$folder/desktop';
        await journalWithManyEntries(root);

        final report = await sync(root);

        expect(report.uploaded, many + 1); // and vault.json
        expect(github.writes(), [
          'PUT /contents/README.md', // an empty repository needs one file first
          'POST /git/trees', // the first batch of files
          'POST /git/trees', // the rest
          'POST /git/commits',
          'PATCH /git/refs/heads/main',
        ]);
        expect(github.files().keys.where((path) => path.startsWith('entries/')), hasLength(many));
      });

      test('a new computer fetches a big journal in one download', () async {
        final entries = await journalWithManyEntries('$folder/desktop');
        await sync('$folder/desktop');
        github.requests.clear();

        await sync('$folder/laptop');

        expect(github.requests, contains('GET download host'));
        expect(github.requests.where((request) => request.contains('/git/blobs/')), isEmpty);
        expect(github.tokenSentToDownloadHost, isFalse);
        final laptop = await _unlock('$folder/laptop');
        expect(
          (await laptop.loadAll()).entries.map((entry) => entry.id).toSet(),
          entries.map((entry) => entry.id).toSet(),
        );
      });

      test('a file that differs in the tarball is fetched on its own', () async {
        final entries = await journalWithManyEntries('$folder/desktop');
        await sync('$folder/desktop');
        github
          ..tamperedInTarball = {'entries/${entries.first.id}.json'}
          ..requests.clear();

        await sync('$folder/laptop');

        expect(github.requests.where((request) => request.contains('/git/blobs/')), hasLength(1));
        final laptop = await _unlock('$folder/laptop');
        expect(laptop.load(entries.first.id).body, 'entry number 0');
      });

      test('the branch moves only if GitHub holds exactly what was sent', () async {
        final root = '$folder/desktop';
        await journalWithManyEntries(root, 3);
        github.alterInlineContent = true;

        await expectLater(sync(root), _syncError('differently'));
        expect(github.commitCount(), 1); // only the README that starts the repository
        expect(File('$root/$stateFile').existsSync(), isFalse);
      });

      test('a rate-limited sync changes nothing here', () async {
        final root = '$folder/desktop';
        await journalWithManyEntries(root, 3);
        github.answerEverything = (403, 'You have exceeded a secondary rate limit.');

        await expectLater(sync(root), _syncError('slow down'));
        expect(File('$root/$stateFile').existsSync(), isFalse);
      });
    });

    test('a file that is not text still travels', () async {
      final root = '$folder/desktop';
      await _create(root);
      File('$root/prompts.txt').writeAsBytesSync([0xff, 0xfe, ...utf8.encode(' not UTF-8')]);

      await sync(root);

      expect(github.writes().where((request) => request == 'POST /git/blobs'), hasLength(1));
      expect(github.files()['prompts.txt'], [0xff, 0xfe, ...utf8.encode(' not UTF-8')]);
    });

    const limits = [
      (403, 'You have exceeded a secondary rate limit.', slowDown),
      (403, 'API rate limit exceeded for user.', slowDown),
      (429, 'Too many requests.', slowDown),
      (403, 'Resource not accessible by personal access token', 'cannot write'),
    ];
    for (final (status, message, expected) in limits) {
      test(
        '"$message" ($status) is reported as ${expected == slowDown ? 'a limit' : 'a permission'}',
        () async {
          github.answerEverything = (status, message);
          await expectLater(remote().snapshot(), _syncError(expected));
        },
      );
    }
  });

  group('reading git archives', () {
    test('reads plain, prefixed and pax-named members of a real git archive', () {
      // Made with `git archive --format=tar --prefix=me-journal-vault-abc1234/ HEAD | gzip`,
      // which is how GitHub builds tarballs.
      final members = {
        for (final (name, data) in readTarGz(
          File('test/data/git_archive.tar.gz').readAsBytesSync(),
        ))
          name: utf8.decode(data),
      };
      const folder = 'me-journal-vault-abc1234';
      expect(members['$folder/entries/short.json'], 'short\n');
      expect(members['$folder/empty.txt'], '');
      expect(
        members['$folder/a-folder-whose-name-is-deliberately-long-enough/'
            'to-push-the-whole-path-past-one-hundred-characters/file.json'],
        'long\n',
      );
      expect(members['$folder/entries/${'n' * 120}.json'], 'pax\n');
      expect(members, hasLength(4)); // folders and git's own headers are not files
    });
  });
}
