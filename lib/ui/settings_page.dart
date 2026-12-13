/// Settings: how the journal looks, your tracker form, home, sync, the phone,
/// the passphrase, the reminder, old entries, export, and where things live.
///
/// Everything the first version did on the command line happens here.
library;

import 'dart:io';

import 'package:flutter/widgets.dart';

import '../core/capture.dart';
import '../core/dates.dart';
import '../core/entry.dart';
import '../core/export.dart';
import '../core/files.dart';
import '../core/fonts.dart';
import '../core/forms.dart';
import '../core/geo.dart';
import '../core/legacy.dart';
import '../core/map_data.dart';
import '../core/settings.dart';
import '../core/sync.dart';
import '../core/themes.dart';
import '../platform/location.dart';
import '../platform/reminder.dart';
import 'app_state.dart';
import 'content_column.dart';
import 'format.dart';
import 'journal.dart';
import 'look.dart';
import 'map_view.dart';
import 'meaning_search.dart';
import 'qr_view.dart';
import 'typography.dart';
import 'welcome_page.dart' show passphraseProblem;
import 'widgets.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.journal, app.window]),
      builder: (context, _) => ColumnPage(
        journal: app.journal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Settings', style: look.type.heading),
            _Appearance(app: app),
            _Writing(journal: app.journal),
            if (app.meaning case final meaning?) _Search(meaning: meaning),
            _Trackers(journal: app.journal),
            _Home(journal: app.journal),
            _Sync(journal: app.journal),
            _Phone(journal: app.journal),
            _Passphrase(app: app),
            _Reminder(journal: app.journal),
            _OldEntries(journal: app.journal),
            _Export(journal: app.journal),
            _About(app: app),
          ],
        ),
      ),
    );
  }
}

// --- layout ---

class _Section extends StatelessWidget {
  const _Section(this.title, this.children);

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 44),
      CapsText(title),
      const SizedBox(height: 8),
      const Hairline(),
      const SizedBox(height: 6),
      ...children,
    ],
  );
}

/// A setting: its name and a line about it, with the control to the right, or
/// underneath when [below] (for wide controls).
class _Row extends StatelessWidget {
  const _Row(this.label, {this.about, required this.control, this.below = false});

  final String label;
  final String? about;
  final Widget control;
  final bool below;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: look.type.label),
        if (about != null) ...[const SizedBox(height: 2), Text(about!, style: look.type.caption)],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: below
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [words, const SizedBox(height: 10), control],
            )
          : Row(
              children: [
                Expanded(child: words),
                const SizedBox(width: 24),
                control,
              ],
            ),
    );
  }
}

/// A line of explanation, or the result of an action.
class _Note extends StatelessWidget {
  const _Note(this.text, {this.strong = false});

  final String text;

  /// In ink rather than the detail color: errors and results.
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(text, style: look.type.caption.copyWith(color: strong ? look.colors.ink : null)),
    );
  }
}

class _Buttons extends StatelessWidget {
  const _Buttons(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Wrap(spacing: 8, runSpacing: 8, children: children),
  );
}

// --- appearance ---

class _Writing extends StatelessWidget {
  const _Writing({required this.journal});

  final Journal journal;

  @override
  Widget build(BuildContext context) {
    final settings = journal.settings;
    void change(Settings changed) => journal.changeSettings(changed);
    return _Section('Writing', [
      _Row(
        'Spelling',
        about:
            'Fix plain slips as you type (Backspace puts the word back) and underline '
            'words that look wrong. Ctrl+. lists fixes.',
        control: Toggle(
          value: settings.checkSpelling,
          onChanged: (on) => change(settings.copyWith(checkSpelling: on)),
        ),
      ),
      _Row(
        'Suggestions',
        about:
            'Show the likely rest of a word, or a phrase you often write, after the caret. '
            'Tab takes it.',
        control: Toggle(
          value: settings.suggestWords,
          onChanged: (on) => change(settings.copyWith(suggestWords: on)),
        ),
      ),
      _Row(
        'Fade the top bar',
        about: 'While you type, as the sidebar and word count do. Moving the mouse brings it back.',
        control: Toggle(
          value: settings.fadeTopBar,
          onChanged: (on) => change(settings.copyWith(fadeTopBar: on)),
        ),
      ),
      _Row(
        'Typewriter scrolling',
        about: 'Keep the line you are typing at one height, and scroll the text up past it.',
        control: Toggle(
          value: settings.typewriter,
          onChanged: (on) => change(settings.copyWith(typewriter: on)),
        ),
      ),
      const _Note(
        'Spelling and suggestions learn from your entries while the journal is unlocked, '
        'here on this computer. Nothing you write is sent anywhere to be checked.',
      ),
    ]);
  }
}

