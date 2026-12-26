/// Every interface text style comes from here, so sizes form one scale and
/// nothing drifts: one typeface at four sizes, steps of 1.25 from the
/// interface size (16 px unless changed):
///
///     small 12.8   text 16   itemTitle 20   pageTitle 25
///
/// plus [TypeScale.caps], the small size in spaced capitals, for headings.
///
/// Hierarchy comes from size, spaced capitals and the palette's three inks,
/// never from bold, and each ink has one job:
///
///  * ink: what you read or act on;
///  * detail: about something else (dates, counts, labels);
///  * faint: hints that explain (notes under settings, placeholders).
library;

import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'palette.dart';

const scaleRatio = 1.25;

class TypeScale {
  /// [family] is null for the desktop's own font. [fallback] are families for
  /// characters it lacks.
  factory TypeScale({
    required String? family,
    required double size,
    required Palette colors,
    List<String> fallback = const [],
  }) {
    TextStyle style(
      int steps,
      Color color, {
      double height = 1.3,
      double letterSpacing = 0,
      List<FontFeature>? features,
    }) => TextStyle(
      fontFamily: family,
      fontFamilyFallback: fallback,
      fontSize: size * math.pow(scaleRatio, steps),
      height: height,
      letterSpacing: letterSpacing,
      color: color,
      fontFeatures: features,
    );
    return TypeScale._(
      pageTitle: style(2, colors.ink, height: 1.25),
      itemTitle: style(1, colors.ink),
      text: style(0, colors.ink),
      figure: style(0, colors.ink, features: const [FontFeature.tabularFigures()]),
      small: style(-1, colors.detail),
      caps: style(-1, colors.detail, letterSpacing: 1.1),
    );
  }

  const TypeScale._({
    required this.pageTitle,
    required this.itemTitle,
    required this.text,
    required this.figure,
    required this.small,
    required this.caps,
  });

  /// A page's own title.
  final TextStyle pageTitle;

  /// The title of an item in a list.
  final TextStyle itemTitle;

  /// The interface: tabs, buttons, fields, settings.
  final TextStyle text;

  /// Numbers that line up in a column or change in place.
  final TextStyle figure;

  /// About something else: dates, notes, hints.
  final TextStyle small;

  /// Section and group headings, in spaced capitals (see CapsText).
  final TextStyle caps;
}
