/// The trash: entries deleted in the last month, here or on another device.
library;

import 'dart:async';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/entry.dart';
import '../../core/search.dart';
import '../../core/trash.dart';
import '../../core/vault.dart';
import '../format.dart';
import '../journal.dart';
import '../shell.dart';
import '../working.dart';

/// How many are listed; the rest can still be put back all together.
const _listed = 20;

class DeletedSection extends StatefulWidget {
  const DeletedSection({super.key, required this.journal});

  final Journal journal;

  @override
  State<DeletedSection> createState() => _DeletedSectionState();
}

class _DeletedSectionState extends State<DeletedSection> with Working {
  List<TrashedEntry> _trashed = const [];

  /// The journal's entries when the trash was last read. A deletion or a sync
  /// makes a new list, which is when there may be something new in the trash.
  List<Entry>? _readFor;

  Journal get journal => widget.journal;

  @override
  void initState() {
    super.initState();
    journal.addListener(_onJournal);
    _onJournal();
  }

  @override
  void dispose() {
    journal.removeListener(_onJournal);
    super.dispose();
  }

  void _onJournal() {
    if (!identical(_readFor, journal.entries)) unawaited(_read());
  }

  Future<void> _read() async {
    _readFor = journal.entries;
    final trashed = await journal.loadTrash();
    if (mounted) setState(() => _trashed = trashed);
  }

  Future<void> _putBack(List<TrashedEntry> chosen) => work(() async {
    await journal.restore(chosen);
    await _read();
    return 'Put back ${entriesLabel(chosen.length)}.';
  });

  Future<void> _deleteForever(TrashedEntry trashed) async {
    journal.deleteForever(trashed);
    await _read();
  }

  @override
  Widget build(BuildContext context) => SettingSection(
    SettingsSection.deleted.title,
    children: [
      SettingNote(
        'A deleted entry stays here, encrypted, for ${keptInTrash.inDays} days. '
        '${_trashed.isEmpty ? 'There are none now.' : ''}',
      ),
      for (final trashed in _trashed.take(_listed))
        SettingRow(
          label: entryDate(trashed.entry),
          note: snippet(trashed.entry.body, query: '', limit: 90).$1,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              ConfirmLink(
                'Delete for good',
                confirm: 'Click again to delete',
                onConfirmed: () => _deleteForever(trashed),
              ),
              Button('Put back', onTap: working ? null : () => _putBack([trashed])),
            ],
          ),
        ),
      if (_trashed.length > 1)
        Buttons([
          Button(
            'Put all ${thousands(_trashed.length)} back',
            onTap: working ? null : () => _putBack(_trashed),
          ),
        ]),
      if (outcome case final outcome?) SettingNote(outcome, isResult: true),
    ],
  );
}
