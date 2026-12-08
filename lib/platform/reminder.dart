/// The daily reminder (Settings → Reminder): a systemd user timer that shows a
/// notification at the hour you chose, unless an entry was saved that day.
///
/// The timer runs a short shell script, not the app, so nothing stays running.
/// The unit names match the ones the Python version of the app shipped, so
/// turning the reminder on here replaces those if you installed them.
library;

import 'dart:io';

const _unit = 'journal-remind';

/// Where systemd looks for your own units.
String _unitFolder(Map<String, String> environment) {
  final configHome = environment['XDG_CONFIG_HOME'];
  final base = configHome != null && configHome.isNotEmpty
      ? configHome
      : '${environment['HOME']}/.config';
  return '$base/systemd/user';
}

final _onCalendar = RegExp(r'^OnCalendar=\*-\*-\* (\d{1,2}):', multiLine: true);

/// The hour the reminder fires, or null when it is off.
int? reminderHour({Map<String, String>? environment}) {
  final timer = File('${_unitFolder(environment ?? Platform.environment)}/$_unit.timer');
  if (!timer.existsSync()) return null;
  final match = _onCalendar.firstMatch(timer.readAsStringSync());
  return match == null ? null : int.parse(match[1]!);
}

/// Turn the reminder on at [hour] (0 to 23), or off when [hour] is null.
/// [entriesFolder] is where entry files are saved, and [script] where the
/// script that checks it is written. Answers why it failed, or null.
Future<String?> setReminder(
  int? hour, {
  required String entriesFolder,
  required String script,
  Map<String, String>? environment,
}) async {
  final folder = _unitFolder(environment ?? Platform.environment);
  final service = File('$folder/$_unit.service');
  final timer = File('$folder/$_unit.timer');
  if (hour == null) {
    await _systemctl(['disable', '--now', '$_unit.timer']);
    for (final file in [service, timer, File(script)]) {
      if (file.existsSync()) file.deleteSync();
    }
    return _systemctl(['daemon-reload']);
  }
  File(script)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(_script(entriesFolder));
  Directory(folder).createSync(recursive: true);
  service.writeAsStringSync('''
# Written by the journal (Settings → Reminder). Turn it off there.
[Unit]
Description=Remind me to write in my journal

[Service]
Type=oneshot
ExecStart=/bin/sh "$script"
''');
  timer.writeAsStringSync('''
# Written by the journal (Settings → Reminder). Turn it off there.
[Unit]
Description=Daily journal reminder

[Timer]
OnCalendar=*-*-* ${hour.toString().padLeft(2, '0')}:00
# If the computer was off at that hour, do not remind as soon as it starts.
Persistent=false

[Install]
WantedBy=timers.target
''');
  return await _systemctl(['daemon-reload']) ??
      await _systemctl(['enable', '--now', '$_unit.timer']);
}

/// Exits quietly when an entry file changed today; otherwise notifies.
String _script(String entriesFolder) {
  final quoted = "'${entriesFolder.replaceAll("'", r"'\''")}'";
  return '''
#!/bin/sh
# Written by the journal (Settings → Reminder). Shows a notification unless an
# entry was saved today.
if find $quoted -maxdepth 1 -name '*.json' -newermt "\$(date +%F)" 2>/dev/null | grep -q .; then
  exit 0
fi
exec notify-send --app-name=Journal 'Journal' 'You have not written today.'
''';
}

/// Answers why systemctl failed, or null.
Future<String?> _systemctl(List<String> arguments) async {
  try {
    final result = await Process.run('systemctl', ['--user', ...arguments]);
    if (result.exitCode == 0) return null;
    final error = '${result.stderr}'.trim();
    return error.isEmpty ? 'systemctl ${arguments.first} failed.' : error;
  } on ProcessException {
    return 'This computer has no systemctl, so the reminder cannot be scheduled.';
  }
}
