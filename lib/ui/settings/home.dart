/// Where this computer is, and putting right entries stamped with it.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/dates.dart';
import '../../core/entry.dart';
import '../../core/geo.dart';
import '../../core/map_data.dart';
import '../../platform/location.dart';
import '../format.dart';
import '../journal.dart';
import '../map_view.dart';
import '../shell.dart';
import '../working.dart';

class HomeSection extends StatefulWidget {
  const HomeSection({super.key, required this.journal});

  final Journal journal;

  @override
  State<HomeSection> createState() => _HomeState();
}

class _HomeState extends State<HomeSection> {
  final _spot = TextEditingController();
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _movedTo = TextEditingController();
  String? _note;
  String? _moveNote;

  Journal get journal => widget.journal;

  @override
  void dispose() {
    for (final controller in [_spot, _from, _to, _movedTo]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _saveHome() {
    final spot = parseCoordinates(_spot.text);
    if (spot == null) {
      setState(() => _note = 'Write it as latitude, longitude, such as 40.0150, −105.2705.');
      return;
    }
    journal.setHome(spot);
    _spot.clear();
    setState(() => _note = null);
  }

  Future<void> _useHere() async {
    setState(() => _note = 'Asking the location service…');
    final here = await geoclueLocation();
    if (!mounted) return;
    if (here == null) {
      setState(() => _note = 'The location service has no answer. Type the coordinates instead.');
      return;
    }
    journal.setHome(Location(lat: here.lat, lon: here.lon, source: Location.manual));
    setState(() => _note = null);
  }

  void _moveStamps() {
    final today = DateTime.now();
    final from = parseDay(_from.text, today), to = parseDay(_to.text, today);
    final spot = parseCoordinates(_movedTo.text) ?? journal.config.home;
    final String note;
    if (from == null || to == null) {
      note = 'Write both days, such as 1 March 2026 or 2026-03-01.';
    } else if (spot == null) {
      note = 'Write the spot as latitude, longitude.';
    } else {
      final moved = journal.moveHomeStamped(from, to, spot);
      note = moved == 0
          ? 'No entries in those days were stamped home.'
          : 'Moved ${entriesLabel(moved)} to ${coordinatesLabel(spot)}.';
    }
    setState(() => _moveNote = note);
  }

  @override
  Widget build(BuildContext context) {
    final home = journal.config.home;
    return SettingSection(
      SettingsSection.home.title,
      children: [
        const SettingNote(
          'Entries are stamped with where you write them. When this computer cannot tell, '
          'they get this spot instead. It stays on this computer and is never synced. '
          'Changing it never changes entries already written.',
        ),
        SettingRow(
          label: home == null ? 'Not set' : coordinatesLabel(home),
          child: home == null
              ? const SizedBox.shrink()
              : TextLink('Forget', onTap: () => journal.setHome(null)),
        ),
        SettingGroup(
          children: [
            Row(
              children: [
                Expanded(
                  child: BoxedField(
                    controller: _spot,
                    hint: 'latitude, longitude',
                    onSubmitted: (_) => _saveHome(),
                  ),
                ),
                const SizedBox(width: 8),
                Button('Set home', onTap: _saveHome),
                const SizedBox(width: 8),
                Button('Use where I am', onTap: _useHere),
              ],
            ),
            if (_note != null) SettingNote(_note!, isResult: true),
          ],
        ),
        SettingGroup(
          children: [
            MapView(
              height: 300,
              marker: home == null ? null : project(home.lat, home.lon),
              onPick: (spot) {
                journal.setHome(Location(lat: spot.lat, lon: spot.lon, source: Location.manual));
                setState(() => _note = null);
              },
            ),
            const SettingNote('Or click the map to put home there.'),
          ],
        ),
        if (!journal.isLocked)
          SettingRow(
            label: 'Move home-stamped entries',
            note:
                'If you moved and home was not updated for a while, give those days the '
                'right spot. Only entries stamped home change.',
            below: true,
            child: SettingGroup(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: BoxedField(controller: _from, hint: 'From, such as 1 March'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: BoxedField(controller: _to, hint: 'To, such as 31 March'),
                    ),
                  ],
                ),
                BoxedField(
                  controller: _movedTo,
                  hint: home == null
                      ? 'The right spot: latitude, longitude'
                      : 'The right spot (blank for the current home)',
                ),
                Buttons([Button('Move them', onTap: _moveStamps)]),
                if (_moveNote != null) SettingNote(_moveNote!, isResult: true),
              ],
            ),
          ),
      ],
    );
  }
}
