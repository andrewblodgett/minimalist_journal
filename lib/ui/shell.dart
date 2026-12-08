/// What the window is showing: which page, whether the entry sidebar is open,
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

/// The overlays that float under the top bar, one at a time.
enum Sheet { commands, quickOpen, themes, goToDate, cheatSheet, confirmDelete }

class Shell extends ChangeNotifier {
  JournalPage get page => _page;
  JournalPage _page = JournalPage.write;

  Sheet? get sheet => _sheet;
  Sheet? _sheet;

  bool get sidebarOpen => _sidebarOpen;
  bool _sidebarOpen = true;

  /// The sidebar's search, which searches every entry.
  final sidebarQuery = TextEditingController();
  final sidebarSearchFocus = FocusNode(debugLabel: 'sidebar search');
  final sidebarListFocus = FocusNode(debugLabel: 'sidebar list');

  /// The first half of a chord, shown in the top bar until the second key.
  String? get pendingChord => _pendingChord;
  String? _pendingChord;

  void show(JournalPage page) {
    if (page == _page) return;
    _page = page;
    _sheet = null;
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

  void toggleSidebar() {
    _sidebarOpen = !_sidebarOpen;
    notifyListeners();
  }

  void openSidebar() {
    _page = JournalPage.write;
    if (_sidebarOpen) return;
    _sidebarOpen = true;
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
