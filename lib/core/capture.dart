/// How the phone writes into the journal without being able to read it.
///
/// The phone holds the journal's public key, the key for the tracker form, and a
/// GitHub token, never the private key. An entry is sealed to the public key
/// every time it is saved, so the phone only ever stores ciphertext, and once an
/// entry has reached GitHub the phone deletes its copy. From then on only a
/// computer with the passphrase can read it.
///
/// Files, in the app's private storage (which only this app can read):
///
///     pairing.json    repository, branch, token, the pinned public key, the forms key
///     draft/          the entry being written, re-sealed at every autosave
///     outbox/         finished entries waiting to be sent
///     settings.json   appearance settings, copied from the journal
///     prompts.txt     your own prompts, if you have them, copied likewise
///     forms.sealed    the tracker form, copied likewise (still encrypted)
///
/// The phone downloads only those last three files; it never downloads an entry.
///
/// Pairing: Settings on the computer writes a pairing file, which you copy to the
/// phone. The public key in it is pinned: the phone never takes a key from
/// GitHub. Before each send it checks that the repository still holds the
/// journal with that key, and refuses to send otherwise, rather than add entries
/// a different journal cannot read.
///
/// Like the vault, every file operation here is synchronous on the main isolate,
/// so a send can never read a draft in the instant it is being finished.
library;

import 'dart:convert';
import 'dart:io';

import 'crypto.dart' as crypto;
import 'entry.dart';
import 'files.dart';
import 'forms.dart';
import 'prompts.dart';
import 'settings.dart';
import 'sync.dart';
import 'vault.dart';

const pairingFile = 'pairing.json';
const pairingKind = 'minimalist-journal pairing';

/// Version 2 added the forms key.
const pairingVersion = 2;

const downloadedFiles = [settingsFile, promptsFile, formsFile];
final _repoPattern = RegExp(r'^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$');

class PairingError implements Exception {
  const PairingError(this.message);
  final String message;
  @override
  String toString() => message;
}

class Pairing {
  const Pairing({
    required this.repo,
    required this.branch,
    required this.token,
    required this.publicKey,
    required this.formsKey,
  });

  /// The pairing for a phone that writes into [journal] through [repo].
  factory Pairing.forJournal(
    UnlockedVault journal, {
    required String repo,
    required String branch,
    required String token,
  }) => Pairing(
    repo: repo,
    branch: branch,
    token: token,
    publicKey: journal.publicKey,
    formsKey: formsKeyFromSeed(journal.seed),
  );

  final String repo;
  final String branch;
  final String token;
  final List<int> publicKey;
  final List<int> formsKey;

  String get fingerprint => keyFingerprint(publicKey);

  List<int> toJson() => utf8.encode(
    const JsonEncoder.withIndent('  ').convert({
      'kind': pairingKind,
      'version': pairingVersion,
      'repo': repo,
      'branch': branch,
      'token': token,
      'public_key': crypto.b64encode(publicKey),
      'forms_key': crypto.b64encode(formsKey),
    }),
  );

  static Pairing fromJson(List<int> data) {
    final Pairing pairing;
    try {
      final record = jsonDecode(utf8.decode(data));
      if (record is! Map || record['kind'] != pairingKind) {
        throw const PairingError('This is not a journal pairing file.');
      }
      if (record['version'] != pairingVersion) {
        throw const PairingError('This pairing file is from a different version of the app.');
      }
      pairing = Pairing(
        repo: record['repo'] as String,
        branch: record['branch'] as String,
        token: record['token'] as String,
        publicKey: crypto.b64decode(record['public_key'] as String),
        formsKey: crypto.b64decode(record['forms_key'] as String),
      );
    } on PairingError {
      rethrow;
    } on FormatException {
      throw const PairingError('The pairing file is damaged; make a new one.');
    } on TypeError {
      throw const PairingError('The pairing file is damaged; make a new one.');
    }
    if (!_repoPattern.hasMatch(pairing.repo) ||
        pairing.branch.isEmpty ||
        pairing.token.isEmpty ||
        pairing.publicKey.length != crypto.publicKeySize ||
        pairing.formsKey.length != 32) {
      throw const PairingError('The pairing file is incomplete; make a new one.');
    }
    return pairing;
  }
}

/// The phone's folder: its pairing, the entry being written, and the outbox.
class CaptureStore {
  CaptureStore(this.root);

  final String root;

  String get draftDir => '$root/draft';
  String get outboxDir => '$root/outbox';
  String get pairingPath => '$root/$pairingFile';

  // --- pairing ---

  bool isPaired() => File(pairingPath).existsSync();

  Pairing pairing() => Pairing.fromJson(File(pairingPath).readAsBytesSync());

  /// Check a pairing file and keep it.
  Pairing pair(List<int> data) {
    final pairing = Pairing.fromJson(data);
    writeAtomic(pairingPath, pairing.toJson());
    return pairing;
  }

