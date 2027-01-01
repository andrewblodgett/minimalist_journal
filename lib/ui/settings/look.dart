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
    Widget fonts(
      String label,
      String note,
      FontRole role,
      String chosen,
      ValueChanged<String> onChoose,
    ) => DropdownRow<String>(
      label: label,
      note: note,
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
        fonts(
          'Writing',
          'Entries, their dates, and page headings.',
          FontRole.text,
          settings.textFont,
          (family) => change(settings.copyWith(textFont: family)),
        ),
        fonts(
          'Figures',
          'Numbers that line up in columns: counts, times, keys.',
          FontRole.figures,
          settings.figuresFont,
          (family) => change(settings.copyWith(figuresFont: family)),
        ),
        SettingRow(
          label: 'Text size',
          note: 'Ctrl+= and Ctrl+- change it from anywhere.',
          child: Stepper(
            value: settings.textSize,
            step: 1,
            min: textSizeRange.min,
            max: textSizeRange.max,
            onChanged: (size) => change(settings.copyWith(textSize: size.round())),
          ),
        ),
        SettingRow(
          label: 'Line height',
          child: Stepper(
            value: settings.lineHeight,
            step: 0.05,
            min: lineHeightRange.min,
            max: lineHeightRange.max,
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
            min: columnWidthRange.min,
            max: columnWidthRange.max,
            onChanged: (width) => change(settings.copyWith(columnWidth: width.round())),
          ),
        ),
      ],
    );
  }
}
