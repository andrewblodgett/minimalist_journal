import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/place_names.dart';

Location _at(double lat, double lon) => Location(lat: lat, lon: lon, source: Location.gps);

void main() {
  final bundled = PlaceNames.parse(File('assets/places.tsv.gz').readAsBytesSync());

  test('a place is named after the nearest town', () {
    expect(bundled.nameOf(_at(40.0076, -105.2659)), 'Boulder, CO');
    expect(bundled.nameOf(_at(39.961, -105.51)), 'Nederland, CO');
    expect(bundled.nameOf(_at(48.1374, 11.5755)), endsWith('Germany'));
  });

  test('away from a town it is near one, and far from all it has no name', () {
    expect(bundled.nameOf(_at(40.255, -105.615)), 'near Estes Park, CO');
    expect(bundled.nameOf(_at(35, -40)), isNull, reason: 'the middle of the Atlantic');
    expect(bundled.nameOf(_at(90, 0)), isNull);
  });

  test('towns are found across the date line and the edge of a degree', () {
    final names = PlaceNames.parse(
      gzip.encode(utf8.encode('East\tHere\t0.000\t179.990\nSouth\tHere\t9.990\t20.500')),
    );
    expect(names.nameOf(_at(0, -179.99)), 'East, Here');
    expect(names.nameOf(_at(10.01, 20.5)), 'South, Here');
  });
}