  /// The tracker form copied from the journal, or an empty one if there is
  /// none yet or the copy is damaged (the next send fetches it again).
  TrackerForm form() {
    try {
      return loadForm(root, pairing().formsKey);
    } on crypto.DecryptionError {
      return const TrackerForm();
    }
  }

  // --- writing ---

  String _draftPath(String entryId) => '$draftDir/$entryId.json';

  /// Seal the entry as it stands. Called at every autosave.
  void saveDraft(Entry entry) =>
      writeAtomic(_draftPath(entry.id), sealEntry(pairing().publicKey, entry));

  /// For an entry whose text was all deleted again.
  void discardDraft(String entryId) {
    final draft = File(_draftPath(entryId));
    if (draft.existsSync()) draft.deleteSync();
  }

  /// The entry is done: move it to the outbox, from where it is sent.
  void finish(String entryId) {
    final draft = File(_draftPath(entryId));
    if (!draft.existsSync()) return;
    Directory(outboxDir).createSync(recursive: true);
    draft.renameSync('$outboxDir/$entryId.json');
  }

  /// Drafts still here at startup belong to an app that was closed mid-entry.
  /// The phone cannot reopen them (it cannot decrypt), so they become finished
  /// entries.
  int finishLeftoverDrafts() {
    final leftovers = _jsonFiles(draftDir);
    for (final draft in leftovers) {
      finish(_stem(draft));
    }
    return leftovers.length;
  }

  /// Finished entries not yet sent, sorted by file name.
  List<String> waiting() => _jsonFiles(outboxDir);
}

List<String> _jsonFiles(String folder) {
  final directory = Directory(folder);
  if (!directory.existsSync()) return [];
  return directory
      .listSync()
      .whereType<File>()
      .map((file) => file.path)
      .where((path) => path.endsWith('.json'))
      .toList()
    ..sort();
}

String _name(String path) => path.substring(path.lastIndexOf('/') + 1);

String _stem(String path) => _name(path).substring(0, _name(path).length - '.json'.length);

class SendReport {
  const SendReport(this.sent, this.downloaded);

  final int sent;

  /// Which of [downloadedFiles] changed here.
  final List<String> downloaded;

  String summary() {
    if (sent == 0) return 'nothing to send';
    return 'sent $sent ${sent == 1 ? 'entry' : 'entries'}';
  }
}

GitHubRemote pairedRemote(Pairing pairing) =>
    GitHubRemote(pairing.repo, pairing.token, branch: pairing.branch);

/// Send every finished entry in one commit, delete the phone's copies, and
/// refresh the settings, prompts and form. Retries if a computer pushes at the
/// same moment.
Future<SendReport> sendOutbox(CaptureStore store, GitHubRemote remote) async {
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      return await _sendOnce(store, remote);
    } on RemoteMoved {
      continue;
    }
  }
  throw const SyncError('Another device kept syncing at the same moment; try again shortly.');
}

Future<SendReport> _sendOnce(CaptureStore store, GitHubRemote remote) async {
  final pairing = store.pairing();
  final waiting = store.waiting();
  final snapshot = await remote.snapshot();
  await _checkItIsThePairedJournal(remote, snapshot.files, pairing);

  final changes = <String, List<int>?>{};
  for (final path in waiting) {
    final repoPath = '$entriesDir/${_name(path)}';
    // Already there means an earlier send landed but the app stopped before
    // deleting its copy. The copy holds nothing new, and the computer may have
    // edited the entry since, so the repository's version stays.
    if (!snapshot.files.containsKey(repoPath)) changes[repoPath] = File(path).readAsBytesSync();
  }
  if (changes.isNotEmpty) await remote.commit(snapshot.head, changes, 'Entries from phone');
  for (final path in waiting) {
    final sent = File(path);
    if (sent.existsSync()) sent.deleteSync();
  }

  final downloaded = <String>[];
  for (final name in downloadedFiles) {
    final sha = snapshot.files[name];
    final local = File('${store.root}/$name');
    if (sha == null || (local.existsSync() && blobSha(local.readAsBytesSync()) == sha)) continue;
    writeAtomic(local.path, await remote.blob(sha));
    downloaded.add(name);
  }
  return SendReport(changes.length, downloaded);
}

Future<void> _checkItIsThePairedJournal(
  GitHubRemote remote,
  Map<String, String> files,
  Pairing pairing,
) async {
  final sha = files[headerFile];
  if (sha == null) {
    throw SyncError(
      '${remote.repo} holds no journal yet. Turn on sync in the journal on your computer first.',
    );
  }
  final header = VaultHeader.fromJson(await remote.blob(sha));
  if (!sameBytes(header.publicKey, pairing.publicKey)) {
    throw SyncError(
      '${remote.repo} now holds a different journal than this phone was paired with. '
      'Nothing was sent; pair the phone again.',
    );
  }
}
