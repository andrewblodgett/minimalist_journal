#include "include/cosmic_kit/cosmic_kit_plugin.h"

#include "window_channel.h"

void cosmic_kit_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  FlView* view = fl_plugin_registrar_get_view(registrar);
  if (view == nullptr) return;  // running without a window
  GtkWidget* window = gtk_widget_get_toplevel(GTK_WIDGET(view));
  if (!GTK_IS_WINDOW(window)) return;
  window_channel_attach(GTK_WINDOW(window), fl_plugin_registrar_get_messenger(registrar));
}
