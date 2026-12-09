/// Keystrokes, two-step chords (Ctrl+K Ctrl+T, as in VS Code), and matching
/// key presses against them.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// One key with its modifiers.
@immutable
class Keystroke {
  const Keystroke(this.key, {this.control = false, this.shift = false, this.alt = false});

  const Keystroke.ctrl(this.key, {this.shift = false, this.alt = false}) : control = true;

  final LogicalKeyboardKey key;
  final bool control;
  final bool shift;
  final bool alt;

  bool matches(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    return event.logicalKey == key &&
        keyboard.isControlPressed == control &&
        keyboard.isShiftPressed == shift &&
        keyboard.isAltPressed == alt;
  }

  String get label =>
      [if (control) 'Ctrl', if (shift) 'Shift', if (alt) 'Alt', keyName(key)].join('+');

  @override
  bool operator ==(Object other) =>
      other is Keystroke &&
      other.key == key &&
      other.control == control &&
      other.shift == shift &&
      other.alt == alt;

  @override
  int get hashCode => Object.hash(key, control, shift, alt);
}

/// The keys that run a command: one keystroke, or a chord of two.
@immutable
class Binding {
  const Binding(this.first, [this.second]);

  final Keystroke first;
  final Keystroke? second;

  String get label => second == null ? first.label : '${first.label} ${second!.label}';
}

const _names = {
  'Arrow Up': '↑',
  'Arrow Down': '↓',
  'Arrow Left': '←',
  'Arrow Right': '→',
  'Page Up': 'PageUp',
  'Page Down': 'PageDown',
  'Escape': 'Esc',
  'Numpad Add': 'Num+',
  'Numpad Subtract': 'Num-',
  'Numpad 0': 'Num0',
};

/// How a key is written in the palette and the cheat sheet.
String keyName(LogicalKeyboardKey key) {
  final label = key.keyLabel;
  return _names[label] ?? (label.length == 1 ? label.toUpperCase() : label);
}

/// What a key press did, for [KeyRouter.handle].
enum KeyOutcome {
  /// It was not a command's: let the focused widget have it.
  ignored,

  /// It started a chord; the next keystroke finishes it.
  pending,

  /// It ran a command.
  ran,
}

/// Matches key presses against bindings, remembering the first half of a chord.
class KeyRouter<T> {
  Keystroke? get pending => _pending;
  Keystroke? _pending;

  /// The value whose binding the key press completes, if any, given the
  /// bindings of everything that can run now. [run] is called with it.
  KeyOutcome handle(KeyEvent event, Iterable<(T, List<Binding>)> candidates, void Function(T) run) {
    if (event is KeyUpEvent || isModifierKey(event.logicalKey)) return KeyOutcome.ignored;
    final first = _pending;
    if (first != null) {
      // The second half of a chord: whatever it is, the chord ends here.
      _pending = null;
      if (event is KeyRepeatEvent) return KeyOutcome.pending;
      for (final (value, bindings) in candidates) {
        for (final binding in bindings) {
          if (binding.first == first && (binding.second?.matches(event) ?? false)) {
            run(value);
            return KeyOutcome.ran;
          }
        }
      }
      return KeyOutcome.ran; // swallow it, as VS Code does after an unknown chord
    }
    for (final (value, bindings) in candidates) {
      for (final binding in bindings) {
        if (!binding.first.matches(event)) continue;
        if (binding.second != null) {
          if (event is KeyRepeatEvent) return KeyOutcome.pending;
          _pending = binding.first;
          return KeyOutcome.pending;
        }
        run(value);
        return KeyOutcome.ran;
      }
    }
    return KeyOutcome.ignored;
  }

  void cancel() => _pending = null;
}

/// Whether [key] is Ctrl, Shift, Alt or Super, on either side.
bool isModifierKey(LogicalKeyboardKey key) => LogicalKeyboardKey.collapseSynonyms({key}).any(
  (k) => {
    LogicalKeyboardKey.control,
    LogicalKeyboardKey.shift,
    LogicalKeyboardKey.alt,
    LogicalKeyboardKey.meta,
  }.contains(k),
);
