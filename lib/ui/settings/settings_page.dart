/// Settings: a list of the sections to go to, then each section. They are one to
/// a file in this folder.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../app_state.dart';
import '../content_column.dart';
import '../shell.dart';
import '../typography.dart';
import 'about.dart';
import 'deleted.dart';
import 'export.dart';
import 'home.dart';
import 'look.dart';
import 'old_entries.dart';
import 'passphrase.dart';
import 'phone.dart';
import 'reminder.dart';
import 'sync.dart';
import 'trackers.dart';
import 'writing.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.app});

  final AppState app;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _places = {for (final section in SettingsSection.values) section: GlobalKey()};

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    app.shell.addListener(_goWhereAsked);
    WidgetsBinding.instance.addPostFrameCallback((_) => _goWhereAsked());
  }

  @override
  void dispose() {
    app.shell.removeListener(_goWhereAsked);
    super.dispose();
  }

  void _goWhereAsked() {
    if (app.shell.takeSettingsSection() case final section?) _goTo(section);
  }

  void _goTo(SettingsSection section) {
    final place = _places[section]!.currentContext;
    if (place == null || !place.mounted) return;
    Scrollable.ensureVisible(place, duration: const Duration(milliseconds: 250));
  }

  /// The sections there are now: some have nothing to offer while locked.
  Map<SettingsSection, Widget> _sections() {
    final journal = app.journal;
    return {
      SettingsSection.look: JournalLookSection(app: app),
      SettingsSection.text: TextSection(app: app),
      SettingsSection.writing: WritingSection(journal: journal),
      if (app.meaning case final meaning?) SettingsSection.search: SearchSection(meaning: meaning),
      SettingsSection.trackers: TrackersSection(journal: journal),
      SettingsSection.home: HomeSection(journal: journal),
      SettingsSection.sync: SyncSection(journal: journal),
      SettingsSection.phone: PhoneSection(journal: journal),
      SettingsSection.passphrase: PassphraseSection(app: app),
      SettingsSection.reminder: ReminderSection(journal: journal),
      if (!journal.isLocked) ...{
        SettingsSection.deleted: DeletedSection(journal: journal),
        SettingsSection.oldEntries: OldEntriesSection(journal: journal),
        SettingsSection.export: ExportSection(journal: journal),
      },
      SettingsSection.about: AboutSection(journal: journal),
    };
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.journal, app.journal.sync, app.desktop]),
    builder: (context, _) {
      final sections = _sections();
      return ColumnPage(
        journal: app.journal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Settings', style: JournalType.of(context).heading),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                for (final section in sections.keys)
                  TextLink(section.title, onTap: () => _goTo(section)),
              ],
            ),
            for (final MapEntry(key: section, value: widget) in sections.entries)
              KeyedSubtree(key: _places[section], child: widget),
          ],
        ),
      );
    },
  );
}
