// The window's size, kept between runs.

#ifndef COSMIC_KIT_WINDOW_SIZE_H_
#define COSMIC_KIT_WINDOW_SIZE_H_

#include <gtk/gtk.h>

// Gives `window` the size it had when the app last ran, made to fit the screens
// there are now, or `width` by `height` the first time; then keeps noting its
// size, in window.ini in `folder` of the user's data folder. Call before the
// window is realized.
void window_size_remember(GtkWindow* window, const char* folder, int width, int height);

#endif  // COSMIC_KIT_WINDOW_SIZE_H_
