#ifndef COSMIC_KIT_APPLICATION_H_
#define COSMIC_KIT_APPLICATION_H_

#include <flutter_linux/flutter_linux.h>

G_BEGIN_DECLS

// What differs from app to app in how its window opens. Sizes are in logical
// pixels.
typedef struct {
  const char* application_id;  // the one its .desktop file is named after
  const char* title;
  int width, height;
  int min_width, min_height;

  // The app's folder in the user's data folder, for the window to open at the
  // size it had last time. Null to open at `width` by `height` every time.
  const char* data_folder;
} CosmicKitWindow;

// Opens `window` and runs the Flutter app in it: the whole of an app's main().
// `register_plugins` is the app's fl_register_plugins. Returns the exit status.
__attribute__((visibility("default"))) int cosmic_kit_run(
    int argc,
    char** argv,
    const CosmicKitWindow* window,
    void (*register_plugins)(FlPluginRegistry* registry));

G_END_DECLS

#endif  // COSMIC_KIT_APPLICATION_H_
