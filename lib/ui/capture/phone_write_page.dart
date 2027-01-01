/// The page you write on, on the phone: the date with a Done button, the time
/// and where you are, the day's prompt, your words, and the tracker form under
/// them. At the foot: a notice or why sending failed, and the word count.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../../core/dates.dart';
import '../../core/geo.dart';
import '../form_fields.dart';
import '../format.dart';
import '../typography.dart';
import 'capture_session.dart';

class PhoneWritePage extends StatelessWidget {
  const PhoneWritePage({super.key, required this.session});

  final CaptureSession session;

  /// File the page and keep writing: the keyboard stays up for the next one.
  void _done() {
    session.done();
    session.focus.requestFocus();
  }

  void _caretToEnd() {
    final controller = session.controller;
    controller.selection = TextSelection.collapsed(offset: controller.text.length);
    session.focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([session, session.placeNamer]),
      builder: (context, _) => Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
              child: _page(look, JournalType.of(context)),
            ),
          ),
          _Foot(session: session),
        ],
      ),
    );
  }

  Widget _page(Look look, JournalType type) {
    final prompt = session.prompt;
    final fields = session.form.active;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(fullDate(session.started.wall), style: type.heading)),
            const SizedBox(width: 16),
            Button('Done', onTap: session.pageIsBlank ? null : _done),
          ],
        ),
        const SizedBox(height: 6),
        Text(_stamp(), style: look.type.small),
        if (prompt != null && prompt.isNotEmpty) ...[
          const SizedBox(height: 22),
          Text(prompt, style: type.lead.copyWith(fontStyle: FontStyle.italic)),
        ],
        const SizedBox(height: 26),
        PlainField(
          controller: session.controller,
          focusNode: session.focus,
          style: type.body,
          maxLines: null,
          autofocus: true,
          hint: 'Begin anywhere.',
        ),
        if (fields.isNotEmpty) ...[
          const SizedBox(height: 40),
          TrackerFormView(
            // A fresh page starts with the form open and empty.
            key: ValueKey(session.started.toIso()),
            fields: fields,
            values: session.trackers,
            onChanged: session.setTracker,
          ),
        ],
        // Tapping below the text puts the caret at its end.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _caretToEnd,
          child: const SizedBox(height: 200, width: double.infinity),
        ),
      ],
    );
  }

  /// "9:14 pm  ·  Boulder, CO · GPS ±9 m"
  String _stamp() {
    final time = clockTime(session.started.wall);
    final location = session.location;
    if (location != null) {
      return '$time  ·  ${session.placeNamer.label(location)} · ${sourceLabel(location)}';
    }
    return session.locating ? '$time  ·  finding where you are…' : time;
  }
}

class _Foot extends StatelessWidget {
  const _Foot({required this.session});

  final CaptureSession session;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final faint = look.colors.faint;
    final words = session.words;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Text(session.message, style: look.type.small.copyWith(color: faint)),
          ),
          const SizedBox(width: 16),
          Text(
            words == 0 ? '' : wordsLabel(words),
            style: JournalType.of(context).figureSmall.copyWith(color: faint),
          ),
        ],
      ),
    );
  }
}
