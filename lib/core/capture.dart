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
///     pairing.json    repository, branch, token, the journal's public key, the forms key
///     draft/          the entry being written, re-sealed at every autosave
///     outbox/         finished entries waiting to be sent
///     settings.json   appearance settings, copied from the journal
///     prompts.txt     your own prompts, if you have them, copied likewise
///     forms.sealed    the tracker form, copied likewise (still encrypted)
///
/// The phone downloads only those last three files; it never downloads an entry.
///
/// Pairing: Settings on the computer shows a QR code, which the phone scans. The
/// public key is too long for a code a camera reads easily, so the code carries
/// its SHA-256 instead, and the phone fetches the key from the repository and
/// keeps it only if the digest matches (see [PairingCode]). Either way the key
/// is pinned by the computer, never taken on GitHub's word. A pairing file, which
/// holds the key itself, does the same job for a phone without a camera. Before
/// each send the phone checks that the repository still holds the journal with
/// that key, and refuses to send otherwise, rather than add entries a different
/// journal cannot read.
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
import 'github.dart';
import 'prompts.dart';
import 'settings.dart';
import 'sync.dart';
import 'vault.dart';

const pairingFile = 'pairing.json';
const pairingKind = 'minimalist-journal pairing';

/// Version 2 added the forms key.
const pairingVersion = 2;

/// What a pairing code starts with, so the phone can tell one from any other QR
/// code. Its own version, separate from the file's.
const pairingCodeScheme = 'minimalist-journal';
const pairingCodeVersion = '1';

const downloadedFiles = [settingsFile, promptsFile, formsFile];
final _repoPattern = RegExp(r'^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$');

class PairingError implements Exception {
  const PairingError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What it takes to reach the journal's repository.
abstract interface class RepoAccess {
  String get repo;
  String get branch;
  String get token;
}

class Pairing implements RepoAccess {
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

  @override
  final String repo;
  @override
  final String branch;
  @override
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
    if (!_reachable(pairing) ||
        pairing.publicKey.length != crypto.publicKeySize ||
        pairing.formsKey.length != formsKeySize) {
      throw const PairingError('The pairing file is incomplete; make a new one.');
    }
    return pairing;
  }
}

bool _reachable(RepoAccess access) =>
    _repoPattern.hasMatch(access.repo) && access.branch.isNotEmpty && access.token.isNotEmpty;

/// A pairing short enough for a QR code: everything in the pairing file except
/// the public key, which at 1216 bytes would make a code too dense to scan
/// from a screen. In its place is the key's SHA-256. The phone fetches the key
/// from vault.json in the repository and keeps it only if its digest matches,
/// so the computer still decides which key the phone seals entries to.
///
/// The code is a URI, about 300 characters:
///
///     minimalist-journal:pair?v=1&repo=…&branch=…&token=…&key=…&forms=…
///
/// with the two 32-byte values in unpadded base64url.
class PairingCode implements RepoAccess {
  const PairingCode({
    required this.repo,
    required this.branch,
    required this.token,
    required this.keyDigest,
    required this.formsKey,
  });

  factory PairingCode.forPairing(Pairing pairing) => PairingCode(
    repo: pairing.repo,
    branch: pairing.branch,
    token: pairing.token,
    keyDigest: publicKeyDigest(pairing.publicKey),
    formsKey: pairing.formsKey,
  );

  @override
  final String repo;
  @override
  final String branch;
  @override
  final String token;

  /// SHA-256 of the journal's public key.
  final List<int> keyDigest;
  final List<int> formsKey;

  String encode() => Uri(
    scheme: pairingCodeScheme,
    path: 'pair',
    queryParameters: {
      'v': pairingCodeVersion,
      'repo': repo,
      'branch': branch,
      'token': token,
      'key': _base64Url(keyDigest),
      'forms': _base64Url(formsKey),
    },
  ).toString();

  /// Read a scanned code. Throws [PairingError] for anything that is not a
  /// complete pairing code from this version of the app.
  static PairingCode parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != pairingCodeScheme || uri.path != 'pair') {
      throw const PairingError('That is not a journal pairing code.');
    }
    final fields = uri.queryParameters;
    if (fields['v'] != pairingCodeVersion) {
      throw const PairingError('That code is from a different version of the app.');
    }
    final PairingCode code;
    try {
      code = PairingCode(
        repo: fields['repo'] ?? '',
        branch: fields['branch'] ?? '',
        token: fields['token'] ?? '',
        keyDigest: _fromBase64Url(fields['key'] ?? ''),
        formsKey: _fromBase64Url(fields['forms'] ?? ''),
      );
    } on FormatException {
      throw const PairingError('That code is damaged; show it again on the computer.');
    }
    if (!_reachable(code) ||
        code.keyDigest.length != publicKeyDigestSize ||
        code.formsKey.length != formsKeySize) {
      throw const PairingError('That code is incomplete; show it again on the computer.');
    }
    return code;
  }
}

String _base64Url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

List<int> _fromBase64Url(String text) => base64Url.decode(base64Url.normalize(text));

/// Complete a scanned code into a pairing: fetch the journal's public key from
/// the repository, and keep it only if it is the key the computer showed.
Future<Pairing> pairingFromCode(PairingCode code, GitHubRemote remote) async {
  final snapshot = await remote.snapshot();
  final sha = snapshot.files[headerFile];
  if (sha == null) {
    throw PairingError(
      '${code.repo} holds no journal yet. Let the journal on your computer sync, then scan '
      'again.',
    );
  }
  final VaultHeader header;
  try {
    header = VaultHeader.fromJson(await remote.blob(sha));
  } on VaultError {
    throw PairingError('The journal in ${code.repo} could not be read.');
  }
  if (!sameBytes(publicKeyDigest(header.publicKey), code.keyDigest)) {
    throw PairingError(
      '${code.repo} holds a different journal than the computer that showed this code. '
      'Let that computer sync, then scan again.',
    );
  }
  return Pairing(
    repo: code.repo,
    branch: code.branch,
    token: code.token,
    publicKey: header.publicKey,
    formsKey: code.formsKey,
  );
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
    keep(pairing);
    return pairing;
  }

  /// Keep a pairing, replacing any earlier one.
  void keep(Pairing pairing) => writeAtomic(pairingPath, pairing.toJson());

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

GitHubRemote pairedRemote(RepoAccess access) =>
    GitHubRemote(access.repo, access.token, branch: access.branch);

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
