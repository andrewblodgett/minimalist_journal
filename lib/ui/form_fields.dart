/// The tracker form under an entry: one row per field, filled in with a click.
/// The desktop and the phone both use it.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/forms.dart';
import 'typography.dart';

/// The smallest width and height to give something to press: on a phone, one a
/// thumb can hit.
double get _smallestTarget => _onPhone ? 40 : 0;

bool get _onPhone => defaultTargetPlatform == TargetPlatform.android;

class TrackerFormView extends StatefulWidget {
  const TrackerFormView({
    super.key,
    required this.fields,
    required this.values,
    required this.onChanged,
    this.readOnly = false,
  });

  final List<TrackerField> fields;
  final Map<String, Object?> values;

  /// Shown as filled in, but not to be changed.
  final bool readOnly;

  /// A field's new value, or null to clear it.
  final void Function(String fieldId, Object? value) onChanged;

  @override
  State<TrackerFormView> createState() => _TrackerFormViewState();
}

class _TrackerFormViewState extends State<TrackerFormView> {
  bool _open = true;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final filled = widget.fields.where((f) => widget.values[f.id] != null).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Clickable(
          onTap: () => setState(() => _open = !_open),
          tooltip: _open ? 'Hide the questions' : 'Show the questions',
          builder: (context, hovered, focused) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SectionTitle(
                'Trackers',
                style: look.type.heading.copyWith(
                  color: hovered || focused ? look.colors.ink : null,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _open ? '−' : '+ $filled of ${widget.fields.length} filled in',
                style: look.type.small.copyWith(color: look.colors.faint),
              ),
            ],
          ),
        ),
        if (_open) ...[
          const SizedBox(height: 8),
          IgnorePointer(
            ignoring: widget.readOnly,
            child: ExcludeFocus(
              excluding: widget.readOnly,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final field in widget.fields)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: _FieldRow(
                        field: field,
                        value: widget.values[field.id],
                        onChanged: (value) => widget.onChanged(field.id, field.accept(value)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({required this.field, required this.value, required this.onChanged});

  final TrackerField field;
  final Object? value;
  final ValueChanged<Object?> onChanged;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final label = Text(field.label, style: look.type.text);
    final value = this.value;
    final Widget input = switch (field.kind) {
      FieldKind.checkbox => _Checkbox(
        label: field.label,
        value: value == true,
        onChanged: (on) => onChanged(on ? true : null),
      ),
      FieldKind.scale => _ScaleRow(
        field: field,
        value: value is num ? value.round() : null,
        onChanged: onChanged,
      ),
      FieldKind.number => _NumberInput(
        field: field,
        value: value is num ? value : null,
        onChanged: onChanged,
      ),
      FieldKind.text => _TextInput(value: value is String ? value : '', onChanged: onChanged),
      FieldKind.choice => _ChoiceRow(
        field: field,
        value: value is String ? value : null,
        onChanged: onChanged,
      ),
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        // Side by side when there is room, else the label above.
        if (constraints.maxWidth < 420) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [label, const SizedBox(height: 4), input],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(width: 170, child: label),
            Expanded(
              child: Align(alignment: Alignment.centerLeft, child: input),
            ),
          ],
        );
      },
    );
  }
}

class _Checkbox extends StatelessWidget {
  const _Checkbox({required this.label, required this.value, required this.onChanged});

  final String label;

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Look.of(context).colors;
    final size = _onPhone ? 24.0 : 18.0;
    return Clickable(
      onTap: () => onChanged(!value),
      checked: value,
      label: label,
      builder: (context, hovered, focused) => Container(
        width: math.max(size, _smallestTarget),
        height: math.max(size, _smallestTarget),
        alignment: Alignment.centerLeft,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: value ? colors.accent : null,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: value || hovered || focused ? colors.ink : colors.detail),
          ),
          child: value ? CustomPaint(painter: _Tick(colors.onAccent)) : null,
        ),
      ),
    );
  }
}

class _Tick extends CustomPainter {
  _Tick(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(size.width * 0.25, size.height * 0.52)
        ..lineTo(size.width * 0.43, size.height * 0.7)
        ..lineTo(size.width * 0.76, size.height * 0.32),
      pen,
    );
  }

  @override
  bool shouldRepaint(_Tick old) => old.color != color;
}

