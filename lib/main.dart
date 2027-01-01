/// On Linux, the journal. On Android, the phone app, which can only add entries.
library;

import 'dart:io';

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'core/capture.dart';
import 'core/config.dart';
import 'platform/phone.dart';
import 'platform/user_fonts.dart';
import 'ui/app.dart';
import 'ui/app_state.dart';
import 'ui/capture/capture_app.dart';
import 'ui/capture/capture_session.dart';
import 'ui/editor_session.dart';
import 'ui/journal.dart';
import 'ui/meaning_search.dart';
import 'ui/shell.dart';
import 'ui/writing_aids.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final bundledPrompts = await rootBundle.loadString('assets/prompts.txt');
  if (Platform.isAndroid) {
    await _startPhone(bundledPrompts);
  } else {
    await _startComputer(bundledPrompts);
  }
}

Future<void> _startComputer(String bundledPrompts) async {
  final places = Places.linux();
  final journal = Journal(places: places, bundledPrompts: bundledPrompts);
  final words = WordKnowledge(journal, lexicon: WordKnowledge.loadBundled());
  final app = AppState(
    journal: journal,
    editor: EditorSession(journal, words: words),
    shell: Shell(sidebarPinned: journal.config.sidebarPinned),
    window: AppWindow(),
    desktop: DesktopThemeWatcher.standard(),
    meaning: MeaningSearch(journal, modelFolder: MeaningSearch.bundledFolder()),
    userFonts: await loadUserFonts(places.userFonts),
  );
  await CosmicApp.prepare(
    window: app.window,
    desktop: app.desktop,
    settings: journal.settings.look,
  );
  runApp(JournalApp(app: app));
  await app.start();
}

Future<void> _startPhone(String bundledPrompts) async {
  final folder = await AndroidPhone.storageFolder();
  final session = CaptureSession(
    store: CaptureStore('$folder/capture'),
    phone: const AndroidPhone(),
    bundledPrompts: bundledPrompts,
  )..start();
  runApp(CaptureApp(session: session));
  await session.placeNamer.load();
}
