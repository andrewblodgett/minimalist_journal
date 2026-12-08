import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/entry.dart';
import 'package:journal/core/geo.dart';

void main() {
  const boulder = Location(lat: 40.014986, lon: -105.270546, source: Location.home);
  const denver = Location(lat: 39.7392, lon: -104.9903, source: Location.gps);

  test('distance between two nearby cities', () {
    // Boulder to Denver is about 39 km as the crow flies.
    expect(distanceKm(boulder, denver), closeTo(38.8, 0.5));
    expect(distanceKm(boulder, boulder), 0);
  });

  group('parseCoordinates', () {
    test('reads what map apps copy', () {
      final place = parseCoordinates('40.014986, -105.270546')!;
      expect(place.lat, 40.014986);
      expect(place.lon, -105.270546);
      expect(place.source, Location.manual);
    });

    test('accepts spaces, semicolons and typographic minus signs', () {
      expect(parseCoordinates('40.0150 −105.2705')!.lon, -105.2705);
      expect(parseCoordinates(' 51.5;-0.12 ')!.lat, 51.5);
      expect(parseCoordinates('+12, 34')!.lat, 12);
    });

    test('refuses what is not a place', () {
      expect(parseCoordinates(''), isNull);
      expect(parseCoordinates('Boulder, CO'), isNull);
      expect(parseCoordinates('91, 0'), isNull);
      expect(parseCoordinates('0, 181'), isNull);
      expect(parseCoordinates('1, 2, 3'), isNull);
    });
  });

  test('labels', () {
    expect(coordinatesLabel(boulder), '40.0150, −105.2705');
    expect(sourceLabel(boulder), 'home');
    expect(
      sourceLabel(const Location(lat: 0, lon: 0, accuracyM: 9.4, source: Location.gps)),
      'GPS ±9 m',
    );
    expect(
      sourceLabel(const Location(lat: 0, lon: 0, accuracyM: 2300, source: Location.geoclue)),
      'located ±2 km',
    );
    expect(sourceLabel(const Location(lat: 0, lon: 0, source: Location.manual)), 'set by hand');
  });
}
