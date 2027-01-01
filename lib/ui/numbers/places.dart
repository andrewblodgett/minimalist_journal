/// Where you wrote, on a map.
library;

import 'package:flutter/widgets.dart';

import '../../core/entry.dart';
import '../../core/map_data.dart';
import '../app_state.dart';
import '../format.dart';
import '../map_view.dart';
import '../shell.dart';
import 'parts.dart';

class PlacesSection extends StatefulWidget {
  const PlacesSection({super.key, required this.app});

  final AppState app;

  @override
  State<PlacesSection> createState() => _PlacesSectionState();
}

class _PlacesSectionState extends State<PlacesSection> {
  List<Entry>? _madeFrom;
  List<MapDot> _dots = const [];

  /// The same list of dots while the entries stay the same, so the map keeps
  /// its merged dots.
  List<MapDot> _dotsFor(List<Entry> entries) {
    if (!identical(entries, _madeFrom)) {
      _madeFrom = entries;
      _dots = [
        for (final entry in entries)
          if (entry.location case final spot?)
            MapDot(entry.id, project(spot.lat, spot.lon), entry.created),
      ];
    }
    return _dots;
  }

  void _open(List<MapDot> dots) {
    final middle = unproject((
      x: dots.map((dot) => dot.point.x).reduce((a, b) => a + b) / dots.length,
      y: dots.map((dot) => dot.point.y).reduce((a, b) => a + b) / dots.length,
    ));
    final place = widget.app.placeNamer.label(
      Location(lat: middle.lat, lon: middle.lon, source: Location.manual),
    );
    final near = place.startsWith('near ') ? place : 'near $place';
    widget.app.showPlace(
      PlaceFilter('${entriesLabel(dots.length)} $near', {for (final dot in dots) dot.id}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.app.journal.entries;
    final dots = _dotsFor(entries);
    final namedOnly = entries.where((e) => e.location == null && e.place != null).length;
    final notes = [
      if (dots.isEmpty)
        'No entries carry coordinates yet. New ones are stamped with where you write them.'
      else
        '${entriesLabel(dots.length)} with coordinates. Scroll to zoom, drag to move, and '
            'click a dot to list its entries.',
      if (namedOnly > 0)
        '${entriesLabel(namedOnly)} from the first version of the journal '
            '${namedOnly == 1 ? 'has' : 'have'} only a place name, so '
            '${namedOnly == 1 ? 'it is' : 'they are'} not on the map.',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Without a place to show, an empty world would only be in the way.
        if (dots.isNotEmpty) ...[MapView(dots: dots, onOpen: _open), const SizedBox(height: 12)],
        NumbersNote(notes.join(' ')),
      ],
    );
  }
}
