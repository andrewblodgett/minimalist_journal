/// Keeps the Numbers page's report. Counting every word of every entry takes a
/// moment, so it runs on a background isolate, and the result is kept until
/// the entries, the tracker form or the day change: coming back to the page
/// shows it at once.
library;

import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../core/dates.dart';
import '../core/entry.dart';
import '../core/forms.dart';
import '../core/moment.dart';
import '../core/stats.dart';

class ReportKeeper extends ChangeNotifier {
  Report? _report;

  /// What the kept report was made from, and what the one being made is from.
  Object? _madeFrom;
  Object? _making;

  /// True while a newer report is being made.
  bool get updating => _making != _madeFrom;

  /// The latest report, if any, starting a new one when [entries], [form] or
  /// the day has changed since. It never notifies before returning, so a page
  /// can ask while it builds; listeners hear when the new report is ready.
  Report? reportFor(List<Entry> entries, TrackerForm form) {
    // Lists and forms are replaced, never changed in place, so identity is
    // enough to tell that they changed.
    final inputs = (entries, form, isoDay(DateTime.now()));
    if (inputs != _making) {
      _making = inputs;
      _make(entries, Moment.now(), form.fields).then((made) {
        if (_making != inputs) return; // a newer one is on its way
        _report = made;
        _madeFrom = inputs;
        notifyListeners();
      });
    }
    return _report;
  }

  /// Drop the report, which quotes your words, when the journal locks.
  void forget() => _report = _madeFrom = _making = null;

  /// Kept apart from [reportFor] so the isolate's closure captures only what
  /// it needs, not this object and its listeners.
  static Future<Report> _make(List<Entry> entries, Moment now, List<TrackerField> fields) =>
      Isolate.run(() => report(entries, now, fields: fields));

  /// How often [word] appears in each month, counted off the interface's
  /// thread.
  static Future<List<(Day, int)>> monthlyUsageOf(List<Entry> entries, String word) =>
      Isolate.run(() => monthlyUsage(entries, word));
}
