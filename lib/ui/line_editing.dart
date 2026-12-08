/// VS Code's line commands, as pure functions from one editor state to the next.
///
/// Each works on the whole lines the selection touches. A selection that ends at
/// the very start of a line does not include that line, as in VS Code.
library;

import 'package:flutter/services.dart';

/// The lines the selection touches: from the start of the first to the end of
/// the last, not counting the last line's newline.
(int, int) _block(TextEditingValue value) {
  final text = value.text;
  final selection = value.selection.isValid
      ? value.selection
      : const TextSelection.collapsed(offset: 0);
  final start = selection.start;
  var end = selection.end;
  if (end > start && text[end - 1] == '\n') end--;
  return (_lineStart(text, start), _lineEnd(text, end));
}

int _lineStart(String text, int offset) => offset == 0 ? 0 : text.lastIndexOf('\n', offset - 1) + 1;

int _lineEnd(String text, int offset) {
  final newline = text.indexOf('\n', offset);
  return newline < 0 ? text.length : newline;
}

TextEditingValue _edited(String text, TextSelection selection) =>
    TextEditingValue(text: text, selection: selection);

TextSelection _shift(TextSelection selection, int by) => selection.copyWith(
  baseOffset: selection.baseOffset + by,
  extentOffset: selection.extentOffset + by,
);

/// Alt+↑ and Alt+↓: swap the lines with the one above ([direction] -1) or below (1).
TextEditingValue moveLines(TextEditingValue value, int direction) {
  final text = value.text;
  final (start, end) = _block(value);
  final block = text.substring(start, end);
  if (direction < 0) {
    if (start == 0) return value;
    final above = _lineStart(text, start - 1);
    final previous = text.substring(above, start - 1);
    return _edited(
      '${text.substring(0, above)}$block\n$previous${text.substring(end)}',
      _shift(value.selection, -(previous.length + 1)),
    );
  }
  if (end == text.length) return value;
  final belowEnd = _lineEnd(text, end + 1);
  final next = text.substring(end + 1, belowEnd);
  return _edited(
    '${text.substring(0, start)}$next\n$block${text.substring(belowEnd)}',
    _shift(value.selection, next.length + 1),
  );
}

/// Shift+Alt+↑ and Shift+Alt+↓: duplicate the lines, and move to the copy.
TextEditingValue copyLines(TextEditingValue value, int direction) {
  final text = value.text;
  final (start, end) = _block(value);
  final block = text.substring(start, end);
  if (direction < 0) {
    return _edited('${text.substring(0, start)}$block\n${text.substring(start)}', value.selection);
  }
  return _edited(
    '${text.substring(0, end)}\n$block${text.substring(end)}',
    _shift(value.selection, block.length + 1),
  );
}

/// Ctrl+Shift+K: delete the lines.
TextEditingValue deleteLines(TextEditingValue value) {
  final text = value.text;
  final (start, end) = _block(value);
  if (end < text.length) {
    return _edited(text.replaceRange(start, end + 1, ''), TextSelection.collapsed(offset: start));
  }
  if (start == 0) return _edited('', const TextSelection.collapsed(offset: 0));
  final remaining = text.substring(0, start - 1);
  return _edited(
    remaining,
    TextSelection.collapsed(offset: _lineStart(remaining, remaining.length)),
  );
}

/// Ctrl+L: select the whole line; pressed again, the next one too.
TextEditingValue selectLine(TextEditingValue value) {
  final text = value.text;
  final (start, end) = _block(value);
  var through = end < text.length ? end + 1 : end;
  final current = value.selection;
  if (current.start == start && current.end == through && through < text.length) {
    final next = _lineEnd(text, through);
    through = next < text.length ? next + 1 : next;
  }
  return value.copyWith(
    selection: TextSelection(baseOffset: start, extentOffset: through),
    composing: TextRange.empty,
  );
}

/// Ctrl+Enter: a new line below this one, wherever the cursor is in it.
TextEditingValue newLineBelow(TextEditingValue value) {
  final text = value.text;
  final (_, end) = _block(value);
  return _edited(
    '${text.substring(0, end)}\n${text.substring(end)}',
    TextSelection.collapsed(offset: end + 1),
  );
}
