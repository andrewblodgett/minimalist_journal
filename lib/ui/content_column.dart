/// The one column every page's content sits in, so Write, Numbers and
/// Settings line up and change width together.
///
/// Its width is the writing column's: Settings → Appearance → Column width,
/// counted in characters of the text font at the text size, plus a margin
/// either side. It is centred on the window rather than on the page, so it
/// stays put when the sidebar is pinned beside it, as far as there is room.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'look.dart';

/// Space either side of the content.
const contentMargin = 48.0;

/// The column's width, margins included.
double contentWidth(Look look) =>
    columnPixels(look.type.body, look.settings.columnWidth) + 2 * contentMargin;

/// Where the column goes in a pane [paneWidth] wide whose left edge is
/// [paneLeft] pixels from the window's: centred on the window if the pane
/// allows, else as near as it does.
({double left, double width}) placeColumn(
  double paneWidth,
  double columnWidth, {
  double paneLeft = 0,
}) {
  final width = math.min(columnWidth, paneWidth);
  final centred = (paneWidth + paneLeft - width) / 2 - paneLeft;
  return (left: centred.clamp(0.0, paneWidth - width), width: width);
}

/// A scrolling page with its content in the column.
class ColumnPage extends StatelessWidget {
  const ColumnPage({super.key, required this.child, this.top = 40, this.bottom = 80});

  final Widget child;
  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final columnWidth = contentWidth(Look.of(context));
    return LayoutBuilder(
      builder: (context, constraints) {
        final place = placeColumn(constraints.maxWidth, columnWidth);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(place.left, top, 0, bottom),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: place.width,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: contentMargin),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Characters per line, in pixels, from the text font's average character
/// width (measured once per font and size).
double columnPixels(TextStyle body, int columns) {
  final key = (body.fontFamily, body.fontSize);
  final perCharacter = _characterWidths.putIfAbsent(key, () {
    final painter = TextPainter(
      text: TextSpan(text: _sample, style: body),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width / _sample.length;
    painter.dispose();
    return width;
  });
  return perCharacter * columns;
}

const _sample =
    'It was late when we came back along the river, and the lamps were lit in '
    'every window of the town.';
final _characterWidths = <(String?, double?), double>{};
