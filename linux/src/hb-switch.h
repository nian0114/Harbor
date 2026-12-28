#ifndef HB_SWITCH_H
#define HB_SWITCH_H

#include <gtk/gtk.h>

/* Construct the shared Harbor blue tactile GTK switch. The returned widget is
 * still a GtkSwitch and can be used with the native notify::active contract. */
GtkWidget *hb_switch_new(void);

#endif
