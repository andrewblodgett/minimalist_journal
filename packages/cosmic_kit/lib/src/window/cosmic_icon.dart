/// COSMIC's own icons, from System76's cosmic-icons. Their license is beside
/// them, in assets/icons.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

enum CosmicIcon {
  minimize('window-minimize'),
  maximize('window-maximize'),
  restore('window-restore'),
  close('window-close'),
  menu('open-menu'),
  search('system-search'),
  chosen('object-select'),
  opensDown('pan-down'),
  more('list-add'),
  less('list-remove');

  const CosmicIcon(this._file);

  final String _file;

  String get asset => 'assets/icons/$_file-symbolic.svg';

  /// Reads every icon ahead of time, so that the window's buttons are there in
  /// its first frame rather than a moment after.
  static Future<void> loadAll() => Future.wait([
    for (final icon in values)
      SvgAssetLoader(icon.asset, packageName: 'cosmic_kit').loadBytes(null),
  ]);
}

/// [icon] in one [color], in a square [size] wide. COSMIC draws its icons at 16,
/// the mark itself filling the middle half.
class CosmicIconView extends StatelessWidget {
  const CosmicIconView(this.icon, {super.key, required this.color, this.size = 16});

  final CosmicIcon icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    icon.asset,
    package: 'cosmic_kit',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    excludeFromSemantics: true,
  );
}
