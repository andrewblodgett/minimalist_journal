/// Spelling and suggestions in the editor.
///
/// When a space or a new line follows a word, a plain slip in it ("teh",
/// "dont", "i") is fixed. Backspace straight after puts back what you typed,
/// and so does Ctrl+Z; either way that word is then left alone. A word that
/// looks wrong but has no plain fix gets a wavy underline once the caret
/// leaves it, and Ctrl+. or a right-click lists the likeliest fixes.
///
/// At the end of the text, the likely rest of the word you are typing (or of a
/// phrase you often write) shows faintly after the caret. Tab takes it,
/// Ctrl+Right takes one word of it, Esc hides it, and typing what it says
/// keeps the rest of it in view.
///
/// The words come from [LanguageModel] (lib/core/words.dart), which runs here,
/// offline: the bundled English list, and what your unlocked entries teach it.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/entry.dart';
import '../core/settings.dart';
import '../core/words.dart';
import 'journal.dart';
import 'keys.dart';

// --- what is known about words ---

/// The word list, and what the unlocked entries teach about your words.
///
/// The list loads once, in the background, as the app starts. Your entries are
/// learned when the journal unlocks and again after they change (a pause after
/// the last change, so writing does not relearn at every autosave). Locking
/// forgets all of it, along with the words you told the editor to leave alone.
class WordKnowledge extends ChangeNotifier {
  WordKnowledge(this.journal, {required Future<Lexicon> lexicon, this.learn = learnInBackground}) {
    journal.addListener(_onJournalChanged);
    _onJournalChanged();
    unawaited(lexicon.then(_lexiconLoaded));
  }

  /// Reads assets/words/english.txt.
  static Future<Lexicon> loadBundled() async {
    final text = await rootBundle.loadString('assets/words/english.txt');
    return Isolate.run(() => Lexicon.parse(text));
  }

  static Future<Usage> learnInBackground(List<String> texts) =>
      Isolate.run(() => Usage.learn(texts));

  /// How long entries must stay unchanged before they are learned again.
  static const relearnAfter = Duration(seconds: 30);

  final Journal journal;
  final Future<Usage> Function(List<String> texts) learn;

  /// Null until the word list has loaded.
  LanguageModel? get model => _model;
  LanguageModel? _model;

  bool _disposed = false;
  Lexicon? _lexicon;
  Usage _usage = Usage.empty;
  final _accepted = <String>{};

  /// The entries last seen, to tell when they change.
  List<Entry>? _entriesSeen;
  Timer? _relearn;

  /// Counts requests to learn, so an older one that finishes late is ignored.
  int _learning = 0;

  void _lexiconLoaded(Lexicon lexicon) {
    if (_disposed) return;
    _lexicon = lexicon;
    _rebuild();
  }

  void _onJournalChanged() {
    final entries = journal.entries;
    if (identical(entries, _entriesSeen)) return;
    final firstLook = _entriesSeen?.isEmpty ?? true;
    _entriesSeen = entries;
    _relearn?.cancel();
    if (journal.isLocked) {
      _learning++;
      _usage = Usage.empty;
      _accepted.clear();
      _rebuild();
    } else if (firstLook) {
      unawaited(_learnNow());
    } else {
      _relearn = Timer(relearnAfter, _learnNow);
    }
  }

  Future<void> _learnNow() async {
    final request = ++_learning;
    final usage = await learn([for (final entry in journal.entries) entry.body]);
    if (_disposed || request != _learning || journal.isLocked) return;
    _usage = usage;
    _rebuild();
  }

  void _rebuild() {
    final lexicon = _lexicon;
    _model = lexicon == null ? null : LanguageModel(lexicon, _usage, _accepted);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _relearn?.cancel();
    journal.removeListener(_onJournalChanged);
    super.dispose();
  }
}

// --- the aids ---

/// A misspelled word, and the fixes Ctrl+. offers for it.
class FixOffer {
  const FixOffer(this.word, this.fixes);

