/// An in-memory stand-in for the parts of GitHub's REST API that sync uses,
/// served over real HTTP on 127.0.0.1 so the app's own HttpClient code runs.
///
/// It keeps real git semantics where they matter: blob SHAs are computed the way
/// git does, commits form a chain, and moving a branch to a commit that does not
/// descend from its current head is refused with 422, as GitHub does. Tarballs
/// are served the way GitHub serves them: a redirect to a separate download
/// server, whose link needs no token.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:journal/core/files.dart';
import 'package:journal/core/github.dart';

class FakeGitHub {
  FakeGitHub._(this.repo, this._api, this._downloads);

  static Future<FakeGitHub> start([String repo = 'me/journal-vault']) async {
    final fake = FakeGitHub._(
      repo,
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    fake._api.listen(fake._handleApi);
    fake._downloads.listen(fake._handleDownload);
    return fake;
  }

  final HttpServer _api;
  final HttpServer _downloads;

  final String repo;
  final token = 'test-token';
  bool private = true;

  final blobs = <String, List<int>>{};
  final trees = <String, Map<String, String>>{}; // tree sha -> {path: blob sha}
  final commits = <String, ({String tree, List<String> parents})>{};
  final refs = <String, String>{}; // branch -> commit sha

  /// Answer every API request with this status and message.
  (int, String)? answerEverything;

  /// Runs once, just before the next branch move: simulates another device's push.
  void Function()? beforeRefUpdate;

  /// Runs once, while the next blob is being fetched: simulates an autosave.
  void Function()? whileFetchingBlob;

  /// Paths whose copy in the tarball is altered.
  Set<String> tamperedInTarball = {};

  /// Store tree contents other than what was sent.
  bool alterInlineContent = false;

  final requests = <String>[];
  bool tokenSentToDownloadHost = false;

  // --- helpers for tests ---

  Uri get api => Uri.parse('http://127.0.0.1:${_api.port}');

  GitHubRemote remote({String? token}) => GitHubRemote(repo, token ?? this.token, api: api);

  Future<void> close() async {
    await _api.close(force: true);
    await _downloads.close(force: true);
  }

  Map<String, List<int>> files([String branch = 'main']) {
    final head = refs[branch];
    if (head == null) return {};
    return {
      for (final MapEntry(key: path, value: sha) in trees[commits[head]!.tree]!.entries)
        path: blobs[sha]!,
    };
  }

  /// The requests that created or changed something, which GitHub rate-limits.
  List<String> writes() => requests.where((request) => !request.startsWith('GET ')).toList();

  int commitCount([String branch = 'main']) {
    var count = 0;
    var sha = refs[branch];
    while (sha != null) {
      count++;
      final parents = commits[sha]!.parents;
      sha = parents.isEmpty ? null : parents.first;
    }
    return count;
  }

  /// Another device's commit, made behind the test's back.
  void pushDirectly(String path, List<int> data, [String branch = 'main']) {
    final head = refs[branch]!;
    final tree = {...trees[commits[head]!.tree]!, path: _storeBlob(data)};
    refs[branch] = _storeCommit(_storeTree(tree), [head]);
  }

  /// Another device's commit that deletes these files.
  void deleteDirectly(Iterable<String> paths, [String branch = 'main']) {
    final head = refs[branch]!;
    final tree = {...trees[commits[head]!.tree]!}..removeWhere((path, _) => paths.contains(path));
    refs[branch] = _storeCommit(_storeTree(tree), [head]);
  }

  // --- storage ---

  String _storeBlob(List<int> data) {
    final sha = blobSha(data);
    blobs[sha] = data;
    return sha;
  }

  String _storeTree(Map<String, String> tree) {
    final sorted = tree.entries.map((e) => [e.key, e.value]).toList()
      ..sort((a, b) => a[0].compareTo(b[0]));
    final sha = sha1.convert(utf8.encode(jsonEncode(sorted))).toString();
    trees[sha] = tree;
    return sha;
  }

  String _storeCommit(String tree, List<String> parents) {
    final sha = sha1.convert(utf8.encode('$tree$parents${commits.length}')).toString();
    commits[sha] = (tree: tree, parents: parents);
    return sha;
  }

  bool _descendsFrom(String commit, String ancestor) {
    final pending = [commit];
    while (pending.isNotEmpty) {
      final sha = pending.removeLast();
      if (sha == ancestor) return true;
      pending.addAll(commits[sha]!.parents);
    }
    return false;
  }

  List<int> _tarball(String commit) {
    final folder = '${repo.replaceAll('/', '-')}-${commit.substring(0, 7)}';
    final tree = trees[commits[commit]!.tree]!;
    final tar = BytesBuilder();
    for (final path in tree.keys.toList()..sort()) {
      var data = blobs[tree[path]!]!;
      if (tamperedInTarball.contains(path)) data = [...data, 0x20];
      tar
        ..add(_ustarHeader('$folder/$path', data.length))
        ..add(data)
        ..add(Uint8List((512 - data.length % 512) % 512));
    }
    tar.add(Uint8List(1024)); // two empty blocks end the archive
    return gzip.encode(tar.takeBytes());
  }

  // --- the API ---

  Future<void> _handleDownload(HttpRequest request) async {
    requests.add('GET download host');
    tokenSentToDownloadHost |= request.headers.value('Authorization') != null;
    final commit = request.uri.pathSegments.last;
    request.response.add(_tarball(commit));
    await request.response.close();
  }

  Future<void> _handleApi(HttpRequest request) async {
    final raw = await request.fold<BytesBuilder>(BytesBuilder(), (b, d) => b..add(d));
    final bytes = raw.takeBytes();
    final body = bytes.isEmpty ? <String, Object?>{} : jsonDecode(utf8.decode(bytes)) as Map;
    final (status, answer, location) = _answer(request, body);
    final response = request.response..statusCode = status;
    if (location != null) response.headers.set(HttpHeaders.locationHeader, location);
    if (answer != null) {
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(answer));
    }
    await response.close();
  }

