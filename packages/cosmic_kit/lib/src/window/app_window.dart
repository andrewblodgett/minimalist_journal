/// The window the app draws in, on Linux.
///
/// The window has no title bar or frame of its own: the app draws both, so
/// the top bar looks the same on every page. Moving, resizing, maximizing,
/// closing and frosted glass are asked of the runner (linux/
/// window_channel.cc) over a method channel. Where there is no runner (tests,
/// the phone), every request quietly does nothing.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum ResizeEdge { topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight }

@immutable
class WindowState {
  const WindowState({
    this.maximized = false,
    this.fullscreen = false,
    this.cornerRadius = 0,
    this.blurAvailable = false,
  });

  factory WindowState.fromChannel(Object? value) {
    final map = value is Map ? value : const {};
    return WindowState(
      maximized: map['maximized'] == true,
      fullscreen: map['fullscreen'] == true,
      cornerRadius: (map['cornerRadius'] as num?)?.toDouble() ?? 0,
      blurAvailable: map['blurAvailable'] == true,
    );
  }

  final bool maximized;
  final bool fullscreen;

  /// Rounded corners when the window floats on a compositing desktop; 0 when
  /// it is maximized, tiled or full screen.
  final double cornerRadius;

  /// Whether the compositor can blur what is behind the window.
  final bool blurAvailable;

  /// Whether the edges can be dragged to resize.
  bool get resizable => !maximized && !fullscreen;
}

class AppWindow extends ChangeNotifier {
  AppWindow({this.onCloseRequested}) {
    _channel.setMethodCallHandler(_handle);
  }

  static const _channel = MethodChannel('cosmic_kit/window');

  /// Called when the window is closed from outside the app (the desktop's
  /// close button or shortcut). It should save, then call [close]; the window
  /// closes by itself after a few seconds regardless, unless [stayOpen] is called.
  Future<void> Function()? onCloseRequested;

  WindowState get state => _state;
  WindowState _state = const WindowState();

  /// Whether the compositor is blurring what is behind the window.
  bool get blurred => _blurred;
  bool _blurred = false;

  /// Learn the window's state. Call once at startup.
  Future<void> connect() async => _update(WindowState.fromChannel(await _call('state')));

  Future<void> startMove() => _call('startMove');
  Future<void> startResize(ResizeEdge edge) => _call('startResize', edge.name);
  Future<void> minimize() => _call('minimize');

  /// Brings the window forward, as far as the desktop allows: a Wayland
  /// compositor does so only given an [activationToken] (what a launch of the
  /// app finds in XDG_ACTIVATION_TOKEN), and otherwise at most marks it as
  /// wanting attention.
  Future<void> present({String? activationToken}) => _call('present', activationToken);
  Future<void> toggleMaximize() => _call('toggleMaximize');
  Future<void> toggleFullscreen() => _call('toggleFullscreen');
  Future<void> close() => _call('close');

  /// Turns down a request to close, for an app that has to ask something first.
  Future<void> stayOpen() => _call('stayOpen');

  /// Opens [uri] in the desktop's app for it (the browser, for a web page) and
  /// brings that app forward. Answers false where the runner could not: then
  /// nothing was opened.
  static Future<bool> openUri(String uri) async {
    try {
      return await _channel.invokeMethod<bool>('openUri', uri) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Rounds the window's corners by [radius] while it floats (they are
  /// square when maximized, tiled or full screen).
  Future<void> setCornerRadius(double radius) => _call('setCornerRadius', radius);

  /// Asks for what is behind the window to be blurred, and learns whether it is.
  Future<void> setBlur(bool enabled) async {
    final on = await _call('setBlur', enabled) == true;
    if (on != _blurred) {
      _blurred = on;
      notifyListeners();
    }
  }

  Future<Object?> _call(String method, [Object? argument]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, argument);
    } on MissingPluginException {
      return null; // no runner: tests, or the phone
    }
  }

  Future<Object?> _handle(MethodCall call) async {
    switch (call.method) {
      case 'state':
        _update(WindowState.fromChannel(call.arguments));
      case 'closeRequested':
        final save = onCloseRequested;
        if (save == null) {
          await close();
        } else {
          await save();
        }
    }
    return null;
  }

  void _update(WindowState state) {
    _state = state;
    notifyListeners();
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }
}
