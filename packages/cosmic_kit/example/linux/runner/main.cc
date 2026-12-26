#include <cosmic_kit/cosmic_kit_application.h>

#include "flutter/generated_plugin_registrant.h"

int main(int argc, char** argv) {
  CosmicKitWindow window = {};
  window.application_id = APPLICATION_ID;
  window.title = "COSMIC kit";
  window.width = 1000;
  window.height = 760;
  window.min_width = 520;
  window.min_height = 360;
  return cosmic_kit_run(argc, argv, &window, fl_register_plugins);
}
