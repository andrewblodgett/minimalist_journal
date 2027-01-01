/// The vault: a folder of encrypted entries plus the header that describes its keys.
///
/// Layout on disk (the same layout is mirrored to the private GitHub repo):
///
///     vault.json          public key, Argon2id parameters, passphrase-wrapped seed
///     settings.json       appearance settings (plaintext, not secret)
///     forms.sealed        your tracker form, encrypted with the forms key
///     entries/<id>.json   one sealed entry per file
///     trash/              deleted entries, for a month; on this device only
///
/// [Vault] can only write: sealing needs nothing but the public key, so new
/// entries can be saved without unlocking. [UnlockedVault] holds the private
/// seed and can also read.
///
/// A file in `entries/` whose name is not the id inside it is a *conflict copy*:
/// a second version of an entry, kept when two devices changed the same entry
/// (see sync.dart) or when sync replaced the entry open in the editor.
/// [UnlockedVault.loadAll] turns each into an entry of its own.
///
/// All file operations here are synchronous, and the app runs them (and sync's
/// file writes) on its main isolate, so a check-then-write can never interleave
/// with another write. Only decryption, the slow part, runs elsewhere.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;

import 'crypto.dart' as crypto;
import 'entry.dart';
import 'files.dart';
import 'trash.dart';

const headerFile = 'vault.json';
const entriesDir = 'entries';

/// Conflict copies become entries with ids derived from their file names, so every
/// device that converts the same copy arrives at the same id.
const conflictCopyNamespace = '6f1c3a52-9d0e-4b8a-a1f7-3c5e2d9b8a40';

/// The folder is not a vault, or its header is damaged.
class VaultError implements Exception {
  const VaultError(this.message);
  final String message;
  @override
  String toString() => message;
}

class VaultHeader {
  const VaultHeader({required this.publicKey, required this.kdf, required this.wrappedSeed});

  final List<int> publicKey;
  final crypto.KdfParams kdf;
  final crypto.WrappedSeed wrappedSeed;

  List<int> toJson() => utf8.encode(
    const JsonEncoder.withIndent('  ').convert({
      'format': formatVersion,
      'public_key': crypto.b64encode(publicKey),
      'kdf': {
        'name': 'argon2id',
        'salt': crypto.b64encode(kdf.salt),
        'memory_kib': kdf.memoryKib,
        'iterations': kdf.iterations,
        'lanes': kdf.lanes,
      },
      'wrapped_seed': {
        'nonce': crypto.b64encode(wrappedSeed.nonce),
        'ciphertext': crypto.b64encode(wrappedSeed.ciphertext),
      },
    }),
  );

  static VaultHeader fromJson(List<int> data) {
    try {
      final record = jsonDecode(utf8.decode(data)) as Map<String, Object?>;
      final kdf = record['kdf']! as Map<String, Object?>;
      if (record['format'] != formatVersion || kdf['name'] != 'argon2id') {
        throw VaultError('unsupported journal format ${record['format']}');
      }
      final wrapped = record['wrapped_seed']! as Map<String, Object?>;
      return VaultHeader(
        publicKey: crypto.b64decode(record['public_key']! as String),
        kdf: crypto.KdfParams(
          salt: crypto.b64decode(kdf['salt']! as String),
          memoryKib: (kdf['memory_kib']! as num).toInt(),
          iterations: (kdf['iterations']! as num).toInt(),
          lanes: (kdf['lanes']! as num).toInt(),
        ),
        wrappedSeed: crypto.WrappedSeed(
          crypto.b64decode(wrapped['nonce']! as String),
          crypto.b64decode(wrapped['ciphertext']! as String),
        ),
      );
    } on VaultError {
      rethrow;
    } catch (_) {
      throw const VaultError('vault.json is damaged');
    }
  }

  VaultHeader withPassphrase(crypto.KdfParams newKdf, crypto.WrappedSeed newWrapped) =>
      VaultHeader(publicKey: publicKey, kdf: newKdf, wrappedSeed: newWrapped);
}

/// A short, stable name for a journal's key (the keychain account, and what a
/// paired phone shows so you can check it matches the computer).
String keyFingerprint(List<int> publicKey) => sha256.convert(publicKey).toString().substring(0, 16);

const publicKeyDigestSize = 32;