  final WordAt word;

  /// Likeliest first, already capitalized as the word was.
  final List<String> fixes;

  /// The fixes, then the choice to leave the word as it is.
  int get choices => fixes.length + 1;
}

class WritingAids extends ChangeNotifier {
  /// [settings] gives the current settings, for the two switches (spelling,
  /// suggestions). With no [knowledge] the editor is plain, and while
  /// [canChange] says no (an entry too old to change) the aids stand down.
  WritingAids({
    required this.controller,
    required this.focus,
    required this.settings,
    this.knowledge,
    this.canChange = _always,
  }) {
    controller.addListener(_onValueChanged);
    focus.addListener(controller.redraw); // the suggestion shows only while focused
    knowledge?.addListener(_onKnowledgeChanged);
  }

  final EditorTextController controller;
  final FocusNode focus;
  final Settings Function() settings;
  final WordKnowledge? knowledge;
  final bool Function() canChange;

  static bool _always() => true;

  LanguageModel? get _model => knowledge?.model;
  bool get _checking => _model != null && settings().checkSpelling && canChange();
  bool get _suggesting => _model != null && settings().suggestWords && canChange();

  void _onKnowledgeChanged() {
    _checkedText = null;
    controller.redraw();
  }

  void _onValueChanged() {
    if (_offer != null && controller.value != _offeredOn) closeOffer();
  }

  // --- fixing as you type ---

  /// For the editor's text field: fixes a plain slip when a word is finished,
  /// and puts it back if the next key is Backspace.
  late final TextInputFormatter formatter = TextInputFormatter.withFunction(_format);

  _Fix? _lastFix;

  TextEditingValue _format(TextEditingValue before, TextEditingValue after) {
    final lastFix = _lastFix;
    _lastFix = null;
    if (!_checking || _isComposing(after)) return after;
    if (lastFix != null && _isBackspaceAfter(lastFix, before, after)) {
      return _putBack(lastFix, after);
    }
    return _fixFinishedWord(before, after) ?? after;
  }

