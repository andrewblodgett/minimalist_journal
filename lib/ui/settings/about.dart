/// Where things are kept, what could not be read, and whom the town names are from.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../journal.dart';
import '../shell.dart';
import '../typography.dart';

class AboutSection extends StatelessWidget {
  const AboutSection({super.key, required this.journal});

  final Journal journal;

  @override
  Widget build(BuildContext context) {
    Widget line(String label, String value) => SettingRow(
      label: label,
      child: Text(value, style: JournalType.of(context).figureSmall),
    );
    return SettingSection(
      SettingsSection.about.title,
      children: [
        line('Journal', journal.root),
        if (journal.vault != null) line('Fingerprint', journal.vault!.fingerprint),
        line('Your fonts', journal.places.userFonts),
        if (journal.unreadable.isNotEmpty) line('Could not be read', journal.unreadable.join('\n')),
        const SettingNote('Town names are from GeoNames (geonames.org), under CC BY 4.0.'),
      ],
    );
  }
}
