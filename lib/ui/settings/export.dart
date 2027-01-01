/// Getting the journal out as Markdown.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/dates.dart';
import '../../core/export.dart';
import '../format.dart';
import '../journal.dart';
import '../shell.dart';
import '../working.dart';

class ExportSection extends StatefulWidget {
  const ExportSection({super.key, required this.journal});

  final Journal journal;

  @override
  State<ExportSection> createState() => _ExportState();
}

class _ExportState extends State<ExportSection> with Working {
  late final _folder = TextEditingController(
    text: '${Platform.environment['HOME']}/journal-export-${isoDay(DateTime.now())}',
  );

  @override
  void dispose() {
    _folder.dispose();
    super.dispose();
  }

  void _export() {
    final entries = widget.journal.entries;
    final labels = {for (final field in widget.journal.form.fields) field.id: field.label};
    final folder = _folder.text.trim();
    work(() async {
      // In another isolate, so writing years of entries does not freeze the window.
      final written = await Isolate.run(
        () => exportMarkdown(entries, folder, trackerLabels: labels),
      );
      return 'Wrote ${thousands(written.length)} files to $folder.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return SettingSection(
      SettingsSection.export.title,
      children: [
        const SettingNote(
          'Every entry as a Markdown file, readable anywhere. The files are not encrypted, '
          'so keep them somewhere you trust.',
        ),
        SettingGroup(
          children: [
            BoxedField(controller: _folder, hint: 'Folder'),
            Buttons([
              Button(working ? 'Writing…' : 'Export as Markdown', onTap: working ? null : _export),
            ]),
            if (outcome case final outcome?) SettingNote(outcome, isResult: true),
          ],
        ),
      ],
    );
  }
}
