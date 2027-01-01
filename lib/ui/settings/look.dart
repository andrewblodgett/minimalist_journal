/// How the journal looks: the interface, and the text you write.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/fonts.dart';
import '../../core/settings.dart';
import '../app_state.dart';
import '../shell.dart';

class JournalLookSection extends StatelessWidget {
  const JournalLookSection({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final journal = app.journal;
    return LookSection(
      settings: journal.settings.look,
      desktop: app.desktop.theme,
      fonts: [...fontChoices[FontRole.interface]!, ...app.userFonts],
      onChanged: (look) => journal.changeSettings(journal.settings.copyWith(look: look)),
      more: const [SettingNote('Ctrl+K Ctrl+T previews each theme as you move through them.')],
    );
  }
}

class TextSection extends StatelessWidget {
  const TextSection({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final journal = app.journal;
    final settings = journal.settings;
    void change(Settings changed) => journal.changeSettings(changed);
    Widget fonts(FontRole role, String chosen, ValueChanged<String> onChoose) => Choices<String>(
      options: [
        for (final family in [...fontChoices[role]!, ...app.userFonts]) (family, family),
      ],
      chosen: chosen,
      onChoose: onChoose,
      styleOf: (family) =>
          TextStyle(fontFamily: family, fontFamilyFallback: extendedFamilies(family)),
    );
    return SettingSection(
      SettingsSection.text.title,
      children: [
        SettingRow(
          label: 'Writing',
          note: 'Entries, their dates, and page headings.',
          below: true,
          child: fonts(
            FontRole.text,
            settings.textFont,
            (family) => change(settings.copyWith(textFont: family)),
          ),
        ),
        SettingRow(
          label: 'Figures',
          note: 'Numbers that line up in columns: counts, times, keys.',
          below: true,
          child: fonts(
            FontRole.figures,
            settings.figuresFont,
            (family) => change(settings.copyWith(figuresFont: family)),
          ),
        ),
        SettingRow(
          label: 'Text size',
          note: 'Ctrl+= and Ctrl+- change it from anywhere.',
          child: Stepper(
            value: settings.textSize,
            step: 1,
            min: ranges['text_size']!.$1,
            max: ranges['text_size']!.$2,
            onChanged: (size) => change(settings.copyWith(textSize: size.round())),
          ),
        ),
        SettingRow(
          label: 'Line height',
          child: Stepper(
            value: settings.lineHeight,
            step: 0.05,
            min: ranges['line_height']!.$1,
            max: ranges['line_height']!.$2,
            format: (n) => n.toStringAsFixed(2),
            onChanged: (height) => change(settings.copyWith(lineHeight: height.toDouble())),
          ),
        ),
        SettingRow(
          label: 'Column width',
          note:
              'Characters per line of entry text, shared by Numbers and Settings. '
              "Or drag the column's right edge.",
          child: Stepper(
            value: settings.columnWidth,
            step: 5,
            min: ranges['column_width']!.$1,
            max: ranges['column_width']!.$2,
            onChanged: (width) => change(settings.copyWith(columnWidth: width.round())),
          ),
        ),
      ],
    );
  }
}
