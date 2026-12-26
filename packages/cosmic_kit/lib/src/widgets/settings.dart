/// The rows of a settings page, and the ones every app has: how it looks.
library;

import 'package:flutter/widgets.dart';

import '../desktop/cosmic_theme.dart';
import '../look/look.dart';
import '../look/look_settings.dart';
import '../look/named_themes.dart';
import 'choices.dart';

/// Every setting in [LookSettings]. While the look is COSMIC's, only the ones
/// that still do something show.
class LookChoices extends StatelessWidget {
  const LookChoices({
    super.key,
    required this.settings,
    required this.desktop,
    required this.onChanged,
    this.fonts = const [],
  });

  final LookSettings settings;
  final DesktopTheme desktop;
  final ValueChanged<LookSettings> onChanged;

  /// The font families the app bundles, offered beside the desktop's own.
  final List<String> fonts;

  static const _onOff = [(true, 'On'), (false, 'Off')];

  static const _sourceNames = {
    LookSource.cosmic: 'COSMIC',
    LookSource.lightOrDark: 'Light or dark',
    LookSource.oneTheme: 'One theme',
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ChoiceRow<LookSource>(
        label: 'Follow',
        options: [for (final source in LookSource.values) (source, _sourceNames[source]!)],
        chosen: settings.source,
        onChoose: (source) => onChanged(settings.copyWith(source: source)),
        note: _sourceNote,
      ),
      if (!settings.followsCosmic(desktop)) ..._ownLook(),
      ChoiceRow<double>(
        label: 'Interface size',
        options: [for (final size in interfaceSizes) (size, '${size.round()}')],
        chosen: settings.interfaceSize,
        onChoose: (size) => onChanged(settings.copyWith(interfaceSize: size)),
      ),
    ],
  );

  String get _sourceNote => switch (settings.source) {
    LookSource.cosmic when desktop.colors == null =>
      'COSMIC’s theme was not found, so this is a light or dark theme, as your desktop is.',
    LookSource.cosmic => 'Colors, glass, font and density are the ones in COSMIC’s settings.',
    LookSource.lightOrDark =>
      'A light theme while your desktop is light, a dark one while it is dark.',
    LookSource.oneTheme => 'The same theme, whatever your desktop does.',
  };

  List<Widget> _ownLook() => [
    if (settings.source == LookSource.oneTheme)
      _themeRow(
        'Theme',
        settings.theme,
        (theme) => settings.copyWith(theme: theme),
        where: (_) => true,
      )
    else ...[
      _themeRow(
        'Light theme',
        settings.lightTheme,
        (theme) => settings.copyWith(lightTheme: theme),
        where: (theme) => !theme.isDark,
      ),
      _themeRow(
        'Dark theme',
        settings.darkTheme,
        (theme) => settings.copyWith(darkTheme: theme),
        where: (theme) => theme.isDark,
      ),
    ],
    Builder(
      builder: (context) {
        final theme = namedThemes[Look.of(context).colors.name];
        return ChoiceRow<String>(
          label: 'Accent',
          options: [
            for (final MapEntry(key: name, value: accent) in accents.entries)
              // COSMIC's, only where there is one to take.
              if (name != desktopAccentName || desktop.accent != null || settings.accent == name)
                (name, accent.label),
          ],
          chosen: settings.accent,
          onChoose: (accent) => onChanged(settings.copyWith(accent: accent)),
          styleOf: (accent) =>
              TextStyle(color: theme?.accentOn(accent, desktopAccent: desktop.accent)),
          note: 'For links, the page showing and the choices made here.',
        );
      },
    ),
    ChoiceRow<bool>(
      label: 'Frosted glass',
      options: _onOff,
      chosen: settings.glass,
      onChoose: (glass) => onChanged(settings.copyWith(glass: glass)),
      note: 'The desktop shows through, blurred, where your desktop supports it.',
    ),
    if (settings.glass)
      ChoiceRow<double>(
        label: 'Glass',
        options: [for (final opacity in glassOpacities) (opacity, '${(opacity * 100).round()}%')],
        chosen: settings.glassOpacity,
        onChoose: (opacity) => onChanged(settings.copyWith(glassOpacity: opacity)),
        note: 'How much of the theme’s color covers the desktop.',
      ),
    ChoiceRow<String>(
      label: 'Interface font',
      options: [
        for (final font in [...fonts, systemFont]) (font, font),
      ],
      chosen: settings.interfaceFont,
      onChoose: (font) => onChanged(settings.copyWith(interfaceFont: font)),
      // Only the family: the color is the choice's, like every other option's.
      // "sans-serif" is how fontconfig names the desktop's own font.
      styleOf: (font) => TextStyle(fontFamily: font == systemFont ? 'sans-serif' : font),
      note: 'System is your desktop’s own font.',
    ),
    ChoiceRow<Density>(
      label: 'Density',
      options: const [
        (Density.compact, 'Compact'),
        (Density.standard, 'Comfortable'),
        (Density.spacious, 'Roomy'),
      ],
      chosen: settings.density,
      onChoose: (density) => onChanged(settings.copyWith(density: density)),
      note: 'How close together rows in lists are.',
    ),
  ];

  Widget _themeRow(
    String label,
    String chosen,
    LookSettings Function(String theme) change, {
    required bool Function(NamedTheme) where,
  }) => ChoiceRow<String>(
    label: label,
    options: [
      for (final theme in namedThemes.values)
        if (where(theme)) (theme.name, theme.label),
    ],
    chosen: chosen,
    onChoose: (theme) => onChanged(change(theme)),
  );
}

/// A setting's name on the left, what it is set to on the right.
class SettingRow extends StatelessWidget {
  const SettingRow({super.key, required this.label, required this.child, this.note});

  final String label;
  final Widget child;
  final String? note;

  static const _labelWidth = 170.0;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _labelWidth,
            child: Text(label, style: look.type.text),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                child,
                if (note case final note?)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(note, style: look.type.small.copyWith(color: look.colors.faint)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A setting chosen from a few words (see [Choices]).
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.label,
    required this.options,
    required this.chosen,
    required this.onChoose,
    this.note,
    this.styleOf,
  });

  final String label;
  final List<(T, String)> options;

  /// Each option's own look, to show what it does (a font in that font).
  final TextStyle Function(T)? styleOf;
  final T chosen;
  final void Function(T) onChoose;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return SettingRow(
      label: label,
      note: note,
      child: Choices<T>(options: options, chosen: chosen, onChoose: onChoose, styleOf: styleOf),
    );
  }
}
