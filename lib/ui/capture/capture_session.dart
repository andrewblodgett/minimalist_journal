/// The phone app's state: whether it is paired, the page being written, and
/// sending.
///
/// The page is sealed two seconds after you stop typing, as soon as you fill in
/// a form field, and when the app leaves the screen. "Done" files it and gives
/// you a fresh page, and so does coming back after an hour away, so the next
/// thing you write is not glued onto this morning's entry. Entries are sent
/// when one is filed, when the app comes back, and every five minutes while it
/// is open.
///
/// The phone cannot read anything it has saved (see core/capture.dart), so a
/// page, once filed, is gone from it for good.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/capture.dart';
import '../../core/dates.dart';
import '../../core/entry.dart';
import '../../core/forms.dart';
import '../../core/github.dart';
import '../../core/moment.dart';
import '../../core/prompts.dart';
import '../../core/settings.dart';
import '../../core/text.dart';
import '../../platform/phone.dart';
import '../editor_session.dart' show autosaveDelay;
import '../place_namer.dart';

const sendEvery = Duration(minutes: 5);
const freshPageAfter = Duration(hours: 1);

class CaptureSession extends ChangeNotifier {
  CaptureSession({
    required this.store,
    required this.phone,
    required this.bundledPrompts,
    this.remoteFor = pairedRemote,
    this.clock = DateTime.now,
    PlaceNamer? placeNamer,
  }) : placeNamer = placeNamer ?? PlaceNamer() {
    controller.addListener(_onEdit);
  }

  final CaptureStore store;
  final PhoneServices phone;
  final String bundledPrompts;

  /// Names the town you are in.
  final PlaceNamer placeNamer;

  /// How to reach the journal's repository (tests point it at a fake GitHub).
  final GitHubRemote Function(RepoAccess) remoteFor;

  /// Tells the time for "an hour away" (tests move it on).
  final DateTime Function() clock;

  final controller = TextEditingController();
  final focus = FocusNode(debugLabel: 'page');

  /// The journal's appearance settings, copied at each send. Its own notifier,
  /// so the whole app restyles only when they change, not at every keystroke.
  final settings = ValueNotifier(const Settings());

  bool get paired => _paired;
  bool _paired = false;

  /// Why the last pairing code or file was refused.
  String? get pairingProblem => _pairingProblem;
  String? _pairingProblem;

  /// True while a scanned code is checked against the journal on GitHub.
  bool get checkingPairing => _checkingPairing;
  bool _checkingPairing = false;

  List<String> _prompts = const [];

  /// The journal's tracker form, copied at each send.
  TrackerForm get form => _form;
  TrackerForm _form = const TrackerForm();

  // --- the page ---

  /// When this page was opened: the entry's date and time.
  Moment get started => _started;
  Moment _started = Moment.now();

  String? get prompt => _prompt;
  String? _prompt;

  /// Where the page was opened, once a fix arrives; a better fix replaces it.
  Location? get location => _location;
  Location? _location;

  /// True while the phone is still being asked where it is.
  bool get locating => _fixes != null;
  StreamSubscription<Location>? _fixes;

  /// The tracker form's values for this page, by field id.
  Map<String, Object?> get trackers => _trackers;
  Map<String, Object?> _trackers = {};

  int get words => _words;
  int _words = 0;

  /// The page as last sealed: null until it has some text or a form value.
  Entry? _entry;

  /// Something on the page changed since it was last sealed.
  bool _dirty = false;
  String _seenText = '';
  bool _settingText = false;
  Timer? _autosave;
  DateTime _lastTouched = DateTime.now();

  bool get pageIsBlank => _entry == null && controller.text.isEmpty && _trackers.isEmpty;

  // --- sending ---

  bool _sending = false;
  bool _sendAgain = false;
  bool _offline = false;
  String? _failure;
  int _waiting = 0;
  String _lastSent = '';
  String _notice = '';

  /// New settings, prompts or form arrived; applied when the page is blank, so
  /// nothing changes under your hands.
  bool _appearanceWaiting = false;

  Timer? _sendTimer;
  AppLifecycleListener? _lifecycle;
  bool _closed = false;

  // --- starting ---

