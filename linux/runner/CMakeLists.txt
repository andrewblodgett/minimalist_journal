cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES C CXX)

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

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "window_channel.cc"
  "frost.cc"
  "${PROTOCOL_DIR}/ext-background-effect-v1-protocol.c"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::WAYLAND_CLIENT)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}" "${PROTOCOL_DIR}")
