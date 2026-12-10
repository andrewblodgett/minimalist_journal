/// What the window is showing: which page, whether the entry sidebar is out,
/// and which overlay (palette, quick open, theme picker…) is up.
library;

import 'package:flutter/widgets.dart';

enum JournalPage {
  write('Write'),
  numbers('Numbers'),
  settings('Settings');

  const JournalPage(this.title);
  final String title;
}

/// Entries picked on the map, which the sidebar lists alone until cleared.
class PlaceFilter {
  const PlaceFilter(this.label, this.ids);

  /// "12 entries near 40.0150, −105.2705"
  final String label;
  final Set<String> ids;
}

/// The overlays that float under the top bar, one at a time.
enum Sheet { commands, quickOpen, themes, goToDate, cheatSheet, confirmDelete }

class Shell extends ChangeNotifier {
  JournalPage get page => _page;
  JournalPage _page = JournalPage.write;

  Sheet? get sheet => _sheet;
  Sheet? _sheet;

  /// Pinned (Ctrl+B), the sidebar stays beside the text. Otherwise it is
  /// hidden, and slides out over the page while it is peeking: while the
  /// pointer is at the window's left edge or over the sidebar, or the
  /// keyboard is in it.
  bool get sidebarPinned => _sidebarPinned;
  bool _sidebarPinned = false;

  bool get sidebarPeeking => _sidebarPeeking;
  bool _sidebarPeeking = false;

  bool get sidebarShown => _sidebarPinned || _sidebarPeeking;

  /// The sidebar's search, which searches every entry.
  final sidebarQuery = TextEditingController();
  final sidebarSearchFocus = FocusNode(debugLabel: 'sidebar search');
  final sidebarListFocus = FocusNode(debugLabel: 'sidebar list');

  PlaceFilter? get placeFilter => _placeFilter;
  PlaceFilter? _placeFilter;

  /// List only these entries in the sidebar, or (with null) every entry again.
  void filterByPlace(PlaceFilter? filter) {
    if (filter == _placeFilter) return;
    _placeFilter = filter;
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

  void openSheet(Sheet sheet) {
    _sheet = _sheet == sheet ? null : sheet;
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
