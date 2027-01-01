/// Pairing the phone app.
library;

import 'dart:io';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/capture.dart';
import '../../core/files.dart';
import '../journal.dart';
import '../qr_view.dart';
import '../shell.dart';
import '../working.dart';

class PhoneSection extends StatefulWidget {
  const PhoneSection({super.key, required this.journal});

  final Journal journal;

  @override
  State<PhoneSection> createState() => _PhoneState();
}

class _PhoneState extends State<PhoneSection> {
  String? _note;

  /// The pairing code on screen, until it is hidden or the page is left. It
  /// holds the sync token, so it is never shown without a click.
  PairingCode? _code;

  /// The pairing for a phone, or null (with a note saying why) when this
  /// computer holds no sync token.
  Future<Pairing?> _pairing() async {
    final journal = widget.journal;
    final token = await journal.sync.token();
    if (token == null) {
      setState(() => _note = 'No sync token is stored on this computer.');
      return null;
    }
    return Pairing.forJournal(
      journal.unlocked!,
      repo: journal.config.syncRepo,
      branch: journal.config.syncBranch,
      token: token,
    );
  }

  Future<void> _showCode() async {
    final pairing = await _pairing();
    if (pairing == null || !mounted) return;
    setState(() {
      _code = PairingCode.forPairing(pairing);
      _note = null;
    });
  }

  void _hideCode() => setState(() => _code = null);

  Future<void> _writePairing() async {
    final pairing = await _pairing();
    if (pairing == null || !mounted) return;
    final path = '${Platform.environment['HOME']}/journal-pairing.json';
    writeAtomic(path, pairing.toJson(), private: true);
    setState(
      () => _note =
          'Wrote $path. Copy it to the phone and choose it in the journal app, then delete '
          'it from both: it holds your sync token. Journal fingerprint ${pairing.fingerprint}.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final journal = widget.journal;
    final ready = journal.sync.configured && !journal.isLocked;
    final code = ready ? _code : null;
    return SettingSection(
      SettingsSection.phone.title,
      children: [
        SettingNote(
          ready
              ? 'The phone app writes entries and sends them through sync. It can never read '
                    'them. Pairing gives it the sync token and your tracker questions.'
              : 'Pairing a phone needs sync set up and the journal unlocked.',
        ),
        if (code == null)
          Buttons([
            Button(
              'Show the pairing code',
              kind: ButtonKind.primary,
              onTap: ready ? _showCode : null,
            ),
            Button('Write a pairing file', onTap: ready ? _writePairing : null),
          ])
        else ...[
          QrView(code.encode()),
          SettingNote(
            'Scan this with the journal app on your phone. It holds your sync token, so hide '
            'it once the phone is paired. The phone should then show journal '
            '${journal.unlocked!.fingerprint}.',
          ),
          Buttons([Button('Hide the code', kind: ButtonKind.primary, onTap: _hideCode)]),
        ],
        if (_note != null) SettingNote(_note!, isResult: true),
      ],
    );
  }
}
