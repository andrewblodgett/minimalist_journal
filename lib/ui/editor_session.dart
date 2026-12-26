/// The entry open in the editor, and saving it.
///
/// The text and the tracker form are saved two seconds after you stop changing
/// them, on Ctrl+S, and when you switch entries, leave the Write page or close
/// the window. A new page is dated by the first thing you put on it, and is not
/// saved until it has some text or a tracker filled in. If sync brings in
/// another computer's edit of the open entry, the editor shows it when nothing
/// changed here is unsaved; otherwise the next save keeps both versions (see
/// Vault.saveEdit).
///
/// If a save fails (a full disk, say), the page stays open until one succeeds:
/// the editor will not move to another entry and lose it.
///
/// An entry opens read-only once it is more than a day old ([changeableFor]).
/// The clock is asked each time, so an entry left open past its day locks
/// at the next change, after what was typed is saved.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import '../core/entry.dart';
import '../core/moment.dart';
import '../core/prompts.dart';
import '../core/search.dart';
import '../core/text.dart';
import 'journal.dart';
import 'writing_aids.dart';

const autosaveDelay = Duration(seconds: 2);

/// How long after a failed save the editor tries again.
const retrySaveAfter = Duration(seconds: 10);

/// How long the page's surroundings take to fade out when typing starts, and
/// back in when the mouse moves.
const typingFade = Duration(milliseconds: 400);

class EditorSession extends ChangeNotifier {
  /// With [words], the editor checks spelling and suggests words (see
  /// writing_aids.dart); without, it is plain.
  EditorSession(this.journal, {WordKnowledge? words, this.clock = DateTime.now}) {
    aids = WritingAids(
      controller: controller,
      focus: focus,
      settings: () => journal.settings,
      knowledge: words,
      canChange: () => !readOnly,
    );
    controller.aids = aids; // so it can draw them
    controller.addListener(_onEdit);
    journal.addListener(_onJournalChanged);
    newEntry();
  }

  final Journal journal;

  /// Tells the time (tests move it on).
  final DateTime Function() clock;

  final controller = EditorTextController();
  final focus = FocusNode(debugLabel: 'editor');
  late final WritingAids aids;

  /// Which page is open, by number: it changes when another entry or a blank
  /// page opens, but not when a new page is first saved. What belongs to one
  /// page alone, such as its undo history, is keyed by it.
  int get page => _page;
  int _page = 0;

  /// Null for a new page that has not been saved yet.
  Entry? get entry => _entry;
  Entry? _entry;

  /// True for an entry more than a day old, which can be read but not changed.
  bool get readOnly => !(_entry?.changeableAt(clock()) ?? true);

  /// The blob SHA of the entry's file as this editor last saw it, so a save can
  /// tell when sync replaced the file in the meantime.
  String? _onDisk;

  /// The entry's date and time. For a new page, when it was opened, and then
  /// when the first thing was put on it.
  Moment get started => _entry?.created ?? _started;
  late Moment _started = _now;

  Moment get _now {
    final local = clock();
    return Moment(local, local.timeZoneOffset);
  }

  /// Today's prompt, shown on an empty new page and kept with the entry.
  String? get prompt => _entry == null ? _prompt : _entry!.prompt;
  String? _prompt;

  /// Where the entry was written. For a new page it arrives a moment after
  /// opening (GeoClue can take a few seconds).
  Location? get location => _location;
  Location? _location;

  /// The tracker form's values for this entry, by field id.
  Map<String, Object?> get trackers => _trackers;
  Map<String, Object?> _trackers = const {};

  bool get dirty => _dirty;
  bool _dirty = false;

  /// "saved 9:14", why the page could not be saved, or empty while typing.
  String get status => _status;
  String _status = '';

  /// The last save failed, so what is on the page is only in memory.
  bool get saveFailed => _saveFailed;
  bool _saveFailed = false;

  /// True from a keystroke until the mouse moves: the page's surroundings fade
  /// (over [typingFade]).
  bool get typing => _typing;
  bool _typing = false;

  int get words => _words;
  int _words = 0;

  Timer? _autosave;
  bool _settingText = false;

  /// The text as [_onEdit] last saw it.
  String _lastText = '';
  int _locating = 0;

  // --- opening ---

  /// A blank page. Answers false, and stays, if the open page cannot be saved.
  bool newEntry() {
    if (!save()) return false;
    _showBlankPage();
    return true;
  }

  void _showBlankPage() {
    _started = _now;
    _prompt = journal.prompts.isEmpty ? null : promptFor(_started.wall, journal.prompts);
    _turnTo(null);
    _stampLocation();
  }

  /// Open [entry], unless the open page cannot be saved.
  void open(Entry entry) {
    if (entry.id == _entry?.id || !save()) return;
    _turnTo(entry);
  }

  /// Show [entry], or a blank page.
  void _turnTo(Entry? entry) {
    _page++;
    _locating++; // a fix still on its way belongs to the page being left
    _autosave?.cancel();
    _status = '';
    _saveFailed = false;
    _show(entry, entry == null ? null : journal.vault?.fileSha(entry.id));
    notifyListeners();
  }

  void _show(Entry? entry, String? onDisk) {
    _entry = entry;
    _onDisk = onDisk;
    _location = entry?.location;
    _trackers = entry?.trackers ?? const {};
    _setText(entry?.body ?? '');
  }

