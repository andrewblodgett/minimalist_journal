/// Where this computer is, from GeoClue over D-Bus.
///
/// GeoClue is the location service most Linux desktops ship. It answers from
/// Wi-Fi networks or an IP lookup, and may need permission from the desktop.
/// If it is missing, refuses, or takes longer than [geoclueLimit], the answer is
/// null and the caller uses the home spot from Settings instead.
library;

import 'dart:async';

import 'package:dbus/dbus.dart';

import '../core/entry.dart';

const geoclueLimit = Duration(seconds: 10);

/// GeoClue identifies apps by their desktop file, which install.sh writes.
const desktopId = 'dev.minimalistjournal.journal';

const _bus = 'org.freedesktop.GeoClue2';
const _manager = 'org.freedesktop.GeoClue2.Manager';
const _client = 'org.freedesktop.GeoClue2.Client';
const _location = 'org.freedesktop.GeoClue2.Location';

/// GeoClue's accuracy levels; "exact" asks for the best it can do.
const _exact = 8;

/// The bus to ask; tests swap in their own.
DBusClient Function() systemBus = DBusClient.system;

/// The computer's position, or null if GeoClue cannot say within [limit].
Future<Location?> geoclueLocation({Duration limit = geoclueLimit}) async {
  final client = systemBus();
  try {
    return await _ask(client).timeout(limit, onTimeout: () => null);
  } on DBusMethodResponseException {
    return null; // no GeoClue, or permission refused
  } on Exception {
    return null; // no system bus
  } finally {
    await client.close();
  }
}

Future<Location?> _ask(DBusClient client) async {
  final manager = DBusRemoteObject(
    client,
    name: _bus,
    path: DBusObjectPath('/org/freedesktop/GeoClue2/Manager'),
  );
  final reply = await manager.callMethod(
    _manager,
    'GetClient',
    [],
    replySignature: DBusSignature('o'),
  );
  final geoclient = DBusRemoteObject(client, name: _bus, path: reply.values[0].asObjectPath());
  await geoclient.setProperty(_client, 'DesktopId', const DBusString(desktopId));
  await geoclient.setProperty(_client, 'RequestedAccuracyLevel', const DBusUint32(_exact));

  final updated = DBusRemoteObjectSignalStream(
    object: geoclient,
    interface: _client,
    name: 'LocationUpdated',
    signature: DBusSignature('oo'),
  ).first;
  await geoclient.callMethod(_client, 'Start', [], replySignature: DBusSignature(''));
  try {
    final signal = await updated;
    final fix = DBusRemoteObject(client, name: _bus, path: signal.values[1].asObjectPath());
    Future<double> read(String name) async => (await fix.getProperty(_location, name)).asDouble();
    return Location(
      lat: await read('Latitude'),
      lon: await read('Longitude'),
      accuracyM: await read('Accuracy'),
      source: Location.geoclue,
    );
  } finally {
    await geoclient.callMethod(_client, 'Stop', [], replySignature: DBusSignature(''));
  }
}
