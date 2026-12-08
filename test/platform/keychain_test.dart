import 'dart:convert';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/platform/keychain.dart' as keychain;

/// A D-Bus a{ss} dictionary as a Dart map.
Map<String, String> _strings(DBusValue dict) => {
  for (final MapEntry(:key, :value) in dict.asDict().entries) key.asString(): value.asString(),
};

/// A small Secret Service (the D-Bus interface GNOME Keyring and KWallet
/// offer), on a private bus, holding secrets in memory.
class FakeSecretService {
  FakeSecretService._(this._server, this._address);

  static Future<FakeSecretService> start() async {
    final folder = Directory.systemTemp.createTempSync('fake-secrets-');
    final server = DBusServer();
    final address = await server.listenAddress(DBusAddress.unix(path: '${folder.path}/bus'));
    final fake = FakeSecretService._(server, address);
    fake._own = DBusClient(address);
    await fake._own.requestName('org.freedesktop.secrets');
    await fake._own.registerObject(_Service(fake));
    await fake._own.registerObject(_Collection(fake));
    return fake;
  }

  final DBusServer _server;
  final DBusAddress _address;
  late final DBusClient _own;

  final items = <String, FakeItem>{};

  /// Keep items locked until a prompt is answered, as a keyring does after login.
  bool locked = false;

  /// Whether the person dismisses the keyring's prompt.
  bool dismissPrompts = false;

  int promptsShown = 0;

  DBusClient client() => DBusClient(_address);

  Future<FakeItem> add(Map<String, String> attributes, String secret) async {
    final path = DBusObjectPath('/org/freedesktop/secrets/collection/login/${items.length + 1}');
    final item = FakeItem(this, path, attributes, secret);
    items[path.value] = item;
    await _own.registerObject(item);
    return item;
  }

  /// A prompt that, once shown, finishes with [result].
  Future<DBusObjectPath> prompt(DBusValue result) async {
    final prompt = _Prompt(
      this,
      DBusObjectPath('/org/freedesktop/secrets/prompt/${++_prompts}'),
      result,
    );
    await _own.registerObject(prompt);
    return prompt.path;
  }

  int _prompts = 0;

  Future<void> close() async {
    await _own.close();
    await _server.close();
  }
}

class FakeItem extends DBusObject {
  FakeItem(this.fake, super.path, this.attributes, this.secret);

  final FakeSecretService fake;
  final Map<String, String> attributes;
  String secret;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == 'org.freedesktop.Secret.Item' && call.name == 'Delete') {
      fake.items.remove(path.value);
      return DBusMethodSuccessResponse([DBusObjectPath('/')]);
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

class _Service extends DBusObject {
  _Service(this.fake) : super(DBusObjectPath('/org/freedesktop/secrets'));

  final FakeSecretService fake;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != 'org.freedesktop.Secret.Service') {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'OpenSession':
        expect(call.values[0].asString(), 'plain');
        return DBusMethodSuccessResponse([
          DBusVariant(const DBusString('')),
          DBusObjectPath('/org/freedesktop/secrets/session/1'),
        ]);
      case 'SearchItems':
        final wanted = _strings(call.values[0]);
        final found = [
          for (final item in fake.items.values)
            if (wanted.entries.every((w) => item.attributes[w.key] == w.value)) item.path,
        ];
        return DBusMethodSuccessResponse([
          DBusArray.objectPath(fake.locked ? [] : found),
          DBusArray.objectPath(fake.locked ? found : []),
        ]);
      case 'Unlock':
        final objects = call.values[0].asObjectPathArray().toList();
        if (!fake.locked) {
          return DBusMethodSuccessResponse([DBusArray.objectPath(objects), DBusObjectPath('/')]);
        }
        final prompt = await fake.prompt(DBusArray.objectPath(objects));
        return DBusMethodSuccessResponse([DBusArray.objectPath([]), prompt]);
      case 'GetSecrets':
        final wanted = call.values[0].asObjectPathArray();
        final session = call.values[1].asObjectPath();
        return DBusMethodSuccessResponse([
          DBusDict(DBusSignature('o'), DBusSignature('(oayays)'), {
            for (final path in wanted)
              if (fake.items[path.value] case final item?)
                path: DBusStruct([
                  session,
                  DBusArray.byte([]),
                  DBusArray.byte(utf8.encode(item.secret)),
                  const DBusString('text/plain'),
                ]),
          }),
        ]);
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

class _Collection extends DBusObject {
  _Collection(this.fake) : super(DBusObjectPath('/org/freedesktop/secrets/aliases/default'));

  final FakeSecretService fake;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != 'org.freedesktop.Secret.Collection' || call.name != 'CreateItem') {
      return DBusMethodErrorResponse.unknownMethod();
    }
    final properties = call.values[0].asStringVariantDict();
    final attributes = _strings(properties['org.freedesktop.Secret.Item.Attributes']!);
    final secret = utf8.decode(call.values[1].asStruct()[2].asByteArray().toList());
    final replace = call.values[2].asBoolean();
    final existing = fake.items.values.where(
      (item) => attributes.entries.every((a) => item.attributes[a.key] == a.value),
    );
    final FakeItem item;
    if (replace && existing.isNotEmpty) {
      item = existing.first..secret = secret;
    } else {
      item = await fake.add(attributes, secret);
    }
    return DBusMethodSuccessResponse([item.path, DBusObjectPath('/')]);
  }
}

