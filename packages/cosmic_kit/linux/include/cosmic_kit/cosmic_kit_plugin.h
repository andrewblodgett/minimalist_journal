#ifndef FLUTTER_PLUGIN_COSMIC_KIT_PLUGIN_H_
#define FLUTTER_PLUGIN_COSMIC_KIT_PLUGIN_H_

#include <flutter_linux/flutter_linux.h>

G_BEGIN_DECLS

// Connects the window to Dart's AppWindow. Flutter calls this at startup, by
// the name it works out from the plugin's.
__attribute__((visibility("default"))) void cosmic_kit_plugin_register_with_registrar(
    FlPluginRegistrar* registrar);

G_END_DECLS

#endif  // FLUTTER_PLUGIN_COSMIC_KIT_PLUGIN_H_
