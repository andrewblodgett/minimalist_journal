/// Menus: a panel of choices at the pointer.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import '../look/palette.dart';
import 'clickable.dart';
import 'surfaces.dart';
import 'text.dart';

/// Cut, copy, paste and select all, at the pointer.
class EditMenu extends StatelessWidget {
  const EditMenu({super.key, required this.look, required this.state, required this.extras});

  /// The field's look: the menu is built in the overlay, outside its scope.
  final Look look;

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
      child: LookScope(
        look: look,
        child: MenuPanel(groups: [extras, edits]),
      ),
    );
  }
}

/// One choice in a [MenuPanel]. With no [onTap] it is a note, shown faintly.
class MenuItem {
  const MenuItem(this.label, this.onTap);

  final String label;
  final VoidCallback? onTap;
}

/// Choices in a bordered panel. A rule divides the groups. [highlighted] is the choice the
/// arrow keys are on, counting down through all the groups.
class MenuPanel extends StatelessWidget {
  const MenuPanel({super.key, required this.groups, this.highlighted});

  final List<List<MenuItem>> groups;
  final int? highlighted;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context).on(Surface.raised);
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
                    ? look.type.text.copyWith(color: look.colors.faint)
                    : look.type.text,
              ),
            ),
          ),
        );
      }
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 160, maxWidth: 320),
      child: IntrinsicWidth(
        child: Raised(
          padding: const EdgeInsets.symmetric(vertical: 4),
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
