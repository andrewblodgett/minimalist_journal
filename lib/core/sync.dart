/// Syncing the journal folder with a private GitHub repository. Only ciphertext
/// leaves the device: entries and the tracker form are encrypted, and settings and
/// prompts are not secret.
///
/// How a sync works:
///
/// 1. Read the remote branch: its head commit and the git blob SHA of every file.
/// 2. Compute the same SHAs for the local files (`sha1("blob <size>\0" + bytes)`,
///    so no git binary is needed) and load the base: what both sides held after
///    the last sync.
/// 3. Decide each file with a three-way comparison ([planSync]): a side that
///    differs from the base has changed; if only one side changed, its version
///    wins; if both changed, nothing is thrown away.
/// 4. Send every remote change as ONE commit (a tree, a commit, then moving the
///    branch). Moving the branch fails if another device pushed in the meantime,
///    so a sync either lands completely or not at all; then it simply starts over.
/// 5. Write downloads locally and record the new base in `.sync_state.json`.
///
/// Being offline just means the next sync has more to do: there is no queue to lose.
///
/// File writes here are synchronous and run on the app's main isolate, like the
/// editor's saves, so a check-then-replace can never interleave with an autosave.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'files.dart';
import 'forms.dart';
import 'prompts.dart';
import 'settings.dart';
import 'vault.dart';

const stateFile = '.sync_state.json';
const syncedFiles = [headerFile, settingsFile, promptsFile, formsFile];

/// Kept on this device only, never synced.
const localConflictSuffix = '.local-conflict';
const maxAttempts = 3;

const readme =
    'This repository holds an encrypted journal written with minimalist-journal.\n'
    'Every entry is encrypted on the device that wrote it; nothing here is readable\n'
    "without the journal's passphrase.\n";

/// Files per tree request when committing. Contents go inline in the tree
/// requests: one request per file would pass GitHub's limit on writes per minute.
const treeBatchFiles = 200;

/// Above this many files to fetch, one tarball of the commit replaces a request per file.
const tarballFromFiles = 20;

const slowDown = 'GitHub asked this app to slow down. Sync will try again in a few minutes.';

/// Something to tell the person, in one sentence.
class SyncError implements Exception {
  const SyncError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// GitHub could not be reached. Nothing changed; try again later.
class Offline extends SyncError {
  const Offline() : super('GitHub cannot be reached right now.');
}

/// Another device pushed between reading the branch and moving it.
class RemoteMoved implements Exception {
  const RemoteMoved();
}

// --- what gets synced, and how files are compared -------------------------------

bool isEntryPath(String path) {
  final parts = path.split('/');
  return parts.length == 2 && parts[0] == entriesDir && parts[1].endsWith('.json');
}

bool isSyncedPath(String path) => syncedFiles.contains(path) || isEntryPath(path);

Map<String, String> localFiles(String root) {
  final files = <String, String>{};
  for (final name in syncedFiles) {
    final file = File('$root/$name');
    if (file.existsSync()) files[name] = blobSha(file.readAsBytesSync());
  }
  final entries = Directory('$root/$entriesDir');
  if (entries.existsSync()) {
    final paths = entries.listSync().whereType<File>().map((f) => f.path).toList()..sort();
    for (final path in paths.where((p) => p.endsWith('.json'))) {
      files['$entriesDir/${path.substring(path.lastIndexOf('/') + 1)}'] = blobSha(
        File(path).readAsBytesSync(),
      );
    }
  }
  return files;
}

/// Where this device's version of an entry goes when both sides changed it.
/// The vault later re-saves it as a separate entry with its own id.
String conflictPath(String path, String localSha) {
  final slash = path.lastIndexOf('/');
  return '${path.substring(0, slash)}/${conflictCopyName(path.substring(slash + 1), localSha)}';
}

// --- deciding (pure, so it can be tested exhaustively) ----------------------------

class SyncPlan {
  final upload = <String>[];
  final download = <String>[];
  final deleteRemote = <String>[];
  final deleteLocal = <String>[];