  void start() {
    // Drafts left by an app that was closed mid-entry cannot be reopened (the
    // phone cannot decrypt them), so they are filed as they are.
    store.finishLeftoverDrafts();
    _paired = store.isPaired();
    _waiting = store.waiting().length;
    _loadAppearance();
    _lifecycle = AppLifecycleListener(onHide: leaving, onResume: comingBack);
    if (_paired) _beginWriting();
    notifyListeners();
  }

  /// Scan the code the computer shows, fetch the journal's key it pins, and
  /// pair.
  Future<void> scanPairingCode() async {
    if (_checkingPairing) return;
    final String? text;
    try {
      text = await phone.scanPairingCode();
    } on PairingError catch (error) {
      _refusePairing(error.message);
      return;
    }
    if (text == null) return;
    _checkingPairing = true;
    _pairingProblem = null;
    notifyListeners();
    final Pairing pairing;
    try {
      final code = PairingCode.parse(text);
      final remote = remoteFor(code);
      try {
        pairing = await pairingFromCode(code, remote);
      } finally {
        remote.close();
      }
    } on PairingError catch (error) {
      _refusePairing(error.message);
      return;
    } on Offline {
      _refusePairing('The phone is offline. Pairing needs GitHub once; connect and scan again.');
      return;
    } on SyncError catch (error) {
      _refusePairing(error.message);
      return;
    } finally {
      _checkingPairing = false;
    }
    if (_closed) return;
    store.keep(pairing);
    _nowPaired('Paired with journal ${pairing.fingerprint}.');
  }

  /// Pair from a pairing file, for a phone that cannot scan.
  Future<void> choosePairingFile() async {
    final Pairing pairing;
    try {
      final data = await phone.pickPairingFile();
      if (data == null) return;
      pairing = store.pair(data);
    } on PairingError catch (error) {
      _refusePairing(error.message);
      return;
    }
    _nowPaired(
      'Paired with journal ${pairing.fingerprint}. Delete the pairing file from this phone '
      'now: it holds your sync token.',
    );
  }

  void _refusePairing(String problem) {
    _pairingProblem = problem;
    if (!_closed) notifyListeners();
  }

  void _nowPaired(String notice) {
    _notice = notice;
    _pairingProblem = null;
    _paired = true;
    _loadAppearance();
    _beginWriting();
    notifyListeners();
  }

  void _beginWriting() {
    _newPage();
    unawaited(sendNow());
    _sendTimer = Timer.periodic(sendEvery, (_) => sendNow());
  }

  void _loadAppearance() {
    settings.value = loadSettings(store.root);
    _prompts = loadPrompts(store.root, bundledPrompts);
    _form = _paired ? store.form() : const TrackerForm();
  }

  // --- writing ---

  void _newPage() {
    _autosave?.cancel();
    _fixes?.cancel();
    _fixes = null;
    _entry = null;
    _dirty = false;
    _started = Moment.now();
    _location = null;
    _trackers = {};
    _setText('');
    _lastTouched = clock();
    if (_appearanceWaiting) {
      _appearanceWaiting = false;
      _loadAppearance();
    }
    _prompt = _todaysPrompt();
    _fixes = phone.whereAmI().listen(
      _stamp,
      onDone: () {
        _fixes = null;
        if (!_closed) notifyListeners();
      },
    );
  }

  String? _todaysPrompt() => _prompts.isEmpty ? null : promptFor(_started.wall, _prompts);

  void _setText(String text) {
    _settingText = true;
    controller.text = text;
    _settingText = false;
    _seenText = text;
    _words = wordCount(text);
  }

  void _onEdit() {
    if (_settingText || controller.text == _seenText) return; // only the selection moved
    _seenText = controller.text;
    _words = wordCount(_seenText);
    _changed();
    _autosave?.cancel();
    _autosave = Timer(autosaveDelay, save);
    notifyListeners();
  }

  void _changed() {
    _dirty = true;
    _lastTouched = clock();
  }

  /// Fill in one field of the tracker form; saved at once.
  void setTracker(String fieldId, Object? value) {
    _trackers = {..._trackers};
    if (value == null) {
      _trackers.remove(fieldId);
    } else {
      _trackers[fieldId] = value;
    }
    _changed();
    save();
    notifyListeners();
  }

