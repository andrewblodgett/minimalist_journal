/// Locks the journal by itself: when this computer has not been used for a while, or
/// goes to sleep, as Settings → Passphrase says.
library;

import 'dart:async';

import 'journal.dart';

class AutoLock {
  AutoLock(this._journal, {required this.lock, this.now = DateTime.now}) {
    _journal.addListener(_followJournal);
    _followJournal();
  }

  /// How often the time since the last use is looked at.
  static const checkEvery = Duration(seconds: 15);

  final Journal _journal;

  /// Locks the journal, unless something could not be saved first. It is then
  /// called again at the next check.
  final void Function() lock;
  final DateTime Function() now;

  late DateTime _lastUsed = now();
  Timer? _checks;
  StreamSubscription<void>? _sleeps;

  /// The keyboard or the pointer was used in the window.
  void used() => _lastUsed = now();

  /// Lock at each event of [sleeps] too, where the settings say so.
  void listenForSleep(Stream<void> sleeps) {
    _sleeps = sleeps.listen((_) {
      if (_journal.config.lockOnSleep && !_journal.isLocked) lock();
    });
  }

  /// Checks run only while there is something to lock.
  void _followJournal() {
    final needed = !_journal.isLocked && _journal.config.lockWhenIdle != null;
    if (needed == (_checks != null)) return;
    _checks?.cancel();
    _checks = null;
    if (!needed) return;
    used();
    // Asking the clock again and again, not setting one timer for the whole time:
    // timers stand still while the computer sleeps, and that is time unused too.
    _checks = Timer.periodic(checkEvery, (_) => _check());
  }

  void _check() {
    final limit = _journal.config.lockWhenIdle;
    if (limit != null && now().difference(_lastUsed) >= limit) lock();
  }

  void dispose() {
    _journal.removeListener(_followJournal);
    _checks?.cancel();
    unawaited(_sleeps?.cancel());
  }
}