/// The whole SHA-256 of a journal's key, for pinning the key where it is too
/// long to carry (a phone's pairing code).
List<int> publicKeyDigest(List<int> publicKey) => sha256.convert(publicKey).bytes;

/// Binding the id means a sealed entry cannot be passed off as a different entry.
List<int> _associatedData(String entryId) =>
    utf8.encode('minimalist-journal/entry/v$formatVersion/$entryId');

/// The bytes of an entry file. Needs only the public key.
List<int> sealEntry(List<int> publicKey, Entry entry) {
  final sealed = crypto.seal(publicKey, entry.toJson(), _associatedData(entry.id));
  return utf8.encode(
    jsonEncode({
      'v': formatVersion,
      'id': entry.id,
      'kem_ct': crypto.b64encode(sealed.kemCiphertext),
      'nonce': crypto.b64encode(sealed.nonce),
      'ct': crypto.b64encode(sealed.ciphertext),
    }),
  );
}

Entry openEntry(crypto.PrivateKey key, List<int> data) {
  final crypto.Sealed sealed;
  final String entryId;
  try {
    final record = jsonDecode(utf8.decode(data)) as Map<String, Object?>;
    sealed = crypto.Sealed(
      crypto.b64decode(record['kem_ct']! as String),
      crypto.b64decode(record['nonce']! as String),
      crypto.b64decode(record['ct']! as String),
    );
    entryId = record['id']! as String;
  } catch (_) {
    throw const crypto.DecryptionError('entry file is damaged');
  }
  final Entry entry;
  try {
    entry = Entry.fromJson(crypto.openSealed(key, sealed, _associatedData(entryId)));
  } on crypto.DecryptionError {
    rethrow;
  } catch (_) {
    throw const crypto.DecryptionError('entry contents are damaged');
  }
  if (entry.id != entryId) {
    throw const crypto.DecryptionError('entry id does not match its envelope');
  }
  return entry;
}

class LoadResult {
  const LoadResult(this.entries, this.unreadable);

  /// Newest first.
  final List<Entry> entries;

  /// Files that failed to decrypt. They are never deleted automatically.
  final List<String> unreadable;
}

class Vault {
  Vault(this.root, this.header);

  final String root;
  VaultHeader header;

  // --- creating and opening ---

  static bool exists(String root) => File('$root/$headerFile').existsSync();

  static Future<UnlockedVault> create(
    String root,
    String passphrase, {
    crypto.KdfParams? kdf,
  }) async {
    if (exists(root)) throw VaultError('a journal already exists at $root');
    final seed = crypto.generateSeed();
    final params = kdf ?? crypto.KdfParams.fresh();
    final header = VaultHeader(
      publicKey: crypto.publicKeyFromSeed(seed),
      kdf: params,
      wrappedSeed: await crypto.wrapSeed(seed, passphrase, params),
    );
    Directory('$root/$entriesDir').createSync(recursive: true);
    writeAtomic('$root/$headerFile', header.toJson());
    return UnlockedVault(root, header, seed);
  }

  static Vault open(String root) {
    final file = File('$root/$headerFile');
    if (!file.existsSync()) throw VaultError('no journal at $root');
    return Vault(root, VaultHeader.fromJson(file.readAsBytesSync()));
  }

  // --- facts that need no secret ---

  List<int> get publicKey => header.publicKey;

  String get fingerprint => keyFingerprint(publicKey);

  String get entriesPath => '$root/$entriesDir';

  /// Every `.json` file in `entries/`, sorted by name.
  List<String> entryPaths() {
    final folder = Directory(entriesPath);
    if (!folder.existsSync()) return [];
    return folder
        .listSync()
        .whereType<File>()
        .map((file) => file.path)
        .where((path) => path.endsWith('.json'))
        .toList()
      ..sort();
  }

  String pathFor(String entryId) => '$entriesPath/$entryId.json';

  // --- writing (no unlock needed) ---

  String save(Entry entry) {
    final path = pathFor(entry.id);
    writeAtomic(path, sealEntry(publicKey, entry));
    return path;
  }

  /// The blob SHA of an entry's file as it is on disk now, or null if there is none.
  String? fileSha(String entryId) {
    final file = File(pathFor(entryId));
    return file.existsSync() ? blobSha(file.readAsBytesSync()) : null;
  }

