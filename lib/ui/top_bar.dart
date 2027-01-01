/// The one bar at the top of the window, the same on every page:
///
///     [ Write  Numbers  Settings ]   [ Jump to an entry…  Ctrl+P ]   [ synced 9:14  –  □  × ]
///
/// It is also the window's title bar: drag its empty parts to move the window,
/// double-click them to maximize. Nothing page-specific ever goes here.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import 'app_state.dart';
import 'editor_session.dart' show typingFade;
import 'shell.dart';
import 'sync_controller.dart';
import 'typography.dart';

class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.app});

  final AppState app;

  /// Faded while you type, if Settings says so, unless something in it is in
  /// use (a sheet open under it, or a chord half pressed), or it has to say that
  /// what you type is not being saved.
  bool get _faded =>
      app.journal.settings.fadeTopBar &&
      app.editor.typing &&
      app.shell.sheet == null &&
      app.shell.pendingChord == null &&
      app.journal.saveProblem == null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.editor, app.shell, app.journal]),
    builder: (context, bar) =>
        AnimatedOpacity(opacity: _faded ? 0 : 1, duration: typingFade, child: bar),
    child: _bar(context),
  );

  /// The narrowest window with room for the command center in its exact middle.
  static const _roomToCentre = 900.0;

  Widget _bar(BuildContext context) {
    final window = app.window;
    final tabs = _Tabs(app: app);
    final status = _Status(app: app);
    final buttons = WindowButtons(window: window, onClose: app.quit);
    return TitleBar(
      window: window,
      child: Padding(
        padding: const EdgeInsets.only(left: 7),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth < _roomToCentre
              ? Row(
                  children: [
                    tabs,
                    Expanded(child: _CommandCenter(app: app, showsKeys: false)),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.2),
                      child: status,
                    ),
                    const SizedBox(width: 8),
                    buttons,
                  ],
                )
              // The two sides share equally what the command center leaves.
              : Row(
                  children: [
                    Expanded(
                      child: Align(alignment: Alignment.centerLeft, child: tabs),
                    ),
                    SizedBox(
                      width: math.min(constraints.maxWidth * 0.36, 440),
                      child: _CommandCenter(app: app),
                    ),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Flexible(child: status),
                          const SizedBox(width: 8),
                          buttons,
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// The pages, by name.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final shell = app.shell, journal = app.journal;
    return ListenableBuilder(
      listenable: Listenable.merge([shell, journal]),
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          for (final page in JournalPage.values)
            BarTab(
              label: page.title,
              selected: shell.page == page,
              enabled: journal.vault != null,
              onTap: () => app.showPage(page),
            ),
        ],
      ),
    );
  }
}

/// The middle of the bar: click it, or press Ctrl+P, to jump to an entry.
class _CommandCenter extends StatelessWidget {
  const _CommandCenter({required this.app, this.showsKeys = true});

  final AppState app;

  /// Whether there is room to say Ctrl+P.
  final bool showsKeys;

  @override
  Widget build(BuildContext context) {
    // A panel of its own, so that on glass its hint can be read as one.
    final look = Look.of(context).on(Surface.panel);
    final colors = look.colors;
    return Clickable(
      onTap: () => app.openOrUnlock(Sheet.quickOpen),
      builder: (context, hovered, focused) => Container(
        height: 28,
        margin: const EdgeInsets.symmetric(horizontal: 12),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            colors.rule.withValues(alpha: hovered ? 1 : 0.45),
            look.panelBackground,
          ),
          borderRadius: BorderRadius.circular(look.corners.field),
          border: Border.all(color: focused ? colors.detail : colors.rule),
        ),
        child: Row(
          children: [
            CustomPaint(size: const Size(12, 12), painter: _MagnifierGlyph(colors.faint)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Jump to an entry…',
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: look.type.small.copyWith(color: colors.faint),
              ),
            ),
            if (showsKeys)
              Text(
                'Ctrl+P',
                style: JournalType(
                  SettingsScope.of(context),
                  look,
                ).figureSmall.copyWith(color: colors.faint),
              ),
          ],
        ),
      ),
    );
  }
}

/// How things stand: a chord's first key while it waits for the second, a save that
/// failed, that the journal is locked, or how sync is going.
class _Status extends StatelessWidget {
  const _Status({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final journal = app.journal, sync = app.journal.sync, shell = app.shell;
    return ListenableBuilder(
      listenable: Listenable.merge([journal, sync, shell]),
      builder: (context, _) {
        if (shell.pendingChord case final chord?) {
          return IgnorePointer(child: _text(context, '$chord …'));
        }
        if (journal.saveProblem case final problem?) {
          return _link(
            context,
            'not saved: $problem',
            tip: 'What you wrote is still here, and the journal keeps trying. Click to try now.',
            onTap: app.saveEverything,
            isProblem: true,
          );
        }
        // The passphrase field is out of sight in the sidebar, so the bar
        // says the journal is locked, and leads to the field.
        if (journal.isLocked) {
          return _link(context, 'locked', tip: 'Unlock the journal', onTap: app.focusUnlock);
        }
        if (!sync.configured) return const SizedBox.shrink();
        final status = sync.status;
        return _link(
          context,
          status.label,
          tip: switch (status) {
            SyncFailed() || WaitingForNetwork() => status.detail,
            Synced(:final setAside) when setAside.isNotEmpty => status.detail,
            _ => 'Sync now',
          },
          onTap: status is SyncNeedsAnswer
              ? () => shell.showSettings(SettingsSection.sync)
              : sync.syncNow,
          isProblem: status is SyncFailed,
        );
      },
    );
  }

  Widget _link(
    BuildContext context,
    String text, {
    required String tip,
    required VoidCallback onTap,
    bool isProblem = false,
  }) => HoverTip(
    message: tip,
    child: Clickable(
      onTap: onTap,
      tooltip: tip,
      builder: (context, hovered, focused) {
        final colors = Look.of(context).colors;
        return _text(
          context,
          text,
          color: hovered || focused ? colors.ink : (isProblem ? colors.error : null),
        );
      },
    ),
  );

  Widget _text(BuildContext context, String text, {Color? color}) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: Look.of(context).type.small
        .copyWith(color: color ?? TitleBarStyle.of(context).text.color),
  );
}

class _MagnifierGlyph extends CustomPainter {
  _MagnifierGlyph(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final r = size.width * 0.34;
    final centre = Offset(r + 0.6, r + 0.6);
    canvas.drawCircle(centre, r, pen);
    canvas.drawLine(
      centre + Offset(r * 0.72, r * 0.72),
      Offset(size.width - 0.6, size.height - 0.6),
      pen,
    );
  }

  @override
  bool shouldRepaint(_MagnifierGlyph old) => old.color != color;
}
