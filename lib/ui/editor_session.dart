/// The entry open in the editor, and saving it.
///
/// Text is saved two seconds after you stop typing, on Ctrl+S, and when you
/// switch entries, leave the Write page or close the window. A new page is not
/// saved until it has some text. If sync brings in another computer's edit of
/// the open entry, the editor shows it when nothing typed here is unsaved;
/// otherwise the next save keeps both versions (see Vault.saveEdit).
///
/// When a save fails (a full disk, say), the text stays in the editor, which will
/// not open anything else until it is saved, and keeps trying.
///
/// An entry opens read-only once it is more than a day old ([changeableFor]).
/// The clock is asked each time, so an entry left open past its day locks
/// at the next change, after what was typed is saved. It then takes later notes
/// ([noteDraft]), which are saved with everything else.
library;

import 'dart:async';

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

/// How long after a failed save to try again.
const retryDelay = Duration(seconds: 10);

/// How long the page's surroundings take to fade out when typing starts, and
/// back in when the mouse moves.
const typingFade = Duration(milliseconds: 400);

class EditorSession extends ChangeNotifier {
  /// With [words], the editor checks spelling and suggests words (see
  /// writing_aids.dart); without, it is plain.
  EditorSession(this.journal, {WordKnowledge? words}) {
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
  final controller = EditorTextController();
  final focus = FocusNode(debugLabel: 'editor');
  late final WritingAids aids;

  /// A later note being written under an entry that can no longer be changed. The
  /// next [save] adds it to the entry.
  final noteDraft = TextEditingController();

  /// Which page is open, counting up with each one opened. The text field is made
  /// anew for each, so that undo never reaches back into another page's text.
  int get page => _page;
  int _page = 0;

  /// Null for a new page that has not been saved yet.
  Entry? get entry => _entry;
  Entry? _entry;

  /// True for an entry more than a day old, which can be read but not changed.
  bool get readOnly => !(_entry?.changeableAt(DateTime.now()) ?? true);

  /// The blob SHA of the entry's file as this editor last saw it, so a save can
  /// tell when sync replaced the file in the meantime.
  String? _onDisk;

  /// When a new page was opened: its date until it is saved.
  Moment get started => _entry?.created ?? _started;
  Moment _started = Moment.now();

  /// Today's prompt, shown on an empty new page and kept with the entry.
  String? get prompt => _entry == null ? _prompt : _entry!.prompt;
  String? _prompt;

  /// Where the entry was written. For a new page it arrives a moment after
  /// opening (GeoClue can take a few seconds).
  Location? get location => _entry?.location ?? _location;
  Location? _location;

  /// The tracker form's values for this entry, by field id.
  Map<String, Object?> get trackers => _entry?.trackers ?? _trackers;
  Map<String, Object?> _trackers = {};

  bool get dirty => _dirty;
  bool _dirty = false;

  /// "saved 9:14", or empty while typing.
  String get status => _status;
  String _status = '';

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

  /// A blank page. Like [open], answers false, and changes nothing, when the
  /// page already open cannot be saved.
  bool newEntry() {
    if (!save()) return false;
    _page++;
    _entry = null;
    _onDisk = null;
    _started = Moment.now();
    _prompt = journal.prompts.isEmpty ? null : promptFor(_started.wall, journal.prompts);
    _location = null;
    _trackers = {};
    _setText('');
    _status = '';
    notifyListeners();
    _stampLocation();
    return true;
  }

  bool open(Entry entry) {
    if (entry.id == _entry?.id) return true;
    if (!save()) return false;
    _page++;
    _entry = entry;
    _onDisk = journal.vault?.fileSha(entry.id);
    _setText(entry.body);
    _status = '';
    notifyListeners();
    return true;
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
    final saved = _entry;
    if (saved == null) {
      _location = found;
    } else if (saved.location == null) {
      // Saved before the fix arrived: still the place it was started.
      _write(saved.copyWith(location: found));
    }
    notifyListeners();
  }

  // --- typing and saving ---

  void _onEdit() {
    if (_settingText) return;
    final text = controller.text;
    // Only the selection moved, or the writing aids are drawn again.
    if (text == _lastText) return;
    if (readOnly) {
      _putBackText();
      return;
    }
    _lastText = text;
    _updateFind();
    _dirty = true;
    _words = wordCount(text);
    _status = '';
    _typing = true;
    _autosave?.cancel();
    _autosave = Timer(autosaveDelay, save);
    notifyListeners();
  }

  /// Undoes a change made to a read-only entry by a way around the text field's
  /// own read-only switch, such as Ctrl+Z.
  void _putBackText() {
    _settingText = true;
    controller.value = TextEditingValue(
      text: _lastText,
      selection: TextSelection.collapsed(offset: _lastText.length),
    );
    _settingText = false;
  }

  void stopTyping() {
    if (!_typing) return;
    _typing = false;
    notifyListeners();
  }

  /// Save what was typed. Answers false when it could not be, and then tries
  /// again every [retryDelay]; [Journal.saveProblem] says why.
  bool save() {
    _autosave?.cancel();
    if (journal.vault == null) return true;
    _addNote();
    if (!_dirty) return true;
    final body = controller.text;
    final current = _entry;
    if (current == null && body.trim().isEmpty) return true; // nothing written yet
    final saved = current == null
        ? Entry.create(
            body: body,
            prompt: _prompt,
            at: _started,
            location: _location,
            trackers: _trackers,
          )
        : current.edited(body);
    if (!_write(saved)) return false;
    _dirty = false;
    _status = 'saved ${clockTime(saved.modified.wall)}';
    notifyListeners();
    return true;
  }

  /// Put what is in [noteDraft] under the open entry, still to be written.
  void _addNote() {
    final text = noteDraft.text.trim();
    final current = _entry;
    if (text.isEmpty || current == null || !readOnly) return;
    _entry = current.copyWith(laterNotes: [...current.laterNotes, LaterNote(Moment.now(), text)]);
    _dirty = true;
    noteDraft.clear();
  }

  /// Take back a later note, for a day after it was added.
  void removeNote(LaterNote note) {
    final current = _entry;
    if (current == null || !note.removableAt(DateTime.now())) return;
    _write(
      current.copyWith(
        laterNotes: [
          for (final kept in current.laterNotes)
            if (kept != note) kept,
        ],
        modified: Moment.now(),
      ),
    );
    notifyListeners();
  }

  /// Write the open entry as [changed] to its file.
  bool _write(Entry changed) {
    final sha = journal.writeEntry(changed, _onDisk);
    if (sha == null) {
      if (_entry != null) _entry = changed; // kept here, to be saved with the text
      _dirty = true;
      _status = '';
      _autosave?.cancel();
      _autosave = Timer(retryDelay, save);
      notifyListeners();
      return false;
    }
    _entry = changed;
    _onDisk = sha;
    journal.entrySaved(changed);
    return true;
  }

  /// Fill in one field of the tracker form.
  void setTracker(String fieldId, Object? value) {
    if (readOnly) return;
    final values = {...trackers};
    if (value == null) {
      values.remove(fieldId);
    } else {
      values[fieldId] = value;
    }
    final current = _entry;
    if (current == null) {
      _trackers = values;
      if (controller.text.trim().isNotEmpty) {
        _dirty = true;
        save();
      }
    } else {
      _write(current.copyWith(trackers: values, modified: Moment.now()));
    }
    notifyListeners();
  }

  /// Correct where this entry was written: a spot set by hand ("manual"), or
  /// the home spot ("home").
  void setLocation(Location spot) {
    if (readOnly) return;
    final current = _entry;
    if (current == null) {
      _location = spot;
      _locating++; // a fix still on its way must not replace this
    } else {
      _write(current.copyWith(location: spot, modified: Moment.now()));
    }
    notifyListeners();
  }

  /// Move the open entry to the trash and start a blank page.
  void deleteEntry() {
    save(); // so what comes back from the trash is what was on the page
    final current = _entry;
    if (current != null && !journal.deleteEntry(current.id)) return;
    _dirty = false;
    _entry = null;
    newEntry();
  }

  void _onJournalChanged() {
    final current = _entry;
    final unlocked = journal.unlocked;
    if (current == null || _dirty || unlocked == null) return;
    final newer = unlocked.newerVersion(current.id, _onDisk);
    if (newer == null) return;
    final (entry, sha) = newer;
    _entry = entry;
    _onDisk = sha;
    _setText(entry.body);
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
    noteDraft.dispose();
    focus.dispose();
    super.dispose();
  }
}
