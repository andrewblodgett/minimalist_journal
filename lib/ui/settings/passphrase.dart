/// The passphrase, remembering it, and locking.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../app_state.dart';
import '../journal.dart';
import '../shell.dart';
import '../welcome_page.dart' show passphraseProblem;
import '../working.dart';

class PassphraseSection extends StatefulWidget {
  const PassphraseSection({super.key, required this.app});

  final AppState app;

  @override
  State<PassphraseSection> createState() => _PassphraseState();
}

class _PassphraseState extends State<PassphraseSection> with Working {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _again = TextEditingController();
  bool? _remembered;
  String? _keyringProblem;

  Journal get journal => widget.app.journal;

  @override
  void initState() {
    super.initState();
    _readRemembered();
  }

  Future<void> _readRemembered() async {
    final remembered = await journal.remembersKey;
    if (mounted) setState(() => _remembered = remembered);
  }

  @override
  void dispose() {
    for (final controller in [_current, _new, _again]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _setRemembered(bool remember) async {
    final done = await journal.setRemembered(remember);
    if (!done && mounted) {
      setState(
        () => _keyringProblem =
            'No keyring answered (such as GNOME Keyring or KWallet), so the passphrase '
            'cannot be remembered here.',
      );
    }
    await _readRemembered();
  }

  void _change() {
    final problem = passphraseProblem(_new.text, _again.text);
    if (problem != null) {
      say(problem);
      return;
    }
    work(() async {
      await journal.changePassphrase(current: _current.text, changed: _new.text);
      for (final controller in [_current, _new, _again]) {
        controller.clear();
      }
      return 'Changed. Your other computers pick it up at their next sync.';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (journal.isLocked) {
      return SettingSection(
        SettingsSection.passphrase.title,
        children: const [SettingNote('Unlock the journal to change these.')],
      );
    }
    return SettingSection(
      SettingsSection.passphrase.title,
      children: [
        SettingRow(
          label: 'Remember it on this computer',
          note: 'Kept in the system keyring, so the journal opens unlocked.',
          child: Toggle(
            value: _remembered ?? false,
            onChanged: _remembered == null ? null : _setRemembered,
          ),
        ),
        if (_keyringProblem != null) SettingNote(_keyringProblem!, isResult: true),
        SettingRow(
          label: 'Change the passphrase',
          note:
              'Entries stay as they are; only the key that opens them is wrapped anew. The '
              'old wrapping stays in the repository’s history on GitHub, so if someone knows the '
              'old passphrase and can read the repository, start a new one as well.',
          below: true,
          child: SettingGroup(
            children: [
              BoxedField(controller: _current, hint: 'The passphrase now', obscure: true),
              BoxedField(controller: _new, hint: 'New passphrase', obscure: true),
              BoxedField(
                controller: _again,
                hint: 'The same again',
                obscure: true,
                onSubmitted: (_) => _change(),
              ),
              Buttons([Button(working ? 'Changing…' : 'Change', onTap: working ? null : _change)]),
              if (outcome case final outcome?) SettingNote(outcome, isResult: true),
            ],
          ),
        ),
        DropdownRow<Duration?>(
          label: 'Lock when unused',
          note:
              'After nothing has been typed or clicked in the journal for this long. Set for this '
              'computer only.',
          options: const [
            (null, 'Never'),
            (Duration(minutes: 5), 'After 5 minutes'),
            (Duration(minutes: 15), 'After 15 minutes'),
            (Duration(hours: 1), 'After an hour'),
          ],
          chosen: journal.config.lockWhenIdle,
          onChoose: (idle) => journal.changeConfig(journal.config.lockingWhenIdle(idle)),
        ),
        ToggleRow(
          label: 'Lock when the computer sleeps',
          note: 'Set for this computer only.',
          value: journal.config.lockOnSleep,
          onChanged: (on) => journal.changeConfig(journal.config.copyWith(lockOnSleep: on)),
        ),
        if (_remembered ?? false)
          const SettingNote(
            'Locking asks for the passphrase again, but this computer remembers it: closing the '
            'journal and opening it unlocks it.',
          ),
        SettingRow(
          label: 'Lock now',
          note: 'Hides your entries until the passphrase is entered again. Writing still works.',
          child: Button('Lock', onTap: widget.app.lock),
        ),
      ],
    );
  }
}
