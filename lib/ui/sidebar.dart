/// The entry list beside the editor (Ctrl+B), like VS Code's explorer: a search
/// over every entry, then the entries by month, newest first.
///
/// While the journal is locked the sidebar asks for the passphrase instead.
/// Writing never needs it, so the editor works either way.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/crypto.dart' as crypto;
import '../core/dates.dart';
import '../core/entry.dart';
import '../core/search.dart';
import 'app_state.dart';
import 'format.dart';
import 'look.dart';
import 'palette.dart' show marked;
import 'shell.dart';
import 'typography.dart';
import 'widgets.dart';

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
          const CapsText('Entries'),
          const SizedBox(height: 12),
          Text(
            'Your entries are locked. Writing works without the passphrase; reading '
            'them needs it.',
            style: look.type.caption,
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
                style: look.type.label,
                hint: 'Passphrase',
                obscure: true,
                onSubmitted: (_) => _unlock(),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: look.type.caption.copyWith(color: look.colors.ink)),
          ],
          const SizedBox(height: 14),
          Toggle(
            label: 'Remember on this computer',
            value: _remember,
            onChanged: (on) => setState(() => _remember = on),
          ),
          const SizedBox(height: 16),
          Button(_busy ? 'Unlocking…' : 'Unlock', primary: true, onTap: _busy ? null : _unlock),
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

/// A row of the list: a month's heading, or an entry.
sealed class _Row {
  double get height;
}

class _MonthRow extends _Row {
  _MonthRow(this.title);

  final String title;

  @override
  double get height => 38;
}

class _EntryRow extends _Row {
  _EntryRow(this.entry);

  final Entry entry;

  @override
  double get height => 58;
}

class _EntryList extends StatefulWidget {
  const _EntryList({required this.app});

  final AppState app;

  @override
  State<_EntryList> createState() => _EntryListState();
}

class _EntryListState extends State<_EntryList> {
  final _scroll = ScrollController();

  List<Entry>? _source;
  String _query = '';
  PlaceFilter? _filter;
  List<Entry> _found = const [];
  List<_Row> _rows = const [];

  /// Each entry's row, and where that row starts, for keyboard movement.
  final _rowOf = <String, int>{};
  List<double> _offsets = const [];

  /// The entry the arrow keys have reached; Enter opens it.
  String? _cursor;
  String? _open;

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    app.shell.sidebarQuery.addListener(_refresh);
    app.shell.addListener(_refresh);
    app.journal.addListener(_refresh);
    app.editor.addListener(_onEditor);
    _open = app.editor.entry?.id;
    _refresh();
  }

  @override
  void dispose() {
    app.shell.sidebarQuery.removeListener(_refresh);
    app.shell.removeListener(_refresh);
    app.journal.removeListener(_refresh);
    app.editor.removeListener(_onEditor);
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
    final query = app.shell.sidebarQuery.text.trim();
    final filter = app.shell.placeFilter;
    if (identical(entries, _source) && query == _query && identical(filter, _filter)) return;
    _source = entries;
    _query = query;
    _filter = filter;
    final listed = filter == null
        ? entries
        : entries.where((entry) => filter.ids.contains(entry.id)).toList();
    _found = query.isEmpty ? listed : search(listed, query);
    _buildRows();
    if (mounted) setState(() {});
  }

  void _buildRows() {
    final rows = <_Row>[];
    _rowOf.clear();
    String? month;
    for (final entry in _found) {
      final heading = monthHeading(entry.created.wall);
      if (heading != month) {
        rows.add(_MonthRow(heading));
        month = heading;
      }
      _rowOf[entry.id] = rows.length;
      rows.add(_EntryRow(entry));
    }
    var at = 0.0;
    _offsets = [for (final row in rows) (at += row.height) - row.height];
    _rows = rows;
  }

  void _reveal(String entryId) {
    final index = _rowOf[entryId];
    if (index == null || !_scroll.hasClients) return;
    final top = _offsets[index], bottom = top + _rows[index].height;
    final view = _scroll.position.viewportDimension;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (bottom > _scroll.offset + view) {
      _scroll.jumpTo(bottom - view);
    }
  }

  void _moveCursor(int by) {
    if (_found.isEmpty) return;
    final at = _found.indexWhere((e) => e.id == (_cursor ?? _open));
    final next = (at < 0 ? (by > 0 ? 0 : _found.length - 1) : at + by).clamp(0, _found.length - 1);
    setState(() => _cursor = _found[next].id);
    _reveal(_found[next].id);
  }

  void _openCursor() {
    final id = _cursor ?? (_found.isEmpty ? null : _found.first.id);
    final entry = _found.where((e) => e.id == id).firstOrNull;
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
        _moveCursor(-_found.length);
      case LogicalKeyboardKey.end:
        _moveCursor(_found.length);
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
        if (_found.isNotEmpty) app.openEntry(_found.first);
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
                style: look.type.label,
                hint: 'Search every entry',
              ),
            ),
          ),
        ),
        // Entries picked on the map say so in place of the usual count.
        if (_filter == null || _query.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Text(
              _summary(journal.entries, journal.unreadable.length),
              style: look.type.caption,
            ),
          ),
        if (_filter case final filter?)
          Padding(
            padding: EdgeInsets.fromLTRB(16, _query.isEmpty ? 8 : 0, 16, 6),
            child: Wrap(
              spacing: 10,
              children: [
                Text(filter.label, style: look.type.caption.copyWith(color: look.colors.ink)),
                TextLink(
                  'Show all',
                  style: look.type.caption,
                  onTap: () => app.shell.filterByPlace(null),
                ),
              ],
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

  String _summary(List<Entry> all, int unreadable) {
    final String text;
    if (_query.isNotEmpty) {
      text = _found.isEmpty ? 'Nothing matches.' : '${entriesLabel(_found.length)} match';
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
      itemExtentBuilder: (index, _) => index < _rows.length ? _rows[index].height : null,
      itemBuilder: (context, index) => switch (_rows[index]) {
        _MonthRow(:final title) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: CapsText(title, style: look.type.caps),
        ),
        _EntryRow(:final entry) => _EntryTile(
          entry: entry,
          query: _query,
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
    required this.today,
    required this.open,
    required this.cursor,
    required this.onTap,
  });

  final Entry entry;
  final String query;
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
    final (preview, spans) = snippet(entry.body, query: query, limit: 90);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          decoration: BoxDecoration(
            color: open ? colors.mark : null,
            borderRadius: BorderRadius.circular(6),
            border: cursor ? Border.all(color: colors.detail) : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  // With a large interface font the time gives way first.
                  Text(dayName(wall, today), style: look.type.label),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      clockTime(wall),
                      style: look.type.caption.copyWith(color: colors.faint),
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      softWrap: false,
                    ),
                  ),
                  Text(
                    thousands(entry.words),
                    style: look.type.figureSmall.copyWith(color: colors.faint),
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
                  look.type.caption,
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
