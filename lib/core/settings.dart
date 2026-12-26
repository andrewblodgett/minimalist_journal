/// Appearance settings, stored as plaintext `settings.json` in the journal so they
/// sync (and so the phone can match the computer).
///
/// Nothing here is secret, and every value is clamped to a readable range on load,
/// so a hand-edited or corrupted file can never make the journal unreadable.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cosmic_kit/cosmic_kit.dart';

import 'files.dart';

const settingsFile = 'settings.json';

const defaultTextFont = 'IM Fell Great Primer';
const defaultFiguresFont = 'Monaspace Xenon';

/// How the interface looks until you change it: COSMIC's, else the journal's
/// own colors and font.
const defaultLook = LookSettings(
  interfaceSize: 15,
  glassOpacity: 0.78,
  interfaceFont: 'Newsreader',
);

/// (minimum, maximum) for each numeric setting.
const ranges = <String, (num, num)>{
  'text_size': (14, 32),
  'line_height': (1.3, 1.9),
  'column_width': (35, 120),
};

class Settings {
  const Settings({
    this.textFont = defaultTextFont,
    this.figuresFont = defaultFiguresFont,
    this.textSize = 20,
    this.lineHeight = 1.55,
    this.columnWidth = 65,
    this.look = defaultLook,
    this.checkSpelling = true,
    this.suggestWords = true,
    this.searchByMeaning = true,
    this.fadeTopBar = true,
    this.typewriter = false,
  });

  /// Entries, entry dates and page headings.
  final String textFont;

  /// Numbers on the Numbers page, times and counts: where alignment matters.
  final String figuresFont;

  final int textSize;
  final double lineHeight;

  /// Characters per line of entry text.
  final int columnWidth;

  /// The interface: colors, glass, font, size and density.
  final LookSettings look;

  /// Underline words that look misspelled, and fix the plain slips as you type.
  final bool checkSpelling;

  /// Offer the rest of a word, or a phrase you often write, to take with Tab.
  final bool suggestWords;

  /// Sidebar search also lists entries close in meaning (lib/core/meaning.dart).
  final bool searchByMeaning;

  /// Fade the top bar while you type, as the sidebar and footer do.
  final bool fadeTopBar;

  /// Keep the line you are typing at one height in the window, scrolling the
  /// text up past it, rather than letting it sink to the bottom.
  final bool typewriter;

  Settings copyWith({
    String? textFont,
    String? figuresFont,
    int? textSize,
    double? lineHeight,
    int? columnWidth,
    LookSettings? look,
    bool? checkSpelling,
    bool? suggestWords,
    bool? searchByMeaning,
    bool? fadeTopBar,
    bool? typewriter,
  }) => Settings(
    textFont: textFont ?? this.textFont,
    figuresFont: figuresFont ?? this.figuresFont,
    textSize: textSize ?? this.textSize,
    lineHeight: lineHeight ?? this.lineHeight,
    columnWidth: columnWidth ?? this.columnWidth,
    look: look ?? this.look,
    checkSpelling: checkSpelling ?? this.checkSpelling,
    suggestWords: suggestWords ?? this.suggestWords,
    searchByMeaning: searchByMeaning ?? this.searchByMeaning,
    fadeTopBar: fadeTopBar ?? this.fadeTopBar,
    typewriter: typewriter ?? this.typewriter,
  ).clamped();

  Settings clamped() {
    num clamp(String name, num value) {
      final (low, high) = ranges[name]!;
      return value < low ? low : (value > high ? high : value);
    }

    double round2(num value) => (value * 100).round() / 100;
    return Settings._unchecked(
      textFont: textFont,
      figuresFont: figuresFont,
      textSize: clamp('text_size', textSize).round(),
      lineHeight: round2(clamp('line_height', lineHeight)),
      columnWidth: clamp('column_width', columnWidth).round(),
      look: look,
      checkSpelling: checkSpelling,
      suggestWords: suggestWords,
      searchByMeaning: searchByMeaning,
      fadeTopBar: fadeTopBar,
      typewriter: typewriter,
    );
  }

  const Settings._unchecked({
    required this.textFont,
    required this.figuresFont,
    required this.textSize,
    required this.lineHeight,
    required this.columnWidth,
    required this.look,
    required this.checkSpelling,
    required this.suggestWords,
    required this.searchByMeaning,
    required this.fadeTopBar,
    required this.typewriter,
  });

  Map<String, Object> toJson() => {
    'text_font': textFont,
    'figures_font': figuresFont,
    'text_size': textSize,
    'line_height': lineHeight,
    'column_width': columnWidth,
    'look': look.toJson(),
    'check_spelling': checkSpelling,
    'suggest_words': suggestWords,
    'search_by_meaning': searchByMeaning,
    'fade_top_bar': fadeTopBar,
    'typewriter_scrolling': typewriter,
  };

  /// Reads both this app's file and the Python app's (whose `detail_font` was a
  /// monospace font used for every label; it becomes the figures font).
  static Settings fromJson(Map<String, Object?> record) {
    const defaults = Settings();
    T read<T>(String key, T fallback) {
      final value = record[key];
      if (value is T) return value;
      if (fallback is double && value is num) return value.toDouble() as T;
      if (fallback is int && value is num) return value.round() as T;
      return fallback;
    }

    return Settings(
      textFont: read('text_font', defaults.textFont),
      figuresFont: read('figures_font', read('detail_font', defaults.figuresFont)),
      textSize: read('text_size', defaults.textSize),
      lineHeight: read('line_height', defaults.lineHeight),
      columnWidth: read('column_width', defaults.columnWidth),
      look: LookSettings.fromJson(record['look'], defaults: _olderLook(record)),
      checkSpelling: read('check_spelling', defaults.checkSpelling),
      suggestWords: read('suggest_words', defaults.suggestWords),
      searchByMeaning: read('search_by_meaning', defaults.searchByMeaning),
      fadeTopBar: read('fade_top_bar', defaults.fadeTopBar),
      typewriter: read('typewriter_scrolling', defaults.typewriter),
    ).clamped();
  }
}

/// The look as the journal saved it before it shared cosmic_kit's settings, so
/// that a theme you had chosen is still there when you turn from COSMIC's.
LookSettings _olderLook(Map<String, Object?> record) => LookSettings.fromJson({
  'theme': record['theme'],
  'interfaceFont': record['interface_font'],
  'glass': record['frost'],
  // It could be any amount then, and is one of a few steps now.
  if (record['frost_opacity'] case final num opacity)
    'glassOpacity': glassOpacities.reduce(
      (a, b) => (a - opacity).abs() <= (b - opacity).abs() ? a : b,
    ),
}, defaults: defaultLook);

Settings loadSettings(String vaultRoot) {
  try {
    final record = jsonDecode(File('$vaultRoot/$settingsFile').readAsStringSync());
    return record is Map<String, Object?> ? Settings.fromJson(record) : const Settings();
  } on FileSystemException {
    return const Settings();
  } on FormatException {
    return const Settings();
  }
}

void saveSettings(String vaultRoot, Settings settings) => writeAtomicString(
  '$vaultRoot/$settingsFile',
  const JsonEncoder.withIndent('  ').convert(settings.clamped().toJson()),
);
