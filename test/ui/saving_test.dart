// Nothing written is lost, or ends up in the wrong entry: what is saved when a
// page is left, whatever the way out, and what happens when it cannot be saved.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/editor_session.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/shell.dart';

import 'test_app.dart';

const _dream = TrackerField(id: 'dream', label: 'Dream', kind: FieldKind.text);
const _hours = TrackerField(id: 'hours', label: 'Slept', kind: FieldKind.number);
const _mood = TrackerField(id: 'mood', label: 'Mood', kind: FieldKind.scale);
const _undo = Keystroke.ctrl(LogicalKeyboardKey.keyZ);
const _redo = Keystroke.ctrl(LogicalKeyboardKey.keyZ, shift: true);

/// The input in the tracker form's row for [label].
Finder _trackerInput(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
  matching: find.byType(EditableText),
);

String _textOf(WidgetTester tester, Finder input) =>
    tester.widget<EditableText>(input).controller.text;

/// Flutter adds a step to a field's undo history half a second after a change.
Future<void> _undoStep(WidgetTester tester) => tester.pump(const Duration(seconds: 1));

Future<void> _autosave(WidgetTester tester) => tester.pump(const Duration(seconds: 3));

Future<void> _open(WidgetTester tester, AppState app, Entry entry) async {
  app.openEntry(app.journal.entries.firstWhere((e) => e.id == entry.id));
  await tester.pump();
  await _undoStep(tester);
}

Future<void> _focusEditor(WidgetTester tester, AppState app) async {
  app.focusEditor();
  await tester.pump();
  await _undoStep(tester);
}

Entry _stored(AppState app, Entry entry) => app.journal.entries.firstWhere((e) => e.id == entry.id);

/// Whether the window was closed, and how many entries were saved by then.
({bool Function() closed, int Function() saved}) _watchClosing(WidgetTester tester, AppState app) {
  int? saved;
  const channel = MethodChannel('journal/window');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'close') saved = app.journal.entries.length;
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return (closed: () => saved != null, saved: () => saved!);
}

Future<void> _clickClose(WidgetTester tester) async {
  await tester.tapAt(const Offset(1178, 20));
  await tester.pump();
  await tester.pump();
}

/// Put a file where the entries folder belongs, so nothing can be saved, until
/// the function this answers is called.
VoidCallback _blockSaving(AppState app) {
  final path = app.journal.vault!.entriesPath;
  Directory(path).renameSync('$path-aside');
  File(path).createSync();
  return () {
    File(path).deleteSync();
    Directory('$path-aside').renameSync(path);
  };
}

