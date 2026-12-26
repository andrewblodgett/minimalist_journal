/// The one bar at the top of the window, the same on every page:
///
///     [ Write  Numbers  Settings ]   [ Jump to an entry…  Ctrl+P ]   [ synced 9:14  –  □  × ]
///
/// It is also the window's title bar: drag its empty parts to move the window,
/// double-click them to maximize. Nothing page-specific ever goes here.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import 'app_state.dart';
import 'editor_session.dart' show typingFade;
import 'shell.dart';
import 'typography.dart';

class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.app});

  final AppState app;

  /// Faded while you type, if Settings says so, unless something in it is in
  /// use: a sheet open under it, or a chord half pressed.
  bool get _faded =>
      app.journal.settings.fadeTopBar &&
      app.editor.typing &&
      app.shell.sheet == null &&
      app.shell.pendingChord == null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app.editor, app.shell, app.journal]),
    builder: (context, bar) =>
        AnimatedOpacity(opacity: _faded ? 0 : 1, duration: typingFade, child: bar),
    child: _bar(context),
  );

  Widget _bar(BuildContext context) {
    final shell = app.shell, journal = app.journal, window = app.window;
    // The command center sits in the exact middle: the two sides share what is
    // left equally.
    return TitleBar(
      window: window,
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            const SizedBox(width: 7),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: ListenableBuilder(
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
                ),
              ),
            ),
            SizedBox(
              width: (constraints.maxWidth * 0.36).clamp(180, 440),
              child: _CommandCenter(app: app),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: _Status(app: app)),
                    const SizedBox(width: 8),
                    WindowButtons(window: window, onClose: app.quit),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A page's name in the bar, underlined while it is the page showing. It looks
/// and is spaced as the menus in COSMIC's headers are. The phone's bar, which is
/// no title bar, uses it too.
class BarTab extends StatelessWidget {
  const BarTab({
    super.key,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final titleBarStyle = TitleBarStyle.maybeOf(context)?.control;
    return Clickable(
      onTap: enabled ? onTap : null,
      builder: (context, hovered, focused) {
        final style =
            titleBarStyle ??
            look.type.text.copyWith(
              color: selected || hovered || focused ? look.colors.ink : look.colors.detail,
            );
        return Container(
          height: look.titleBarHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: titleBarStyle != null && (hovered || focused) ? TitleBarStyle.highlight : null,
            border: Border(
              bottom: BorderSide(
                color: selected && enabled ? look.colors.accent : const Color(0x00000000),
                width: 1.5,
              ),
            ),
          ),
          child: Text(label, style: enabled ? style : style.copyWith(color: look.colors.faint)),
        );
      },
    );
  }
}

/// The middle of the bar: click it, or press Ctrl+P, to jump to an entry.
class _CommandCenter extends StatelessWidget {
  const _CommandCenter({required this.app});

  final AppState app;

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

/// Sync status, or the first key of a chord while it waits for the second.
class _Status extends StatelessWidget {
  const _Status({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final quiet = TitleBarStyle.of(context).text.color!;
    final journal = app.journal, shell = app.shell;
    return ListenableBuilder(
      listenable: Listenable.merge([journal, shell]),
      builder: (context, _) {
        final chord = shell.pendingChord;
        // The passphrase field is out of sight in the sidebar, so the bar
        // says the journal is locked, and leads to the field.
        if (chord == null && journal.isLocked) {
          return TextLink(
            'locked',
            style: look.type.small.copyWith(color: quiet),
            onTap: app.focusUnlock,
          );
        }
        final String text;
        if (chord != null) {
          text = '$chord …';
        } else if (journal.syncConfigured) {
          text = journal.syncFailed ? 'sync failed' : journal.syncStatus;
        } else {
          text = '';
        }
        final status = Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: look.type.small.copyWith(color: quiet),
        );
        if (chord != null || !journal.syncConfigured) return IgnorePointer(child: status);
        // The status doubles as "sync now", and its tooltip says why a sync failed.
        return Clickable(
          onTap: journal.syncNow,
          tooltip: journal.syncFailed ? journal.syncStatus : 'Sync now',
          builder: (context, hovered, focused) => DefaultTextStyle.merge(
            style: TextStyle(color: hovered ? look.colors.ink : null),
            child: status,
          ),
        );
      },
    );
  }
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
