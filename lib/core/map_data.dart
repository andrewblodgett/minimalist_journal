/// The offline map's data: coastlines, lakes, borders and roads as lines in Web
/// Mercator, packed small. tool/build_map.dart writes it once from Natural
/// Earth (public domain); the Numbers page and Settings read it.
///
/// A map file is the bytes `JMAP`, a version byte, then for each line its
/// feature, its number of points, and the points. Each point is stored as the
/// difference from the one before on a 2^24 grid, as a zigzag varint, so a
/// simplified line costs two to four bytes a point.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// What a line on the map is, which decides how it is drawn. A town is the
/// outline of a built-up area. New features go at the end: files store each
/// line's feature as its index.
enum MapFeature { coast, lake, border, state, road, town }

/// A place on the map in Web Mercator, scaled so the world is the unit square:
/// x runs east from 180° W, y runs south from about 85° N.
typedef MapPoint = ({double x, double y});

/// Web Mercator cannot show the poles; maps stop at this latitude.
const maxLatitude = 85.05112878;

MapPoint project(double lat, double lon) {
  final clamped = lat.clamp(-maxLatitude, maxLatitude) * math.pi / 180;
  final y = (1 - math.log(math.tan(clamped) + 1 / math.cos(clamped)) / math.pi) / 2;
  return (x: (lon + 180) / 360, y: y);
}

/// The latitude and longitude of a point in the unit square.
({double lat, double lon}) unproject(MapPoint point) {
  final n = math.pi * (1 - 2 * point.y);
  final lat = math.atan((math.exp(n) - math.exp(-n)) / 2) * 180 / math.pi;
  return (lat: lat, lon: point.x * 360 - 180);
}

/// A rectangle of the unit square.
class MapBounds {
  const MapBounds(this.left, this.top, this.right, this.bottom);

  final double left, top, right, bottom;

  bool overlaps(MapBounds other) =>
      left <= other.right && other.left <= right && top <= other.bottom && other.top <= bottom;

  MapBounds union(MapBounds other) => MapBounds(
    math.min(left, other.left),
    math.min(top, other.top),
    math.max(right, other.right),
    math.max(bottom, other.bottom),
  );
}

class MapLine {
  MapLine(this.feature, this.points);

  final MapFeature feature;

  /// x0, y0, x1, y1, … in the unit square.
  final Float32List points;

  late final MapBounds bounds = () {
    var left = 1.0, top = 1.0, right = 0.0, bottom = 0.0;
    for (var i = 0; i < points.length; i += 2) {
      left = math.min(left, points[i]);
      right = math.max(right, points[i]);
      top = math.min(top, points[i + 1]);
      bottom = math.max(bottom, points[i + 1]);
    }
    return MapBounds(left, top, right, bottom);
  }();
}

const _magic = [0x4A, 0x4D, 0x41, 0x50]; // JMAP
const _version = 1;
const _grid = 1 << 24;

class MapFormatError implements Exception {
  const MapFormatError(this.message);
  final String message;
  @override
  String toString() => 'MapFormatError: $message';
}

Uint8List encodeMap(List<(MapFeature, List<MapPoint>)> lines) {
  final out = BytesBuilder(copy: false)
    ..add(_magic)
    ..addByte(_version);
  void varint(int value) {
    var v = value;
    while (v >= 0x80) {
      out.addByte((v & 0x7F) | 0x80);
      v >>= 7;
    }
    out.addByte(v);
  }

  int zigzag(int n) => n >= 0 ? n * 2 : -n * 2 - 1;
  int cell(double unit) => (unit.clamp(0, 1) * (_grid - 1)).round();
  for (final (feature, points) in lines) {
    if (points.length < 2) continue;
    out.addByte(feature.index);
    varint(points.length);
    var x = 0, y = 0;
    for (final point in points) {
      final px = cell(point.x), py = cell(point.y);
      varint(zigzag(px - x));
      varint(zigzag(py - y));
      (x, y) = (px, py);
    }
  }
  return out.toBytes();
}

List<MapLine> decodeMap(Uint8List data) {
  if (data.length < 5 || !List.generate(4, (i) => data[i] == _magic[i]).every((same) => same)) {
    throw const MapFormatError('not a map file');
  }
  if (data[4] != _version) throw MapFormatError('map version ${data[4]} is not known');
  var at = 5;
  int varint() {
    var value = 0, shift = 0;
    while (true) {
      if (at >= data.length) throw const MapFormatError('the file ends in the middle of a line');
      final byte = data[at++];
      value |= (byte & 0x7F) << shift;
      if (byte < 0x80) return value;
      shift += 7;
    }
  }

  int unzigzag(int n) => n.isEven ? n ~/ 2 : -(n + 1) ~/ 2;
  final lines = <MapLine>[];
  while (at < data.length) {
    final kind = data[at++];
    if (kind >= MapFeature.values.length) throw MapFormatError('unknown feature $kind');
    final count = varint();
    final points = Float32List(count * 2);
    var x = 0, y = 0;
    for (var i = 0; i < count; i++) {
      x += unzigzag(varint());
      y += unzigzag(varint());
      points[i * 2] = x / (_grid - 1);
      points[i * 2 + 1] = y / (_grid - 1);
    }
    lines.add(MapLine(MapFeature.values[kind], points));
  }
  return lines;
}

/// [points] with every point dropped that lies within [tolerance] of the line
/// through its neighbours that remain (Douglas–Peucker). The ends always stay.
List<MapPoint> simplify(List<MapPoint> points, double tolerance) {
  if (points.length < 3) return points;
  final keep = List.filled(points.length, false)
    ..[0] = true
    ..[points.length - 1] = true;
  final stack = [(0, points.length - 1)];
  while (stack.isNotEmpty) {
    final (first, last) = stack.removeLast();
    var farthest = -1;
    var distance = tolerance;
    for (var i = first + 1; i < last; i++) {
      final d = _distanceToSegment(points[i], points[first], points[last]);
      if (d > distance) {
        distance = d;
        farthest = i;
      }
    }
    if (farthest >= 0) {
      keep[farthest] = true;
      stack
        ..add((first, farthest))
        ..add((farthest, last));
    }
  }
  return [
    for (var i = 0; i < points.length; i++)
      if (keep[i]) points[i],
  ];
}

double _distanceToSegment(MapPoint p, MapPoint a, MapPoint b) {
  final dx = b.x - a.x, dy = b.y - a.y;
  final length2 = dx * dx + dy * dy;
  final t = length2 == 0 ? 0.0 : (((p.x - a.x) * dx + (p.y - a.y) * dy) / length2).clamp(0.0, 1.0);
  final ex = p.x - (a.x + t * dx), ey = p.y - (a.y + t * dy);
  return math.sqrt(ex * ex + ey * ey);
}
