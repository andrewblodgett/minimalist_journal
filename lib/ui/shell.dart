/// What the window is showing: which page, whether the entry sidebar is out,
/// and which overlay (palette, quick open, theme picker…) is up.
library;

import 'package:flutter/widgets.dart';

import '../core/entry.dart';

enum JournalPage {
  write('Write'),
  numbers('Numbers'),
  settings('Settings');

  const JournalPage(this.title);
  final String title;
}

enum SettingsSection {
  look('Look'),
  text('Text'),
  writing('Writing'),
  search('Search'),
  trackers('Trackers'),
  home('Home'),
  sync('Sync'),
  phone('Phone'),
  passphrase('Passphrase'),
  reminder('Reminder'),
  deleted('Recently deleted'),
  oldEntries('Old entries'),
  export('Export'),
  about('About');

  const SettingsSection(this.title);
  final String title;
}

/// Which entries the sidebar lists alone, in place of every entry, until
/// cleared.
sealed class ListFilter {
  const ListFilter();
}

/// Entries picked on the map.
class PlaceFilter extends ListFilter {
  const PlaceFilter(this.label, this.ids);

  /// "12 entries near Boulder, CO"
  final String label;
  final Set<String> ids;
}

/// The entries close in meaning to [entry], asked for by command. The
/// sidebar works them out as it lists them, so they follow the model's
/// reading. They are a passing look: hiding the sidebar clears them.
class RelatedFilter extends ListFilter {
  const RelatedFilter(this.entry);

  final Entry entry;
}

/// The entries from the same day of earlier years as [day]. Like [RelatedFilter], a
/// passing look.
class OnThisDayFilter extends ListFilter {
  const OnThisDayFilter(this.day);

  final DateTime day;
}

/// The overlays that float under the top bar, one at a time.
enum Sheet { commands, quickOpen, themes, goToDate, cheatSheet, confirmDelete, unsaved }

class Shell extends ChangeNotifier {
  Shell({this._sidebarPinned = false});

  JournalPage get page => _page;
  JournalPage _page = JournalPage.write;

  Sheet? get sheet => _sheet;
  Sheet? _sheet;

  /// Pinned (Ctrl+B), the sidebar stays beside the text. Otherwise it is
  /// hidden, and slides out over the page while it is peeking: while the
  /// pointer is at the window's left edge or over the sidebar, or the
  /// keyboard is in it.
  bool get sidebarPinned => _sidebarPinned;
  bool _sidebarPinned;

  bool get sidebarPeeking => _sidebarPeeking;
  bool _sidebarPeeking = false;

  bool get sidebarShown => _sidebarPinned || _sidebarPeeking;

  /// The sidebar's search, which searches every entry.
  final sidebarQuery = TextEditingController();
  final sidebarSearchFocus = FocusNode(debugLabel: 'sidebar search');
  final sidebarListFocus = FocusNode(debugLabel: 'sidebar list');

  ListFilter? get listFilter => _listFilter;
  ListFilter? _listFilter;

  /// List only these entries in the sidebar, or (with null) every entry again.
  void filterList(ListFilter? filter) {
    if (filter == _listFilter) return;
    _listFilter = filter;
    notifyListeners();
  }

  /// The first half of a chord, shown in the top bar until the second key.
  String? get pendingChord => _pendingChord;
  String? _pendingChord;

  void show(JournalPage page) {
    if (page == _page) return;
    _page = page;
    _sheet = null;
    _sidebarPeeking = false; // only the Write page has the sidebar
    notifyListeners();
  }

  /// Show Settings, scrolled to [section].
  void showSettings(SettingsSection section) {
    _settingsSection = section;
    show(JournalPage.settings);
    notifyListeners();
  }

  SettingsSection? _settingsSection;

  /// The section to scroll to, given once.
  SettingsSection? takeSettingsSection() {
    final section = _settingsSection;
    _settingsSection = null;
    return section;
  }

  /// Open [sheet], or close it if it is open already.
  void openSheet(Sheet sheet) => _sheet == sheet ? closeSheet() : showSheet(sheet);

  void showSheet(Sheet sheet) {
    _sheet = sheet;
    notifyListeners();
  }

  void closeSheet() {
    if (_sheet == null) return;
    _sheet = null;
    notifyListeners();
  }

  void togglePin() {
    _sidebarPinned = !_sidebarPinned;
    _sidebarPeeking = false;
    notifyListeners();
  }

  /// Show the Write page with the sidebar out.
  void openSidebar() {
    if (_page == JournalPage.write && sidebarShown) return;
    _page = JournalPage.write;
    if (!_sidebarPinned) _sidebarPeeking = true;
    _sheet = null;
    notifyListeners();
  }

  set sidebarPeeking(bool peeking) {
    if (peeking == _sidebarPeeking) return;
    _sidebarPeeking = peeking;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!sidebarShown && _listFilter is! PlaceFilter) _listFilter = null;
    super.notifyListeners();
  }

  set pendingChord(String? label) {
    if (label == _pendingChord) return;
    _pendingChord = label;
    notifyListeners();
  }

  @override
  void dispose() {
    sidebarQuery.dispose();
    sidebarSearchFocus.dispose();
    sidebarListFocus.dispose();
    super.dispose();
  }
}
