/// The one bar at the top of the window, the same on every page:
///
///     [ Write  Numbers  Settings ]   [ Jump to an entry…  Ctrl+P ]   [ synced 9:14  –  □  × ]
///
/// It is also the window's title bar: drag its empty parts to move the window,
/// double-click them to maximize. Nothing page-specific ever goes here.
library;

import 'package:flutter/widgets.dart';

import '../platform/window.dart';
import 'app_state.dart';
import 'editor_session.dart' show typingFade;
import 'look.dart';
import 'shell.dart';
import 'widgets.dart';

const topBarHeight = 42.0;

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
    final look = Look.of(context);
    final shell = app.shell, journal = app.journal, window = app.window;
    return SizedBox(
      height: topBarHeight,
      child: Stack(
        children: [
          // Behind everything: the part that moves the window.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => window.startMove(),
              onDoubleTap: window.toggleMaximize,
            ),
          ),
          // The command center sits in the exact middle: the two sides share
          // what is left equally.
          LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ListenableBuilder(
                      listenable: Listenable.merge([shell, journal]),
                      builder: (context, _) => Row(
                        mainAxisSize: MainAxisSize.min,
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
                        _WindowButtons(window: window, onClose: app.quit),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SizedBox(height: 1, child: ColoredBox(color: look.colors.rule)),
          ),
        ],
      ),
    );
  }
}

/// A page's name in the bar, underlined while it is the page showing. The
/// phone's bar uses it too.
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
    return Clickable(
      onTap: enabled ? onTap : null,
      builder: (context, hovered, focused) {
        final color = !enabled
            ? look.colors.faint
            : (selected || hovered || focused ? look.colors.ink : look.colors.detail);
        return Container(
          height: topBarHeight,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected && enabled ? look.colors.ink : const Color(0x00000000),
                width: 1.5,
              ),
            ),
          ),
          child: Text(label, style: look.type.label.copyWith(color: color)),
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
    final look = Look.of(context);
    final colors = look.colors;
    return Clickable(
      onTap: () => app.openOrUnlock(Sheet.quickOpen),
      builder: (context, hovered, focused) => Container(
        height: 28,
        margin: const EdgeInsets.symmetric(horizontal: 12),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: hovered ? colors.rule : colors.rule.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(7),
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
                style: look.type.caption.copyWith(color: colors.faint),
              ),
            ),
            Text('Ctrl+P', style: look.type.figureSmall.copyWith(color: colors.faint)),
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
    final journal = app.journal, shell = app.shell;
    return ListenableBuilder(
      listenable: Listenable.merge([journal, shell]),
      builder: (context, _) {
        final chord = shell.pendingChord;
        // The passphrase field is out of sight in the sidebar, so the bar
        // says the journal is locked, and leads to the field.
        if (chord == null && journal.vault != null && journal.isLocked) {
          return TextLink(
            'locked',
            style: look.type.caption.copyWith(color: look.colors.faint),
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
          style: look.type.caption.copyWith(
            color: journal.syncFailed && chord == null ? look.colors.ink : look.colors.faint,
          ),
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

class _WindowButtons extends StatelessWidget {
  const _WindowButtons({required this.window, required this.onClose});

  final AppWindow window;

  /// Saves before it closes the window.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: window,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _WindowButton(glyph: _Glyph.minimize, onTap: window.minimize, tooltip: 'Minimize'),
          _WindowButton(
            glyph: window.state.maximized ? _Glyph.restore : _Glyph.maximize,
            onTap: window.toggleMaximize,
            tooltip: window.state.maximized ? 'Restore' : 'Maximize',
          ),
          _WindowButton(glyph: _Glyph.close, onTap: onClose, tooltip: 'Close'),
        ],
      ),
    );
  }
}

enum _Glyph { minimize, maximize, restore, close }

class _WindowButton extends StatelessWidget {
  const _WindowButton({required this.glyph, required this.onTap, required this.tooltip});

  final _Glyph glyph;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = Look.of(context).colors;
    final closing = glyph == _Glyph.close;
    return Clickable(
      onTap: onTap,
      tooltip: tooltip,
      builder: (context, hovered, focused) => Container(
        width: 44,
        height: topBarHeight - 1,
        color: hovered ? (closing ? colors.closeHover : colors.rule) : null,
        alignment: Alignment.center,
        child: CustomPaint(
          size: const Size(10, 10),
          painter: _WindowGlyph(
            glyph,
            hovered && closing ? const Color(0xFFFFFFFF) : (hovered ? colors.ink : colors.detail),
          ),
        ),
      ),
    );
  }
}

class _WindowGlyph extends CustomPainter {
  _WindowGlyph(this.glyph, this.color);

  final _Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    final w = size.width, h = size.height;
    switch (glyph) {
      case _Glyph.minimize:
        canvas.drawLine(Offset(0, h / 2 + 0.5), Offset(w, h / 2 + 0.5), pen);
      case _Glyph.maximize:
        canvas.drawRect(Rect.fromLTWH(0.5, 0.5, w - 1, h - 1), pen);
      case _Glyph.restore:
        canvas.drawRect(Rect.fromLTWH(0.5, 2.5, w - 3, h - 3), pen);
        canvas.drawPath(
          Path()
            ..moveTo(2.5, 2.5)
            ..lineTo(2.5, 0.5)
            ..lineTo(w - 0.5, 0.5)
            ..lineTo(w - 0.5, h - 2.5)
            ..lineTo(w - 2.5, h - 2.5),
          pen,
        );
      case _Glyph.close:
        canvas.drawLine(Offset.zero, Offset(w, h), pen);
        canvas.drawLine(Offset(w, 0), Offset(0, h), pen);
    }
  }

  @override
  bool shouldRepaint(_WindowGlyph old) => old.glyph != glyph || old.color != color;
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