  (int, Object?, String?) _answer(HttpRequest request, Map<Object?, Object?> body) {
    if (answerEverything case (final status, final message)) {
      return (status, {'message': message}, null);
    }
    if (request.headers.value('Authorization') != 'Bearer $token') {
      return (401, {'message': 'Bad credentials'}, null);
    }
    final prefix = '/repos/$repo';
    final path = request.uri.path;
    if (!path.startsWith(prefix)) return (404, {'message': 'Not Found'}, null);
    final route = path.substring(prefix.length);
    final method = request.method;
    requests.add('$method $route');

    RegExpMatch? match(String pattern) => RegExp('^$pattern\$').firstMatch(route);

    if (method == 'GET' && route.isEmpty) {
      return (
        200,
        {
          'private': private,
          'permissions': {'push': true},
        },
        null,
      );
    }

    if (match(r'/git/ref/heads/(.+)') case final m?) {
      if (commits.isEmpty) return (409, {'message': 'Git Repository is empty.'}, null);
      final head = refs[m[1]];
      if (head == null) return (404, {'message': 'Not Found'}, null);
      return (
        200,
        {
          'object': {'sha': head},
        },
        null,
      );
    }

    if (method == 'GET') {
      if (match(r'/git/commits/(\w+)') case final m?) {
        final commit = commits[m[1]]!;
        return (
          200,
          {
            'tree': {'sha': commit.tree},
            'parents': commit.parents,
          },
          null,
        );
      }
      if (match(r'/git/trees/(\w+)') case final m?) {
        final items = [
          for (final MapEntry(key: p, value: s) in trees[m[1]]!.entries)
            {'path': p, 'type': 'blob', 'sha': s, 'mode': '100644'},
        ];
        return (200, {'tree': items, 'truncated': false}, null);
      }
      if (match(r'/tarball/(\w+)') case final m?) {
        return (302, null, 'http://127.0.0.1:${_downloads.port}/$repo/legacy.tar.gz/${m[1]}');
      }
      if (match(r'/git/blobs/(\w+)') case final m?) {
        final hook = whileFetchingBlob;
        whileFetchingBlob = null;
        hook?.call();
        return (200, {'content': base64.encode(blobs[m[1]]!), 'encoding': 'base64'}, null);
      }
    }

    if (method == 'POST' && route == '/git/blobs') {
      if (commits.isEmpty) return (409, {'message': 'Git Repository is empty.'}, null);
      final sha = _storeBlob(base64.decode(body['content']! as String));
      return (201, {'sha': sha}, null);
    }

    if (method == 'POST' && route == '/git/trees') {
      final base = body['base_tree'] as String?;
      final tree = base == null ? <String, String>{} : {...trees[base]!};
      for (final item in (body['tree']! as List).cast<Map<Object?, Object?>>()) {
        final itemPath = item['path']! as String;
        if (item['content'] case final String content) {
          tree[itemPath] = _storeBlob(utf8.encode(alterInlineContent ? '$content ' : content));
        } else if (item['sha'] case final String sha) {
          tree[itemPath] = sha;
        } else {
          tree.remove(itemPath);
        }
      }
      return (201, {'sha': _storeTree(tree)}, null);
    }

    if (method == 'POST' && route == '/git/commits') {
      final parents = (body['parents']! as List).cast<String>();
      return (201, {'sha': _storeCommit(body['tree']! as String, parents)}, null);
    }

    if (method == 'POST' && route == '/git/refs') {
      refs[(body['ref']! as String).replaceFirst('refs/heads/', '')] = body['sha']! as String;
      return (201, <String, Object?>{}, null);
    }

    if (method == 'PATCH') {
      if (match(r'/git/refs/heads/(.+)') case final m?) {
        final hook = beforeRefUpdate;
        beforeRefUpdate = null;
        hook?.call();
        final branch = m[1]!;
        final sha = body['sha']! as String;
        if (!_descendsFrom(sha, refs[branch]!)) {
          return (422, {'message': 'Update is not a fast forward'}, null);
        }
        refs[branch] = sha;
        return (200, <String, Object?>{}, null);
      }
    }

    if (method == 'PUT') {
      if (match(r'/contents/(.+)') case final m?) {
        final sha = _storeBlob(base64.decode(body['content']! as String));
        final branch = body['branch'] as String? ?? 'main';
        final parent = refs[branch];
        final tree = parent == null ? <String, String>{} : {...trees[commits[parent]!.tree]!};
        tree[m[1]!] = sha;
        refs[branch] = _storeCommit(_storeTree(tree), [?parent]);
        return (
          201,
          {
            'content': {'sha': sha},
          },
          null,
        );
      }
    }

    return (404, {'message': 'no fake for $method $route'}, null);
  }
}

/// A ustar header for a regular file whose path fits in the 100-byte name field.
Uint8List _ustarHeader(String name, int size) {
  final header = Uint8List(512);
  void put(int offset, String text) => header.setAll(offset, ascii.encode(text));
  put(0, name);
  put(100, '0000644\u0000');
  put(108, '0000000\u0000');
  put(116, '0000000\u0000');
  put(124, '${size.toRadixString(8).padLeft(11, '0')}\u0000');
  put(136, '00000000000\u0000');
  put(148, '        '); // the checksum counts its own field as spaces
  header[156] = 0x30; // '0': a regular file
  put(257, 'ustar\u000000');
  final checksum = header.fold<int>(0, (sum, byte) => sum + byte);
  put(148, '${checksum.toRadixString(8).padLeft(6, '0')}\u0000 ');
  return header;
}
