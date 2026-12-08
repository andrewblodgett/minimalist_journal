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
