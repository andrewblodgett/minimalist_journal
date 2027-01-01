/// The rows of a settings page, and the ones every app has: how it looks.
library;

import 'package:flutter/widgets.dart';

import '../desktop/cosmic_theme.dart';
import '../look/look.dart';
import '../look/look_settings.dart';
import '../look/named_themes.dart';
import 'choices.dart';
import 'dropdown.dart';
import 'surfaces.dart';
import 'text.dart';

/// The section with every setting in [LookSettings]. While the look is COSMIC's,
/// only the ones that still do something show.
class LookSection extends StatelessWidget {
  const LookSection({
    super.key,
    required this.settings,
    required this.desktop,
    required this.onChanged,
    this.fonts = const [],
    this.more = const [],
  });

  final LookSettings settings;
  final DesktopTheme desktop;
  final ValueChanged<LookSettings> onChanged;

  /// The font families the app bundles, offered beside the desktop's own.
  final List<String> fonts;

  /// Rows of the app's own, below the rest.
  final List<Widget> more;

  static const _sourceNames = {
    LookSource.cosmic: 'COSMIC',
    LookSource.lightOrDark: 'Light or dark',
    LookSource.oneTheme: 'One theme',
  };

  @override
  Widget build(BuildContext context) => SettingSection(
    'Look',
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
        options: [
          for (final size in interfaceSizes)
            (size, size == desktopSize ? 'Normal' : '${size.round()}'),
        ],
        chosen: settings.interfaceSize,
        onChoose: (size) => onChanged(settings.copyWith(interfaceSize: size)),
      ),
      ...more,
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
    ToggleRow(
      label: 'Frosted glass',
      value: settings.glass,
      onChanged: (glass) => onChanged(settings.copyWith(glass: glass)),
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
    DropdownRow<String>(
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
  }) => DropdownRow<String>(
    label: label,
    options: [
      for (final theme in namedThemes.values)
        if (where(theme)) (theme.name, theme.label),
    ],
    chosen: chosen,
    onChoose: (theme) => onChanged(change(theme)),
  );
}

/// A group of settings: its name over a card, with a line between its rows.
class SettingSection extends StatelessWidget {
  const SettingSection(this.title, {super.key, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final density = look.density;
    return Padding(
      padding: EdgeInsets.only(top: density.large),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionTitle(title),
          const SizedBox(height: 8),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, child) in children.indexed) ...[
                  if (index > 0) const Hairline(),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: density.medium,
                      vertical: density.extraSmall,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: _rowHeight),
                      child: Align(alignment: Alignment.centerLeft, heightFactor: 1, child: child),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static const _rowHeight = 32.0;
}

/// A setting: its name and a line about it, with its control at the right, or
/// underneath when [below] (for wide ones).
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.label,
    required this.child,
    this.note,
    this.below = false,
  });

  final String label;
  final Widget child;
  final String? note;
  final bool below;

  /// How much of the row its control may take.
  static const _controlShare = 0.62;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: look.type.text),
        if (note case final note?) Text(note, style: look.type.small),
      ],
    );
    if (below) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: look.density.small,
        children: [words, child],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        spacing: look.density.medium,
        children: [
          Expanded(child: words),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * _controlShare),
            child: child,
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
    this.below = false,
  });

  final String label;
  final List<(T, String)> options;

  /// Each option's own look, to show what it does (a font in that font).
  final TextStyle Function(T)? styleOf;
  final T chosen;
  final void Function(T) onChoose;
  final String? note;

  /// For many options: under the label, with the row's whole width.
  final bool below;

  @override
  Widget build(BuildContext context) => SettingRow(
    label: label,
    note: note,
    below: below,
    child: Choices<T>(
      options: options,
      chosen: chosen,
      onChoose: onChoose,
      styleOf: styleOf,
      alignment: below ? WrapAlignment.start : WrapAlignment.end,
    ),
  );
}

/// A setting chosen from many (see [Dropdown]).
class DropdownRow<T> extends StatelessWidget {
  const DropdownRow({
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
  final T chosen;
  final void Function(T) onChoose;
  final String? note;

  /// Each option's own look, to show what it does (a font in that font).
  final TextStyle Function(T)? styleOf;

  @override
  Widget build(BuildContext context) => SettingRow(
    label: label,
    note: note,
    child: Dropdown<T>(options: options, chosen: chosen, onChoose: onChoose, styleOf: styleOf),
  );
}

/// A setting that is on or off.
class ToggleRow extends StatelessWidget {
  const ToggleRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.note,
  });

  final String label;
  final bool value;

  /// Null while it cannot be changed.
  final ValueChanged<bool>? onChanged;
  final String? note;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    // So that a screen reader names the switch.
    child: SettingRow(
      label: label,
      note: note,
      child: Toggle(value: value, onChanged: onChanged),
    ),
  );
}

/// In a [SettingSection]: a line of explanation, or the result of an action.
class SettingNote extends StatelessWidget {
  const SettingNote(this.text, {super.key, this.isResult = false});

  final String text;

  /// Errors and results are in ink rather than the detail color.
  final bool isResult;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Text(text, style: look.type.small.copyWith(color: isResult ? look.colors.ink : null));
  }
}

/// In a [SettingSection]: things that belong together, one under another with no line
/// between, such as fields and the button that acts on them.
class SettingGroup extends StatelessWidget {
  const SettingGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: Look.of(context).density.small,
    children: children,
  );
}
