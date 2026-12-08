#ifndef HB_MANAGE_H
#define HB_MANAGE_H
#include "srv.h"

bool hbm_migrate(sqlite3 *db, GError **err);
/* NULL value = missing setting; false = storage error. */
bool hbm_get(sqlite3 *db, const char *name, char **value);
bool hbm_set(sqlite3 *db, const char *name, const char *value);
int hbm_registration_open(sqlite3 *db);
int hbm_account_enabled(sqlite3 *db, const char *id);
bool hbm_audit(hb_srv *srv, SoupServerMessage *msg, const char *action,
               const char *account, const char *detail);
bool hbm_finish(sqlite3 *db, bool ok);
bool hbm_revoke_devices(sqlite3 *db, const char *account, const char *except);
void hbm_notify_account(hb_srv *srv, const char *account, const char *except);
void hbm_accounts(hb_srv *srv, SoupServerMessage *msg, const char *path, GHashTable *query);
void hbm_audit_list(hb_srv *srv, SoupServerMessage *msg, GHashTable *query);
void hbm_policy(hb_srv *srv, SoupServerMessage *msg);
/* Shared browser boundaries; cookie authentication is scoped to /account/api/. */
bool hb_same_origin(SoupServerMessage *msg);
char *hb_cookie(SoupServerMessage *msg, const char *name);
bool hb_web_path(SoupServerMessage *msg);
bool hb_web_authorize(hb_srv *srv, SoupServerMessage *msg, char **token);
void hb_web_session(hb_srv *srv, SoupServerMessage *msg, const char *token, JsonBuilder *b);
void hb_account_attach(hb_srv *srv);
void hb_account_dispatch(hb_srv *srv, SoupServerMessage *msg, const char *path, GHashTable *query);
void hb_account_session(hb_srv *srv, SoupServerMessage *msg);
void hb_password_job(hb_srv *srv, SoupServerMessage *msg, const char *password,
                     const char *new_password, const char *stored,
                     void (*done)(bool, const char *, void *), void *data, GDestroyNotify free_data);
/* Administrator security JSON is kept in the database, separate from users. */
bool hba_bootstrap(hb_srv *srv, const char *password, GError **err);
JsonObject *hba_state(hb_srv *srv);
bool hba_save(hb_srv *srv, JsonObject *state);
int64_t hba_version(hb_srv *srv);
bool hba_proof(hb_srv *srv, SoupServerMessage *msg, JsonObject *state, const char *code);
void hba_security(hb_srv *srv, SoupServerMessage *msg, const char *action);
bool hb_admin_check(hb_srv *srv, SoupServerMessage *msg);
void hb_admin_security_changed(hb_srv *srv, SoupServerMessage *msg, int64_t version);
#endif
