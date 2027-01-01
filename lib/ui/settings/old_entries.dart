/// Bringing in the first version's entries.
library;

import 'dart:io';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/legacy.dart';
import '../format.dart';
import '../journal.dart';
import '../shell.dart';
import '../working.dart';

class OldEntriesSection extends StatefulWidget {
  const OldEntriesSection({super.key, required this.journal});

  final Journal journal;

  @override
  State<OldEntriesSection> createState() => _OldEntriesState();
}

class _OldEntriesState extends State<OldEntriesSection> with Working {
  late final _folders = TextEditingController(
    text: findLegacyFolders(Platform.environment['HOME'] ?? '').join(', '),
  );
  final _password = TextEditingController();

  @override
  void dispose() {
    _folders.dispose();
    _password.dispose();
    super.dispose();
  }

  void _import() {
    final journal = widget.journal;
    final folders = [
      for (final folder in _folders.text.split(','))
        if (folder.trim().isNotEmpty) folder.trim(),
    ];
    if (folders.isEmpty) {
      say('Name the folder that holds the old entries.');
      return;
    }
    work(() async {
      final scan = await scanLegacy(folders, _password.text.isEmpty ? null : _password.text);
      final result = await journal.bringIn(scan);
      return [
        'Brought in ${entriesLabel(result.imported)}',
        if (result.alreadyThere > 0) '${thousands(result.alreadyThere)} were already here',
        if (scan.failed.isNotEmpty) '${thousands(scan.failed.length)} could not be read',
      ].join('; ');
    });
  }

  @override
  Widget build(BuildContext context) {
    return SettingSection(
      SettingsSection.oldEntries.title,
      children: [
        const SettingNote(
          'Bring in entries the first version saved as separate files. Ones already here '
          'are skipped, and the old files are left alone.',
        ),
        SettingGroup(
          children: [
            BoxedField(controller: _folders, hint: 'Folders, separated by commas'),
            BoxedField(
              controller: _password,
              hint: 'Their old password, if encrypted',
              obscure: true,
            ),
            Buttons([
              Button(working ? 'Reading…' : 'Bring them in', onTap: working ? null : _import),
            ]),
            if (outcome case final outcome?) SettingNote(outcome, isResult: true),
          ],
        ),
      ],
    );
  }
}