  /// [after] with the word just finished fixed, if it is a plain slip. The
  /// word is the last one before the space, past any closing punctuation
  /// ("teh," or "(teh)").
  TextEditingValue? _fixFinishedWord(TextEditingValue before, TextEditingValue after) {
    final inserted = _insertedCharacter(before, after);
    if (inserted == null || !_endsWord.contains(inserted)) return null;
    var end = before.selection.baseOffset;
    while (end > 0 && _closesWord.contains(before.text[end - 1])) {
      end--;
    }
    final word = _wordEndingAt(before.text, end);
    if (word == null || !_isProse(after.text, word)) return null;
    final fixed = _model!.plainFix(
      word.text,
      startsSentence: startsSentence(before.text, word.start),
    );
    if (fixed == null || fixed == word.text) return null;
    final text = after.text.replaceRange(word.start, word.end, fixed);
    final caret = after.selection.baseOffset + fixed.length - word.text.length;
    final result = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    );
    _lastFix = _Fix(word.start, typed: word.text, fixed: fixed, result: result);
    return result;
  }

  bool _isBackspaceAfter(_Fix fix, TextEditingValue before, TextEditingValue after) {
    if (!_sameText(before, fix.result)) return false;
    final caret = before.selection.baseOffset;
    return after.selection.isCollapsed &&
        after.selection.baseOffset == caret - 1 &&
        after.text == before.text.replaceRange(caret - 1, caret, '');
  }

  TextEditingValue _putBack(_Fix fix, TextEditingValue after) {
    _accept(fix.typed); // not leaveWord: the text field is busy setting this value
    final text = after.text.replaceRange(fix.start, fix.start + fix.fixed.length, fix.typed);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: fix.start + fix.typed.length),
    );
  }

  /// Whether Ctrl+Z would undo a fix just made (nothing else has happened since).
  bool get canUndoFix {
    final fix = _lastFix;
    return fix != null && _sameText(controller.value, fix.result);
  }

  /// Ctrl+Z straight after a fix: what you typed comes back, and is left alone.
  void undoFix() {
    final fix = _lastFix;
    if (fix == null || !canUndoFix) return;
    _lastFix = null;
    _accept(fix.typed);
    final caret = controller.selection.baseOffset + fix.typed.length - fix.fixed.length;
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(fix.start, fix.start + fix.fixed.length, fix.typed),
      selection: TextSelection.collapsed(offset: caret),
    );
  }

  // --- underlines ---

  String? _checkedText;
  List<WordAt> _checked = const [];

  /// The words that look misspelled, leaving out the one the caret is in,
  /// which may not be finished.
  List<WordAt> get misspellings {
    final all = _misspellings();
    final caret = controller.selection;
    if (!focus.hasFocus || !caret.isValid || !caret.isCollapsed) return all;
    final at = caret.baseOffset;
    return [
      for (final word in all)
        if (at < word.start || at > word.end) word,
    ];
  }

  List<WordAt> _misspellings() {
    final model = _model;
    if (model == null || !_checking) return const [];
    final text = controller.text;
    if (text != _checkedText) {
      _checkedText = text;
      _checked = [
        for (final word in words(text))
          if (_isProse(text, word) && !_isShouting(word.text) && !model.knows(word.text)) word,
      ];
    }
    return _checked;
  }

  /// Tell the spelling check to leave [word] alone until the journal locks.
  void leaveWord(String word) {
    _accept(word);
    controller.redraw();
  }

  /// [leaveWord] for a moment when the text is about to change anyway, and
  /// so be drawn again.
  void _accept(String word) {
    _model?.accept(word);
    _checkedText = null;
  }

  /// Put [replacement] where [word] is, if the text there has not changed.
  void replaceWord(WordAt word, String replacement) {
    final value = controller.value;
    if (word.end > value.text.length || value.text.substring(word.start, word.end) != word.text) {
      return;
    }
    final caret = value.selection.baseOffset;
    final shift = replacement.length - word.text.length;
    final int newCaret;
    if (caret >= word.end) {
      newCaret = caret + shift;
    } else if (caret > word.start) {
      newCaret = word.start + replacement.length;
    } else {
      newCaret = caret;
    }
    controller.value = TextEditingValue(
      text: value.text.replaceRange(word.start, word.end, replacement),
      selection: TextSelection.collapsed(offset: newCaret),
    );
  }

  /// What the right-click menu offers for the word at [offset], if it looks
  /// misspelled.
  List<MenuItem> menuItemsAt(int offset) {
    final model = _model;
    if (model == null) return const [];
    final word = _misspellings().where((w) => w.start <= offset && offset <= w.end).firstOrNull;
    if (word == null) return const [];
    final fixes = model.suggestions(word.text, limit: 4);
    return [
      for (final fix in fixes) MenuItem(fix, () => replaceWord(word, fix)),
      if (fixes.isEmpty) const MenuItem('No suggestions', null),
      MenuItem('Leave it', () => leaveWord(word.text)),
    ];
  }

  // --- the fixes Ctrl+. offers ---

  FixOffer? get offer => _offer;
  FixOffer? _offer;
  TextEditingValue? _offeredOn;

  /// Which choice the arrow keys are on.
  int get chosen => _chosen;
  int _chosen = 0;

  /// The misspelled word Ctrl+. would offer fixes for: the nearest one at or
  /// before the caret, in the same paragraph.
  WordAt? get wordToFix {
    final caret = controller.selection;
    if (!caret.isValid) return null;
    final text = controller.text;
    WordAt? nearest;
    for (final word in _misspellings()) {
      if (word.start > caret.baseOffset) break;
      nearest = word;
    }
    if (nearest == null) return null;
    final between = text.substring(nearest.end, math.max(nearest.end, caret.baseOffset));
    return between.contains('\n') ? null : nearest;
  }

  void openOffer() {
    final word = wordToFix;
    if (word == null) return;
    _offer = FixOffer(word, _model!.suggestions(word.text));
    _offeredOn = controller.value;
    _chosen = 0;
    notifyListeners();
  }

  void moveChoice(int step) {
    final offer = _offer;
    if (offer == null) return;
    _chosen = (_chosen + step) % offer.choices;
    notifyListeners();
  }

  /// Make choice [index] (the highlighted one if null): a fix, or leaving the
  /// word as it is.
  void choose([int? index]) {
    final offer = _offer;
    if (offer == null) return;
    final choice = index ?? _chosen;
    closeOffer();
    if (choice < offer.fixes.length) {
      replaceWord(offer.word, offer.fixes[choice]);
    } else {
      leaveWord(offer.word.text);
    }
  }

  void closeOffer() {
    if (_offer == null) return;
    _offer = null;
    _offeredOn = null;
    notifyListeners();
  }

  // --- the suggestion after the caret ---

  /// The last suggestion shown, and the text it followed.
  ({String text, String ghost})? _shown;

  /// The text when Esc hid the suggestion: none until it changes.
  String? _dismissedAt;

  /// What the suggestion was last worked out for.
  Object? _suggestionFor;
  String? _suggestion;

  /// The suggestion drawn after the caret, or null.
  String? get suggestion {
    final value = controller.value;
    final key = (value, focus.hasFocus, _model, _suggesting, _dismissedAt);
    if (key != _suggestionFor) {
      _suggestionFor = key;
      _suggestion = _suggestAfter(value);
      _shown = _suggestion == null ? null : (text: value.text, ghost: _suggestion!);
    }
    return _suggestion;
  }

  String? _suggestAfter(TextEditingValue value) {
    final model = _model;
    final text = value.text;
    final caret = value.selection;
    if (model == null || !_suggesting || !focus.hasFocus || text.isEmpty) return null;
    if (!caret.isCollapsed || caret.baseOffset != text.length || _isComposing(value)) return null;
    if (text == _dismissedAt) return null;
    // Typing what the suggestion says keeps the rest of it.
    final shown = _shown;
    if (shown != null && text.length > shown.text.length && text.startsWith(shown.text)) {
      final typed = text.substring(shown.text.length);
      if (shown.ghost.length > typed.length && shown.ghost.startsWith(typed)) {
        return shown.ghost.substring(typed.length);
      }
    }
    return _predict(model, text);
  }

  /// The rest of the word being typed at the end of [text] (and words likely
  /// to follow it), or the next word after a single space.
  static String? _predict(LanguageModel model, String text) {
    final tail = text.length > _tailLength ? text.substring(text.length - _tailLength) : text;
    final found = words(tail);
    if (found.isEmpty) return null;
    final last = found.last;
    if (last.end == tail.length) {
      final cutOff = last.start == 0 && tail.length < text.length;
      if (cutOff || !_isProse(tail, last)) return null;
      final before = last.joinsPrevious ? _phraseEndingAt(found, found.length - 2) : <String>[];
      final completion = model.complete(before, last.text);
      // A completion that would change the capitals already typed ("sa" for
      // "Sam") cannot be shown as a continuation.
      if (completion == null || !completion.word.startsWith(last.text)) return null;
      return completion.after(last.text);
    }
    if (last.end == tail.length - 1 && tail.endsWith(' ')) {
      return model.complete(_phraseEndingAt(found, found.length - 1), '')?.after('');
    }
    return null;
  }

  bool get hasSuggestion => suggestion != null;

  /// Tab: take the whole suggestion.
  void takeSuggestion() {
    final rest = suggestion;
    if (rest != null) _append(rest);
  }

  /// Ctrl+Right: take the suggestion up to the end of its next word.
  void takeSuggestedWord() {
    final rest = suggestion;
    if (rest == null) return;
    _append(RegExp(r'^\s*\S+').firstMatch(rest)?.group(0) ?? rest);
  }

  /// Esc: hide the suggestion until the text changes.
  void hideSuggestion() {
    _dismissedAt = controller.text;
    controller.redraw();
  }

  void _append(String part) {
    final text = controller.text + part;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  void dispose() {
    controller.removeListener(_onValueChanged);
    focus.removeListener(controller.redraw);
    knowledge?.removeListener(_onKnowledgeChanged);
    super.dispose();
  }
}

