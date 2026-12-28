#ifndef HARBOR_LINUX_FONT_H
#define HARBOR_LINUX_FONT_H

#include <gtk/gtk.h>
#include <string.h>
#include <glib/gi18n.h>

static inline void hb_font_item_setup(GtkSignalListItemFactory *factory, GtkListItem *item, gpointer data)
{
    (void)factory; (void)data;
    GtkWidget *label = gtk_label_new(NULL);
    gtk_label_set_xalign(GTK_LABEL(label), 0);
    gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
    gtk_list_item_set_child(item, label);
}

static inline void hb_font_item_bind(GtkSignalListItemFactory *factory, GtkListItem *item, gpointer data)
{
    (void)factory; (void)data;
    GtkStringObject *value = GTK_STRING_OBJECT(gtk_list_item_get_item(item));
    const char *name = value ? gtk_string_object_get_string(value) : "";
    gtk_label_set_text(GTK_LABEL(gtk_list_item_get_child(item)),
        !strcmp(name, "system") ? _("系统默认（等宽）") : name);
}

static inline void hb_font_install_factory(GtkDropDown *dropdown)
{
    GtkListItemFactory *factory = gtk_signal_list_item_factory_new();
    g_signal_connect(factory, "setup", G_CALLBACK(hb_font_item_setup), NULL);
    g_signal_connect(factory, "bind", G_CALLBACK(hb_font_item_bind), NULL);
    gtk_drop_down_set_factory(dropdown, factory);
    gtk_drop_down_set_list_factory(dropdown, factory);
    g_object_unref(factory);
}

/* Persist the requested identifier; only rendering resolves platform aliases.
 * Pango/fontconfig chooses the first available family in these ordered lists. */
static inline const char *hb_font_family_stack(const char *family)
{
    if (!family || !*family || !g_ascii_strcasecmp(family, "system") ||
        !g_ascii_strcasecmp(family, "ui-monospace") ||
        !g_ascii_strcasecmp(family, "monospace")) return "Monospace";
    if (!g_ascii_strcasecmp(family, "SF Mono"))
        return "SF Mono,JetBrains Mono,Menlo,Monospace";
    if (!g_ascii_strcasecmp(family, "Menlo"))
        return "Menlo,Monaco,Cascadia Mono,Consolas,Monospace";
    if (!g_ascii_strcasecmp(family, "Fira Code"))
        return "Fira Code,SF Mono,Monospace,Menlo";
    return family;
}

/* Synced/custom names can be absent from the installed-font picker. Keep them
 * selectable so saving another setting never silently overwrites that choice. */
static inline void hb_font_select_requested(GtkDropDown *dropdown, const char *family)
{
    const char *requested = family && *family ? family : "Monospace";
    GtkStringList *model = GTK_STRING_LIST(gtk_drop_down_get_model(dropdown));
    guint count = g_list_model_get_n_items(G_LIST_MODEL(model));
    for (guint i = 0; i < count; i++) {
        if (!strcmp(gtk_string_list_get_string(model, i), requested)) {
            gtk_drop_down_set_selected(dropdown, i);
            return;
        }
    }
    gtk_string_list_append(model, requested);
    gtk_drop_down_set_selected(dropdown, count);
}

#endif
