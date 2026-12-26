cmake_minimum_required(VERSION 3.13)
project(cosmic_kit LANGUAGES C CXX)

# Flutter looks for the plugin by this name.
set(PLUGIN_NAME "cosmic_kit_plugin")

# Frosted glass speaks a Wayland protocol GTK does not know; wayland-scanner
# (from libwayland-dev, which GTK's dev package already needs) turns its XML
# into C.
find_program(WAYLAND_SCANNER wayland-scanner REQUIRED)
pkg_check_modules(WAYLAND_CLIENT REQUIRED IMPORTED_TARGET wayland-client)
set(BACKGROUND_EFFECT_XML "${CMAKE_CURRENT_SOURCE_DIR}/protocols/ext-background-effect-v1.xml")
set(PROTOCOL_DIR "${CMAKE_CURRENT_BINARY_DIR}/protocols")
file(MAKE_DIRECTORY "${PROTOCOL_DIR}")
add_custom_command(
  OUTPUT "${PROTOCOL_DIR}/ext-background-effect-v1-client-protocol.h"
         "${PROTOCOL_DIR}/ext-background-effect-v1-protocol.c"
  COMMAND "${WAYLAND_SCANNER}" client-header "${BACKGROUND_EFFECT_XML}"
          "${PROTOCOL_DIR}/ext-background-effect-v1-client-protocol.h"
  COMMAND "${WAYLAND_SCANNER}" private-code "${BACKGROUND_EFFECT_XML}"
          "${PROTOCOL_DIR}/ext-background-effect-v1-protocol.c"
  DEPENDS "${BACKGROUND_EFFECT_XML}"
)

add_library(${PLUGIN_NAME} SHARED
  "cosmic_kit_application.cc"
  "cosmic_kit_plugin.cc"
  "frost.cc"
  "window_channel.cc"
  "window_size.cc"
  "${PROTOCOL_DIR}/ext-background-effect-v1-protocol.c"
)
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)

target_include_directories(${PLUGIN_NAME}
  PRIVATE "${PROTOCOL_DIR}"
  INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter PkgConfig::GTK PkgConfig::WAYLAND_CLIENT)
