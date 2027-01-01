/// How the editor helps while you write, and searching by meaning.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/settings.dart';
import '../journal.dart';
import '../meaning_search.dart';
import '../shell.dart';

class WritingSection extends StatelessWidget {
  const WritingSection({super.key, required this.journal});

  final Journal journal;

  @override
  Widget build(BuildContext context) {
    final settings = journal.settings;
    void change(Settings changed) => journal.changeSettings(changed);
    return SettingSection(
      SettingsSection.writing.title,
      children: [
        SettingRow(
          label: 'Spelling',
          note:
              'Fix plain slips as you type (Backspace puts the word back) and underline '
              'words that look wrong. Ctrl+. lists fixes.',
          child: Toggle(
            value: settings.checkSpelling,
            onChanged: (on) => change(settings.copyWith(checkSpelling: on)),
          ),
        ),
        SettingRow(
          label: 'Suggestions',
          note:
              'Show the likely rest of a word, or a phrase you often write, after the caret. '
              'Tab takes it.',
          child: Toggle(
            value: settings.suggestWords,
            onChanged: (on) => change(settings.copyWith(suggestWords: on)),
          ),
        ),
        SettingRow(
          label: 'Fade the top bar',
          note:
              'While you type, as the sidebar and word count do. Moving the mouse brings it back.',
          child: Toggle(
            value: settings.fadeTopBar,
            onChanged: (on) => change(settings.copyWith(fadeTopBar: on)),
          ),
        ),
        SettingRow(
          label: 'Typewriter scrolling',
          note: 'Keep the line you are typing at one height, and scroll the text up past it.',
          child: Toggle(
            value: settings.typewriter,
            onChanged: (on) => change(settings.copyWith(typewriter: on)),
          ),
        ),
        const SettingNote(
          'Spelling and suggestions learn from your entries while the journal is unlocked, '
          'here on this computer. Nothing you write is sent anywhere to be checked.',
        ),
      ],
    );
  }
}

class SearchSection extends StatelessWidget {
  const SearchSection({super.key, required this.meaning});

  final MeaningSearch meaning;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: meaning,
    builder: (context, _) {
      final journal = meaning.journal;
      final settings = journal.settings;
      return SettingSection(
        SettingsSection.search.title,
        children: [
          SettingRow(
            label: 'Search by meaning',
            note:
                'Beside entries with the words you search for, list entries close to them in '
                'meaning, so "tired of work" can find a day you wrote "the job is wearing me down".',
            child: Toggle(
              value: settings.searchByMeaning,
              onChanged: meaning.installed
                  ? (on) => journal.changeSettings(settings.copyWith(searchByMeaning: on))
                  : null,
            ),
          ),
          SettingNote(
            '${meaning.status} A small language model reads each entry here on this computer; '
            'what it learns is kept encrypted with the journal.',
          ),
        ],
      );
    },
  );
}
