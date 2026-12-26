/// Buttons.
library;

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import '../window/cosmic_icon.dart';
import 'clickable.dart';

enum ButtonKind {
  /// Filled with the accent color: the one main action on a page.
  primary,

  /// Filled with a quiet gray.
  normal,

  /// Only its words, in the accent color, until the pointer is over it.
  text,
}

class Button extends StatelessWidget {
  const Button(
    this.label, {
    super.key,
    required this.onTap,
    this.kind = ButtonKind.normal,
    this.color,
    this.canFocus = true,
  });

  final String label;

  /// Null for a button that cannot be used now.
  final VoidCallback? onTap;
  final ButtonKind kind;

  /// The color of the label, in place of the kind's own.
  final Color? color;

  /// False for one the Tab key passes over.
  final bool canFocus;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    return Clickable(
      onTap: onTap,
      canFocus: canFocus,
      builder: (context, hovered, focused) {
        final (fill, text) = switch (kind) {
          ButtonKind.primary => (hovered ? colors.accentHover : colors.accent, colors.onAccent),
          ButtonKind.normal => (hovered ? colors.buttonHover : colors.button, colors.ink),
          ButtonKind.text => (hovered ? textButtonHover : clear, colors.accentText),
        };
        return Opacity(
          opacity: onTap == null ? 0.5 : 1,
          child: Container(
            constraints: BoxConstraints(minHeight: look.controlHeight),
            padding: EdgeInsets.symmetric(horizontal: look.density.small + 2, vertical: 1),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(look.corners.button),
              border: Border.all(color: focused ? colors.accentText : clear),
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(label, style: look.type.text.copyWith(color: color ?? text)),
            ),
          ),
        );
      },
    );
  }
}

/// No color at all: a border or a fill that only shows at times.
const clear = Color(0x00000000);

/// Behind a text or icon button under the pointer: COSMIC's middle gray, a
/// fifth opaque, which shows on light and dark alike.
const textButtonHover = Color(0x33636363);

/// A round button with only an icon.
class IconButton extends StatelessWidget {
  const IconButton(
    this.icon, {
    super.key,
    required this.onTap,
    required this.tooltip,
    this.color,
    this.size = 32,
    this.canFocus = true,
  });

  final CosmicIcon icon;
  final VoidCallback? onTap;
  final String tooltip;

  /// Ink when null.
  final Color? color;

  /// How wide and high the button is; the icon itself is always 16.
  final double size;
  final bool canFocus;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Clickable(
      onTap: onTap,
      tooltip: tooltip,
      canFocus: canFocus,
      builder: (context, hovered, focused) => Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            // As round as COSMIC's roundness setting makes it, up to a circle.
            borderRadius: BorderRadius.circular(look.corners.button.clamp(0, size / 2)),
            color: hovered ? textButtonHover : null,
            border: Border.all(color: focused ? look.colors.accentText : clear),
          ),
          child: CosmicIconView(icon, color: color ?? look.colors.ink),
        ),
      ),
    );
  }
}
