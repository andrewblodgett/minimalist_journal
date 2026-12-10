// An entry more than a day old opens read-only: its text, trackers and place
// can be read and copied, not changed.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/keys.dart';

import 'test_app.dart';

const _slept = TrackerField(id: 'slept', label: 'Slept well', kind: FieldKind.checkbox);
const _mood = TrackerField(id: 'mood', label: 'Mood', kind: FieldKind.scale);
const _note = 'Read only: an entry can be changed for a day after it is started.';

Entry _startedAgo(Duration ago, String body, {Map<String, Object?>? trackers}) {
  final now = DateTime.now();
  return Entry.create(
    body: body,
    at: Moment(now.subtract(ago), now.timeZoneOffset),
    trackers: trackers,
  );
}

void main() {
  final old = _startedAgo(
    const Duration(hours: 25),
    'First line.\nSecond line.',
    trackers: {'slept': true},
  );
  final recent = _startedAgo(const Duration(hours: 23), 'Still open.');

  EditableText editorText(WidgetTester tester, AppState app) => tester
      .widgetList<EditableText>(find.byType(EditableText))
      .singleWhere((field) => field.controller == app.editor.controller);

  testWidgets('an entry more than a day old can be read but not changed', (tester) async {
    final app = await showApp(
      tester,
      entries: [old, recent],
      form: const TrackerForm([_slept, _mood]),
    );
    await unlock(tester, app);
    app.openEntry(app.journal.entries.firstWhere((e) => e.id == old.id));
    await tester.pump();
    await tester.pump();

    expect(app.editor.readOnly, isTrue);
    expect(editorText(tester, app).readOnly, isTrue);
    expect(find.text(_note), findsOneWidget);
    expect(find.text('add a place'), findsNothing, reason: 'no place to add or correct');
    expect(find.text('Slept well'), findsOneWidget, reason: 'what was filled in still shows');
    expect(find.text('Mood'), findsNothing, reason: 'blank fields are left out');

    // Neither the keys that edit lines, nor the form, nor the place change it.
    app.editor.focus.requestFocus();
    await tester.pump();
    await press(tester, const Keystroke.ctrl(LogicalKeyboardKey.keyK, shift: true));
    await press(tester, const Keystroke(LogicalKeyboardKey.arrowDown, alt: true));
    expect(app.editor.controller.text, old.body);
    await tester.tap(find.text('Slept well'), warnIfMissed: false);
    await tester.pump();
    app.editor.setTracker('slept', false);
    app.editor.setLocation(const Location(lat: 1, lon: 2, source: Location.manual));
    await tester.pump();
    final stored = app.journal.entries.firstWhere((e) => e.id == old.id);
    expect(stored.body, old.body);
    expect(stored.trackers, {'slept': true});
    expect(stored.location, isNull);
  });

  testWidgets('an entry started less than a day ago can still be changed', (tester) async {
    final app = await showApp(tester, entries: [old, recent]);
    await unlock(tester, app);
    app.openEntry(app.journal.entries.firstWhere((e) => e.id == recent.id));
    await tester.pump();

    expect(app.editor.readOnly, isFalse);
    expect(editorText(tester, app).readOnly, isFalse);
    expect(find.text(_note), findsNothing);
    app.editor.focus.requestFocus();
    await tester.pump();
    await typeInEditor(tester, app, '!');
    app.editor.save();
    expect(app.journal.entries.firstWhere((e) => e.id == recent.id).body, 'Still open.!');
  });
}
