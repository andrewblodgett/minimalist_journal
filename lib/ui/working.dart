/// Actions that take a moment and can fail: what their button and the line under it
/// say meanwhile and after.
library;

import 'dart:io';

import 'package:flutter/widgets.dart';

import '../core/crypto.dart';
import '../core/github.dart';
import '../core/legacy.dart';

mixin Working<T extends StatefulWidget> on State<T> {
  /// True while an action runs; its button should be off.
  bool working = false;

  /// What came of the last action, or null.
  String? outcome;

  void say(String? text) => setState(() => outcome = text);

  /// Run [action], which answers what to say when it is done. If it fails,
  /// [outcome] says why. Either way the button comes back.
  Future<void> work(Future<String?> Function() action) async {
    if (working) return;
    setState(() {
      working = true;
      outcome = null;
    });
    String? result;
    try {
      result = await action();
    } catch (error) {
      result = explain(error);
    }
    if (!mounted) return;
    setState(() {
      working = false;
      outcome = result;
    });
  }
}

/// What to tell the person about [error], in a sentence.
String explain(Object error) => switch (error) {
  Offline() => 'GitHub cannot be reached. Check the connection and try again.',
  SyncError() => error.message,
  WrongPassphrase() => 'That is not the passphrase.',
  WrongOldPassword() => 'That password opens none of the encrypted entries.',
  FileSystemException() =>
    'Could not read or write ${error.path}: ${error.osError?.message ?? error.message}.',
  _ => 'That did not work: $error',
};

/// Buttons side by side, wrapping where there is no room.
class Buttons extends StatelessWidget {
  const Buttons(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, children: children);
}