  /// A fix keeps replacing the last one unless it is less precise.
  void _stamp(Location fix) {
    final current = _location;
    if (current != null && _accuracy(fix) > _accuracy(current)) return;
    _location = fix;
    if (_entry != null) {
      _dirty = true;
      save(); // re-seal the draft with the better fix
    }
    notifyListeners();
  }

  static double _accuracy(Location fix) => fix.accuracyM ?? double.infinity;

  /// Seal the page as it stands. A page emptied again throws its draft away.
  void save() {
    _autosave?.cancel();
    if (!_dirty) return;
    _dirty = false;
    final body = controller.text;
    final current = _entry;
    if (body.trim().isEmpty && _trackers.isEmpty) {
      if (current != null) store.discardDraft(current.id);
      _entry = null;
      return;
    }
    final entry = current == null
        ? Entry.create(
            body: body,
            prompt: _prompt,
            at: _started,
            location: _location,
            trackers: _trackers,
          )
        : current.copyWith(
            body: body,
            trackers: _trackers,
            location: _location,
            modified: Moment.now(),
          );
    store.saveDraft(entry);
    _entry = entry;
  }

  /// File this page for sending, and start a fresh one.
  void done() {
    if (_fileThePage()) unawaited(sendNow());
    notifyListeners();
  }

  /// Seal the page, move it to the outbox, and open a fresh page. True when
  /// there was something to file.
  bool _fileThePage() {
    save();
    final entry = _entry;
    if (entry != null) {
      store.finish(entry.id);
      _waiting = store.waiting().length;
      _notice = '';
    }
    _newPage();
    return entry != null;
  }

  // --- leaving and coming back ---

  /// The app left the screen: seal what is written.
  void leaving() => save();

  /// The app is back: after an hour away the old page is filed, then
  /// everything waiting is sent.
  Future<void> comingBack() async {
    if (!_paired) return;
    if (clock().difference(_lastTouched) >= freshPageAfter) _fileThePage();
    await sendNow();
  }

  // --- sending ---

  /// The bar's few words about sending: "sending…", "2 waiting · offline",
  /// "all sent 9:14 pm".
  String get sendStatus {
    if (!_paired) return 'not paired';
    if (_sending) return 'sending…';
    final parts = [
      if (_waiting > 0) '$_waiting waiting',
      if (_offline) 'offline' else if (_failure != null) 'send failed',
    ];
    return parts.isEmpty ? _lastSent : parts.join(' · ');
  }

  /// A sentence for the foot of the page: why sending failed, or a notice.
  String get message => _failure ?? _notice;

  Future<void> sendNow() async {
    if (!_paired) return;
    if (_sending) {
      _sendAgain = true; // something was filed during this send: one more after it
      return;
    }
    _sending = true;
    notifyListeners();
    do {
      _sendAgain = false;
      await _sendOnce();
    } while (_sendAgain && !_closed);
    _sending = false;
    if (_closed) return;
    _waiting = store.waiting().length;
    if (_appearanceWaiting && pageIsBlank) {
      _appearanceWaiting = false;
      _loadAppearance();
      _prompt = _todaysPrompt();
    }
    notifyListeners();
  }

  Future<void> _sendOnce() async {
    final remote = remoteFor(store.pairing());
    try {
      final report = await sendOutbox(store, remote);
      _offline = false;
      _failure = null;
      _lastSent = 'all sent ${clockTime(DateTime.now())}';
      if (report.downloaded.isNotEmpty) _appearanceWaiting = true;
    } on Offline {
      _offline = true;
      _failure = null;
    } on SyncError catch (error) {
      _offline = false;
      _failure = error.message;
    } on Exception catch (error) {
      // Anything else (a full disk, say) must not stop the app from sending later.
      _offline = false;
      _failure = 'Sending failed: $error';
    } finally {
      remote.close();
    }
  }

  @override
  void dispose() {
    save();
    _closed = true;
    _autosave?.cancel();
    _sendTimer?.cancel();
    _fixes?.cancel();
    _lifecycle?.dispose();
    controller.dispose();
    focus.dispose();
    settings.dispose();
    super.dispose();
  }
}
