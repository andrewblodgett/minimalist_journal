/// The overlays that float under the top bar, as in VS Code: the command
/// palette (Ctrl+Shift+P), quick open (Ctrl+P), go to a date (Ctrl+G), the
/// theme picker (Ctrl+K Ctrl+T), the keyboard cheat sheet (Ctrl+K Ctrl+S), and
/// the questions before deleting an entry or closing with one unsaved.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import '../core/entry.dart';
import '../core/search.dart';
import '../core/themes.dart' as core;
import 'app_state.dart';
import 'commands.dart';
import 'format.dart';
import 'look.dart';
import 'shell.dart';
import 'top_bar.dart';
import 'typography.dart';
import 'widgets.dart';

/// How many rows a picker lists at most.
const _pickerRows = 60;

/// Whichever overlay is open, over a barrier that closes it when clicked.
class SheetLayer extends StatelessWidget {
  const SheetLayer({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final shell = app.shell;
    return ListenableBuilder(
      listenable: shell,
      builder: (context, _) {
        final sheet = shell.sheet;
        if (sheet == null) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned.fill(
              top: topBarHeight,
              child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => _close(app)),
            ),
            Positioned(
              top: topBarHeight + 6,
              left: 0,
              right: 0,
              child: Center(child: _sheet(sheet)),
            ),
          ],
        );
      },
    );
  }

  Widget _sheet(Sheet sheet) => switch (sheet) {
    Sheet.commands => CommandPicker(app: app),
    Sheet.quickOpen => EntryPicker(app: app),
    Sheet.goToDate => DatePicker(app: app),
    Sheet.themes => ThemePicker(app: app),
    Sheet.cheatSheet => CheatSheet(app: app),
    Sheet.confirmDelete => ConfirmDelete(app: app),
    Sheet.confirmQuit => ConfirmQuit(app: app),
  };
}

/// Gives the keyboard to a sheet that has no text field to take it, so that
/// keys do not reach the entry behind: Tab stays among the sheet's buttons,
/// and Esc closes it.
class _KeyboardSheet extends StatefulWidget {
  const _KeyboardSheet({required this.onDismiss, required this.child});

  final VoidCallback onDismiss;
  final Widget child;

  @override
  State<_KeyboardSheet> createState() => _KeyboardSheetState();
}

class _KeyboardSheetState extends State<_KeyboardSheet> {
  final _focus = FocusNode(debugLabel: 'sheet', skipTraversal: true);

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    widget.onDismiss();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => FocusScope(
    onKeyEvent: _onKey,
    child: Focus(focusNode: _focus, child: widget.child),
  );
}

/// A panel in the overlay's style.
class SheetPanel extends StatelessWidget {
  const SheetPanel({super.key, required this.child, this.width = 600});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: look.colors.ground,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: look.colors.rule),
            boxShadow: const [
              BoxShadow(color: Color(0x40000000), blurRadius: 28, offset: Offset(0, 10)),
            ],
          ),
          child: ClipRRect(borderRadius: BorderRadius.circular(10), child: child),
        ),
      ),
    );
  }
}

class PickerItem<T> {
  const PickerItem(this.value, this.title, {this.detail, this.preview, this.spans = const []});

  final T value;
  final String title;

  /// Shown at the right: a command's keys, an entry's word count.
  final String? detail;

  /// A second line under the title.
  final String? preview;

  /// Search matches in [preview], to mark.
  final List<Span> spans;
}

/// A query field over a list: type to filter, ↑ ↓ to move, Enter to pick, Esc
/// to close.
class Picker<T> extends StatefulWidget {
  const Picker({
    super.key,
    required this.hint,
    required this.itemsFor,
    required this.onPick,
    required this.onDismiss,
    this.onHighlight,
    this.empty = 'Nothing matches.',
    this.initialIndex = 0,
  });

  final String hint;
  final List<PickerItem<T>> Function(String query) itemsFor;
  final void Function(T value) onPick;
  final VoidCallback onDismiss;

  /// Called as the highlight moves, so a theme can be previewed.
  final void Function(T value)? onHighlight;
  final String empty;
  final int initialIndex;

  @override
  State<Picker<T>> createState() => _PickerState<T>();
}

class _PickerState<T> extends State<Picker<T>> {
  final _query = TextEditingController();
  final _focus = FocusNode(debugLabel: 'picker');
  final _scroll = ScrollController();
  late List<PickerItem<T>> _items = widget.itemsFor('');
  late int _highlighted = widget.initialIndex.clamp(0, _items.isEmpty ? 0 : _items.length - 1);