  /// Entries changed on both sides.
  final keepBoth = <String>[];

  /// Other files changed on both sides.
  final keepRemote = <String>[];
}

/// Decide every file from its SHA here (L), there (R), and at the last sync (B).
///
/// - L equals R: already in step.
/// - Only one side differs from B: that side's version (or deletion) wins.
/// - Both changed and one side deleted the file: the edit wins over the deletion.
/// - Both edited an entry: both versions are kept as separate entries.
/// - Both edited another file: GitHub's version wins, and this device's version
///   is set aside next to it with a `.local-conflict` suffix.
SyncPlan planSync(
  Map<String, String?> local,
  Map<String, String?> remote,
  Map<String, String?> base,
) {
  final plan = SyncPlan();
  final paths = {...local.keys, ...remote.keys, ...base.keys}.toList()..sort();
  for (final path in paths) {
    final mine = local[path], theirs = remote[path], before = base[path];
    if (mine == theirs) continue;
    if (mine == before) {
      (theirs == null ? plan.deleteLocal : plan.download).add(path);
    } else if (theirs == before) {
      (mine == null ? plan.deleteRemote : plan.upload).add(path);
    } else if (mine == null) {
      plan.download.add(path);
    } else if (theirs == null) {
      plan.upload.add(path);
    } else if (isEntryPath(path)) {
      plan.keepBoth.add(path);
    } else {
      plan.keepRemote.add(path);
    }
  }
  return plan;
}

// --- GitHub ---------------------------------------------------------------------

class Snapshot {
  const Snapshot(this.head, this.files);

  /// Commit SHA, or null when the branch does not exist yet.
  final String? head;

  /// Synced paths only.
  final Map<String, String> files;
}

class _Response {
  const _Response(this.status, this.body, this.headers);
  final int status;
  final List<int> body;
  final HttpHeaders headers;

  Object? get json => body.isEmpty ? null : jsonDecode(utf8.decode(body));
  Map<String, Object?> get object => json! as Map<String, Object?>;
}

/// The few GitHub REST calls sync needs. Works with a fine-grained personal access
/// token limited to the one repository, with Contents: read and write.
class GitHubRemote {
  GitHubRemote(
    this.repo,
    this._token, {
    this.branch = 'main',
    Uri? api,
    this.patience = const Duration(seconds: 60),
  }) : api = api ?? Uri.parse('https://api.github.com');

  final String repo;
  final String branch;
  final Uri api;

  /// How long GitHub may be silent, before an answer or in the middle of one,
  /// until it counts as [Offline].
  final Duration patience;
  final String _token;

  late final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..userAgent = 'minimalist-journal'
    ..findProxy = HttpClient.findProxyFromEnvironment;

  void close() => _client.close(force: true);

  // --- HTTP plumbing ---

