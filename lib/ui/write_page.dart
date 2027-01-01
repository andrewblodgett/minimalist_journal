/// The Write page: the editor, and the entry sidebar.
///
/// The sidebar hides until the pointer reaches the window's left edge, then
/// slides out over the page and hides again when the pointer leaves it (the
/// keyboard keeps it out while it is in it). Ctrl+B, or the button in the corner,
/// keeps it out, with the text beside it instead of under it. It looks the same either
/// way: clear, so the window's glass shows through. While the journal is locked it
/// holds the passphrase field, and hides all the same.
///
/// The editor is a single column of text at your chosen width, centred on the
/// window as far as the pinned sidebar allows (lib/ui/content_column.dart). Above
/// it: the entry's date, its time and location stamp (click the stamp to correct
/// it), and the day's prompt. Under it: notes added later (lib/ui/later_notes.dart)
/// and your tracker form. A click anywhere else on
/// the page puts the caret in the nearest place in the text. While you type, the sidebar and the
/// footer fade (and the top bar, if Settings says so); moving the mouse
/// anywhere in the window brings them back.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import '../core/entry.dart';
import '../core/geo.dart';
import '../core/map_data.dart';
import '../core/words.dart';
import 'app_state.dart';
import 'content_column.dart';
import 'editor_session.dart';
import 'form_fields.dart';
import 'format.dart';
import 'later_notes.dart';
import 'map_view.dart';
import 'place_namer.dart';
import 'shell.dart';
import 'sidebar.dart';
import 'typography.dart';
import 'writing_aids.dart';

class WritePage extends StatefulWidget {
  const WritePage({super.key, required this.app});

  final AppState app;

  @override
  State<WritePage> createState() => _WritePageState();
}

/// How long the pointer may be away before the peeking sidebar hides, so
/// brushing past its edge does not close it.
const _hideAfter = Duration(milliseconds: 350);
const _slideDuration = Duration(milliseconds: 180);

/// How near the window's left edge the pointer brings the sidebar out. The
/// frame's resize grip covers the outermost pixels of a floating window, so
/// leaving the page through its left edge counts too.
const _edgeWidth = 8.0;

/// The sidebar and the line along its right side.
const _sidebarExtent = sidebarWidth + Hairline.thickness;

