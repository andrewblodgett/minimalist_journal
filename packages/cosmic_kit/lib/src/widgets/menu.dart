/// Menus: a panel of choices at the pointer.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import '../look/palette.dart';
import '../window/cosmic_icon.dart';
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
  const MenuItem(this.label, this.onTap, {this.detail, this.checked, this.style});

  final String label;
  final VoidCallback? onTap;

  /// Shown at the right: the keys that do the same.
  final String? detail;

  /// Whether it is the choice made, for one of several to choose from.
  final bool? checked;

  /// The label's own look, to show what it does (a font in that font).
  final TextStyle? style;

  MenuItem withAction(VoidCallback? onTap) =>
      MenuItem(label, onTap, detail: detail, checked: checked, style: style);
}

/// Choices in a bordered panel. A rule divides the groups. [highlighted] is the choice the
/// arrow keys are on, counting down through all the groups.
class MenuPanel extends StatelessWidget {
  const MenuPanel({super.key, required this.groups, this.highlighted, this.maxHeight});

  final List<List<MenuItem>> groups;
  final int? highlighted;

  /// Scrolls when it would be higher. As high as the window when null.
  final double? maxHeight;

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
            canFocus: false,
            selected: item.checked,
            builder: (context, hovered, focused) =>
                _MenuRow(item: item, look: look, lit: lit || hovered),
          ),
        );
      }
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: 160,
        maxWidth: 360,
        maxHeight: maxHeight ?? double.infinity,
      ),
      child: IntrinsicWidth(
        child: Raised(
          padding: const EdgeInsets.all(_edge),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
      ),
    );
  }

  /// The room between the menu's edge and its rows.
  static const _edge = 4.0;
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.item, required this.look, required this.lit});

  final MenuItem item;
  final Look look;
  final bool lit;

  static const _checkSize = 16.0;

  @override
  Widget build(BuildContext context) {
    final colors = look.colors;
    final ink = item.onTap == null ? colors.faint : colors.ink;
    return Container(
      constraints: BoxConstraints(minHeight: look.controlHeight + look.density.extraSmall),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      decoration: BoxDecoration(
        color: lit ? colors.hover : null,
        borderRadius: BorderRadius.circular((look.corners.panel - MenuPanel._edge).clamp(2, 32)),
      ),
      child: Row(
        children: [
          if (item.checked case final checked?) ...[
            SizedBox.square(
              dimension: _checkSize,
              child: checked ? CosmicIconView(CosmicIcon.chosen, color: colors.accentText) : null,
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: look.type.text.merge(item.style).copyWith(color: ink),
            ),
          ),
          if (item.detail case final detail?)
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Text(detail, style: look.type.text.copyWith(color: colors.detail)),
            ),
        ],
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
