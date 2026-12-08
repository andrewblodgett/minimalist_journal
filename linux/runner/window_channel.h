// The app draws its own title bar and frame, so the window has no decorations
// and the Dart side asks for moving, resizing, maximizing and closing over the
// "journal/window" method channel.
//
// Dart to C:
//   startMove                      begin moving with the pointer that is down
//   startResize(edge)              begin resizing; edge is "top", "bottomLeft"…
//   minimize, toggleMaximize, toggleFullscreen
//   setFrost(bool) -> bool         blur the background; answers whether it is on
//   state -> map                   the current state (also sent on every change)
//   close                          really close (the app has saved)
//
// C to Dart:
//   state(map)                     {maximized, fullscreen, cornerRadius,
//                                   frostAvailable}
//   closeRequested                 the user closed the window from outside the
//                                  app; Dart saves, then calls close

#ifndef RUNNER_WINDOW_CHANNEL_H_
#define RUNNER_WINDOW_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Attaches the channel to `window`, which owns it from then on. Call after the
// view is realized.
void window_channel_attach(GtkWindow* window, FlView* view);

#endif  // RUNNER_WINDOW_CHANNEL_H_
