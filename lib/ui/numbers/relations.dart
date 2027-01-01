/// Which trackers move together, on the same day or from one day to the next.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/forms.dart';
import '../../core/relations.dart';
import '../typography.dart';
import 'parts.dart';

class RelationsSection extends StatelessWidget {
  const RelationsSection({super.key, required this.relations});

  final Relations relations;

  @override
  Widget build(BuildContext context) {
    final tested = relations.tested;
    if (tested == 0) {
      return const NumbersNote(
        'Once two checkboxes, scales or numbers both have answers on $fewestPairedDays days, this '
        'says whether they move together, on the same day or from one day to the next.',
      );
    }
    final found = relations.found;
    final tries = tested == 1 ? 'the one pairing' : 'the $tested pairings';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final relation in found) _RelationRow(relation),
        NumbersNote(
          '${found.isEmpty ? 'Nothing stands out from chance among $tries tried. ' : ''}'
          'r is the rank correlation, from −1 (when one is high the other is low) through 0 '
          '(nothing to do with each other) to 1 (high together), and p is how often shuffling '
          'your weeks gives one as large by chance. ${found.isEmpty ? 'A pairing is' : 'Of $tries tried, those here are'} '
          'listed when even the number of tries does not explain it. Moving together does not '
          'say which causes which, or whether something else causes both.',
        ),
      ],
    );
  }
}

class _RelationRow extends StatelessWidget {
  const _RelationRow(this.relation);

  final Relation relation;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(describeRelation(relation), style: look.type.text),
          const SizedBox(height: 4),
          Text(
            'r ${relation.rho.toStringAsFixed(2).replaceFirst('-', '−')}    '
            'p ${relation.p < 0.001 ? '< 0.001' : relation.p.toStringAsFixed(3)}    '
            '${daysLabel(relation.days)}',
            style: JournalType.of(context).figureSmall,
          ),
        ],
      ),
    );
  }
}

/// "When “Sleep” is higher, “Mood” tends to be lower the next day."
String describeRelation(Relation relation) {
  final first = relation.first, second = relation.second;
  final more = relation.rho > 0;
  final given = first.kind == FieldKind.checkbox
      ? 'On days with “${first.label}” checked'
      : 'When “${first.label}” is higher';
  final then = second.kind == FieldKind.checkbox
      ? '“${second.label}” is checked ${more ? 'more' : 'less'} often'
      : '“${second.label}” tends to be ${more ? 'higher' : 'lower'}';
  return '$given, $then ${relation.lag == 0 ? 'that day' : 'the next day'}.';
}
