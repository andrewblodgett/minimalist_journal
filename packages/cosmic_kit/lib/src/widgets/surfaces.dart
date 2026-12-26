/// The surfaces things are drawn on, over the window itself. Each also hands
/// down the look for its contents, since what can be read depends on what it
/// is on (see Surface).
library;

import 'package:flutter/widgets.dart';

import '../look/look.dart';
import '../look/palette.dart';

/// A more solid area of the window for whatever has quiet text in it. With a
/// theme that has no panels, it draws nothing.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    this.padding = EdgeInsets.zero,
    this.rounded = true,
    this.clear = false,
    required this.child,
  });

  final EdgeInsetsGeometry padding;

  /// False for one that runs to the window's edges, such as a sidebar.
  final bool rounded;

  /// Leaves out the panel's background, so that the glass is as clear as the
  /// window's. Text in it is still the gray it would be on a panel, which can
  /// be hard to read over a bright wallpaper.
  final bool clear;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context).on(Surface.panel);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: look.colors.hasPanels && !clear ? look.panelBackground : null,
        borderRadius: rounded ? BorderRadius.circular(look.corners.panel) : null,
      ),
      child: Padding(
        padding: padding,
        child: _OnSurface(look: look, child: child),
      ),
    );
  }
}

/// A slightly lighter area for things that belong together, as COSMIC groups
/// settings. With a theme that has one background for everything, an outline.
class Card extends StatelessWidget {
  const Card({super.key, this.padding = EdgeInsets.zero, required this.child});

  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors.hasPanels ? look.cardBackground : null,
        border: colors.hasPanels ? null : Border.all(color: colors.rule),
        borderRadius: BorderRadius.circular(look.corners.panel),
      ),
      child: child,
    );
  }
}

/// Something that lies over the page, such as a menu or a note: solid,
/// bordered, and casting a shadow.
class Raised extends StatelessWidget {
  const Raised({super.key, this.padding = EdgeInsets.zero, this.radius, required this.child});

  final EdgeInsetsGeometry padding;

  /// The corners' radius; a menu's when null.
  final double? radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context).on(Surface.raised);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: look.colors.raised,
        borderRadius: BorderRadius.circular(radius ?? look.corners.panel),
        border: Border.all(color: look.colors.rule),
        boxShadow: const [
          BoxShadow(color: Color(0x52000000), blurRadius: 16, offset: Offset(0, 4)),
        ],
      ),
      child: _OnSurface(look: look, child: child),
    );
  }
}

class _OnSurface extends StatelessWidget {
  const _OnSurface({required this.look, required this.child});

  final Look look;
  final Widget child;

  @override
  Widget build(BuildContext context) => LookScope(
    look: look,
    child: DefaultTextStyle(style: look.type.text, child: child),
  );
}
