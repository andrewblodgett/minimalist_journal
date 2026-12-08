/// How dates read in the journal: in sentence case, the way you would say them.
library;

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

String weekdayName(DateTime day) => _weekdays[day.weekday - 1];

String monthName(DateTime day) => _months[day.month - 1];

/// 9:14 pm
String clockTime(DateTime wall) {
  final hour = wall.hour % 12 == 0 ? 12 : wall.hour % 12;
  final suffix = wall.hour < 12 ? 'am' : 'pm';
  return '$hour:${wall.minute.toString().padLeft(2, '0')} $suffix';
}

/// Sunday 6 December, 9:14 pm
String longDate(DateTime wall) =>
    '${weekdayName(wall)} ${wall.day} ${monthName(wall)}, ${clockTime(wall)}';

/// Today, Yesterday, or a weekday with the day of the month: Sunday 6.
String dayName(DateTime wall, DateTime today) {
  final day = DateTime.utc(wall.year, wall.month, wall.day);
  final todayDay = DateTime.utc(today.year, today.month, today.day);
  final difference = todayDay.difference(day).inDays;
  if (difference == 0) return 'Today';
  if (difference == 1) return 'Yesterday';
  return '${weekdayName(wall)} ${wall.day}';
}

/// December 2026
String monthHeading(DateTime wall) => '${monthName(wall)} ${wall.year}';

/// Sunday 6 December 2026
String fullDate(DateTime day) => '${weekdayName(day)} ${day.day} ${monthName(day)} ${day.year}';

/// 6 December 2026
String plainDate(DateTime day) => '${day.day} ${monthName(day)} ${day.year}';

/// Dec
String shortMonth(DateTime day) => monthName(day).substring(0, 3);

/// midnight, 6 am, noon, 9 pm
String hourName(int hour) {
  if (hour == 0) return 'midnight';
  if (hour == 12) return 'noon';
  return '${hour % 12} ${hour < 12 ? 'am' : 'pm'}';
}

/// 2026-12-06
String isoDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// The day [text] names, for "Go to a date": `2024-03-05`, `2024-03`, `today`,
/// `yesterday`, `5 March 2024`, `March 5, 2024`, `5 mar` or `march` (the year
/// defaults to the most recent such day). Null if it names no day.
DateTime? parseDay(String text, DateTime today) {
  final words = text.trim().toLowerCase().replaceAll(',', ' ').split(RegExp(r'\s+'))
    ..removeWhere((word) => word.isEmpty);
  if (words.isEmpty) return null;
  final todayDay = DateTime.utc(today.year, today.month, today.day);
  if (words.length == 1 && words[0] == 'today') return todayDay;
  if (words.length == 1 && words[0] == 'yesterday') {
    return todayDay.subtract(const Duration(days: 1));
  }

  final iso = RegExp(r'^(\d{4})-(\d{1,2})(?:-(\d{1,2}))?$').firstMatch(words.join());
  if (iso != null) {
    return _validDay(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3] ?? '1'));
  }

  int? month, day, year;
  for (final word in words) {
    final number = int.tryParse(word);
    final named = _monthNamed(word);
    if (named != null && month == null) {
      month = named;
    } else if (number != null && number > 31 && year == null) {
      year = number;
    } else if (number != null && day == null) {
      day = number;
    } else {
      return null;
    }
  }
  if (month == null) return null;
  if (year == null) {
    // The most recent such day: "5 December" in early December means last year's.
    final thisYear = _validDay(todayDay.year, month, day ?? 1);
    if (thisYear == null) return null;
    return thisYear.isAfter(todayDay) ? _validDay(todayDay.year - 1, month, day ?? 1) : thisYear;
  }
  return _validDay(year, month, day ?? 1);
}

int? _monthNamed(String word) {
  if (word.length < 3) return null;
  for (var i = 0; i < _months.length; i++) {
    if (_months[i].toLowerCase().startsWith(word)) return i + 1;
  }
  return null;
}

DateTime? _validDay(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1) return null;
  final date = DateTime.utc(year, month, day);
  return date.month == month ? date : null; // 31 April is not a day
}
