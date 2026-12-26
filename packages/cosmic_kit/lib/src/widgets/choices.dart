/// Ways to choose: one of a few words, on or off, and a number in steps.
library;

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import 'clickable.dart';
import 'text.dart';

/// One of a few words to choose from, all in view: the chosen one in ink,
/// underlined in the accent; the others in detail until hovered.
class Choices<T> extends StatelessWidget {
  const Choices({
    super.key,
    required this.options,
    required this.chosen,
    required this.onChoose,
    this.onClear,
    this.style,
    this.styleOf,
  });

  final List<(T, String)> options;
  final T chosen;
  final void Function(T) onChoose;

  /// Clicking the chosen word again takes the choice back, for a choice that
  /// can be left open. Without this the click does nothing.
  final VoidCallback? onClear;

  /// The size the words are set in; the interface's text size if null.
  final TextStyle? style;

  /// Each option's own look, to show what it does (a font in that font, an
  /// accent in that color).
  final TextStyle Function(T)? styleOf;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final base = style ?? look.type.text;
    return Wrap(
      spacing: 14,
      runSpacing: 4,
      children: [
        for (final (value, name) in options)
          if (value == chosen)
            _clearable(
              Text(
                name,
                style: base
                    .merge(styleOf?.call(value))
                    .copyWith(
                      color: styleOf?.call(value).color ?? look.colors.ink,
                      decoration: TextDecoration.underline,
                      decorationColor: look.colors.accent,
                      decorationThickness: 2,
                    ),
              ),
            )
          else
            TextLink(
              name,
              style: base
                  .merge(styleOf?.call(value))
                  .copyWith(color: styleOf?.call(value).color ?? look.colors.detail),
              onTap: () => onChoose(value),
            ),
      ],
    );
  }

  Widget _clearable(Widget word) =>
      onClear == null ? word : Clickable(onTap: onClear, builder: (context, _, _) => word);
}

/// An on/off switch, with its label (if any) to the left.
class Toggle extends StatelessWidget {
  const Toggle({super.key, this.label, required this.value, required this.onChanged});

  final String? label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  static const _height = 18.0, _width = 32.0, _padding = 2.0;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    final label = this.label;
    return Clickable(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      builder: (context, hovered, focused) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label != null) ...[
            Flexible(child: Text(label, style: look.type.text)),
            const SizedBox(width: 12),
          ],
          AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: _width,
            height: _height,
            padding: const EdgeInsets.all(_padding),
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            decoration: BoxDecoration(
              color: value ? colors.accent : colors.rule,
              borderRadius: BorderRadius.circular(_height / 2),
              border: focused ? Border.all(color: colors.ink) : null,
            ),
            child: AspectRatio(
              aspectRatio: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: value ? colors.onAccent : colors.detail,
                  shape: BoxShape.circle,
                ),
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
          borderRadius: BorderRadius.circular(look.corners.field),
        ),
        child: Text(
          text,
          style: look.type.text.copyWith(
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
