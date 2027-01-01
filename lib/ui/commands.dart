/// Every command in the app, declared once: its name, its keys, and what it
/// does. The key router, the command palette (Ctrl+Shift+P) and the keyboard
/// cheat sheet (Ctrl+K Ctrl+S) all read this one list, so they cannot drift
/// apart. The keys follow VS Code wherever VS Code has an equivalent.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/settings.dart';
import 'app_state.dart';
import 'keys.dart';
import 'line_editing.dart';
import 'shell.dart';

/// Headings for the cheat sheet, in the order it shows them.
enum CommandGroup {
  entries('Entries'),
  editing('Editing'),
  find('Finding'),
  view('View'),
  window('Window');

  const CommandGroup(this.title);
  final String title;
}

class Command {
  const Command({
    required this.id,
    required this.title,
    required this.group,
    this.keys = const [],
    this.textFieldKeys = const [],
    this.run,
    this.available,
  });

  final String id;
  final String title;
  final CommandGroup group;

  /// Keys the app routes to [run].
  final List<Binding> keys;

  /// Keys the text field handles itself: shown in the palette and the cheat
  /// sheet, never intercepted.
  final List<Binding> textFieldKeys;

  /// Null for a command that is only the text field's keys, listed so the
  /// cheat sheet shows them.
  final VoidCallback? run;

  /// When this is false the command is left out of the palette, and its keys go
  /// to whatever has focus.
  final bool Function()? available;

  bool get isAvailable => available?.call() ?? true;

  /// Whether the palette offers it.
  bool get inPalette => run != null && isAvailable;

  /// Every key for it, the text field's first.
  List<Binding> get allKeys => [...textFieldKeys, ...keys];

  String get keyLabel => allKeys.isEmpty ? '' : allKeys.first.label;
}

Binding _ctrl(LogicalKeyboardKey key, {bool shift = false, bool alt = false}) =>
    Binding(Keystroke.ctrl(key, shift: shift, alt: alt));

Binding _plain(LogicalKeyboardKey key, {bool shift = false, bool alt = false}) =>
    Binding(Keystroke(key, shift: shift, alt: alt));

Binding _chord(LogicalKeyboardKey second) =>
    Binding(const Keystroke.ctrl(LogicalKeyboardKey.keyK), Keystroke.ctrl(second));

