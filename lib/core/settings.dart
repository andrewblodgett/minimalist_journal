/// Appearance settings, stored as plaintext `settings.json` in the journal so they
/// sync (and so the phone can match the computer).
///
/// Nothing here is secret, and every value is clamped to a readable range on load,
/// so a hand-edited or corrupted file can never make the journal unreadable.
library;

import 'dart:convert';
import 'dart:io';

import 'files.dart';
import 'themes.dart';

const settingsFile = 'settings.json';

const defaultTextFont = 'IM Fell Great Primer';
const defaultInterfaceFont = 'Newsreader';
const defaultFiguresFont = 'Monaspace Xenon';

/// (minimum, maximum) for each numeric setting.
const ranges = <String, (num, num)>{
  'text_size': (14, 32),
  'line_height': (1.3, 1.9),
  'column_width': (35, 120),
  'frost_opacity': (0.5, 0.95),
};

class Settings {
  const Settings({
    this.textFont = defaultTextFont,
    this.interfaceFont = defaultInterfaceFont,
    this.figuresFont = defaultFiguresFont,
    this.textSize = 20,
    this.lineHeight = 1.55,
    this.columnWidth = 65,
    this.theme = defaultTheme,
    this.frost = true,
    this.frostOpacity = 0.78,
    this.checkSpelling = true,
    this.suggestWords = true,
    this.searchByMeaning = true,
    this.fadeTopBar = true,
    this.typewriter = false,
  });

  /// Entries, entry dates and page headings.
  final String textFont;

  /// The top bar, labels, buttons, lists.
  final String interfaceFont;

  /// Numbers on the Numbers page, times and counts: where alignment matters.
  final String figuresFont;

  final int textSize;
  final double lineHeight;

  /// Characters per line of entry text.
  final int columnWidth;
  final String theme;

  /// Let the desktop show through, blurred, where the compositor supports it.
  final bool frost;

  /// How opaque the window stays when frosted (1 would hide the desktop).
  final double frostOpacity;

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

  Theme get colors => themes[theme] ?? themes[defaultTheme]!;

  Settings copyWith({
    String? textFont,
    String? interfaceFont,
    String? figuresFont,
    int? textSize,
    double? lineHeight,
    int? columnWidth,
    String? theme,
    bool? frost,
    double? frostOpacity,
    bool? checkSpelling,
    bool? suggestWords,
    bool? searchByMeaning,
    bool? fadeTopBar,
    bool? typewriter,
  }) => Settings(
    textFont: textFont ?? this.textFont,
    interfaceFont: interfaceFont ?? this.interfaceFont,
    figuresFont: figuresFont ?? this.figuresFont,
    textSize: textSize ?? this.textSize,
    lineHeight: lineHeight ?? this.lineHeight,
    columnWidth: columnWidth ?? this.columnWidth,
    theme: theme ?? this.theme,
    frost: frost ?? this.frost,
    frostOpacity: frostOpacity ?? this.frostOpacity,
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
      interfaceFont: interfaceFont,
      figuresFont: figuresFont,
      textSize: clamp('text_size', textSize).round(),
      lineHeight: round2(clamp('line_height', lineHeight)),
      columnWidth: clamp('column_width', columnWidth).round(),
      theme: themes.containsKey(theme) ? theme : defaultTheme,
      frost: frost,
      frostOpacity: round2(clamp('frost_opacity', frostOpacity)),
      checkSpelling: checkSpelling,
      suggestWords: suggestWords,
      searchByMeaning: searchByMeaning,
      fadeTopBar: fadeTopBar,
      typewriter: typewriter,
    );
  }

  const Settings._unchecked({
    required this.textFont,
    required this.interfaceFont,
    required this.figuresFont,
    required this.textSize,
    required this.lineHeight,
    required this.columnWidth,
    required this.theme,
    required this.frost,
    required this.frostOpacity,
    required this.checkSpelling,
    required this.suggestWords,
    required this.searchByMeaning,
    required this.fadeTopBar,
    required this.typewriter,
  });

  Map<String, Object> toJson() => {
    'text_font': textFont,
    'interface_font': interfaceFont,
    'figures_font': figuresFont,
    'text_size': textSize,
    'line_height': lineHeight,
    'column_width': columnWidth,
    'theme': theme,
    'frost': frost,
    'frost_opacity': frostOpacity,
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
      interfaceFont: read('interface_font', defaults.interfaceFont),
      figuresFont: read('figures_font', read('detail_font', defaults.figuresFont)),
      textSize: read('text_size', defaults.textSize),
      lineHeight: read('line_height', defaults.lineHeight),
      columnWidth: read('column_width', defaults.columnWidth),
      theme: read('theme', defaults.theme),
      frost: read('frost', defaults.frost),
      frostOpacity: read('frost_opacity', defaults.frostOpacity),
      checkSpelling: read('check_spelling', defaults.checkSpelling),
      suggestWords: read('suggest_words', defaults.suggestWords),
      searchByMeaning: read('search_by_meaning', defaults.searchByMeaning),
      fadeTopBar: read('fade_top_bar', defaults.fadeTopBar),
      typewriter: read('typewriter_scrolling', defaults.typewriter),
    ).clamped();
  }
}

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
