#include "window_channel.h"

#include <string.h>

#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

#include "frost.h"

// Rounded corners, in logical pixels, when the window floats (not maximized,
// tiled or full screen) on a compositing desktop, until Dart says how round
// the desktop draws them (setCornerRadius). Dart draws them; the blur region
// leaves them out.
static const int kDefaultCornerRadius = 10;

// How long the app gets to save after the user closes the window from outside.
static const guint kCloseGraceSeconds = 10;

static const char* kDataKey = "cosmic-kit-window-channel";

typedef struct {
  GtkWindow* window;
  FlMethodChannel* channel;
  Frost* frost;  // nullptr when the compositor cannot blur
  gboolean frost_enabled;
  int corner_radius;  // while floating
  GdkWindowState state;
  int width, height;
  GdkEvent* last_press;  // the pointer press a move or resize starts from
  gulong press_hook;
  gboolean may_close;
  guint close_timeout;  // the grace period after a close request, while it runs
} WindowChannel;

static const GdkWindowState kEdgeToEdge = (GdkWindowState)(
    GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN | GDK_WINDOW_STATE_TILED |
    GDK_WINDOW_STATE_TOP_TILED | GDK_WINDOW_STATE_RIGHT_TILED |
    GDK_WINDOW_STATE_BOTTOM_TILED | GDK_WINDOW_STATE_LEFT_TILED);

static int corner_radius(WindowChannel* self) {
  GdkScreen* screen = gtk_window_get_screen(self->window);
  if (!gdk_screen_is_composited(screen) || (self->state & kEdgeToEdge)) return 0;
  return self->corner_radius;
}

static FlValue* state_value(WindowChannel* self) {
  FlValue* state = fl_value_new_map();
  fl_value_set_string_take(state, "maximized",
                           fl_value_new_bool(self->state & GDK_WINDOW_STATE_MAXIMIZED));
  fl_value_set_string_take(state, "fullscreen",
                           fl_value_new_bool(self->state & GDK_WINDOW_STATE_FULLSCREEN));
  fl_value_set_string_take(state, "cornerRadius", fl_value_new_int(corner_radius(self)));
  fl_value_set_string_take(state, "blurAvailable", fl_value_new_bool(self->frost != nullptr));
  return state;
}

static void send_state(WindowChannel* self) {
  fl_method_channel_invoke_method(self->channel, "state", state_value(self), nullptr, nullptr,
                                  nullptr);
}

static void update_frost(WindowChannel* self) {
  if (self->frost == nullptr) return;
  frost_update(self->frost, self->frost_enabled, self->width, self->height,
               corner_radius(self));
}

// --- moving and resizing ---

static gboolean remember_press(GSignalInvocationHint* hint,
                               guint n_values,
                               const GValue* values,
                               gpointer data) {
  WindowChannel* self = static_cast<WindowChannel*>(data);
  GdkEvent* event = static_cast<GdkEvent*>(g_value_get_boxed(&values[1]));
  if (event != nullptr && event->type == GDK_BUTTON_PRESS) {
    g_clear_pointer(&self->last_press, gdk_event_free);
    self->last_press = gdk_event_copy(event);
  }
  return TRUE;  // keep the hook
}

// The window manager takes the pointer over for the move or resize, so the app
// never sees the button come up. Tell it, or it would think it still held down.
static void release_pointer(WindowChannel* self) {
  GdkEvent* release = gdk_event_copy(self->last_press);
  release->type = GDK_BUTTON_RELEASE;
  gtk_main_do_event(release);
  gdk_event_free(release);
}

static gboolean edge_named(const gchar* name, GdkWindowEdge* edge) {
  static const struct {
    const char* name;
    GdkWindowEdge edge;
  } edges[] = {
      {"topLeft", GDK_WINDOW_EDGE_NORTH_WEST}, {"top", GDK_WINDOW_EDGE_NORTH},
      {"topRight", GDK_WINDOW_EDGE_NORTH_EAST}, {"left", GDK_WINDOW_EDGE_WEST},
      {"right", GDK_WINDOW_EDGE_EAST},          {"bottomLeft", GDK_WINDOW_EDGE_SOUTH_WEST},
      {"bottom", GDK_WINDOW_EDGE_SOUTH},        {"bottomRight", GDK_WINDOW_EDGE_SOUTH_EAST},
  };
  for (const auto& entry : edges) {
    if (strcmp(entry.name, name) == 0) {
      *edge = entry.edge;
      return TRUE;
    }
  }
  return FALSE;
}

