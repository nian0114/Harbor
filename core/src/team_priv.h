#ifndef HB_TEAM_PRIV_H
#define HB_TEAM_PRIV_H
#include "harbor/team.h"
#include "cJSON.h"
hb_err hb__vault_team_store(hb_vault *v,const hb_obj *o,const char *state,const char *guard_json,bool restore);
hb_err hb__team_restore_validate(hb_vault *v,const char *id,const cJSON *data,const char *state);
hb_err hb__team_virtual_get(hb_vault *v,const char *id,hb_obj **out);
char *hb__team_virtual_secret(hb_vault *v,const char *id,const char *field);
hb_err hb__team_virtual_list(hb_vault *v,const char *type,hb_obj ***out,size_t *n);
void hb__team_closed(hb_vault *v);
#endif
