/// Setting up sync with GitHub, and how it is going.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/sync.dart';
import '../journal.dart';
import '../shell.dart';
import '../sync_controller.dart';
import '../working.dart';

class SyncSection extends StatefulWidget {
  const SyncSection({super.key, required this.journal});

  final Journal journal;

  @override
  State<SyncSection> createState() => _SyncSectionState();
}

class _SyncSectionState extends State<SyncSection> with Working {
  final _repo = TextEditingController();
  final _token = TextEditingController();
  final _branch = TextEditingController();

  SyncController get sync => widget.journal.sync;

  @override
  void dispose() {
    for (final controller in [_repo, _token, _branch]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _connect() {
    final repo = _repo.text.trim(), token = _token.text.trim();
    final branch = _branch.text.trim().isEmpty ? 'main' : _branch.text.trim();
    if (repo.isEmpty || token.isEmpty) {
      say('Both the repository and the token are needed.');
      return;
    }
    work(() async {
      await sync.connect(repo, token, branch: branch);
      _token.clear();
      return null;
    });
  }

  @override
  Widget build(BuildContext context) => SettingSection(
    SettingsSection.sync.title,
    children: sync.configured ? _going() : _settingUp(),
  );

  List<Widget> _going() {
    final config = widget.journal.config;
    return [
      SettingRow(
        label: config.syncRepo,
        note: 'Branch ${config.syncBranch}. ${sync.status.detail}',
        child: const SizedBox.shrink(),
      ),
      if (sync.status is SyncNeedsAnswer)
        SettingGroup(
          children: [
            const SettingNote(
              'If you deleted them on another computer, delete them here too: they go to '
              'Recently deleted for a month. If you did not, send them again, and '
              'consider whether someone else has a token for the repository.',
            ),
            Buttons([
              Button(
                'Send them again',
                kind: ButtonKind.primary,
                onTap: () => sync.syncNow(missing: MissingEntries.sendAgain),
              ),
              Button(
                'Delete them here too',
                onTap: () => sync.syncNow(missing: MissingEntries.deleteHere),
              ),
            ]),
          ],
        ),
      Buttons([
        Button('Sync now', onTap: sync.syncNow),
        Button('Stop syncing on this computer', onTap: sync.disconnect),
      ]),
    ];
  }

  List<Widget> _settingUp() => [
    const SettingNote(
      'Keep the journal in a private GitHub repository, encrypted, so your other '
      'computers and your phone share it. Make a fine-grained token with read and '
      'write access to that repository’s contents only.',
    ),
    SettingGroup(
      children: [
        BoxedField(controller: _repo, hint: 'owner/repository'),
        BoxedField(controller: _token, hint: 'GitHub token', obscure: true),
        BoxedField(controller: _branch, hint: 'Branch (main)', width: 220),
        Buttons([
          Button(
            working ? 'Connecting…' : 'Connect',
            kind: ButtonKind.primary,
            onTap: working ? null : _connect,
          ),
        ]),
        if (outcome case final outcome?) SettingNote(outcome, isResult: true),
      ],
    ),
  ];
}