/// A fix made as you typed, and the text just after it, so the next key can
/// tell whether it is the Backspace that undoes it.
class _Fix {
  const _Fix(this.start, {required this.typed, required this.fixed, required this.result});

  final int start;
  final String typed, fixed;
  final TextEditingValue result;
}

/// How much of the end of the text the suggestion looks at.
const _tailLength = 200;

/// The longest word autocorrect looks back for.
const _longestWord = 40;

/// What makes autocorrect look at the word before: a space or new line. Not
/// punctuation on its own, which could be the start of an address
/// ("github.com") or an abbreviation ("i.e.").
const _endsWord = {' ', '\n'};

/// Punctuation that can come between a word and the space after it.
const _closesWord = {'.', ',', ';', ':', '!', '?', ')', ']', '"', '”', '’', "'"};

/// What may come right before a word of prose: space, or opening punctuation.
const _opensWord = {' ', '\n', '\t', ' ', '(', '[', '"', '“', '‘', "'", '*', '—', '–'};

/// What, right after a word, shows it is part of an address, a name of a file
/// or some code rather than prose.
const _continuesCode = {
  '/', '\\', '@', '_', '#', '=', '<', '>', '{', '}', '|', '~', '`', '+', '&', '%', r'$', //
};

final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Whether [word] is a word of prose, not part of a web address, file name,
/// handle or code: what comes before it is a space, the start of the text or
/// opening punctuation, and no digit, slash, at sign or ".com" runs on from it.
bool _isProse(String text, WordAt word) {
  if (word.start > 0 && !_opensWord.contains(text[word.start - 1])) return false;
  if (word.end >= text.length) return true;
  final next = text[word.end];
  if (_continuesCode.contains(next) || _letterOrDigit.hasMatch(next)) return false;
  final afterNext = word.end + 1 < text.length ? text[word.end + 1] : '';
  return !(next == '.' && _letterOrDigit.hasMatch(afterNext));
}

