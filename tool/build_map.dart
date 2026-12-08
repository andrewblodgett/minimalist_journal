// Builds the offline map from Natural Earth (naturalearthdata.com, public
// domain) and writes it to assets/map/ in the format lib/core/map_data.dart
// reads. Run it once, and again only to change what the map shows; commit
// what it writes:
//
//     dart run tool/build_map.dart
//
// There are three levels of detail, each drawn over a range of zoom:
//
//     world-0.bin   1:110m   the whole world down to a continent
//     world-1.bin   1:50m    a continent down to a region, with states
//     world-2.bin   1:10m    a region down to a city, with major roads and
//                            the outlines of towns
//
// Each level's lines are simplified to what its closest zoom can show, which
// is what keeps the three files small.

import 'dart:convert';
import 'dart:io';

import 'package:journal/core/map_data.dart';

const source = 'https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson';
const downloads = 'build/natural-earth';
const output = 'assets/map';

/// The map's width in pixels at zoom z is 256 · 2^z, as in web maps.
double pixel(int zoom) => 1 / (256 * (1 << zoom));

class Level {
  const Level(this.name, this.layers, {required this.closestZoom});

  final String name;
  final List<Layer> layers;

  /// The closest zoom this level is drawn at; lines are simplified to half a
  /// pixel there.
  final int closestZoom;
}

class Layer {
  const Layer(this.file, this.feature, {this.keep, this.coarseness = 1});

  final String file;
  final MapFeature feature;

  /// Which of the file's features to use; all when null.
  final bool Function(Map<String, Object?> properties)? keep;

  /// How many times more loosely than the level's other lines this layer is
  /// simplified: a town's ragged edge needs less detail than a coastline.
  final double coarseness;
}

/// Roads big enough to find your way by: motorways and main highways.
bool majorRoad(Map<String, Object?> properties) {
  final type = properties['type'];
  final rank = properties['scalerank'];
  return (type == 'Major Highway' || type == 'Beltway') && rank is int && rank <= 7;
}

/// Built-up areas big enough to be a town you would know by name.
bool town(Map<String, Object?> properties) {
  final area = properties['area_sqkm'];
  return area is num && area >= 30;
}

const levels = [
  Level('world-0', [
    Layer('ne_110m_coastline', MapFeature.coast),
    Layer('ne_110m_lakes', MapFeature.lake),
    Layer('ne_110m_admin_0_boundary_lines_land', MapFeature.border),
  ], closestZoom: 3),
  Level('world-1', [
    Layer('ne_50m_coastline', MapFeature.coast),
    Layer('ne_50m_lakes', MapFeature.lake),
    Layer('ne_50m_admin_0_boundary_lines_land', MapFeature.border),
    Layer('ne_50m_admin_1_states_provinces_lines', MapFeature.state),
  ], closestZoom: 6),
  Level('world-2', [
    Layer('ne_10m_coastline', MapFeature.coast),
    Layer('ne_10m_lakes', MapFeature.lake),
    Layer('ne_10m_admin_0_boundary_lines_land', MapFeature.border),
    Layer('ne_10m_admin_1_states_provinces_lines', MapFeature.state),
    Layer('ne_10m_roads', MapFeature.road, keep: majorRoad),
    Layer('ne_10m_urban_areas', MapFeature.town, keep: town, coarseness: 6),
  ], closestZoom: 9),
];

Future<void> main() async {
  final client = HttpClient()..findProxy = HttpClient.findProxyFromEnvironment;
  Directory(downloads).createSync(recursive: true);
  Directory(output).createSync(recursive: true);
  try {
    for (final level in levels) {
      final lines = <(MapFeature, List<MapPoint>)>[];
      var before = 0;
      for (final layer in level.layers) {
        final geojson = await _fetch(client, layer.file);
        for (final line in _lines(geojson, layer.keep)) {
          before += line.length;
          final simple = simplify(line, pixel(level.closestZoom) / 2 * layer.coarseness);
          if (simple.length >= 2) lines.add((layer.feature, simple));
        }
      }
      final bytes = encodeMap(lines);
      File('$output/${level.name}.bin').writeAsBytesSync(bytes);
      final after = lines.fold(0, (sum, line) => sum + line.$2.length);
      stdout.writeln(
        '${level.name}: ${lines.length} lines, $before points simplified to $after, '
        '${(bytes.length / 1024).round()} KiB',
      );
    }
  } finally {
    client.close();
  }
}

/// A Natural Earth GeoJSON file, downloaded once into [downloads].
Future<Map<String, Object?>> _fetch(HttpClient client, String name) async {
  final file = File('$downloads/$name.geojson');
  if (!file.existsSync()) {
    stdout.writeln('downloading $name');
    final response = await (await client.getUrl(Uri.parse('$source/$name.geojson'))).close();
    if (response.statusCode != 200) throw HttpException('${response.statusCode} for $name');
    await response.pipe(file.openWrite());
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
}

/// Every line and ring in the file's features, projected to the unit square.
Iterable<List<MapPoint>> _lines(
  Map<String, Object?> geojson,
  bool Function(Map<String, Object?>)? keep,
) sync* {
  for (final feature in (geojson['features']! as List).cast<Map<String, Object?>>()) {
    final properties = (feature['properties'] as Map<String, Object?>?) ?? const {};
    if (keep != null && !keep(properties)) continue;
    final geometry = feature['geometry'] as Map<String, Object?>?;
    if (geometry == null) continue;
    final coordinates = geometry['coordinates']! as List<Object?>;
    List<List<Object?>> paths(Object? list) => (list! as List<Object?>).cast<List<Object?>>();
    final lines = switch (geometry['type']) {
      'LineString' => [coordinates],
      'MultiLineString' || 'Polygon' => paths(coordinates),
      'MultiPolygon' => [for (final polygon in paths(coordinates)) ...paths(polygon)],
      _ => const <List<Object?>>[],
    };
    for (final line in lines) {
      yield [
        for (final position in paths(line))
          project((position[1] as num).toDouble(), (position[0] as num).toDouble()),
      ];
    }
  }
}
