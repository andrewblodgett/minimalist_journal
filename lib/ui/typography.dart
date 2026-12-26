/// The text styles that are the journal's own, beside the interface's (which
/// are cosmic_kit's, in `Look.of(context).type`): your writing and the headings
/// over it, in the text font, and numbers, in the figures font. A test fails if
/// `fontSize:` appears anywhere else in lib/ui.
///
/// They step by the same ratio of 1.25 from the interface size, 15 px unless
/// changed:
///
///     lead 18.75   heading 23.4   figureLarge 29.3   display 36.6
///
/// The entry text is the exception: its size is yours (Settings, or Ctrl+= and
/// Ctrl+-). Hierarchy comes from size, italics, spaced capitals and the
/// palette's three inks (ink, detail, faint), never from bold.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../core/fonts.dart';
import '../core/settings.dart';

class JournalType {
  JournalType(Settings settings, Look look)
    : body = _style(
        settings.textFont,
        settings.textSize.toDouble(),
        look.colors.ink,
        height: settings.lineHeight,
      ),
      display = _style(settings.textFont, _step(look, 4), look.colors.ink, height: 1.15),
      heading = _style(settings.textFont, _step(look, 2), look.colors.ink, height: 1.25),
      lead = _style(settings.textFont, _step(look, 1), look.colors.detail, height: 1.4),
      figure = _figures(settings.figuresFont, _step(look, 0), look.colors.ink),
      figureSmall = _figures(settings.figuresFont, _step(look, -1), look.colors.detail),
      figureLarge = _figures(settings.figuresFont, _step(look, 3), look.colors.ink);

  /// The styles for things drawn where [context] is.
  static JournalType of(BuildContext context) =>
      JournalType(SettingsScope.of(context), Look.of(context));

  /// Entry text, at your size and line height.
  final TextStyle body;

  /// The largest text: the unlock screen's title.
  final TextStyle display;

  /// Page headings and an entry's date.
  final TextStyle heading;

  /// A line under a heading: an entry's prompt, a section's explanation.
  final TextStyle lead;

  /// Numbers where columns must line up: counts, times, key names.
  final TextStyle figure;
  final TextStyle figureSmall;

  /// The headline numbers of the Numbers page.
  final TextStyle figureLarge;

  /// The size [steps] steps up (or down, if negative) from the interface's.
  static double _step(Look look, int steps) =>
      look.type.text.fontSize! * math.pow(scaleRatio, steps);

  static TextStyle _style(String family, double size, Color color, {required double height}) =>
      TextStyle(
        fontFamily: family,
        fontFamilyFallback: extendedFamilies(family),
        fontSize: size,
        height: height,
        letterSpacing: 0,
        color: color,
      );

  static TextStyle _figures(String family, double size, Color color) => _style(
    family,
    size,
    color,
    height: 1.3,
  ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

/// Hands the journal's settings down the widget tree.
class SettingsScope extends InheritedWidget {
  const SettingsScope({super.key, required this.settings, required super.child});

  final Settings settings;

  static Settings of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsScope>()!.settings;

  @override
  bool updateShouldNotify(SettingsScope oldWidget) => settings != oldWidget.settings;
}
