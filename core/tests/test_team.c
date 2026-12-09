#include "test.h"
#include "harbor/team.h"
#include "harbor/sync.h"
#include "harbor/keys.h"
#include "harbor/backup.h"
#include <sqlite3.h>
#include "team_wire.h"
#include "vault_priv.h"
#include <sodium.h>
#include <stdlib.h>
#include <unistd.h>
static const char *server="http://127.0.0.1:8787";
static const char *owner="b948eb71-8e28-4388-bfd5-c80038e52d53",*editor="f0a48a58-1816-4282-a502-6779ec8ff3bb",*viewer="a7edb7f6-d48b-44cf-af82-320f964b3aeb";
static char *info(char *state){char *s=NULL;CHECK_EQ_INT(hb_team_info(state,&s),HB_OK);return s;}
static void apply(char **state,const uint8_t vk[32],const char *packet)
{char *next=NULL;CHECK_EQ_INT(hb_team_apply(*state,vk,packet,&next),HB_OK);if(next){hb_secret_free(*state);*state=next;}}
static char *add(char *state,const uint8_t vk[32],const char *request,const char *role)
{
    cJSON *op=cJSON_CreateObject();cJSON_AddStringToObject(op,"op","member");cJSON_AddStringToObject(op,"request",request);cJSON_AddStringToObject(op,"role",role);
    char *json=cJSON_PrintUnformatted(op),*body=NULL;CHECK_EQ_INT(hb_team_prepare(state,vk,json,&body),HB_OK);free(json);cJSON_Delete(op);return body;
}
int main(void)
{
    hb_core_init();uint8_t a[32],b[32],c[32],wrong[32];randombytes_buf(a,32);randombytes_buf(b,32);randombytes_buf(c,32);randombytes_buf(wrong,32);
    char *as=NULL,*bs=NULL,*cs=NULL,*body=NULL,*inv=NULL,*br=NULL,*cr=NULL,*bad=NULL;
    CHECK_EQ_INT(hb_team_create(server,owner,a,"Operations",&as,&body),HB_OK);CHECK(as&&body);apply(&as,a,body);free(body);
    CHECK_EQ_INT(hb_team_invite(as,&inv),HB_OK);
    CHECK_EQ_INT(hb_team_join("http://127.0.0.1:8788",editor,b,inv,&bs,&br),HB_ERR_INVALID);CHECK(!bs&&!br);
    CHECK_EQ_INT(hb_team_join(server,editor,b,inv,&bs,&br),HB_OK);CHECK_EQ_INT(hb_team_join(server,viewer,c,inv,&cs,&cr),HB_OK);
    body=add(as,a,br,"editor");CHECK(!strstr(body,"Operations"));apply(&as,a,body);apply(&bs,b,body);
    CHECK_EQ_INT(hb_team_apply(bs,wrong,body,&bad),HB_ERR_CRYPTO);CHECK(!bad);free(body);
    body=add(as,a,cr,"viewer");apply(&as,a,body);apply(&bs,b,body);apply(&cs,c,body);char *before=strdup(body);free(body);
    const char *put="{\"op\":\"put\",\"item\":{\"id\":\"7d3dcae0-d656-40aa-af46-77cfa1dfd2a5\",\"type\":\"cred\",\"data\":{\"name\":\"Database\"},\"secret\":{\"password\":\"team-only-secret-fixture\"}}}";
    CHECK_EQ_INT(hb_team_prepare(cs,c,put,&body),HB_ERR_INVALID);CHECK(!body);
    CHECK_EQ_INT(hb_team_prepare(bs,b,put,&body),HB_OK);CHECK(!strstr(body,"team-only-secret-fixture"));CHECK(!strstr(body,"Database"));apply(&as,a,body);apply(&bs,b,body);apply(&cs,c,body);
    CHECK_EQ_INT(hb_team_apply(as,a,before,&bad),HB_ERR_CRYPTO);CHECK(!bad);
    cJSON *tampered=cJSON_Parse(body);const char *encoded=hb__team_str(tampered,"document_sig");char *sig=strdup(encoded);sig[0]=sig[0]=='A'?'B':'A';cJSON_ReplaceItemInObjectCaseSensitive(tampered,"document_sig",cJSON_CreateString(sig));free(sig);char *json=cJSON_PrintUnformatted(tampered);
    CHECK_EQ_INT(hb_team_apply(as,a,json,&bad),HB_ERR_CRYPTO);free(json);cJSON_Delete(tampered);free(body);
    char dir[]="/tmp/hb-team-XXXXXX";CHECK(mkdtemp(dir));char path[512];snprintf(path,sizeof path,"%s/vault.db",dir);uint8_t dek[32];randombytes_buf(dek,32);hb_vault *v=NULL;CHECK_EQ_INT(hb_vault_open(path,dek,&v),HB_OK);
    hb_sync *sync=hb_sync_new(v);CHECK_EQ_INT(hb_sync_set_account(sync,owner,"owner@example.test",server,"device"),HB_OK);
    char *access=NULL;CHECK_EQ_INT(hb_team_store(v,as,&access),HB_OK);CHECK(access);char *loaded=hb_team_load(v,access);CHECK(loaded);hb_secret_free(loaded);
    hb_obj **creds=NULL;size_t n=0;CHECK_EQ_INT(hb_vault_list(v,"cred",&creds,&n),HB_OK);CHECK_EQ_INT(n,1);
    char *virtual_id=n?strdup(hb_obj_id(creds[0])):NULL;hb_obj_list_free(creds,n);CHECK(virtual_id);char *secret=hb_vault_get_secret(v,virtual_id,"password");CHECK_EQ_STR(secret,"team-only-secret-fixture");hb_secret_free(secret);
    hb_obj *virtual_obj=NULL;CHECK_EQ_INT(hb_vault_get(v,virtual_id,&virtual_obj),HB_OK);CHECK_EQ_STR(hb_obj_get_str(virtual_obj,"team_id"),access);hb_obj_free(virtual_obj);
    char *older=hb_secret_strdup(as);
    CHECK_EQ_INT(hb_team_prepare(as,a,"{\"op\":\"rename\",\"name\":\"Updated team\"}",&body),HB_OK);apply(&as,a,body);
    CHECK_EQ_INT(hb_team_store(v,as,NULL),HB_OK);CHECK_EQ_INT(hb_team_store(v,older,NULL),HB_ERR_CRYPTO);
    CHECK_EQ_INT(hb_vault_set_secret(v,access,"state",older),HB_OK);
    loaded=hb_team_load(v,access);CHECK(loaded);char *stale_info=info(loaded);CHECK(strstr(stale_info,"stale"));free(stale_info);
    char *forked=NULL;CHECK_EQ_INT(hb_team_prepare(older,a,"{\"op\":\"rename\",\"name\":\"Same-revision fork\"}",&forked),HB_OK);
    CHECK_EQ_INT(hb_team_apply(loaded,a,forked,&bad),HB_ERR_CRYPTO);CHECK(!bad);free(forked);
    CHECK(!hb_vault_get_secret(v,virtual_id,"password"));char *repaired=NULL;CHECK_EQ_INT(hb_team_apply(loaded,a,body,&repaired),HB_OK);hb_secret_free(loaded);
    CHECK_EQ_INT(hb_team_store(v,repaired,NULL),HB_OK);hb_secret_free(repaired);
    hb_team_suspend(v,access);CHECK(!hb_vault_get_secret(v,virtual_id,"password"));loaded=hb_team_load(v,access);CHECK(loaded);
    CHECK_EQ_INT(hb_team_apply(loaded,a,body,&bad),HB_ERR_CRYPTO);CHECK(!bad);
    char *revoked_state=NULL;CHECK_EQ_INT(hb_team_revoke_local(loaded,&revoked_state),HB_OK);hb_secret_free(loaded);
    CHECK_EQ_INT(hb_team_store(v,revoked_state,NULL),HB_OK);hb_secret_free(revoked_state);
    CHECK_EQ_INT(hb_vault_set_secret(v,access,"state",as),HB_OK);
    hb_sync_free(sync);hb_vault_close(v);v=NULL;CHECK_EQ_INT(hb_vault_open(path,dek,&v),HB_OK);sync=hb_sync_new(v);
    CHECK(!hb_vault_get_secret(v,virtual_id,"password"));loaded=hb_team_load(v,access);CHECK(loaded);
    char *revoked_info=info(loaded);CHECK(strstr(revoked_info,"revoked"));free(revoked_info);
    CHECK_EQ_INT(hb_team_apply(loaded,a,body,&bad),HB_ERR_CRYPTO);CHECK(!bad);hb_secret_free(loaded);free(body);
    CHECK_EQ_INT(hb_team_prepare(as,a,"{\"op\":\"rename\",\"name\":\"Authorized again\"}",&body),HB_OK);apply(&as,a,body);free(body);CHECK_EQ_INT(hb_team_store(v,as,NULL),HB_OK);
    secret=hb_vault_get_secret(v,virtual_id,"password");CHECK_EQ_STR(secret,"team-only-secret-fixture");hb_secret_free(secret);hb_secret_free(older);
    hb_key_info generated={0};CHECK_EQ_INT(hb_key_generate(HB_KEY_ED25519,0,"team fixture",&generated),HB_OK);
    hb_obj *key=hb_obj_new("key");hb_obj_set_str(key,"name","Shared signing key");hb_obj_set_str(key,"kind",generated.kind);hb_obj_set_str(key,"public",generated.public_line);hb_obj_set_str(key,"fingerprint",generated.fingerprint);hb_obj_set_int(key,"bits",256);
    CHECK_EQ_INT(hb_vault_create_key(v,key,generated.private_text,NULL),HB_OK);
    CHECK_EQ_INT(hb_team_prepare_credential(v,as,a,hb_obj_id(key),&body),HB_OK);CHECK(!strstr(body,"BEGIN OPENSSH PRIVATE KEY"));apply(&as,a,body);free(body);CHECK_EQ_INT(hb_team_store(v,as,NULL),HB_OK);
    char key_reference[79];snprintf(key_reference,sizeof key_reference,"team:%s:%s",access,hb_obj_id(key));secret=hb_vault_get_secret(v,key_reference,"private");CHECK_EQ_STR(secret,generated.private_text);hb_secret_free(secret);hb_obj_free(key);hb_key_info_clear(&generated);
    hb_obj *host=hb_obj_new("host");hb_obj_set_str(host,"name","Host fixture");hb_obj_set_str(host,"auth","password");hb_obj_set_str(host,"cred_id",virtual_id);CHECK_EQ_INT(hb_vault_put(v,host),HB_OK);
    secret=hb_vault_get_host_password(v,hb_obj_id(host));CHECK_EQ_STR(secret,"team-only-secret-fixture");hb_secret_free(secret);hb_obj_free(host);
    loaded=hb_team_load(v,access);CHECK(loaded);sqlite3 *faultdb=NULL;CHECK_EQ_INT(sqlite3_open(path,&faultdb),SQLITE_OK);
    CHECK_EQ_INT(sqlite3_exec(faultdb,"CREATE TRIGGER fail_team_guard BEFORE UPDATE ON meta WHEN new.key GLOB 'team.guard.*' BEGIN SELECT RAISE(ABORT,'fixture failure');END",NULL,NULL,NULL),SQLITE_OK);
    CHECK_EQ_INT(hb_team_store(v,as,NULL),HB_ERR_DB);char *after_failure=hb_team_load(v,access);CHECK_EQ_STR(after_failure,loaded);hb_secret_free(after_failure);hb_secret_free(loaded);
    CHECK_EQ_INT(sqlite3_exec(faultdb,"DROP TRIGGER fail_team_guard",NULL,NULL,NULL),SQLITE_OK);sqlite3_close(faultdb);
    CHECK_EQ_INT(hb_team_prepare(as,a,"{\"op\":\"rename_item\",\"id\":\"7d3dcae0-d656-40aa-af46-77cfa1dfd2a5\",\"name\":\"Renamed database\"}",&body),HB_OK);apply(&as,a,body);free(body);CHECK_EQ_INT(hb_team_store(v,as,NULL),HB_OK);
    uint8_t *backup=NULL;size_t backup_size=0;CHECK_EQ_INT(hb_backup_export(v,"team-backup-fixture",&backup,&backup_size),HB_OK);
    char restore_path[512];snprintf(restore_path,sizeof restore_path,"%s/restore.db",dir);hb_vault *restored=NULL;uint8_t restore_dek[32];randombytes_buf(restore_dek,32);
    CHECK_EQ_INT(hb_vault_open(restore_path,restore_dek,&restored),HB_OK);hb_backup_stat backup_stat={0};CHECK_EQ_INT(hb_backup_import(restored,backup,backup_size,"team-backup-fixture",&backup_stat),HB_OK);free(backup);
    hb_obj **restored_credentials=NULL;size_t restored_count=0;CHECK_EQ_INT(hb_vault_list(restored,"cred",&restored_credentials,&restored_count),HB_OK);CHECK_EQ_INT(restored_count,0);hb_obj_list_free(restored_credentials,restored_count);
    hb_sync *restored_sync=hb_sync_new(restored);CHECK_EQ_INT(hb_sync_set_account(restored_sync,owner,"owner@example.test",server,"restored-device"),HB_OK);
    CHECK_EQ_INT(hb_vault_list(restored,"cred",&restored_credentials,&restored_count),HB_OK);CHECK_EQ_INT(restored_count,1);CHECK(!strncmp(hb_obj_id(restored_credentials[0]),"team:",5));hb_obj_list_free(restored_credentials,restored_count);
    secret=hb_vault_get_secret(restored,virtual_id,"password");CHECK_EQ_STR(secret,"team-only-secret-fixture");hb_secret_free(secret);
    hb_sync_free(restored_sync);hb_vault_close(restored);unlink(restore_path);
    CHECK_EQ_INT(hb_sync_logout_local(sync),HB_OK);CHECK(!hb_vault_get_secret(v,virtual_id,"password"));CHECK(!hb_team_load(v,access));
    CHECK_EQ_INT(hb_sync_set_account(sync,owner,"owner@example.test",server,"device"),HB_OK);
    const char *revoke="{\"op\":\"revoke\",\"account\":\"a7edb7f6-d48b-44cf-af82-320f964b3aeb\"}";
    CHECK_EQ_INT(hb_team_prepare(bs,b,revoke,&body),HB_ERR_INVALID);CHECK_EQ_INT(hb_team_prepare(as,a,revoke,&body),HB_OK);
    apply(&as,a,body);apply(&bs,b,body);CHECK_EQ_INT(hb_team_apply(cs,c,body,&bad),HB_ERR_CRYPTO);CHECK(!bad);free(body);
    CHECK_EQ_INT(hb_team_revoke_local(cs,&bad),HB_OK);hb_secret_free(cs);cs=bad;bad=NULL;char *report=info(cs);CHECK(!strstr(report,"Database"));free(report);
    CHECK_EQ_INT(hb_team_prepare(bs,b,"{\"op\":\"rename\",\"name\":\"After rotation\"}",&body),HB_OK);apply(&as,a,body);apply(&bs,b,body);CHECK_EQ_INT(hb_team_apply(cs,c,body,&bad),HB_ERR_CRYPTO);free(body);
    CHECK_EQ_INT(hb_team_store(v,as,NULL),HB_OK);CHECK_EQ_INT(hb_sync_wipe(sync),HB_OK);CHECK(!hb_team_load(v,access));
    hb_sync_free(sync);hb_vault_close(v);unlink(path);rmdir(dir);free(virtual_id);free(access);free(before);free(inv);free(br);free(cr);hb_secret_free(as);hb_secret_free(bs);hb_secret_free(cs);
    fprintf(stderr,"test_team: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
