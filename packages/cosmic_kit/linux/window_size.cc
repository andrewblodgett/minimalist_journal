#include "window_size.h"

// How long the window keeps a size before it is saved, so that dragging an edge
// saves once and not at every pixel.
static const guint kSettlesMs = 500;

static const char* kGroup = "window";
static const char* kDataKey = "cosmic-kit-window-size";

typedef struct {
  int width, height;  // while floating
  gboolean maximized;
} WindowSize;

typedef struct {
  gchar* path;
  WindowSize size;
  gboolean edge_to_edge;  // maximized, tiled or full screen
  guint save_timeout;     // the wait before saving, while it runs
} Memory;

static const int kEdgeToEdge =
    GDK_WINDOW_STATE_MAXIMIZED | GDK_WINDOW_STATE_FULLSCREEN | GDK_WINDOW_STATE_TILED |
    GDK_WINDOW_STATE_TOP_TILED | GDK_WINDOW_STATE_RIGHT_TILED |
    GDK_WINDOW_STATE_BOTTOM_TILED | GDK_WINDOW_STATE_LEFT_TILED;

// The largest screen's size: a window saved on a big monitor since unplugged
// would otherwise open with its edges out of reach. FALSE if it is not known.
static gboolean largest_screen(int* width, int* height) {
  GdkDisplay* display = gdk_display_get_default();
  *width = *height = 0;
  for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
    GdkRectangle area;
    gdk_monitor_get_workarea(gdk_display_get_monitor(display, i), &area);
    *width = MAX(*width, area.width);
    *height = MAX(*height, area.height);
  }
  return *width > 0 && *height > 0;
}

// Replaces the parts of `size` that were saved at `path`.
static void load(const gchar* path, WindowSize* size) {
  g_autoptr(GKeyFile) file = g_key_file_new();
  if (g_key_file_load_from_file(file, path, G_KEY_FILE_NONE, nullptr)) {
    int width = g_key_file_get_integer(file, kGroup, "width", nullptr);
    int height = g_key_file_get_integer(file, kGroup, "height", nullptr);
    if (width > 0 && height > 0) {
      size->width = width;
      size->height = height;
    }
    size->maximized = g_key_file_get_boolean(file, kGroup, "maximized", nullptr);
  }
  int widest, tallest;
  if (largest_screen(&widest, &tallest)) {
    size->width = MIN(size->width, widest);
    size->height = MIN(size->height, tallest);
  }
}

static void save(Memory* self) {
  g_autoptr(GKeyFile) file = g_key_file_new();
  g_key_file_set_integer(file, kGroup, "width", self->size.width);
  g_key_file_set_integer(file, kGroup, "height", self->size.height);
  g_key_file_set_boolean(file, kGroup, "maximized", self->size.maximized);
  g_autoptr(GError) error = nullptr;
  if (!g_key_file_save_to_file(file, self->path, &error)) {
    g_warning("The window's size could not be saved: %s", error->message);
  }
}

static gboolean save_when_settled(gpointer data) {
  Memory* self = static_cast<Memory*>(data);
  self->save_timeout = 0;  // this source ends when it returns
  save(self);
  return G_SOURCE_REMOVE;
}

static void note(Memory* self, WindowSize size) {
  if (size.width == self->size.width && size.height == self->size.height &&
      size.maximized == self->size.maximized) {
    return;
  }
  self->size = size;
  g_clear_handle_id(&self->save_timeout, g_source_remove);
  self->save_timeout = g_timeout_add(kSettlesMs, save_when_settled, self);
}

static gboolean on_state_changed(GtkWidget* widget, GdkEventWindowState* event, gpointer data) {
  Memory* self = static_cast<Memory*>(data);
  self->edge_to_edge = (event->new_window_state & kEdgeToEdge) != 0;
  WindowSize size = self->size;
  size.maximized = (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  note(self, size);
  return FALSE;
}

static void on_size_allocate(GtkWidget* widget, GdkRectangle* allocation, gpointer data) {
  Memory* self = static_cast<Memory*>(data);
  // Edge to edge, its size is the screen's, not its own.
  if (self->edge_to_edge) return;
  note(self, {allocation->width, allocation->height, self->size.maximized});
}

static void memory_free(gpointer data) {
  Memory* self = static_cast<Memory*>(data);
  if (self->save_timeout != 0) {
    g_clear_handle_id(&self->save_timeout, g_source_remove);
    save(self);
  }
  g_free(self->path);
  g_free(self);
}

void window_size_remember(GtkWindow* window, const char* folder, int width, int height) {
  Memory* self = g_new0(Memory, 1);
  self->path = g_build_filename(g_get_user_data_dir(), folder, "window.ini", nullptr);
  self->size = {width, height, FALSE};
  load(self->path, &self->size);
  // Until the window says otherwise, one that opens maximized is.
  self->edge_to_edge = self->size.maximized;

  gtk_window_set_default_size(window, self->size.width, self->size.height);
  if (self->size.maximized) gtk_window_maximize(window);
  g_signal_connect(window, "window-state-event", G_CALLBACK(on_state_changed), self);
  g_signal_connect(window, "size-allocate", G_CALLBACK(on_size_allocate), self);
  g_object_set_data_full(G_OBJECT(window), kDataKey, self, memory_free);
}
