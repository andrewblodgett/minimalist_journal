// Times the slow paths on a synthetic journal, so changes can be compared.
//
//     dart compile exe tool/benchmark.dart -o build/benchmark && build/benchmark
//
// Run it compiled: `dart run` uses the JIT, which is several times slower than
// the app's release build for this kind of arithmetic.
import 'dart:io';
import 'dart:math';

import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/core/search.dart';
import 'package:journal/core/stats.dart';
import 'package:journal/core/vault.dart';
import 'package:journal/core/words.dart';

const _sizes = [247, 3650];
const _vocabulary =
    'the morning light came slowly over the hills and I walked down to the river '
    'thinking about what she said yesterday at dinner about leaving the city for good '
    'coffee tasted bitter work was long but the evening was quiet and I read until late';

String _body(Random random) {
  final words = _vocabulary.split(' ');
  return List.generate(
    180 + random.nextInt(250),
    (_) => words[random.nextInt(words.length)],
  ).join(' ');
}

double _ms(Stopwatch watch) => watch.elapsedMicroseconds / 1000;

Future<void> main() async {
  final temp = Directory.systemTemp.createTempSync('journal-benchmark-');
  try {
    final watch = Stopwatch()..start();
    final vault = await Vault.create('${temp.path}/argon', 'a long enough passphrase');
    stdout.writeln(
      'Create journal (Argon2id 64 MiB, t=3, p=4): ${_ms(watch).toStringAsFixed(0)} ms',
    );
    watch.reset();
    await Vault.open('${temp.path}/argon').unlock('a long enough passphrase');
    stdout.writeln(
      'Unlock with passphrase:                     ${_ms(watch).toStringAsFixed(0)} ms',
    );

    watch.reset();
    crypto.PrivateKey.fromSeed(vault.seed);
    stdout.writeln(
      'Derive the X-Wing key from the seed:        ${_ms(watch).toStringAsFixed(2)} ms',
    );

    watch.reset();
    final lexicon = Lexicon.parse(File('assets/words/english.txt').readAsStringSync());
    stdout.writeln(
      'Read the word list:                         ${_ms(watch).toStringAsFixed(0)} ms',
    );

    final random = Random(1);
    final quick = crypto.KdfParams(
      salt: crypto.randomBytes(16),
      memoryKib: 256,
      iterations: 1,
      lanes: 1,
    );
    for (final size in _sizes) {
      final root = '${temp.path}/v$size';
      final unlocked = await Vault.create(root, 'x', kdf: quick);
      final start = DateTime.utc(2016, 1, 1);
      watch.reset();
      for (var i = 0; i < size; i++) {
        final at = start.add(Duration(hours: 24 * i * 3650 ~/ size + random.nextInt(14) + 8));
        unlocked.save(Entry.create(body: _body(random), at: Moment(at, const Duration(hours: -7))));
      }
      final sealMs = _ms(watch) / size;
      watch.reset();
      final first = await unlocked.loadAll();
      final key = unlocked.key;
      final loadMs = _ms(watch);
      watch.reset();
      await unlocked.loadAll();
      final reloadMs = _ms(watch);
      watch.reset();
      for (final path in unlocked.entryPaths().take(200)) {
        openEntry(key, File(path).readAsBytesSync());
      }
      final openMs = _ms(watch) / 200;
      // The unlock cache: built by one load, used by the next unlock.
      unlocked.cachePath = '$root.cache';
      await unlocked.loadAll();
      final again = Vault.open(root).unlockWithSeed(unlocked.seed)..cachePath = '$root.cache';
      watch.reset();
      await again.loadAll();
      final cachedMs = _ms(watch);
      // One keystroke in the sidebar's search: every entry searched again.
      watch.reset();
      search(first.entries, 'river');
      final searchMs = _ms(watch);
      // The Numbers page, worked out in the background while the page shows.
      watch.reset();
      report(first.entries, Moment.now());
      final reportMs = _ms(watch);
      // Spelling and completion: learning from every entry (in the
      // background), then what the editor asks while you type.
      watch.reset();
      final usage = Usage.learn([for (final entry in first.entries) entry.body]);
      final learnMs = _ms(watch);
      final model = LanguageModel(lexicon, usage);
      final page = first.entries.first.body;
      watch.reset();
      for (final word in words(page)) {
        model.knows(word.text);
      }
      final checkMs = _ms(watch);
      watch.reset();
      model.complete(['down', 'to'], 'th');
      final completeMs = _ms(watch);
      watch.reset();
      model.suggestions('yesterdya');
      final suggestMs = _ms(watch);
      stdout.writeln('\n$size entries (${first.entries.fold(0, (n, e) => n + e.words)} words)');
      stdout.writeln('  seal and save, per entry:     ${sealMs.toStringAsFixed(2)} ms');
      stdout.writeln('  open one entry, one core:     ${openMs.toStringAsFixed(2)} ms');
      stdout.writeln('  load all (background cores):  ${loadMs.toStringAsFixed(0)} ms');
      stdout.writeln('  reload, nothing changed:      ${reloadMs.toStringAsFixed(1)} ms');
      stdout.writeln('  unlock with the cache:        ${cachedMs.toStringAsFixed(0)} ms');
      stdout.writeln('  search, one keystroke:        ${searchMs.toStringAsFixed(1)} ms');
      stdout.writeln('  Numbers page report:          ${reportMs.toStringAsFixed(0)} ms');
      stdout.writeln('  learn words and phrases:      ${learnMs.toStringAsFixed(0)} ms');
      stdout.writeln('  spell-check one entry:        ${checkMs.toStringAsFixed(1)} ms');
      stdout.writeln('  complete a word:              ${completeMs.toStringAsFixed(1)} ms');
      stdout.writeln('  suggest fixes for a word:     ${suggestMs.toStringAsFixed(0)} ms');
    }
  } finally {
    temp.deleteSync(recursive: true);
  }
}
