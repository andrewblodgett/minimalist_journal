import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/dates.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/core/query.dart';
import 'package:journal/core/stats.dart';

const _mood = TrackerField(id: 'm', label: 'Mood', kind: FieldKind.scale);
const _slept = TrackerField(id: 's', label: 'Slept well', kind: FieldKind.checkbox);
const _ran = TrackerField(id: 'r', label: 'Ran', kind: FieldKind.number, unit: 'km');
const _sky = TrackerField(
  id: 'w',
  label: 'Weather',
  kind: FieldKind.choice,
  options: ['sun', 'rain'],
);
const _fields = [_mood, _slept, _ran, _sky];

final _today = DateTime(2026, 12, 8);

EntryQuery _parse(String typed) => EntryQuery.parse(typed, fields: _fields, today: _today);

Entry _on(int year, int month, int day, [Map<String, Object?> trackers = const {}]) => Entry.create(
  body: '$year-$month-$day',
  at: Moment.wall(year, month, day, 21),
  trackers: trackers,
);

void main() {
  final entries = [
    _on(2026, 11, 2, {'m': 4}),
    _on(2026, 10, 31, {'m': 2, 'r': 7.5, 'w': 'rain'}),
    _on(2026, 10, 5, {'m': 3, 's': true}),
    _on(2026, 10, 1, {'m': 1, 's': true, 'w': 'sun'}),
    _on(2025, 10, 9, {'m': 1}),
  ];
  List<String> found(String typed) => [for (final e in _parse(typed).narrow(entries)) e.body];

  test('mood at most 2 in October, the example this was made for', () {
    final query = _parse('tired mood<=2 in:october');
    expect(query.words, 'tired');
    expect(query.description, 'Mood at most 2 · in October 2026');
    expect(found('mood<=2 in:october'), ['2026-10-31', '2026-10-1']);
    expect(found('mood <= 2 in:october'), found('mood<=2 in:october'));
  });

  test('dates: a day, a month or a year, and before, since and after', () {
    expect(found('on:2026-10-05'), ['2026-10-5']);
    expect(found('in:2025'), ['2025-10-9']);
    expect(found('in:"october 2025"'), ['2025-10-9']);
    expect(found('since:2026-10-31'), ['2026-11-2', '2026-10-31']);
    expect(found('before:2026-10-05'), ['2026-10-1', '2025-10-9']);
    expect(found('after:october'), ['2026-11-2']);
    expect(_parse('on:2026-10-05').description, 'on 5 October 2026');
  });

  test('each kind of tracker', () {
    expect(found('ran>5'), ['2026-10-31']);
    expect(found('mood=3'), ['2026-10-5']);
    expect(found('mood:3'), ['2026-10-5']);
    expect(found('weather:rain'), ['2026-10-31']);
    expect(found('slept-well:yes'), ['2026-10-5', '2026-10-1']);
    expect(found('slept:no'), ['2026-11-2', '2026-10-31'], reason: 'since it was first asked');
  });

  test('what is not a filter stays words', () {
    for (final typed in ['https://example.com', 'note:', 'mood:high', 'in:the', 'a<b', "don't"]) {
      final query = _parse(typed);
      expect(query.filters, isEmpty, reason: typed);
      expect(query.words, typed);
    }
    expect(_parse('"river bank" mood<3').words, '"river bank"');
  });

  test('the start of a label is enough only when it fits one tracker', () {
    expect(_parse('m=3').filters, hasLength(1));
    final twoMoods = [_mood, const TrackerField(id: 'n', label: 'Morning', kind: FieldKind.scale)];
    expect(EntryQuery.parse('mo=3', fields: twoMoods, today: _today).filters, isEmpty);
  });

  test('ranges of days end where the next begin', () {
    final december = parseDays('december 2025', _today)!;
    expect((december.start, december.end), (DateTime.utc(2025, 12), DateTime.utc(2026)));
    expect(parseDays('yesterday', _today)!.start, DateTime.utc(2026, 12, 7));
    expect(parseDays('nonsense', _today), isNull);
  });

  test('on this day finds earlier years only', () {
    final sameDay = [_on(2026, 12, 8), _on(2025, 12, 8), _on(2025, 12, 9), _on(2024, 12, 8)];
    expect(onThisDay(sameDay, DateTime.utc(2026, 12, 8)).map((e) => e.body), [
      '2025-12-8',
      '2024-12-8',
    ]);
  });
}