  Future<_Response> _send(String method, Uri url, {Object? json, bool authorized = true}) async {
    try {
      final request = await _client.openUrl(method, url).timeout(patience);
      request.followRedirects = false;
      if (authorized) {
        request.headers
          ..set('Authorization', 'Bearer $_token')
          ..set('Accept', 'application/vnd.github+json')
          ..set('X-GitHub-Api-Version', '2022-11-28');
      }
      if (json != null) {
        final body = utf8.encode(jsonEncode(json));
        request.headers.contentType = ContentType.json;
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close().timeout(patience);
      final bytes = await response
          .timeout(patience)
          .fold<BytesBuilder>(BytesBuilder(copy: false), (b, d) => b..add(d));
      return _Response(response.statusCode, bytes.takeBytes(), response.headers);
    } on SocketException {
      throw const Offline();
    } on HandshakeException {
      throw const Offline();
    } on HttpException {
      throw const Offline();
    } on TimeoutException {
      throw const Offline();
    }
  }

  Future<_Response> _request(
    String method,
    String path, {
    Object? json,
    Map<String, String>? query,
  }) async {
    final url = api.replace(path: '${api.path}/repos/$repo$path', queryParameters: query);
    final response = await _send(method, url, json: json);
    if (response.status == 401) {
      throw const SyncError(
        'GitHub refused the token. It may have expired: set a new one in Settings.',
      );
    }
    if (response.status == 429 || (response.status == 403 && _isRateLimit(response))) {
      throw const SyncError(slowDown);
    }
    if (response.status == 403) {
      throw const SyncError(
        'The token cannot write to this repository (it needs Contents: write).',
      );
    }
    return response;
  }

  Future<Map<String, Object?>> _json(
    String method,
    String path, {
    Object? json,
    Map<String, String>? query,
  }) async {
    final response = await _request(method, path, json: json, query: query);
    if (response.status != 200 && response.status != 201) {
      throw SyncError('GitHub answered ${response.status} to $method $path.');
    }
    return response.object;
  }

  // --- reading ---

  /// Refuse a repository that is missing, public, or read-only.
  Future<void> checkAccess() async {
    final response = await _request('GET', '');
    if (response.status == 404) throw SyncError('$repo was not found, or the token cannot see it.');
    final info = response.object;
    if (info['private'] != true) {
      throw SyncError('$repo is public. Sync only uses private repositories.');
    }
    final permissions = info['permissions'];
    if (permissions is! Map || permissions['push'] != true) {
      throw const SyncError('The token can read this repository but not write to it.');
    }
  }

  Future<Snapshot> snapshot() async {
    var response = await _request('GET', '/git/ref/heads/$branch');
    if (response.status == 409) {
      // An empty repository: no commits at all.
      await _initialize();
      response = await _request('GET', '/git/ref/heads/$branch');
    }
    if (response.status == 404) return const Snapshot(null, {});
    if (response.status != 200) {
      throw SyncError('GitHub answered ${response.status} when reading the branch.');
    }
    final head = (response.object['object']! as Map<String, Object?>)['sha']! as String;
    final tree = await _treeOfCommit(head);
    final files = await _listTree(tree);
    files.removeWhere((path, _) => !isSyncedPath(path));
    return Snapshot(head, files);
  }

  Future<String> _treeOfCommit(String commit) async =>
      ((await _json('GET', '/git/commits/$commit'))['tree']! as Map<String, Object?>)['sha']!
          as String;

  /// Every file in a tree, path -> blob SHA.
  Future<Map<String, String>> _listTree(String tree) async {
    final record = await _json('GET', '/git/trees/$tree', query: {'recursive': '1'});
    if (record['truncated'] == true) {
      throw const SyncError('The repository is too large for GitHub to list in one request.');
    }
    return {
      for (final item in (record['tree']! as List).cast<Map<String, Object?>>())
        if (item['type'] == 'blob') item['path']! as String: item['sha']! as String,
    };
  }

  Future<List<int>> blob(String sha) async {
    final record = await _json('GET', '/git/blobs/$sha');
    final data = base64.decode((record['content']! as String).replaceAll('\n', ''));
    if (blobSha(data) != sha) {
      throw const SyncError('A file from GitHub did not match its checksum; try again.');
    }
    return data;
  }

  /// The bytes of each wanted file (path -> blob SHA) as of [commit].
  ///
  /// Many files come in one tarball of the commit; a few, or any the tarball
  /// lacked, come one request each. Every file is checked against its blob SHA.
  Future<Map<String, List<int>>> download(String commit, Map<String, String> wanted) async {
    final found = wanted.length > tarballFromFiles
        ? await _fromTarball(commit, wanted)
        : <String, List<int>>{};
    for (final MapEntry(key: path, value: sha) in wanted.entries) {
      if (!found.containsKey(path)) found[path] = await blob(sha);
    }
    return found;
  }

  /// Wanted files read from the commit's tarball, in memory (nothing is extracted
  /// to disk). GitHub answers with a redirect to its download host; the link it
  /// gives needs no token, so the token is deliberately not sent there.
  Future<Map<String, List<int>>> _fromTarball(String commit, Map<String, String> wanted) async {
    final redirect = await _request('GET', '/tarball/$commit');
    final location = redirect.headers.value(HttpHeaders.locationHeader);
    if (redirect.status < 300 || redirect.status >= 400 || location == null) return {};
    final archive = await _send('GET', api.resolve(location), authorized: false);
    if (archive.status != 200) return {}; // the caller fetches files one by one instead
    final found = <String, List<int>>{};
    for (final (name, data) in readTarGz(archive.body)) {
      // Every path starts with one folder named after the repository and commit.
      final path = name.substring(name.indexOf('/') + 1);
      final sha = wanted[path];
      if (sha != null && blobSha(data) == sha) found[path] = data;
    }
    return found;
  }

  // --- writing ---

  /// Git's data API does not work on an empty repository, so the first commit (a
  /// README saying what the repository is) goes through the contents API.
  Future<void> _initialize() => _json(
    'PUT',
    '/contents/README.md',
    json: {
      'message': 'Start the journal',
      'content': base64.encode(utf8.encode(readme)),
      'branch': branch,
    },
  );

  Future<String> createBlob(List<int> data) async =>
      (await _json(
            'POST',
            '/git/blobs',
            json: {'content': base64.encode(data), 'encoding': 'base64'},
          ))['sha']!
          as String;

  Future<Map<String, Object?>> _treeItem(String path, List<int>? data) async {
    final item = <String, Object?>{'path': path, 'mode': '100644', 'type': 'blob'};
    final text = data == null ? null : _asText(data);
    if (data == null) {
      item['sha'] = null; // deletes the path
    } else if (text != null) {
      item['content'] = text;
    } else {
      item['sha'] = await createBlob(data); // not text: its own request
    }
    return item;
  }

  /// One commit that writes each path's bytes, or deletes it (null).
  ///
  /// Contents go inline in the tree requests, [treeBatchFiles] files per request,
  /// each batch building on the tree the last one made. Before the branch moves,
  /// the finished tree is listed and checked file by file, so what is recorded as
  /// sent is exactly what GitHub holds.
  Future<String> commit(String? parent, Map<String, List<int>?> changes, String message) async {
    final paths = changes.keys.toList()..sort();
    final items = [for (final path in paths) await _treeItem(path, changes[path])];
    var tree = parent == null ? null : await _treeOfCommit(parent);
    for (var start = 0; start < items.length; start += treeBatchFiles) {
      final batch = items.sublist(start, (start + treeBatchFiles).clamp(0, items.length));
      tree =
          (await _json('POST', '/git/trees', json: {'tree': batch, 'base_tree': ?tree}))['sha']!
              as String;
    }
    final stored = await _listTree(tree!);
    for (final MapEntry(key: path, value: data) in changes.entries) {
      if (stored[path] != (data == null ? null : blobSha(data))) {
        throw SyncError('GitHub stored $path differently than it was sent.');
      }
    }

    final created =
        (await _json(
              'POST',
              '/git/commits',
              json: {
                'message': message,
                'tree': tree,
                'parents': [?parent],
              },
            ))['sha']!
            as String;
    if (parent == null) {
      await _json('POST', '/git/refs', json: {'ref': 'refs/heads/$branch', 'sha': created});
      return created;
    }
    final moved = await _request(
      'PATCH',
      '/git/refs/heads/$branch',
      json: {'sha': created, 'force': false},
    );
    if (moved.status == 422) throw const RemoteMoved();
    if (moved.status != 200) {
      throw SyncError('GitHub answered ${moved.status} when moving the branch.');
    }
    return created;
  }
}

/// A 403 can mean a missing permission or a rate limit; GitHub says which.
bool _isRateLimit(_Response response) {
  if (response.headers.value('x-ratelimit-remaining') == '0') return true;
  try {
    final body = response.json;
    return body is Map && '${body['message']}'.toLowerCase().contains('rate limit');
  } on FormatException {
    return false;
  }
}

/// The file as text, if it can travel as text and arrive as the same bytes.
String? _asText(List<int> data) {
  if (data.contains(0)) return null;
  try {
    return utf8.decode(data);
  } on FormatException {
    return null;
  }
}

/// The regular files in a gzipped tar archive: (path, bytes). Reads only what
/// GitHub's tarballs use (ustar headers, plus pax headers for long paths).
List<(String, List<int>)> readTarGz(List<int> gzipped) {
  final tar = Uint8List.fromList(gzip.decode(gzipped));
  final files = <(String, List<int>)>[];
  String field(int start, int length) {
    final end = tar.indexOf(0, start);
    return ascii.decode(tar.sublist(start, end < 0 || end > start + length ? start + length : end));
  }

  String? longName;
  var offset = 0;
  while (offset + 512 <= tar.length && tar[offset] != 0) {
    final size = int.parse(
      field(offset + 124, 12).trim().isEmpty ? '0' : field(offset + 124, 12).trim(),
      radix: 8,
    );
    final type = String.fromCharCode(tar[offset + 156]);
    final prefix = field(offset + 345, 155);
    var name = field(offset, 100);
    if (prefix.isNotEmpty) name = '$prefix/$name';
    final dataStart = offset + 512;
    final data = tar.sublist(dataStart, dataStart + size);
    if (type == 'x') {
      // A pax header: "<length> path=<name>\n" records for the next member.
      for (final record in utf8.decode(data).split('\n')) {
        final equals = record.indexOf('=');
        final space = record.indexOf(' ');
        if (space >= 0 && equals > space && record.substring(space + 1, equals) == 'path') {
          longName = record.substring(equals + 1);
        }
      }
    } else if (type == '0' || type == '\u0000') {
      files.add((longName ?? name, data));
      longName = null;
    } else if (type != 'g') {
      longName = null;
    }
    offset = dataStart + ((size + 511) ~/ 512) * 512;
  }
  return files;
}

// --- the base: what both sides held after the last sync -----------------------

class SyncState {
  const SyncState({this.commit, this.files = const {}});
  final String? commit;
  final Map<String, String> files;
}

SyncState loadState(String root) {
  try {
    final record = jsonDecode(File('$root/$stateFile').readAsStringSync()) as Map<String, Object?>;
    final files = record['files'];
    return SyncState(
      commit: record['commit'] as String?,
      files: files is Map ? files.cast<String, String>() : const {},
    );
  } on FileSystemException {
    return const SyncState();
  } on FormatException {
    return const SyncState();
  }
}

void saveState(String root, SyncState state) => writeAtomicString(
  '$root/$stateFile',
  const JsonEncoder.withIndent(' ').convert({'commit': state.commit, 'files': state.files}),
);

// --- syncing ---------------------------------------------------------------------

class SyncReport {
  int uploaded = 0;
  final downloaded = <String>[];
  int deletedHere = 0;
  int deletedThere = 0;
  int keptBoth = 0;

