/// Every text style in the app comes from here, so sizes form one scale and
/// nothing drifts. A test fails if `fontSize:` appears anywhere else in lib/ui.
///
/// Sizes step by a ratio of 1.25 from the interface size, 15 px:
///
///     caption 12   label 15   lead 18.75   heading 23.4   figureLarge 29.3   display 36.6
///
/// The entry text is the exception: its size is yours (Settings, or Ctrl+= and
/// Ctrl+-). Hierarchy comes from size, italics, spaced capitals and the theme's
/// three inks (ink, detail, faint), never from bold.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/fonts.dart';
import '../core/settings.dart';
import 'look.dart';
import 'themes.dart';

const interfaceSize = 15.0;
const scaleRatio = 1.25;

/// The size [steps] steps up (or down, if negative) the scale from 15 px.
double scaleStep(int steps) => interfaceSize * math.pow(scaleRatio, steps);

class TypeScale {
  TypeScale(Settings settings, ThemeColors colors)
    : body = _style(
        settings.textFont,
        settings.textSize.toDouble(),
        colors.ink,
        height: settings.lineHeight,
      ),
      display = _style(settings.textFont, scaleStep(4), colors.ink, height: 1.15),
      heading = _style(settings.textFont, scaleStep(2), colors.ink, height: 1.25),
      lead = _style(settings.textFont, scaleStep(1), colors.detail, height: 1.4),
      label = _style(settings.interfaceFont, scaleStep(0), colors.ink, height: 1.3),
      caption = _style(settings.interfaceFont, scaleStep(-1), colors.detail, height: 1.3),
      caps = _style(
        settings.interfaceFont,
        scaleStep(-1),
        colors.detail,
        height: 1.3,
        letterSpacing: 1.1,
      ),
      figure = _figures(settings.figuresFont, scaleStep(0), colors.ink),
      figureSmall = _figures(settings.figuresFont, scaleStep(-1), colors.detail),
      figureLarge = _figures(settings.figuresFont, scaleStep(3), colors.ink);

  /// Entry text, at your size and line height.
  final TextStyle body;

  /// The largest text: the unlock screen's title.
  final TextStyle display;

  /// Page headings and an entry's date.
  final TextStyle heading;

  /// A line under a heading: an entry's prompt, a section's explanation.
  final TextStyle lead;

  /// The interface: tabs, buttons, list rows, settings.
  final TextStyle label;

  /// Secondary interface text: hints, places, explanations.
  final TextStyle caption;

  /// Section names and small headings, set in spaced capitals (see [CapsText]).
  final TextStyle caps;

  /// Numbers where columns must line up: counts, times, key names.
  final TextStyle figure;
  final TextStyle figureSmall;

  /// The headline numbers of the Numbers page.
  final TextStyle figureLarge;

  static TextStyle _style(
    String family,
    double size,
    Color color, {
    required double height,
    double letterSpacing = 0,
  }) => TextStyle(
    fontFamily: family,
    fontFamilyFallback: [?bundledFont(family)?.extendedFamily],
    fontSize: size,
    height: height,
    letterSpacing: letterSpacing,
    color: color,
  );

  static TextStyle _figures(String family, double size, Color color) => _style(
    family,
    size,
    color,
    height: 1.3,
  ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

/// Text in spaced capitals: section names and small headings.
class CapsText extends StatelessWidget {
  const CapsText(this.text, {super.key, this.style});

  final String text;

  /// The scale's [TypeScale.caps] when not given.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: style ?? Look.of(context).type.caps);
}
