/// The entry list beside the editor (Ctrl+B), like VS Code's explorer: a search
/// over every entry, then the entries by month, newest first.
///
/// A search lists the entries with the words first, by month, then the
/// entries close to it in meaning (lib/ui/meaning_search.dart), closest first.
///
/// The search also takes filters, such as mood<=2 or in:october (lib/core/query.dart).
///
/// The list can also be narrowed to the entries written near a dot on the
/// map, to those from the same day of earlier years (Ctrl+Shift+D), or to those
/// close in meaning to the open entry (Ctrl+Shift+R), which are listed closest first.
///
/// While the journal is locked the sidebar asks for the passphrase instead.
/// Writing never needs it, so the editor works either way.
library;

import 'dart:async';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/crypto.dart' as crypto;
import '../core/dates.dart';
import '../core/entry.dart';
import '../core/forms.dart';
import '../core/meaning.dart' show MeaningMatch;
import '../core/query.dart';
import '../core/search.dart';
import '../core/stats.dart' show dayOf, onThisDay;
import 'app_state.dart';
import 'format.dart';
import 'meaning_search.dart';
import 'palette.dart' show marked;
import 'shell.dart';
import 'typography.dart';

const sidebarWidth = 300.0;

class Sidebar extends StatelessWidget {
  const Sidebar({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.journal,
    builder: (context, _) => app.journal.isLocked ? _UnlockPanel(app: app) : _EntryList(app: app),
  );
}

// --- locked ---

class _UnlockPanel extends StatefulWidget {
  const _UnlockPanel({required this.app});

  final AppState app;

  @override
  State<_UnlockPanel> createState() => _UnlockPanelState();
}

class _UnlockPanelState extends State<_UnlockPanel> {
  final _passphrase = TextEditingController();
  bool _remember = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_busy || _passphrase.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.app.journal.unlock(_passphrase.text, remember: _remember);
      widget.app.focusEditor();
    } on crypto.WrongPassphrase {
      if (mounted) setState(() => _error = 'That passphrase does not open this journal.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('Entries'),
          const SizedBox(height: 12),
          Text(
            'Your entries are locked. Writing works without the passphrase; reading '
            'them needs it.',
            style: look.type.small,
          ),
          const SizedBox(height: 18),
          Focus(
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) {
                return KeyEventResult.ignored;
              }
              widget.app.focusEditor();
              return KeyEventResult.handled;
            },
            child: _Underlined(
              child: PlainField(
                controller: _passphrase,
                focusNode: widget.app.unlockFocus,
                style: look.type.text,
                hint: 'Passphrase',
                obscure: true,
                onSubmitted: (_) => _unlock(),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: look.type.small.copyWith(color: look.colors.ink)),
          ],
          const SizedBox(height: 14),
          Toggle(
            label: 'Remember on this computer',
            value: _remember,
            onChanged: (on) => setState(() => _remember = on),
          ),
          const SizedBox(height: 16),
          Button(
            _busy ? 'Unlocking…' : 'Unlock',
            kind: ButtonKind.primary,
            onTap: _busy ? null : _unlock,
          ),
        ],
      ),
    );
  }
}

/// A field with a hairline under it.
class _Underlined extends StatelessWidget {
  const _Underlined({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(bottom: 6),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: Look.of(context).colors.detail)),
    ),
    child: child,
  );
}

// --- unlocked ---

/// A row of the list: a heading (a month, or "Close in meaning"), or an entry.
sealed class _Row {
  /// Every row's height is known without laying it out, so the list can be
  /// scrolled to any of them.
  double heightIn(Look look);

  static double lineOf(TextStyle style) => style.fontSize! * style.height!;
}

class _HeadingRow extends _Row {
  _HeadingRow(this.title);

  final String title;

  @override
  double heightIn(Look look) => _above + _Row.lineOf(look.type.heading) + 6;

  static const _above = 16.0;
}

class _EntryRow extends _Row {
  _EntryRow(this.entry, {this.passageStart});

  final Entry entry;

  /// For an entry found by meaning, where the passage that matched starts.
  final int? passageStart;

  @override
  double heightIn(Look look) =>
      _Row.lineOf(look.type.text) + _Row.lineOf(look.type.small) + 2 * paddingIn(look) + 5;

