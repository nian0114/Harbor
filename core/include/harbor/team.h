#ifndef HB_TEAM_H
#define HB_TEAM_H
#include "vault.h"
#ifdef __cplusplus
extern "C" {
#endif
/* Team vault v1: owner/editor/viewer ACL, authenticated E2EE snapshots.
 * Pure client operations never perform HTTP or mutate a Vault. state outputs
 * contain secrets and MUST be released with hb_secret_free; body/code/info
 * outputs are malloc'd (free). VK is the existing account key, never uploaded.
 * Codes contain public identity only; exchange via a trusted channel. */
hb_err hb_team_create(const char *server,const char *account,const uint8_t vk[32],
                       const char *name,char **state,char **body);
hb_err hb_team_invite(const char *state,char **code);
hb_err hb_team_pending_body(const char *state,char **body);
hb_err hb_team_request_code(const char *state,const uint8_t vk[32],char **code);
hb_err hb_team_join(const char *server,const char *account,const uint8_t vk[32],
                     const char *invite,char **state,char **request_code);
/* operation JSON: {op:"put",item:{id,type,data,secret}}, {op:"delete",id},
 * {op:"rename",name}, {op:"member",request,role:"editor"|"viewer"},
 * {op:"revoke",account}. Roster changes rotate the key and all envelopes. */
hb_err hb_team_prepare(const char *state,const uint8_t vk[32],const char *operation,char **body);
hb_err hb_team_apply(const char *state,const uint8_t vk[32],const char *packet,char **new_state);
hb_err hb_team_revoke_local(const char *state,char **new_state);
/* No private material in info: metadata, member public keys/roles, item names. */
hb_err hb_team_info(const char *state,char **info);
/* Atomic metadata + encrypted state. Stable access ID is derived from the
 * server/account/team tuple. Access and cached credentials are account-bound.
 * team_access objects sync under the existing encrypted keys scope. */
hb_err hb_team_store(hb_vault *vault,const char *state,char **access_id);
char *hb_team_load(hb_vault *vault,const char *access_id); /* hb_secret_free */
/* Immediately block cached credential use after a verified server denial,
 * including when the local database cannot save the revocation. */
void hb_team_suspend(hb_vault *vault,const char *access_id);
hb_err hb_team_prepare_credential(hb_vault *vault,const char *state,const uint8_t vk[32],
                                  const char *credential_id,char **body);
#ifdef __cplusplus
}
#endif
#endif
