/// The Write page: the entry sidebar (Ctrl+B) and the editor.
///
/// The editor is a single column of text at your chosen width, centred on the
/// window as far as the sidebar allows. Above it: the entry's date, its time
/// and location stamp (click the stamp to correct it), and the day's prompt.
/// Under it: your tracker form. A click anywhere else on the page puts the
/// caret in the nearest place in the text. While you type, the sidebar and the
/// footer fade; moving the mouse brings them back.
library;

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import '../core/entry.dart';
import '../core/geo.dart';
import '../core/map_data.dart';
import '../core/words.dart';
import 'app_state.dart';
import 'editor_session.dart';
import 'form_fields.dart';
import 'format.dart';
import 'look.dart';
import 'map_view.dart';
import 'sidebar.dart';
import 'widgets.dart';
import 'writing_aids.dart';

const _fadeDuration = Duration(milliseconds: 400);

/// Space either side of the text column.
const _margin = 48.0;

class WritePage extends StatelessWidget {
  const WritePage({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final editor = app.editor;
    return MouseRegion(
      onHover: (_) => editor.stopTyping(),
      child: ListenableBuilder(
        listenable: app.shell,
        builder: (context, _) => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (app.shell.sidebarOpen) ...[
              ListenableBuilder(
                listenable: editor,
                builder: (context, child) => AnimatedOpacity(
                  opacity: editor.typing ? 0.2 : 1,
                  duration: _fadeDuration,
                  child: child,
                ),
                child: SizedBox(
                  width: sidebarWidth,
                  child: Sidebar(app: app),
                ),
              ),
              const Hairline(vertical: true),
            ],
            Expanded(child: _EditorPane(app: app)),
          ],
        ),
      ),
    );
  }
}

class _EditorPane extends StatefulWidget {
  const _EditorPane({required this.app});

  final AppState app;

  @override
  State<_EditorPane> createState() => _EditorPaneState();
}

class _EditorPaneState extends State<_EditorPane> {
  final _scroll = ScrollController();
  final _text = GlobalKey<EditableTextState>();
  final _stack = GlobalKey();
  bool _fixingLocation = false;

  AppState get app => widget.app;
  EditorSession get editor => app.editor;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(editor.aids.closeOffer); // it would be left behind
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Where the fix menu goes: just under [word], in the pane's coordinates.
  Offset? _under(WordAt word) {
    final text = _text.currentState?.renderEditable;
    final pane = _stack.currentContext?.findRenderObject() as RenderBox?;
    if (text == null || pane == null || !text.attached) return null;
    final boxes = text.getBoxesForSelection(
      TextSelection(baseOffset: word.start, extentOffset: word.end),
    );
    if (boxes.isEmpty) return null;
    final corner = Offset(boxes.first.left, boxes.first.bottom + 4);
    return pane.globalToLocal(text.localToGlobal(corner));
  }

