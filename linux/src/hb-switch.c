#include "hb-switch.h"

GtkWidget *hb_switch_new(void)
{
    GtkWidget *sw = gtk_switch_new();
    gtk_widget_add_css_class(sw, "hb-switch");
    gtk_widget_set_focusable(sw, TRUE);
    return sw;
}
