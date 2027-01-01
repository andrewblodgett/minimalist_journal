/// First launch, when this computer has no journal yet: choose a passphrase
/// (bringing in the first app's entries if they are still here), or connect to
/// the journal you already keep on another computer.
library;

import 'dart:io';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../core/github.dart';
import '../core/legacy.dart';
import 'app_state.dart';
import 'typography.dart';

const minPassphraseLength = 8;

/// Why a new passphrase will not do, or null when it will.
String? passphraseProblem(String first, String second) {
  if (first.length < minPassphraseLength) {
    return 'Use at least $minPassphraseLength characters.';
  }
  if (first != second) return 'The two passphrases differ.';
  return null;
}

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key, required this.app});

  final AppState app;

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  final _passphrase = TextEditingController();
  final _again = TextEditingController();
  final _oldPassword = TextEditingController();
  final _repo = TextEditingController();
  final _token = TextEditingController();

  final _oldFolders = findLegacyFolders(Platform.environment['HOME'] ?? '');
  late final _oldEncrypted = hasEncrypted(_oldFolders);

  bool _remember = true;
  bool _importOld = true;
  bool _connecting = false;
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    for (final controller in [_passphrase, _again, _oldPassword, _repo, _token]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _start() async {
    final problem = passphraseProblem(_passphrase.text, _again.text);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    final journal = widget.app.journal;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      // Read the old entries first, so a wrong old password creates nothing.
      final importing = _importOld && _oldFolders.isNotEmpty;
      final scan = importing
          ? await scanLegacy(_oldFolders, _oldEncrypted ? _oldPassword.text : null)
          : null;
      await journal.create(_passphrase.text);
      if (_remember) await journal.setRemembered(true);
      if (scan != null) {
        importLegacy(journal.unlocked!, journal.entries, scan);
        await journal.reload();
      }
      widget.app.focusEditor();
    } on WrongOldPassword {
      _fail('That old password opens none of the encrypted entries.');
    }
  }

  Future<void> _connect() async {
    final repo = _repo.text.trim(), token = _token.text.trim();
    if (repo.isEmpty || token.isEmpty) {
      setState(() => _problem = 'Both the repository and the token are needed.');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await widget.app.journal.connectSync(repo, token);
      // The first sync downloads the journal; the page changes when it lands.
      if (mounted) setState(() => _busy = false);
    } on Offline {
      _fail('GitHub cannot be reached. Check the connection and try again.');
    } on SyncError catch (error) {
      _fail(error.message);
    }
  }

  void _fail(String problem) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Journal', style: JournalType.of(context).display),
              const SizedBox(height: 12),
              Text(
                _connecting
                    ? 'Connect to the private GitHub repository your other computer syncs '
                          'with. Your entries arrive encrypted; unlock them with the '
                          'passphrase you already use.'
                    : 'Everything you write is encrypted before it is saved. Choose a '
                          'passphrase to read it back. Nothing can recover your entries '
                          'without it, so pick one you will remember.',
                style: JournalType.of(context).lead,
              ),
              const SizedBox(height: 28),
              ...(_connecting ? _connectFields(look) : _createFields(look)),
              if (_problem != null) ...[
                const SizedBox(height: 14),
                Text(_problem!, style: look.type.small.copyWith(color: look.colors.ink)),
              ],
              const SizedBox(height: 36),
              const Hairline(),
              const SizedBox(height: 14),
              TextLink(
                _connecting
                    ? 'Start a new journal instead'
                    : 'Already keeping this journal on another computer?',
                onTap: _busy
                    ? null
                    : () => setState(() {
                        _connecting = !_connecting;
                        _problem = null;
                      }),
                style: look.type.small,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _createFields(Look look) => [
    BoxedField(controller: _passphrase, hint: 'Passphrase', obscure: true),
    const SizedBox(height: 10),
    BoxedField(
      controller: _again,
      hint: 'The same again',
      obscure: true,
      onSubmitted: (_) => _start(),
    ),
    const SizedBox(height: 16),
    Toggle(
      label: 'Remember it on this computer',
      value: _remember,
      onChanged: (on) => setState(() => _remember = on),
    ),
    if (_oldFolders.isNotEmpty) ...[
      const SizedBox(height: 24),
      const SectionTitle('Your old entries'),
      const SizedBox(height: 8),
      Text(
        'The first version of the journal left entries in ${_oldFolders.join(' and ')}. '
        'They can come along, encrypted the new way. The old files stay where they are.',
        style: look.type.small,
      ),
      const SizedBox(height: 10),
      Toggle(
        label: 'Bring them in',
        value: _importOld,
        onChanged: (on) => setState(() => _importOld = on),
      ),
      if (_importOld && _oldEncrypted) ...[
        const SizedBox(height: 10),
        BoxedField(controller: _oldPassword, hint: 'Their old password', obscure: true),
      ],
    ],
    const SizedBox(height: 24),
    Button(
      _busy ? 'Setting up…' : 'Start writing',
      kind: ButtonKind.primary,
      onTap: _busy ? null : _start,
    ),
  ];

  List<Widget> _connectFields(Look look) => [
    BoxedField(controller: _repo, hint: 'owner/repository'),
    const SizedBox(height: 10),
    BoxedField(
      controller: _token,
      hint: 'GitHub token',
      obscure: true,
      onSubmitted: (_) => _connect(),
    ),
    const SizedBox(height: 8),
    Text(
      'The token is kept in this computer\'s keyring. A fine-grained token with read and '
      'write access to that one repository\'s contents is enough.',
      style: look.type.small,
    ),
    const SizedBox(height: 20),
    Button(
      _busy ? 'Connecting…' : 'Connect',
      kind: ButtonKind.primary,
      onTap: _busy ? null : _connect,
    ),
    if (widget.app.journal.syncStatus.isNotEmpty) ...[
      const SizedBox(height: 10),
      Text(widget.app.journal.syncStatus, style: look.type.small),
    ],
  ];
}
