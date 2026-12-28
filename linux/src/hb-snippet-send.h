#ifndef HB_SNIPPET_SEND_H
#define HB_SNIPPET_SEND_H

#include <gtk/gtk.h>
#include <harbor/session.h>
#include "hb-store.h"

G_BEGIN_DECLS

/* scope 匹配：NULL/""/"global"/"全局" → 全局；"host:<id>"；
 * "group:<name>"（需 group 非空且相等）。 */
gboolean hb_snippet_scope_match(const char *scope, const char *host_id,
                                const char *group);

/* Allocated reference (g_free): canonical ID/explicit empty wins. Legacy
 * snippet titles resolve only when unique; missing/ambiguous references stay
 * intact for explicit selection. Never reinterpret UUID references as titles. */
char *hb_snippet_startup_reference(const hb_obj *host, hb_vault *vault);

/* Capture the active session or exact broadcast pane set before opening variables.
 * Busy/unknown input and broadcast require explicit confirmation. Revalidate the
 * live snippet, original target bindings and input snapshots before enqueueing;
 * stale requests never follow changed focus or reconnect to a new session. */
void hb_snippet_send(GtkWidget *win, HbStore *store, const char *snippet_id);

/* Startup snippet: parent must be the session page owning sess. Captures that
 * binding, independent of focus/broadcast; stale targets are never retargeted. */
void hb_snippet_send_to_session(GtkWidget *parent, hb_session *sess,
                                HbStore *store, const char *snippet_id);

G_END_DECLS

#endif
