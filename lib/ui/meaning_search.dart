/// Search by meaning while the journal is unlocked (lib/core/meaning.dart
/// explains the idea).
///
/// The model runs in one background isolate, the worker, started when there
/// is something to embed and stopped after [idleFor] without work, which gives
/// back the 130 MB its weights take. On unlock the sealed cache is read, then
/// entries that are new or changed since are embedded one at a time, the
/// cache saved every [saveEvery] entries and at the end. A query is sent to
/// the worker between two entries, so it waits for one entry at most.
///
/// Locking the journal, or turning the setting off, stops the worker and
/// drops every vector from memory.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../core/entry.dart';
import '../core/files.dart';
import '../core/meaning.dart';
import 'journal.dart';

/// What the model does, wherever it runs: the worker isolate in the app, a
/// stand-in in tests.
abstract interface class Embedding {
  Future<EntryVectors> text(String text);
  Future<Float32List> query(String query);
  void close();
}

class MeaningSearch extends ChangeNotifier {
  MeaningSearch(this.journal, {required this.modelFolder, this.startWorker = EmbedWorker.start}) {
    journal.addListener(_onJournalChanged);
    _onJournalChanged();
  }

  /// data/search-model in the app's bundle, where CMake installs the model.
  static String bundledFolder() =>
      '${File(Platform.resolvedExecutable).parent.path}/data/search-model';

  static const idleFor = Duration(minutes: 2);
  static const saveEvery = 20;

  /// How long entries must stay unchanged before changed ones are embedded,
  /// so an entry being written is not embedded at every pause.
  static const reindexAfter = Duration(seconds: 30);

  /// How many entries a search lists, and which are worth listing at all
  /// (see [MeaningIndex.rank]). gte-small scores unrelated journal entries
  /// around 0.77, so the floor is just above that. On 24 labelled queries the
  /// two rules kept 90% of the right entries and 6% of the wrong ones, and
  /// listed nothing for "hello" or "asdfgh".
  static const listed = 8;
  static const floor = 0.78;
  static const margin = 0.03;

  /// The floor for entries related to another (see [relatedTo]). Two
  /// journal entries score higher against each other than a query does
  /// against an entry: on the 30 labelled entries the median pair scored
  /// 0.79 to 0.82. Over that median the same margin works, listing 0 to 3
  /// entries for each, mostly the ones a reader would pick (for the
  /// interview: the deadline, insomnia and thesis). The floor matters only
  /// below [MeaningIndex.rank]'s ten entries, where the median is not trusted.
  static const relatedFloor = 0.82;

  final Journal journal;
  final String modelFolder;
  final Future<Embedding> Function(String folder) startWorker;

  /// The model's name, or null when this build has no model.
  late final String? _model = modelName(modelFolder);

  bool get installed => _model != null;
  bool get enabled => installed && journal.settings.searchByMeaning;

  /// Whether the cache has been read, so [search] can answer.
  bool get ready => _index != null;

  /// Null while locked, off, or before the cache is read.
  MeaningIndex? _index;

  /// Raised whenever the journal locks or the setting turns off, so work begun
  /// before is dropped when it finishes.
  int _generation = 0;

  Embedding? _worker;
  Future<Embedding>? _starting;
  Timer? _idle;
  Timer? _reindex;
  List<Entry>? _entriesSeen;
  bool _wasEnabled = false;
  bool _indexing = false;
  bool _indexAgain = false;
  bool _disposed = false;

  /// Entries embedded in this pass, and how many it has to do.
  int get done => _done;
  int _done = 0;
  int get toDo => _toDo;
  int _toDo = 0;

  bool get indexing => _toDo > 0;

  /// Why the model could not be used, if it could not.
  String? _failure;

  /// A few words for Settings about where things stand.
  String get status {
    if (!installed) return 'This build has no search model.';
    if (!enabled) return 'Off.';
    if (_failure case final failure?) return failure;
    if (journal.isLocked) return 'Ready when the journal is unlocked.';
    final index = _index;
    if (index == null) return 'Opening…';
    if (indexing) return 'Reading entries: $_done of $_toDo.';
    return 'Ready: ${index.entries.length} entries read.';
  }

