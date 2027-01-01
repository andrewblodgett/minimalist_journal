/// Names for places, from a list of towns kept with the app, so that naming where
/// an entry was written asks no service on the internet. A name is worked out when
/// it is shown; an entry stores only its coordinates.
///
/// The list, `assets/places.tsv.gz`, is written by tool/build_places.py.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'entry.dart';
import 'geo.dart';

/// Nearer than this to the middle of a town is in it; farther is near it.
const inTownKm = 10.0;

/// Farther than this from every town, a place has no name.
const nearTownKm = 50.0;

const _kmPerDegree = earthRadiusKm * math.pi / 180;

class Town {
  const Town(this.name, this.region, this.spot);

  final String name;

  /// The state of an American town, the country of any other.
  final String region;
  final Location spot;

  String get label => '$name, $region';
}

class PlaceNames {
  PlaceNames(Iterable<Town> towns) {
    for (final town in towns) {
      (_byCell[_cellOf(town.spot.lat, town.spot.lon)] ??= []).add(town);
    }
  }

  factory PlaceNames.parse(List<int> gzipped) {
    final lines = const LineSplitter().convert(utf8.decode(gzip.decode(gzipped)));
    return PlaceNames(lines.map(_readTown));
  }

  static Town _readTown(String line) {
    final [name, region, lat, lon] = line.split('\t');
    return Town(
      name,
      region,
      Location(lat: double.parse(lat), lon: double.parse(lon), source: Location.manual),
    );
  }

  /// The towns by the one-degree square they are in, so that finding the nearest
  /// looks at a few hundred of them rather than all.
  final _byCell = <(int, int), List<Town>>{};

  static (int, int) _cellOf(double lat, double lon) => (lat.floor(), _wrapped(lon.floor()));

  /// A whole longitude brought into -180 to 179, as 180° E is 180° W.
  static int _wrapped(int lon) => (lon + 180) % 360 - 180;

  /// "Boulder, CO", or "near Estes Park, CO" from up in the mountains. Null when
  /// no town is within [nearTownKm].
  String? nameOf(Location spot) {
    Town? nearest;
    var distance = nearTownKm;
    for (final town in _around(spot)) {
      final km = distanceKm(spot, town.spot);
      if (km <= distance) (nearest, distance) = (town, km);
    }
    if (nearest == null) return null;
    return distance <= inTownKm ? nearest.label : 'near ${nearest.label}';
  }

  /// Every town that could be within [nearTownKm] of [spot], and some beyond.
  Iterable<Town> _around(Location spot) sync* {
    const latReach = nearTownKm / _kmPerDegree;
    // A degree of longitude shrinks towards the poles.
    final shrink = math.cos(math.min(spot.lat.abs() + latReach, 89) * math.pi / 180);
    final lonReach = latReach / shrink;
    for (var lat = (spot.lat - latReach).floor(); lat <= (spot.lat + latReach).floor(); lat++) {
      for (var lon = (spot.lon - lonReach).floor(); lon <= (spot.lon + lonReach).floor(); lon++) {
        yield* _byCell[(lat, _wrapped(lon))] ?? const [];
      }
    }
  }
}
