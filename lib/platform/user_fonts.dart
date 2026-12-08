/// Fonts you add yourself: .ttf or .otf files dropped in the fonts folder
/// (Settings → About shows where). Each family is named after its files:
/// `Lora-Regular.ttf` and `Lora-Italic.ttf` together make "Lora".
library;

import 'dart:io';

import 'package:flutter/services.dart';

/// Load every font in [folder] and answer the family names, sorted.
Future<List<String>> loadUserFonts(String folder) async {
  final directory = Directory(folder);
  if (!directory.existsSync()) return const [];
  final byFamily = <String, List<File>>{};
  for (final file in directory.listSync().whereType<File>()) {
    final name = file.uri.pathSegments.last;
    final extension = name.length > 4 ? name.substring(name.length - 4).toLowerCase() : '';
    if (extension != '.ttf' && extension != '.otf') continue;
    final family = name.substring(0, name.length - 4).split('-').first.replaceAll('_', ' ').trim();
    if (family.isNotEmpty) byFamily.putIfAbsent(family, () => []).add(file);
  }
  final loaded = <String>[];
  for (final MapEntry(key: family, value: files) in byFamily.entries) {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    try {
      await loader.load();
      loaded.add(family);
    } on Exception {
      continue; // not a font after all
    }
  }
  return loaded..sort();
}
