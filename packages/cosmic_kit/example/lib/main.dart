/// The gallery: every part of cosmic_kit in one window, to see a change to any
/// of them at once, on your own desktop's theme.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import 'gallery.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(Gallery(window: AppWindow(), desktop: DesktopThemeWatcher.standard()));
}
