import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'core/config.dart';
import 'platform/user_fonts.dart';
import 'platform/window.dart';
import 'ui/app.dart';
import 'ui/app_state.dart';
import 'ui/editor_session.dart';
import 'ui/journal.dart';
import 'ui/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final places = Places.linux();
  final journal = Journal(
    places: places,
    bundledPrompts: await rootBundle.loadString('assets/prompts.txt'),
  );
  final app = AppState(
    journal: journal,
    editor: EditorSession(journal),
    shell: Shell(),
    window: AppWindow(),
    userFonts: await loadUserFonts(places.userFonts),
  );
  runApp(JournalApp(app: app));
  await app.start();
}
