#ifndef HB_SESSIONS_VIEW_H
#define HB_SESSIONS_VIEW_H
#include <gtk/gtk.h>
#define HB_TYPE_SESSIONS_VIEW (hb_sessions_view_get_type())
G_DECLARE_FINAL_TYPE(HbSessionsView, hb_sessions_view, HB, SESSIONS_VIEW, GtkBox)
GtkWidget *hb_sessions_view_new(void);
#endif
