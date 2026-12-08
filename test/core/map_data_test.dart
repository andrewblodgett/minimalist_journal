import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/map_data.dart';

void main() {
  test('projecting and unprojecting a place gives it back', () {
    for (final (lat, lon) in [
      (40.015, -105.2705),
      (-33.8688, 151.2093),
      (0.0, 0.0),
      (64.1, -21.9),
    ]) {
      final back = unproject(project(lat, lon));
      expect(back.lat, closeTo(lat, 1e-9));
      expect(back.lon, closeTo(lon, 1e-9));
    }
    expect(project(0, 0), (x: 0.5, y: 0.5));
    expect(project(90, 180).y, closeTo(0, 1e-9), reason: 'the poles are clamped to the map edge');
  });

  test('lines survive encoding to within the grid', () {
    final lines = [
      (MapFeature.coast, [project(40, -105), project(41, -104), project(39.5, -103)]),
      (MapFeature.road, [(x: 0.0, y: 0.0), (x: 1.0, y: 1.0)]),
      (MapFeature.lake, [(x: 0.25, y: 0.75)]), // one point is not a line, so it is left out
    ];
    final decoded = decodeMap(encodeMap(lines));
    expect(decoded.map((line) => line.feature), [MapFeature.coast, MapFeature.road]);
    for (var i = 0; i < 2; i++) {
      final points = lines[i].$2;
      expect(decoded[i].points.length, points.length * 2);
      for (var p = 0; p < points.length; p++) {
        expect(decoded[i].points[p * 2], closeTo(points[p].x, 1e-6));
        expect(decoded[i].points[p * 2 + 1], closeTo(points[p].y, 1e-6));
      }
    }
    expect(decoded[1].bounds.right, closeTo(1, 1e-6));
  });

  test('a file that is not a map is refused', () {
    expect(() => decodeMap(Uint8List.fromList([1, 2, 3, 4, 5, 6])), throwsA(isA<MapFormatError>()));
    final cut = encodeMap([
      (MapFeature.coast, [(x: 0.1, y: 0.1), (x: 0.9, y: 0.9)]),
    ]);
    expect(
      () => decodeMap(Uint8List.sublistView(cut, 0, cut.length - 2)),
      throwsA(isA<MapFormatError>()),
    );
  });

  test('simplifying keeps the corners and drops points on a straight stretch', () {
    final points = [(x: 0.0, y: 0.0), (x: 1.0, y: 0.001), (x: 2.0, y: 0.0), (x: 2.0, y: 2.0)];
    expect(simplify(points, 0.01), [points[0], points[2], points[3]]);
    expect(simplify(points, 0.0001), points);
  });

  test('the committed map files open and stay within budget', () {
    var bytes = 0;
    for (final level in ['world-0', 'world-1', 'world-2']) {
      final file = File('assets/map/$level.bin');
      bytes += file.lengthSync();
      final lines = decodeMap(file.readAsBytesSync());
      expect(lines.where((line) => line.feature == MapFeature.coast), isNotEmpty);
    }
    expect(bytes, lessThan(5000000));
  });
}