  /// Save an entry the editor has open, and return the new file's blob SHA.
  ///
  /// [onDisk] is the SHA the editor last saw for this entry's file (null for an
  /// entry it created). If the file holds something else now, sync brought in
  /// another device's edit of the same entry. The editor cannot merge (it may not
  /// even be able to read it), so that version is kept as a conflict copy before
  /// this one is written.
  String saveEdit(Entry entry, String? onDisk) {
    final path = pathFor(entry.id);
    final data = sealEntry(publicKey, entry);
    final current = fileSha(entry.id);
    if (current != null && current != onDisk) {
      File(path).renameSync('$entriesPath/${conflictCopyName('${entry.id}.json', current)}');
    }
    writeAtomic(path, data);
    return blobSha(data);
  }

  /// Move an entry to the trash (see trash.dart).
  void delete(String entryId) {
    if (File(pathFor(entryId)).existsSync()) moveToTrash(root, '$entriesDir/$entryId.json');
  }

  /// Put an entry back from the trash. If an entry of the same id is here again,
  /// both are kept.
  void restore(File trashed) {
    final name = trashed.uri.pathSegments.last;
    final taken = File('$entriesPath/$name').existsSync();
    final free = taken ? conflictCopyName(name, blobSha(trashed.readAsBytesSync())) : name;
    Directory(entriesPath).createSync(recursive: true);
    trashed.renameSync('$entriesPath/$free');
  }

  // --- unlocking ---

  Future<UnlockedVault> unlock(String passphrase) async {
    final seed = await crypto.unwrapSeed(header.wrappedSeed, passphrase, header.kdf);
    return UnlockedVault(root, header, seed);
  }

  /// Unlock with a remembered seed, checking it really belongs to this vault.
  UnlockedVault unlockWithSeed(List<int> seed) {
    final unlocked = UnlockedVault(root, header, seed);
    if (!sameBytes(unlocked.key.publicKey, publicKey)) {
      throw const crypto.DecryptionError('the remembered key belongs to a different journal');
    }
    return unlocked;
  }
}

/// What a file looked like when it was last decrypted. `writeAtomic` always
/// renames a new file into place, which updates the change time even when the
/// size and modification time happen to match.
typedef _Stamp = ({DateTime modified, DateTime changed, int size});

_Stamp? _stampOf(String path) {
  final stat = FileStat.statSync(path);
  if (stat.type == FileSystemEntityType.notFound) return null;
  return (modified: stat.modified, changed: stat.changed, size: stat.size);
}

/// An entry file as last read: its stamp, its blob SHA, and what it decrypted to.
typedef _Known = ({_Stamp stamp, String sha, Entry entry});

/// Entries decrypted in a background isolate, or the paths that failed.
typedef _Opened = ({Map<String, Entry> entries, List<String> unreadable});

/// An entry in the trash.
typedef TrashedEntry = ({File file, Entry entry, DateTime deleted});

class UnlockedVault extends Vault {
  UnlockedVault(super.root, super.header, List<int> seed, {this.cachePath})
    : seed = List.unmodifiable(seed),
      key = crypto.PrivateKey.fromSeed(seed);

  final List<int> seed;
  final crypto.PrivateKey key;

  /// Where to keep the unlock cache on this device, or null for none.
  ///
  /// Opening one entry takes about 1.6 ms in pure Dart (ML-KEM plus X25519), so
  /// ten years of daily entries would take seconds to unlock. The cache holds
  /// every decrypted entry in one file, encrypted with a key derived from the
  /// seed (so it is exactly as private as the entries), keyed by each file's
  /// blob SHA. Unlocking then decrypts that one file plus whatever changed.
  String? cachePath;

  Map<String, _Known> _known = {};
  Map<String, Entry>? _cachedBySha;

  Entry load(String entryId) => openEntry(key, File(pathFor(entryId)).readAsBytesSync());

  /// The entry and its file's blob SHA, if the file no longer has the SHA
  /// [onDisk]. Null when it is unchanged, gone, or unreadable.
  (Entry, String)? newerVersion(String entryId, String? onDisk) {
    final file = File(pathFor(entryId));
    if (!file.existsSync()) return null;
    final data = file.readAsBytesSync();
    final sha = blobSha(data);
    if (sha == onDisk) return null;
    try {
      return (openEntry(key, data), sha);
    } on crypto.DecryptionError {
      return null;
    }
  }

