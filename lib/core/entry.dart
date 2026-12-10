/// The journal entry: what gets encrypted, stored, synced, and shown.
library;

import 'dart:convert';

import 'files.dart';
import 'moment.dart';
import 'text.dart';

const formatVersion = 2;

/// Where an entry was written. Stored inside the encrypted entry, so only you see it.
class Location {
  const Location({required this.lat, required this.lon, this.accuracyM, required this.source});

  final double lat;
  final double lon;

  /// Radius of uncertainty in metres, when the source reports one.
  final double? accuracyM;

  /// Where the coordinates came from: [gps], [geoclue], [home] or [manual].
  final String source;

  static const gps = 'gps';
  static const geoclue = 'geoclue';
  static const home = 'home';
  static const manual = 'manual';

  Map<String, Object?> toJson() => {
    'lat': lat,
    'lon': lon,
    if (accuracyM != null) 'accuracy_m': accuracyM,
    'source': source,
  };

  static Location? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final lat = json['lat'], lon = json['lon'];
    if (lat is! num || lon is! num) return null;
    final accuracy = json['accuracy_m'];
    return Location(
      lat: lat.toDouble(),
      lon: lon.toDouble(),
      accuracyM: accuracy is num ? accuracy.toDouble() : null,
      source: json['source'] is String ? json['source']! as String : manual,
    );
  }

  Location withSource(String newSource) =>
      Location(lat: lat, lon: lon, accuracyM: accuracyM, source: newSource);
}

/// How long after it is started an entry can be changed. After that it is
/// the record of its day: it opens read-only, text, trackers and place alike.
const changeableFor = Duration(hours: 24);

class Entry {
  Entry({
    required this.id,
    required this.created,
    required this.modified,
    required this.body,
    this.prompt,
    Map<String, Object?>? trackers,
    this.location,
    this.place,
  }) : trackers = Map.unmodifiable(trackers ?? const {});

  factory Entry.create({
    String body = '',
    String? prompt,
    Moment? at,
    Location? location,
    Map<String, Object?>? trackers,
  }) {
    final moment = at ?? Moment.now();
    return Entry(
      id: uuid4(),
      created: moment,
      modified: moment,
      body: body,
      prompt: prompt,
      location: location,
      trackers: trackers,
    );
  }

  final String id;
  final Moment created;
  final Moment modified;
  final String body;

  /// Whether the entry can still be changed at [now]: for [changeableFor]
  /// after it was started, wherever it was written.
  bool changeableAt(DateTime now) => now.toUtc().difference(created.utc) < changeableFor;

  /// The daily prompt shown when the entry was started.
  final String? prompt;

  /// Answers to your tracker form, keyed by field id: bool, num or String values.
  final Map<String, Object?> trackers;

  final Location? location;

  /// A place name carried over from the first version of the app, which stored
  /// an address instead of coordinates.
  final String? place;

  /// Counted once per entry: the sidebar's summary line sums this over every
  /// entry on each search keystroke.
  late final int words = wordCount(body);

  Entry copyWith({
    String? id,
    Moment? modified,
    String? body,
    Map<String, Object?>? trackers,
    Location? location,
  }) => Entry(
    id: id ?? this.id,
    created: created,
    modified: modified ?? this.modified,
    body: body ?? this.body,
    prompt: prompt,
    trackers: trackers ?? this.trackers,
    location: location ?? this.location,
    place: place,
  );

  Entry edited(String newBody, {Moment? at}) =>
      copyWith(body: newBody, modified: at ?? Moment.now());

  /// The same fields, in the same order, as the Python app wrote. The new
  /// fields are added only when present, so older readers see nothing new.
  Map<String, Object?> toMap() => {
    'id': id,
    'created': created.toIso(),
    'modified': modified.toIso(),
    'body': body,
    'prompt': prompt,
    'trackers': trackers,
    if (location != null) 'location': location!.toJson(),
    if (place != null) 'place': place,
  };

  List<int> toJson() => utf8.encode(jsonEncode(toMap()));

  static Entry fromJson(List<int> data) =>
      fromMap(jsonDecode(utf8.decode(data)) as Map<String, Object?>);

  static Entry fromMap(Map<String, Object?> record) {
    final trackers = record['trackers'];
    return Entry(
      id: record['id']! as String,
      created: Moment.parse(record['created']! as String),
      modified: Moment.parse(record['modified']! as String),
      body: record['body']! as String,
      prompt: record['prompt'] as String?,
      trackers: trackers is Map<String, Object?> ? trackers : null,
      location: Location.fromJson(record['location']),
      place: record['place'] as String?,
    );
  }
}