// --- closing ---

static gboolean close_now(gpointer data) {
  WindowChannel* self = static_cast<WindowChannel*>(data);
  g_clear_handle_id(&self->close_timeout, g_source_remove);
  self->may_close = TRUE;
  gtk_window_close(self->window);
  return G_SOURCE_REMOVE;
}

static gboolean close_after_grace(gpointer data) {
  WindowChannel* self = static_cast<WindowChannel*>(data);
  self->close_timeout = 0;  // this source ends when it returns
  return close_now(self);
}

// `data` is a reference to the window, so the channel is still alive here.
static void close_request_answered(GObject* object, GAsyncResult* result, gpointer data) {
  g_autoptr(GtkWindow) window = GTK_WINDOW(data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response =
      fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(object), result, &error);
  auto self = static_cast<WindowChannel*>(g_object_get_data(G_OBJECT(window), kDataKey));
  if (self == nullptr || self->may_close) return;
  // No Dart handler (or it failed): nothing will save, so close at once.
  if (response == nullptr || !FL_IS_METHOD_SUCCESS_RESPONSE(response)) close_now(self);
}

static gboolean on_delete(GtkWidget* widget, GdkEvent* event, gpointer data) {
  auto self = static_cast<WindowChannel*>(g_object_get_data(G_OBJECT(widget), kDataKey));
  if (self == nullptr || self->may_close) return FALSE;
  fl_method_channel_invoke_method(self->channel, "closeRequested", nullptr, nullptr,
                                  close_request_answered, g_object_ref(self->window));
  // If the app hangs, the window must still close.
  if (self->close_timeout == 0) {
    self->close_timeout = g_timeout_add_seconds(kCloseGraceSeconds, close_after_grace, self);
  }
  return TRUE;
}

void window_channel_watch_close(GtkWindow* window) {
  g_signal_connect(window, "delete-event", G_CALLBACK(on_delete), nullptr);
}

// --- coming forward ---

// A Wayland compositor gives a window focus only for something the user did.
// `token` is its proof that they did: the launcher got it from the compositor
// and gave it to the copy of the app it started, which handed it to this one.
static void present(WindowChannel* self, const gchar* token) {
#ifdef GDK_WINDOWING_WAYLAND
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(self->window));
  if (token != nullptr && GDK_IS_WAYLAND_DISPLAY(display)) {
    gdk_wayland_display_set_startup_notification_id(display, token);
  }
#endif
  gtk_window_present(self->window);
}

// --- opening links ---

// Opens `uri` in the app the desktop has chosen for it (the browser, for a web
// page). GTK launches it with a Wayland activation token from the compositor,
// which is what lets the browser come to the front: a program started plainly,
// as xdg-open from Dart would be, has no token, and COSMIC (like GNOME and KDE)
// will not give it focus. Answers whether the launch worked.
static gboolean open_uri(WindowChannel* self, const gchar* uri) {
  guint32 time = self->last_press != nullptr ? self->last_press->button.time : GDK_CURRENT_TIME;
  g_autoptr(GError) error = nullptr;
  if (!gtk_show_uri_on_window(self->window, uri, time, &error)) {
    g_warning("Could not open %s: %s", uri, error->message);
    return FALSE;
  }
  return TRUE;
}

// --- the channel ---

