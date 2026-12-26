/// The offline map: coastlines, lakes, borders and major roads from Natural
/// Earth (shipped with the app, see tool/build_map.dart), with your entries as
/// dots. Scroll or pinch to zoom, drag to move.
///
/// The Numbers page shows where you wrote, and clicking a dot lists its
/// entries. Settings and an entry's location stamp use the same map to pick a
/// place: there a click chooses the spot.
///
/// Positions are Web Mercator in the unit square (see core/map_data.dart). At
/// zoom z the whole world is 256 · 2^z pixels wide, as in web maps, and the
/// level of detail drawn is the coarsest that still looks right at that zoom.
library;

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import '../core/map_data.dart';
import '../core/moment.dart';
import 'charts.dart';
import 'tips.dart';

/// An entry on the map.
class MapDot {
  const MapDot(this.id, this.point, this.created);
  final String id;
  final MapPoint point;
  final Moment created;
}

class MapView extends StatefulWidget {
  const MapView({
    super.key,
    this.dots = const [],
    this.marker,
    this.onOpen,
    this.onPick,
    this.height = 420,
  });

  /// Entries, drawn as dots that merge where they would overlap.
  final List<MapDot> dots;

  /// A chosen place, drawn as a ring: home, or an entry's stamp.
  final MapPoint? marker;

  /// Called with the entries of a dot that was clicked.
  final ValueChanged<List<MapDot>>? onOpen;

  /// Called with the place clicked, when clicking chooses a place.
  final ValueChanged<({double lat, double lon})>? onPick;

  final double height;

  @override
  State<MapView> createState() => _MapViewState();
}

const _minZoomFloor = 0.0;
const _maxZoom = 12.0;

/// How close (in pixels) two dots may come before they merge.
const _mergeDistance = 24.0;

class _MapViewState extends State<MapView> {
  /// Null until the first layout, which fits the map to the dots.
  double? _zoom;
  MapPoint _center = (x: 0.5, y: 0.5);
  Size _size = Size.zero;

  double _zoomAtGestureStart = 0;
  final _paths = _PathCache();
  _Clusters? _clusters;
  int? _hovered;

  double get _worldPx => 256 * math.pow(2, _zoom!).toDouble();

  double get _minZoom =>
      math.max(_minZoomFloor, math.log(math.max(_size.width, 1) / 256) / math.ln2);

  Offset _toScreen(MapPoint point) => Offset(
    (point.x - _center.x) * _worldPx + _size.width / 2,
    (point.y - _center.y) * _worldPx + _size.height / 2,
  );

  MapPoint _toWorld(Offset position) => (
    x: _center.x + (position.dx - _size.width / 2) / _worldPx,
    y: _center.y + (position.dy - _size.height / 2) / _worldPx,
  );