class _Search extends StatelessWidget {
  const _Search({required this.meaning});

  final MeaningSearch meaning;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: meaning,
    builder: (context, _) {
      final journal = meaning.journal;
      final settings = journal.settings;
      return _Section('Search', [
        _Row(
          'Search by meaning',
          about:
              'Beside entries with the words you search for, list entries close to them in '
              'meaning, so "tired of work" can find a day you wrote "the job is wearing me down".',
          control: Toggle(
            value: settings.searchByMeaning,
            onChanged: meaning.installed
                ? (on) => journal.changeSettings(settings.copyWith(searchByMeaning: on))
                : null,
          ),
        ),
        _Note(
          '${meaning.status} A small language model reads each entry here on this computer; '
          'what it learns is kept encrypted with the journal.',
        ),
      ]);
    },
  );
}

class _Appearance extends StatelessWidget {
  const _Appearance({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final journal = app.journal;
    final settings = journal.settings;
    final frostAvailable = app.window.state.frostAvailable;
    void change(Settings changed) => journal.changeSettings(changed);
    Widget fonts(FontRole role, String selected, ValueChanged<String> onSelected) => _FontChoices(
      families: [...fontChoices[role]!, ...app.userFonts],
      selected: selected,
      onSelected: onSelected,
    );
    return _Section('Appearance', [
      _Row(
        'Text',
        about: 'Entries, their dates, and page headings.',
        below: true,
        control: fonts(
          FontRole.text,
          settings.textFont,
          (family) => change(settings.copyWith(textFont: family)),
        ),
      ),
      _Row(
        'Interface',
        about: 'The top bar, lists, labels and buttons.',
        below: true,
        control: fonts(
          FontRole.interface,
          settings.interfaceFont,
          (family) => change(settings.copyWith(interfaceFont: family)),
        ),
      ),
      _Row(
        'Figures',
        about: 'Numbers that line up in columns: counts, times, keys.',
        below: true,
        control: fonts(
          FontRole.figures,
          settings.figuresFont,
          (family) => change(settings.copyWith(figuresFont: family)),
        ),
      ),
      _Row(
        'Theme',
        about: 'Ctrl+K Ctrl+T previews each one as you move through them.',
        control: Choices<String>(
          options: {for (final name in themes.keys) name: _capitalized(name)},
          selected: settings.theme,
          onSelected: (name) => change(settings.copyWith(theme: name)),
        ),
      ),
      _Row(
        'Text size',
        about: 'Ctrl+= and Ctrl+- change it from anywhere.',
        control: Stepper(
          value: settings.textSize,
          step: 1,
          min: ranges['text_size']!.$1,
          max: ranges['text_size']!.$2,
          onChanged: (size) => change(settings.copyWith(textSize: size.round())),
        ),
      ),
      _Row(
        'Line height',
        control: Stepper(
          value: settings.lineHeight,
          step: 0.05,
          min: ranges['line_height']!.$1,
          max: ranges['line_height']!.$2,
          format: (n) => n.toStringAsFixed(2),
          onChanged: (height) => change(settings.copyWith(lineHeight: height.toDouble())),
        ),
      ),
      _Row(
        'Column width',
        about:
            'Characters per line of entry text, shared by Numbers and Settings. '
            "Or drag the column's right edge.",
        control: Stepper(
          value: settings.columnWidth,
          step: 5,
          min: ranges['column_width']!.$1,
          max: ranges['column_width']!.$2,
          onChanged: (width) => change(settings.copyWith(columnWidth: width.round())),
        ),
      ),
      _Row(
        'Frosted glass',
        about: frostAvailable
            ? 'Let the desktop show through the window, blurred.'
            : 'Needs a desktop that blurs behind windows, such as COSMIC.',
        control: Toggle(
          value: settings.frost && frostAvailable,
          onChanged: frostAvailable ? (on) => change(settings.copyWith(frost: on)) : null,
        ),
      ),
      if (settings.frost && frostAvailable)
        _Row(
          'How much shows through',
          control: Stepper(
            value: ((1 - settings.frostOpacity) * 100).round(),
            step: 5,
            min: ((1 - ranges['frost_opacity']!.$2) * 100).round(),
            max: ((1 - ranges['frost_opacity']!.$1) * 100).round(),
            format: (n) => '$n%',
            onChanged: (percent) => change(settings.copyWith(frostOpacity: 1 - percent / 100)),
          ),
        ),
    ]);
  }

  static String _capitalized(String word) => word[0].toUpperCase() + word.substring(1);
}

/// Each family's name set in that family.
class _FontChoices extends StatelessWidget {
  const _FontChoices({required this.families, required this.selected, required this.onSelected});

