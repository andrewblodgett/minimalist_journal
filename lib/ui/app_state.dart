/// The desktop app's parts in one place (the journal, the open entry, what the
/// window shows, the window itself), and the actions commands run on them.
library;

import 'dart:async';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../core/entry.dart';
import '../core/stats.dart' show dayOf;
import '../platform/sleep.dart';
import 'auto_lock.dart';
import 'commands.dart';
import 'editor_session.dart';
import 'journal.dart';
import 'keys.dart';
import 'meaning_search.dart';
import 'place_namer.dart';
import 'report_keeper.dart';
import 'shell.dart';

class AppState {
  AppState({
    required this.journal,
    required this.editor,
    required this.shell,
    required this.window,
    DesktopThemeWatcher? desktop,
    this.meaning,
    PlaceNamer? placeNamer,
    this.userFonts = const [],
  }) : desktop = desktop ?? DesktopThemeWatcher.fixed(DesktopTheme.unknown),
       placeNamer = placeNamer ?? PlaceNamer() {
    commands = buildCommands(this);
    window.onCloseRequested = quit;
    shell.addListener(_endPreviewWithPicker);
  }

  final Journal journal;
  final EditorSession editor;
  final Shell shell;
  final AppWindow window;

  /// The COSMIC desktop's theme, which the look follows.
  final DesktopThemeWatcher desktop;

  /// Search by meaning, or null where the app runs without it (most tests).
  final MeaningSearch? meaning;

  /// Names the towns entries were written in.
  final PlaceNamer placeNamer;

  late final autoLock = AutoLock(journal, lock: lock);

  /// The Numbers page's report, kept between visits.
  final reports = ReportKeeper();

  /// Families loaded from the fonts folder, offered beside the bundled ones.
  final List<String> userFonts;
  late final List<Command> commands;

  /// The passphrase field in the sidebar, shown while locked.
  final unlockFocus = FocusNode(debugLabel: 'unlock');
  final findFocus = FocusNode(debugLabel: 'find');

  final _router = KeyRouter<Command>();

  /// Unlock with a remembered key, and start syncing.
  Future<void> start() async {
    await journal.unlockWithRemembered();
    journal.sync.start();
    autoLock.listenForSleep(computerSleeps());
    unawaited(placeNamer.load());
    focusEditor();
  }

  /// Run the command a key press belongs to, if any. Called for every key
  /// press the focused widget did not handle itself.
  KeyEventResult onKey(KeyEvent event) {
    final candidates = [
      for (final command in commands)
        if (command.keys.isNotEmpty && command.run != null && command.isAvailable)
          (command, command.keys),
    ];
    final outcome = _router.handle(event, candidates, (command) => command.run!());
    final pending = _router.pending;
    shell.pendingChord = pending?.label;
    return outcome == KeyOutcome.ignored ? KeyEventResult.ignored : KeyEventResult.handled;
  }

  /// A theme is only tried on while its picker is open.
  void _endPreviewWithPicker() {
    if (shell.sheet != Sheet.themes) journal.endPreview();
  }

  // --- entries ---

  void newEntry() {
    editor.newEntry();
    showPage(JournalPage.write);
  }

  void openEntry(Entry entry) {
    editor.open(entry);
    showPage(JournalPage.write);
  }

  /// Open the entry [by] places down the list (newest first) from this one.
  void step(int by) {
    final entries = journal.entries;
    if (entries.isEmpty) return;
    final current = editor.entry;
    final at = current == null ? -1 : entries.indexWhere((e) => e.id == current.id);
    final target = (at + by).clamp(0, entries.length - 1);
    if (target != at) openEntry(entries[target]);
  }

  void confirmDelete() => shell.openSheet(Sheet.confirmDelete);

  void deleteEntry() {
    shell.closeSheet();
    editor.deleteEntry();
    focusEditor();
  }

  /// Put the entries out of reach again. What could not be saved stays open, as
  /// locking would lose it; so does a page not yet begun, with the tracker answers
  /// that may be on it.
  void lock() {
    if (!saveEverything()) return;
    if (editor.entry != null) editor.newEntry();
    shell
      ..filterList(null)
      ..closeSheet(); // it may list entries
    reports.forget();
    journal.lock();
  }

  // --- moving around ---

  void showPage(JournalPage page) {
    editor.stopTyping(); // or the top bar would still be faded on the new page
    if (shell.page == JournalPage.write && page != JournalPage.write) editor.save();
    shell.show(page);
    if (page == JournalPage.write) focusEditor();
  }

  /// Open an overlay that needs the entries, or point at the unlock field.
  void openOrUnlock(Sheet sheet) {
    if (journal.isLocked) {
      focusUnlock();
    } else {
      shell.openSheet(sheet);
    }
  }

  /// Pin the sidebar beside the text, or unpin it so it hides. This computer
  /// remembers which.
  void toggleSidebarPin() {
    shell.togglePin();
    journal.changeConfig(journal.config.copyWith(sidebarPinned: shell.sidebarPinned));
    if (!shell.sidebarPinned) focusEditor();
  }

  void focusSidebar() {
    shell.openSidebar();
    _afterFrame(() => (journal.isLocked ? unlockFocus : shell.sidebarListFocus).requestFocus());
  }

  /// List just [filter]'s entries in the sidebar (from a dot on the map).
  void showPlace(PlaceFilter filter) => _showFiltered(filter);

  /// List the entries close in meaning to the open one in the sidebar.
  void showRelated() {
    if (editor.entry case final entry?) _showFiltered(RelatedFilter(entry));
  }

  /// List the entries from the open page's day of earlier years in the sidebar.
  void showOnThisDay() => _showFiltered(OnThisDayFilter(dayOf(editor.started)));

  void _showFiltered(ListFilter filter) {
    shell
      ..openSidebar()
      ..filterList(filter);
    showPage(JournalPage.write);
    _afterFrame(shell.sidebarListFocus.requestFocus);
  }

  void searchAll() {
    shell.openSidebar();
    _afterFrame(() => (journal.isLocked ? unlockFocus : shell.sidebarSearchFocus).requestFocus());
  }

  void focusUnlock() {
    shell.openSidebar();
    _afterFrame(unlockFocus.requestFocus);
  }

  void focusEditor() => _afterFrame(editor.focus.requestFocus);

  void openFind() {
    showPage(JournalPage.write);
    editor.openFind();
    _afterFrame(findFocus.requestFocus);
  }

  void closeFind() {
    editor.closeFind();
    focusEditor();
  }

  /// Send a text-editing intent (undo, redo) to the editor.
  void inEditor(Intent intent) {
    showPage(JournalPage.write);
    _afterFrame(() {
      final context = editor.focus.context;
      if (context != null) Actions.maybeInvoke(context, intent);
    });
  }

  // --- leaving ---

  /// Answers whether nothing is left that only this window holds.
  bool saveEverything() {
    final form = journal.savePending();
    final page = editor.save();
    return form && page;
  }

  /// Save, try one last sync, and close the window. If the page cannot be saved,
  /// the window stays open and asks what to do.
  Future<void> quit() async {
    if (!saveEverything()) {
      await window.stayOpen();
      shell.showSheet(Sheet.unsaved);
      return;
    }
    await journal.sync.syncBeforeClosing();
    await window.close();
  }

  Future<void> quitWithoutSaving() => window.close();

  void _afterFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) => action());
    WidgetsBinding.instance.scheduleFrame();
  }

  void dispose() {
    shell.removeListener(_endPreviewWithPicker);
    reports.dispose();
    autoLock.dispose();
    placeNamer.dispose();
    unlockFocus.dispose();
    findFocus.dispose();
  }
}
