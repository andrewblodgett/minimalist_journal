/// The text styles that are the journal's own, beside the interface's (which
/// are cosmic_kit's, in `Look.of(context).type`): your writing and the headings
/// over it, in the text font, and numbers, in the figures font. A test fails if
/// `fontSize:` appears anywhere else in lib/ui.
///
/// They step by a ratio of 1.25 from the interface size. When that is 14:
///
///     lead 17.5   heading 21.9   figureLarge 27.3   display 34.2
///
/// The entry text is the exception: its size is yours (Settings, or Ctrl+= and
/// Ctrl+-). Hierarchy comes from size, italics and the palette's three inks
/// (ink, detail, faint), never from bold.
library;

import 'dart:math' as math;

import 'package:cosmic_kit/cosmic_kit.dart';
import 'package:flutter/widgets.dart';

import '../core/fonts.dart';
import '../core/settings.dart';

class JournalType {
  JournalType(this._settings, this._look);

  /// The styles for things drawn where [context] is.
  static JournalType of(BuildContext context) =>
      JournalType(SettingsScope.of(context), Look.of(context));

  final Settings _settings;
  final Look _look;

  /// Entry text, at your size and line height.
  TextStyle get body => _style(
    _settings.textFont,
    _settings.textSize.toDouble(),
    _look.colors.ink,
    height: _settings.lineHeight,
  );

  /// The largest text: the unlock screen's title.
  TextStyle get display => _style(_settings.textFont, _step(4), _look.colors.ink, height: 1.15);

  /// Page headings and an entry's date.
  TextStyle get heading => _style(_settings.textFont, _step(2), _look.colors.ink, height: 1.25);

  /// A line under a heading: an entry's prompt, a section's explanation.
  TextStyle get lead => _style(_settings.textFont, _step(1), _look.colors.detail, height: 1.4);

  /// Numbers where columns must line up: counts, times, key names.
  TextStyle get figure => _figures(_step(0), _look.colors.ink);
  TextStyle get figureSmall => _figures(_step(-1), _look.colors.detail);

  /// The headline numbers of the Numbers page.
  TextStyle get figureLarge => _figures(_step(3), _look.colors.ink);

  /// The size [steps] steps up (or down, if negative) from the interface's.
  double _step(int steps) => _look.type.text.fontSize! * math.pow(scaleRatio, steps);

  TextStyle _figures(double size, Color color) => _style(
    _settings.figuresFont,
    size,
    color,
    height: 1.3,
  ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

  static TextStyle _style(String family, double size, Color color, {required double height}) =>
      TextStyle(
        fontFamily: family,
        fontFamilyFallback: extendedFamilies(family),
        fontSize: size,
        height: height,
        letterSpacing: 0,
        color: color,
      );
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