  final List<String> families;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final family in families)
          Clickable(
            onTap: () => onSelected(family),
            builder: (context, hovered, focused) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: family == selected ? look.colors.mark : (hovered ? look.colors.rule : null),
                borderRadius: BorderRadius.circular(5),
                border: focused ? Border.all(color: look.colors.detail) : null,
              ),
              child: Text(
                family,
                style: look.type.label.copyWith(
                  fontFamily: family,
                  fontFamilyFallback: [?bundledFont(family)?.extendedFamily],
                  color: family == selected ? look.colors.ink : look.colors.detail,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// --- trackers ---

class _Trackers extends StatefulWidget {
  const _Trackers({required this.journal});

  final Journal journal;

  @override
  State<_Trackers> createState() => _TrackersState();
}

class _TrackersState extends State<_Trackers> {
  final _newLabel = TextEditingController();
  FieldKind _newKind = FieldKind.checkbox;

  Journal get journal => widget.journal;

  @override
  void dispose() {
    _newLabel.dispose();
    super.dispose();
  }

  void _replace(TrackerField changed) => journal.changeForm(
    TrackerForm([for (final f in journal.form.fields) f.id == changed.id ? changed : f]),
  );

  void _move(TrackerField field, int by) {
    final fields = [...journal.form.fields];
    final at = fields.indexWhere((f) => f.id == field.id);
    final to = (at + by).clamp(0, fields.length - 1);
    fields
      ..removeAt(at)
      ..insert(to, field);
    journal.changeForm(TrackerForm(fields));
  }

  void _add() {
    final label = _newLabel.text.trim();
    if (label.isEmpty) return;
    var field = TrackerField.create(label, _newKind);
    if (_newKind == FieldKind.choice) field = field.copyWith(options: const ['yes', 'no']);
    journal.changeForm(TrackerForm([...journal.form.fields, field]));
    _newLabel.clear();
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    if (journal.isLocked) {
      return const _Section('Trackers', [
        _Note('The tracker form is encrypted. Unlock the journal to change it.'),
      ]);
    }
    final fields = journal.form.fields;
    return _Section('Trackers', [
      const _Note(
        'Questions shown under each new entry: a checkbox, a scale, a number, a short '
        'answer, or a choice. Archiving a field hides it from new entries and keeps '
        'its old answers.',
      ),
      for (final (index, field) in fields.indexed)
        _FieldEditor(
          key: ValueKey(field.id),
          field: field,
          first: index == 0,
          last: index == fields.length - 1,
          onChanged: _replace,
          onMove: (by) => _move(field, by),
        ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: BoxedField(
              controller: _newLabel,
              hint: 'A new question, such as “Slept well”',
              onSubmitted: (_) => _add(),
            ),
          ),
          const SizedBox(width: 8),
          Button('Add', onTap: _add),
        ],
      ),
      const SizedBox(height: 8),
      Choices<FieldKind>(
        options: {for (final kind in FieldKind.values) kind: kind.label},
        selected: _newKind,
        onSelected: (kind) => setState(() => _newKind = kind),
      ),
      if (fields.isEmpty) ...[
        const SizedBox(height: 4),
        Text('No questions yet.', style: look.type.caption),
      ],
    ]);
  }
}

class _FieldEditor extends StatefulWidget {
  const _FieldEditor({
    super.key,
    required this.field,
    required this.first,
    required this.last,
    required this.onChanged,
    required this.onMove,
  });