  static const _rowHeight = 30.0;
  static const _twoLineRowHeight = 50.0;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter(String query) {
    setState(() {
      _items = widget.itemsFor(query);
      _highlighted = 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _announce();
  }

  void _move(int by) {
    if (_items.isEmpty) return;
    setState(() => _highlighted = (_highlighted + by).clamp(0, _items.length - 1));
    _reveal();
    _announce();
  }

  void _announce() {
    if (_items.isNotEmpty) widget.onHighlight?.call(_items[_highlighted].value);
  }

  double get _height => _items.any((item) => item.preview != null) ? _twoLineRowHeight : _rowHeight;

  void _reveal() {
    if (!_scroll.hasClients) return;
    final top = _highlighted * _height;
    final view = _scroll.position.viewportDimension;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (top + _height > _scroll.offset + view) {
      _scroll.jumpTo(top + _height - view);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _move(1);
      case LogicalKeyboardKey.arrowUp:
        _move(-1);
      case LogicalKeyboardKey.pageDown:
        _move(10);
      case LogicalKeyboardKey.pageUp:
        _move(-10);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (_items.isNotEmpty) widget.onPick(_items[_highlighted].value);
      case LogicalKeyboardKey.escape:
        widget.onDismiss();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final rowHeight = _height;
    return SheetPanel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 9),
            child: Focus(
              onKeyEvent: _onKey,
              child: PlainField(
                controller: _query,
                focusNode: _focus,
                style: look.type.label,
                hint: widget.hint,
                onChanged: _filter,
              ),
            ),
          ),
          const Hairline(),
          if (_items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Text(widget.empty, style: look.type.caption),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: rowHeight * 12 + 8),
              child: ListView.builder(
                controller: _scroll,
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemExtent: rowHeight,
                itemCount: _items.length,
                itemBuilder: (context, index) => _row(look, _items[index], index),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(Look look, PickerItem<T> item, int index) {
    final highlighted = index == _highlighted;
    final preview = item.preview;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      // Moving the pointer moves the highlight. (onEnter would also fire when
      // the arrow keys scroll another row under a pointer lying still.)
      onHover: (_) {
        if (_highlighted != index) {
          setState(() => _highlighted = index);
          _announce();
        }
      },
      child: GestureDetector(
        onTap: () => widget.onPick(item.value),
        child: Container(
          color: highlighted ? look.colors.mark : null,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: look.type.label,
                    ),
                  ),
                  if (item.detail != null) Text(item.detail!, style: look.type.figureSmall),
                ],
              ),
              if (preview != null)
                Text.rich(
                  marked(preview, item.spans, look.type.caption, look.colors.mark, look.colors.ink),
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

/// [text] with the [spans] marked, for search results.
TextSpan marked(String text, List<Span> spans, TextStyle style, Color mark, Color ink) {
  final pieces = <TextSpan>[];
  var at = 0;
  for (final (start, end) in spans) {
    if (start > at) pieces.add(TextSpan(text: text.substring(at, start)));
    pieces.add(
      TextSpan(
        text: text.substring(start, end),
        style: TextStyle(backgroundColor: mark, color: ink),
      ),
    );
    at = end;
  }
  if (at < text.length) pieces.add(TextSpan(text: text.substring(at)));
  return TextSpan(style: style, children: pieces);
}

// --- the pickers ---

class CommandPicker extends StatelessWidget {
  const CommandPicker({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final available = app.commands.where((command) => command.inPalette).toList();
    return Picker<Command>(
      hint: 'Type a command',
      itemsFor: (query) => [
        for (final command in available)
          if (_matchesWords(command.title, query))
            PickerItem(command, command.title, detail: command.keyLabel),
      ],
      onPick: (command) {
        app.shell.closeSheet();
        command.run!();
      },
      onDismiss: () => _close(app),
      empty: 'No command matches.',
    );
  }
}

/// Every word of [query] appears in [text], ignoring case.
bool _matchesWords(String text, String query) {
  final lower = text.toLowerCase();
  return query.toLowerCase().split(' ').where((w) => w.isNotEmpty).every(lower.contains);
}

void _close(AppState app) {
  app.shell.closeSheet();
  if (app.shell.page == JournalPage.write) app.focusEditor();
}

String entryDate(Entry entry) {
  final wall = entry.created.wall;
  return '${fullDate(wall)}, ${clockTime(wall)}';
}

class EntryPicker extends StatelessWidget {
  const EntryPicker({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final entries = app.journal.entries;
    return Picker<Entry>(
      hint: 'Words from an entry, or its date',
      itemsFor: (query) {
        final byDate = [
          for (final e in entries)
            if (_matchesWords(entryDate(e), query)) e,
        ];
        final byText = query.trim().isEmpty ? <Entry>[] : search(entries, query);
        final seen = <String>{};
        return [
          for (final entry in [...byDate, ...byText])
            if (seen.add(entry.id) && seen.length <= _pickerRows) _entryItem(entry, query),
        ];
      },
      onPick: (entry) {
        app.shell.closeSheet();
        app.openEntry(entry);
      },
      onDismiss: () => _close(app),
      empty: entries.isEmpty ? 'No entries yet.' : 'No entry matches.',
    );
  }
}

PickerItem<Entry> _entryItem(Entry entry, String query) {
  final (text, spans) = snippet(entry.body, query: query, limit: 140);
  return PickerItem(
    entry,
    entryDate(entry),
    detail: thousands(entry.words),
    preview: text.isEmpty ? '(empty)' : text,
    spans: spans,
  );
}

class DatePicker extends StatelessWidget {
  const DatePicker({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final entries = app.journal.entries;
    return Picker<Entry>(
      hint: 'A date: 2024-03-05, 5 March, yesterday…',
      itemsFor: (query) {
        final day = parseDay(query, DateTime.now());
        if (day == null) return [for (final e in entries.take(_pickerRows)) _entryItem(e, '')];
        return [for (final e in nearestDay(entries, day)) _entryItem(e, '')];
      },
      onPick: (entry) {
        app.shell.closeSheet();
        app.openEntry(entry);
      },
      onDismiss: () => _close(app),
      empty: entries.isEmpty ? 'No entries yet.' : 'No entries near that date.',
    );
  }
}

/// The entries written on [day]; if there are none, the closest day's entries
/// on either side.
List<Entry> nearestDay(List<Entry> entries, DateTime day) {
  DateTime dayOf(Entry e) =>
      DateTime.utc(e.created.wall.year, e.created.wall.month, e.created.wall.day);
  final same = [
    for (final e in entries)
      if (dayOf(e) == day) e,
  ];
  if (same.isNotEmpty) return same;
  // Newest first: the last one after [day] and the first one before it.
  Entry? after, before;
  for (final entry in entries) {
    if (dayOf(entry).isAfter(day)) {
      after = entry;
    } else {
      before ??= entry;
    }
  }
  return [
    for (final e in entries)
      if ((after != null && dayOf(e) == dayOf(after)) ||
          (before != null && dayOf(e) == dayOf(before)))
        e,
  ];
}

/// Shows each theme on the whole window as the highlight reaches it. Only
/// picking one changes the setting.
class ThemePicker extends StatelessWidget {
  const ThemePicker({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final names = core.themes.keys.toList();
    final journal = app.journal;
    final current = journal.settings.theme;
    return Picker<String>(
      hint: 'Color theme (↑ ↓ to preview)',
      initialIndex: names.indexOf(current),
      itemsFor: (query) => [
        for (final theme in core.themes.values)
          if (_matchesWords(theme.label, query))
            PickerItem(theme.name, theme.label, detail: theme.name == current ? 'current' : null),
      ],
      onHighlight: (theme) => app.shell.themePreview.value = theme,
      onPick: (theme) {
        journal.changeSettings(journal.settings.copyWith(theme: theme));
        _close(app);
      },
      onDismiss: () => _close(app),
    );
  }
}

class CheatSheet extends StatelessWidget {
  const CheatSheet({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final listed = app.commands.where((command) => command.allKeys.isNotEmpty);
    return _KeyboardSheet(
      onDismiss: () => _close(app),
      child: SheetPanel(
        width: 760,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height - 120),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 18),
            child: Wrap(
              spacing: 36,
              runSpacing: 14,
              children: [
                for (final group in CommandGroup.values)
                  SizedBox(
                    width: 320,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CapsText(group.title, style: look.type.caps),
                        const SizedBox(height: 6),
                        for (final command in listed.where((c) => c.group == group))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Text(command.title, style: look.type.label),
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  flex: 2,
                                  child: Text(
                                    command.allKeys.map((k) => k.label).join('  '),
                                    textAlign: TextAlign.end,
                                    style: look.type.figureSmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ConfirmDelete extends StatelessWidget {
  const ConfirmDelete({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final entry = app.editor.entry;
    return _Question(
      app: app,
      title: 'Delete this entry?',
      detail:
          '${entry == null ? 'It' : entryDate(entry)}, ${wordsLabel(entry?.words ?? 0)}. '
          'It is removed from every device at the next sync, and cannot be brought back.',
      keep: 'Keep it',
      confirm: 'Delete',
      onConfirm: app.deleteEntry,
    );
  }
}

/// Asked when the window is closed and the open page cannot be saved.
class ConfirmQuit extends StatelessWidget {
  const ConfirmQuit({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) => _Question(
    app: app,
    title: 'Close without saving?',
    detail:
        'The journal folder, ${app.journal.root}, cannot be written to, so what you changed '
        'last is not saved. It is lost if you close now.',
    keep: 'Keep it open',
    confirm: 'Close anyway',
    onConfirm: app.quitWithoutSaving,
  );
}

/// A question before something that cannot be undone.
class _Question extends StatelessWidget {
  const _Question({
    required this.app,
    required this.title,
    required this.detail,
    required this.keep,
    required this.confirm,
    required this.onConfirm,
  });

  final AppState app;
  final String title;
  final String detail;

  /// The way out, which Esc takes too.
  final String keep;
  final String confirm;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return _KeyboardSheet(
      onDismiss: () => _close(app),
      child: SheetPanel(
        width: 460,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: look.type.lead.copyWith(color: look.colors.ink)),
              const SizedBox(height: 6),
              Text(detail, style: look.type.caption),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Button(keep, onTap: () => _close(app)),
                    Button(confirm, primary: true, onTap: onConfirm),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
