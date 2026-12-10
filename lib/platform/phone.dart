/// What the phone app needs from Android: its private folder, the camera for the
/// pairing code (or the system file picker for a pairing file), and where the
/// phone is. MainActivity.kt answers all of it on one method channel.
library;

import 'package:flutter/services.dart';

import '../core/capture.dart';
import '../core/entry.dart';

/// How old Android's last known fix may be and still stamp a new page at once.
const recentFix = Duration(minutes: 10);

/// How long to listen for a fresh fix before keeping the best one heard.
const freshFixLimit = Duration(seconds: 45);

/// The phone's services as the capture app sees them; tests supply their own.
abstract interface class PhoneServices {
  /// Opens the camera to read the pairing code. The code's text, or null when
  /// the scan was cancelled. Throws [PairingError] when the camera cannot be
  /// used.
  Future<String?> scanPairingCode();

  /// Opens the system file picker. The chosen file's bytes, or null when
  /// nothing was chosen. Throws [PairingError] when the file cannot be read.
  Future<List<int>?> pickPairingFile();

  /// Where the phone is: Android's last fix at once if it is recent, then a
  /// fresh one. Ends early, without a fix, when location is off or not allowed.
  Stream<Location> whereAmI();
}

class AndroidPhone implements PhoneServices {
  const AndroidPhone();

  static const _channel = MethodChannel('journal/phone');

  /// The app's private storage, which no other app can read.
  static Future<String> storageFolder() async =>
      (await _channel.invokeMethod<String>('storageFolder'))!;

  @override
  Future<String?> scanPairingCode() async {
    try {
      return await _channel.invokeMethod<String>('scanPairingCode');
    } on PlatformException catch (error) {
      throw PairingError(
        error.code == 'camera-not-allowed'
            ? 'The journal may not use the camera. Allow it in Android’s settings for the app, '
                  'or use a pairing file.'
            : 'The camera could not be opened.',
      );
    }
  }

  @override
  Future<List<int>?> pickPairingFile() async {
    try {
      return await _channel.invokeMethod<Uint8List>('pickPairingFile');
    } on PlatformException {
      throw const PairingError('That file could not be read.');
    }
  }

  @override
  Stream<Location> whereAmI() async* {
    try {
      final allowed = await _channel.invokeMethod<bool>('askForLocation') ?? false;
      if (!allowed) return;
      final last = await _fix('lastFix', recentFix);
      if (last != null) yield last;
      final fresh = await _fix('freshFix', freshFixLimit);
      if (fresh != null) yield fresh;
    } on PlatformException {
      return; // no location service on this phone
    }
  }

  Future<Location?> _fix(String method, Duration within) async {
    final fix = await _channel.invokeMapMethod<String, Object?>(method, {
      'ms': within.inMilliseconds,
    });
    if (fix == null) return null;
    return Location(
      lat: fix['lat']! as double,
      lon: fix['lon']! as double,
      accuracyM: fix['accuracy'] as double?,
      source: Location.gps,
    );
  }
}
