#ifndef HB_AGENT_BACKEND_H
#define HB_AGENT_BACKEND_H
#include <gio/gio.h>
G_BEGIN_DECLS
typedef struct HbAgentBackend HbAgentBackend;
/* Runs on the private broker worker. Reply is allocated with g_malloc and
 * scrubbed by the backend. The callback must promptly honor cancellation. */
typedef char *(*HbAgentAuthorize)(const char *token,const char *prompt,gboolean signing,
                                GCancellable *cancel,gpointer user_data);
HbAgentBackend *hb_agent_backend_new(const char *directory,const char *helper,
    HbAgentAuthorize authorize,gpointer user_data);
gboolean hb_agent_backend_start(HbAgentBackend *backend,const char *sign_token,GError **error);
gboolean hb_agent_backend_add(HbAgentBackend *backend,const char *private_key,gboolean confirmation,
    const char *import_token,GError **error);
gboolean hb_agent_backend_remove_all(HbAgentBackend *backend,GError **error);
const char *hb_agent_backend_socket(HbAgentBackend *backend);
/* Thread-safe immediate revocation. Stop/free after any active start/import
 * call has returned; authorization callbacks must honor the cancellable. */
void hb_agent_backend_cancel(HbAgentBackend *backend);
void hb_agent_backend_stop(HbAgentBackend *backend);
void hb_agent_backend_free(HbAgentBackend *backend);
G_END_DECLS
#endif
