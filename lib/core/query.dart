/// What the sidebar's search understands beyond words: filters on when an entry was
/// written and on its tracker answers, as in `tired mood<=2 in:october`.
///
///     in:october  in:2026  on:2026-10-05      written then
///     since:october  before:2026-11           from then on; until then
///     after:october                           once it is over
///     mood<=2  sleep>7.5  mood=3              a scale or a number
///     exercised:yes  exercised:no             a checkbox
///     weather:rain  note:umbrella             a choice or a short answer
///
/// A tracker is named by its label without spaces, or by the start of it where only
/// one begins that way. Anything that is not a filter is searched for as words.
library;

import 'dates.dart';
import 'entry.dart';
import 'forms.dart';
import 'moment.dart';
import 'search.dart';
import 'stats.dart' show dayOf;

/// Something an entry has to be, besides having the words.
sealed class EntryFilter {
  const EntryFilter();

  /// How the filter was understood: "in October 2026", "Mood at most 2".
  String get description;

  List<Entry> narrow(List<Entry> entries);
}

/// Written from [start] up to but not including [end]; either can be open.
class DateFilter extends EntryFilter {
  const DateFilter(this.description, {this.start, this.end});

  @override
  final String description;
  final DateTime? start;
  final DateTime? end;

  @override
  List<Entry> narrow(List<Entry> entries) => [
    for (final entry in entries)
      if (_holds(dayOf(entry.created))) entry,
  ];

  bool _holds(DateTime day) =>
      (start == null || !day.isBefore(start!)) && (end == null || day.isBefore(end!));
}

/// A scale's or a number's answer compared with [value].
class NumberFilter extends EntryFilter {
  const NumberFilter(this.field, this.comparison, this.value);

  final TrackerField field;
  final Comparison comparison;
  final num value;

  @override
  String get description => '${field.label} ${comparison.words} $value';

  @override
  List<Entry> narrow(List<Entry> entries) => [
    for (final entry in entries)
      if (field.accept(entry.trackers[field.id]) case final num answer
          when comparison.holds(answer, value))
        entry,
  ];
}

enum Comparison {
  atMost('<=', 'at most'),
  atLeast('>=', 'at least'),
  below('<', 'below'),
  above('>', 'above'),
  equal('=', 'is');

  const Comparison(this.typed, this.words);

  final String typed;
  final String words;

  bool holds(num answer, num value) => switch (this) {
    atMost => answer <= value,
    atLeast => answer >= value,
    below => answer < value,
    above => answer > value,
    equal => answer == value,
  };
}

/// A checkbox checked, or not.
class CheckFilter extends EntryFilter {
  const CheckFilter(this.field, {required this.checked});

  final TrackerField field;
  final bool checked;

  @override
  String get description => '${field.label}: ${checked ? 'yes' : 'no'}';

  @override
  List<Entry> narrow(List<Entry> entries) {
    bool isChecked(Entry entry) => entry.trackers[field.id] == true;
    if (checked) return entries.where(isChecked).toList();
    // An unchecked box is stored as no answer, so "no" counts only from the first
    // entry that answered: before it, the question was not there to say no to.
    final first = _firstAnswered(entries);
    if (first == null) return const [];
    return [
      for (final entry in entries)
        if (!isChecked(entry) && !entry.created.isBefore(first)) entry,
    ];
  }

  Moment? _firstAnswered(List<Entry> entries) {
    Moment? first;
    for (final entry in entries) {
      if (entry.trackers[field.id] == null) continue;
      if (first == null || entry.created.isBefore(first)) first = entry.created;
    }
    return first;
  }
}

/// A choice, or a short answer, with [text] in it.
class AnswerFilter extends EntryFilter {
  const AnswerFilter(this.field, this.text);

  final TrackerField field;
  final String text;

  @override
  String get description => '${field.label}: $text';

  @override
  List<Entry> narrow(List<Entry> entries) {
    final wanted = text.toLowerCase();
    return [
      for (final entry in entries)
        if (entry.trackers[field.id] case final String answer
            when answer.toLowerCase().contains(wanted))
          entry,
    ];
  }
}