List<Command> buildCommands(AppState app) {
  final journal = app.journal, editor = app.editor, shell = app.shell, window = app.window;
  final aids = editor.aids;
  bool inEditor() => editor.focus.hasFocus;

  /// In the editor, on an entry that can still be changed.
  bool editing() => inEditor() && !editor.readOnly;
  bool suggesting() => editing() && aids.hasSuggestion;
  bool finding() => editor.findOpen;
  void lines(TextEditingValue Function(TextEditingValue) change) =>
      editor.controller.value = change(editor.controller.value);
  void textSize(int Function(int) change) => journal.changeSettings(
    journal.settings.copyWith(textSize: change(journal.settings.textSize)),
  );
  void settings(Settings Function(Settings) change) =>
      journal.changeSettings(change(journal.settings));

  return [
    // --- entries ---
    Command(
      id: 'entry.new',
      title: 'New entry',
      group: CommandGroup.entries,
      keys: [_ctrl(LogicalKeyboardKey.keyN)],
      run: app.newEntry,
    ),
    Command(
      id: 'entry.save',
      title: 'Save now',
      group: CommandGroup.entries,
      keys: [_ctrl(LogicalKeyboardKey.keyS)],
      run: editor.save,
    ),
    Command(
      id: 'entry.close',
      title: 'Close this entry',
      group: CommandGroup.entries,
      keys: [_ctrl(LogicalKeyboardKey.keyW)],
      run: app.newEntry,
      available: () => editor.entry != null,
    ),
    Command(
      id: 'entry.quickOpen',
      title: 'Go to an entry…',
      group: CommandGroup.entries,
      keys: [_ctrl(LogicalKeyboardKey.keyP)],
      run: () => app.openOrUnlock(Sheet.quickOpen),
    ),
    Command(
      id: 'entry.goToDate',
      title: 'Go to a date…',
      group: CommandGroup.entries,
      keys: [_ctrl(LogicalKeyboardKey.keyG)],
      run: () => app.openOrUnlock(Sheet.goToDate),
    ),
    Command(
      id: 'entry.newer',
      title: 'Newer entry',
      group: CommandGroup.entries,
      keys: [_ctrl(LogicalKeyboardKey.pageUp)],
      run: () => app.step(-1),
      available: () => !journal.isLocked,
    ),
    Command(
      id: 'entry.older',
      title: 'Older entry',
      group: CommandGroup.entries,
      keys: [_ctrl(LogicalKeyboardKey.pageDown)],
      run: () => app.step(1),
      available: () => !journal.isLocked,
    ),
    Command(
      id: 'entry.delete',
      title: 'Delete this entry',
      group: CommandGroup.entries,
      run: app.confirmDelete,
      available: () => editor.entry != null,
    ),
    Command(
      id: 'journal.sync',
      title: 'Sync now',
      group: CommandGroup.entries,
      run: journal.sync.syncNow,
      available: () => journal.sync.configured,
    ),
    Command(
      id: 'journal.lock',
      title: 'Lock the journal',
      group: CommandGroup.entries,
      run: app.lock,
      available: () => !journal.isLocked,
    ),

    // --- editing ---
    Command(
      id: 'edit.undo',
      title: 'Undo',
      group: CommandGroup.editing,
      textFieldKeys: [_ctrl(LogicalKeyboardKey.keyZ)],
      run: () => app.inEditor(const UndoTextIntent(SelectionChangedCause.keyboard)),
    ),
    Command(
      id: 'edit.redo',
      title: 'Redo',
      group: CommandGroup.editing,
      // Flutter's text field knows Ctrl+Shift+Z; Ctrl+Y, VS Code's other redo,
      // is routed here.
      textFieldKeys: [_ctrl(LogicalKeyboardKey.keyZ, shift: true)],
      keys: [_ctrl(LogicalKeyboardKey.keyY)],
      run: () => app.inEditor(const RedoTextIntent(SelectionChangedCause.keyboard)),
    ),
    Command(
      id: 'edit.undoFix',
      title: 'Undo the spelling fix',
      group: CommandGroup.editing,
      // Only straight after a fix; otherwise Ctrl+Z is the text field's undo.
      keys: [_ctrl(LogicalKeyboardKey.keyZ)],
      run: aids.undoFix,
      available: () => editing() && aids.canUndoFix,
    ),
    Command(
      id: 'edit.fixSpelling',
      title: 'Fix the spelling…',
      group: CommandGroup.editing,
      keys: [_ctrl(LogicalKeyboardKey.period)],
      run: aids.openOffer,
      available: () => editing() && aids.wordToFix != null,
    ),
    Command(
      id: 'edit.takeSuggestion',
      title: 'Take the suggestion',
      group: CommandGroup.editing,
      // Whenever the editor has focus: a Tab pressed just as the suggestion
      // goes should not send the next keys out of the editor.
      keys: [_plain(LogicalKeyboardKey.tab)],
      run: aids.takeSuggestion,
      available: editing,
    ),
    Command(
      id: 'edit.takeSuggestedWord',
      title: 'Take one word of the suggestion',
      group: CommandGroup.editing,
      keys: [_ctrl(LogicalKeyboardKey.arrowRight)],
      run: aids.takeSuggestedWord,
      available: suggesting,
    ),
    Command(
      id: 'edit.hideSuggestion',
      title: 'Hide the suggestion',
      group: CommandGroup.editing,
      // Before find's Esc, so a first Esc hides the suggestion, a second closes find.
      keys: [_plain(LogicalKeyboardKey.escape)],
      run: aids.hideSuggestion,
      available: suggesting,
    ),
    Command(
      id: 'edit.spelling',
      title: 'Spelling check on or off',
      group: CommandGroup.editing,
      run: () => settings((s) => s.copyWith(checkSpelling: !s.checkSpelling)),
    ),
    Command(
      id: 'edit.suggestions',
      title: 'Word suggestions on or off',
      group: CommandGroup.editing,
      run: () => settings((s) => s.copyWith(suggestWords: !s.suggestWords)),
    ),
    Command(
      id: 'edit.moveLineUp',
      title: 'Move line up',
      group: CommandGroup.editing,
      keys: [_plain(LogicalKeyboardKey.arrowUp, alt: true)],
      run: () => lines((v) => moveLines(v, -1)),
      available: editing,
    ),
    Command(
      id: 'edit.moveLineDown',
      title: 'Move line down',
      group: CommandGroup.editing,
      keys: [_plain(LogicalKeyboardKey.arrowDown, alt: true)],
      run: () => lines((v) => moveLines(v, 1)),
      available: editing,
    ),
    Command(
      id: 'edit.copyLineUp',
      title: 'Copy line up',
      group: CommandGroup.editing,
      keys: [_plain(LogicalKeyboardKey.arrowUp, shift: true, alt: true)],
      run: () => lines((v) => copyLines(v, -1)),
      available: editing,
    ),
    Command(
      id: 'edit.copyLineDown',
      title: 'Copy line down',
      group: CommandGroup.editing,
      keys: [_plain(LogicalKeyboardKey.arrowDown, shift: true, alt: true)],
      run: () => lines((v) => copyLines(v, 1)),
      available: editing,
    ),
    Command(
      id: 'edit.deleteLine',
      title: 'Delete line',
      group: CommandGroup.editing,
      keys: [_ctrl(LogicalKeyboardKey.keyK, shift: true)],
      run: () => lines(deleteLines),
      available: editing,
    ),
    Command(
      id: 'edit.selectLine',
      title: 'Select line',
      group: CommandGroup.editing,
      keys: [_ctrl(LogicalKeyboardKey.keyL)],
      run: () => lines(selectLine),
      available: inEditor,
    ),
    Command(
      id: 'edit.newLineBelow',
      title: 'New line below',
      group: CommandGroup.editing,
      keys: [_ctrl(LogicalKeyboardKey.enter)],
      run: () => lines(newLineBelow),
      available: editing,
    ),
    Command(
      id: 'edit.wordMoves',
      title: 'Move or delete by word',
      group: CommandGroup.editing,
      textFieldKeys: [_ctrl(LogicalKeyboardKey.arrowLeft), _ctrl(LogicalKeyboardKey.backspace)],
    ),
    Command(
      id: 'edit.documentMoves',
      title: 'Start or end of the entry',
      group: CommandGroup.editing,
      textFieldKeys: [_ctrl(LogicalKeyboardKey.home), _ctrl(LogicalKeyboardKey.end)],
    ),

    // --- finding ---
    Command(
      id: 'find.open',
      title: 'Find in this entry',
      group: CommandGroup.find,
      keys: [_ctrl(LogicalKeyboardKey.keyF)],
      run: app.openFind,
    ),
    Command(
      id: 'find.next',
      title: 'Next match',
      group: CommandGroup.find,
      keys: [_plain(LogicalKeyboardKey.f3)],
      run: () => editor.nextMatch(1),
      available: finding,
    ),
    Command(
      id: 'find.previous',
      title: 'Previous match',
      group: CommandGroup.find,
      keys: [_plain(LogicalKeyboardKey.f3, shift: true)],
      run: () => editor.nextMatch(-1),
      available: finding,
    ),
    Command(
      id: 'find.close',
      title: 'Close find',
      group: CommandGroup.find,
      keys: [_plain(LogicalKeyboardKey.escape)],
      run: app.closeFind,
      available: finding,
    ),
    Command(
      id: 'find.all',
      title: 'Search all entries',
      group: CommandGroup.find,
      keys: [_ctrl(LogicalKeyboardKey.keyF, shift: true)],
      run: app.searchAll,
    ),
    Command(
      id: 'find.related',
      title: 'Entries close in meaning to this one',
      group: CommandGroup.find,
      keys: [_ctrl(LogicalKeyboardKey.keyR, shift: true)],
      run: app.showRelated,
      available: () => !journal.isLocked && editor.entry != null && (app.meaning?.enabled ?? false),
    ),

    Command(
      id: 'find.onThisDay',
      title: 'On this day in earlier years',
      group: CommandGroup.find,
      keys: [_ctrl(LogicalKeyboardKey.keyD, shift: true)],
      run: app.showOnThisDay,
      available: () => !journal.isLocked,
    ),

    // --- view ---
    Command(
      id: 'view.palette',
      title: 'Show all commands',
      group: CommandGroup.view,
      keys: [_ctrl(LogicalKeyboardKey.keyP, shift: true), _plain(LogicalKeyboardKey.f1)],
      run: () => shell.openSheet(Sheet.commands),
    ),
    Command(
      id: 'view.write',
      title: 'Write',
      group: CommandGroup.view,
      keys: [_ctrl(LogicalKeyboardKey.digit1)],
      run: () => app.showPage(JournalPage.write),
    ),
    Command(
      id: 'view.numbers',
      title: 'Numbers',
      group: CommandGroup.view,
      keys: [_ctrl(LogicalKeyboardKey.digit2)],
      run: () => app.showPage(JournalPage.numbers),
    ),
    Command(
      id: 'view.settings',
      title: 'Settings',
      group: CommandGroup.view,
      keys: [_ctrl(LogicalKeyboardKey.comma)],
      run: () => app.showPage(JournalPage.settings),
    ),
    Command(
      id: 'view.sidebar',
      title: 'Pin or unpin the entry sidebar',
      group: CommandGroup.view,
      keys: [_ctrl(LogicalKeyboardKey.keyB)],
      run: app.toggleSidebarPin,
    ),
    Command(
      id: 'view.focusSidebar',
      title: 'Go to the entry sidebar',
      group: CommandGroup.view,
      keys: [_ctrl(LogicalKeyboardKey.keyE, shift: true)],
      run: app.focusSidebar,
    ),
    Command(
      id: 'view.biggerText',
      title: 'Bigger text',
      group: CommandGroup.view,
      keys: [
        _ctrl(LogicalKeyboardKey.equal),
        _ctrl(LogicalKeyboardKey.equal, shift: true),
        _ctrl(LogicalKeyboardKey.numpadAdd),
      ],
      run: () => textSize((size) => size + 1),
    ),
    Command(
      id: 'view.smallerText',
      title: 'Smaller text',
      group: CommandGroup.view,
      keys: [_ctrl(LogicalKeyboardKey.minus), _ctrl(LogicalKeyboardKey.numpadSubtract)],
      run: () => textSize((size) => size - 1),
    ),
    Command(
      id: 'view.resetText',
      title: 'Reset text size',
      group: CommandGroup.view,
      keys: [_ctrl(LogicalKeyboardKey.digit0), _ctrl(LogicalKeyboardKey.numpad0)],
      run: () => textSize((_) => const Settings().textSize),
    ),
    Command(
      id: 'view.theme',
      title: 'Color theme…',
      group: CommandGroup.view,
      keys: [_chord(LogicalKeyboardKey.keyT)],
      run: () => shell.openSheet(Sheet.themes),
    ),
    Command(
      id: 'view.frost',
      title: 'Frosted glass on or off',
      group: CommandGroup.view,
      run: () => settings((s) => s.copyWith(look: s.look.copyWith(glass: !s.look.glass))),
      // While the look is COSMIC's, so is the glass.
      available: () =>
          window.state.blurAvailable && !journal.settings.look.followsCosmic(app.desktop.theme),
    ),
    Command(
      id: 'view.shortcuts',
      title: 'Keyboard shortcuts',
      group: CommandGroup.view,
      keys: [_chord(LogicalKeyboardKey.keyS)],
      run: () => shell.openSheet(Sheet.cheatSheet),
    ),

    // --- window ---
    Command(
      id: 'window.fullscreen',
      title: 'Full screen',
      group: CommandGroup.window,
      keys: [_plain(LogicalKeyboardKey.f11)],
      run: window.toggleFullscreen,
    ),
    Command(
      id: 'window.quit',
      title: 'Quit',
      group: CommandGroup.window,
      keys: [_ctrl(LogicalKeyboardKey.keyQ)],
      run: app.quit,
    ),
  ];
}
