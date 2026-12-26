/// Text fields, with the mouse, keyboard and right-click behavior a desktop
/// expects.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../look/look.dart';
import '../look/palette.dart';
import 'menu.dart';

/// Text input: Flutter's EditableText with the mouse and keyboard selection a
/// desktop expects (click, drag, double-click a word, shift-click), a hint, and
/// a small right-click menu. On a phone, a selection made by touch gets handles
/// to drag.
class PlainField extends StatefulWidget {
  const PlainField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.style,
    this.hint,
    this.hintStyle,
    this.maxLines = 1,
    this.expands = false,
    this.obscure = false,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.textAlign = TextAlign.start,
    this.keyboardType,
    this.inputFormatters,
    this.editableKey,
    this.menuItemsAt,
    this.readOnly = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final TextStyle style;
  final String? hint;
  final TextStyle? hintStyle;

  /// Null grows with the text.
  final int? maxLines;

  /// Fills the height given and scrolls within it, whatever [maxLines] says.
  final bool expands;
  final bool obscure;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextAlign textAlign;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  /// For a page that needs the laid-out text, say to place the caret from a
  /// click outside the field.
  final GlobalKey<EditableTextState>? editableKey;

  /// Choices for the right-click menu, above Cut, Copy and Paste, given where
  /// in the text the click was (as an offset).
  final List<MenuItem> Function(int offset)? menuItemsAt;

  /// Text that can be selected and copied, but not changed.
  final bool readOnly;

  @override
  State<PlainField> createState() => _PlainFieldState();
}

class _PlainFieldState extends State<PlainField>
    implements TextSelectionGestureDetectorBuilderDelegate {
  late final _editable = widget.editableKey ?? GlobalKey<EditableTextState>();
  late final _gestures = TextSelectionGestureDetectorBuilder(delegate: this);

  @override
  GlobalKey<EditableTextState> get editableTextKey => _editable;

  @override
  bool get forcePressEnabled => false;

  @override
  bool get selectionEnabled => true;

  int? get _maxLines => widget.expands ? null : widget.maxLines;

  bool _showHandles = false;

  void _selectionChanged(TextSelection selection, SelectionChangedCause? cause) {
    // As Flutter's own text fields decide: handles for a selection made by
    // touch, never for one made with a mouse or the keyboard.
    final show =
        _gestures.shouldShowSelectionHandles &&
        cause != SelectionChangedCause.keyboard &&
        (cause == SelectionChangedCause.longPress || widget.controller.text.isNotEmpty);
    if (show != _showHandles) setState(() => _showHandles = show);
  }

  /// The field's own right-click choices, for the place clicked. Each closes
  /// the menu before it acts.
  List<MenuItem> _extras(EditableTextState state) {
    final itemsAt = widget.menuItemsAt;
    if (itemsAt == null) return const [];
    final clicked = state.renderEditable.getPositionForPoint(
      state.contextMenuAnchors.primaryAnchor,
    );
    return [
      for (final item in itemsAt(clicked.offset))
        MenuItem(
          item.label,
          item.onTap == null
              ? null
              : () {
                  state.hideToolbar();
                  item.onTap!();
                },
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final hint = widget.hint;
    final editable = EditableText(
      key: _editable,
      controller: widget.controller,
      focusNode: widget.focusNode,
      style: widget.style,
      cursorColor: look.colors.ink,
      backgroundCursorColor: look.colors.faint,
      selectionColor: look.colors.mark,
      cursorWidth: 1.5,
      maxLines: widget.obscure ? 1 : _maxLines,
      expands: widget.expands,
      obscureText: widget.obscure,
      readOnly: widget.readOnly,
      autofocus: widget.autofocus,
      textAlign: widget.textAlign,
      keyboardType:
          widget.keyboardType ?? (_maxLines == 1 ? TextInputType.text : TextInputType.multiline),
      inputFormatters: widget.inputFormatters,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      rendererIgnoresPointer: true,
      selectionControls: _touchScreen ? _touchHandles : _noHandles,
      showSelectionHandles: _showHandles,
      onSelectionChanged: _selectionChanged,
      contextMenuBuilder: (context, state) =>
          EditMenu(look: look, state: state, extras: _extras(state)),
    );
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: _gestures.buildGestureDetector(
        behavior: HitTestBehavior.translucent,
        child: hint == null
            ? editable
            : Stack(
                children: [
                  ListenableBuilder(
                    listenable: widget.controller,
                    builder: (context, _) => widget.controller.text.isEmpty
                        ? Text(
                            hint,
                            textAlign: widget.textAlign,
                            style:
                                widget.hintStyle ?? widget.style.copyWith(color: look.colors.faint),
                          )
                        : const SizedBox.shrink(),
                  ),
                  editable,
                ],
              ),
      ),
    );
  }
}

bool get _touchScreen =>
    defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

final _touchHandles = _TouchHandles();
final _noHandles = _NoHandles();

// Both mix in TextSelectionHandleControls, which tells EditableText to build
// the menu with contextMenuBuilder; plain EmptyTextSelectionControls would
// have it build their own toolbar, which is empty.

/// For a mouse: no handles.
class _NoHandles extends EmptyTextSelectionControls with TextSelectionHandleControls {}

/// Selection handles for a finger: an ink drop under each end of a selection,
/// or under the caret, whose one square corner points at the text.
class _TouchHandles extends EmptyTextSelectionControls with TextSelectionHandleControls {
  static const _size = 22.0;

  @override
  Size getHandleSize(double textLineHeight) => const Size(_size, _size);

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) => switch (type) {
    TextSelectionHandleType.left => const Offset(_size, 0),
    TextSelectionHandleType.right => Offset.zero,
    TextSelectionHandleType.collapsed => const Offset(_size / 2, -4),
  };

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textLineHeight, [
    VoidCallback? onTap,
  ]) {
    // The drop is drawn with its corner at the top left, which is right for the
    // end of a selection; the start's corner turns to the top right, the
    // caret's to straight up.
    final turn = switch (type) {
      TextSelectionHandleType.left => math.pi / 2,
      TextSelectionHandleType.right => 0.0,
      TextSelectionHandleType.collapsed => math.pi / 4,
    };
    return GestureDetector(
      onTap: onTap,
      child: Transform.rotate(
        angle: turn,
        child: CustomPaint(
          size: const Size(_size, _size),
          painter: _DropPainter(Look.of(context).colors.ink),
        ),
      ),
    );
  }
}