class _WritePageState extends State<WritePage> with SingleTickerProviderStateMixin {
  late final _slide = AnimationController(
    vsync: this,
    duration: _slideDuration,
    value: shell.sidebarShown ? 1 : 0,
  );
  late final _slideIn = Tween(
    begin: const Offset(-1, 0),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _slide, curve: Curves.easeOutCubic));

  Timer? _hide;
  bool _pointerIn = false;
  bool _wasLocked = false;

  /// Holds the keyboard while it is anywhere in the sidebar, which keeps the
  /// sidebar out.
  final _sidebarFocus = FocusNode(canRequestFocus: false, skipTraversal: true);

  AppState get app => widget.app;
  Shell get shell => app.shell;

  @override
  void initState() {
    super.initState();
    _wasLocked = app.journal.isLocked;
    shell.addListener(_followShell);
    app.journal.addListener(_followJournal);
  }

  @override
  void dispose() {
    shell.removeListener(_followShell);
    app.journal.removeListener(_followJournal);
    _sidebarFocus.dispose();
    _hide?.cancel();
    _slide.dispose();
    super.dispose();
  }

  void _followShell() {
    if (shell.sidebarShown) {
      _slide.forward();
    } else {
      _slide.reverse();
    }
  }

  /// Unlocking takes the keyboard from the passphrase field to the text, so
  /// the sidebar hides unless the pointer is over it. Flutter does not tell
  /// the sidebar that it lost the keyboard when the focused field goes away.
  void _followJournal() {
    final locked = app.journal.isLocked;
    if (_wasLocked && !locked) _hideSoon();
    _wasLocked = locked;
  }

  void _pointerMoved(PointerEvent event, {bool leftPage = false}) {
    if (event.localPosition.dx <= _edgeWidth) {
      _hide?.cancel();
      shell.sidebarPeeking = true;
    } else if (!leftPage && shell.sidebarPeeking && !_pointerIn) {
      _hideSoon();
    }
  }

  void _pointerOverSidebar(bool over) {
    _pointerIn = over;
    if (over) {
      _hide?.cancel();
    } else {
      _hideSoon();
    }
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(_hideAfter, () {
      if (!_pointerIn && !_sidebarFocus.hasFocus) shell.sidebarPeeking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onHover: _pointerMoved,
      onExit: (event) => _pointerMoved(event, leftPage: true),
      child: ListenableBuilder(
        listenable: shell,
        builder: (context, _) {
          final paneLeft = shell.sidebarPinned ? _sidebarExtent : 0.0;
          return Stack(
            children: [
              Positioned.fill(
                left: paneLeft,
                child: ClipRect(
                  clipper: _BesideSidebar(_slideIn, paneLeft: paneLeft),
                  child: _EditorPane(app: app, paneLeft: paneLeft),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: _sidebarExtent,
                child: _slidingSidebar(),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _slidingSidebar() => AnimatedBuilder(
    animation: _slide,
    builder: (context, child) => Offstage(offstage: _slide.isDismissed, child: child),
    child: SlideTransition(
      position: _slideIn,
      child: MouseRegion(
        onEnter: (_) => _pointerOverSidebar(true),
        onExit: (_) => _pointerOverSidebar(false),
        child: Focus(
          focusNode: _sidebarFocus,
          onFocusChange: (focused) {
            if (!focused) _hideSoon();
          },
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: sidebarWidth, child: _fadingSidebar()),
              const Hairline(vertical: true),
            ],
          ),
        ),
      ),
    ),
  );

  /// The entries, faded while you type.
  Widget _fadingSidebar() => ListenableBuilder(
    listenable: app.editor,
    builder: (context, child) =>
        AnimatedOpacity(opacity: app.editor.typing ? 0.2 : 1, duration: typingFade, child: child),
    child: Sidebar(app: app),
  );
}

/// Leaves out the part of the editor's pane that the sidebar covers as it slides.
/// The sidebar has no background, so the text would show through it.
class _BesideSidebar extends CustomClipper<Rect> {
  _BesideSidebar(this.slide, {required this.paneLeft}) : super(reclip: slide);

  final Animation<Offset> slide;

  /// How far the pane starts from the window's left edge.
  final double paneLeft;

  @override
  Rect getClip(Size size) {
    final sidebarRight = _sidebarExtent * (1 + slide.value.dx);
    return Rect.fromLTRB(math.max(0, sidebarRight - paneLeft), 0, size.width, size.height);
  }

  @override
  bool shouldReclip(_BesideSidebar old) => old.slide != slide || old.paneLeft != paneLeft;
}

/// Keeps the entries beside the page, or puts them away, for someone who has not
/// found the window's edge or Ctrl+B. It fades while you type.
class _SidebarButton extends StatelessWidget {
  const _SidebarButton({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.editor, app.shell]),
    builder: (context, _) {
      final action = app.shell.sidebarPinned ? 'Hide the entries' : 'Keep the entries in view';
      return AnimatedOpacity(
        opacity: app.editor.typing ? 0 : 1,
        duration: typingFade,
        child: HoverTip(
          message: '$action (Ctrl+B)',
          child: IconButton(
            CosmicIcon.menu,
            tooltip: action,
            color: Look.of(context).colors.detail,
            onTap: app.toggleSidebarPin,
          ),
        ),
      );
    },
  );
}

class _EditorPane extends StatefulWidget {
  const _EditorPane({required this.app, required this.paneLeft});

  final AppState app;

  /// How far the pane starts from the window's left edge, so the text can be
  /// centred on the window.
  final double paneLeft;

  @override
  State<_EditorPane> createState() => _EditorPaneState();
}

class _EditorPaneState extends State<_EditorPane> {
  final _scroll = ScrollController();

  /// The text field's, and a new one for each page opened: a new field starts
  /// with an empty undo history, where the old one's would undo back into the
  /// text of the page before.
  var _text = GlobalKey<EditableTextState>();

  final _stack = GlobalKey();
  bool _fixingLocation = false;

  AppState get app => widget.app;
  EditorSession get editor => app.editor;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(editor.aids.closeOffer); // it would be left behind
    editor.addListener(_onEditor);
    _seenText = editor.controller.text;
    _seenPage = editor.page;
  }

  @override
  void dispose() {
    editor.removeListener(_onEditor);
    _scroll.dispose();
    super.dispose();
  }

  // --- typewriter scrolling ---

  /// With typewriter scrolling, how far down the pane the line being typed
  /// stays, as a fraction of its height.
  static const _typewriterLine = 0.5;

  /// The text, and the page it is on, as last seen: only typing scrolls, not
  /// opening another entry.
  String _seenText = '';
  int _seenPage = 0;

  void _onEditor() {
    final text = editor.controller.text;
    final samePage = editor.page == _seenPage;
    final typed = editor.typing && samePage && text != _seenText;
    _seenText = text;
    _seenPage = editor.page;
    if (!samePage) _startNewField();
    if (typed && app.journal.settings.typewriter) {
      // After layout, when the caret is where the new text puts it.
      WidgetsBinding.instance.addPostFrameCallback((_) => _keepCaretAtLine());
    }
  }

  void _startNewField() {
    _text = GlobalKey<EditableTextState>();
    // The keyboard was the old field's. Where the editor still has the focus,
    // the new one has to ask for it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (editor.focus.hasFocus) _text.currentState?.requestKeyboard();
    });
  }

  /// Scrolls so the caret's line is [_typewriterLine] of the way down the
  /// pane, as far as the text allows: near the top of an entry it sits higher.
  void _keepCaretAtLine() {
    final text = _text.currentState?.renderEditable;
    final pane = _stack.currentContext?.findRenderObject() as RenderBox?;
    final selection = editor.controller.selection;
    if (!mounted || text == null || pane == null || !text.attached || !_scroll.hasClients) return;
    if (!selection.isValid) return;
    final caret = text.localToGlobal(text.getLocalRectForCaret(selection.extent).center);
    final line = pane.localToGlobal(Offset(0, pane.size.height * _typewriterLine));
    final position = _scroll.position;
    final target = (position.pixels + caret.dy - line.dy).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    // A jump, a line at a time, as a typewriter's carriage moves. (An
    // animation would be cut short by the text field revealing its caret.)
    if ((target - position.pixels).abs() >= 1) _scroll.jumpTo(target);
  }

  /// The text's scrollbar, out of sight while you type: once the text
  /// reaches the bottom, or always with typewriter scrolling, every new line
  /// scrolls, and the thumb would flash at the edge of the window.
  Widget _quietScrollbar(BuildContext context, Widget text) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: ListenableBuilder(
      listenable: editor,
      builder: (context, text) =>
          QuietScrollbar(controller: _scroll, hidden: editor.typing, child: text!),
      child: text,
    ),
  );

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
    final columnWidth = contentWidth(context);
    return Column(
      children: [
        Expanded(
          child: Stack(
            key: _stack,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final place = placeColumn(
                    constraints.maxWidth,
                    columnWidth,
                    paneLeft: widget.paneLeft,
                  );
                  final text = MouseRegion(
                    cursor: SystemMouseCursors.text,
                    child: GestureDetector(
                      onTapUp: (tap) => _placeCaretNear(tap.globalPosition),
                      child: SingleChildScrollView(
                        controller: _scroll,
                        child: Padding(
                          padding: EdgeInsets.only(left: place.left),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: SizedBox(
                              width: place.width,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: contentMargin),
                                child: ListenableBuilder(
                                  listenable: Listenable.merge([
                                    editor,
                                    app.journal,
                                    app.placeNamer,
                                  ]),
                                  builder: (context, _) => _page(look, constraints.maxHeight),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                  return Stack(
                    children: [
                      Positioned.fill(child: _quietScrollbar(context, text)),
                      placedGrip(
                        context,
                        app.journal,
                        place,
                        paneWidth: constraints.maxWidth,
                        paneLeft: widget.paneLeft,
                      ),
                    ],
                  );
                },
              ),
              Positioned(top: 8, left: 8, child: _SidebarButton(app: app)),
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
    final readOnly = editor.readOnly;
    // A read-only entry shows only what was filled in.
    final fields = [
      for (final field in form.fields)
        if (readOnly
            ? trackers[field.id] != null
            : !field.archived || trackers.containsKey(field.id))
          field,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 56),
        Text(fullDate(editor.started.wall), style: JournalType.of(context).heading),
        const SizedBox(height: 6),
        _Stamp(
          editor: editor,
          placeNamer: app.placeNamer,
          onFix: readOnly ? null : () => setState(() => _fixingLocation = !_fixingLocation),
        ),
        if (readOnly) ...[
          const SizedBox(height: 4),
          Text(
            'Read only: an entry can be changed for a day after it is started.',
            style: look.type.small.copyWith(color: look.colors.faint),
          ),
        ],
        if (_fixingLocation && !readOnly)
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
          Text(prompt, style: JournalType.of(context).lead.copyWith(fontStyle: FontStyle.italic)),
        ],
        const SizedBox(height: 26),
        PlainField(
          key: ValueKey(editor.page), // see _text
          editableKey: _text,
          controller: editor.controller,
          focusNode: editor.focus,
          style: JournalType.of(context).body,
          maxLines: null,
          autofocus: true,
          hint: editor.entry == null ? 'Begin anywhere.' : null,
          inputFormatters: [editor.aids.formatter],
          menuItemsAt: editor.aids.menuItemsAt,
          readOnly: readOnly,
        ),
        if (readOnly || (editor.entry?.laterNotes.isNotEmpty ?? false)) ...[
          const SizedBox(height: 40),
          LaterNotes(key: ValueKey('notes ${editor.page}'), editor: editor),
        ],
        if (fields.isNotEmpty) ...[
          const SizedBox(height: 48),
          TrackerFormView(
            key: ValueKey(editor.entry?.id ?? 'new ${editor.started.toIso()}'),
            fields: fields,
            values: trackers,
            onChanged: editor.setTracker,
            readOnly: readOnly,
          ),
        ],
        // Room to click below the text, and to scroll its end up the window.
        // With typewriter scrolling, enough that the last line can reach its
        // height.
        SizedBox(
          height: journal.settings.typewriter
              ? viewport * (1 - _typewriterLine)
              : math.max(120, viewport * 0.45),
        ),
      ],
    );
  }
}

/// "9:14 pm · Boulder, CO · home": the stamp under the date. Resting on the place
/// shows its coordinates, and clicking it opens a small editor to correct it, unless
/// the entry is read-only ([onFix] null).
class _Stamp extends StatelessWidget {
  const _Stamp({required this.editor, required this.placeNamer, required this.onFix});

  final EditorSession editor;
  final PlaceNamer placeNamer;
  final VoidCallback? onFix;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final entry = editor.entry;
    final location = editor.location;
    final place = entry?.place;
    final caption = look.type.small;
    final String where;
    if (location != null) {
      where = '${placeNamer.label(location)} · ${sourceLabel(location)}';
    } else if (place != null && place.isNotEmpty) {
      where = place;
    } else if (onFix != null) {
      where = 'add a place';
    } else {
      return Text(clockTime(editor.started.wall), style: caption);
    }
    final named = onFix == null
        ? Text(where, style: caption)
        : TextLink(where, onTap: onFix, style: caption);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('${clockTime(editor.started.wall)}  ·  ', style: caption),
        if (location == null)
          named
        else
          HoverTip(message: coordinatesLabel(location), child: named),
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
                borderRadius: BorderRadius.circular(look.corners.field),
                border: Border.all(color: look.colors.detail),
              ),
              child: PlainField(
                controller: _text,
                focusNode: _focus,
                style: JournalType.of(context).figure,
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
            style: look.type.small.copyWith(color: _invalid ? look.colors.ink : null),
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
              Button('Save', kind: ButtonKind.primary, onTap: _save),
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
    final look = Look.of(context).on(Surface.raised);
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
          style: look.type.text.copyWith(
            color: onTap == null
                ? look.colors.faint
                : (hovered || focused ? look.colors.ink : look.colors.detail),
          ),
        ),
      ),
    );
    return SizedBox(
      width: 340,
      child: Raised(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        child: Row(
          children: [
            Expanded(
              child: Focus(
                onKeyEvent: _onKey,
                child: PlainField(
                  controller: _query,
                  focusNode: widget.app.findFocus,
                  style: look.type.text,
                  hint: 'Find in this entry',
                  onChanged: editor.setFindQuery,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(result, style: JournalType(SettingsScope.of(context), look).figureSmall),
            const SizedBox(width: 4),
            glyphButton('↑', count == 0 ? null : () => editor.nextMatch(-1)),
            glyphButton('↓', count == 0 ? null : () => editor.nextMatch(1)),
            glyphButton('×', widget.app.closeFind),
          ],
        ),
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
    final caption = look.type.small.copyWith(color: look.colors.faint);
    return ListenableBuilder(
      listenable: Listenable.merge([editor, journal]),
      builder: (context, _) {
        final away = journal.awayFromHomeKm;
        return AnimatedOpacity(
          opacity: editor.typing ? 0 : 1,
          duration: typingFade,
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
                    TextLink('Update home', onTap: journal.moveHomeHere, style: look.type.small),
                    Text('  ·  ', style: caption),
                    TextLink('Not now', onTap: journal.notMovedHome, style: look.type.small),
                  ],
                  Expanded(
                    child: Text(
                      editor.words == 0 ? '' : wordsLabel(editor.words),
                      textAlign: TextAlign.end,
                      style: JournalType.of(context).figureSmall.copyWith(color: look.colors.faint),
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
