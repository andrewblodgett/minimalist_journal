/// Small building blocks every page uses: text fields, buttons, a toggle, a
/// stepper, hairlines, and the scrollbar. They are drawn here from Flutter's
/// widgets layer, in the journal's own look, rather than taken from Material.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'look.dart';
import 'tips.dart';

/// Gives [builder] whether the pointer is over it or it has keyboard focus,
/// and runs [onTap] on a click, Enter or Space.
class Clickable extends StatefulWidget {
  const Clickable({super.key, required this.onTap, required this.builder, this.tooltip});

  final VoidCallback? onTap;
  final Widget Function(BuildContext context, bool hovered, bool focused) builder;

  /// A few words about it, shown while the pointer is over it.
  final String? tooltip;

  @override
  State<Clickable> createState() => _ClickableState();
}

class _ClickableState extends State<Clickable> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    Widget result = FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onShowHoverHighlight: (on) => setState(() => _hovered = on),
      onShowFocusHighlight: (on) => setState(() => _focused = on),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call()),
      },
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: widget.builder(context, _hovered && enabled, _focused),
      ),
    );
    final tip = widget.tooltip;
    if (tip != null) {
      result = Semantics(
        tooltip: tip,
        child: Tipped(tip, child: result),
      );
    }
    return result;
  }
}

/// Interface text that does something when clicked: detail color, ink on hover.
class TextLink extends StatelessWidget {
  const TextLink(this.label, {super.key, required this.onTap, this.style});

  final String label;
  final VoidCallback? onTap;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final base = style ?? look.type.label.copyWith(color: look.colors.detail);
    return Clickable(
      onTap: onTap,
      builder: (context, hovered, focused) => Text(
        label,
        style: base.copyWith(
          color: hovered || focused ? look.colors.ink : base.color,
          decoration: focused ? TextDecoration.underline : null,
          decorationColor: look.colors.ink,
        ),
      ),
    );
  }
}

/// A bordered button; [primary] fills it with ink.
class Button extends StatelessWidget {
  const Button(this.label, {super.key, required this.onTap, this.primary = false});

  final String label;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    return Clickable(
      onTap: onTap,
      builder: (context, hovered, focused) {
        final enabled = onTap != null;
        final filled = primary && enabled;
        final fill = filled ? colors.ink : (hovered ? colors.rule : const Color(0x00000000));
        final text = filled ? colors.ground : (enabled ? colors.ink : colors.faint);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: focused || filled ? colors.ink : colors.rule,
              width: focused ? 1.5 : 1,
            ),
          ),
          child: Text(label, style: look.type.label.copyWith(color: text)),
        );
      },
    );
  }
}

/// A one-pixel line in the theme's rule color.
class Hairline extends StatelessWidget {
  const Hairline({super.key, this.vertical = false});

  final bool vertical;

  static const thickness = 1.0;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: vertical ? thickness : double.infinity,
    height: vertical ? double.infinity : thickness,
    child: ColoredBox(color: Look.of(context).colors.rule),
  );
}

/// An on/off switch, with its label (if any) to the left.
class Toggle extends StatelessWidget {
  const Toggle({super.key, this.label, required this.value, required this.onChanged});

  final String? label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    return Clickable(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      builder: (context, hovered, focused) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label != null) ...[
            Flexible(child: Text(label!, style: look.type.label)),
            const SizedBox(width: 12),
          ],
          AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 32,
            height: 18,
            padding: const EdgeInsets.all(2),
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            decoration: BoxDecoration(
              color: value ? colors.ink : colors.rule,
              borderRadius: BorderRadius.circular(9),
              border: focused ? Border.all(color: colors.detail) : null,
            ),
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: value ? colors.ground : colors.detail,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A number with − and + on either side, for settings with a range.
class Stepper extends StatelessWidget {
  const Stepper({
    super.key,
    required this.value,
    required this.onChanged,
    required this.step,
    required this.min,
    required this.max,
    this.format,
  });

