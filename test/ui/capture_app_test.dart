// The phone app: pairing, the page, its place and form, and sending, against a
// fake GitHub and a fake phone. The computer then syncs and reads what arrived.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/capture.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/settings.dart';
import 'package:journal/core/sync.dart';
import 'package:journal/core/vault.dart';
import 'package:journal/platform/phone.dart';
import 'package:journal/ui/capture/capture_app.dart';
import 'package:journal/ui/capture/capture_session.dart';

import '../core/fake_github.dart';

crypto.KdfParams _quickKdf() =>
    crypto.KdfParams(salt: crypto.randomBytes(16), memoryKib: 256, iterations: 1, lanes: 1);

/// A phone whose camera reads [pairingCode], whose file picker returns
/// [pairingFile], and whose location service is fed by the test, one stream per
/// page.
class _FakePhone implements PhoneServices {
  String? pairingCode;
  List<int>? pairingFile;
  final pages = <StreamController<Location>>[];

  StreamController<Location> get currentPage => pages.last;

  @override
  Future<String?> scanPairingCode() async => pairingCode;

  @override
  Future<List<int>?> pickPairingFile() async => pairingFile;

  @override
  Stream<Location> whereAmI() {
    final page = StreamController<Location>();
    pages.add(page);
    return page.stream;
  }
}