  /// Local copies of settings, prompts or the form, set aside.
  final setAside = <String>[];

  bool get changedEntriesHere => downloaded.any(isEntryPath) || keptBoth > 0 || deletedHere > 0;

  bool get changedOtherFilesHere => downloaded.any((path) => !isEntryPath(path));

  String summary() {
    final parts = [
      if (uploaded + deletedThere > 0) 'sent ${uploaded + deletedThere}',
      if (downloaded.length + deletedHere > 0) 'received ${downloaded.length + deletedHere}',
      if (keptBoth > 0) '$keptBoth edited on two devices, both versions kept',
    ];
    return parts.isEmpty ? 'already up to date' : parts.join(', ');
  }
}

/// Bring [root] and the remote branch into step. Retries if another device
/// pushes at the same moment.
Future<SyncReport> syncVault(String root, GitHubRemote remote, {String device = 'desktop'}) async {
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      return await _syncOnce(root, remote, device);
    } on RemoteMoved {
      continue;
    }
  }
  throw const SyncError('Another device kept syncing at the same moment; try again shortly.');
}

Future<SyncReport> _syncOnce(String root, GitHubRemote remote, String device) async {
  final snapshot = await remote.snapshot();
  final state = loadState(root);
  final local = localFiles(root);
  await _refuseADifferentJournal(root, remote, local, snapshot);

  final plan = planSync(local, snapshot.files, state.files);
  final report = SyncReport();
  List<int> read(String path) => File('$root/$path').readAsBytesSync();

  // Remote side first, as one commit. Nothing local has changed if this fails.
  final changes = <String, List<int>?>{};
  for (final path in plan.upload) {
    changes[path] = read(path);
    report.uploaded++;
  }
  for (final path in plan.deleteRemote) {
    changes[path] = null;
    report.deletedThere++;
  }
  for (final path in plan.keepBoth) {
    changes[conflictPath(path, local[path]!)] = read(path);
    report.keptBoth++;
  }
  var head = snapshot.head;
  if (changes.isNotEmpty) head = await remote.commit(head, changes, 'Sync from $device');
  final agreed = <String, String?>{
    ...snapshot.files,
    for (final MapEntry(key: path, value: data) in changes.entries)
      path: data == null ? null : blobSha(data),
  };

  // Fetch everything to write here before touching any local file.
  final fetch = [...plan.download, ...plan.keepBoth, ...plan.keepRemote];
  final incoming = fetch.isEmpty
      ? <String, List<int>>{}
      : await remote.download(snapshot.head!, {
          for (final path in fetch) path: snapshot.files[path]!,
        });

  // Then the local side, with no await from here on: an autosave cannot land
  // between checking a file and replacing it.
  for (final path in plan.keepBoth) {
    writeAtomic('$root/${conflictPath(path, local[path]!)}', read(path));
    _writeIfUnchanged(root, path, local[path], incoming[path]!);
    report.downloaded.add(path);
  }
  for (final path in plan.keepRemote) {
    writeAtomic('$root/$path$localConflictSuffix', read(path));
    report.setAside.add('$path$localConflictSuffix');
    _writeIfUnchanged(root, path, local[path], incoming[path]!);
    report.downloaded.add(path);
  }
  for (final path in plan.download) {
    if (_writeIfUnchanged(root, path, local[path], incoming[path]!)) report.downloaded.add(path);
  }
  for (final path in plan.deleteLocal) {
    final target = File('$root/$path');
    if (target.existsSync() && blobSha(target.readAsBytesSync()) == local[path]) {
      target.deleteSync();
      report.deletedHere++;
    }
  }

  saveState(
    root,
    SyncState(
      commit: head,
      files: {for (final MapEntry(:key, :value) in agreed.entries) key: ?value},
    ),
  );
  return report;
}

/// Replace a local file only if it still holds what the plan saw. If it was
/// edited since, the edit is kept and the next sync sends it.
bool _writeIfUnchanged(String root, String path, String? expected, List<int> data) {
  final target = File('$root/$path');
  final current = target.existsSync() ? blobSha(target.readAsBytesSync()) : null;
  if (current != expected) return false;
  writeAtomic(target.path, data);
  return true;
}

/// Two journals must never be mixed in one repository: compare public keys.
Future<void> _refuseADifferentJournal(
  String root,
  GitHubRemote remote,
  Map<String, String> local,
  Snapshot snapshot,
) async {
  final theirs = snapshot.files[headerFile];
  if (!local.containsKey(headerFile) || theirs == null || local[headerFile] == theirs) return;
  final mine = VaultHeader.fromJson(File('$root/$headerFile').readAsBytesSync());
  final other = VaultHeader.fromJson(await remote.blob(theirs));
  if (!sameBytes(mine.publicKey, other.publicKey)) {
    throw SyncError(
      '${remote.repo} holds a different journal. Nothing was changed on either side.',
    );
  }
}
