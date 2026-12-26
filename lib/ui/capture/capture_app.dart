/// The phone app's root: the same top bar as the computer's, then either the
/// pairing page (until the phone is paired) or the page you write on.
library;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/fonts.dart';
import '../top_bar.dart';
import '../typography.dart';
import 'capture_session.dart';
import 'phone_write_page.dart';

class CaptureApp extends StatelessWidget {
  const CaptureApp({super.key, required this.session});

  final CaptureSession session;

  @override
  Widget build(BuildContext context) => WidgetsApp(
    title: 'Journal',
    color: const Color(0xFF000000),
    debugShowCheckedModeBanner: false,
    builder: (context, _) => ValueListenableBuilder(
      valueListenable: session.settings,
      builder: (context, settings, _) {
        // A phone has no COSMIC to follow, so then it is light or dark as the
        // phone is.
        final look = Look(
          settings.look,
          platformDark: MediaQuery.platformBrightnessOf(context) == Brightness.dark,
          fontFallback: extendedFamilies,
        );
        return LookScope(
          look: look,
          child: DefaultTextStyle(
            style: look.type.text,
            child: ScrollConfiguration(
              behavior: const QuietScrollBehavior(),
              // Text selection needs an Overlay for its handles and menu, and
              // this app has no Navigator to provide one.
              child: Overlay.wrap(
                child: SettingsScope(
                  settings: settings,
                  child: _Screen(session: session),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _Screen extends StatelessWidget {
  const _Screen({required this.session});

  final CaptureSession session;

  @override
  Widget build(BuildContext context) {
    final colors = Look.of(context).colors;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _systemBars(colors),
      child: ColoredBox(
        color: colors.ground,
        child: Padding(
          // The keyboard covers the bottom of the screen: the page ends above it.
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SafeArea(
            child: Column(
              children: [
                PhoneBar(session: session),
                Expanded(
                  child: ListenableBuilder(
                    listenable: session,
                    builder: (context, _) => session.paired
                        ? PhoneWritePage(session: session)
                        : PairPage(session: session),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Android's status and navigation bars in the theme's colors.
  static SystemUiOverlayStyle _systemBars(Palette colors) {
    final icons = colors.isDark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: const Color(0x00000000),
      statusBarIconBrightness: icons,
      systemNavigationBarColor: colors.ground,
      systemNavigationBarIconBrightness: icons,
    );
  }
}

/// The computer's top bar as it is on a phone: the same height, tab and
/// hairline, with the state of sending where the computer shows sync's. There
/// is only one page, so only one tab, dimmed until the phone is paired.
class PhoneBar extends StatelessWidget {
  const PhoneBar({super.key, required this.session});

  final CaptureSession session;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return SizedBox(
      height: look.titleBarHeight,
      child: Stack(
        children: [
          ListenableBuilder(
            listenable: session,
            builder: (context, _) => Row(
              children: [
                const SizedBox(width: 12),
                BarTab(
                  label: 'Write',
                  selected: true,
                  enabled: session.paired,
                  onTap: session.focus.requestFocus,
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    // Like the computer's sync status, it doubles as "send now".
                    child: Clickable(
                      onTap: session.paired ? session.sendNow : null,
                      builder: (context, hovered, focused) => Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: Text(
                          session.sendStatus,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: look.type.small.copyWith(
                            color: hovered || focused ? look.colors.ink : look.colors.faint,
                          ),
                        ),
                      ),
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

/// Shown until the phone is paired with a journal.
class PairPage extends StatelessWidget {
  const PairPage({super.key, required this.session});

  final CaptureSession session;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final problem = session.pairingProblem;
    final checking = session.checkingPairing;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Journal', style: JournalType.of(context).display),
          const SizedBox(height: 12),
          Text(
            'Pair this phone with your journal. On your computer, open Settings and '
            'choose “Show the pairing code” under Phone, then scan it here.',
            style: JournalType.of(context).lead,
          ),
          const SizedBox(height: 28),
          Button(
            'Scan the pairing code',
            kind: ButtonKind.primary,
            onTap: checking ? null : session.scanPairingCode,
          ),
          const SizedBox(height: 14),
          if (checking)
            Text('Checking the journal on GitHub…', style: look.type.small)
          else if (problem != null)
            Text(problem, style: look.type.small.copyWith(color: look.colors.ink)),
          const SizedBox(height: 36),
          const Hairline(),
          const SizedBox(height: 14),
          Text(
            'No camera? Choose “Write a pairing file” on the computer instead, copy the file '
            'to this phone, and choose it here.',
            style: look.type.small,
          ),
          const SizedBox(height: 10),
          Button('Use a pairing file', onTap: checking ? null : session.choosePairingFile),
          const SizedBox(height: 28),
          Text(
            'This phone will only ever add entries. Each one is encrypted before it is '
            'saved, so reading them stays on your computer.',
            style: look.type.small,
          ),
        ],
      ),
    );
  }
}