  /// A click on the page outside the text: the caret goes where the text is
  /// nearest, so beside a line is its start or end, and below the text is its
  /// last line.
  void _placeCaretNear(Offset globalPosition) {
    final text = _text.currentState?.renderEditable;
    if (text == null) return;
    final position = text.getPositionForPoint(globalPosition);
    editor.controller.selection = TextSelection.collapsed(offset: position.offset);
    editor.focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final column = columnPixels(look.type.body, look.settings.columnWidth);
    // What the sidebar takes of the window, left of this pane.
    final sidebar = app.shell.sidebarOpen ? sidebarWidth + Hairline.thickness : 0.0;
    return Column(
      children: [
        Expanded(
          child: Stack(
            key: _stack,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = math.min(column + 2 * _margin, constraints.maxWidth);
                  // Centred on the window rather than on this pane, so the text
                  // stays put when the sidebar opens, as far as there is room.
                  final centred = (constraints.maxWidth + sidebar - width) / 2 - sidebar;
                  final left = centred.clamp(0.0, constraints.maxWidth - width);
                  return MouseRegion(
                    cursor: SystemMouseCursors.text,
                    child: GestureDetector(
                      onTapUp: (tap) => _placeCaretNear(tap.globalPosition),
                      child: SingleChildScrollView(
                        controller: _scroll,
                        child: Padding(
                          padding: EdgeInsets.only(left: left),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: SizedBox(
                              width: width,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: _margin),
                                child: ListenableBuilder(
                                  listenable: Listenable.merge([editor, app.journal]),
                                  builder: (context, _) => _page(look, constraints.maxHeight),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              ListenableBuilder(
                listenable: editor,
                builder: (context, _) => editor.findOpen
                    ? Positioned(top: 12, right: 20, child: _FindBar(app: app))
                    : const SizedBox.shrink(),
              ),
              ListenableBuilder(
                listenable: editor.aids,
                builder: (context, _) {
                  final offer = editor.aids.offer;
                  final at = offer == null ? null : _under(offer.word);
                  if (offer == null || at == null) return const SizedBox.shrink();
                  return Positioned.fill(
                    child: CustomSingleChildLayout(
                      delegate: PlaceAt(at),
                      child: FixMenu(aids: editor.aids, offer: offer, editorFocus: editor.focus),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        _Footer(app: app),
      ],
    );
  }

  Widget _page(Look look, double viewport) {
    final journal = app.journal;
    final prompt = editor.prompt;
    final form = journal.form;
    final trackers = editor.trackers;
    final fields = [
      for (final field in form.fields)
        if (!field.archived || trackers.containsKey(field.id)) field,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 56),
        Text(fullDate(editor.started.wall), style: look.type.heading),
        const SizedBox(height: 6),
        _Stamp(editor: editor, onFix: () => setState(() => _fixingLocation = !_fixingLocation)),
        if (_fixingLocation)
          _LocationEditor(
            current: editor.location,
            home: journal.config.home,
            onDone: (spot) {
              if (spot != null) editor.setLocation(spot);
              setState(() => _fixingLocation = false);
              app.focusEditor();
            },
          ),
        if (prompt != null && prompt.isNotEmpty) ...[
          const SizedBox(height: 22),
          Text(prompt, style: look.type.lead.copyWith(fontStyle: FontStyle.italic)),
        ],
        const SizedBox(height: 26),
        PlainField(
          editableKey: _text,
          controller: editor.controller,
          focusNode: editor.focus,
          style: look.type.body,
          maxLines: null,
          autofocus: true,
          hint: editor.entry == null ? 'Begin anywhere.' : null,
          inputFormatters: [editor.aids.formatter],
          menuItemsAt: editor.aids.menuItemsAt,
        ),
        if (fields.isNotEmpty) ...[
          const SizedBox(height: 48),
          TrackerFormView(
            key: ValueKey(editor.entry?.id ?? 'new ${editor.started.toIso()}'),
            fields: fields,
            values: trackers,
            onChanged: editor.setTracker,
          ),
        ],
        // Room to click below the text, and to scroll its end up the window.
        SizedBox(height: math.max(120, viewport * 0.45)),
      ],
    );
  }
}

/// Characters per line, in pixels, from the text font's average character
/// width (measured once per font and size).
double columnPixels(TextStyle body, int columns) {
  final key = (body.fontFamily, body.fontSize);
  final perCharacter = _characterWidths.putIfAbsent(key, () {
    final painter = TextPainter(
      text: TextSpan(text: _sample, style: body),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width / _sample.length;
    painter.dispose();
    return width;
  });
  return perCharacter * columns;
}

const _sample =
    'It was late when we came back along the river, and the lamps were lit in '
    'every window of the town.';
final _characterWidths = <(String?, double?), double>{};

/// "9:14 pm · 40.0150, −105.2705 · home": the stamp under the date. Clicking
/// the place opens a small editor to correct it.
class _Stamp extends StatelessWidget {
  const _Stamp({required this.editor, required this.onFix});

  final EditorSession editor;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final entry = editor.entry;
    final location = editor.location;
    final place = entry?.place;
    final caption = look.type.caption;
    final String where;
    if (location != null) {
      where = '${coordinatesLabel(location)} · ${sourceLabel(location)}';
    } else if (place != null && place.isNotEmpty) {
      where = place;
    } else {
      where = 'add a place';
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('${clockTime(editor.started.wall)}  ·  ', style: caption),
        TextLink(where, onTap: onFix, style: caption),
      ],
    );
  }
}

/// Type or paste "latitude, longitude", or go back to the home spot. Answers
/// null when cancelled.
class _LocationEditor extends StatefulWidget {
  const _LocationEditor({required this.current, required this.home, required this.onDone});

  final Location? current;
  final Location? home;
  final ValueChanged<Location?> onDone;

  @override
  State<_LocationEditor> createState() => _LocationEditorState();
}

class _LocationEditorState extends State<_LocationEditor> {
  late final _text = TextEditingController(
    text: widget.current == null ? '' : coordinatesLabel(widget.current!),
  );
  final _focus = FocusNode();
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    // The map's ring follows what is typed.
    _text.addListener(() => setState(() {}));
  }

  void _pick(({double lat, double lon}) spot) {
    _text.text = coordinatesLabel(Location(lat: spot.lat, lon: spot.lon, source: Location.manual));
    setState(() => _invalid = false);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _save() {
    final spot = parseCoordinates(_text.text);
    if (spot == null) {
      setState(() => _invalid = true);
    } else {
      widget.onDone(spot);
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final home = widget.home;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Focus(
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
                widget.onDone(null);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Container(
              width: 280,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: look.colors.detail),
              ),
              child: PlainField(
                controller: _text,
                focusNode: _focus,
                style: look.type.figure,
                hint: 'latitude, longitude',
                onSubmitted: (_) => _save(),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _invalid
                ? 'Write it as latitude, longitude, such as 40.0150, −105.2705.'
                : 'Paste coordinates from a map app, type them, or click the map.',
            style: look.type.caption.copyWith(color: _invalid ? look.colors.ink : null),
          ),
          const SizedBox(height: 10),
          MapView(
            height: 240,
            marker: switch (parseCoordinates(_text.text) ?? widget.current) {
              final spot? => project(spot.lat, spot.lon),
              null => null,
            },
            onPick: _pick,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Button('Save', primary: true, onTap: _save),
              if (home != null)
                Button('Use home', onTap: () => widget.onDone(home.withSource(Location.home))),
              Button('Cancel', onTap: () => widget.onDone(null)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Find in this entry (Ctrl+F): Enter for the next match, Shift+Enter for the
/// previous one, Esc to close.
class _FindBar extends StatefulWidget {
  const _FindBar({required this.app});

  final AppState app;

  @override
  State<_FindBar> createState() => _FindBarState();
}

class _FindBarState extends State<_FindBar> {
  late final _query = TextEditingController(text: widget.app.editor.findQuery);

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final editor = widget.app.editor;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        editor.nextMatch(HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
      case LogicalKeyboardKey.escape:
        widget.app.closeFind();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final editor = widget.app.editor;
    final count = editor.matches.length;
    final String result;
    if (editor.findQuery.isEmpty) {
      result = '';
    } else if (count == 0) {
      result = 'none';
    } else {
      result = '${editor.currentMatch + 1} of $count';
    }
    Widget glyphButton(String glyph, VoidCallback? onTap) => Clickable(
      onTap: onTap,
      builder: (context, hovered, focused) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: Text(
          glyph,
          style: look.type.label.copyWith(
            color: onTap == null
                ? look.colors.faint
                : (hovered || focused ? look.colors.ink : look.colors.detail),
          ),
        ),
      ),
    );
    return Container(
      width: 340,
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      decoration: BoxDecoration(
        color: look.colors.ground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: look.colors.rule),
        boxShadow: const [
          BoxShadow(color: Color(0x26000000), blurRadius: 14, offset: Offset(0, 4)),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Focus(
              onKeyEvent: _onKey,
              child: PlainField(
                controller: _query,
                focusNode: widget.app.findFocus,
                style: look.type.label,
                hint: 'Find in this entry',
                onChanged: editor.setFindQuery,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(result, style: look.type.figureSmall),
          const SizedBox(width: 4),
          glyphButton('↑', count == 0 ? null : () => editor.nextMatch(-1)),
          glyphButton('↓', count == 0 ? null : () => editor.nextMatch(1)),
          glyphButton('×', widget.app.closeFind),
        ],
      ),
    );
  }
}

/// Under the editor: when the entry was saved, a note if you seem to have
/// moved, and the word count. Hidden while you type.
class _Footer extends StatelessWidget {
  const _Footer({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final editor = app.editor, journal = app.journal;
    final caption = look.type.caption.copyWith(color: look.colors.faint);
    return ListenableBuilder(
      listenable: Listenable.merge([editor, journal]),
      builder: (context, _) {
        final away = journal.awayFromHomeKm;
        return AnimatedOpacity(
          opacity: editor.typing ? 0 : 1,
          duration: _fadeDuration,
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(child: Text(editor.status, style: caption)),
                  if (away != null) ...[
                    Text(
                      'You seem to be about ${thousands(away.round())} km from home.  ',
                      style: caption,
                    ),
                    TextLink('Update home', onTap: journal.moveHomeHere, style: look.type.caption),
                    Text('  ·  ', style: caption),
                    TextLink('Not now', onTap: journal.notMovedHome, style: look.type.caption),
                  ],
                  Expanded(
                    child: Text(
                      editor.words == 0 ? '' : wordsLabel(editor.words),
                      textAlign: TextAlign.end,
                      style: look.type.figureSmall.copyWith(color: look.colors.faint),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
