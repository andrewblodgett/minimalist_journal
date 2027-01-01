/// Hearing that the computer is about to sleep, from systemd-logind over D-Bus.
library;

import 'dart:async';

import 'package:dbus/dbus.dart';

import 'location.dart' show systemBus;

const _bus = 'org.freedesktop.login1';
const _manager = 'org.freedesktop.login1.Manager';

/// An event each time the computer is about to sleep. Ends at once, without any,
/// where there is no logind to say so.
Stream<void> computerSleeps() {
  final client = systemBus();
  StreamSubscription<DBusSignal>? signals;
  late final StreamController<void> sleeps;

  Future<void> listen() async {
    try {
      await client.getId(); // connects, or throws when there is no bus
    } on Exception {
      unawaited(sleeps.close());
      return;
    }
    if (!sleeps.hasListener) return; // cancelled while connecting
    signals =
        DBusSignalStream(
          client,
          sender: _bus,
          interface: _manager,
          name: 'PrepareForSleep',
          signature: DBusSignature('b'),
        ).listen((signal) {
          // True before sleeping, and false after waking.
          if (signal.values.first.asBoolean()) sleeps.add(null);
        });
  }

  sleeps = StreamController(
    onListen: listen,
    onCancel: () async {
      await signals?.cancel();
      await client.close();
    },
  );
  return sleeps.stream;
}
