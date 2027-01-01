/// Under an entry that can no longer be changed: what you have added to it since,
/// each dated, and a field to add another.
///
/// What is typed there is added by the button, and also by anything that saves the
/// page: opening another entry, Ctrl+S, closing the window.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import '../core/entry.dart';
import 'editor_session.dart';
import 'typography.dart';

class LaterNotes extends StatelessWidget {
  const LaterNotes({super.key, required this.editor});

  final EditorSession editor;

  @override
  Widget build(BuildContext context) {
    final notes = editor.entry?.laterNotes ?? const <LaterNote>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle('Later notes'),
        const SizedBox(height: 12),
        for (final note in notes) _Note(note, onRemove: () => editor.removeNote(note)),
        if (editor.readOnly) _NoteField(editor: editor),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.note, {required this.onRemove});

  final LaterNote note;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            children: [
              Text(fullDate(note.at.wall), style: look.type.small),
              // As with an entry, a day to change your mind.
              if (note.removableAt(DateTime.now()))
                ConfirmLink(
                  'Remove',
                  confirm: 'Click again to remove it',
                  onConfirmed: onRemove,
                  style: look.type.small,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(note.text, style: JournalType.of(context).body),
        ],
      ),
    );
  }
}

class _NoteField extends StatefulWidget {
  const _NoteField({required this.editor});

  final EditorSession editor;

  @override
  State<_NoteField> createState() => _NoteFieldState();
}

class _NoteFieldState extends State<_NoteField> {
  final _focus = FocusNode(debugLabel: 'later note');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.editor.noteDraft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldBox(
          focusNode: _focus,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: PlainField(
            controller: draft,
            focusNode: _focus,
            style: JournalType.of(context).body,
            maxLines: null,
            hint: 'What do you think of it now?',
          ),
        ),
        ValueListenableBuilder(
          valueListenable: draft,
          builder: (context, value, _) => value.text.trim().isEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Button('Add note', onTap: widget.editor.save),
                ),
        ),
      ],
    );
  }
}
