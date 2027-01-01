// What must never happen to your writing: text from one page turning up in
// another, entries readable after locking, or words lost without a warning.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/crypto.dart' show WrongPassphrase;
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/core/settings.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/editor_session.dart';
import 'package:journal/ui/journal.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/shell.dart';

import 'test_app.dart';

const _undo = Keystroke.ctrl(LogicalKeyboardKey.keyZ);
const _down = Keystroke(LogicalKeyboardKey.arrowDown);

/// Longer than the text field waits before it adds to its undo history.
const _pause = Duration(seconds: 1);

Entry _startedAgo(Duration ago, String body) {
  final now = DateTime.now();
  return Entry.create(body: body, at: Moment(now.subtract(ago), now.timeZoneOffset));
}

Future<void> _open(WidgetTester tester, AppState app, Entry entry) async {
  app.openEntry(app.journal.entries.firstWhere((e) => e.id == entry.id));
  await tester.pump();
  await tester.pump();
}

/// Make every write of an entry fail, as on a full disk. Answers how to end it.
VoidCallback _breakTheDisk(Journal journal) {
  final entries = Directory(journal.vault!.entriesPath);
  final moved = entries.renameSync('${entries.path}-moved');
  final inTheWay = File(entries.path)..writeAsStringSync('');
  return () {
    inTheWay.deleteSync();
    moved.renameSync(entries.path);
  };
}

/// What the window was told to do: the methods called on its channel.
List<String> _recordWindowCalls(WidgetTester tester) {
  final calls = <String>[];
  const channel = MethodChannel('cosmic_kit/window');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call.method);
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return calls;
}