  /// The room above and below the words.
  static double paddingIn(Look look) => switch (look.density) {
    Density.compact => 6,
    Density.standard => 9,
    Density.spacious => 13,
  };
}

class _EntryList extends StatefulWidget {
  const _EntryList({required this.app});

  final AppState app;

  @override
  State<_EntryList> createState() => _EntryListState();
}

class _EntryListState extends State<_EntryList> {
  /// How long typing must pause before the query is sent to the model, which
  /// takes a moment and would otherwise be asked at every keystroke.
  static const meaningDelay = Duration(milliseconds: 250);

  final _scroll = ScrollController();

  List<Entry>? _source;
  TrackerForm? _form;

  /// What is typed in the search field, and how it was understood.
  String _typed = '';
  EntryQuery _search = const EntryQuery('', []);

  /// The words searched for, without the filters typed with them.
  String get _query => _search.words;
  ListFilter? _filter;

  /// What the model answered for a [RelatedFilter], and where in each entry
  /// the passage closest to the open one starts.
  List<MeaningMatch>? _related;
  Map<String, int> _passageOf = const {};

  /// The entries the list's filter and the search's leave (all, without any).
  List<Entry> _pool = const [];

  /// The entries with the query's words.
  List<Entry> _found = const [];

  /// What the model last answered for [_query]; entries already in [_found]
  /// or outside [_pool] are skipped when listing them.
  List<MeaningMatch> _meaningMatches = const [];
  Timer? _meaningTimer;
  bool _meaningWasBusy = false;

  /// Every entry listed, in the order shown: [_found], then those close in meaning.
  List<Entry> _listed = const [];
  int _closeCount = 0;
  List<_Row> _rows = const [];

  /// Each entry's row, and where that row starts, for keyboard movement.
  final _rowOf = <String, int>{};

  /// The entry the arrow keys have reached; Enter opens it.
  String? _cursor;
  String? _open;

  AppState get app => widget.app;
  MeaningSearch? get meaning => app.meaning;

  @override
  void initState() {
    super.initState();
    app.shell.sidebarQuery.addListener(_refresh);
    app.shell.addListener(_refresh);
    app.journal.addListener(_refresh);
    app.editor.addListener(_onEditor);
    meaning?.addListener(_onMeaning);
    _open = app.editor.entry?.id;
    _refresh();
  }

