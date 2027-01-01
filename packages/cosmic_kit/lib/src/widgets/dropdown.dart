/// One of many, chosen from a menu.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import '../window/cosmic_icon.dart';
import 'buttons.dart';
import 'clickable.dart';
import 'menu.dart';
import 'over.dart';

/// The choice made, on a button that opens a menu of them all. For more options
/// than fit on a line, where [Choices] would wrap.
class Dropdown<T> extends StatelessWidget {
  const Dropdown({
    super.key,
    required this.options,
    required this.chosen,
    required this.onChoose,
    this.styleOf,
  });

  final List<(T, String)> options;
  final T chosen;
  final void Function(T) onChoose;

  /// Each option's own look, to show what it does (a font in that font).
  final TextStyle Function(T)? styleOf;

  int? get _chosenIndex {
    final index = options.indexWhere((option) => option.$1 == chosen);
    return index < 0 ? null : index;
  }

  void _open(BuildContext context) => unawaited(
    showMenuAt(context, belowWidget(context), [
      [
        for (final (value, name) in options)
          MenuItem(
            name,
            () => onChoose(value),
            checked: value == chosen,
            style: styleOf?.call(value),
          ),
      ],
    ], highlighted: _chosenIndex),
  );

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    final index = _chosenIndex;
    final name = index == null ? '$chosen' : options[index].$2;
    return Clickable(
      onTap: () => _open(context),
      builder: (context, hovered, focused) => Container(
        constraints: BoxConstraints(minHeight: look.controlHeight),
        padding: const EdgeInsets.only(left: 12, right: 8),
        decoration: BoxDecoration(
          color: hovered ? colors.buttonHover : colors.button,
          borderRadius: BorderRadius.circular(look.corners.button),
          border: Border.all(color: focused ? colors.accentText : clear),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: look.type.text.merge(styleOf?.call(chosen)),
              ),
            ),
            CosmicIconView(CosmicIcon.opensDown, color: colors.ink),
          ],
        ),
      ),
    );
  }
}
