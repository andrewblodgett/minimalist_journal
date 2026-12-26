/// Text that does something, headings, and the hairline.
library;

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import 'clickable.dart';

/// Interface text that does something when clicked: detail color, ink on hover.
class TextLink extends StatelessWidget {
  const TextLink(this.label, {super.key, required this.onTap, this.style});

  final String label;
  final VoidCallback? onTap;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final base = style ?? look.type.text.copyWith(color: look.colors.detail);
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

/// A [TextLink] for something with no undo, such as unsubscribing: the first
/// click only asks, by changing the words to [confirm] in ink, and a second
/// click does it. Moving the pointer away asks again next time.
class ConfirmLink extends StatefulWidget {
  const ConfirmLink(
    this.label, {
    super.key,
    required this.confirm,
    required this.onConfirmed,
    this.style,
  });

  final String label;

  /// What it says after the first click: "Click again to …".
  final String confirm;
  final VoidCallback onConfirmed;
  final TextStyle? style;

  @override
  State<ConfirmLink> createState() => _ConfirmLinkState();
}

class _ConfirmLinkState extends State<ConfirmLink> {
  bool _asking = false;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final style = widget.style ?? look.type.text.copyWith(color: look.colors.detail);
    return MouseRegion(
      onExit: (_) {
        if (_asking) setState(() => _asking = false);
      },
      child: TextLink(
        _asking ? widget.confirm : widget.label,
        style: _asking ? style.copyWith(color: look.colors.ink) : style,
        onTap: _asking ? widget.onConfirmed : () => setState(() => _asking = true),
      ),
    );
  }
}

/// A one-pixel line in the palette's rule color.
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

/// Text in spaced capitals: section names and small headings.
class CapsText extends StatelessWidget {
  const CapsText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: style ?? Look.of(context).type.caps);
}