  @override
  void initState() {
    super.initState();
    WorldMap.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(MapView old) {
    super.didUpdateWidget(old);
    if (!identical(old.dots, widget.dots)) _clusters = null;
    // A marker moved somewhere out of sight (coordinates typed or pasted) is
    // brought into view.
    final marker = widget.marker;
    if (marker != null && marker != old.marker && _zoom != null) {
      if (!(Offset.zero & _size).deflate(24).contains(_toScreen(marker))) {
        _center = marker;
        _keepInside();
      }
    }
  }

  /// Show every dot (or the marker, or the world), as large as fits.
  void _fit() {
    final points = [
      for (final dot in widget.dots) dot.point,
      if (widget.dots.isEmpty) ?widget.marker,
    ];
    if (points.isEmpty) {
      _zoom = _minZoom;
      _center = (x: 0.5, y: 0.5);
    } else {
      final left = points.map((p) => p.x).reduce(math.min);
      final right = points.map((p) => p.x).reduce(math.max);
      final top = points.map((p) => p.y).reduce(math.min);
      final bottom = points.map((p) => p.y).reduce(math.max);
      const margin = 48.0;
      final fits = [
        if (right > left) (_size.width - 2 * margin) / ((right - left) * 256),
        if (bottom > top) (_size.height - 2 * margin) / ((bottom - top) * 256),
      ];
      // A single place opens at about the scale of a city and its region.
      final zoom = fits.isEmpty ? 8.0 : math.log(fits.reduce(math.min)) / math.ln2;
      _zoom = zoom.clamp(_minZoom, 10.0);
      _center = (x: (left + right) / 2, y: (top + bottom) / 2);
    }
    _keepInside();
  }

  void _zoomAround(Offset focus, double zoom) {
    final before = _toWorld(focus);
    _zoom = zoom.clamp(_minZoom, _maxZoom);
    final after = _toWorld(focus);
    _center = (x: _center.x + before.x - after.x, y: _center.y + before.y - after.y);
    _keepInside();
  }

  /// Keep the world covering the view, so it never drifts off into blank space.
  void _keepInside() {
    final halfWidth = _size.width / 2 / _worldPx;
    final halfHeight = _size.height / 2 / _worldPx;
    _center = (
      x: halfWidth >= 0.5 ? 0.5 : _center.x.clamp(halfWidth, 1 - halfWidth),
      y: halfHeight >= 0.5 ? 0.5 : _center.y.clamp(halfHeight, 1 - halfHeight),
    );
  }

  void _onScroll(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final scroll = event as PointerScrollEvent;
      setState(() => _zoomAround(scroll.localPosition, _zoom! - scroll.scrollDelta.dy / 160));
    });
  }

  void _onTap(TapUpDetails details) {
    final index = _clusterAt(details.localPosition);
    final onOpen = widget.onOpen;
    if (index != null && onOpen != null) {
      onOpen(_clusters!.all[index].dots);
      return;
    }
    final onPick = widget.onPick;
    if (onPick != null) onPick(unproject(_toWorld(details.localPosition)));
  }

  _Clusters _clustersNow() {
    final zoom = _zoom!;
    final cached = _clusters;
    if (cached != null && cached.zoom == zoom) return cached;
    return _clusters = _Clusters.of(widget.dots, zoom, _worldPx);
  }

  int? _clusterAt(Offset position) {
    final clusters = _clustersNow().all;
    int? nearest;
    var best = double.infinity;
    for (final (index, cluster) in clusters.indexed) {
      final distance = (_toScreen(cluster.center) - position).distance;
      if (distance <= math.max(cluster.radius + 4, 8) && distance < best) {
        (best, nearest) = (distance, index);
      }
    }
    return nearest;
  }

  Tip? _tipAt(Offset position) {
    final index = _clusterAt(position);
    if (index == null) return null;
    final cluster = _clustersNow().all[index];
    return Tip(
      cluster.describe(),
      Rect.fromCircle(center: _toScreen(cluster.center), radius: cluster.radius),
    );
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return SizedBox(
      height: widget.height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          if (size != _size) {
            _size = size;
            if (_zoom == null) {
              _fit();
            } else {
              _zoomAround(size.center(Offset.zero), _zoom!);
            }
          }
          final clusters = _clustersNow();
          final map = Listener(
            onPointerSignal: _onScroll,
            child: GestureDetector(
              onTapUp: _onTap,
              onScaleStart: (_) => _zoomAtGestureStart = _zoom!,
              onScaleUpdate: (details) => setState(() {
                _center = (
                  x: _center.x - details.focalPointDelta.dx / _worldPx,
                  y: _center.y - details.focalPointDelta.dy / _worldPx,
                );
                _zoomAround(
                  details.localFocalPoint,
                  _zoomAtGestureStart + math.log(details.scale) / math.ln2,
                );
              }),
              child: TipLayer(
                tipAt: _tipAt,
                cursor: widget.onPick != null ? SystemMouseCursors.precise : MouseCursor.defer,
                onChanged: (tip) =>
                    setState(() => _hovered = tip == null ? null : _clusterAt(tip.anchor.center)),
                child: CustomPaint(
                  size: size,
                  painter: _MapPainter(
                    world: WorldMap.loaded,
                    paths: _paths,
                    zoom: _zoom!,
                    center: _center,
                    clusters: clusters.all,
                    hovered: _hovered,
                    marker: widget.marker,
                    colors: look.colors,
                  ),
                ),
              ),
            ),
          );
          return ClipRRect(
            borderRadius: BorderRadius.circular(look.corners.panel),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border.all(color: look.colors.rule),
                borderRadius: BorderRadius.circular(look.corners.panel),
              ),
              child: Stack(
                children: [
                  Positioned.fill(child: map),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: _Controls(
                      onZoomIn: () =>
                          setState(() => _zoomAround(size.center(Offset.zero), _zoom! + 1)),
                      onZoomOut: () =>
                          setState(() => _zoomAround(size.center(Offset.zero), _zoom! - 1)),
                      onFit: () => setState(_fit),
                    ),
                  ),
                  if (WorldMap.loaded == null)
                    Positioned(
                      left: 12,
                      bottom: 10,
                      child: Text('Drawing the map…', style: look.type.small),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// + − and "fit", in the map's corner.
class _Controls extends StatelessWidget {
  const _Controls({required this.onZoomIn, required this.onZoomOut, required this.onFit});

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    Widget button(String label, VoidCallback onTap, String tooltip) => Clickable(
      onTap: onTap,
      tooltip: tooltip,
      builder: (context, hovered, focused) => Container(
        constraints: const BoxConstraints(minWidth: 28, minHeight: 26),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        color: hovered || focused ? look.colors.rule : null,
        child: Text(label, style: look.type.text),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: look.colors.panel,
        borderRadius: BorderRadius.circular(look.corners.field),
        border: Border.all(color: look.colors.rule),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button('+', onZoomIn, 'Zoom in'),
          button('−', onZoomOut, 'Zoom out'),
          button('fit', onFit, 'Show everything'),
        ],
      ),
    );
  }
}

// --- merging dots -------------------------------------------------------------

class _Cluster {
  _Cluster(this.seedX, this.seedY);

  /// Where the first dot fell, in world pixels; nearby dots join it.
  final double seedX, seedY;
  final dots = <MapDot>[];
  double _sumX = 0, _sumY = 0;

  void add(MapDot dot) {
    dots.add(dot);
    _sumX += dot.point.x;
    _sumY += dot.point.y;
  }

  /// The middle of its dots.
  MapPoint get center => (x: _sumX / dots.length, y: _sumY / dots.length);

  /// Grows with the count, slowly enough that one busy place does not cover
  /// its neighbours.
  double get radius => math.min(4 + 2.5 * math.log(dots.length) / math.ln2, 14);

  String describe() {
    final first = dots.first.created.wall, last = dots.last.created.wall;
    if (dots.length == 1) return fullDate(first);
    final count = '${dots.length} entries';
    if (isoDay(first) == isoDay(last)) return '$count, ${fullDate(first)}';
    return '$count, ${plainDate(first)} to ${plainDate(last)}';
  }
}

/// The dots merged for one zoom: dots closer than [_mergeDistance] pixels
/// join the first one placed near them.
class _Clusters {
  _Clusters(this.zoom, this.all);

  factory _Clusters.of(List<MapDot> dots, double zoom, double worldPx) {
    final oldestFirst = [...dots]..sort((a, b) => a.created.compareTo(b.created));
    final byCell = <(int, int), List<_Cluster>>{};
    final all = <_Cluster>[];
    for (final dot in oldestFirst) {
      final x = dot.point.x * worldPx, y = dot.point.y * worldPx;
      final cellX = (x / _mergeDistance).floor(), cellY = (y / _mergeDistance).floor();
      _Cluster? joined;
      search:
      for (var dx = -1; dx <= 1; dx++) {
        for (var dy = -1; dy <= 1; dy++) {
          for (final cluster in byCell[(cellX + dx, cellY + dy)] ?? const <_Cluster>[]) {
            final ex = cluster.seedX - x, ey = cluster.seedY - y;
            if (ex * ex + ey * ey <= _mergeDistance * _mergeDistance) {
              joined = cluster;
              break search;
            }
          }
        }
      }
      if (joined == null) {
        joined = _Cluster(x, y);
        all.add(joined);
        (byCell[(cellX, cellY)] ??= []).add(joined);
      }
      joined.add(dot);
    }
    return _Clusters(zoom, all);
  }

  final double zoom;
  final List<_Cluster> all;
}

// --- the outlines -------------------------------------------------------------

/// The map's three levels of detail, loaded from the app's assets once, on a
/// background isolate.
class WorldMap {
  WorldMap._(this._levels);

  final List<_Level> _levels;

  /// The map, once [load] has finished; null before.
  static WorldMap? loaded;
  static Future<WorldMap>? _loading;

  static Future<WorldMap> load() => _loading ??= _load();

  static Future<WorldMap> _load() async {
    final files = <Uint8List>[];
    for (var level = 0; level < 3; level++) {
      final data = await rootBundle.load('assets/map/world-$level.bin');
      files.add(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    }
    // Decoding and filing a million points takes a moment, so it happens off
    // the interface's thread; the result moves back without being copied.
    return loaded = WorldMap._(
      await Isolate.run(
        () => [
          for (final (level, file) in files.indexed) _Level(decodeMap(file), grid: _grids[level]),
        ],
      ),
    );
  }

  /// Each level's tiles across: more detail, finer tiles.
  static const _grids = [1, 16, 128];

  /// The level drawn at [zoom]: each was simplified for the zooms below the
  /// next one's (see tool/build_map.dart).
  static int levelFor(double zoom) => zoom < 3 ? 0 : (zoom < 6 ? 1 : 2);
}

/// A piece of one line, short enough that drawing only what is on screen
/// skips most of a long coastline.
class _Piece {
  _Piece(this.feature, this.points);
  final MapFeature feature;
  final Float32List points;
}

/// One level of detail, with its pieces filed by the tiles of a [grid] × [grid]
/// division of the world they touch.
class _Level {
  _Level(List<MapLine> lines, {required this.grid})
    : tiles = List.generate(grid * grid, (_) => <int>[]) {
    const pieceLength = 64;
    for (final line in lines) {
      final count = line.points.length ~/ 2;
      for (var start = 0; start < count - 1; start += pieceLength) {
        final end = math.min(start + pieceLength, count - 1);
        // Pieces share their end points, so the line stays joined.
        final points = Float32List.sublistView(line.points, start * 2, end * 2 + 2);
        final index = pieces.length;
        pieces.add(_Piece(line.feature, points));
        var left = 1.0, top = 1.0, right = 0.0, bottom = 0.0;
        for (var i = 0; i < points.length; i += 2) {
          left = math.min(left, points[i]);
          right = math.max(right, points[i]);
          top = math.min(top, points[i + 1]);
          bottom = math.max(bottom, points[i + 1]);
        }
        for (var y = _tile(top); y <= _tile(bottom); y++) {
          for (var x = _tile(left); x <= _tile(right); x++) {
            tiles[y * grid + x].add(index);
          }
        }
      }
    }
  }

  final int grid;
  final pieces = <_Piece>[];
  final List<List<int>> tiles;

  int _tile(double unit) => (unit * grid).floor().clamp(0, grid - 1);

  /// Paths of every piece touching the tiles that cover [view], one per
  /// feature, in unit coordinates.
  Map<MapFeature, Path> pathsWithin(MapBounds view) {
    final seen = <int>{};
    final paths = {for (final feature in MapFeature.values) feature: Path()};
    for (var y = _tile(view.top); y <= _tile(view.bottom); y++) {
      for (var x = _tile(view.left); x <= _tile(view.right); x++) {
        for (final index in tiles[y * grid + x]) {
          if (!seen.add(index)) continue;
          final piece = pieces[index];
          final path = paths[piece.feature]!..moveTo(piece.points[0], piece.points[1]);
          for (var i = 2; i < piece.points.length; i += 2) {
            path.lineTo(piece.points[i], piece.points[i + 1]);
          }
        }
      }
    }
    return paths;
  }

  /// The tiles covering [view], as a key for caching.
  (int, int, int, int) tilesKey(MapBounds view) =>
      (_tile(view.left), _tile(view.top), _tile(view.right), _tile(view.bottom));
}

/// Paths are rebuilt only when the tiles on screen change, and rescaled only
/// when the zoom does; panning just moves them.
class _PathCache {
  Object? _tilesKey;
  Map<MapFeature, Path> _unit = const {};
  double? _scale;
  Map<MapFeature, Path> _scaled = const {};

  Map<MapFeature, Path> scaled(_Level level, int levelIndex, MapBounds view, double worldPx) {
    final key = (levelIndex, level.tilesKey(view));
    if (key != _tilesKey) {
      _tilesKey = key;
      _unit = level.pathsWithin(view);
      _scale = null;
    }
    if (_scale != worldPx) {
      _scale = worldPx;
      final matrix = Matrix4.diagonal3Values(worldPx, worldPx, 1).storage;
      _scaled = {
        for (final MapEntry(key: feature, value: path) in _unit.entries)
          feature: path.transform(matrix),
      };
    }
    return _scaled;
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.world,
    required this.paths,
    required this.zoom,
    required this.center,
    required this.clusters,
    required this.hovered,
    required this.marker,
    required this.colors,
  });

  final WorldMap? world;
  final _PathCache paths;
  final double zoom;
  final MapPoint center;
  final List<_Cluster> clusters;
  final int? hovered;
  final MapPoint? marker;
  final Palette colors;

  @override
  void paint(Canvas canvas, Size size) {
    final worldPx = 256 * math.pow(2, zoom).toDouble();
    final origin = Offset(
      size.width / 2 - center.x * worldPx,
      size.height / 2 - center.y * worldPx,
    );
    Offset screen(MapPoint point) => origin + Offset(point.x * worldPx, point.y * worldPx);

    final world = this.world;
    if (world != null) {
      final levelIndex = WorldMap.levelFor(zoom);
      final view = MapBounds(
        -origin.dx / worldPx,
        -origin.dy / worldPx,
        (size.width - origin.dx) / worldPx,
        (size.height - origin.dy) / worldPx,
      );
      final scaled = paths.scaled(world._levels[levelIndex], levelIndex, view, worldPx);
      final minor = Color.lerp(colors.rule, colors.faint, 0.45)!;
      final styles = {
        MapFeature.town: (minor, 0.8),
        MapFeature.road: (minor, 1.0),
        MapFeature.state: (minor, 0.8),
        MapFeature.lake: (colors.faint, 0.8),
        MapFeature.border: (colors.faint, 1.0),
        MapFeature.coast: (colors.detail, 1.1),
      };
      canvas
        ..save()
        ..translate(origin.dx, origin.dy);
      for (final MapEntry(key: feature, value: (color, width)) in styles.entries) {
        canvas.drawPath(
          scaled[feature]!,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = color
            ..strokeWidth = width
            ..strokeJoin = StrokeJoin.round,
        );
      }
      canvas.restore();
    }

    for (final (index, cluster) in clusters.indexed) {
      final at = screen(cluster.center);
      if (at.dx < -20 || at.dy < -20 || at.dx > size.width + 20 || at.dy > size.height + 20) {
        continue;
      }
      final radius = cluster.radius + (index == hovered ? 1.5 : 0);
      paintDot(canvas, at, radius, index == hovered ? colors.ink : colors.shades[3], colors.panel);
    }

    final marker = this.marker;
    if (marker != null) {
      final at = screen(marker);
      canvas
        ..drawCircle(
          at,
          8,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..color = colors.panel,
        )
        ..drawCircle(
          at,
          8,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = colors.ink,
        )
        ..drawCircle(at, 2, Paint()..color = colors.ink);
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.world != world ||
      old.zoom != zoom ||
      old.center != center ||
      old.clusters != clusters ||
      old.hovered != hovered ||
      old.marker != marker ||
      old.colors != colors;
}
