/// The window the app draws in, on Linux.
///
/// The window has no title bar or frame of its own: the app draws both, so
/// the top bar looks the same on every page. Moving, resizing, maximizing,
/// closing and frosted glass are asked of the runner (linux/runner/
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
    this.frostAvailable = false,
  });

  factory WindowState.fromChannel(Object? value) {
    final map = value is Map ? value : const {};
    return WindowState(
      maximized: map['maximized'] == true,
      fullscreen: map['fullscreen'] == true,
      cornerRadius: (map['cornerRadius'] as num?)?.toDouble() ?? 0,
      frostAvailable: map['frostAvailable'] == true,
    );
  }

  final bool maximized;
  final bool fullscreen;

  /// Rounded corners when the window floats on a compositing desktop; 0 when
  /// it is maximized, tiled or full screen.
  final double cornerRadius;

  /// Whether the compositor can blur what is behind the window.
  final bool frostAvailable;

  /// Whether the edges can be dragged to resize.
  bool get resizable => !maximized && !fullscreen;
}

class AppWindow extends ChangeNotifier {
  AppWindow({this.onCloseRequested}) {
    _channel.setMethodCallHandler(_handle);
  }

  static const _channel = MethodChannel('journal/window');

  /// Called when the window is closed from outside the app (the desktop's
  /// close button or shortcut). It should save, then call [close]; the window
  /// closes by itself after a few seconds regardless.
  Future<void> Function()? onCloseRequested;

  WindowState get state => _state;
  WindowState _state = const WindowState();

  bool get frosted => _frosted;
  bool _frosted = false;

  /// Learn the window's state. Call once at startup.
  Future<void> connect() async => _update(WindowState.fromChannel(await _call('state')));

  Future<void> startMove() => _call('startMove');
  Future<void> startResize(ResizeEdge edge) => _call('startResize', edge.name);
  Future<void> minimize() => _call('minimize');
  Future<void> toggleMaximize() => _call('toggleMaximize');
  Future<void> toggleFullscreen() => _call('toggleFullscreen');
  Future<void> close() => _call('close');

  /// Ask for frosted glass, and learn whether it is on.
  Future<void> setFrost(bool enabled) async {
    final on = await _call('setFrost', enabled) == true;
    if (on != _frosted) {
      _frosted = on;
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
