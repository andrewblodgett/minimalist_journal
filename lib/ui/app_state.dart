/// The desktop app's parts in one place (the journal, the open entry, what the
/// window shows, the window itself), and the actions commands run on them.
library;

import 'package:flutter/widgets.dart';

import '../core/entry.dart';
import '../platform/window.dart';
import 'commands.dart';
import 'editor_session.dart';
import 'journal.dart';
import 'keys.dart';
import 'meaning_search.dart';
import 'report_keeper.dart';
import 'shell.dart';

class AppState {
  AppState({
    required this.journal,
    required this.editor,
    required this.shell,
    required this.window,
    this.meaning,
    this.userFonts = const [],
  }) {
    commands = buildCommands(this);
    window.onCloseRequested = quit;
  }

  final Journal journal;
  final EditorSession editor;
  final Shell shell;
  final AppWindow window;

  /// Search by meaning, or null where the app runs without it (most tests).
  final MeaningSearch? meaning;

  /// The Numbers page's report, kept between visits.
  final reports = ReportKeeper();

  /// Families loaded from the fonts folder, offered beside the bundled ones.
  final List<String> userFonts;
  late final List<Command> commands;

  /// The passphrase field in the sidebar, shown while locked.
  final unlockFocus = FocusNode(debugLabel: 'unlock');
  final findFocus = FocusNode(debugLabel: 'find');

  final _router = KeyRouter<Command>();

  /// The frost setting last sent to the window.
  bool? _frostAsked;

  /// Connect to the window, unlock with a remembered key, and start syncing.
  Future<void> start() async {
    journal.addListener(_followFrostSetting);
    await window.connect();
    _followFrostSetting();
    await journal.unlockWithRemembered();
    journal.startSyncing();
    focusEditor();
  }

  void _followFrostSetting() {
    final frost = journal.settings.frost;
    if (frost == _frostAsked) return;
    _frostAsked = frost;
    window.setFrost(frost);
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

  void lock() {
    if (!editor.newEntry()) return; // what is not saved would be lost
    editor.closeFind();
    shell
      ..filterList(null)
      ..sidebarQuery.clear();
    journal.lock();
  }

  // --- moving around ---

  void showPage(JournalPage page) {
    if (shell.page == JournalPage.write && page != JournalPage.write) {
      editor
        ..save()
        ..stopTyping(); // or the top bar would stay faded on the other page
    }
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

  /// Pin the sidebar beside the text, or unpin it so it hides.
  void toggleSidebarPin() {
    shell.togglePin();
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

  /// Save, try one last sync, and close the window. If the page cannot be
  /// saved, ask first.
  Future<void> quit() async {
    if (editor.save()) {
      await _syncAndClose();
    } else if (shell.sheet != Sheet.confirmQuit) {
      shell.openSheet(Sheet.confirmQuit);
    }
  }

  /// Close even though the page could not be saved.
  Future<void> quitWithoutSaving() async {
    shell.closeSheet();
    await _syncAndClose();
  }

  Future<void> _syncAndClose() async {
    await journal.syncBeforeClosing();
    await window.close();
  }

  void _afterFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) => action());
    WidgetsBinding.instance.scheduleFrame();
  }

  void dispose() {
    journal.removeListener(_followFrostSetting);
    reports.dispose();
    unlockFocus.dispose();
    findFocus.dispose();
  }
}
