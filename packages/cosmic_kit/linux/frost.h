// Frosted glass: asks the Wayland compositor to blur whatever is behind the
// window, through the ext-background-effect-v1 protocol (COSMIC, KWin).
//
// On any other compositor, or on X11, frost_new returns nullptr and the app
// keeps its background opaque.

#ifndef COSMIC_KIT_FROST_H_
#define COSMIC_KIT_FROST_H_

#include <gtk/gtk.h>

typedef struct _Frost Frost;

// Connects to the compositor behind `window`. Returns nullptr when it cannot
// blur. Call after the window is realized.
Frost* frost_new(GtkWindow* window);

// Blurs the window's rectangle, minus corners of `corner_radius` pixels, or
// removes the blur when `enabled` is false. Takes effect at the next frame.
void frost_update(Frost* frost, gboolean enabled, int width, int height, int corner_radius);

void frost_free(Frost* frost);

#endif  // COSMIC_KIT_FROST_H_