  final TrackerField field;
  final bool first;
  final bool last;
  final ValueChanged<TrackerField> onChanged;
  final ValueChanged<int> onMove;

  @override
  State<_FieldEditor> createState() => _FieldEditorState();
}

class _FieldEditorState extends State<_FieldEditor> {
  late final _label = TextEditingController(text: widget.field.label);
  late final _unit = TextEditingController(text: widget.field.unit);
  late final _options = TextEditingController(text: widget.field.options.join(', '));

  @override
  void dispose() {
    _label.dispose();
    _unit.dispose();
    _options.dispose();
    super.dispose();
  }

  void _change(TrackerField changed) => widget.onChanged(changed);

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final field = widget.field;
    final faded = field.archived ? 0.55 : 1.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Opacity(
        opacity: faded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: BoxedField(
                    controller: _label,
                    onChanged: (text) {
                      if (text.trim().isNotEmpty) _change(field.copyWith(label: text.trim()));
                    },
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(width: 80, child: Text(field.kind.label, style: look.type.caption)),
                TextLink('↑', onTap: widget.first ? null : () => widget.onMove(-1)),
                const SizedBox(width: 6),
                TextLink('↓', onTap: widget.last ? null : () => widget.onMove(1)),
                const SizedBox(width: 12),
                TextLink(
                  field.archived ? 'Restore' : 'Archive',
                  onTap: () => _change(field.copyWith(archived: !field.archived)),
                  style: look.type.caption,
                ),
              ],
            ),
            ..._details(look, field),
          ],
        ),
      ),
    );
  }

  List<Widget> _details(Look look, TrackerField field) => switch (field.kind) {
    FieldKind.scale => [
      const SizedBox(height: 6),
      Row(
        children: [
          Text('From', style: look.type.caption),
          Stepper(
            value: field.low,
            step: 1,
            min: 0,
            max: field.high - 1,
            onChanged: (n) => _change(field.copyWith(low: n.round())),
          ),
          Text('to', style: look.type.caption),
          Stepper(
            value: field.high,
            step: 1,
            min: field.low + 1,
            max: 10,
            onChanged: (n) => _change(field.copyWith(high: n.round())),
          ),
        ],
      ),
    ],
    FieldKind.number => [
      const SizedBox(height: 6),
      BoxedField(
        controller: _unit,
        width: 200,
        hint: 'Unit, such as hours',
        onChanged: (text) => _change(field.copyWith(unit: text.trim())),
      ),
    ],
    FieldKind.choice => [
      const SizedBox(height: 6),
      BoxedField(
        controller: _options,
        hint: 'Choices, separated by commas',
        onChanged: (text) {
          final options = [
            for (final option in text.split(','))
              if (option.trim().isNotEmpty) option.trim(),
          ];
          if (options.isNotEmpty) _change(field.copyWith(options: options));
        },
      ),
    ],
    FieldKind.checkbox || FieldKind.text => const [],
  };
}

// --- home ---

class _Home extends StatefulWidget {
  const _Home({required this.journal});

  final Journal journal;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  final _spot = TextEditingController();
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _movedTo = TextEditingController();
  String? _note;
  String? _moveNote;

  Journal get journal => widget.journal;

