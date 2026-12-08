import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/ui/line_editing.dart';

/// Write a value as text with `|` for a collapsed cursor, or `[` and `]` around
/// a selection, so cases read like the editor looks.
TextEditingValue _value(String marked) {
  if (marked.contains('|')) {
    final at = marked.indexOf('|');
    return TextEditingValue(
      text: marked.replaceFirst('|', ''),
      selection: TextSelection.collapsed(offset: at),
    );
  }
  final start = marked.indexOf('[');
  final end = marked.indexOf(']') - 1;
  return TextEditingValue(
    text: marked.replaceFirst('[', '').replaceFirst(']', ''),
    selection: TextSelection(baseOffset: start, extentOffset: end),
  );
}

String _marked(TextEditingValue value) {
  final selection = value.selection;
  if (selection.isCollapsed) return value.text.replaceRange(selection.start, selection.start, '|');
  return value.text
      .replaceRange(selection.end, selection.end, ']')
      .replaceRange(selection.start, selection.start, '[');
}

void main() {
  test('moving a line up and down keeps the cursor on it', () {
    expect(_marked(moveLines(_value('one\ntw|o\nthree'), -1)), 'tw|o\none\nthree');
    expect(_marked(moveLines(_value('one\ntw|o\nthree'), 1)), 'one\nthree\ntw|o');
    expect(_marked(moveLines(_value('on|e\ntwo'), -1)), 'on|e\ntwo'); // already first
    expect(_marked(moveLines(_value('one\ntw|o'), 1)), 'one\ntw|o'); // already last
  });

  test('moving a selection moves every line it touches', () {
    expect(_marked(moveLines(_value('a\nb[b\nc]c\nd'), 1)), 'a\nd\nb[b\nc]c');
    // Ending at the start of a line leaves that line out, as in VS Code.
    expect(_marked(moveLines(_value('a\n[b\n]c'), -1)), '[b\n]a\nc');
  });

  test('copying a line puts the cursor on the copy', () {
    expect(_marked(copyLines(_value('one\ntw|o\nthree'), 1)), 'one\ntwo\ntw|o\nthree');
    expect(_marked(copyLines(_value('one\ntw|o\nthree'), -1)), 'one\ntw|o\ntwo\nthree');
  });

  test('deleting lines', () {
    expect(_marked(deleteLines(_value('one\ntw|o\nthree'))), 'one\n|three');
    expect(_marked(deleteLines(_value('one\ntwo\nthr|ee'))), 'one\n|two');
    expect(_marked(deleteLines(_value('on|ly'))), '|');
    expect(_marked(deleteLines(_value('[one\ntw]o\nthree'))), '|three');
  });

  test('selecting a line, then the next', () {
    final once = selectLine(_value('one\ntw|o\nthree'));
    expect(_marked(once), 'one\n[two\n]three');
    expect(_marked(selectLine(once)), 'one\n[two\nthree]');
  });

  test('a new line below, from anywhere in the line', () {
    expect(_marked(newLineBelow(_value('o|ne\ntwo'))), 'one\n|\ntwo');
    expect(_marked(newLineBelow(_value('last|'))), 'last\n|');
  });
}
