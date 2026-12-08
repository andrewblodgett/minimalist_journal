/// A point in time together with the UTC offset of the place it happened.
///
/// An entry written at 9 pm in Denver should still say 9 pm when read in Berlin.
/// Dart's `DateTime` only knows UTC and "this computer's zone", so a [Moment]
/// keeps the instant (as UTC) and the offset separately, and reads and writes
/// the ISO 8601 form Python's `datetime.isoformat()` produced
/// (`2025-11-16T14:05:33-07:00`, with `.ffffff` when there are microseconds).
library;

class Moment implements Comparable<Moment> {
  Moment(DateTime instant, this.offset) : utc = instant.toUtc();

  /// Now, with this device's current offset.
  factory Moment.now() {
    final local = DateTime.now();
    return Moment(local, local.timeZoneOffset);
  }

  /// A wall-clock time in a zone with [offset], for tests and imports.
  factory Moment.wall(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
    int second = 0,
    Duration offset = Duration.zero,
  ]) {
    final wall = DateTime.utc(year, month, day, hour, minute, second);
    return Moment(wall.subtract(offset), offset);
  }

  /// Parse ISO 8601 with an offset (`+05:30`, `-07:00` or `Z`). A time with no
  /// offset is read as this device's local time, as the Python app did.
  factory Moment.parse(String text) {
    final match = _offsetPattern.firstMatch(text);
    if (match == null) {
      final local = DateTime.parse(text);
      return Moment(local, local.timeZoneOffset);
    }
    final offset = match.group(1) == 'Z'
        ? Duration.zero
        : Duration(hours: int.parse(match.group(3)!), minutes: int.parse(match.group(4)!)) *
              (match.group(2) == '-' ? -1 : 1);
    final wallText = text.substring(0, match.start);
    final wall = DateTime.parse('${wallText}Z');
    return Moment(wall.subtract(offset), offset);
  }

  static final _offsetPattern = RegExp(r'(Z|([+-])(\d{2}):?(\d{2}))$');

  final DateTime utc;
  final Duration offset;

  /// The wall-clock reading where this happened, as a UTC-flagged `DateTime` so
  /// that its fields (year, hour, weekday...) are exactly that reading.
  DateTime get wall => utc.add(offset);

  String toIso() {
    final w = wall;
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${w.year.toString().padLeft(4, '0')}-${two(w.month)}-${two(w.day)}';
    var time = '${two(w.hour)}:${two(w.minute)}:${two(w.second)}';
    final micros = w.millisecond * 1000 + w.microsecond;
    if (micros != 0) time += '.${micros.toString().padLeft(6, '0')}';
    final sign = offset.isNegative ? '-' : '+';
    final minutes = offset.inMinutes.abs();
    return '${date}T$time$sign${two(minutes ~/ 60)}:${two(minutes % 60)}';
  }

  @override
  int compareTo(Moment other) => utc.compareTo(other.utc);

  bool isBefore(Moment other) => utc.isBefore(other.utc);

  bool isAfter(Moment other) => utc.isAfter(other.utc);

  /// Same instant, wherever it was written.
  @override
  bool operator ==(Object other) => other is Moment && other.utc == utc;

  @override
  int get hashCode => utc.hashCode;

  @override
  String toString() => toIso();
}
