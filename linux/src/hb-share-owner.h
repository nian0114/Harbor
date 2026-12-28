#ifndef HB_SHARE_OWNER_H
#define HB_SHARE_OWNER_H

#include <adwaita.h>
#include <harbor/session.h>

G_BEGIN_DECLS

/* Page-owned shared action/status, owner notifications and tab routing.
 * The caller stops sharing before releasing the borrowed session.
 * Rebinding and page destruction disconnect the previous binding. */
gboolean hb_share_owner_active(hb_session *sess);
void hb_share_owner_wire(GtkWidget *page, hb_session *sess,
                         GtkWidget *share_btn,
                         GtkWidget *share_status, const char *tab_id);

G_END_DECLS

#endif
