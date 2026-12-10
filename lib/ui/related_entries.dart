/// Under an open entry, the few others closest to it in meaning
/// (MeaningSearch.relatedTo), for following a thread back through the
/// journal. Nothing shows when there are none, or while search by meaning is
/// off, locked, or still reading the entry.
library;

import 'package:flutter/widgets.dart';

import '../core/dates.dart';
import '../core/entry.dart';
import '../core/search.dart' show snippetFrom;
import 'app_state.dart';
import 'look.dart';
import 'typography.dart';
import 'widgets.dart';

class RelatedEntries extends StatelessWidget {
  const RelatedEntries({super.key, required this.app, required this.entryId});

  final AppState app;
  final String entryId;

  @override
  Widget build(BuildContext context) {
    final meaning = app.meaning;
    if (meaning == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: meaning,
      builder: (context, _) {
        // An entry deleted since the index was last brought up to date is
        // skipped.
        final entries = app.journal.entries;
        final related = [
          for (final match in meaning.relatedTo(entryId))
            if (entries.where((entry) => entry.id == match.entryId).firstOrNull case final entry?)
              (entry, match.passageStart),
        ];
        if (related.isEmpty) return const SizedBox.shrink();
        final look = Look.of(context);
        return Padding(
          padding: const EdgeInsets.only(top: 48),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CapsText('Close in meaning', style: look.type.caps),
              const SizedBox(height: 6),
              for (final (entry, passageStart) in related)
                _RelatedRow(
                  entry: entry,
                  passageStart: passageStart,
                  onTap: () => app.openEntry(entry),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The entry's date, and below it the passage closest to the open entry.
class _RelatedRow extends StatelessWidget {
  const _RelatedRow({required this.entry, required this.passageStart, required this.onTap});

  final Entry entry;
  final int passageStart;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final colors = look.colors;
    return Clickable(
      onTap: onTap,
      builder: (context, hovered, focused) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              plainDate(entry.created.wall),
              style: look.type.label.copyWith(
                color: hovered || focused ? colors.ink : colors.detail,
                decoration: focused ? TextDecoration.underline : null,
                decorationColor: colors.ink,
              ),
            ),
            Text(
              snippetFrom(entry.body, passageStart, limit: 160),
              style: look.type.caption.copyWith(color: colors.faint),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