Location _gps(double accuracy, {double lat = 40.015}) =>
    Location(lat: lat, lon: -105.27, accuracyM: accuracy, source: Location.gps);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every HTTP request with 400; these tests talk to
  // the fake GitHub over real HTTP.
  HttpOverrides.global = null;

  late FakeGitHub github;
  late String folder;
  late UnlockedVault desktop;
  late CaptureStore store;
  late _FakePhone phone;
  late List<int> pairingFile;
  late String pairingCode;
  final meds = TrackerField.create('took meds', FieldKind.checkbox);

  setUp(() async {
    github = await FakeGitHub.start();
    folder = Directory.systemTemp.createTempSync('capture-app-test-').path;
    desktop = await Vault.create('$folder/desktop', 'a passphrase', kdf: _quickKdf());
    saveSettings(desktop.root, const Settings(theme: 'paper'));
    saveForm(desktop.root, formsKeyFromSeed(desktop.seed), TrackerForm([meds]));
    final remote = github.remote();
    await syncVault(desktop.root, remote);
    remote.close();
    pairingFile = Pairing.forJournal(
      desktop,
      repo: github.repo,
      branch: 'main',
      token: github.token,
    ).toJson();
    pairingCode = PairingCode.forPairing(Pairing.fromJson(pairingFile)).encode();
    store = CaptureStore('$folder/phone');
    phone = _FakePhone();
  });

  tearDown(() async {
    await github.close();
    Directory(folder).deleteSync(recursive: true);
  });

  CaptureSession session({
    GitHubRemote Function(RepoAccess)? remoteFor,
    DateTime Function()? clock,
  }) => CaptureSession(
    store: store,
    phone: phone,
    bundledPrompts: 'What surprised you today?',
    remoteFor: remoteFor ?? (pairing) => GitHubRemote(pairing.repo, pairing.token, api: github.api),
    clock: clock ?? DateTime.now,
  );

  Future<void> sent(CaptureSession session) async {
    while (session.sendStatus == 'sending…') {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// What the computer reads after syncing.
  Future<List<Entry>> onTheComputer() async {
    final remote = github.remote();
    await syncVault(desktop.root, remote);
    remote.close();
    return [
      for (final path in desktop.entryPaths()) desktop.load(path.split('/').last.split('.').first),
    ];
  }

  group('pairing', () {
    test('scanning the code fetches the key it pins, starts a page and sends', () async {
      final capture = session()..start();
      phone.pairingCode = pairingCode;
      var checkedOnGitHub = false;
      capture.addListener(() => checkedOnGitHub |= capture.checkingPairing);
      await capture.scanPairingCode();
      expect(checkedOnGitHub, isTrue);
      expect(capture.checkingPairing, isFalse);
      expect(capture.paired, isTrue);
      expect(store.pairing().publicKey, desktop.publicKey);
      expect(capture.message, 'Paired with journal ${desktop.fingerprint}.');
      await sent(capture);
      expect(capture.form.active.map((field) => field.label), ['took meds']);
      expect(capture.sendStatus, startsWith('all sent'));
      capture.dispose();
    });

    test('a code for a journal the repository does not hold is refused', () async {
      final other = await Vault.create('$folder/other', 'a passphrase', kdf: _quickKdf());
      final capture = session()..start();
      phone.pairingCode = PairingCode.forPairing(
        Pairing.forJournal(other, repo: github.repo, branch: 'main', token: github.token),
      ).encode();
      await capture.scanPairingCode();
      expect(capture.paired, isFalse);
      expect(store.isPaired(), isFalse);
      expect(capture.pairingProblem, contains('different journal'));
      capture.dispose();
    });

    test('scanning offline says pairing needs GitHub once', () async {
      final capture = session(
        remoteFor: (access) =>
            GitHubRemote(access.repo, access.token, api: Uri.parse('http://127.0.0.1:9')),
      )..start();
      phone.pairingCode = pairingCode;
      await capture.scanPairingCode();
      expect(capture.paired, isFalse);
      expect(capture.pairingProblem, contains('offline'));
      capture.dispose();
    });

    test('a QR code that is not a pairing code is refused, and a cancelled scan is not', () async {
      final capture = session()..start();
      phone.pairingCode = 'https://example.com/menu';
      await capture.scanPairingCode();
      expect(capture.pairingProblem, contains('not a journal pairing code'));
      phone.pairingCode = null;
      await capture.scanPairingCode();
      expect(capture.paired, isFalse);
      capture.dispose();
    });

    test('choosing the pairing file starts a page and fetches the form', () async {
      final capture = session()..start();
      expect(capture.paired, isFalse);
      expect(capture.sendStatus, 'not paired');

      phone.pairingFile = pairingFile;
      await capture.choosePairingFile();
      expect(capture.paired, isTrue);
      expect(capture.message, contains('Paired with journal ${desktop.fingerprint}'));
      await sent(capture);

      expect(capture.settings.value.theme, 'paper');
      expect(capture.form.active.map((field) => field.label), ['took meds']);
      expect(capture.prompt, 'What surprised you today?');
      expect(capture.sendStatus, startsWith('all sent'));
      capture.dispose();
    });

    test('a file that is not a pairing file is refused with the reason', () async {
      final capture = session()..start();
      phone.pairingFile = utf8.encode('not a pairing file');
      await capture.choosePairingFile();
      expect(capture.paired, isFalse);
      expect(capture.pairingProblem, contains('damaged'));
      capture.dispose();
    });

    test('closing the file picker changes nothing', () async {
      final capture = session()..start();
      await capture.choosePairingFile();
      expect(capture.paired, isFalse);
      expect(capture.pairingProblem, isNull);
      capture.dispose();
    });
  });

  group('writing', () {
    setUp(() => store.pair(pairingFile));

    test('a filed page reaches the computer with its place and form', () async {
      final capture = session()..start();
      await sent(capture); // the first send fetches the form
      phone.currentPage.add(_gps(30));
      await pumpEventQueue();
      capture.controller.text = 'written on the bus';
      capture.save();
      capture.setTracker(meds.id, true);

      // A better fix re-seals the draft; a worse one is ignored.
      phone.currentPage
        ..add(_gps(8, lat: 40.016))
        ..add(_gps(500, lat: 41));
      await pumpEventQueue();
      expect(capture.location!.accuracyM, 8);

      capture.done();
      expect(capture.pageIsBlank, isTrue);
      await sent(capture);
      expect(capture.sendStatus, startsWith('all sent'));
      expect(store.waiting(), isEmpty);

      final entry = (await onTheComputer()).single;
      expect(entry.body, 'written on the bus');
      expect(entry.prompt, 'What surprised you today?');
      expect(entry.location!.lat, 40.016);
      expect(entry.location!.source, Location.gps);
      expect(entry.trackers, {meds.id: true});
      capture.dispose();
    });

    test('a page with only the form filled in is filed too', () async {
      final capture = session()..start();
      capture.setTracker(meds.id, true);
      expect(capture.pageIsBlank, isFalse);
      capture.done();
      await sent(capture);
      final entry = (await onTheComputer()).single;
      expect(entry.body, isEmpty);
      expect(entry.trackers, {meds.id: true});
      capture.dispose();
    });

    test('a page emptied again throws its draft away', () async {
      final capture = session()..start();
      capture.controller.text = 'never mind';
      capture.save();
      expect(Directory(store.draftDir).listSync(), hasLength(1));
      capture.controller.text = '';
      capture.save();
      expect(Directory(store.draftDir).listSync(), isEmpty);
      capture.done();
      expect(store.waiting(), isEmpty);
      await sent(capture);
      capture.dispose();
    });

    testWidgets('filling in the form is sealed two seconds after it stops', (tester) async {
      final capture = session();
      capture.setTracker(meds.id, true);
      expect(Directory(store.draftDir).existsSync(), isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(Directory(store.draftDir).listSync(), hasLength(1));
      capture.dispose();
    });

    testWidgets('typing is sealed two seconds after it stops', (tester) async {
      // Not started, so nothing is sent: only the page's own timer runs.
      final capture = session();
      capture.controller.text = 'a pause';
      await tester.pump(const Duration(seconds: 1));
      expect(Directory(store.draftDir).existsSync(), isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(Directory(store.draftDir).listSync(), hasLength(1));
      capture.dispose();
    });

    test('coming back after an hour files the page and starts a fresh one', () async {
      var now = DateTime(2026, 12, 8, 7);
      final capture = session(clock: () => now)..start();
      await sent(capture);
      capture.controller.text = 'this morning';
      capture.save();

      now = now.add(const Duration(minutes: 30));
      await capture.comingBack();
      expect(capture.controller.text, 'this morning');

      now = now.add(const Duration(minutes: 61));
      await capture.comingBack();
      await sent(capture);
      expect(capture.pageIsBlank, isTrue);
      expect((await onTheComputer()).single.body, 'this morning');
      capture.dispose();
    });

    test('drafts left by a closed app are filed and sent at start', () async {
      store.saveDraft(Entry.create(body: 'the app was closed mid-sentence'));
      final capture = session()..start();
      await sent(capture);
      expect((await onTheComputer()).single.body, 'the app was closed mid-sentence');
      capture.dispose();
    });
  });

  group('sending', () {
    setUp(() => store.pair(pairingFile));

    test('offline, entries wait and the bar says so', () async {
      final capture = session(
        remoteFor: (pairing) =>
            GitHubRemote(pairing.repo, pairing.token, api: Uri.parse('http://127.0.0.1:9')),
      )..start();
      await sent(capture);
      capture.controller.text = 'no signal';
      capture.done();
      await sent(capture);
      expect(capture.sendStatus, '1 waiting · offline');
      expect(capture.message, isEmpty);
      capture.dispose();
    });

    test('a refused send says why at the foot of the page', () async {
      github.answerEverything = (401, 'Bad credentials');
      final capture = session()..start();
      await sent(capture);
      expect(capture.sendStatus, 'send failed');
      expect(capture.message, isNotEmpty);
      capture.dispose();
    });
  });

  group('screens', () {
    Future<void> settle(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(done(), isTrue);
      await tester.pump(); // show what the last step changed
    }

    testWidgets('pairing leads to the page, and Done sends what was written', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final capture = session()..start();
      await tester.pumpWidget(CaptureApp(session: capture));
      expect(find.text('Scan the pairing code'), findsOneWidget);
      expect(find.text('Use a pairing file'), findsOneWidget);
      expect(find.text('not paired'), findsOneWidget);

      phone.pairingCode = pairingCode;
      await tester.tap(find.text('Scan the pairing code'));
      await settle(tester, () => capture.sendStatus.startsWith('all sent'));
      expect(find.text('Write'), findsOneWidget);
      expect(find.text('Begin anywhere.'), findsOneWidget);
      expect(find.text('What surprised you today?'), findsOneWidget);
      expect(find.text('took meds'), findsOneWidget);
      expect(find.textContaining('finding where you are'), findsOneWidget);

      phone.currentPage.add(_gps(9));
      await tester.pump();
      expect(find.textContaining('40.0150, −105.2700 · GPS ±9 m'), findsOneWidget);

      await tester.enterText(find.byType(EditableText), 'from the phone');
      await tester.pump();
      expect(find.text('3 words'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pump();
      expect(find.text('Begin anywhere.'), findsOneWidget);
      await settle(tester, () => capture.sendStatus.startsWith('all sent'));

      await tester.runAsync(() async {
        expect((await onTheComputer()).single.body, 'from the phone');
      });
      await tester.pumpWidget(const SizedBox());
      capture.dispose();
    });
  });
}