void main() {
  group('undo', () {
    final first = _startedAgo(const Duration(hours: 2), 'The first entry.');
    final second = _startedAgo(const Duration(hours: 1), 'The second entry.');

    for (final wait in [Duration.zero, _pause]) {
      testWidgets('stays within the open entry, $wait after opening it', (tester) async {
        final app = await showApp(tester, entries: [first, second]);
        await unlock(tester, app);
        await _open(tester, app, first);
        await tester.pump(wait);
        await _open(tester, app, second);
        await tester.pump(wait);
        await press(tester, _undo);
        await tester.pump(autosaveDelay);
        expect(app.editor.controller.text, second.body);
        expect(app.journal.unlocked!.load(second.id).body, second.body);
      });

      testWidgets('does not bring back an entry after locking, $wait later', (tester) async {
        final app = await showApp(tester, entries: [first]);
        await unlock(tester, app);
        await _open(tester, app, first);
        await tester.pump(wait);
        app.lock();
        app.focusEditor();
        await tester.pump();
        await tester.pump(wait);
        await press(tester, _undo);
        expect(app.editor.controller.text, isEmpty);
      });
    }

    testWidgets('still undoes typing, right after switching entries too', (tester) async {
      final app = await showApp(tester, entries: [first, second]);
      await unlock(tester, app);
      await _open(tester, app, first);
      await _open(tester, app, second);
      await tester.pump(_pause);
      await typeInEditor(tester, app, ' More.');
      expect(app.editor.controller.text, '${second.body} More.');
      await tester.pump(_pause);
      await press(tester, _undo);
      expect(app.editor.controller.text, second.body);
      await tester.pump(autosaveDelay);
    });

    testWidgets('cannot change an entry that became read-only while open', (tester) async {
      final app = await showApp(tester, entries: [_startedAgo(const Duration(days: 2), 'Old.')]);
      await unlock(tester, app);
      await _open(tester, app, app.journal.entries.single);
      app.editor.controller.text = 'Changed by some way around';
      expect(app.editor.controller.text, 'Old.');
      expect(app.editor.dirty, isFalse);
    });
  });

  group('a page that cannot be saved', () {
    testWidgets('says so, stays open, and is saved once it can be', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      final mend = _breakTheDisk(app.journal);
      await typeInEditor(tester, app, 'Worth keeping');
      await tester.pump(autosaveDelay);
      expect(find.textContaining('not saved'), findsOneWidget);

      // Nothing that would replace the text goes ahead.
      app.openEntry(app.journal.entries.first);
      app.newEntry();
      app.lock();
      await tester.pump();
      expect(app.editor.controller.text, 'Worth keeping');
      expect(app.journal.isLocked, isFalse);

      mend();
      await tester.pump(retryDelay);
      await tester.pump();
      expect(find.textContaining('not saved'), findsNothing);
      expect(app.editor.dirty, isFalse);
      expect(app.journal.unlocked!.load(app.editor.entry!.id).body, 'Worth keeping');
    });

    testWidgets('keeps the window open until you answer', (tester) async {
      final calls = _recordWindowCalls(tester);
      final app = await showApp(tester);
      await unlock(tester, app);
      final mend = _breakTheDisk(app.journal);
      await typeInEditor(tester, app, 'Worth keeping');
      await app.quit();
      await tester.pump();
      expect(calls, contains('stayOpen'));
      expect(calls, isNot(contains('close')));
      expect(find.text('Your writing is not saved'), findsOneWidget);

      mend();
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(calls, contains('close'));
      expect(app.editor.dirty, isFalse);
    });
  });

  testWidgets('locking while entries are being read leaves none in memory', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    await tester.runAsync(() async {
      final reading = app.journal.reload();
      app.journal.lock();
      await reading;
    });
    expect(app.journal.entries, isEmpty);
  });

  testWidgets('a deleted entry can be put back from Settings', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    final entry = app.journal.entries.single;
    await _open(tester, app, entry);
    app.deleteEntry();
    await tester.pump();
    expect(app.journal.entries, isEmpty);

    app.showPage(JournalPage.settings);
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    await tester.ensureVisible(find.text('Put back'));
    await tester.pump();
    await tester.tap(find.text('Put back'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump();
    expect(app.journal.entries.single.body, entry.body);
    expect(find.text('Put back'), findsNothing);
  });

  testWidgets('a deletion keeps the words typed just before it', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    await _open(tester, app, app.journal.entries.single);
    await typeInEditor(tester, app, ' And rain.');
    app.deleteEntry();
    await tester.pump();
    final trashed = await tester.runAsync(app.journal.loadTrash);
    expect(trashed!.single.entry.body, endsWith('And rain.'));
  });

  group('the tracker form', () {
    const mood = TrackerField(id: 'mood', label: 'Mood', kind: FieldKind.scale);

    testWidgets('is saved a moment after the last change, and before locking', (tester) async {
      final app = await showApp(tester);
      await unlock(tester, app);
      final file = File('${app.journal.root}/$formsFile');
      final before = file.readAsStringSync();
      app.journal.changeForm(const TrackerForm([mood]));
      expect(file.readAsStringSync(), before);
      await tester.pump(formSaveDelay);
      final saved = file.readAsStringSync();
      expect(saved, isNot(before));

      app.journal.changeForm(const TrackerForm());
      app.lock();
      await tester.pump();
      expect(file.readAsStringSync(), isNot(saved));
    });

    testWidgets('is shown while locked, once unlocked on this computer', (tester) async {
      final app = await showApp(tester, form: const TrackerForm([mood]));
      final shown = find.text('Mood');
      expect(shown, findsNothing, reason: 'this computer has no key to it yet');

      await unlock(tester, app);
      app.lock();
      await tester.pump();
      expect(app.journal.isLocked, isTrue);
      expect(shown, findsOneWidget);

      // Started again, and never unlocked.
      final again = Journal(places: app.journal.places, bundledPrompts: '', environment: const {});
      addTearDown(again.dispose);
      expect(again.isLocked, isTrue);
      expect(again.form.fields.single.label, 'Mood');

      // An answer given while locked is sealed with the entry.
      app.editor.controller.text = 'Written while locked.';
      app.editor.setTracker('mood', 4);
      expect(app.saveEverything(), isTrue);
      await unlock(tester, app);
      final written = app.journal.entries.firstWhere((e) => e.body == 'Written while locked.');
      expect(written.trackers, {'mood': 4});
    });

    testWidgets('has its key kept for you alone, outside what syncs', (tester) async {
      final app = await showApp(tester, form: const TrackerForm([mood]));
      await unlock(tester, app);
      final path = app.journal.places.formsKeyFile(app.journal.vault!.fingerprint);
      expect(File(path).statSync().modeString(), 'rw-------');
      expect(path, isNot(startsWith('${app.journal.root}/')));
      expect(recallFormsKey(path), formsKeyFromSeed(app.journal.unlocked!.seed));
      File(path).writeAsStringSync('not a key');
      expect(recallFormsKey(path), isNull);
    });

    testWidgets('that is damaged is kept beside a new one', (tester) async {
      final app = await showApp(tester);
      File('${app.journal.root}/$formsFile').writeAsStringSync('{"damaged": true}');
      await unlock(tester, app);
      expect(app.journal.formDamaged, isTrue);
      app.journal.changeForm(const TrackerForm([mood]));
      await tester.pump(formSaveDelay);
      final aside = File('${app.journal.root}/$formsFile.damaged');
      expect(aside.readAsStringSync(), '{"damaged": true}');
      expect(app.journal.formDamaged, isFalse);
    });
  });

  testWidgets('a theme is only tried on until you pick it', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    final before = app.journal.settings.look;
    Settings saved() => loadSettings(app.journal.root);

    Future<void> tryOne() async {
      app.shell.openSheet(Sheet.themes);
      await tester.pump();
      await tester.pump();
      await press(tester, _down);
      await press(tester, _down);
      expect(app.journal.settings.look, isNot(before));
      expect(saved().look, before, reason: 'looking at a theme saves nothing');
    }

    await tryOne();
    await tester.tapAt(const Offset(30, 760)); // beside the picker, which closes it
    await tester.pump();
    await tester.pump();
    expect(app.journal.settings.look, before);

    await tryOne();
    final picked = app.journal.settings.look;
    await press(tester, const Keystroke(LogicalKeyboardKey.enter));
    expect(app.journal.settings.look, picked);
    expect(saved().look, picked);
  });

  testWidgets('a new passphrase needs the one before it', (tester) async {
    final app = await showApp(tester);
    await unlock(tester, app);
    await tester.runAsync(() async {
      await expectLater(
        app.journal.changePassphrase(current: 'a guess', changed: 'new words here'),
        throwsA(isA<WrongPassphrase>()),
      );
      await app.journal.unlock(passphrase);
    });
  });
}