  @override
  void dispose() {
    app.shell.sidebarQuery.removeListener(_refresh);
    app.shell.removeListener(_refresh);
    app.journal.removeListener(_refresh);
    app.editor.removeListener(_onEditor);
    meaning?.removeListener(_onMeaning);
    _meaningTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// The editor notifies on every keystroke; only a different entry matters here.
  void _onEditor() {
    final open = app.editor.entry?.id;
    if (open == _open) return;
    setState(() => _open = _cursor = open);
    if (open != null) _reveal(open);
  }

  void _refresh() {
    final entries = app.journal.entries;
    final form = app.journal.form;
    final typed = app.shell.sidebarQuery.text.trim();
    final filter = app.shell.listFilter;
    // The same list until the index changes (MeaningSearch.relatedTo).
    final related = switch (filter) {
      RelatedFilter(:final entry) => meaning?.relatedTo(entry.id) ?? const <MeaningMatch>[],
      _ => null,
    };
    if (identical(entries, _source) &&
        identical(form, _form) &&
        typed == _typed &&
        identical(filter, _filter) &&
        identical(related, _related)) {
      return;
    }
    final understood = EntryQuery.parse(typed, fields: form.fields, today: DateTime.now());
    final wordsChanged = understood.words != _query;
    final filterChanged = !identical(filter, _filter);
    _source = entries;
    _form = form;
    _typed = typed;
    _search = understood;
    _filter = filter;
    _related = related;
    _passageOf = {
      for (final match in related ?? const <MeaningMatch>[]) match.entryId: match.passageStart,
    };
    final listed = switch (filter) {
      null => entries,
      PlaceFilter(:final ids) => entries.where((entry) => ids.contains(entry.id)).toList(),
      OnThisDayFilter(:final day) => onThisDay(entries, day),
      RelatedFilter() => _entriesOf(entries, related!),
    };
    _pool = understood.narrow(listed);
    _found = _query.isEmpty ? _pool : search(_pool, _query);
    if (wordsChanged) _askMeaning();
    _buildRows();
    // A list narrowed afresh puts the arrow keys on its first entry.
    if (filterChanged && filter != null) _cursor = _listed.firstOrNull?.id;
    if (mounted) setState(() {});
  }

  /// [matches]' entries, in their order; one deleted since is skipped.
  static List<Entry> _entriesOf(List<Entry> entries, List<MeaningMatch> matches) {
    final byId = {for (final entry in entries) entry.id: entry};
    return [for (final match in matches) ?byId[match.entryId]];
  }

  /// Ask the model about the query once typing pauses. Its answer is dropped
  /// if the query has changed by then.
  void _askMeaning() {
    _meaningTimer?.cancel();
    _meaningMatches = const [];
    final meaning = this.meaning;
    final query = _query;
    if (meaning == null || !meaning.enabled || query.isEmpty) return;
    _meaningTimer = Timer(meaningDelay, () async {
      final matches = await meaning.search(query);
      if (!mounted || query != _query) return;
      setState(() {
        _meaningMatches = matches;
        _buildRows();
      });
    });
  }

  /// Ask again once the model has read every entry, since the answer may
  /// have missed some; meanwhile keep the progress line current.
  void _onMeaning() {
    final meaning = this.meaning!;
    final busy = !meaning.ready || meaning.indexing;
    if (_meaningWasBusy && !busy) _askMeaning();
    _meaningWasBusy = busy;
    _refresh(); // entries close in meaning to the open one may have changed
    if (mounted) setState(() {});
  }

  void _buildRows() {
    final rows = <_Row>[];
    _rowOf.clear();
    // Entries close in meaning to the open one come closest first, each
    // showing its passage nearest to it; otherwise entries go by month.
    final byMeaning = _filter is RelatedFilter && _query.isEmpty;
    String? month;
    for (final entry in _found) {
      final heading = monthHeading(entry.created.wall);
      if (!byMeaning && heading != month) {
        rows.add(_HeadingRow(heading));
        month = heading;
      }
      _rowOf[entry.id] = rows.length;
      rows.add(_EntryRow(entry, passageStart: byMeaning ? _passageOf[entry.id] : null));
    }

    final inPool = {for (final entry in _pool) entry.id: entry};
    final close = [
      for (final match in _meaningMatches)
        if (inPool[match.entryId] case final entry? when !_rowOf.containsKey(entry.id))
          (entry, match.passageStart),
    ];
    if (close.isNotEmpty) rows.add(_HeadingRow('Close in meaning'));
    for (final (entry, passageStart) in close) {
      _rowOf[entry.id] = rows.length;
      rows.add(_EntryRow(entry, passageStart: passageStart));
    }

    _listed = [..._found, for (final (entry, _) in close) entry];
    _closeCount = close.length;
    _rows = rows;
  }

  void _reveal(String entryId) {
    final index = _rowOf[entryId];
    if (index == null || !_scroll.hasClients) return;
    final look = Look.of(context);
    final top = _rows.take(index).fold(0.0, (sum, row) => sum + row.heightIn(look));
    final bottom = top + _rows[index].heightIn(look);
    final view = _scroll.position.viewportDimension;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (bottom > _scroll.offset + view) {
      _scroll.jumpTo(bottom - view);
    }
  }

  void _moveCursor(int by) {
    if (_listed.isEmpty) return;
    final at = _listed.indexWhere((e) => e.id == (_cursor ?? _open));
    final last = _listed.length - 1;
    final next = (at < 0 ? (by > 0 ? 0 : last) : at + by).clamp(0, last);
    setState(() => _cursor = _listed[next].id);
    _reveal(_listed[next].id);
  }

  void _openCursor() {
    final id = _cursor ?? _listed.firstOrNull?.id;
    final entry = _listed.where((e) => e.id == id).firstOrNull;
    if (entry != null) app.openEntry(entry);
  }

  KeyEventResult _onListKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _moveCursor(1);
      case LogicalKeyboardKey.arrowUp:
        _moveCursor(-1);
      case LogicalKeyboardKey.pageDown:
        _moveCursor(10);
      case LogicalKeyboardKey.pageUp:
        _moveCursor(-10);
      case LogicalKeyboardKey.home:
        _moveCursor(-_listed.length);
      case LogicalKeyboardKey.end:
        _moveCursor(_listed.length);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter || LogicalKeyboardKey.space:
        _openCursor();
      case LogicalKeyboardKey.escape:
        app.focusEditor();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _onSearchKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        app.shell.sidebarListFocus.requestFocus();
        _moveCursor(_cursor == null ? 1 : 0);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (_listed.firstOrNull case final first?) app.openEntry(first);
      case LogicalKeyboardKey.escape:
        if (app.shell.sidebarQuery.text.isEmpty) {
          app.focusEditor();
        } else {
          app.shell.sidebarQuery.clear();
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final journal = app.journal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Focus(
            onKeyEvent: _onSearchKey,
            child: _Underlined(
              child: PlainField(
                controller: app.shell.sidebarQuery,
                focusNode: app.shell.sidebarSearchFocus,
                style: look.type.text,
                hint: 'Search every entry',
              ),
            ),
          ),
        ),
        // Entries picked on the map say so in place of the usual count.
        if (_filter == null || _typed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: ListenableBuilder(
              listenable: app.shell.sidebarSearchFocus,
              builder: (context, _) => Text(
                _typed.isEmpty && app.shell.sidebarSearchFocus.hasFocus
                    ? _filterHint(journal.form)
                    : _summary(journal.entries, journal.unreadable.length),
                style: look.type.small,
              ),
            ),
          ),
        if (_search.filters.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(
              _search.description,
              style: look.type.small.copyWith(color: look.colors.ink),
            ),
          ),
        if (_filter == null && _typed.isEmpty) _onThisDayLink(look),
        if (_filter case final filter?)
          Padding(
            padding: EdgeInsets.fromLTRB(16, _typed.isEmpty ? 8 : 0, 16, 6),
            child: Wrap(
              spacing: 10,
              children: [
                Text(_filterLabel(filter), style: look.type.small.copyWith(color: look.colors.ink)),
                TextLink(
                  'Show all',
                  style: look.type.small,
                  onTap: () => app.shell.filterList(null),
                ),
              ],
            ),
          ),
        if (_filter case RelatedFilter(:final entry) when _pool.isEmpty && _typed.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(
              _whyNoneRelated(entry),
              style: look.type.small.copyWith(color: look.colors.faint),
            ),
          ),
        Expanded(
          child: Focus(
            focusNode: app.shell.sidebarListFocus,
            onKeyEvent: _onListKey,
            child: ListenableBuilder(
              listenable: app.shell.sidebarListFocus,
              builder: (context, _) => _list(look),
            ),
          ),
        ),
      ],
    );
  }

  /// How many entries the open page's day has in earlier years, to click for them.
  Widget _onThisDayLink(Look look) {
    final count = onThisDay(app.journal.entries, dayOf(app.editor.started)).length;
    if (count == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextLink(
          '${entriesLabel(count)} on this day in earlier years',
          style: look.type.small,
          onTap: app.showOnThisDay,
        ),
      ),
    );
  }

  /// Shown until something is typed, with one of your own trackers as the example.
  static String _filterHint(TrackerForm form) {
    final number = form.active
        .where((field) => field.kind == FieldKind.scale || field.kind == FieldKind.number)
        .firstOrNull;
    final example = number == null
        ? 'since:2026-11'
        : '${number.label.toLowerCase().replaceAll(' ', '-')}>=3';
    return 'Words, or filters such as in:october or $example';
  }

  String _filterLabel(ListFilter filter) => switch (filter) {
    PlaceFilter(:final label) => label,
    OnThisDayFilter(:final day) =>
      '${_pool.isEmpty ? 'Nothing' : entriesLabel(_pool.length)} from ${day.day} '
          '${monthName(day)} in earlier years',
    RelatedFilter(:final entry) =>
      '${_pool.isEmpty ? 'Close' : '${entriesLabel(_pool.length)} close'} '
          'in meaning to ${plainDate(entry.created.wall)}',
  };

  /// Why no entry is listed as close in meaning to [entry].
  String _whyNoneRelated(Entry entry) {
    final meaning = this.meaning;
    if (meaning == null || !meaning.enabled) return 'Search by meaning is off.';
    if (!meaning.ready) return 'Still opening what it has read.';
    if (meaning.indexing) return 'Still reading entries: ${meaning.done} of ${meaning.toDo}.';
    if (!meaning.hasRead(entry.id)) {
      return 'Not read yet: an entry is read half a minute after it stops changing.';
    }
    return 'Nothing else stands out as close.';
  }

  String _summary(List<Entry> all, int unreadable) {
    final String text;
    if (_query.isEmpty && _search.filters.isNotEmpty) {
      text = _found.isEmpty ? 'Nothing matches.' : '${entriesLabel(_found.length)} match';
    } else if (_query.isNotEmpty) {
      final close = _closeCount == 0 ? '' : ' · $_closeCount close in meaning';
      final reading = switch (meaning) {
        final meaning? when meaning.enabled && meaning.indexing =>
          ' · still reading ${meaning.done} of ${meaning.toDo}',
        _ => '',
      };
      final words = _found.isEmpty
          ? 'None with these words'
          : '${entriesLabel(_found.length)} match';
      text = _listed.isEmpty ? 'Nothing matches.$reading' : '$words$close$reading';
    } else if (all.isEmpty) {
      text = 'No entries yet.';
    } else {
      final words = all.fold(0, (sum, e) => sum + e.words);
      text = '${entriesLabel(all.length)} · ${wordsLabel(words)}';
    }
    return unreadable == 0 ? text : '$text · $unreadable could not be read';
  }

  Widget _list(Look look) {
    final listFocused = app.shell.sidebarListFocus.hasFocus;
    final today = DateTime.now();
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _rows.length,
      itemExtentBuilder: (index, _) => index < _rows.length ? _rows[index].heightIn(look) : null,
      itemBuilder: (context, index) => switch (_rows[index]) {
        _HeadingRow(:final title) => Padding(
          padding: const EdgeInsets.fromLTRB(16, _HeadingRow._above, 16, 0),
          child: SectionTitle(title, style: look.type.heading),
        ),
        _EntryRow(:final entry, :final passageStart) => _EntryTile(
          entry: entry,
          query: _query,
          passageStart: passageStart,
          today: today,
          open: entry.id == _open,
          cursor: listFocused && entry.id == (_cursor ?? _open),
          onTap: () {
            setState(() => _cursor = entry.id);
            app.openEntry(entry);
          },
        ),
      },
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.query,
    this.passageStart,
    required this.today,
    required this.open,
    required this.cursor,
    required this.onTap,
  });

  final Entry entry;
  final String query;

  /// Set for an entry found by meaning: its preview starts at the passage
  /// that matched, and its date is given in full, since no month heading
  /// stands above it.
  final int? passageStart;
  final DateTime today;

  /// Open in the editor.
  final bool open;

  /// Where the arrow keys are, while the list has focus.
  final bool cursor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    final wall = entry.created.wall;
    final (preview, spans) = switch (passageStart) {
      final start? => (snippetFrom(entry.body, start, limit: 90), const <Span>[]),
      null => snippet(entry.allText, query: query, limit: 90),
    };
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8),
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: _EntryRow.paddingIn(look)),
          decoration: BoxDecoration(
            color: open ? colors.mark : null,
            borderRadius: BorderRadius.circular(look.corners.field),
            border: cursor ? Border.all(color: colors.detail) : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  // With a large interface font the time gives way first.
                  Text(
                    passageStart == null ? dayName(wall, today) : plainDate(wall),
                    style: look.type.text,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      clockTime(wall),
                      style: look.type.small.copyWith(color: colors.faint),
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      softWrap: false,
                    ),
                  ),
                  Text(
                    thousands(entry.words),
                    style: JournalType.of(context).figureSmall.copyWith(color: colors.faint),
                  ),
                ],
              ),
              Text.rich(
                marked(
                  // The phone can file an entry with only the form filled in.
                  preview.isNotEmpty
                      ? preview
                      : (entry.trackers.isEmpty ? '(empty)' : '(form only)'),
                  spans,
                  look.type.small,
                  colors.mark,
                  colors.ink,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
