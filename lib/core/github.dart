/// The journal's repository on GitHub: reading what it holds, and adding to it
/// one commit at a time.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'files.dart';
import 'sync_plan.dart';
import 'tar.dart';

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

const notGitHub =
    'Something other than GitHub answered. Does this network want you to sign in first?';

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

  /// The answer as a JSON object, which is how GitHub answers everything here.
  Map<String, Object?> get object {
    try {
      if (jsonDecode(utf8.decode(body)) case final Map<String, Object?> record) return record;
    } on FormatException {
      // Not JSON at all: most likely a page that got in between.
    }
    throw const SyncError(notGitHub);
  }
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
  final String _token;

  /// How long to wait for GitHub to say anything more before giving up on it.
  final Duration patience;

  /// Tells this repository and branch from any other.
  String get name => '$repo@$branch';

  late final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..userAgent = 'minimalist-journal'
    ..findProxy = HttpClient.findProxyFromEnvironment;

  void close() => _client.close(force: true);

  // --- HTTP plumbing ---

  Future<_Response> _send(String method, Uri url, {Object? json, bool authorized = true}) async {
    try {
      final request = await _client.openUrl(method, url);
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
    return '${response.object['message']}'.toLowerCase().contains('rate limit');
  } on SyncError {
    return false; // it says nothing readable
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