  final num value;
  final ValueChanged<num> onChanged;
  final num step;
  final num min;
  final num max;
  final String Function(num)? format;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    Widget sign(String text, num to) => Clickable(
      onTap: to < min || to > max ? null : () => onChanged(to),
      builder: (context, hovered, focused) => Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: hovered ? look.colors.rule : null,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          text,
          style: look.type.label.copyWith(
            color: to < min || to > max ? look.colors.faint : look.colors.ink,
          ),
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        sign('−', _round(value - step)),
        SizedBox(
          width: 56,
          child: Text(
            format?.call(value) ?? '$value',
            textAlign: TextAlign.center,
            style: look.type.figure,
          ),
        ),
        sign('+', _round(value + step)),
      ],
    );
  }

  /// Avoid 1.5500000001 after a few steps of 0.05.
  num _round(num n) => n is int ? n : (n * 1000).round() / 1000;
}

/// One choice out of a few, as a row of words; the chosen one in ink.
class Choices<T> extends StatelessWidget {
  const Choices({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final MapEntry(key: value, value: label) in options.entries)
          Clickable(
            onTap: () => onSelected(value),
            builder: (context, hovered, focused) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: value == selected ? look.colors.mark : (hovered ? look.colors.rule : null),
                borderRadius: BorderRadius.circular(5),
                border: focused ? Border.all(color: look.colors.detail) : null,
              ),
              child: Text(
                label,
                style: look.type.label.copyWith(
                  color: value == selected ? look.colors.ink : look.colors.detail,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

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
    this.undoScope,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final TextStyle style;
  final String? hint;
  final TextStyle? hintStyle;

  /// Null grows with the text.
  final int? maxLines;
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

  /// For a field that shows one text after another: which one it shows now.
  /// Undo starts over when this changes, so it cannot bring one text into
  /// another.
  final Object? undoScope;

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
      maxLines: widget.obscure ? 1 : widget.maxLines,
      obscureText: widget.obscure,
      readOnly: widget.readOnly,
      autofocus: widget.autofocus,
      textAlign: widget.textAlign,
      keyboardType:
          widget.keyboardType ??
          (widget.maxLines == 1 ? TextInputType.text : TextInputType.multiline),
      inputFormatters: widget.inputFormatters,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      rendererIgnoresPointer: true,
      selectionControls: _touchScreen ? _touchHandles : _noHandles,
      showSelectionHandles: _showHandles,
      onSelectionChanged: _selectionChanged,
      contextMenuBuilder: (context, state) => _ContextMenu(state: state, extras: _extras(state)),
    );
    final field = widget.undoScope == null ? editable : _withOwnUndo(editable);
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: _gestures.buildGestureDetector(
        behavior: HitTestBehavior.translucent,
        child: hint == null
            ? field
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
                  field,
                ],
              ),
      ),
    );
  }

  /// [editable] with an undo history that lasts as long as the undo scope.
  /// Flutter keeps the field's own history for as long as the field, and gives
  /// no way to clear it, but lets a history above it answer undo in its place.
  /// (The field moves from one scope to the next by its global key, keeping
  /// the keyboard.)
  Widget _withOwnUndo(Widget editable) => UndoHistory<TextEditingValue>(
    key: ValueKey(widget.undoScope),
    value: widget.controller,
    focusNode: widget.focusNode,
    // As Flutter's own history decides: a word still being composed is not a
    // step, except on a phone, where every word is composed.
    shouldChangeUndoStack: (before, now) =>
        now.selection.isValid &&
        (now.composing.isCollapsed || _touchScreen) &&
        before?.text != now.text,
    undoStackModifier: (value) => value.copyWith(composing: TextRange.empty),
    onTriggered: (value) =>
        _editable.currentState?.userUpdateTextEditingValue(value, SelectionChangedCause.keyboard),
    child: editable,
  );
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

/// A one-line [PlainField] in a hairline box that darkens while it has focus:
/// the text inputs of Settings and the tracker form.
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

  /// The interface's label style when not given.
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
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return ListenableBuilder(
      listenable: _focus,
      builder: (context, child) => Container(
        width: widget.width,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: _focus.hasFocus ? look.colors.detail : look.colors.rule),
        ),
        child: child,
      ),
      child: PlainField(
        controller: widget.controller,
        focusNode: _focus,
        style: widget.style ?? look.type.label,
        hint: widget.hint,
        obscure: widget.obscure,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        textAlign: widget.textAlign,
        keyboardType: widget.keyboardType,
        inputFormatters: widget.inputFormatters,
      ),
    );
  }
}

