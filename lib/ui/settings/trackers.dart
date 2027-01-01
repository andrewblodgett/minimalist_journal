/// Your tracker form: the questions shown under each new entry.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/forms.dart';
import '../journal.dart';
import '../shell.dart';

class TrackersSection extends StatefulWidget {
  const TrackersSection({super.key, required this.journal});

  final Journal journal;

  @override
  State<TrackersSection> createState() => _TrackersState();
}

class _TrackersState extends State<TrackersSection> {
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
    if (journal.isLocked) {
      return SettingSection(
        SettingsSection.trackers.title,
        children: const [
          SettingNote('The tracker form is encrypted. Unlock the journal to change it.'),
        ],
      );
    }
    final fields = journal.form.fields;
    return SettingSection(
      SettingsSection.trackers.title,
      children: [
        if (journal.formDamaged)
          const SettingNote(
            'The file with your questions is damaged and cannot be read. If you make new '
            'ones, it is kept beside the new file, as $formsFile.damaged in the journal folder.',
            isResult: true,
          ),
        const SettingNote(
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
        SettingGroup(
          children: [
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
            Choices<FieldKind>(
              options: [for (final kind in FieldKind.values) (kind, kind.label)],
              chosen: _newKind,
              onChoose: (kind) => setState(() => _newKind = kind),
            ),
            if (fields.isEmpty) const SettingNote('No questions yet.'),
          ],
        ),
      ],
    );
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
  late final _meaning = TextEditingController(text: widget.field.meaning);
  late final _unit = TextEditingController(text: widget.field.unit);
  late final _options = TextEditingController(text: widget.field.options.join(', '));

  @override
  void dispose() {
    _label.dispose();
    _meaning.dispose();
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
    return Opacity(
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
              SizedBox(width: 80, child: Text(field.kind.label, style: look.type.small)),
              TextLink('↑', onTap: widget.first ? null : () => widget.onMove(-1)),
              const SizedBox(width: 6),
              TextLink('↓', onTap: widget.last ? null : () => widget.onMove(1)),
              const SizedBox(width: 12),
              TextLink(
                field.archived ? 'Restore' : 'Archive',
                onTap: () => _change(field.copyWith(archived: !field.archived)),
                style: look.type.small,
              ),
            ],
          ),
          ..._details(look, field),
        ],
      ),
    );
  }

  List<Widget> _details(Look look, TrackerField field) => switch (field.kind) {
    FieldKind.scale => [
      const SizedBox(height: 6),
      Row(
        spacing: 8,
        children: [
          Text('From', style: look.type.small),
          Stepper(
            value: field.low,
            step: 1,
            min: 0,
            max: field.high - 1,
            onChanged: (n) => _change(field.copyWith(low: n.round())),
          ),
          Text('to', style: look.type.small),
          Stepper(
            value: field.high,
            step: 1,
            min: field.low + 1,
            max: 10,
            onChanged: (n) => _change(field.copyWith(high: n.round())),
          ),
        ],
      ),
      const SizedBox(height: 6),
      BoxedField(
        controller: _meaning,
        hint: 'What the numbers mean: 1 = awful, 3 = ordinary, 5 = great',
        onChanged: (text) => _change(field.copyWith(meaning: text.trim())),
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
