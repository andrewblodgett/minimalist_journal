/// Every interface text style comes from here, so sizes form one scale and
/// nothing drifts.
///
/// With COSMIC's look they are the styles of COSMIC's own apps, from libcosmic:
/// 14 px text on 21 px lines, 12 px captions on 17, and bold headings.
///
/// With a named theme they are one typeface in steps of 1.25 from the
/// interface size, never bold, and headings are small spaced capitals:
///
///     small 12   text 15   itemTitle 18.75   pageTitle 23.4
///
/// Each of the palette's three inks has one job in both:
///
///  * ink: what you read or act on;
///  * detail: about something else (dates, counts, labels);
///  * faint: hints that explain (notes under settings, placeholders).
library;

import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'look_settings.dart';
import 'palette.dart';

const scaleRatio = 1.25;

class TypeScale {
  /// [family] is null for the desktop's own font. [fallback] are families for
  /// characters it lacks.
  const TypeScale({
    required this.family,
    this.codeFamily = 'monospace',
    required this.size,
    required this.colors,
    required this.likeCosmic,
    this.fallback = const [],
  });

  final String? family;

  /// The desktop's monospace font.
  final String codeFamily;
  final double size;
  final Palette colors;
  final bool likeCosmic;
  final List<String> fallback;

  /// A page's own title.
  TextStyle get pageTitle =>
      likeCosmic ? _cosmic(24, line: 36, weight: FontWeight.w700) : _step(2, height: 1.25);

  /// The title of an item in a list.
  TextStyle get itemTitle => likeCosmic ? _cosmic(16, line: 24) : _step(1);

  /// The interface: tabs, buttons, fields, settings.
  TextStyle get text => likeCosmic ? _cosmic(14, line: 21) : _step(0);

  /// Numbers that line up in a column or change in place.
  TextStyle get figure => text.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

  /// Source code, in the desktop's monospace font.
  TextStyle get code => TextStyle(
    fontFamily: codeFamily,
    fontFamilyFallback: const ['monospace'],
    fontSize: size,
    height: 1.45,
    leadingDistribution: TextLeadingDistribution.even,
    letterSpacing: 0,
    color: colors.ink,
  );

  /// About something else: dates, notes, hints.
  TextStyle get small =>
      (likeCosmic ? _cosmic(12, line: 17) : _step(-1)).copyWith(color: colors.detail);

  /// Section and group headings (see [SectionTitle]).
  TextStyle get heading => likeCosmic
      ? _cosmic(14, line: 21, weight: FontWeight.w700)
      : small.copyWith(letterSpacing: 1.1);

  /// One of COSMIC's styles, by the size and the height of a line it has there.
  TextStyle _cosmic(double size, {required double line, FontWeight? weight}) =>
      _style(size * this.size / cosmicTextSize, height: line / size, weight: weight);

  TextStyle _step(int steps, {double height = 1.3}) =>
      _style(size * math.pow(scaleRatio, steps), height: height);

  TextStyle _style(double size, {required double height, FontWeight? weight}) => TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontSize: size,
    height: height,
    leadingDistribution: TextLeadingDistribution.even,
    letterSpacing: 0,
    fontWeight: weight,
    color: colors.ink,
  );
}