class _Prompt extends DBusObject {
  _Prompt(this.fake, super.path, this.result);

  final FakeSecretService fake;
  final DBusValue result;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != 'org.freedesktop.Secret.Prompt' || call.name != 'Prompt') {
      return DBusMethodErrorResponse.unknownMethod();
    }
    fake.promptsShown++;
    final dismissed = fake.dismissPrompts;
    if (!dismissed) fake.locked = false;
    // Answer first, then signal, as a keyring does once the person decides.
    Future<void>.delayed(const Duration(milliseconds: 10), () {
      emitSignal('org.freedesktop.Secret.Prompt', 'Completed', [
        DBusBoolean(dismissed),
        DBusVariant(dismissed ? const DBusString('') : result),
      ]);
    });
    return DBusMethodSuccessResponse();
  }
}

void main() {
  late FakeSecretService secrets;

  setUp(() async {
    secrets = await FakeSecretService.start();
    keychain.sessionBus = secrets.client;
  });

  tearDown(() async {
    keychain.sessionBus = DBusClient.session;
    await secrets.close();
  });

  test('a key is remembered, recalled and forgotten', () async {
    final seed = List.generate(32, (i) => i);
    expect(await keychain.recallSeed('abc123'), isNull);
    expect(await keychain.rememberSeed('abc123', seed), isTrue);
    expect(await keychain.recallSeed('abc123'), seed);
    expect(secrets.items.values.single.attributes, {
      'service': 'minimalist-journal',
      'username': 'seed:abc123',
    });

    await keychain.forgetSeed('abc123');
    expect(await keychain.recallSeed('abc123'), isNull);
  });

  test('remembering again replaces the old secret', () async {
    await keychain.storeToken('me/journal', 'first');
    await keychain.storeToken('me/journal', 'second');
    expect(secrets.items, hasLength(1));
    expect(await keychain.loadToken('me/journal'), 'second');
  });

  test('finds what the first version stored through Python keyring', () async {
    // Python's keyring adds an attribute of its own; the search ignores it.
    await secrets.add({
      'service': 'minimalist-journal',
      'username': 'github:me/journal',
      'application': 'Python keyring library',
    }, 'old-token');
    expect(await keychain.loadToken('me/journal'), 'old-token');
    expect(await keychain.loadToken('someone/else'), isNull);
  });

  test('a locked keyring is unlocked through its own prompt', () async {
    await secrets.add({'service': 'minimalist-journal', 'username': 'github:me/j'}, 'token');
    secrets.locked = true;
    expect(await keychain.loadToken('me/j'), 'token');
    expect(secrets.promptsShown, 1);
  });

  test('a dismissed prompt means nothing is read', () async {
    await secrets.add({'service': 'minimalist-journal', 'username': 'github:me/j'}, 'token');
    secrets
      ..locked = true
      ..dismissPrompts = true;
    expect(await keychain.loadToken('me/j'), isNull);
  });

  test('with no keyring at all, nothing fails', () async {
    await secrets.close();
    keychain.sessionBus = () => DBusClient(DBusAddress.unix(path: '/nonexistent/bus'));
    expect(await keychain.recallSeed('abc123'), isNull);
    expect(await keychain.rememberSeed('abc123', [1, 2, 3]), isFalse);
    await keychain.forgetToken('me/journal');
    secrets = await FakeSecretService.start(); // for tearDown
  });
}