  /// The entries closest in meaning to [query], closest first; empty while
  /// unavailable.
  Future<List<MeaningMatch>> search(String query) async {
    final index = _index;
    if (index == null || query.trim().isEmpty) return const [];
    final generation = _generation;
    final Float32List vector;
    try {
      vector = await (await _ensureWorker()).query(query);
    } on Object catch (error) {
      _failed(error, generation);
      return const [];
    }
    _stopWhenIdle();
    if (generation != _generation) return const [];
    return index.rank(vector, limit: listed, floor: floor, margin: margin);
  }

  /// Whether the entry [id] has been read, so [relatedTo] can answer for it.
  bool hasRead(String id) => _index?.entries.containsKey(id) ?? false;

  /// The entries closest in meaning to the entry [id] as a whole, closest
  /// first. Empty while unavailable, or until that entry has been read.
  List<MeaningMatch> relatedTo(String id) {
    final index = _index;
    final own = index?.entries[id];
    if (index == null || own == null) return const [];
    return _related[id] ??= index.rank(
      own.whole,
      except: id,
      limit: listed,
      floor: relatedFloor,
      margin: margin,
    );
  }

  /// [relatedTo]'s answers, kept until the index changes.
  final _related = <String, List<MeaningMatch>>{};

  /// Every change to the index is announced here, so it also clears the
  /// related entries worked out from it.
  @override
  void notifyListeners() {
    _related.clear();
    super.notifyListeners();
  }

  // --- following the journal ---

  void _onJournalChanged() {
    final entries = journal.entries;
    final on = enabled && !journal.isLocked;
    if (identical(entries, _entriesSeen) && on == _wasEnabled) return;
    _entriesSeen = entries;
    _wasEnabled = on;
    _reindex?.cancel();
    if (!on) {
      _failure = null;
      _stop();
    } else if (_failure != null) {
      return; // stays stopped until the journal locks or the setting turns off
    } else if (_index == null) {
      unawaited(_open());
    } else {
      _reindex = Timer(reindexAfter, _indexStale);
    }
  }

  String get _cachePath =>
      '${journal.places.cache}/meaning-${journal.unlocked!.fingerprint}.sealed';

  Future<void> _open() async {
    final generation = _generation;
    final seed = journal.unlocked!.seed;
    final path = _cachePath;
    final model = _model!;
    final index = await Isolate.run(() {
      final file = File(path);
      return file.existsSync()
          ? MeaningIndex.open(seed, file.readAsBytesSync(), model)
          : MeaningIndex(model);
    });
    if (generation != _generation || _disposed) return;
    _index = index;
    notifyListeners();
    await _indexStale();
  }

  Future<void> _indexStale() async {
    if (_indexing) {
      _indexAgain = true;
      return;
    }
    _indexing = true;
    final generation = _generation;
    try {
      do {
        _indexAgain = false;
        final index = _index;
        if (index == null || generation != _generation) break;
        final entries = journal.entries;
        index.keepOnly(entries.map((entry) => entry.id));
        final stale = index.stale(entries);
        _done = 0;
        _toDo = stale.length;
        notifyListeners();
        for (final entry in stale) {
          final vectors = await (await _ensureWorker()).text(entry.body);
          if (generation != _generation) return;
          index.entries[entry.id] = vectors;
          _done++;
          notifyListeners();
          if (_done % saveEvery == 0) await _save(index);
        }
        if (stale.isNotEmpty && generation == _generation) await _save(index);
      } while (_indexAgain && generation == _generation);
    } on Object catch (error) {
      _failed(error, generation);
    } finally {
      _indexing = false;
      _done = _toDo = 0;
      if (!_disposed) {
        notifyListeners();
        _stopWhenIdle();
      }
    }
  }

