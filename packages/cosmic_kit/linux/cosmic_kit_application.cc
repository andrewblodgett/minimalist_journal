#include "include/cosmic_kit/cosmic_kit_application.h"

#include "window_channel.h"
#include "window_size.h"

#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

typedef struct {
  const CosmicKitWindow* window;
  void (*register_plugins)(FlPluginRegistry* registry);
  char** dart_arguments;
} App;

// The window draws nothing itself: no title bar or frame (the app draws its
// own, so it is the same on every page), and no background, so that where the
// app paints with transparency the desktop, blurred, shows through.
static void make_window_bare(GtkWindow* window) {
  gtk_window_set_decorated(window, FALSE);
  GdkScreen* screen = gtk_window_get_screen(window);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual != nullptr && gdk_screen_is_composited(screen)) {
    gtk_widget_set_visual(GTK_WIDGET(window), visual);
  }
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css, "window { background: transparent; }", -1, nullptr);
  gtk_style_context_add_provider_for_screen(screen, GTK_STYLE_PROVIDER(css),
                                            GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
}

// GTK tells a compositor that offers to draw title bars (COSMIC and KDE do, through
// KDE's decoration protocol) to draw one on any window without GTK's own, which a
// bare window is. Say instead that the app draws its own, so there is only one.
// GTK sends this when the window is first shown, so call it before then.
static void keep_compositor_title_bar_off(GtkWindow* window) {
#ifdef GDK_WINDOWING_WAYLAND
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
  if (gdk_window != nullptr && GDK_IS_WAYLAND_WINDOW(gdk_window)) {
    gdk_wayland_window_announce_csd(gdk_window);
  }
#endif
}

static void show_window(FlView* view, gpointer data) {
  gtk_widget_show(GTK_WIDGET(data));
}

static void on_activate(GApplication* application, gpointer data) {
  App* app = static_cast<App*>(data);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_title(window, app->window->title);
  if (app->window->data_folder != nullptr) {
    window_size_remember(window, app->window->data_folder, app->window->width,
                         app->window->height);
  } else {
    gtk_window_set_default_size(window, app->window->width, app->window->height);
  }
  GdkGeometry smallest = {};
  smallest.min_width = app->window->min_width;
  smallest.min_height = app->window->min_height;
  gtk_window_set_geometry_hints(window, nullptr, &smallest, GDK_HINT_MIN_SIZE);
  make_window_bare(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, app->dart_arguments);
  // Draw with Skia rather than Impeller, Flutter's newer renderer: on Linux,
  // Impeller still shows blank or half-drawn frames on some GPUs, which in a
  // see-through window flash the desktop behind it (flutter/flutter#192915,
  // #172079).
  fl_dart_project_set_enable_impeller(project, FALSE);

  FlView* view = fl_view_new(project);
  GdkRGBA transparent = {0, 0, 0, 0};
  fl_view_set_background_color(view, &transparent);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Shown once Flutter has drawn something, so it never flashes empty. It is
  // realized now so that Flutter can start drawing.
  g_signal_connect(view, "first-frame", G_CALLBACK(show_window), window);
  window_channel_watch_close(window);
  gtk_widget_realize(GTK_WIDGET(view));  // and the window with it
  keep_compositor_title_bar_off(window);

  app->register_plugins(FL_PLUGIN_REGISTRY(view));
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

int cosmic_kit_run(int argc,
                   char** argv,
                   const CosmicKitWindow* window,
                   void (*register_plugins)(FlPluginRegistry* registry)) {
  // The program's name is how the desktop finds the app's .desktop file, and
  // so its icon.
  g_set_prgname(window->application_id);

  // All arguments but the program's own name go to Dart's main(). GTK is given
  // none, so it does not take any for itself.
  App app = {window, register_plugins, argv + 1};
  g_autoptr(GtkApplication) application =
      gtk_application_new(window->application_id, G_APPLICATION_NON_UNIQUE);
  g_signal_connect(application, "activate", G_CALLBACK(on_activate), &app);
  return g_application_run(G_APPLICATION(application), 1, argv);
}