  /// Decrypt every entry, newest first.
  ///
  /// A file is decrypted only if it is new or changed: files whose stamp is
  /// unchanged since the last call are reused, and so are files whose content
  /// (blob SHA) is in the unlock cache. The rest are decrypted in background
  /// isolates, one per core, so the window never freezes. Conflict copies are
  /// settled here: see [_settleConflictCopies].
  Future<LoadResult> loadAll() async {
    final cached = _cachedBySha ??= await _readCache();
    final known = <String, _Known>{};
    final toOpen = <String, ({_Stamp stamp, String sha})>{};
    for (final path in entryPaths()) {
      final stamp = _stampOf(path);
      if (stamp == null) continue; // deleted while we were listing
      final previous = _known[path];
      if (previous != null && previous.stamp == stamp) {
        known[path] = previous;
        continue;
      }
      final List<int> data;
      try {
        data = File(path).readAsBytesSync();
      } on FileSystemException {
        continue;
      }
      final sha = blobSha(data);
      final entry = cached[sha];
      if (entry != null) {
        known[path] = (stamp: stamp, sha: sha, entry: entry);
      } else {
        toOpen[path] = (stamp: stamp, sha: sha);
      }
    }
    final opened = await _openInBackground(toOpen.keys.toList());
    for (final MapEntry(key: path, value: entry) in opened.entries.entries) {
      final file = toOpen[path]!;
      known[path] = (stamp: file.stamp, sha: file.sha, entry: entry);
    }

    final entries = <Entry>[];
    final copies = <(String, Entry)>[];
    for (final MapEntry(key: path, value: file) in known.entries.toList()) {
      if (_fileStem(path) == file.entry.id) {
        entries.add(file.entry);
      } else {
        copies.add((path, file.entry));
        known.remove(path);
      }
    }
    entries.addAll(_settleConflictCopies(copies, entries, known));
    _known = known;
    // Rewrite the cache only when it no longer matches the files exactly.
    final cacheIsCurrent =
        known.length == cached.length && known.values.every((file) => cached.containsKey(file.sha));
    if (!cacheIsCurrent) await _writeCache();
    entries.sort((a, b) => b.created.compareTo(a.created));
    return LoadResult(entries, opened.unreadable);
  }

  /// The entries in the trash that can be read, latest deleted first.
  Future<List<TrashedEntry>> loadTrash() async {
    final files = {
      for (final file in trashedFiles(root))
        if (file.path.endsWith('.json')) file.path: file,
    };
    final opened = await _openInBackground(files.keys.toList());
    return [
      for (final MapEntry(key: path, value: entry) in opened.entries.entries)
        if (files[path]!.existsSync())
          (file: files[path]!, entry: entry, deleted: files[path]!.lastModifiedSync()),
    ]..sort((a, b) => b.deleted.compareTo(a.deleted));
  }

  Future<_Opened> _openInBackground(List<String> paths) async {
    if (paths.isEmpty) return (entries: <String, Entry>{}, unreadable: <String>[]);
    final workers = min(Platform.numberOfProcessors, (paths.length / 25).ceil()).clamp(1, 8);
    final batches = List.generate(
      workers,
      (i) => [for (var j = i; j < paths.length; j += workers) paths[j]],
    );
    final seed = this.seed;
    final results = await Future.wait([
      for (final batch in batches) Isolate.run(() => _openFiles(seed, batch)),
    ]);
    return (
      entries: {for (final result in results) ...result.entries},
      unreadable: [for (final result in results) ...result.unreadable],
    );
  }

  Future<Map<String, Entry>> _readCache() async {
    final path = cachePath;
    if (path == null || !File(path).existsSync()) return {};
    final seed = this.seed;
    try {
      return await Isolate.run(() => _decodeCache(seed, File(path).readAsBytesSync()));
    } catch (_) {
      return {}; // a damaged or outdated cache is simply rebuilt
    }
  }

  Future<void> _writeCache() async {
    final path = cachePath;
    if (path == null) return;
    final bySha = {for (final file in _known.values) file.sha: file.entry};
    _cachedBySha = bySha;
    final seed = this.seed;
    final data = await Isolate.run(() => _encodeCache(seed, bySha));
    writeAtomic(path, data);
  }

