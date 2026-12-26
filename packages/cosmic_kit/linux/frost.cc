#include "frost.h"

#include <gdk/gdkwayland.h>
#include <math.h>
#include <string.h>
#include <wayland-client.h>

#include "ext-background-effect-v1-client-protocol.h"

struct _Frost {
  GtkWindow* window;
  struct wl_display* display;
  // Our own queue, so binding globals never dispatches GTK's events.
  struct wl_event_queue* queue;
  struct wl_registry* registry;
  struct wl_compositor* compositor;
  struct ext_background_effect_manager_v1* manager;
  struct ext_background_effect_surface_v1* effect;
  struct wl_surface* surface;  // the one `effect` belongs to
  gboolean told_capabilities;
  uint32_t capabilities;
};

// The XML this was built from gives `blur` the value 0 in a bitfield, which no
// flag can test, and a corrected copy would give it 1. So a compositor that
// advertises the manager is taken to blur, unless it answers with flags that
// are nonzero yet lack bit 1.
static gboolean can_blur(Frost* frost) {
  if (frost->manager == nullptr) return FALSE;
  if (!frost->told_capabilities || frost->capabilities == 0) return TRUE;
  return (frost->capabilities & 1) != 0;
}

static void manager_capabilities(void* data,
                                 struct ext_background_effect_manager_v1* manager,
                                 uint32_t flags) {
  Frost* frost = static_cast<Frost*>(data);
  frost->told_capabilities = TRUE;
  frost->capabilities = flags;
}

static const struct ext_background_effect_manager_v1_listener manager_listener = {
    manager_capabilities,
};

static void registry_global(void* data,
                            struct wl_registry* registry,
                            uint32_t name,
                            const char* interface,
                            uint32_t version) {
  Frost* frost = static_cast<Frost*>(data);
  if (strcmp(interface, wl_compositor_interface.name) == 0) {
    frost->compositor = static_cast<struct wl_compositor*>(
        wl_registry_bind(registry, name, &wl_compositor_interface, 1));
  } else if (strcmp(interface, ext_background_effect_manager_v1_interface.name) == 0) {
    frost->manager = static_cast<struct ext_background_effect_manager_v1*>(
        wl_registry_bind(registry, name, &ext_background_effect_manager_v1_interface, 1));
    ext_background_effect_manager_v1_add_listener(frost->manager, &manager_listener, frost);
  }
}

static void registry_global_remove(void* data, struct wl_registry* registry, uint32_t name) {}

static const struct wl_registry_listener registry_listener = {
    registry_global,
    registry_global_remove,
};

Frost* frost_new(GtkWindow* window) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  if (!GDK_IS_WAYLAND_DISPLAY(display)) return nullptr;

  Frost* frost = g_new0(Frost, 1);
  frost->window = window;
  frost->display = gdk_wayland_display_get_wl_display(display);
  frost->queue = wl_display_create_queue(frost->display);

  struct wl_display* wrapper =
      static_cast<struct wl_display*>(wl_proxy_create_wrapper(frost->display));
  wl_proxy_set_queue(reinterpret_cast<struct wl_proxy*>(wrapper), frost->queue);
  frost->registry = wl_display_get_registry(wrapper);
  wl_proxy_wrapper_destroy(wrapper);
  wl_registry_add_listener(frost->registry, &registry_listener, frost);

  wl_display_roundtrip_queue(frost->display, frost->queue);  // the globals
  wl_display_roundtrip_queue(frost->display, frost->queue);  // their first events

  if (frost->compositor == nullptr || !can_blur(frost)) {
    frost_free(frost);
    return nullptr;
  }
  return frost;
}

// The effect object belongs to one wl_surface; GTK may replace the surface
// when the window is hidden and shown again.
static gboolean attach(Frost* frost) {
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(frost->window));
  if (gdk_window == nullptr) return FALSE;
  struct wl_surface* surface = gdk_wayland_window_get_wl_surface(gdk_window);
  if (surface == nullptr) return FALSE;
  if (surface == frost->surface) return TRUE;
  g_clear_pointer(&frost->effect, ext_background_effect_surface_v1_destroy);
  frost->effect = ext_background_effect_manager_v1_get_background_effect(frost->manager, surface);
  frost->surface = surface;
  return TRUE;
}

// A rectangle with rounded corners, as the horizontal strips a wl_region holds.
static struct wl_region* rounded_region(Frost* frost, int width, int height, int radius) {
  struct wl_region* region = wl_compositor_create_region(frost->compositor);
  radius = MIN(radius, MIN(width, height) / 2);
  wl_region_add(region, 0, radius, width, height - 2 * radius);
  for (int row = 0; row < radius; row++) {
    // How far the circle is from the side at the middle of this pixel row.
    double rise = radius - row - 0.5;
    int inset = (int)ceil(radius - sqrt((double)radius * radius - rise * rise));
    wl_region_add(region, inset, row, width - 2 * inset, 1);
    wl_region_add(region, inset, height - 1 - row, width - 2 * inset, 1);
  }
  return region;
}

void frost_update(Frost* frost, gboolean enabled, int width, int height, int corner_radius) {
  // Pick up capability changes the compositor sent since last time.
  wl_display_dispatch_queue_pending(frost->display, frost->queue);
  if (!attach(frost)) return;

  if (enabled && can_blur(frost) && width > 0 && height > 0) {
    struct wl_region* region = rounded_region(frost, width, height, corner_radius);
    ext_background_effect_surface_v1_set_blur_region(frost->effect, region);
    wl_region_destroy(region);
  } else {
    ext_background_effect_surface_v1_set_blur_region(frost->effect, nullptr);
  }
  // The region applies at the surface's next commit, which the next frame makes.
  gtk_widget_queue_draw(GTK_WIDGET(frost->window));
}

void frost_free(Frost* frost) {
  if (frost == nullptr) return;
  g_clear_pointer(&frost->effect, ext_background_effect_surface_v1_destroy);
  g_clear_pointer(&frost->manager, ext_background_effect_manager_v1_destroy);
  g_clear_pointer(&frost->compositor, wl_compositor_destroy);
  g_clear_pointer(&frost->registry, wl_registry_destroy);
  g_clear_pointer(&frost->queue, wl_event_queue_destroy);
  g_free(frost);
}
