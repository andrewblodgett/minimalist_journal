/// The one column every page's content sits in, so Write, Numbers and
/// Settings line up and change width together.
///
/// Its width is the writing column's: Settings → Text → Column width,
/// counted in characters of the text font at the text size, plus a margin
/// either side. It is centred on the window rather than on the page, so it
/// stays put when the sidebar is pinned beside it, as far as there is room.
/// Its right edge can be dragged to set the width ([ColumnGrip]).
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../core/settings.dart';
import 'journal.dart';
import 'typography.dart';

/// Space either side of the content.
const contentMargin = 48.0;

/// The column's width, margins included.
double contentWidth(BuildContext context) =>
    columnPixels(JournalType.of(context).body, SettingsScope.of(context).columnWidth) +
    2 * contentMargin;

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

/// Previews Column width so that the column's right edge lands where the pointer
/// is: [placeColumn] solved for the width. [pointer] is a global position, and
/// [pane] the box the column is placed in.
void dragColumnEdge(
  Journal journal,
  TextStyle body,
  RenderBox pane,
  Offset pointer, {
  double paneLeft = 0,
}) {
  final edge = pane.globalToLocal(pointer).dx;
  // Centred, the edge moves half as far as the width grows; pushed against
  // the pane's left side, as far.
  final width = math.min(2 * edge + paneLeft - pane.size.width, edge);
  final perCharacter = columnPixels(body, 1);
  final (min: least, max: most) = columnWidthRange;
  final characters = ((width - 2 * contentMargin) / perCharacter)
      .round()
      .clamp(least, most)
      .toInt();
  final settings = journal.settings;
  if (characters != settings.columnWidth) {
    journal.previewSettings(settings.copyWith(columnWidth: characters));
  }
}

/// How wide the grip on the column's edge is to the pointer.
const gripWidth = 16.0;

/// The column's right edge, to drag. A hairline shows while the pointer is
/// over it, and the width in characters while dragging.
class ColumnGrip extends StatefulWidget {
  const ColumnGrip({
    super.key,
    required this.characters,
    required this.onDrag,
    required this.onDone,
  });

  final int characters;

  /// Where the edge should go, as a global position.
  final ValueChanged<Offset> onDrag;

  /// The edge was let go of.
  final VoidCallback onDone;

  @override
  State<ColumnGrip> createState() => _ColumnGripState();
}

class _ColumnGripState extends State<ColumnGrip> {
  bool _hovered = false;
  bool _dragging = false;

  /// How far right of the edge the grip was taken, so the edge does not jump
  /// to the pointer.
  double _grabbedAt = 0;

  void _drag(Offset pointer) => widget.onDrag(pointer - Offset(_grabbedAt, 0));

  void _letGo() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final shown = _hovered || _dragging;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (details) {
          _grabbedAt = details.localPosition.dx - gripWidth / 2;
          setState(() => _dragging = true);
        },
        onHorizontalDragUpdate: (details) => _drag(details.globalPosition),
        onHorizontalDragEnd: (_) => _letGo(),
        onHorizontalDragCancel: _letGo,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: gripWidth / 2,
              top: 0,
              bottom: 0,
              width: 1,
              child: ColoredBox(color: shown ? look.colors.detail : const Color(0x00000000)),
            ),
            if (_dragging)
              Positioned(
                left: gripWidth / 2 + 8,
                top: 12,
                child: Text(
                  '${widget.characters} characters',
                  style: look.type.small,
                  softWrap: false,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The grip, placed on the right edge of a column at [place] in a pane
/// [paneWidth] wide. When the column fills the pane, the grip stays just
/// inside it, so it can still be grabbed.
Widget placedGrip(
  BuildContext pane,
  Journal journal,
  ({double left, double width}) place, {
  required double paneWidth,
  double paneLeft = 0,
}) {
  final body = JournalType.of(pane).body;
  final edge = place.left + place.width;
  return Positioned(
    left: math.min(edge - gripWidth / 2, paneWidth - gripWidth),
    top: 0,
    bottom: 0,
    width: gripWidth,
    child: ColumnGrip(
      characters: journal.settings.columnWidth,
      onDrag: (pointer) => dragColumnEdge(
        journal,
        body,
        pane.findRenderObject()! as RenderBox,
        pointer,
        paneLeft: paneLeft,
      ),
      onDone: () => journal.changeSettings(journal.settings),
    ),
  );
}

/// A scrolling page with its content in the column, and the grip on its edge.
class ColumnPage extends StatelessWidget {
  const ColumnPage({
    super.key,
    required this.journal,
    required this.child,
    this.top = 40,
    this.bottom = 80,
  });

  final Journal journal;
  final Widget child;
  final double top;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final columnWidth = contentWidth(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final place = placeColumn(constraints.maxWidth, columnWidth);
        return Stack(
          children: [
            Positioned.fill(
              child: SingleChildScrollView(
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
              ),
            ),
            placedGrip(context, journal, place, paneWidth: constraints.maxWidth),
          ],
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