void main() {
  group('undo', () {
    final first = startedAgo(const Duration(hours: 1), 'First entry');
    final second = startedAgo(const Duration(hours: 2), 'Second entry');

    testWidgets('stays within the open entry', (tester) async {
      final app = await showApp(tester, entries: [first, second]);
      await unlock(tester, app);
      await _open(tester, app, first);
      await typeInEditor(tester, app, ' more');
      await _undoStep(tester);

      await press(tester, _undo);
      expect(app.editor.controller.text, 'First entry');
      await press(tester, _redo);
      expect(app.editor.controller.text, 'First entry more');

      await _open(tester, app, second);
      await press(tester, _undo);
      await _autosave(tester);
      expect(app.editor.controller.text, 'Second entry');
      expect(_stored(app, second).body, 'Second entry');

      // The keyboard still reaches the text, and its own changes can be undone.
      await typeInEditor(tester, app, '!');
      await _undoStep(tester);
      expect(app.editor.controller.text, 'Second entry!');
      await press(tester, _undo);
      expect(app.editor.controller.text, 'Second entry');
      await _autosave(tester);
    });

    testWidgets('does not bring back what locking hid', (tester) async {
      final app = await showApp(tester, entries: [first]);
      await unlock(tester, app);
      await _open(tester, app, first);
      app.lock();
      await _focusEditor(tester, app);
      await press(tester, _undo);
      expect(app.editor.controller.text, isEmpty);
    });
  });

  group('the tracker form', () {
    testWidgets('keeps what is being typed in it when a new entry is first saved', (tester) async {
      final app = await showApp(tester, entries: [], form: const TrackerForm([_dream]));
      await unlock(tester, app);
      await _focusEditor(tester, app);
      await typeInEditor(tester, app, 'Hello');
      await tester.enterText(_trackerInput('Dream'), 'I was flying');
      await _autosave(tester);
      expect(_textOf(tester, _trackerInput('Dream')), 'I was flying');
      final saved = app.journal.entries.single;
      expect(saved.body, 'Hello');
      expect(saved.trackers, {'dream': 'I was flying'});
    });

    testWidgets('is saved when the page is left with the caret still in it', (tester) async {
      final entry = startedAgo(const Duration(hours: 1), 'An entry');
      final app = await showApp(tester, entries: [entry], form: const TrackerForm([_dream]));
      await unlock(tester, app);
      await _open(tester, app, entry);
      await tester.enterText(_trackerInput('Dream'), 'I was flying');
      await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyN));
      await tester.pump();
      expect(_stored(app, entry).trackers, {'dream': 'I was flying'});
      expect(_textOf(tester, _trackerInput('Dream')), isEmpty);
      expect(app.editor.trackers, isEmpty);
    });

    testWidgets('leaves a number alone while it is typed', (tester) async {
      final app = await showApp(tester, entries: [], form: const TrackerForm([_hours]));
      await unlock(tester, app);
      await tester.enterText(_trackerInput('Slept'), '7.');
      await _autosave(tester);
      expect(_textOf(tester, _trackerInput('Slept')), '7.');
      await tester.enterText(_trackerInput('Slept'), '7.5');
      await _autosave(tester);
      expect(app.journal.entries.single.trackers, {'hours': 7.5});
    });

    testWidgets('is enough for a page to be saved', (tester) async {
      final app = await showApp(tester, entries: [], form: const TrackerForm([_mood]));
      await unlock(tester, app);
      await tester.tap(find.text('4'));
      app.newEntry();
      await tester.pump();
      expect(app.journal.entries.single.trackers, {'mood': 4});
      expect(app.journal.entries.single.body, isEmpty);
    });

    testWidgets('filled in and cleared again saves nothing', (tester) async {
      final app = await showApp(tester, entries: [], form: const TrackerForm([_mood]));
      await unlock(tester, app);
      await tester.tap(find.text('4'));
      await tester.pump();
      await tester.tap(find.text('4'));
      await _autosave(tester);
      app.newEntry();
      expect(app.journal.entries, isEmpty);
    });
  });

  group('a new page', () {
    testWidgets('is dated by its first keystroke, not by when it was opened', (tester) async {
      var now = DateTime.now().subtract(const Duration(hours: 25));
      final app = await showApp(tester, entries: [], clock: () => now);
      await unlock(tester, app);
      await _focusEditor(tester, app);
      now = now.add(const Duration(hours: 25));
      final typedAt = now;
      await typeInEditor(tester, app, 'Good');
      now = now.add(const Duration(minutes: 1));
      await typeInEditor(tester, app, ' morning');
      await _autosave(tester);
      expect(app.journal.entries.single.body, 'Good morning');
      expect(app.journal.entries.single.created.utc, typedAt.toUtc());
      expect(app.editor.readOnly, isFalse);
    });

    testWidgets('does not give its place to an entry opened meanwhile', (tester) async {
      const here = Location(lat: 40, lon: -105, source: Location.geoclue);
      final fix = Completer<Location?>();
      final old = startedAgo(const Duration(days: 400), 'From another city');
      final app = await showApp(tester, entries: [old], whereAmI: () => fix.future);
      await unlock(tester, app);
      await _open(tester, app, old);
      fix.complete(here);
      await tester.pump();
      expect(app.editor.location, isNull);
      expect(_stored(app, old).location, isNull);
    });

    testWidgets('is stamped with its place even if that arrives after a save', (tester) async {
      const here = Location(lat: 40, lon: -105, source: Location.geoclue);
      final fix = Completer<Location?>();
      final app = await showApp(tester, entries: [], whereAmI: () => fix.future);
      await unlock(tester, app);
      await _focusEditor(tester, app);
      await typeInEditor(tester, app, 'Hello');
      await _autosave(tester);
      expect(app.journal.entries.single.location, isNull);
      fix.complete(here);
      await tester.pump();
      expect(app.journal.entries.single.location?.lat, here.lat);
    });
  });

  testWidgets('the window\'s close button saves first', (tester) async {
    final app = await showApp(tester, entries: []);
    await unlock(tester, app);
    final window = _watchClosing(tester, app);
    await _focusEditor(tester, app);
    await typeInEditor(tester, app, 'last words');
    await _clickClose(tester);
    expect(window.closed(), isTrue);
    expect(window.saved(), 1);
  });

  group('when the page cannot be saved', () {
    testWidgets('it says so, keeps the page open, and tries again', (tester) async {
      final other = startedAgo(const Duration(hours: 1), 'Another entry');
      final app = await showApp(tester, entries: [other]);
      await unlock(tester, app);
      final letSaving = _blockSaving(app);
      await _focusEditor(tester, app);
      await typeInEditor(tester, app, 'hello');
      await _autosave(tester);
      expect(find.textContaining('Not saved'), findsOneWidget);

      app.openEntry(app.journal.entries.single);
      app.newEntry();
      app.lock();
      await tester.pump();
      expect(app.editor.controller.text, 'hello');
      expect(app.journal.isLocked, isFalse);

      letSaving();
      await tester.pump(retrySaveAfter);
      expect(app.editor.saveFailed, isFalse);
      expect(app.editor.status, startsWith('saved'));
      expect(app.journal.entries.map((e) => e.body), contains('hello'));
    });

    testWidgets('closing the window asks first', (tester) async {
      final app = await showApp(tester, entries: []);
      await unlock(tester, app);
      final window = _watchClosing(tester, app);
      final letSaving = _blockSaving(app);
      await _focusEditor(tester, app);
      await typeInEditor(tester, app, 'hello');

      await _clickClose(tester);
      await _clickClose(tester);
      expect(app.shell.sheet, Sheet.confirmQuit);
      expect(window.closed(), isFalse);
      await tester.tap(find.text('Keep it open'));
      await tester.pump();
      expect(app.shell.sheet, isNull);

      await _clickClose(tester);
      await tester.tap(find.text('Close anyway'));
      await tester.pump();
      expect(window.closed(), isTrue);
      letSaving();
      await tester.pump(retrySaveAfter);
    });
  });
}