static FlMethodResponse* handle(WindowChannel* self, const gchar* method, FlValue* args) {
  if (strcmp(method, "startMove") == 0 || strcmp(method, "startResize") == 0) {
    if (self->last_press == nullptr) return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    GdkEventButton* press = &self->last_press->button;
    if (strcmp(method, "startMove") == 0) {
      gtk_window_begin_move_drag(self->window, press->button, press->x_root, press->y_root,
                                 press->time);
    } else {
      GdkWindowEdge edge;
      if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_STRING ||
          !edge_named(fl_value_get_string(args), &edge)) {
        return FL_METHOD_RESPONSE(
            fl_method_error_response_new("bad-edge", "startResize needs an edge name", nullptr));
      }
      gtk_window_begin_resize_drag(self->window, edge, press->button, press->x_root,
                                   press->y_root, press->time);
    }
    release_pointer(self);
  } else if (strcmp(method, "openUri") == 0) {
    if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_STRING) {
      return FL_METHOD_RESPONSE(
          fl_method_error_response_new("bad-uri", "openUri needs a URI", nullptr));
    }
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(open_uri(self, fl_value_get_string(args)))));
  } else if (strcmp(method, "minimize") == 0) {
    gtk_window_iconify(self->window);
  } else if (strcmp(method, "present") == 0) {
    gboolean has_token = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_STRING;
    present(self, has_token ? fl_value_get_string(args) : nullptr);
  } else if (strcmp(method, "toggleMaximize") == 0) {
    if (self->state & GDK_WINDOW_STATE_MAXIMIZED) {
      gtk_window_unmaximize(self->window);
    } else {
      gtk_window_maximize(self->window);
    }
  } else if (strcmp(method, "toggleFullscreen") == 0) {
    if (self->state & GDK_WINDOW_STATE_FULLSCREEN) {
      gtk_window_unfullscreen(self->window);
    } else {
      gtk_window_fullscreen(self->window);
    }
  } else if (strcmp(method, "setBlur") == 0) {
    self->frost_enabled = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL &&
                          fl_value_get_bool(args);
    update_frost(self);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(
        fl_value_new_bool(self->frost != nullptr && self->frost_enabled)));
  } else if (strcmp(method, "setCornerRadius") == 0) {
    if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_FLOAT) {
      return FL_METHOD_RESPONSE(fl_method_error_response_new(
          "bad-radius", "setCornerRadius needs a number", nullptr));
    }
    int radius = static_cast<int>(fl_value_get_float(args) + 0.5);
    if (radius < 0) radius = 0;
    if (radius != self->corner_radius) {
      self->corner_radius = radius;
      update_frost(self);
      send_state(self);
    }
  } else if (strcmp(method, "state") == 0) {
    return FL_METHOD_RESPONSE(fl_method_success_response_new(state_value(self)));
  } else if (strcmp(method, "close") == 0) {
    g_idle_add(close_now, self);
  } else if (strcmp(method, "stayOpen") == 0) {
    g_clear_handle_id(&self->close_timeout, g_source_remove);
  } else {
    return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

static void on_method_call(FlMethodChannel* channel, FlMethodCall* call, gpointer data) {
  WindowChannel* self = static_cast<WindowChannel*>(data);
  g_autoptr(FlMethodResponse) response =
      handle(self, fl_method_call_get_name(call), fl_method_call_get_args(call));
  fl_method_call_respond(call, response, nullptr);
}

// --- following the window ---

static gboolean on_state_changed(GtkWidget* widget, GdkEventWindowState* event, gpointer data) {
  WindowChannel* self = static_cast<WindowChannel*>(data);
  self->state = event->new_window_state;
  update_frost(self);
  send_state(self);
  return FALSE;
}

static void on_size_allocate(GtkWidget* widget, GdkRectangle* allocation, gpointer data) {
  WindowChannel* self = static_cast<WindowChannel*>(data);
  if (allocation->width == self->width && allocation->height == self->height) return;
  self->width = allocation->width;
  self->height = allocation->height;
  update_frost(self);
}

static gboolean on_map(GtkWidget* widget, GdkEvent* event, gpointer data) {
  update_frost(static_cast<WindowChannel*>(data));
  return FALSE;
}

static void window_channel_free(gpointer data) {
  WindowChannel* self = static_cast<WindowChannel*>(data);
  g_signal_remove_emission_hook(g_signal_lookup("button-press-event", GTK_TYPE_WIDGET),
                                self->press_hook);
  g_clear_handle_id(&self->close_timeout, g_source_remove);
  g_clear_pointer(&self->last_press, gdk_event_free);
  g_clear_pointer(&self->frost, frost_free);
  g_clear_object(&self->channel);
  g_free(self);
}

void window_channel_attach(GtkWindow* window, FlBinaryMessenger* messenger) {
  WindowChannel* self = g_new0(WindowChannel, 1);
  self->window = window;
  self->frost = frost_new(window);
  self->corner_radius = kDefaultCornerRadius;

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(messenger, "cosmic_kit/window", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, on_method_call, self, nullptr);

  self->press_hook = g_signal_add_emission_hook(
      g_signal_lookup("button-press-event", GTK_TYPE_WIDGET), 0, remember_press, self, nullptr);
  g_signal_connect(window, "window-state-event", G_CALLBACK(on_state_changed), self);
  g_signal_connect(window, "size-allocate", G_CALLBACK(on_size_allocate), self);
  g_signal_connect(window, "map-event", G_CALLBACK(on_map), self);

  g_object_set_data_full(G_OBJECT(window), kDataKey, self, window_channel_free);
}
