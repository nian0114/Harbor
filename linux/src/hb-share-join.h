#ifndef HB_SHARE_JOIN_H
#define HB_SHARE_JOIN_H

#include <adwaita.h>

/* Present a guest join form owned by the parent's window. The dialog owns the
 * pending request and transfers a successful peer to that window's viewer. */
AdwDialog *hb_share_join_present(GtkWidget *parent);

#endif
