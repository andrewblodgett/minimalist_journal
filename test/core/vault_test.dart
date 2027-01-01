import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/export.dart';
import 'package:journal/core/files.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/core/trash.dart';
import 'package:journal/core/vault.dart';

/// Small Argon2id parameters keep tests quick; the format is the same.
final _quickKdf = crypto.KdfParams(
  salt: crypto.randomBytes(16),
  memoryKib: 256,
  iterations: 1,
  lanes: 1,
);

/// A copy of [source] in a fresh temporary folder, so tests can change it.
String _copyOf(String source) {
  final target = Directory.systemTemp.createTempSync('vault-test-').path;
  for (final file in Directory(source).listSync(recursive: true).whereType<File>()) {
    final relative = file.path.substring(source.length);
    File('$target$relative')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(file.readAsBytesSync());
  }
  return target;
}

void main() {
  group('a journal written by the Python app', () {
    final expected = jsonDecode(
      File('test/data/python_vault.expected.json').readAsStringSync(),
    ) as Map<String, dynamic>;

    test('unlocks with its passphrase and yields the same seed', () async {
      final vault = Vault.open(_copyOf('test/data/python_vault'));
      final unlocked = await vault.unlock(expected['passphrase'] as String);
      final hex = unlocked.seed.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      expect(hex, expected['seed']);
      await expectLater(vault.unlock('wrong'), throwsA(isA<crypto.WrongPassphrase>()));
    });

    test('opens every entry exactly, and settles its conflict copy like Python', () async {
      final root = _copyOf('test/data/python_vault');
      final unlocked = await Vault.open(root).unlock(expected['passphrase'] as String);
      final result = await unlocked.loadAll();
      expect(result.unreadable, isEmpty);

      final byId = {for (final entry in result.entries) entry.id: entry};
      for (final record in (expected['entries'] as List).cast<Map<String, dynamic>>()) {
        final entry = byId[record['id']]!;
        expect(entry.created.toIso(), record['created']);
        expect(entry.modified.toIso(), record['modified']);
        expect(entry.body, record['body']);
        expect(entry.prompt, record['prompt']);
        expect(entry.trackers, record['trackers']);
      }
      final copy = byId[expected['conflict_copy_id']]!;
      expect(copy.body, expected['conflict_copy_body']);
      expect(File('$root/entries/${expected['conflict_copy_file']}').existsSync(), isFalse);
      // Newest first, compared as instants across time zones.
      expect(result.entries.first.created.toIso(), '2026-01-02T09:00:00+05:30');
    });
  });

  test('an entry can be changed for a day after it was started, wherever it was written', () {
    final started = DateTime.utc(2026, 12, 9, 21, 15);
    // Started at 2:15 pm in Colorado, which is 21:15 UTC.
    final entry = Entry.create(body: 'x', at: Moment(started, const Duration(hours: -7)));
    expect(entry.changeableAt(started.add(const Duration(hours: 23, minutes: 59))), isTrue);
    expect(entry.changeableAt(started.add(changeableFor)), isFalse);
    expect(
      entry.changeableAt(started.add(const Duration(hours: 23)).toLocal()),
      isTrue,
      reason: 'the time zone the clock is read in makes no difference',
    );
    final edited = entry.edited('changed later');
    expect(
      edited.changeableAt(started.add(const Duration(hours: 25))),
      isFalse,
      reason: 'the day counts from when it was started, not last changed',
    );
  });

  test('entries keep their offset, location and trackers through a round trip', () async {
    final root = Directory.systemTemp.createTempSync('vault-test-').path;
    final unlocked = await Vault.create(root, 'pass', kdf: _quickKdf);
    final entry = Entry.create(
      body: 'dear diary',
      at: Moment.wall(2026, 12, 8, 21, 14, 0, const Duration(hours: -7)),
      location: const Location(
        lat: 40.014986,
        lon: -105.270546,
        accuracyM: 9,
        source: Location.gps,
      ),
      trackers: {'slept': 7.5, 'walked': true, 'mood': 'calm'},
    );
    unlocked.save(entry);
    final loaded = unlocked.load(entry.id);
    expect(loaded.created.toIso(), '2026-12-08T21:14:00-07:00');
    expect(loaded.location!.lat, 40.014986);
    expect(loaded.location!.source, Location.gps);
    expect(loaded.trackers, {'slept': 7.5, 'walked': true, 'mood': 'calm'});
  });

  test('saving over a file sync replaced keeps both versions', () async {
    final root = Directory.systemTemp.createTempSync('vault-test-').path;
    final unlocked = await Vault.create(root, 'pass', kdf: _quickKdf);
    final mine = Entry.create(body: 'first');
    final seen = unlocked.saveEdit(mine, null);
    // Another device's edit arrives through sync.
    unlocked.save(mine.edited('theirs'));
    unlocked.saveEdit(mine.edited('mine'), seen);

    final bodies = (await unlocked.loadAll()).entries.map((e) => e.body).toSet();
    expect(bodies, {'theirs', 'mine'});
  });

  group('later notes', () {
    final entry = Entry.create(body: 'The day.', at: Moment.wall(2026, 1, 1));
    LaterNote note(int day, String text) => LaterNote(Moment.wall(2026, 2, day), text);

    test('are kept with the entry, which reads the same without them', () {
      final noted = entry.copyWith(laterNotes: [note(1, 'I was wrong.')]);
      expect(Entry.fromJson(noted.toJson()).laterNotes, noted.laterNotes);
      expect(noted.allText, 'The day.\n\nI was wrong.');
      expect(entry.toMap().containsKey('later_notes'), isFalse);
      expect(toMarkdown(noted), contains('## Later, Sunday 1 February 2026\n\nI was wrong.'));
    });

    test('added on two computers at once are all kept, once', () async {
      final root = Directory.systemTemp.createTempSync('vault-test-').path;
      final vault = await Vault.create(root, 'pass', kdf: _quickKdf);
      final shared = note(1, 'shared');
      final here = entry.copyWith(laterNotes: [shared, note(3, 'here')]);
      final there = entry.copyWith(laterNotes: [shared, note(2, 'there')]);
      vault.save(here);
      final copy = conflictCopyName('${entry.id}.json', '0' * 40);
      File('$root/entries/$copy').writeAsBytesSync(sealEntry(vault.publicKey, there));

      final loaded = (await vault.loadAll()).entries;
      expect(loaded.single.laterNotes.map((n) => n.text), ['shared', 'there', 'here']);
      expect(vault.load(entry.id).laterNotes, hasLength(3), reason: 'and written to the disk');
      expect((await vault.loadAll()).entries.single.laterNotes, hasLength(3));
    });
  });

  test('two devices settling the same conflict copy end with one entry', () async {
    final root = Directory.systemTemp.createTempSync('vault-test-').path;
    final unlocked = await Vault.create(root, 'pass', kdf: _quickKdf);
    final entry = Entry.create(body: 'one');
    final seen = unlocked.saveEdit(entry, null);
    unlocked.save(entry.edited('two'));
    unlocked.saveEdit(entry.edited('three'), seen);
    final copyName = Directory('$root/entries')
        .listSync()
        .map((f) => f.path.split('/').last)
        .firstWhere((name) => name.contains('.conflict-'));
    final copyBytes = File('$root/entries/$copyName').readAsBytesSync();

    final first = (await unlocked.loadAll()).entries.map((e) => e.id).toSet();
    // The second device converts the same copy after the first device's result synced.
    File('$root/entries/$copyName').writeAsBytesSync(copyBytes);
    final second = (await unlocked.loadAll()).entries.map((e) => e.id).toSet();
    expect(second, first);
    expect(first.length, 2);
  });

  test('a remembered seed from another journal is refused', () async {
    final root = Directory.systemTemp.createTempSync('vault-test-').path;
    await Vault.create(root, 'pass', kdf: _quickKdf);
    expect(
      () => Vault.open(root).unlockWithSeed(crypto.generateSeed()),
      throwsA(isA<crypto.DecryptionError>()),
    );
  });

  test('a damaged entry is reported, not dropped or deleted', () async {
    final root = Directory.systemTemp.createTempSync('vault-test-').path;
    final unlocked = await Vault.create(root, 'pass', kdf: _quickKdf);
    unlocked.save(Entry.create(body: 'fine'));
    File('$root/entries/broken.json').writeAsStringSync('{"v": 2, "id": "broken"}');
    final result = await unlocked.loadAll();
    expect(result.entries.single.body, 'fine');
    expect(result.unreadable.single, endsWith('broken.json'));
    expect(File('$root/entries/broken.json').existsSync(), isTrue);
  });

  test('the unlock cache is encrypted, reused, and rebuilt when damaged', () async {
    final root = Directory.systemTemp.createTempSync('vault-test-').path;
    final unlocked = await Vault.create(root, 'pass', kdf: _quickKdf);
    unlocked.save(Entry.create(body: 'a secret about the lighthouse'));
    unlocked.cachePath = '$root.cache';
    await unlocked.loadAll();
    final cache = File('$root.cache').readAsBytesSync();
    expect(latin1.decode(cache, allowInvalid: true), isNot(contains('lighthouse')));

    final again = Vault.open(root).unlockWithSeed(unlocked.seed)..cachePath = '$root.cache';
    expect((await again.loadAll()).entries.single.body, 'a secret about the lighthouse');

    File('$root.cache').writeAsBytesSync(cache.sublist(0, cache.length - 1));
    final third = Vault.open(root).unlockWithSeed(unlocked.seed)..cachePath = '$root.cache';
    expect((await third.loadAll()).entries.single.body, 'a secret about the lighthouse');
    expect(File('$root.cache').lengthSync(), cache.length);
  });

  group('the trash', () {
    late String root;
    late UnlockedVault vault;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('trash-test-').path;
      vault = await Vault.create(root, 'a passphrase', kdf: _quickKdf);
    });
    tearDown(() => Directory(root).deleteSync(recursive: true));

    test('keeps a deleted entry, sealed, until it is put back', () async {
      final entry = Entry.create(body: 'deleted by mistake');
      vault
        ..save(entry)
        ..delete(entry.id);
      expect((await vault.loadAll()).entries, isEmpty);

      final trashed = (await vault.loadTrash()).single;
      expect(trashed.entry.body, 'deleted by mistake');
      expect(trashed.file.readAsStringSync(), isNot(contains('mistake')));

      vault.restore(trashed.file);
      expect((await vault.loadAll()).entries.single.id, entry.id);
      expect(await vault.loadTrash(), isEmpty);
    });

    test('keeps both versions of an entry that came back before it was restored', () async {
      final entry = Entry.create(body: 'the first version');
      vault
        ..save(entry)
        ..delete(entry.id)
        ..save(entry.edited('the second version'))
        ..restore((await vault.loadTrash()).single.file);
      expect((await vault.loadAll()).entries.map((e) => e.body).toSet(), {
        'the first version',
        'the second version',
      });
    });

    test('keeps every version deleted under one id', () async {
      final entry = Entry.create(body: 'one');
      vault
        ..save(entry)
        ..delete(entry.id)
        ..save(entry.edited('two'))
        ..delete(entry.id);
      expect((await vault.loadTrash()).map((trashed) => trashed.entry.body).toSet(), {
        'one',
        'two',
      });
    });

    test('lets go of an entry after a month', () {
      final entry = Entry.create(body: 'x');
      vault
        ..save(entry)
        ..delete(entry.id);
      final now = DateTime.now();
      emptyOldTrash(root, now: now.add(keptInTrash - const Duration(hours: 1)));
      expect(trashedFiles(root), hasLength(1));
      emptyOldTrash(root, now: now.add(keptInTrash + const Duration(hours: 1)));
      expect(trashedFiles(root), isEmpty);
    });
  });
}