class EntryQuery {
  const EntryQuery(this.words, this.filters);

  /// Read what was typed, for a journal with these tracker [fields].
  factory EntryQuery.parse(
    String typed, {
    List<TrackerField> fields = const [],
    required DateTime today,
  }) {
    final reader = _FilterReader(fields, today);
    final terms = parseQuery(typed);
    final words = <String>[];
    final filters = <EntryFilter>[];
    for (var i = 0; i < terms.length;) {
      // A comparison can have spaces in it: mood <= 2.
      final spaced = i + 2 < terms.length && _comparisons.contains(terms[i + 1])
          ? reader.read(terms.sublist(i, i + 3).join())
          : null;
      final filter = spaced ?? reader.read(terms[i]);
      if (filter == null) {
        words.add(terms[i]);
      } else {
        filters.add(filter);
      }
      i += spaced == null ? 1 : 3;
    }
    return EntryQuery(
      words.map((term) => term.contains(' ') ? '"$term"' : term).join(' '),
      filters,
    );
  }

  static final _comparisons = {for (final comparison in Comparison.values) comparison.typed};

  /// The words to search for, without the filters.
  final String words;
  final List<EntryFilter> filters;

  /// The entries every filter lets through, in their order. The words are left to
  /// [search].
  List<Entry> narrow(List<Entry> entries) =>
      filters.fold(entries, (left, filter) => filter.narrow(left));

  /// "Mood ≤ 2 · in October 2026"
  String get description => filters.map((filter) => filter.description).join(' · ');
}

/// Reads one term as a filter, or answers null for a word.
class _FilterReader {
  _FilterReader(this.fields, this.today);

  final List<TrackerField> fields;
  final DateTime today;

  static final _term = RegExp(r'^([^:<>=]+)(:|<=|>=|<|>|=)(.+)$');

  EntryFilter? read(String term) {
    final match = _term.firstMatch(term);
    if (match == null) return null;
    final name = match[1]!.toLowerCase(), operator = match[2]!, value = match[3]!;
    final date = operator == ':' ? _date(name, value) : null;
    if (date != null) return date;
    final field = _fieldNamed(name);
    return field == null ? null : _answer(field, operator, value);
  }

  EntryFilter? _date(String name, String value) {
    final days = parseDays(value, today);
    if (days == null) return null;
    final label = days.label;
    return switch (name) {
      'in' ||
      'on' => DateFilter('${days.isOneDay ? 'on' : 'in'} $label', start: days.start, end: days.end),
      'since' => DateFilter('since $label', start: days.start),
      'before' => DateFilter('before $label', end: days.start),
      'after' => DateFilter('after $label', start: days.end),
      _ => null,
    };
  }

  TrackerField? _fieldNamed(String name) {
    final wanted = _plain(name);
    if (wanted.isEmpty) return null;
    final exact = fields.where((field) => _plain(field.label) == wanted);
    if (exact.isNotEmpty) return exact.first;
    final begun = fields.where((field) => _plain(field.label).startsWith(wanted)).toList();
    return begun.length == 1 ? begun.single : null;
  }

  /// A label as it is typed here: "Slept well" is sleptwell, or slept-well.
  static String _plain(String label) => label.toLowerCase().replaceAll(RegExp(r'[\s_-]'), '');

  EntryFilter? _answer(TrackerField field, String operator, String value) {
    // For an answer that is not a number, "is" can be typed either way.
    final isEquals = operator == ':' || operator == '=';
    switch (field.kind) {
      case FieldKind.scale || FieldKind.number:
        final number = num.tryParse(value);
        if (number == null) return null;
        final typed = operator == ':' ? '=' : operator;
        return NumberFilter(
          field,
          Comparison.values.firstWhere((comparison) => comparison.typed == typed),
          number,
        );
      case FieldKind.checkbox:
        if (!isEquals) return null;
        return switch (value.toLowerCase()) {
          'yes' => CheckFilter(field, checked: true),
          'no' => CheckFilter(field, checked: false),
          _ => null,
        };
      case FieldKind.choice || FieldKind.text:
        return isEquals ? AnswerFilter(field, value) : null;
    }
  }
}
