/// A daily reminder to write.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/dates.dart';
import '../../core/vault.dart';
import '../../platform/reminder.dart';
import '../journal.dart';
import '../shell.dart';

class ReminderSection extends StatefulWidget {
  const ReminderSection({super.key, required this.journal});

  final Journal journal;

  @override
  State<ReminderSection> createState() => _ReminderState();
}

class _ReminderState extends State<ReminderSection> {
  int? _hour = reminderHour();
  int _chosenHour = reminderHour() ?? 21;
  String? _problem;

  Future<void> _set(int? hour) async {
    final journal = widget.journal;
    final problem = await setReminder(
      hour,
      entriesFolder: '${journal.root}/$entriesDir',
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
    return SettingSection(
      SettingsSection.reminder.title,
      children: [
        SettingRow(
          label: 'Remind me to write',
          note: 'A notification at this hour on days you have not written yet.',
          child: Toggle(value: on, onChanged: (turnOn) => _set(turnOn ? _chosenHour : null)),
        ),
        if (on)
          SettingRow(
            label: 'At',
            child: Stepper(
              value: _chosenHour,
              step: 1,
              min: 0,
              max: 23,
              format: (n) => hourName(n.round()),
              onChanged: (n) => _set(n.round()),
            ),
          ),
        if (_problem != null) SettingNote(_problem!, isResult: true),
      ],
    );
  }
}