class _DropPainter extends CustomPainter {
  _DropPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.width / 2;
    canvas.drawPath(
      Path()
        ..addOval(Rect.fromCircle(center: Offset(radius, radius), radius: radius))
        ..addRect(Rect.fromLTWH(0, 0, radius, radius)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_DropPainter old) => old.color != color;
}

/// The box a field is in: its border turns to the accent color under the
/// pointer and while [focusNode] has the keyboard. On glass it is a small panel
/// of its own, so that a hint in it can be read as on one.
class FieldBox extends StatefulWidget {
  const FieldBox({
    super.key,
    required this.focusNode,
    this.width,
    this.padding,
    required this.child,
  });

  final FocusNode focusNode;

  /// Fills the available width when null.
  final double? width;

  /// A one-line field's when null.
  final EdgeInsetsGeometry? padding;
  final Widget child;

  @override
  State<FieldBox> createState() => _FieldBoxState();
}

class _FieldBoxState extends State<FieldBox> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final outer = Look.of(context);
    final fills = outer.surface == Surface.window && outer.colors.hasPanels;
    final look = fills ? outer.on(Surface.panel) : outer;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: LookScope(
        look: look,
        child: ListenableBuilder(
          listenable: widget.focusNode,
          builder: (context, child) => Container(
            width: widget.width,
            padding:
                widget.padding ??
                EdgeInsets.symmetric(horizontal: 9, vertical: look.density.extraSmall.clamp(3, 6)),
            decoration: BoxDecoration(
              color: fills ? look.panelBackground : null,
              borderRadius: BorderRadius.circular(look.corners.field),
              border: Border.all(
                color: widget.focusNode.hasFocus || _hovered
                    ? look.colors.accent
                    : look.colors.rule,
              ),
            ),
            child: child,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// A one-line [PlainField] in a [FieldBox].
class BoxedField extends StatefulWidget {
  const BoxedField({
    super.key,
    required this.controller,
    this.focusNode,
    this.style,
    this.hint,
    this.width,
    this.obscure = false,
    this.onChanged,
    this.onSubmitted,
    this.textAlign = TextAlign.start,
    this.keyboardType,
    this.inputFormatters,
  });

  final TextEditingController controller;

  /// Made and kept by the field when not given.
  final FocusNode? focusNode;

  /// The interface's text style when not given.
  final TextStyle? style;
  final String? hint;

  /// Fills the available width when null.
  final double? width;
  final bool obscure;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextAlign textAlign;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<BoxedField> createState() => _BoxedFieldState();
}

class _BoxedFieldState extends State<BoxedField> {
  FocusNode? _ownFocus;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void dispose() {
    _ownFocus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FieldBox(
    focusNode: _focus,
    width: widget.width,
    // Its own context, for the look of what is in the box.
    child: Builder(
      builder: (context) => PlainField(
        controller: widget.controller,
        focusNode: _focus,
        style: widget.style ?? Look.of(context).type.text,
        hint: widget.hint,
        obscure: widget.obscure,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        textAlign: widget.textAlign,
        keyboardType: widget.keyboardType,
        inputFormatters: widget.inputFormatters,
      ),
    ),
  );
}
