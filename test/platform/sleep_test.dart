import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/platform/location.dart' show systemBus;
import 'package:journal/platform/sleep.dart';

void main() {
  tearDown(() => systemBus = DBusClient.system);

  test('going to sleep is heard, and waking is not', () async {
    final folder = Directory.systemTemp.createTempSync('fake-logind-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final server = DBusServer();
    addTearDown(server.close);
    final address = await server.listenAddress(DBusAddress.unix(path: '${folder.path}/bus'));
    final logind = DBusClient(address);
    addTearDown(logind.close);
    await logind.requestName('org.freedesktop.login1');
    systemBus = () => DBusClient(address);

    var heard = 0;
    final listening = computerSleeps().listen((_) => heard++);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    for (final sleeping in [true, false]) {
      await logind.emitSignal(
        path: DBusObjectPath('/org/freedesktop/login1'),
        interface: 'org.freedesktop.login1.Manager',
        name: 'PrepareForSleep',
        values: [DBusBoolean(sleeping)],
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(heard, 1);
    await listening.cancel();
  });

  test('without a system bus it ends quietly', () async {
    systemBus = () => DBusClient(DBusAddress.unix(path: '/nowhere/bus'));
    expect(await computerSleeps().length, 0);
  });
}
