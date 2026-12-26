/// Buttons.
library;

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import 'clickable.dart';

enum ButtonKind {
  /// Filled with the accent color: the one main action on a page.
  primary,

  /// Outlined.
  normal,
}

class Button extends StatelessWidget {
  const Button(this.label, {super.key, required this.onTap, this.kind = ButtonKind.normal});

  final String label;

  /// Null for a button that cannot be used now.
  final VoidCallback? onTap;
  final ButtonKind kind;

  static const _clear = Color(0x00000000);

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    return Clickable(
      onTap: onTap,
      builder: (context, hovered, focused) {
        final (fill, border, text) = switch (kind) {
          ButtonKind.primary => (colors.accent, colors.accent, colors.onAccent),
          ButtonKind.normal => (hovered ? colors.rule : _clear, colors.rule, colors.ink),
        };
        return Opacity(
          opacity: onTap == null ? 0.5 : 1,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(look.corners.button),
              border: Border.all(color: focused ? colors.ink : border),
            ),
            child: Text(label, style: look.type.text.copyWith(color: text)),
          ),
        );
      },
    );
  }
}
