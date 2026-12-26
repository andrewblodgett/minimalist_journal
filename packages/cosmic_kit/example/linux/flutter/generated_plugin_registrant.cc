//
//  Generated file. Do not edit.
//

// clang-format off

#include "generated_plugin_registrant.h"

#include <cosmic_kit/cosmic_kit_plugin.h>

void fl_register_plugins(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) cosmic_kit_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "CosmicKitPlugin");
  cosmic_kit_plugin_register_with_registrar(cosmic_kit_registrar);
}
