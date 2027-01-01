/// What to call a place on screen: the town it is in, or its coordinates until the
/// list of towns has been read, and where no town is near.
library;

import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/entry.dart';
import '../core/geo.dart';
import '../core/place_names.dart';

class PlaceNamer extends ChangeNotifier {
  PlaceNamer([this._names]);

  PlaceNames? _names;

  /// Read the list of towns, off the interface's thread.
  Future<void> load() async {
    final asset = await rootBundle.load('assets/places.tsv.gz');
    final bytes = asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes);
    _names = await Isolate.run(() => PlaceNames.parse(bytes));
    notifyListeners();
  }

  /// "Boulder, CO", "near Estes Park, CO", or "40.0150, −105.2705".
  String label(Location spot) => _names?.nameOf(spot) ?? coordinatesLabel(spot);
}
