/// The desktop app on a journal in a temporary folder, for widget tests, and
/// ways to press keys on it.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal/core/config.dart';
import 'package:journal/core/crypto.dart' as crypto;
import 'package:journal/core/entry.dart';
import 'package:journal/core/forms.dart';
import 'package:journal/core/moment.dart';
import 'package:journal/core/safetensors.dart';
import 'package:journal/core/vault.dart';
import 'package:journal/core/words.dart';
import 'package:journal/platform/window.dart';
import 'package:journal/ui/app.dart';
import 'package:journal/ui/app_state.dart';
import 'package:journal/ui/editor_session.dart';
import 'package:journal/ui/journal.dart';
import 'package:journal/ui/keys.dart';
import 'package:journal/ui/meaning_search.dart';
import 'package:journal/ui/shell.dart';
import 'package:journal/ui/writing_aids.dart';

/// Small Argon2id parameters keep tests quick; the format is the same.
final quickKdf = crypto.KdfParams(
  salt: crypto.randomBytes(16),
  memoryKib: 256,
  iterations: 1,
  lanes: 1,
);

const passphrase = 'correct horse';

/// The bundled word list, read once for all the tests in a file.
final bundledLexicon = Lexicon.parse(File('assets/words/english.txt').readAsStringSync());

/// The desktop app on a journal in a temporary folder (or on no journal at
/// all, as at first launch), shown in a 1200 × 800 window. The journal holds
/// [entries] (one about a river, unless given) and [form]. With [writingAids]
/// the editor checks spelling and suggests words, learning from the entries
/// at once rather than in the background. With [meaningModel] the app
/// searches by meaning with that stand-in for the model; the test must call
/// [stopMeaning] before it ends. The editor tells the time by [clock], and new
/// pages are stamped with [whereAmI]'s answer.
Future<AppState> showApp(
  WidgetTester tester, {
  bool journalExists = true,
  List<Entry>? entries,
  TrackerForm form = const TrackerForm(),
  bool writingAids = false,
  String syncRepo = '',
  Embedding? meaningModel,
  DateTime Function() clock = DateTime.now,
  Future<Location?> Function() whereAmI = _nowhere,
}) async {
  final folder = Directory.systemTemp.createTempSync('journal-ui-');
  addTearDown(() => folder.deleteSync(recursive: true));
  final places = Places(
    data: folder.path,
    config: '${folder.path}/config',
    cache: '${folder.path}/cache',
  );
  if (syncRepo.isNotEmpty) saveConfig(places, Config(syncRepo: syncRepo));
  if (journalExists) {
    await tester.runAsync(() async {
      final root = '${folder.path}/vault';
      final vault = await Vault.create(root, passphrase, kdf: quickKdf);
      for (final entry in entries ?? [Entry.create(body: 'An entry about the river.')]) {
        vault.save(entry);
      }
      saveForm(root, formsKeyFromSeed(vault.seed), form);
    });
  }
  final journal = Journal(
    places: places,
    bundledPrompts: 'What happened today?\n',
    environment: {if (syncRepo.isNotEmpty) tokenVariable: syncToken},
    whereAmI: whereAmI,
  );
  final words = writingAids
      ? WordKnowledge(
          journal,
          lexicon: Future.value(bundledLexicon),
          learn: (texts) async => Usage.learn(texts),
        )
      : null;
  final app = AppState(
    journal: journal,
    editor: EditorSession(journal, words: words, clock: clock),
    shell: Shell(),
    window: AppWindow(),
    meaning: meaningModel == null
        ? null
        : MeaningSearch(
            journal,
            modelFolder: standInModelFolder('${folder.path}/search-model'),
            startWorker: (_) async => meaningModel,
          ),
  );
  tester.view
    ..physicalSize = const Size(1200, 800)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(JournalApp(app: app));
  await tester.pump();
  return app;
}

Future<Location?> _nowhere() async => null;

/// An entry started [ago], for the journal [showApp] opens.
Entry startedAgo(Duration ago, String body, {Map<String, Object?>? trackers}) {
  final now = DateTime.now();
  return Entry.create(
    body: body,
    at: Moment(now.subtract(ago), now.timeZoneOffset),
    trackers: trackers,
  );
}

Future<void> unlock(WidgetTester tester, AppState app) async {
  await tester.runAsync(() => app.journal.unlock(passphrase));
  await tester.pump();
}

/// A model folder holding only a name, which is all MeaningSearch reads
/// before it starts the model; the stand-in does the rest.
String standInModelFolder(String folder) {
  final file = File('$folder/model.safetensors')..createSync(recursive: true);
  file.writeAsBytesSync(const Safetensors({}, metadata: {'source': 'stand-in'}).writeCompact());
  return folder;
}

/// Wait (for real) until search by meaning has read every entry.
Future<void> settleMeaning(WidgetTester tester, MeaningSearch meaning) async {
  await tester.runAsync(() async {
    for (var waited = 0; !meaning.ready || meaning.indexing; waited++) {
      if (waited > 400) fail('search by meaning never settled: ${meaning.status}');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  });
  await tester.pump();
}

/// Stop search by meaning's timers, which would outlive the test.
void stopMeaning(AppState app) => app.meaning?.dispose();

/// The token a journal made with a sync repository finds in its environment.
const syncToken = 'github_pat_for_the_tests';

/// Press [stroke] as a person would: modifiers down, the key, modifiers up.
Future<void> press(WidgetTester tester, Keystroke stroke) async {
  final modifiers = [
    if (stroke.control) LogicalKeyboardKey.controlLeft,
    if (stroke.shift) LogicalKeyboardKey.shiftLeft,
    if (stroke.alt) LogicalKeyboardKey.altLeft,
  ];
  for (final modifier in modifiers) {
    await tester.sendKeyDownEvent(modifier);
  }
  await tester.sendKeyEvent(stroke.key);
  for (final modifier in modifiers.reversed) {
    await tester.sendKeyUpEvent(modifier);
  }
  await tester.pump();
}

Future<void> pressBinding(WidgetTester tester, Binding binding) async {
  await press(tester, binding.first);
  if (binding.second != null) await press(tester, binding.second!);
}

/// Type [text] into the editor at the caret, a character at a time, as the
/// keyboard would.
Future<void> typeInEditor(WidgetTester tester, AppState app, String text) async {
  for (final character in text.split('')) {
    final value = app.editor.controller.value;
    final at = value.selection.baseOffset;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: value.text.replaceRange(at, at, character),
        selection: TextSelection.collapsed(offset: at + 1),
      ),
    );
    await tester.pump();
  }
}
