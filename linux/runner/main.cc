#include <cosmic_kit/cosmic_kit_application.h>

#include "flutter/generated_plugin_registrant.h"

int main(int argc, char** argv) {
  CosmicKitWindow window = {};
  window.application_id = APPLICATION_ID;
  window.title = "Journal";
  window.width = 1200;
  window.height = 800;
  window.min_width = 520;
  window.min_height = 360;
  window.data_folder = "minimalist-journal";
  return cosmic_kit_run(argc, argv, &window, fl_register_plugins);
}
