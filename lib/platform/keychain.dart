/// Remembering secrets in the desktop's keychain (GNOME Keyring, KWallet, or
/// any other Secret Service), over D-Bus.
///
/// Two kinds of secret are kept: the journal's key, if you ask this computer to
/// remember it (so the app unlocks without the passphrase), and the GitHub
/// token for sync. They are filed under the same attributes the first version of
/// the app used, so what it stored is found here too.
///
/// When there is no keychain, or it refuses, every function quietly does
/// nothing and the app asks for the passphrase instead.
library;

import 'dart:convert';

import 'package:dbus/dbus.dart';

const _service = 'minimalist-journal';
const _bus = 'org.freedesktop.secrets';
const _secrets = 'org.freedesktop.Secret.Service';
const _item = 'org.freedesktop.Secret.Item';
const _prompt = 'org.freedesktop.Secret.Prompt';
final _defaultCollection = DBusObjectPath('/org/freedesktop/secrets/aliases/default');

/// The bus to ask; tests swap in their own.
DBusClient Function() sessionBus = DBusClient.session;

Future<bool> rememberSeed(String fingerprint, List<int> seed) =>
    _store('seed:$fingerprint', base64.encode(seed), 'Journal key ($fingerprint)');

Future<List<int>?> recallSeed(String fingerprint) async {
  final stored = await _load('seed:$fingerprint');
  if (stored == null) return null;
  try {
    return base64.decode(stored);
  } on FormatException {
    return null;
  }
}

Future<void> forgetSeed(String fingerprint) => _delete('seed:$fingerprint');

Future<bool> storeToken(String repo, String token) =>
    _store('github:$repo', token, 'Journal sync token for $repo');

Future<String?> loadToken(String repo) => _load('github:$repo');

Future<void> forgetToken(String repo) => _delete('github:$repo');

// --- the Secret Service ---

/// How secrets are filed: under this app's name and the secret's account.
DBusDict _attributes(String account) => DBusDict(DBusSignature('s'), DBusSignature('s'), {
  const DBusString('service'): const DBusString(_service),
  DBusString('username'): DBusString(account),
});

/// Run [use] with a connection and an open session, or answer null if there
/// is no keychain.
Future<T?> _withSession<T>(Future<T> Function(_Session session) use) async {
  final client = sessionBus();
  try {
    final service = DBusRemoteObject(
      client,
      name: _bus,
      path: DBusObjectPath('/org/freedesktop/secrets'),
    );
    // "plain": the secret crosses the session bus, which only this user can use.
    final opened = await service.callMethod(_secrets, 'OpenSession', [
      const DBusString('plain'),
      DBusVariant(const DBusString('')),
    ], replySignature: DBusSignature('vo'));
    final session = opened.values[1].asObjectPath();
    return await use(_Session(client, service, session));
  } on DBusMethodResponseException {
    return null; // no keychain running, or it refused
  } on Exception {
    return null; // no session bus at all
  } finally {
    await client.close();
  }
}

class _Session {
  _Session(this.client, this.service, this.path);

  final DBusClient client;
  final DBusRemoteObject service;
  final DBusObjectPath path;

  /// The items filed under [account], unlocked (asking the keychain to unlock
  /// them, which may show its own password prompt).
  Future<List<DBusObjectPath>> find(String account) async {
    final found = await service.callMethod(_secrets, 'SearchItems', [
      _attributes(account),
    ], replySignature: DBusSignature('aoao'));
    final unlocked = found.values[0].asObjectPathArray().toList();
    final locked = found.values[1].asObjectPathArray().toList();
    if (locked.isNotEmpty) unlocked.addAll(await unlock(locked));
    return unlocked;
  }

  Future<List<DBusObjectPath>> unlock(List<DBusObjectPath> objects) async {
    final reply = await service.callMethod(_secrets, 'Unlock', [
      DBusArray.objectPath(objects),
    ], replySignature: DBusSignature('aoo'));
    final done = reply.values[0].asObjectPathArray().toList();
    final prompt = reply.values[1].asObjectPath();
    if (prompt.value == '/') return done;
    final result = await prompted(prompt);
    return result == null ? done : result.asVariant().asObjectPathArray().toList();
  }

  /// Show the keychain's own prompt and wait for it: its result, or null if
  /// the person dismissed it.
  Future<DBusValue?> prompted(DBusObjectPath path) async {
    final prompt = DBusRemoteObject(client, name: _bus, path: path);
    final completed = DBusRemoteObjectSignalStream(
      object: prompt,
      interface: _prompt,
      name: 'Completed',
      signature: DBusSignature('bv'),
    ).first;
    await prompt.callMethod(_prompt, 'Prompt', [
      const DBusString(''),
    ], replySignature: DBusSignature(''));
    final signal = await completed;
    return signal.values[0].asBoolean() ? null : signal.values[1];
  }
}

Future<String?> _load(String account) => _withSession<String?>((session) async {
  final items = await session.find(account);
  if (items.isEmpty) return null;
  final reply = await session.service.callMethod(_secrets, 'GetSecrets', [
    DBusArray.objectPath(items.take(1)),
    session.path,
  ], replySignature: DBusSignature('a{o(oayays)}'));
  final secrets = reply.values[0].asDict();
  if (secrets.isEmpty) return null;
  final secret = secrets.values.first.asStruct();
  return utf8.decode(secret[2].asByteArray().toList());
});

Future<bool> _store(String account, String secret, String label) async =>
    await _withSession((session) async {
      await session.unlock([_defaultCollection]);
      final collection = DBusRemoteObject(session.client, name: _bus, path: _defaultCollection);
      final created = await collection.callMethod(
        'org.freedesktop.Secret.Collection',
        'CreateItem',
        [
          DBusDict.stringVariant({
            '$_item.Label': DBusString(label),
            '$_item.Attributes': _attributes(account),
          }),
          DBusStruct([
            session.path,
            DBusArray.byte([]),
            DBusArray.byte(utf8.encode(secret)),
            const DBusString('text/plain'),
          ]),
          const DBusBoolean(true), // replace an item with the same attributes
        ],
        replySignature: DBusSignature('oo'),
      );
      final prompt = created.values[1].asObjectPath();
      if (prompt.value != '/') return await session.prompted(prompt) != null;
      return true;
    }) ??
    false;

Future<void> _delete(String account) => _withSession((session) async {
  for (final item in await session.find(account)) {
    final reply = await DBusRemoteObject(
      session.client,
      name: _bus,
      path: item,
    ).callMethod(_item, 'Delete', [], replySignature: DBusSignature('o'));
    final prompt = reply.values[0].asObjectPath();
    if (prompt.value != '/') await session.prompted(prompt);
  }
});
