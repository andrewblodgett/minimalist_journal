/// Ways to choose: one of a few words, on or off, and a number in steps.
library;

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import '../window/cosmic_icon.dart';
import 'buttons.dart';
import 'clickable.dart';

/// One of a few words to choose from, all in view: the chosen one in the
/// accent color on a gray pill, as in COSMIC's segmented buttons.
class Choices<T> extends StatelessWidget {
  const Choices({
    super.key,
    required this.options,
    required this.chosen,
    required this.onChoose,
    this.onClear,
    this.style,
    this.styleOf,
    this.alignment = WrapAlignment.start,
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

  /// Where the words are in the width given.
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: alignment,
    spacing: 2,
    runSpacing: 2,
    children: [for (final (value, name) in options) _option(context, value, name)],
  );

  Widget _option(BuildContext context, T value, String name) {
    final look = Look.of(context);
    final colors = look.colors;
    final isChosen = value == chosen;
    final own = styleOf?.call(value);
    return Clickable(
      onTap: isChosen ? onClear : () => onChoose(value),
      selected: isChosen,
      builder: (context, hovered, focused) => Container(
        constraints: BoxConstraints(minHeight: look.controlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: isChosen ? colors.button : (hovered ? textButtonHover : null),
          borderRadius: BorderRadius.circular(look.corners.button),
          border: Border.all(color: focused ? colors.accentText : clear),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            name,
            style: (style ?? look.type.text)
                .merge(own)
                .copyWith(color: own?.color ?? (isChosen ? colors.accentText : colors.ink)),
          ),
        ),
      ),
    );
  }
}

/// An on/off switch, with its label (if any) to the left.
class Toggle extends StatelessWidget {
  const Toggle({super.key, this.label, required this.value, required this.onChanged});

  final String? label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  static const _height = 24.0, _width = 48.0, _margin = 2.0;
  static const _knob = _height - 2 * _margin;
  static const _slide = Duration(milliseconds: 200);

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    final label = this.label;
    final radius = look.corners.button.clamp(0.0, _height / 2);
    return Clickable(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      toggled: value,
      builder: (context, hovered, focused) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label != null) ...[
            Flexible(child: Text(label, style: look.type.text)),
            const SizedBox(width: 12),
          ],
          Opacity(
            opacity: onChanged == null ? 0.5 : 1,
            child: AnimatedContainer(
              duration: _slide,
              width: _width,
              height: _height,
              padding: const EdgeInsets.all(_margin),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              decoration: BoxDecoration(
                color: value ? colors.accent : colors.track,
                borderRadius: BorderRadius.circular(radius),
              ),
              // Drawn over the switch, so that it does not push the knob in.
              foregroundDecoration: BoxDecoration(
                color: hovered ? colors.hover : null,
                borderRadius: BorderRadius.circular(radius),
                border: focused ? Border.all(color: colors.ink) : null,
              ),
              child: SizedBox.square(
                dimension: _knob,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.knob,
                    borderRadius: BorderRadius.circular((radius - _margin).clamp(0, _knob / 2)),
                  ),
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
    Widget button(CosmicIcon icon, String tooltip, num to) => IconButton(
      icon,
      tooltip: tooltip,
      onTap: to < min || to > max ? null : () => onChanged(to),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: look.colors.button,
        borderRadius: BorderRadius.circular(look.corners.button),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(CosmicIcon.less, 'Less', _round(value - step)),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48),
            child: Text(
              format?.call(value) ?? '$value',
              textAlign: TextAlign.center,
              style: look.type.figure,
            ),
          ),
          button(CosmicIcon.more, 'More', _round(value + step)),
        ],
      ),
    );
  }

  /// Avoid 1.5500000001 after a few steps of 0.05.
  num _round(num n) => n is int ? n : (n * 1000).round() / 1000;
}
