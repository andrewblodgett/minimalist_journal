// The app draws its own title bar and frame, so the window has no decorations
// and the Dart side asks for moving, resizing, maximizing and closing over the
// "cosmic_kit/window" method channel.
//
// Dart to C:
//   startMove                      begin moving with the pointer that is down
//   startResize(edge)              begin resizing; edge is "top", "bottomLeft"…
//   minimize, toggleMaximize, toggleFullscreen
//   present(token or null)         bring the window forward (the app was launched
//                                  again), with that launch's activation token
//   openUri(uri) -> bool           open in the desktop's app for it, focused
//   setCornerRadius(double)        how round the corners are while floating
//   setBlur(bool) -> bool          blur the background; answers whether it is on
//   state -> map                   the current state (also sent on every change)
//   close                          really close (the app has saved)
//   stayOpen                       do not close after all (the app asks first)
//
// C to Dart:
//   state(map)                     {maximized, fullscreen, cornerRadius,
//                                   blurAvailable}
//   closeRequested                 the user closed the window from outside the
//                                  app; Dart saves, then calls close

#ifndef COSMIC_KIT_WINDOW_CHANNEL_H_
#define COSMIC_KIT_WINDOW_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Attaches the channel to `window`, which owns it from then on. Call after the
// window is realized.
void window_channel_attach(GtkWindow* window, FlBinaryMessenger* messenger);

// Ask the app before the window is closed from outside. Call it before the Flutter
// view is realized: the view then starts answering close requests as well, by
// exiting at once, and the first to answer decides.
void window_channel_watch_close(GtkWindow* window);

#endif  // COSMIC_KIT_WINDOW_CHANNEL_H_