  Future<void> _save(MeaningIndex index) async {
    final seed = journal.unlocked?.seed;
    if (seed == null) return;
    final path = _cachePath;
    final sealed = await Isolate.run(() => index.seal(seed));
    writeAtomic(path, sealed, private: true);
  }

  /// A worker stopped by locking fails what it was doing; that is no failure.
  void _failed(Object error, int generation) {
    if (generation != _generation || _disposed) return;
    _failure = 'Search by meaning stopped: $error';
    _stop();
  }

  // --- the worker ---

  Future<Embedding> _ensureWorker() async {
    _idle?.cancel();
    final running = _worker;
    if (running != null) return running;
    try {
      return _worker = await (_starting ??= startWorker(modelFolder));
    } finally {
      _starting = null;
    }
  }

  void _stopWhenIdle() {
    _idle?.cancel();
    if (_indexing) return;
    _idle = Timer(idleFor, _stopWorker);
  }

  void _stopWorker() {
    _worker?.close();
    _worker = null;
  }

  void _stop() {
    _generation++;
    _index = null;
    _idle?.cancel();
    _stopWorker();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    journal.removeListener(_onJournalChanged);
    _reindex?.cancel();
    _stop();
    super.dispose();
  }
}

/// The model in a background isolate, so embedding never stalls the window.
class EmbedWorker implements Embedding {
  EmbedWorker._(this._isolate, this._requests, this._replies);

  /// Loads the model from [folder] in a new isolate. Throws if it cannot.
  static Future<Embedding> start(String folder) async {
    final replies = ReceivePort();
    final isolate = await Isolate.spawn(
      _serve,
      (folder, replies.sendPort),
      onExit: replies.sendPort, // sends null when the isolate ends
      debugName: 'search',
    );
    final worker = Completer<EmbedWorker>();
    final pending = <int, Completer<Object>>{};
    replies.listen((message) {
      switch (message) {
        case final SendPort requests:
          worker.complete(EmbedWorker._(isolate, requests, pending));
        case (final int id, final _Failure failure):
          pending.remove(id)?.completeError(StateError(failure.why));
        case (final int id, final Object result):
          pending.remove(id)?.complete(result);
        case _Failure(:final why):
          worker.completeError(StateError('the search model did not load: $why'));
        case null:
          replies.close();
          if (!worker.isCompleted) worker.completeError(StateError('the search model stopped'));
          for (final reply in pending.values) {
            reply.completeError(StateError('the search worker stopped'));
          }
          pending.clear();
      }
    });
    return worker.future;
  }

  final Isolate _isolate;
  final SendPort _requests;
  final Map<int, Completer<Object>> _replies;
  int _next = 0;

  Future<Object> _ask(bool isQuery, String text) {
    final id = _next++;
    final reply = Completer<Object>();
    _replies[id] = reply;
    _requests.send((id, isQuery, text));
    return reply.future;
  }

  @override
  Future<EntryVectors> text(String text) async => await _ask(false, text) as EntryVectors;

  @override
  Future<Float32List> query(String query) async => await _ask(true, query) as Float32List;

  @override
  void close() {
    _isolate.kill(priority: Isolate.immediate);
    for (final reply in _replies.values) {
      reply.completeError(StateError('the search worker was stopped'));
    }
    _replies.clear();
  }
}

/// Why the worker could not do something, sent back in place of a result.
class _Failure {
  const _Failure(this.why);
  final String why;
}

/// The worker isolate: load the model, then answer requests in order.
void _serve((String, SendPort) start) {
  final (folder, replies) = start;
  final Embedder embedder;
  try {
    embedder = Embedder.load(folder);
  } on Object catch (error) {
    replies.send(_Failure('$error'));
    Isolate.exit();
  }
  final requests = ReceivePort();
  replies.send(requests.sendPort);
  requests.listen((message) {
    final (int id, bool isQuery, String text) = message as (int, bool, String);
    Object result;
    try {
      result = isQuery ? embedder.embedQuery(text) : embedder.embedText(text);
    } on Object catch (error) {
      result = _Failure('$error');
    }
    replies.send((id, result));
  });
}
