/// Distances on the Earth's surface, for noticing that you have moved house.
library;

import 'dart:math' as math;

import 'entry.dart';

/// The mean radius of the Earth, in kilometres.
const earthRadiusKm = 6371.0088;

/// The great-circle distance between two places, by the haversine formula.
/// Treating the Earth as a sphere is off by under 0.5%, plenty for "you are
/// about 340 km from home".
double distanceKm(Location a, Location b) {
  double radians(double degrees) => degrees * math.pi / 180;
  final dLat = radians(b.lat - a.lat);
  final dLon = radians(b.lon - a.lon);
  final h =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(radians(a.lat)) * math.cos(radians(b.lat)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * earthRadiusKm * math.asin(math.min(1, math.sqrt(h)));
}

final _coordinates = RegExp(r'^\s*([+-]?\d+(?:\.\d+)?)\s*[,;\s]\s*([+-]?\d+(?:\.\d+)?)\s*$');

/// The place [text] names as "latitude, longitude" (`40.015, -105.2705`, the
/// form a map app copies), or null when it is not one. Typographic minus signs
/// are accepted.
Location? parseCoordinates(String text, {String source = Location.manual}) {
  final match = _coordinates.firstMatch(text.replaceAll('−', '-'));
  if (match == null) return null;
  final lat = double.parse(match[1]!), lon = double.parse(match[2]!);
  if (lat.abs() > 90 || lon.abs() > 180) return null;
  return Location(lat: lat, lon: lon, source: source);
}

/// 40.0150, −105.2705: four decimals is about ten metres.
String coordinatesLabel(Location place) {
  String degrees(double value) => value.toStringAsFixed(4).replaceFirst('-', '−');
  return '${degrees(place.lat)}, ${degrees(place.lon)}';
}

/// Where a stamp came from, in a few words: "GPS ±9 m", "located ±2 km",
/// "home", "set by hand".
String sourceLabel(Location place) {
  final accuracy = place.accuracyM;
  final within = accuracy == null
      ? ''
      : accuracy < 1000
      ? ' ±${accuracy.round()} m'
      : ' ±${(accuracy / 1000).round()} km';
  return switch (place.source) {
    Location.gps => 'GPS$within',
    Location.geoclue => 'located$within',
    Location.home => 'home',
    _ => 'set by hand',
  };
}