  @override
  void dispose() {
    for (final controller in [_spot, _from, _to, _movedTo]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _saveHome() {
    final spot = parseCoordinates(_spot.text);
    if (spot == null) {
      setState(() => _note = 'Write it as latitude, longitude, such as 40.0150, −105.2705.');
      return;
    }
    journal.setHome(spot);
    _spot.clear();
    setState(() => _note = null);
  }

  Future<void> _useHere() async {
    setState(() => _note = 'Asking the location service…');
    final here = await geoclueLocation();
    if (!mounted) return;
    if (here == null) {
      setState(() => _note = 'The location service has no answer. Type the coordinates instead.');
      return;
    }
    journal.setHome(Location(lat: here.lat, lon: here.lon, source: Location.manual));
    setState(() => _note = null);
  }

  void _moveStamps() {
    final today = DateTime.now();
    final from = parseDay(_from.text, today), to = parseDay(_to.text, today);
    final spot = parseCoordinates(_movedTo.text) ?? journal.config.home;
    final String note;
    if (from == null || to == null) {
      note = 'Write both days, such as 1 March 2026 or 2026-03-01.';
    } else if (spot == null) {
      note = 'Write the spot as latitude, longitude.';
    } else {
      final moved = journal.moveHomeStamped(from, to, spot);
      note = moved == 0
          ? 'No entries in those days were stamped home.'
          : 'Moved ${entriesLabel(moved)} to ${coordinatesLabel(spot)}.';
    }
    setState(() => _moveNote = note);
  }

  @override
  Widget build(BuildContext context) {
    final home = journal.config.home;
    return _Section('Home', [
      const _Note(
        'Entries are stamped with where you write them. When this computer cannot tell, '
        'they get this spot instead. It stays on this computer and is never synced. '
        'Changing it never changes entries already written.',
      ),
      _Row(
        home == null ? 'Not set' : coordinatesLabel(home),
        control: home == null
            ? const SizedBox.shrink()
            : TextLink('Forget', onTap: () => journal.setHome(null)),
      ),
      Row(
        children: [
          Expanded(
            child: BoxedField(
              controller: _spot,
              hint: 'latitude, longitude',
              onSubmitted: (_) => _saveHome(),
            ),
          ),
          const SizedBox(width: 8),
          Button('Set home', onTap: _saveHome),
          const SizedBox(width: 8),
          Button('Use where I am', onTap: _useHere),
        ],
      ),
      if (_note != null) _Note(_note!, strong: true),
      const SizedBox(height: 12),
      MapView(
        height: 300,
        marker: home == null ? null : project(home.lat, home.lon),
        onPick: (spot) {
          journal.setHome(Location(lat: spot.lat, lon: spot.lon, source: Location.manual));
          setState(() => _note = null);
        },
      ),
      const _Note('Or click the map to put home there.'),
      if (!journal.isLocked) ...[
        const SizedBox(height: 18),
        _Row(
          'Move home-stamped entries',
          about:
              'If you moved and home was not updated for a while, give those days the '
              'right spot. Only entries stamped home change.',
          below: true,
          control: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: BoxedField(controller: _from, hint: 'From, such as 1 March'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: BoxedField(controller: _to, hint: 'To, such as 31 March'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              BoxedField(
                controller: _movedTo,
                hint: home == null
                    ? 'The right spot: latitude, longitude'
                    : 'The right spot (blank for the current home)',
              ),
              _Buttons([Button('Move them', onTap: _moveStamps)]),
              if (_moveNote != null) _Note(_moveNote!, strong: true),
            ],
          ),
        ),
      ],
    ]);
  }
}

// --- sync ---

class _Sync extends StatefulWidget {
  const _Sync({required this.journal});

  final Journal journal;

  @override
  State<_Sync> createState() => _SyncState();
}

class _SyncState extends State<_Sync> {
  final _repo = TextEditingController();
  final _token = TextEditingController();
  final _branch = TextEditingController();
  bool _busy = false;
  String? _problem;

  Journal get journal => widget.journal;

  @override
  void dispose() {
    for (final controller in [_repo, _token, _branch]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _connect() async {
    final repo = _repo.text.trim(), token = _token.text.trim();
    final branch = _branch.text.trim().isEmpty ? 'main' : _branch.text.trim();
    if (repo.isEmpty || token.isEmpty) {
      setState(() => _problem = 'Both the repository and the token are needed.');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    String? problem;
    try {
      await journal.connectSync(repo, token, branch: branch);
      _token.clear();
    } on Offline {
      problem = 'GitHub cannot be reached. Check the connection and try again.';
    } on SyncError catch (error) {
      problem = error.message;
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _problem = problem;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = journal.config;
    if (journal.syncConfigured) {
      return _Section('Sync', [
        _Row(
          config.syncRepo,
          about: 'Branch ${config.syncBranch}. ${_sentence(journal.syncStatus)}',
          control: const SizedBox.shrink(),
        ),
        _Buttons([
          Button('Sync now', onTap: journal.syncNow),
          Button('Stop syncing on this computer', onTap: journal.disconnectSync),
        ]),
      ]);
    }
    return _Section('Sync', [
      const _Note(
        'Keep the journal in a private GitHub repository, encrypted, so your other '
        'computers and your phone share it. Make a fine-grained token with read and '
        'write access to that repository’s contents only.',
      ),
      BoxedField(controller: _repo, hint: 'owner/repository'),
      const SizedBox(height: 8),
      BoxedField(controller: _token, hint: 'GitHub token', obscure: true),
      const SizedBox(height: 8),
      BoxedField(controller: _branch, hint: 'Branch (main)', width: 220),
      _Buttons([
        Button(_busy ? 'Connecting…' : 'Connect', primary: true, onTap: _busy ? null : _connect),
      ]),
      if (_problem != null) _Note(_problem!, strong: true),
    ]);
  }

  /// "synced 9:14 pm" → "Synced 9:14 pm."
  static String _sentence(String status) {
    if (status.isEmpty) return '';
    final capital = status[0].toUpperCase() + status.substring(1);
    return capital.endsWith('.') ? capital : '$capital.';
  }
}

// --- phone ---

class _Phone extends StatefulWidget {
  const _Phone({required this.journal});

  final Journal journal;

  @override
  State<_Phone> createState() => _PhoneState();
}

class _PhoneState extends State<_Phone> {
  String? _note;

  /// The pairing code on screen, until it is hidden or the page is left. It
  /// holds the sync token, so it is never shown without a click.
  PairingCode? _code;

  /// The pairing for a phone, or null (with a note saying why) when this
  /// computer holds no sync token.
  Future<Pairing?> _pairing() async {
    final journal = widget.journal;
    final token = await journal.syncToken();
    if (token == null) {
      setState(() => _note = 'No sync token is stored on this computer.');
      return null;
    }
    return Pairing.forJournal(
      journal.unlocked!,
      repo: journal.config.syncRepo,
      branch: journal.config.syncBranch,
      token: token,
    );
  }

  Future<void> _showCode() async {
    final pairing = await _pairing();
    if (pairing == null || !mounted) return;
    setState(() {
      _code = PairingCode.forPairing(pairing);
      _note = null;
    });
  }

  void _hideCode() => setState(() => _code = null);

  Future<void> _writePairing() async {
    final pairing = await _pairing();
    if (pairing == null || !mounted) return;
    final path = '${Platform.environment['HOME']}/journal-pairing.json';
    writeAtomic(path, pairing.toJson(), private: true);
    setState(
      () => _note =
          'Wrote $path. Copy it to the phone and choose it in the journal app, then delete '
          'it from both: it holds your sync token. Journal fingerprint ${pairing.fingerprint}.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final journal = widget.journal;
    final ready = journal.syncConfigured && !journal.isLocked;
    final code = ready ? _code : null;
    return _Section('Phone', [
      _Note(
        ready
            ? 'The phone app writes entries and sends them through sync. It can never read '
                  'them. Pairing gives it the sync token and your tracker questions.'
            : 'Pairing a phone needs sync set up and the journal unlocked.',
      ),
      if (code == null)
        _Buttons([
          Button('Show the pairing code', primary: true, onTap: ready ? _showCode : null),
          Button('Write a pairing file', onTap: ready ? _writePairing : null),
        ])
      else ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Align(alignment: Alignment.centerLeft, child: QrView(code.encode())),
        ),
        _Note(
          'Scan this with the journal app on your phone. It holds your sync token, so hide '
          'it once the phone is paired. The phone should then show journal '
          '${journal.unlocked!.fingerprint}.',
        ),
        _Buttons([Button('Hide the code', primary: true, onTap: _hideCode)]),
      ],
      if (_note != null) _Note(_note!, strong: true),
    ]);
  }
}

// --- passphrase and key ---

class _Passphrase extends StatefulWidget {
  const _Passphrase({required this.app});

  final AppState app;

  @override
  State<_Passphrase> createState() => _PassphraseState();
}

class _PassphraseState extends State<_Passphrase> {
  final _new = TextEditingController();
  final _again = TextEditingController();
  bool? _remembered;
  bool _busy = false;
  String? _note;
  String? _keyringProblem;

  Journal get journal => widget.app.journal;

  @override
  void initState() {
    super.initState();
    _readRemembered();
  }

  Future<void> _readRemembered() async {
    final remembered = await journal.remembersKey;
    if (mounted) setState(() => _remembered = remembered);
  }

  @override
  void dispose() {
    _new.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _setRemembered(bool remember) async {
    final done = await journal.setRemembered(remember);
    if (!done && mounted) {
      setState(
        () => _keyringProblem =
            'No keyring answered (such as GNOME Keyring or KWallet), so the passphrase '
            'cannot be remembered here.',
      );
    }
    await _readRemembered();
  }

  Future<void> _change() async {
    final problem = passphraseProblem(_new.text, _again.text);
    if (problem != null) {
      setState(() => _note = problem);
      return;
    }
    setState(() => _busy = true);
    await journal.changePassphrase(_new.text);
    _new.clear();
    _again.clear();
    if (mounted) {
      setState(() {
        _busy = false;
        _note = 'Changed. Your other computers pick it up at their next sync.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (journal.isLocked) {
      return const _Section('Passphrase', [_Note('Unlock the journal to change these.')]);
    }
    return _Section('Passphrase', [
      _Row(
        'Remember it on this computer',
        about: 'Kept in the system keyring, so the journal opens unlocked.',
        control: Toggle(
          value: _remembered ?? false,
          onChanged: _remembered == null ? null : _setRemembered,
        ),
      ),
      if (_keyringProblem != null) _Note(_keyringProblem!, strong: true),
      _Row(
        'Change the passphrase',
        about: 'Entries stay as they are; only the key that opens them is wrapped anew.',
        below: true,
        control: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BoxedField(controller: _new, hint: 'New passphrase', obscure: true),
            const SizedBox(height: 8),
            BoxedField(
              controller: _again,
              hint: 'The same again',
              obscure: true,
              onSubmitted: (_) => _change(),
            ),
            _Buttons([Button(_busy ? 'Changing…' : 'Change', onTap: _busy ? null : _change)]),
            if (_note != null) _Note(_note!, strong: true),
          ],
        ),
      ),
      _Row(
        'Lock now',
        about: 'Hides your entries until the passphrase is entered again. Writing still works.',
        control: Button('Lock', onTap: widget.app.lock),
      ),
    ]);
  }
}

// --- reminder ---

class _Reminder extends StatefulWidget {
  const _Reminder({required this.journal});

  final Journal journal;

  @override
  State<_Reminder> createState() => _ReminderState();
}

class _ReminderState extends State<_Reminder> {
  int? _hour = reminderHour();
  int _chosenHour = reminderHour() ?? 21;
  String? _problem;

  Future<void> _set(int? hour) async {
    final journal = widget.journal;
    final problem = await setReminder(
      hour,
      entriesFolder: '${journal.root}/entries',
      script: '${journal.places.data}/remind.sh',
    );
    if (!mounted) return;
    setState(() {
      _problem = problem;
      _hour = reminderHour();
      if (hour != null) _chosenHour = hour;
    });
  }

  @override
  Widget build(BuildContext context) {
    final on = _hour != null;
    return _Section('Reminder', [
      _Row(
        'Remind me to write',
        about: 'A notification at this hour on days you have not written yet.',
        control: Toggle(value: on, onChanged: (turnOn) => _set(turnOn ? _chosenHour : null)),
      ),
      if (on)
        _Row(
          'At',
          control: Stepper(
            value: _chosenHour,
            step: 1,
            min: 0,
            max: 23,
            format: (n) => hourName(n.round()),
            onChanged: (n) => _set(n.round()),
          ),
        ),
      if (_problem != null) _Note(_problem!, strong: true),
    ]);
  }
}

// --- old entries ---

class _OldEntries extends StatefulWidget {
  const _OldEntries({required this.journal});

  final Journal journal;

  @override
  State<_OldEntries> createState() => _OldEntriesState();
}

class _OldEntriesState extends State<_OldEntries> {
  late final _folders = TextEditingController(
    text: findLegacyFolders(Platform.environment['HOME'] ?? '').join(', '),
  );
  final _password = TextEditingController();
  bool _busy = false;
  String? _note;

  @override
  void dispose() {
    _folders.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final journal = widget.journal;
    final folders = [
      for (final folder in _folders.text.split(','))
        if (folder.trim().isNotEmpty) folder.trim(),
    ];
    if (folders.isEmpty) {
      setState(() => _note = 'Name the folder that holds the old entries.');
      return;
    }
    setState(() {
      _busy = true;
      _note = null;
    });
    String note;
    try {
      final password = _password.text.isEmpty ? null : _password.text;
      final scan = await scanLegacy(folders, password);
      final result = importLegacy(journal.unlocked!, journal.entries, scan);
      await journal.reload();
      note = 'Brought in ${entriesLabel(result.imported)}';
      if (result.alreadyThere > 0) note += '; ${thousands(result.alreadyThere)} were already here';
      if (scan.failed.isNotEmpty) note += '; ${thousands(scan.failed.length)} could not be read';
      note += '.';
    } on WrongOldPassword {
      note = 'That password opens none of the encrypted entries.';
    } on FileSystemException catch (error) {
      note = 'Could not read ${error.path}.';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _note = note;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.journal.isLocked) return const SizedBox.shrink();
    return _Section('Entries from the first version', [
      const _Note(
        'Bring in entries the first version saved as separate files. Ones already here '
        'are skipped, and the old files are left alone.',
      ),
      BoxedField(controller: _folders, hint: 'Folders, separated by commas'),
      const SizedBox(height: 8),
      BoxedField(controller: _password, hint: 'Their old password, if encrypted', obscure: true),
      _Buttons([Button(_busy ? 'Reading…' : 'Bring them in', onTap: _busy ? null : _import)]),
      if (_note != null) _Note(_note!, strong: true),
    ]);
  }
}

// --- export ---

class _Export extends StatefulWidget {
  const _Export({required this.journal});

  final Journal journal;

  @override
  State<_Export> createState() => _ExportState();
}

class _ExportState extends State<_Export> {
  late final _folder = TextEditingController(
    text: '${Platform.environment['HOME']}/journal-export-${isoDay(DateTime.now())}',
  );
  String? _note;

  @override
  void dispose() {
    _folder.dispose();
    super.dispose();
  }

  void _export() {
    final journal = widget.journal;
    final labels = {for (final field in journal.form.fields) field.id: field.label};
    try {
      final written = exportMarkdown(journal.entries, _folder.text.trim(), trackerLabels: labels);
      setState(() => _note = 'Wrote ${thousands(written.length)} files to ${_folder.text.trim()}.');
    } on FileSystemException catch (error) {
      setState(() => _note = 'Could not write ${error.path ?? _folder.text}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.journal.isLocked) return const SizedBox.shrink();
    return _Section('Export', [
      const _Note(
        'Every entry as a Markdown file, readable anywhere. The files are not encrypted, '
        'so keep them somewhere you trust.',
      ),
      BoxedField(controller: _folder, hint: 'Folder'),
      _Buttons([Button('Export as Markdown', onTap: _export)]),
      if (_note != null) _Note(_note!, strong: true),
    ]);
  }
}

// --- about ---

class _About extends StatelessWidget {
  const _About({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final journal = app.journal;
    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 150, child: Text(label, style: look.type.caption)),
          Expanded(child: Text(value, style: look.type.figureSmall)),
        ],
      ),
    );
    return _Section('About', [
      line('Journal', journal.root),
      if (journal.vault != null) line('Fingerprint', journal.vault!.fingerprint),
      line('Your fonts', journal.places.userFonts),
      if (journal.unreadable.isNotEmpty) line('Could not be read', journal.unreadable.join('\n')),
    ]);
  }
}