/// Cut, copy, paste and select all, at the pointer.
class _ContextMenu extends StatelessWidget {
  const _ContextMenu({required this.state, required this.extras});

  final EditableTextState state;

  /// The field's own choices, shown first.
  final List<MenuItem> extras;

  static const _labels = {
    ContextMenuButtonType.cut: 'Cut',
    ContextMenuButtonType.copy: 'Copy',
    ContextMenuButtonType.paste: 'Paste',
    ContextMenuButtonType.selectAll: 'Select all',
  };

  @override
  Widget build(BuildContext context) {
    final edits = [
      for (final item in state.contextMenuButtonItems)
        if (_labels[item.type] case final label?) MenuItem(label, item.onPressed),
    ];
    return CustomSingleChildLayout(
      delegate: PlaceAt(state.contextMenuAnchors.primaryAnchor),
      child: MenuPanel(groups: [extras, edits]),
    );
  }
}

/// One choice in a [MenuPanel]. With no [onTap] it is a note, shown faintly.
class MenuItem {
  const MenuItem(this.label, this.onTap);

  final String label;
  final VoidCallback? onTap;
}

/// Choices in a bordered panel: the right-click menu, and the spelling fixes
/// Ctrl+. offers. A rule divides the groups. [highlighted] is the choice the
/// arrow keys are on, counting down through all the groups.
class MenuPanel extends StatelessWidget {
  const MenuPanel({super.key, required this.groups, this.highlighted});

  final List<List<MenuItem>> groups;
  final int? highlighted;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final rows = <Widget>[];
    var index = 0;
    for (final group in groups.where((group) => group.isNotEmpty)) {
      if (rows.isNotEmpty) {
        rows.add(const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Hairline()));
      }
      for (final item in group) {
        final lit = index++ == highlighted;
        rows.add(
          Clickable(
            onTap: item.onTap,
            builder: (context, hovered, focused) => Container(
              color: lit || hovered || focused ? look.colors.mark : null,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: Text(
                item.label,
                style: item.onTap == null
                    ? look.type.label.copyWith(color: look.colors.faint)
                    : look.type.label,
              ),
            ),
          ),
        );
      }
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 160, maxWidth: 320),
      child: IntrinsicWidth(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: look.colors.ground,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: look.colors.rule),
            boxShadow: const [
              BoxShadow(color: Color(0x33000000), blurRadius: 16, offset: Offset(0, 4)),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        ),
      ),
    );
  }
}

/// Lays its child out at [point], moved left or up as far as it must be to
/// stay inside.
class PlaceAt extends SingleChildLayoutDelegate {
  PlaceAt(this.point);

  final Offset point;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    math.min(point.dx, math.max(0, size.width - childSize.width - 8)),
    math.min(point.dy, math.max(0, size.height - childSize.height - 8)),
  );

  @override
  bool shouldRelayout(PlaceAt oldDelegate) => point != oldDelegate.point;
}

/// Thin scrollbars in the theme's colors, and drag-to-scroll with a mouse off
/// (a desktop selects text by dragging).
class JournalScrollBehavior extends ScrollBehavior {
  const JournalScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {PointerDeviceKind.touch, PointerDeviceKind.trackpad};

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    if (details.direction == AxisDirection.left || details.direction == AxisDirection.right) {
      return child;
    }
    return JournalScrollbar(controller: details.controller, child: child);
  }
}

/// The journal's scrollbar: a thin thumb that shows while scrolling. [hidden]
/// keeps it out of sight (the thumb turns clear rather than going away, so the
/// scroll view under it keeps its place).
class JournalScrollbar extends StatelessWidget {
  const JournalScrollbar({
    super.key,
    required this.controller,
    required this.child,
    this.hidden = false,
  });

  final ScrollController? controller;
  final Widget child;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return RawScrollbar(
      controller: controller,
      thumbColor: hidden ? const Color(0x00000000) : look.colors.faint.withValues(alpha: 0.5),
      radius: const Radius.circular(3),
      thickness: 6,
      minThumbLength: 36,
      crossAxisMargin: 2,
      child: child,
    );
  }
}
