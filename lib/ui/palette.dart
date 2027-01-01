/// The overlays that float under the top bar, as in VS Code: the command
/// palette (Ctrl+Shift+P), quick open (Ctrl+P), go to a date (Ctrl+G), the
/// theme picker (Ctrl+K Ctrl+T), the keyboard cheat sheet (Ctrl+K Ctrl+S), and
/// the questions before deleting an entry and before closing without saving.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import '../core/entry.dart';
import '../core/search.dart';
import '../core/settings.dart';
import '../core/trash.dart';
import 'app_state.dart';
import 'commands.dart';
import 'format.dart';
import 'shell.dart';
import 'typography.dart';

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
              top: Look.of(context).titleBarHeight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _dismiss(sheet),
              ),
            ),
            Positioned(
              top: Look.of(context).titleBarHeight + 6,
              left: 0,
              right: 0,
              child: Center(
                child: LookScope(look: Look.of(context).on(Surface.raised), child: _sheet(sheet)),
              ),
            ),
          ],
        );
      },
    );
  }

  void _dismiss(Sheet sheet) {
    app.shell.closeSheet();
    if (app.shell.page == JournalPage.write) app.focusEditor();
  }

  Widget _sheet(Sheet sheet) => switch (sheet) {
    Sheet.commands => CommandPicker(app: app),
    Sheet.quickOpen => EntryPicker(app: app),
    Sheet.goToDate => DatePicker(app: app),
    Sheet.themes => ThemePicker(app: app),
    Sheet.cheatSheet => CheatSheet(app: app),
    Sheet.confirmDelete => ConfirmDelete(app: app),
    Sheet.unsaved => UnsavedWarning(app: app),
  };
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
        child: Raised(
          child: ClipRRect(borderRadius: BorderRadius.circular(look.corners.panel), child: child),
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
                style: look.type.text,
                hint: widget.hint,
                onChanged: _filter,
              ),
            ),
          ),
          const Hairline(),
          if (_items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Text(widget.empty, style: look.type.small),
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
      onEnter: (_) {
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
                      style: look.type.text,
                    ),
                  ),
                  if (item.detail != null)
                    Text(item.detail!, style: JournalType.of(context).figureSmall),
                ],
              ),
              if (preview != null)
                Text.rich(
                  marked(preview, item.spans, look.type.small, look.colors.mark, look.colors.ink),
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
  final (text, spans) = snippet(entry.allText, query: query, limit: 140);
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

/// Tries each theme on as it is highlighted. Closing it any other way than by picking
/// one puts the look back (see [AppState]).
class ThemePicker extends StatefulWidget {
  const ThemePicker({super.key, required this.app});

  final AppState app;

  @override
  State<ThemePicker> createState() => _ThemePickerState();
}

class _ThemePickerState extends State<ThemePicker> {
  late final LookSettings _original = widget.app.journal.settings.look;

  late final _looks = [
    ('COSMIC', _original.copyWith(source: LookSource.cosmic)),
    for (final theme in namedThemes.values)
      (theme.label, _original.copyWith(source: LookSource.oneTheme, theme: theme.name)),
  ];

  Settings _with(LookSettings look) => widget.app.journal.settings.copyWith(look: look);

  @override
  Widget build(BuildContext context) => Picker<LookSettings>(
    hint: 'Color theme (↑ ↓ to preview)',
    initialIndex: math.max(0, _looks.indexWhere((choice) => choice.$2 == _original)),
    itemsFor: (query) => [
      for (final (label, look) in _looks)
        if (_matchesWords(label, query))
          PickerItem(look, label, detail: look == _original ? 'current' : null),
    ],
    onHighlight: (look) => widget.app.journal.previewSettings(_with(look)),
    onPick: (look) {
      widget.app.journal.changeSettings(_with(look));
      _close(widget.app);
    },
    onDismiss: () => _close(widget.app),
  );
}

class CheatSheet extends StatelessWidget {
  const CheatSheet({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final listed = app.commands.where((command) => command.allKeys.isNotEmpty);
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
          _close(app);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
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
                        SectionTitle(group.title, style: look.type.heading),
                        const SizedBox(height: 6),
                        for (final command in listed.where((c) => c.group == group))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Text(command.title, style: look.type.text),
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  flex: 2,
                                  child: Text(
                                    command.allKeys.map((k) => k.label).join('  '),
                                    textAlign: TextAlign.end,
                                    style: JournalType.of(context).figureSmall,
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

/// A question with two answers, the second the one that loses something. Esc is
/// the first.
class _Question extends StatelessWidget {
  const _Question({
    required this.app,
    required this.title,
    required this.detail,
    required this.keep,
    required this.lose,
    required this.onKeep,
    required this.onLose,
    this.urgesKeeping = false,
  });

  final AppState app;
  final String title;
  final String detail;
  final String keep;
  final String lose;
  final VoidCallback onKeep;
  final VoidCallback onLose;

  /// Whether the answer to stand out is [keep] rather than [lose].
  final bool urgesKeeping;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
          _close(app);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: SheetPanel(
        width: 460,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: JournalType.of(context).lead.copyWith(color: look.colors.ink)),
              const SizedBox(height: 6),
              Text(detail, style: look.type.small),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Button(
                      keep,
                      kind: urgesKeeping ? ButtonKind.primary : ButtonKind.normal,
                      onTap: onKeep,
                    ),
                    Button(
                      lose,
                      kind: urgesKeeping ? ButtonKind.normal : ButtonKind.primary,
                      onTap: onLose,
                    ),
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
          '${entry == null ? 'It' : entryDate(entry)}, ${entry?.words ?? 0} words. '
          'It is removed from every device at the next sync. For ${keptInTrash.inDays} days '
          'you can put it back from Settings, ${SettingsSection.deleted.title}.',
      keep: 'Keep it',
      lose: 'Delete',
      onKeep: () => _close(app),
      onLose: app.deleteEntry,
    );
  }
}

/// Shown in place of closing when the open page cannot be saved.
class UnsavedWarning extends StatelessWidget {
  const UnsavedWarning({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) => _Question(
    app: app,
    title: 'Your writing is not saved',
    detail:
        'It could not be written to the disk${switch (app.journal.saveProblem) {
          final problem? => ': $problem',
          null => '',
        }}. The window stays open so that nothing is lost. Put it right and try again, '
        'or copy the text somewhere else first.',
    keep: 'Try again',
    lose: 'Close and lose it',
    onKeep: () {
      _close(app);
      app.quit();
    },
    onLose: app.quitWithoutSaving,
    urgesKeeping: true,
  );
}