  /// Turn each conflict copy into an entry of its own, unless the same version is
  /// already here, and delete the copy. Returns the entries this added. Where only
  /// the later notes differ, the version here takes in the copy's, in [entries].
  ///
  /// Two devices may each settle the same copy before syncing again. Because the
  /// new id comes from the copy's file name, both produce the same id, and
  /// because a copy matching an existing version is simply dropped, the result
  /// is one entry, not two.
  List<Entry> _settleConflictCopies(
    List<(String, Entry)> copies,
    List<Entry> entries,
    Map<String, _Known> known,
  ) {
    String version(Entry e) => '${e.created.utc.microsecondsSinceEpoch}\u0000${e.body}';
    final versions = {for (final e in entries) version(e): e};
    final ids = {for (final e in entries) e.id};
    final added = <Entry>[];
    void keep(Entry entry) {
      final saved = save(entry);
      final sha = blobSha(File(saved).readAsBytesSync());
      known[saved] = (stamp: _stampOf(saved)!, sha: sha, entry: entry);
      versions[version(entry)] = entry;
    }

    for (final (path, copy) in copies) {
      final separate = copy.copyWith(id: uuid5(conflictCopyNamespace, _fileStem(path)));
      final same = versions[version(copy)];
      if (same != null) {
        final merged = same.withNotesOf(copy);
        if (merged.laterNotes.length > same.laterNotes.length) {
          keep(merged);
          final list = added.contains(same) ? added : entries;
          list[list.indexOf(same)] = merged;
        }
      } else if (ids.add(separate.id)) {
        keep(separate);
        added.add(separate);
      }
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    }
    return added;
  }

  Future<void> changePassphrase(String newPassphrase, {crypto.KdfParams? kdf}) async {
    final params = kdf ?? crypto.KdfParams.fresh();
    header = header.withPassphrase(params, await crypto.wrapSeed(seed, newPassphrase, params));
    writeAtomic('$root/$headerFile', header.toJson());
  }
}

String _fileStem(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  return name.endsWith('.json') ? name.substring(0, name.length - 5) : name;
}

/// Runs in a background isolate: derive the key once, then open each file.
_Opened _openFiles(List<int> seed, List<String> paths) {
  final key = crypto.PrivateKey.fromSeed(seed);
  final entries = <String, Entry>{};
  final unreadable = <String>[];
  for (final path in paths) {
    try {
      entries[path] = openEntry(key, File(path).readAsBytesSync());
    } on FileSystemException {
      continue; // deleted by sync while we were reading
    } on crypto.DecryptionError {
      unreadable.add(path);
    }
  }
  return (entries: entries, unreadable: unreadable);
}

final _cacheKeyInfo = utf8.encode('minimalist-journal/unlock-cache-key/v1');
final _cacheAd = utf8.encode('minimalist-journal/unlock-cache/v1');

/// Goes up when an entry gains a field: a cache written by a version of the app that
/// did not know the field would hide it.
const _cacheVersion = 2;

/// Runs in a background isolate. Layout: 12-byte nonce, then the sealed JSON.
List<int> _encodeCache(List<int> seed, Map<String, Entry> bySha) {
  final plaintext = utf8.encode(
    jsonEncode({
      'v': _cacheVersion,
      'entries': {for (final MapEntry(:key, :value) in bySha.entries) key: value.toMap()},
    }),
  );
  final nonce = crypto.randomBytes(crypto.nonceSize);
  final key = crypto.hkdfSha256(seed, _cacheKeyInfo);
  return [...nonce, ...crypto.aeadEncrypt(key, nonce, plaintext, _cacheAd)];
}

/// Runs in a background isolate.
Map<String, Entry> _decodeCache(List<int> seed, List<int> data) {
  final key = crypto.hkdfSha256(seed, _cacheKeyInfo);
  final nonce = data.sublist(0, crypto.nonceSize);
  final plaintext = crypto.aeadDecrypt(key, nonce, data.sublist(crypto.nonceSize), _cacheAd);
  final record = jsonDecode(utf8.decode(plaintext)) as Map<String, Object?>;
  if (record['v'] != _cacheVersion) return {};
  final entries = record['entries']! as Map<String, Object?>;
  return {
    for (final MapEntry(:key, :value) in entries.entries)
      key: Entry.fromMap(value! as Map<String, Object?>),
  };
}