/// An acronym or a word typed in capitals for emphasis: not checked.
bool _isShouting(String word) => word.length > 1 && word == word.toUpperCase();

bool _isComposing(TextEditingValue value) =>
    value.composing.isValid && !value.composing.isCollapsed;

bool _sameText(TextEditingValue a, TextEditingValue b) =>
    a.text == b.text && a.selection == b.selection;

/// The one character [after] has that [before] did not, typed at the caret.
String? _insertedCharacter(TextEditingValue before, TextEditingValue after) {
  final at = before.selection.baseOffset;
  if (!before.selection.isCollapsed || !after.selection.isCollapsed || at < 0) return null;
  if (after.text.length != before.text.length + 1 || after.selection.baseOffset != at + 1) {
    return null;
  }
  final inserted = after.text[at];
  return after.text == before.text.replaceRange(at, at, inserted) ? inserted : null;
}

/// The word in [text] that ends exactly at [end], if one does.
WordAt? _wordEndingAt(String text, int end) {
  final from = math.max(0, end - _longestWord);
  final found = words(text.substring(from, end));
  if (found.isEmpty) return null;
  final last = found.last;
  final cutOff = last.start == 0 && from > 0;
  if (last.end != end - from || cutOff) return null;
  return WordAt(from + last.start, end, last.text, joinsPrevious: last.joinsPrevious);
}

/// The words of the phrase that ends with `found[last]`, lowercase: back to the
/// nearest punctuation or line break.
List<String> _phraseEndingAt(List<WordAt> found, int last) {
  var first = last;
  while (first > 0 && found[first].joinsPrevious) {
    first--;
  }
  return [for (var i = first; i <= last; i++) found[i].lower];
}

