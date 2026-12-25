#include "test.h"
#include "harbor/harbor_core.h"
#include <stdlib.h>
#include <unistd.h>

static void listing(void *ctx,const hb_share_listing *item)
{
    (*(int *)ctx)++;
    CHECK_EQ_STR(item->id,"share-1");
    CHECK_EQ_INT(item->created,5);
}

static void messages(void)
{
    hb_account_push p;
#define PUSH(s) hb_account_push_parse(s,sizeof(s)-1,&p)
    CHECK_EQ_INT(PUSH("{\"t\":\"changed\",\"seq\":3}"),HB_OK);
    CHECK(p.kind==HB_PUSH_CHANGED && p.seq==3);
    CHECK_EQ_INT(PUSH("{\"t\":\"shares\",\"message\":\"revoked\"}"),HB_OK);
    CHECK_EQ_INT(p.kind,HB_PUSH_SHARES);
    CHECK_EQ_INT(PUSH("{\"t\":\"revoked\",\"wipe\": true}"),HB_OK);
    CHECK(p.kind==HB_PUSH_REVOKED && p.wipe);
    CHECK_EQ_INT(PUSH("{\"t\":\"revoked\",\"wipe\":1}"),HB_ERR_INVALID);
    CHECK_EQ_INT(PUSH("{\"t\":\"shares\",\"t\":\"revoked\"}"),HB_ERR_INVALID);
    CHECK_EQ_INT(PUSH("{\"t\":\"changed\",\"seq\":-1}"),HB_ERR_INVALID);
    CHECK_EQ_INT(PUSH("{\"t\":\"shares\"}extra"),HB_ERR_INVALID);
    CHECK_EQ_INT(PUSH("{\"t\":\"shares\"}\0"),HB_ERR_INVALID);
    CHECK_EQ_INT(PUSH(""),HB_ERR_INVALID);
#define ITEM "{\"share_id\":\"share-1\",\"owner_device\":\"dev\",\"created\":5,\"guest_expires\":6,\"meta\":\"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\"}"
    const char valid[]="{\"shares\":[" ITEM "]}";
    const char invalid[]="{\"shares\":[" ITEM ",{}]}";
    int count=0;
    CHECK_EQ_INT(hb_share_list_parse(invalid,sizeof invalid-1,listing,&count),HB_ERR_INVALID);
    CHECK_EQ_INT(count,0);
    CHECK_EQ_INT(hb_share_list_parse(valid,sizeof valid-1,listing,&count),HB_OK);
    CHECK_EQ_INT(count,1);
}

static void migration(void)
{
    char tmp[]="/tmp/harbor-policy-XXXXXX";
    if (!mkdtemp(tmp)) { CHECK(false); return; }
    char *path=NULL;
    CHECK_EQ_INT(hb_vault_db_path(tmp,&path),HB_OK);
    uint8_t key[32]={1},other[32]={2};
    hb_vault *v=NULL;
    hb_migration_state st;
    CHECK_EQ_INT(hb_vault_migration_check(path,key,HB_ERR_NOT_FOUND,NULL,&st),HB_ERR_DB);
    CHECK(st==HB_MIGRATION_RETAIN && access(path,F_OK)!=0);
    CHECK_EQ_INT(hb_vault_open(path,key,&v),HB_OK);
    hb_obj *o=hb_obj_new("host");
    CHECK_EQ_INT(hb_vault_put(v,o),HB_OK);
    CHECK_EQ_INT(hb_vault_set_secret(v,hb_obj_id(o),"password","fixture"),HB_OK);
    hb_obj_free(o);
    CHECK_EQ_INT(hb_vault_migration_check(path,key,HB_ERR_NOT_FOUND,NULL,&st),HB_OK);
    CHECK_EQ_INT(st,HB_MIGRATION_WRITE);
    CHECK_EQ_INT(hb_vault_migration_check(path,key,HB_ERR_CANCELLED,NULL,&st),HB_ERR_CANCELLED);
    CHECK_EQ_INT(st,HB_MIGRATION_RETAIN);
    CHECK_EQ_INT(hb_vault_migration_check(path,key,HB_OK,other,&st),HB_ERR_CRYPTO);
    CHECK_EQ_INT(st,HB_MIGRATION_RETAIN);
    CHECK_EQ_INT(hb_vault_migration_check(path,other,HB_OK,other,&st),HB_ERR_CRYPTO);
    CHECK_EQ_INT(st,HB_MIGRATION_RETAIN);
    CHECK_EQ_INT(hb_vault_migration_check(path,key,HB_OK,key,&st),HB_OK);
    CHECK_EQ_INT(st,HB_MIGRATION_VERIFIED);
    hb_vault_close(v); unlink(path); free(path); rmdir(tmp);
}

int main(void)
{
    hb_core_init();
    messages(); migration();
    uint8_t a[32]={1},b[32]={2}; bool create;
    CHECK(hb_client_host_allowed("127.2.3.4",false));
    CHECK(hb_client_host_allowed("::1",false));
    CHECK(!hb_client_host_allowed("127.1",false));
    CHECK(!hb_client_host_allowed("localhost.example",false));
    CHECK(hb_client_redirect_allowed("EXAMPLE",443,true,"example",443,true));
    CHECK(!hb_client_redirect_allowed("example",443,true,"example",444,true));
    CHECK(!hb_client_redirect_allowed("example",443,true,"example",443,false));
    CHECK(!hb_client_redirect_allowed("example",443,true,"other",443,true));
    CHECK_EQ_INT(hb_tls_pin_check(true,true,a,HB_ERR_NOT_FOUND,NULL,&create),HB_ERR_NOT_FOUND);
    CHECK(create);
    CHECK_EQ_INT(hb_tls_pin_check(true,false,a,HB_ERR_NOT_FOUND,NULL,&create),HB_ERR_CRYPTO);
    CHECK(!create);
    CHECK_EQ_INT(hb_tls_pin_check(false,true,a,HB_OK,a,&create),HB_ERR_CRYPTO);
    CHECK_EQ_INT(hb_tls_pin_check(true,true,a,HB_ERR_IO,NULL,&create),HB_ERR_IO);
    CHECK(!create);
    CHECK_EQ_INT(hb_tls_pin_check(true,true,a,HB_OK,b,&create),HB_ERR_CRYPTO);
    CHECK_EQ_INT(hb_tls_pin_check(true,true,a,HB_OK,a,&create),HB_OK);
    hb_client_request r={0}; uint64_t first,second;
    CHECK_EQ_INT(hb_request_begin(&r,&first),HB_OK);
    CHECK_EQ_INT(hb_request_begin(&r,&second),HB_ERR_EXISTS);
    hb_request_cancel(&r);
    CHECK_EQ_INT(hb_request_begin(&r,&second),HB_OK);
    CHECK_EQ_INT(hb_request_finish(&r,first,HB_OK),HB_ERR_CANCELLED);
    CHECK(r.pending);
    CHECK_EQ_INT(hb_request_finish(&r,second,HB_ERR_IO),HB_ERR_IO);
    const unsigned delays[]={1,2,4,8,15,30,30};
    for (size_t i=0;i<7;i++) CHECK_EQ_INT(hb_request_retry_seconds(&r),delays[i]);
    CHECK_EQ_INT(hb_request_begin(&r,&second),HB_OK);
    CHECK_EQ_INT(hb_request_finish(&r,second,HB_OK),HB_OK);
    CHECK_EQ_INT(hb_request_retry_seconds(&r),1);
    TEST_RETURN();
}