  void _setText(String text) {
    _settingText = true;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _settingText = false;
    _lastText = text;
    _words = wordCount(text);
    _dirty = false;
    _updateFind();
  }

  Future<void> _stampLocation() async {
    final request = ++_locating;
    final found = await journal.locate();
    if (request != _locating || found == null) return; // another page was opened since
    _location = found;
    if (_entry != null) {
      // Saved before the fix arrived: still the place it was started.
      _dirty = true;
      save();
    }
    notifyListeners();
  }

  // --- typing and saving ---

  void _onEdit() {
    if (_settingText) return;
    final text = controller.text;
    // Only the selection moved, or the writing aids are drawn again.
    if (text == _lastText) return;
    _lastText = text;
    _updateFind();
    _words = wordCount(text);
    _typing = true;
    _changed();
  }

  /// Something on the page changed: save it soon.
  void _changed() {
    if (_entry == null && !_dirty) _started = _now;
    _dirty = true;
    if (!_saveFailed) _status = '';
    _autosave?.cancel();
    _autosave = Timer(autosaveDelay, save);
    notifyListeners();
  }

  void stopTyping() {
    if (!_typing) return;
    _typing = false;
    notifyListeners();
  }

  /// Save the page if it changed. Answers false if it could not be, in which
  /// case [status] says so and it is tried again shortly.
  bool save() {
    _autosave?.cancel();
    final vault = journal.vault;
    if (!_dirty || vault == null) return true;
    final current = _entry;
    if (current == null && controller.text.trim().isEmpty && _trackers.isEmpty) {
      // Emptied again before it was ever saved.
      _dirty = false;
      _saveFailed = false;
      _status = '';
      return true;
    }
    final saved = _pageAsEntry(current);
    try {
      _onDisk = vault.saveEdit(saved, _onDisk);
    } on FileSystemException {
      _saveFailed = true;
      _status = 'Not saved: the journal folder cannot be written to. Trying again…';
      _autosave = Timer(retrySaveAfter, save);
      notifyListeners();
      return false;
    }
    _entry = saved;
    _dirty = false;
    _saveFailed = false;
    _status = 'saved ${clockTime(saved.modified.wall)}';
    journal.entrySaved(saved);
    notifyListeners();
    return true;
  }

  Entry _pageAsEntry(Entry? current) => current == null
      ? Entry.create(
          body: controller.text,
          prompt: _prompt,
          at: _started,
          location: _location,
          trackers: _trackers,
        )
      : current.copyWith(
          body: controller.text,
          location: _location,
          trackers: _trackers,
          modified: _now,
        );

  /// Fill in one field of the tracker form, or clear it with null.
  void setTracker(String fieldId, Object? value) {
    if (readOnly || value == _trackers[fieldId]) return;
    _trackers = {
      for (final MapEntry(key: id, value: answer) in _trackers.entries)
        if (id != fieldId) id: answer,
      fieldId: ?value,
    };
    _changed();
  }

  /// Correct where this entry was written: a spot set by hand ("manual"), or
  /// the home spot ("home").
  void setLocation(Location spot) {
    if (readOnly) return;
    _location = spot;
    _locating++; // a fix still on its way must not replace this
    if (_entry != null) {
      _dirty = true;
      save();
    }
    notifyListeners();
  }

  /// Delete the open entry and start a blank page.
  void deleteEntry() {
    final current = _entry;
    _dirty = false;
    if (current != null) journal.entryDeleted(current.id);
    _showBlankPage();
  }

  void _onJournalChanged() {
    final current = _entry;
    final unlocked = journal.unlocked;
    if (current == null || _dirty || unlocked == null) return;
    final newer = unlocked.newerVersion(current.id, _onDisk);
    if (newer == null) return;
    final (entry, sha) = newer;
    _show(entry, sha);
    notifyListeners();
  }

  // --- find in this entry ---

  bool get findOpen => _findOpen;
  bool _findOpen = false;
  String get findQuery => _findQuery;
  String _findQuery = '';
  List<Span> get matches => _matches;
  List<Span> _matches = const [];
  int get currentMatch => _currentMatch;
  int _currentMatch = 0;

  void openFind() {
    _findOpen = true;
    final selection = controller.selection;
    if (selection.isValid && !selection.isCollapsed) {
      setFindQuery(selection.textInside(controller.text));
    }
    notifyListeners();
  }

  void closeFind() {
    _findOpen = false;
    _findQuery = '';
    _matches = const [];
    notifyListeners();
  }

  void setFindQuery(String query) {
    _findQuery = query;
    _currentMatch = 0;
    _updateFind();
    _selectMatch();
    notifyListeners();
  }

  void nextMatch(int step) {
    if (_matches.isEmpty) return;
    _currentMatch = (_currentMatch + step) % _matches.length;
    _selectMatch();
    notifyListeners();
  }

  void _updateFind() {
    _matches = _findQuery.isEmpty ? const [] : matchSpans(controller.text, _findQuery);
    if (_currentMatch >= _matches.length) _currentMatch = 0;
  }

  void _selectMatch() {
    if (_matches.isEmpty) return;
    final (start, end) = _matches[_currentMatch];
    controller.selection = TextSelection(baseOffset: start, extentOffset: end);
  }

  @override
  void dispose() {
    save();
    _autosave?.cancel();
    journal.removeListener(_onJournalChanged);
    aids.dispose();
    controller.dispose();
    focus.dispose();
    super.dispose();
  }
}
