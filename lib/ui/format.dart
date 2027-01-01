/// Numbers and dates as the interface writes them.
library;

import '../core/dates.dart';
import '../core/entry.dart';

/// 12,345
String thousands(int n) {
  final digits = '${n.abs()}';
  final out = StringBuffer(n < 0 ? '−' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// "1 word", "2,979 words"
String wordsLabel(int count) => '${thousands(count)} word${count == 1 ? '' : 's'}';

/// "1 entry", "46 entries"
String entriesLabel(int count) => '${thousands(count)} ${count == 1 ? 'entry' : 'entries'}';

String entryDate(Entry entry) {
  final wall = entry.created.wall;
  return '${fullDate(wall)}, ${clockTime(wall)}';
}