// --- drawing them ---

/// The editor's text, drawn with the aids' underlines and suggestion.
class EditorTextController extends TextEditingController {
  /// Set once the aids are made (they need this controller first).
  WritingAids? aids;

  /// Draw again: the underlines or the suggestion changed, not the text.
  void redraw() => notifyListeners();

  /// The suggestion is drawn after the text without being part of it, so a
  /// click on it, or End, can ask for a place past the end: it means the end.
  @override
  set value(TextEditingValue newValue) {
    final length = newValue.text.length;
    final selection = newValue.selection;
    if (selection.baseOffset > length || selection.extentOffset > length) {
      newValue = newValue.copyWith(
        selection: selection.copyWith(
          baseOffset: math.min(selection.baseOffset, length),
          extentOffset: math.min(selection.extentOffset, length),
        ),
      );
    }
    super.value = newValue;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final aids = this.aids;
    if (aids == null || (withComposing && _isComposing(value))) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final slips = aids.misspellings;
    final suggestion = aids.suggestion;
    if (slips.isEmpty && suggestion == null) return TextSpan(style: style, text: text);
    final colors = Look.of(context).colors;
    final slipStyle = TextStyle(
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.wavy,
      decorationColor: colors.error,
    );
    final pieces = <TextSpan>[];
    var at = 0;
    for (final word in slips) {
      if (word.start > at) pieces.add(TextSpan(text: text.substring(at, word.start)));
      pieces.add(TextSpan(text: text.substring(word.start, word.end), style: slipStyle));
      at = word.end;
    }
    if (at < text.length) pieces.add(TextSpan(text: text.substring(at)));
    if (suggestion != null) {
      pieces.add(
        TextSpan(
          text: suggestion,
          style: TextStyle(color: colors.faint),
        ),
      );
    }
    return TextSpan(style: style, children: pieces);
  }
}

/// The fixes Ctrl+. offers, in a small menu under the word. It holds the keys
/// while open: ↑ and ↓ choose, Enter takes the choice, Esc closes it, and any
/// other key closes it and goes back to the text.
class FixMenu extends StatefulWidget {
  const FixMenu({super.key, required this.aids, required this.offer, required this.editorFocus});

  final WritingAids aids;
  final FixOffer offer;
  final FocusNode editorFocus;

  @override
  State<FixMenu> createState() => _FixMenuState();
}

class _FixMenuState extends State<FixMenu> {
  final _focus = FocusNode(debugLabel: 'spelling fixes');

  WritingAids get aids => widget.aids;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_closeWhenLeft);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _closeWhenLeft() {
    if (!_focus.hasFocus) aids.closeOffer();
  }

  /// Close the menu, then do [action], and type on.
  void _finish(VoidCallback action) {
    _focus.removeListener(_closeWhenLeft);
    action();
    widget.editorFocus.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      aids.moveChoice(1);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      aids.moveChoice(-1);
    } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      _finish(aids.choose);
    } else if (key == LogicalKeyboardKey.escape) {
      _finish(aids.closeOffer);
    } else if (HardwareKeyboard.instance.isControlPressed || isModifierKey(key)) {
      return KeyEventResult.ignored; // a command's keys, such as Ctrl+S
    } else {
      _finish(aids.closeOffer);
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    return TextFieldTapRegion(
      child: Focus(
        focusNode: _focus,
        onKeyEvent: _onKey,
        child: ListenableBuilder(
          listenable: aids,
          builder: (context, _) => MenuPanel(
            highlighted: aids.chosen,
            groups: [
              [
                for (final (index, fix) in offer.fixes.indexed)
                  MenuItem(fix, () => _finish(() => aids.choose(index))),
                if (offer.fixes.isEmpty) const MenuItem('No suggestions', null),
              ],
              [MenuItem('Leave it', () => _finish(() => aids.choose(offer.fixes.length)))],
            ],
          ),
        ),
      ),
    );
  }
}