/// Each step of the scale as a small square; clicking the chosen one clears it. What the
/// numbers mean goes beside them, or below when there is no room.
class _ScaleRow extends StatelessWidget {
  const _ScaleRow({required this.field, required this.value, required this.onChanged});

  final TrackerField field;
  final int? value;
  final ValueChanged<Object?> onChanged;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final steps = Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (var step = field.low; step <= field.high; step++)
          Clickable(
            onTap: () => onChanged(step == value ? null : step),
            selected: step == value,
            label: '${field.label}: $step',
            builder: (context, hovered, focused) => Container(
              width: math.max(30, _smallestTarget),
              height: math.max(26, _smallestTarget),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: step == value ? look.colors.accent : (hovered ? look.colors.rule : null),
                borderRadius: BorderRadius.circular(look.corners.field),
                border: Border.all(color: focused ? look.colors.ink : look.colors.rule),
              ),
              child: ExcludeSemantics(
                child: Text(
                  '$step',
                  style: JournalType.of(context).figureSmall
                      .copyWith(color: step == value ? look.colors.onAccent : look.colors.detail),
                ),
              ),
            ),
          ),
      ],
    );
    if (field.meaning.isEmpty) return steps;
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        steps,
        Text(field.meaning, style: look.type.small),
      ],
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({required this.field, required this.value, required this.onChanged});

  final TrackerField field;
  final String? value;
  final ValueChanged<Object?> onChanged;

  @override
  Widget build(BuildContext context) => Choices<String?>(
    options: [for (final option in field.options) (option, option)],
    chosen: value,
    onChoose: onChanged,
    onClear: () => onChanged(null),
  );
}

/// A text input that reports its value when you press Enter or leave it.
abstract class _CommittingInput extends StatefulWidget {
  const _CommittingInput();
}

abstract class _CommittingState<W extends _CommittingInput> extends State<W> {
  late final controller = TextEditingController(text: initialText);
  final focus = FocusNode();

  String get initialText;
  void commit(String text);

  @override
  void initState() {
    super.initState();
    focus.addListener(() {
      if (!focus.hasFocus) commit(controller.text);
    });
  }

  @override
  void didUpdateWidget(W oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another entry opened: show its value, unless this one is being typed in.
    if (!focus.hasFocus && controller.text != initialText) controller.text = initialText;
  }

  @override
  void dispose() {
    controller.dispose();
    focus.dispose();
    super.dispose();
  }
}

class _NumberInput extends _CommittingInput {
  const _NumberInput({required this.field, required this.value, required this.onChanged});

  final TrackerField field;
  final num? value;
  final ValueChanged<Object?> onChanged;

  @override
  State<_NumberInput> createState() => _NumberInputState();
}

class _NumberInputState extends _CommittingState<_NumberInput> {
  @override
  String get initialText => widget.value == null ? '' : _plain(widget.value!);

  static String _plain(num n) => n == n.roundToDouble() ? '${n.round()}' : '$n';

  @override
  void commit(String text) => widget.onChanged(num.tryParse(text.trim().replaceAll(',', '.')));

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        BoxedField(
          controller: controller,
          focusNode: focus,
          width: 84,
          style: JournalType.of(context).figure,
          textAlign: TextAlign.end,
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\-]'))],
          onSubmitted: commit,
        ),
        if (widget.field.unit.isNotEmpty) ...[
          const SizedBox(width: 8),
          Text(widget.field.unit, style: look.type.small),
        ],
      ],
    );
  }
}

class _TextInput extends _CommittingInput {
  const _TextInput({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<Object?> onChanged;

  @override
  State<_TextInput> createState() => _TextInputState();
}

class _TextInputState extends _CommittingState<_TextInput> {
  @override
  String get initialText => widget.value;

  @override
  void commit(String text) => widget.onChanged(text.trim().isEmpty ? null : text);

  @override
  Widget build(BuildContext context) =>
      BoxedField(controller: controller, focusNode: focus, width: 320, onSubmitted: commit);
}
