#include "harbor/team.h"
#include "harbor/sync.h"
#include "team_wire.h"
#include "team_priv.h"
#include "obj_priv.h"
#include "vault_priv.h"
#include <sodium.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <pthread.h>

static pthread_mutex_t suspension_mutex=PTHREAD_MUTEX_INITIALIZER;
static struct {hb_vault *vault;char id[37];} suspensions[1024];
static bool suspension_overflow;
static bool suspended(hb_vault *v,const char *id)
{
    pthread_mutex_lock(&suspension_mutex);bool denied=suspension_overflow;
    for(size_t i=0;i<1024&&!denied;i++)if(suspensions[i].vault==v&&!strcmp(suspensions[i].id,id))denied=true;
    pthread_mutex_unlock(&suspension_mutex);return denied;
}
void hb_team_suspend(hb_vault *v,const char *id)
{
    if(!v||!hb__team_uuid(id))return;
    pthread_mutex_lock(&suspension_mutex);size_t empty=1024;
    for(size_t i=0;i<1024;i++){
        if(suspensions[i].vault==v&&!strcmp(suspensions[i].id,id)){pthread_mutex_unlock(&suspension_mutex);return;}
        if(!suspensions[i].vault)empty=i;
    }
    if(empty<1024){suspensions[empty].vault=v;memcpy(suspensions[empty].id,id,37);}else suspension_overflow=true;
    pthread_mutex_unlock(&suspension_mutex);
}
static void unsuspend(hb_vault *v,const char *id)
{
    pthread_mutex_lock(&suspension_mutex);
    for(size_t i=0;i<1024;i++)if(suspensions[i].vault==v&&(!id||!strcmp(suspensions[i].id,id)))memset(&suspensions[i],0,sizeof suspensions[i]);
    pthread_mutex_unlock(&suspension_mutex);
}
void hb__team_closed(hb_vault *v){unsuspend(v,NULL);}

#define INVITE_PREFIX "harbor-team-v1."
#define REQUEST_PREFIX "harbor-team-request-v1."
typedef struct { uint8_t box_pk[32],box_sk[32],sign_pk[32],sign_sk[64]; } identity;
static identity *derive(const uint8_t vk[32])
{
    if(!vk||hb_core_init()<0)return NULL;identity *id=sodium_malloc(sizeof *id);if(!id)return NULL;
    uint8_t *seed=sodium_malloc(32);if(!seed){sodium_free(id);return NULL;}
    crypto_kdf_derive_from_key(seed,32,1,"hbteambx",vk);crypto_box_seed_keypair(id->box_pk,id->box_sk,seed);
    crypto_kdf_derive_from_key(seed,32,2,"hbteamsg",vk);crypto_sign_seed_keypair(id->sign_pk,id->sign_sk,seed);sodium_free(seed);return id;
}
static void dispose(cJSON *j){hb__team_wipe_json(j);cJSON_Delete(j);}
static char *secure_json(const cJSON *j)
{
    char *plain=cJSON_PrintUnformatted(j);if(!plain)return NULL;char *secret=hb_secret_strdup(plain);sodium_memzero(plain,strlen(plain));free(plain);return secret;
}
static bool text(const char *s,size_t maximum){return s&&*s&&strlen(s)<=maximum;}
static bool server_ok(const char *s)
{ return text(s,2048)&&(!strncmp(s,"https://",8)||!strncmp(s,"http://",7))&&!strchr(s,'\n')&&!strchr(s,'\r'); }
static cJSON *state_parse(const char *raw)
{
    if(hb_core_init()<0)return NULL;
    cJSON *s=hb__team_json(raw,HB_TEAM_PACKET_MAX*2);
    if(!s||hb__team_num(s,"v")!=1||!server_ok(hb__team_str(s,"server"))||!hb__team_uuid(hb__team_str(s,"account"))||
       !hb__team_uuid(hb__team_str(s,"team"))||!hb__team_uuid(hb__team_str(s,"owner"))||!hb__team_str(s,"status"))goto bad;
    size_t n;uint8_t *key=hb__team_unb64(hb__team_str(s,"owner_key"),32,&n);bool valid=key&&n==32;sodium_free(key);
    if(!valid)goto bad;return s;
bad:dispose(s);return NULL;
}
static cJSON *new_state(const char *server,const char *account,const char *team,const char *owner,const char *pk,const char *status)
{
    cJSON *s=cJSON_CreateObject();if(!s)return NULL;
    cJSON_AddNumberToObject(s,"v",1);cJSON_AddStringToObject(s,"server",server);cJSON_AddStringToObject(s,"account",account);
    cJSON_AddStringToObject(s,"team",team);cJSON_AddStringToObject(s,"owner",owner);cJSON_AddStringToObject(s,"owner_key",pk);cJSON_AddStringToObject(s,"status",status);return s;
}
static bool content_ok(const cJSON *content)
{
    if(!cJSON_IsObject(content)||!text(hb__team_str(content,"name"),512))return false;
    cJSON *items=cJSON_GetObjectItemCaseSensitive(content,"items"),*item;if(!cJSON_IsArray(items)||cJSON_GetArraySize(items)>HB_TEAM_ITEMS_MAX)return false;
    cJSON_ArrayForEach(item,items){
        const char *id=hb__team_str(item,"id"),*type=hb__team_str(item,"type");
        cJSON *data=cJSON_GetObjectItemCaseSensitive(item,"data"),*secret=cJSON_GetObjectItemCaseSensitive(item,"secret");
        if(!hb__team_uuid(id)||!type||(strcmp(type,"key")&&strcmp(type,"cred"))||!cJSON_IsObject(data)||!cJSON_IsObject(secret)||!text(hb__team_str(data,"name"),512))return false;
        for(cJSON *other=items->child;other!=item;other=other->next)if(!strcmp(id,hb__team_str(other,"id")))return false;
        if(!strcmp(type,"cred")){if(!text(hb__team_str(secret,"password"),65536))return false;}
        else {
            if(!text(hb__team_str(secret,"private"),128*1024)||!text(hb__team_str(data,"public"),32768))return false;
            const char *kind=hb__team_str(data,"keytype");if(!kind)kind=hb__team_str(data,"kind");
            if(!kind||(strcmp(kind,"ed25519")&&strcmp(kind,"rsa")&&strcmp(kind,"ecdsa")))return false;
        }
        /* Keep only normal key/credential fields, never nested access records. */
        cJSON *field;
        cJSON_ArrayForEach(field,secret){if(!cJSON_IsString(field)||(!strcmp(type,"cred")?strcmp(field->string,"password"):(strcmp(field->string,"private")&&strcmp(field->string,"passphrase"))))return false;}
        cJSON_ArrayForEach(field,data){
            const char *allowed[]={"name","keytype","kind","bits","public","fp","fingerprint","created","confirm","comment"};bool known=false;
            for(size_t i=0;i<sizeof allowed/sizeof *allowed;i++)if(!strcmp(field->string,allowed[i]))known=true;
            if(!known||(!cJSON_IsString(field)&&!cJSON_IsNumber(field)&&!cJSON_IsBool(field)))return false;
        }
    }
    return true;
}
static char *document_ad(const char *team,int64_t epoch,int64_t revision)
{
    char *ad=malloc(160);if(ad)snprintf(ad,160,"hb:team:doc:v1|%s|%lld|%lld",team,(long long)epoch,(long long)revision);return ad;
}
static void wire_digest(const hb_team_wire *wire,char hex[65])
{
    crypto_hash_sha256_state hash;uint8_t digest[32];const uint8_t separator=0;
    crypto_hash_sha256_init(&hash);crypto_hash_sha256_update(&hash,(const uint8_t *)wire->manifest_bytes,wire->manifest_len);
    crypto_hash_sha256_update(&hash,&separator,1);crypto_hash_sha256_update(&hash,(const uint8_t *)wire->document_bytes,wire->document_len);
    crypto_hash_sha256_final(&hash,digest);sodium_bin2hex(hex,65,digest,32);
}
static void envelope_plain(uint8_t bytes[112],const char *team,const char *account,int64_t epoch,const uint8_t key[32])
{
    memcpy(bytes,team,36);memcpy(bytes+36,account,36);uint64_t n=(uint64_t)epoch;
    for(int i=79;i>=72;i--){bytes[i]=(uint8_t)n;n>>=8;}memcpy(bytes+80,key,32);
}
static bool seal_members(cJSON *manifest,const uint8_t key[32])
{
    cJSON *member;const char *team=hb__team_str(manifest,"team");int64_t epoch=hb__team_num(manifest,"epoch");
    cJSON_ArrayForEach(member,cJSON_GetObjectItemCaseSensitive(manifest,"members")){
        size_t n;uint8_t *pk=hb__team_unb64(hb__team_str(member,"box"),32,&n),plain[112],cipher[160];
        if(!pk||n!=32){sodium_free(pk);return false;}
        envelope_plain(plain,team,hb__team_str(member,"id"),epoch,key);
        int rc=crypto_box_seal(cipher,plain,sizeof plain,pk);sodium_memzero(plain,sizeof plain);sodium_free(pk);
        if(rc)return false;char *encoded=hb__team_b64(cipher,sizeof cipher);if(!encoded)return false;
        cJSON_DeleteItemFromObjectCaseSensitive(member,"envelope");cJSON_AddStringToObject(member,"envelope",encoded);free(encoded);
    }return true;
}
static bool open_group(const hb_team_wire *wire,const char *account,const identity *id,uint8_t key[32])
{
    cJSON *member=hb__team_member(wire->manifest,account);if(!member)return false;
    char *box=hb__team_b64(id->box_pk,32),*sign=hb__team_b64(id->sign_pk,32);
    bool valid=box&&sign&&!strcmp(box,hb__team_str(member,"box"))&&!strcmp(sign,hb__team_str(member,"sign"));free(box);free(sign);if(!valid)return false;
    size_t n;uint8_t *cipher=hb__team_unb64(hb__team_str(member,"envelope"),160,&n),*plain=sodium_malloc(112),expected[112];
    bool ok=cipher&&n==160&&plain&&!crypto_box_seal_open(plain,cipher,n,id->box_pk,id->box_sk);
    if(ok){envelope_plain(expected,wire->team,account,wire->epoch,plain+80);ok=!sodium_memcmp(expected,plain,112);if(ok)memcpy(key,plain+80,32);sodium_memzero(expected,sizeof expected);}
    sodium_free(plain);sodium_free(cipher);return ok;
}
static cJSON *decrypt_content(const hb_team_wire *wire,const uint8_t key[32])
{
    size_t n,used=0;uint8_t *cipher=hb__team_unb64(hb__team_str(wire->document,"blob"),HB_TEAM_CONTENT_MAX+40,&n);if(!cipher)return NULL;
    char *ad=document_ad(wire->team,wire->epoch,wire->revision);uint8_t *plain=ad?hb_sync_open(key,cipher,n,(const uint8_t *)ad,strlen(ad),&used):NULL;
    free(ad);sodium_free(cipher);if(!plain||used>HB_TEAM_CONTENT_MAX){sodium_free(plain);return NULL;}
    char *json=sodium_malloc(used+1);if(json){memcpy(json,plain,used);json[used]=0;}sodium_free(plain);
    cJSON *content=json&&strlen(json)==used?hb__team_json(json,HB_TEAM_CONTENT_MAX):NULL;sodium_free(json);
    if(!content_ok(content)){dispose(content);return NULL;}return content;
}
static cJSON *member_new(const char *account,const identity *id,const char *role)
{
    char *box=hb__team_b64(id->box_pk,32),*sign=hb__team_b64(id->sign_pk,32);cJSON *member=cJSON_CreateObject();
    if(member&&box&&sign){cJSON_AddStringToObject(member,"id",account);cJSON_AddStringToObject(member,"box",box);cJSON_AddStringToObject(member,"sign",sign);cJSON_AddStringToObject(member,"role",role);}
    else {cJSON_Delete(member);member=NULL;}free(box);free(sign);return member;
}
static char *sign_bytes(const char *bytes,const identity *id)
{ uint8_t signature[64];crypto_sign_detached(signature,NULL,(const unsigned char *)bytes,strlen(bytes),id->sign_sk);return hb__team_b64(signature,64); }
static char *make_packet(const cJSON *state,cJSON *manifest,const char *old_manifest,const char *old_sig,const cJSON *content,const uint8_t key[32],const identity *id,int64_t base)
{
    char *manifest_bytes=old_manifest?strdup(old_manifest):cJSON_PrintUnformatted(manifest),*signature=old_sig?strdup(old_sig):manifest_bytes?sign_bytes(manifest_bytes,id):NULL;
    char *plaintext=cJSON_PrintUnformatted(content),*ad=document_ad(hb__team_str(state,"team"),hb__team_num(manifest,"epoch"),base+1),*result=NULL;
    size_t size=0;uint8_t *sealed=plaintext&&strlen(plaintext)<=HB_TEAM_CONTENT_MAX&&ad?hb_sync_seal(key,(const uint8_t *)plaintext,strlen(plaintext),(const uint8_t *)ad,strlen(ad),&size):NULL;
    cJSON *document=cJSON_CreateObject(),*packet=cJSON_CreateObject();char *blob=sealed?hb__team_b64(sealed,size):NULL,*document_bytes=NULL,*document_sig=NULL,*manifest64=NULL,*document64=NULL;
    if(!manifest_bytes||!signature||!blob||!document||!packet)goto out;
    unsigned char digest[32];char hash[65];crypto_hash_sha256(digest,(const unsigned char *)manifest_bytes,strlen(manifest_bytes));sodium_bin2hex(hash,sizeof hash,digest,sizeof digest);
    cJSON_AddNumberToObject(document,"v",1);cJSON_AddStringToObject(document,"team",hb__team_str(state,"team"));cJSON_AddNumberToObject(document,"epoch",(double)hb__team_num(manifest,"epoch"));
    cJSON_AddNumberToObject(document,"revision",(double)(base+1));cJSON_AddStringToObject(document,"manifest",hash);cJSON_AddStringToObject(document,"writer",hb__team_str(state,"account"));cJSON_AddStringToObject(document,"blob",blob);
    document_bytes=cJSON_PrintUnformatted(document);document_sig=document_bytes?sign_bytes(document_bytes,id):NULL;
    manifest64=hb__team_b64((const uint8_t *)manifest_bytes,strlen(manifest_bytes));document64=document_bytes?hb__team_b64((const uint8_t *)document_bytes,strlen(document_bytes)):NULL;
    if(!document_sig||!manifest64||!document64)goto out;
    cJSON_AddNumberToObject(packet,"base",(double)base);cJSON_AddStringToObject(packet,"owner_key",hb__team_str(state,"owner_key"));
    cJSON_AddStringToObject(packet,"manifest",manifest64);cJSON_AddStringToObject(packet,"manifest_sig",signature);cJSON_AddStringToObject(packet,"document",document64);cJSON_AddStringToObject(packet,"document_sig",document_sig);
    result=cJSON_PrintUnformatted(packet);
out:
    if(plaintext){sodium_memzero(plaintext,strlen(plaintext));free(plaintext);}free(ad);sodium_free(sealed);free(manifest_bytes);free(signature);free(blob);free(document_bytes);free(document_sig);free(manifest64);free(document64);cJSON_Delete(document);cJSON_Delete(packet);return result;
}
static char *encode_code(const char *prefix,const cJSON *body)
{
    char *json=cJSON_PrintUnformatted(body),*b64=json?hb__team_b64((const uint8_t *)json,strlen(json)):NULL,*result=NULL;
    if(b64){result=malloc(strlen(prefix)+strlen(b64)+1);if(result){strcpy(result,prefix);strcat(result,b64);}}free(json);free(b64);return result;
}
static cJSON *decode_code(const char *prefix,const char *code)
{
    if(!code||strncmp(code,prefix,strlen(prefix)))return NULL;size_t n;uint8_t *bytes=hb__team_unb64(code+strlen(prefix),8192,&n);
    cJSON *j=bytes&&strlen((char *)bytes)==n?hb__team_json((char *)bytes,8192):NULL;sodium_free(bytes);return j;
}
hb_err hb_team_create(const char *server,const char *account,const uint8_t vk[32],const char *name,char **state,char **body)
{
    if(state)*state=NULL;if(body)*body=NULL;if(!state||!body||!server_ok(server)||!hb__team_uuid(account)||!text(name,512))return HB_ERR_INVALID;
    identity *id=derive(vk);if(!id)return HB_ERR_NOMEM;char team[37];hb_uuid(team);char *pk=hb__team_b64(id->sign_pk,32);
    cJSON *s=pk?new_state(server,account,team,account,pk,"pending"):NULL,*manifest=cJSON_CreateObject(),*content=cJSON_CreateObject();uint8_t *key=sodium_malloc(32);free(pk);
    hb_err result=HB_ERR_NOMEM;if(!s||!manifest||!content||!key)goto out;randombytes_buf(key,32);
    cJSON_AddNumberToObject(manifest,"v",1);cJSON_AddStringToObject(manifest,"team",team);cJSON_AddStringToObject(manifest,"owner",account);cJSON_AddNumberToObject(manifest,"epoch",1);
    cJSON *members=cJSON_AddArrayToObject(manifest,"members"),*member=member_new(account,id,"owner");if(!member||!members)goto out;cJSON_AddItemToArray(members,member);
    cJSON_AddStringToObject(content,"name",name);cJSON_AddArrayToObject(content,"items");if(!seal_members(manifest,key))goto out;
    *body=make_packet(s,manifest,NULL,NULL,content,key,id,0);if(!*body)goto out;
    cJSON_AddItemToObject(s,"wire",hb__team_json(*body,HB_TEAM_PACKET_MAX));cJSON_AddItemToObject(s,"content",cJSON_Duplicate(content,1));
    *state=secure_json(s);if(!*state){free(*body);*body=NULL;goto out;}result=HB_OK;
out:dispose(s);dispose(content);cJSON_Delete(manifest);sodium_free(key);sodium_free(id);return result;
}
hb_err hb_team_invite(const char *raw,char **code)
{
    if(code)*code=NULL;cJSON *s=state_parse(raw);if(!s||!code){dispose(s);return HB_ERR_INVALID;}
    cJSON *j=cJSON_CreateObject();const char *fields[]={"server","team","owner","owner_key"};
    for(int i=0;i<4;i++)cJSON_AddStringToObject(j,fields[i],hb__team_str(s,fields[i]));*code=encode_code(INVITE_PREFIX,j);dispose(s);cJSON_Delete(j);return *code?HB_OK:HB_ERR_NOMEM;
}
hb_err hb_team_join(const char *server,const char *account,const uint8_t vk[32],const char *invite,char **state,char **request)
{
    if(state)*state=NULL;if(request)*request=NULL;if(!state||!request||!server_ok(server)||!hb__team_uuid(account))return HB_ERR_INVALID;
    cJSON *code=decode_code(INVITE_PREFIX,invite);if(!code)return HB_ERR_INVALID;
    const char *endpoint=hb__team_str(code,"server"),*team=hb__team_str(code,"team"),*owner=hb__team_str(code,"owner"),*pk=hb__team_str(code,"owner_key");
    size_t n;uint8_t *public=hb__team_unb64(pk,32,&n);bool valid=public&&n==32&&endpoint&&!strcmp(server,endpoint)&&hb__team_uuid(team)&&hb__team_uuid(owner)&&strcmp(owner,account);sodium_free(public);
    if(!valid){cJSON_Delete(code);return HB_ERR_INVALID;}
    identity *id=derive(vk);cJSON *s=id?new_state(server,account,team,owner,pk,"waiting"):NULL,*j=id?member_new(account,id,"viewer"):NULL;
    hb_err result=HB_ERR_NOMEM;if(!s||!j)goto out;
    cJSON_AddStringToObject(j,"server",server);cJSON_AddStringToObject(j,"team",team);cJSON_AddStringToObject(j,"owner_key",pk);
    *request=encode_code(REQUEST_PREFIX,j);*state=secure_json(s);if(!*request||!*state){free(*request);*request=NULL;hb_secret_free(*state);*state=NULL;}else result=HB_OK;
out:sodium_free(id);dispose(s);cJSON_Delete(j);cJSON_Delete(code);return result;
}

hb_err hb_team_prepare(const char *raw,const uint8_t vk[32],const char *operation,char **body)
{
    if(body)*body=NULL;if(!body)return HB_ERR_INVALID;
    cJSON *s=state_parse(raw),*op=hb__team_json(operation,HB_TEAM_CONTENT_MAX),*content=NULL,*manifest=NULL;hb_team_wire wire={0};identity *id=NULL;uint8_t *key=NULL;char *packet=NULL;hb_err result=HB_ERR_INVALID;
    if(!s||!op||strcmp(hb__team_str(s,"status"),"active"))goto out;
    packet=cJSON_PrintUnformatted(cJSON_GetObjectItemCaseSensitive(s,"wire"));
    if(!packet||hb__team_wire_parse(packet,hb__team_str(s,"team"),hb__team_str(s,"owner_key"),&wire)!=HB_OK){result=HB_ERR_CRYPTO;goto out;}
    const char *account=hb__team_str(s,"account"),*kind=hb__team_str(op,"op");cJSON *member=hb__team_member(wire.manifest,account);
    if(!kind||!member||!strcmp(hb__team_str(member,"role"),"viewer"))goto out;
    bool admin=!strcmp(account,wire.owner),roster=!strcmp(kind,"member")||!strcmp(kind,"revoke");
    if(roster&&!admin)goto out;
    id=derive(vk);key=sodium_malloc(32);
    if(!id||!key){result=HB_ERR_NOMEM;goto out;}
    if(!open_group(&wire,account,id,key)){result=HB_ERR_CRYPTO;goto out;}
    content=decrypt_content(&wire,key);manifest=cJSON_Duplicate(wire.manifest,1);if(!content||!manifest){result=HB_ERR_CRYPTO;goto out;}
    cJSON *items=cJSON_GetObjectItemCaseSensitive(content,"items");
    if(!strcmp(kind,"put")){
        cJSON *item=cJSON_GetObjectItemCaseSensitive(op,"item");const char *item_id=hb__team_str(item,"id");if(!hb__team_uuid(item_id))goto out;
        int index=0;for(cJSON *entry=items->child;entry;entry=entry->next,index++)if(!strcmp(hb__team_str(entry,"id"),item_id)){cJSON_DeleteItemFromArray(items,index);break;}
        cJSON_AddItemToArray(items,cJSON_Duplicate(item,1));
    } else if(!strcmp(kind,"rename_item")){
        const char *item_id=hb__team_str(op,"id"),*name=hb__team_str(op,"name");
        if(!hb__team_uuid(item_id)||!text(name,512))goto out;
        bool found=false;
        for(cJSON *entry=items->child;entry;entry=entry->next)if(!strcmp(hb__team_str(entry,"id"),item_id)){
            cJSON_ReplaceItemInObjectCaseSensitive(cJSON_GetObjectItemCaseSensitive(entry,"data"),"name",cJSON_CreateString(name));found=true;break;
        }
        if(!found)goto out;
    } else if(!strcmp(kind,"delete")){
        const char *item_id=hb__team_str(op,"id");if(!hb__team_uuid(item_id))goto out;bool found=false;int index=0;
        for(cJSON *entry=items->child;entry;entry=entry->next,index++)if(!strcmp(hb__team_str(entry,"id"),item_id)){cJSON_DeleteItemFromArray(items,index);found=true;break;}if(!found)goto out;
    } else if(!strcmp(kind,"rename")){
        const char *name=hb__team_str(op,"name");if(!text(name,512))goto out;cJSON_ReplaceItemInObjectCaseSensitive(content,"name",cJSON_CreateString(name));
    } else if(!strcmp(kind,"member")){
        const char *role=hb__team_str(op,"role");cJSON *request=decode_code(REQUEST_PREFIX,hb__team_str(op,"request"));
        if(!request)goto out;
        const char *target=hb__team_str(request,"id"),*fields[]={"server","team","owner_key"};bool valid=role&&(!strcmp(role,"editor")||!strcmp(role,"viewer"))&&hb__team_uuid(target)&&strcmp(target,wire.owner);
        for(int i=0;i<3&&valid;i++){const char *value=hb__team_str(request,fields[i]);valid=value&&!strcmp(value,hb__team_str(s,fields[i]));}
        size_t bn=0,sn=0;uint8_t *box=hb__team_unb64(hb__team_str(request,"box"),32,&bn),*sign=hb__team_unb64(hb__team_str(request,"sign"),32,&sn);
        valid=valid&&box&&sign&&bn==32&&sn==32;sodium_free(box);sodium_free(sign);
        if(valid){
            cJSON *members=cJSON_GetObjectItemCaseSensitive(manifest,"members"),*existing=hb__team_member(manifest,target);
            if(existing)cJSON_Delete(cJSON_DetachItemViaPointer(members,existing));
            if(cJSON_GetArraySize(members)>=HB_TEAM_MEMBERS_MAX)valid=false;
            else {
                cJSON *added=cJSON_CreateObject();cJSON_AddStringToObject(added,"id",target);cJSON_AddStringToObject(added,"box",hb__team_str(request,"box"));
                cJSON_AddStringToObject(added,"sign",hb__team_str(request,"sign"));cJSON_AddStringToObject(added,"role",role);cJSON_AddItemToArray(members,added);
            }
        }
        cJSON_Delete(request);if(!valid)goto out;
    } else if(!strcmp(kind,"revoke")){
        const char *target=hb__team_str(op,"account");if(!target||!strcmp(target,wire.owner))goto out;
        cJSON *existing=hb__team_member(manifest,target);if(!existing)goto out;
        cJSON_Delete(cJSON_DetachItemViaPointer(cJSON_GetObjectItemCaseSensitive(manifest,"members"),existing));
    } else goto out;
    if(!content_ok(content))goto out;
    if(roster){
        if(wire.epoch>=9007199254740990LL)goto out;
        randombytes_buf(key,32);cJSON_ReplaceItemInObjectCaseSensitive(manifest,"epoch",cJSON_CreateNumber((double)(wire.epoch+1)));
        if(!seal_members(manifest,key)){result=HB_ERR_CRYPTO;goto out;}
    }
    if(wire.revision>=9007199254740990LL)goto out;
    *body=make_packet(s,manifest,roster?NULL:wire.manifest_bytes,roster?NULL:hb__team_str(wire.packet,"manifest_sig"),content,key,id,wire.revision);
    result=*body?HB_OK:HB_ERR_NOMEM;
out:free(packet);sodium_free(id);sodium_free(key);dispose(s);dispose(op);dispose(content);cJSON_Delete(manifest);hb__team_wire_clear(&wire);return result;
}
hb_err hb_team_apply(const char *raw,const uint8_t vk[32],const char *packet,char **new_state)
{
    if(new_state)*new_state=NULL;if(!new_state)return HB_ERR_INVALID;
    cJSON *s=state_parse(raw),*content=NULL;hb_team_wire wire={0},previous={0};identity *id=NULL;uint8_t *key=NULL;char *old=NULL;hb_err result=HB_ERR_CRYPTO;
    if(!s)goto out;
    if(hb__team_wire_parse(packet,hb__team_str(s,"team"),hb__team_str(s,"owner_key"),&wire)!=HB_OK||strcmp(wire.owner,hb__team_str(s,"owner")))goto out;
    int64_t floor_revision=hb__team_num(s,"seen_revision"),floor_epoch=hb__team_num(s,"seen_epoch");
    cJSON *old_wire=cJSON_GetObjectItemCaseSensitive(s,"wire");
    if(old_wire){
        old=cJSON_PrintUnformatted(old_wire);
        if(!old||hb__team_wire_parse(old,hb__team_str(s,"team"),hb__team_str(s,"owner_key"),&previous)!=HB_OK)goto out;
        if(previous.revision>floor_revision)floor_revision=previous.revision;if(previous.epoch>floor_epoch)floor_epoch=previous.epoch;
        if(wire.revision==previous.revision&&(strcmp(wire.manifest_bytes,previous.manifest_bytes)||strcmp(wire.document_bytes,previous.document_bytes)))goto out;
    }
    if(wire.revision<floor_revision||wire.epoch<floor_epoch)goto out;
    char digest[65];wire_digest(&wire,digest);const char *expected_digest=hb__team_str(s,"seen_digest");
    if(wire.revision==floor_revision&&expected_digest&&strcmp(digest,expected_digest))goto out;
    if(!strcmp(hb__team_str(s,"status"),"revoked")&&wire.revision<=floor_revision)goto out;
    id=derive(vk);key=sodium_malloc(32);if(!id||!key){result=HB_ERR_NOMEM;goto out;}
    if(!open_group(&wire,hb__team_str(s,"account"),id,key))goto out;
    content=decrypt_content(&wire,key);if(!content)goto out;
    cJSON_DeleteItemFromObjectCaseSensitive(s,"wire");cJSON_AddItemToObject(s,"wire",cJSON_Duplicate(wire.packet,1));
    cJSON_DeleteItemFromObjectCaseSensitive(s,"content");cJSON_AddItemToObject(s,"content",content);content=NULL;
    cJSON_ReplaceItemInObjectCaseSensitive(s,"status",cJSON_CreateString("active"));
    cJSON_DeleteItemFromObjectCaseSensitive(s,"seen_revision");cJSON_AddNumberToObject(s,"seen_revision",(double)wire.revision);
    cJSON_DeleteItemFromObjectCaseSensitive(s,"seen_epoch");cJSON_AddNumberToObject(s,"seen_epoch",(double)wire.epoch);
    cJSON_DeleteItemFromObjectCaseSensitive(s,"seen_digest");cJSON_AddStringToObject(s,"seen_digest",digest);
    *new_state=secure_json(s);result=*new_state?HB_OK:HB_ERR_NOMEM;
out:free(old);sodium_free(id);sodium_free(key);dispose(content);dispose(s);hb__team_wire_clear(&wire);hb__team_wire_clear(&previous);return result;
}
hb_err hb_team_revoke_local(const char *raw,char **new_state)
{
    if(new_state)*new_state=NULL;cJSON *s=state_parse(raw);if(!s||!new_state){dispose(s);return HB_ERR_INVALID;}
    cJSON_DeleteItemFromObjectCaseSensitive(s,"content");cJSON_DeleteItemFromObjectCaseSensitive(s,"wire");
    cJSON_ReplaceItemInObjectCaseSensitive(s,"status",cJSON_CreateString("revoked"));*new_state=secure_json(s);dispose(s);return *new_state?HB_OK:HB_ERR_NOMEM;
}
hb_err hb_team_info(const char *raw,char **info)
{
    if(info)*info=NULL;cJSON *s=state_parse(raw);if(!s||!info){dispose(s);return HB_ERR_INVALID;}
    cJSON *out=cJSON_CreateObject(),*content=cJSON_GetObjectItemCaseSensitive(s,"content");const char *fields[]={"server","account","team","owner","owner_key","status"};
    for(int i=0;i<6;i++)cJSON_AddStringToObject(out,fields[i],hb__team_str(s,fields[i]));
    const char *name=hb__team_str(content,"name");cJSON_AddStringToObject(out,"name",name?name:hb__team_str(s,"team"));
    cJSON *items=cJSON_AddArrayToObject(out,"items"),*item;
    cJSON_ArrayForEach(item,cJSON_GetObjectItemCaseSensitive(content,"items")){
        cJSON *entry=cJSON_CreateObject();cJSON_AddStringToObject(entry,"id",hb__team_str(item,"id"));cJSON_AddStringToObject(entry,"type",hb__team_str(item,"type"));
        cJSON_AddStringToObject(entry,"name",hb__team_str(cJSON_GetObjectItemCaseSensitive(item,"data"),"name"));cJSON_AddItemToArray(items,entry);
    }
    cJSON *wire=cJSON_GetObjectItemCaseSensitive(s,"wire");char *packet=wire?cJSON_PrintUnformatted(wire):NULL;hb_team_wire parsed={0};
    if(packet&&hb__team_wire_parse(packet,hb__team_str(s,"team"),hb__team_str(s,"owner_key"),&parsed)==HB_OK){
        cJSON_AddNumberToObject(out,"revision",(double)parsed.revision);cJSON_AddNumberToObject(out,"epoch",(double)parsed.epoch);
        cJSON_AddItemToObject(out,"members",cJSON_Duplicate(cJSON_GetObjectItemCaseSensitive(parsed.manifest,"members"),1));
        cJSON *member=hb__team_member(parsed.manifest,hb__team_str(s,"account"));cJSON_AddStringToObject(out,"role",member?hb__team_str(member,"role"):"viewer");
    }
    *info=cJSON_PrintUnformatted(out);free(packet);hb__team_wire_clear(&parsed);dispose(s);cJSON_Delete(out);return *info?HB_OK:HB_ERR_NOMEM;
}
static bool current_account(hb_vault *v,const cJSON *s)
{
    char *account=NULL,*server=NULL;hb__vault_meta_get(v,"sync.account_id",&account);hb__vault_meta_get(v,"sync.server",&server);
    bool ok=account&&server&&!strcmp(account,hb__team_str(s,"account"))&&!strcmp(server,hb__team_str(s,"server"));free(account);free(server);return ok;
}
static void access_id(const cJSON *s,char id[37])
{
    crypto_hash_sha256_state hash;crypto_hash_sha256_init(&hash);const char *fields[]={"server","account","team"};
    for(int i=0;i<3;i++){const char *value=hb__team_str(s,fields[i]);crypto_hash_sha256_update(&hash,(const uint8_t *)value,strlen(value)+1);}
    uint8_t bytes[32];char hex[65];crypto_hash_sha256_final(&hash,bytes);bytes[6]=(bytes[6]&15)|0x50;bytes[8]=(bytes[8]&63)|0x80;sodium_bin2hex(hex,sizeof hex,bytes,32);
    snprintf(id,37,"%.8s-%.4s-%.4s-%.4s-%.12s",hex,hex+8,hex+12,hex+16,hex+20);
}
static hb_err load_guard(hb_vault *v,const char *id,cJSON **guard)
{
    *guard=NULL;char key[80],*raw=NULL;snprintf(key,sizeof key,"team.guard.%s",id);
    hb_err result=hb__vault_meta_get(v,key,&raw);if(result==HB_ERR_NOT_FOUND)return HB_OK;
    if(result!=HB_OK)return result;
    *guard=hb__team_json(raw,1024);free(raw);
    if(!*guard||!hb__team_str(*guard,"owner_key")||!hb__team_str(*guard,"digest")||hb__team_num(*guard,"revision")<0||hb__team_num(*guard,"epoch")<0){cJSON_Delete(*guard);*guard=NULL;return HB_ERR_CRYPTO;}
    return HB_OK;
}
static bool digest_valid(const char *value,int64_t revision)
{
    if(!value)return revision==0;
    if(revision==0)return !*value;
    if(strlen(value)!=64)return false;
    for(int i=0;i<64;i++)if(!((value[i]>='0'&&value[i]<='9')||(value[i]>='a'&&value[i]<='f')))return false;
    return true;
}
hb_err hb_team_store(hb_vault *v,const char *raw,char **out)
{
    if(out)*out=NULL;cJSON *s=state_parse(raw);if(!v||!s||!current_account(v,s)){dispose(s);return HB_ERR_INVALID;}
    char id[37];access_id(s,id);hb_obj *object=hb_obj_new_with_id("team_access",id);if(!object){dispose(s);return HB_ERR_NOMEM;}
    cJSON *guard=NULL;hb_err protected=load_guard(v,id,&guard);
    int64_t revision=hb__team_num(s,"seen_revision"),epoch=hb__team_num(s,"seen_epoch");if(revision<0)revision=0;if(epoch<0)epoch=0;
    const char *digest=hb__team_str(s,"seen_digest");if(!digest)digest="";
    bool was_revoked=guard&&cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(guard,"revoked"));
    int64_t guarded_revision=guard?hb__team_num(guard,"revision"):0;
    if(protected!=HB_OK||!digest_valid(digest,revision)||(guard&&(strcmp(hb__team_str(guard,"owner_key"),hb__team_str(s,"owner_key"))||revision<hb__team_num(guard,"revision")||epoch<hb__team_num(guard,"epoch")||
        (revision==hb__team_num(guard,"revision")&&strcmp(digest,hb__team_str(guard,"digest")))||
        ((was_revoked||suspended(v,id))&&!strcmp(hb__team_str(s,"status"),"active")&&revision<=hb__team_num(guard,"revision"))))){
        cJSON_Delete(guard);hb_obj_free(object);dispose(s);return HB_ERR_CRYPTO;
    }
    cJSON_Delete(guard);guard=cJSON_CreateObject();cJSON_AddStringToObject(guard,"owner_key",hb__team_str(s,"owner_key"));
    cJSON_AddStringToObject(guard,"digest",digest);
    cJSON_AddBoolToObject(guard,"revoked",!strcmp(hb__team_str(s,"status"),"revoked")||(was_revoked&&revision<=guarded_revision));
    cJSON_AddNumberToObject(guard,"revision",(double)revision);cJSON_AddNumberToObject(guard,"epoch",(double)epoch);char *guard_json=cJSON_PrintUnformatted(guard);cJSON_Delete(guard);
    const char *fields[]={"server","account","team","owner","status"};for(int i=0;i<5;i++)hb_obj_set_str(object,fields[i],hb__team_str(s,fields[i]));
    const char *name=hb__team_str(cJSON_GetObjectItemCaseSensitive(s,"content"),"name");hb_obj_set_str(object,"name",name?name:hb__team_str(s,"team"));
    hb_err result=guard_json?hb__vault_team_store(v,object,raw,guard_json,false):HB_ERR_NOMEM;free(guard_json);if(result==HB_OK&&out){*out=strdup(id);if(!*out)result=HB_ERR_NOMEM;}
    if(result==HB_OK&&!strcmp(hb__team_str(s,"status"),"active"))unsuspend(v,id);
    hb_obj_free(object);dispose(s);return result;
}
char *hb_team_load(hb_vault *v,const char *id)
{
    if(!v||!hb__team_uuid(id))return NULL;hb_obj *o=NULL;hb_err result=hb_vault_get(v,id,&o);
    bool allowed=result==HB_OK&&!hb_obj_tombstone(o)&&!strcmp(hb_obj_type(o),"team_access");hb_obj_free(o);if(!allowed)return NULL;
    char *raw=hb_vault_get_secret(v,id,"state");cJSON *s=state_parse(raw),*guard=NULL;bool valid=s&&current_account(v,s)&&load_guard(v,id,&guard)==HB_OK;
    if(valid){char expected[37];access_id(s,expected);valid=!strcmp(expected,id);}
    if(valid&&guard){
        valid=!strcmp(hb__team_str(guard,"owner_key"),hb__team_str(s,"owner_key"));
        int64_t revision=hb__team_num(guard,"revision"),epoch=hb__team_num(guard,"epoch");
        const char *digest=hb__team_str(guard,"digest"),*seen=hb__team_str(s,"seen_digest");
        if(valid&&((revision>0&&hb__team_num(s,"seen_revision")<revision)||(epoch>0&&hb__team_num(s,"seen_epoch")<epoch)||
           (revision>0&&hb__team_num(s,"seen_revision")==revision&&(!seen||strcmp(digest,seen))))){
            cJSON_DeleteItemFromObjectCaseSensitive(s,"seen_revision");cJSON_AddNumberToObject(s,"seen_revision",(double)revision);
            cJSON_DeleteItemFromObjectCaseSensitive(s,"seen_epoch");cJSON_AddNumberToObject(s,"seen_epoch",(double)epoch);
            cJSON_DeleteItemFromObjectCaseSensitive(s,"seen_digest");cJSON_AddStringToObject(s,"seen_digest",digest);
            dispose(cJSON_DetachItemFromObjectCaseSensitive(s,"content"));
            cJSON_ReplaceItemInObjectCaseSensitive(s,"status",cJSON_CreateString("stale"));
            hb_secret_free(raw);raw=secure_json(s);valid=raw!=NULL;
        }
    }
    bool persisted_denial=guard&&cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(guard,"revoked"))&&hb__team_num(s,"seen_revision")<=hb__team_num(guard,"revision");
    if(valid&&(persisted_denial||suspended(v,id))){
        dispose(cJSON_DetachItemFromObjectCaseSensitive(s,"content"));
        cJSON_ReplaceItemInObjectCaseSensitive(s,"status",cJSON_CreateString("revoked"));
        hb_secret_free(raw);raw=secure_json(s);valid=raw!=NULL;
    }
    cJSON_Delete(guard);dispose(s);if(!valid){hb_secret_free(raw);return NULL;}return raw;
}
hb_err hb_team_prepare_credential(hb_vault *v,const char *raw,const uint8_t vk[32],const char *credential_id,char **body)
{
    if(body)*body=NULL;hb_obj *object=NULL;if(!v||!credential_id||!body||hb_vault_get(v,credential_id,&object)!=HB_OK)return HB_ERR_NOT_FOUND;
    const char *type=hb_obj_type(object);hb_err result=HB_ERR_INVALID;char *data=NULL,*password=NULL,*private=NULL,*passphrase=NULL,*operation=NULL;
    cJSON *op=cJSON_CreateObject(),*item=cJSON_CreateObject();
    if(hb_obj_tombstone(object)||(strcmp(type,"key")&&strcmp(type,"cred"))||!strncmp(credential_id,"team:",5))goto out;
    data=hb_obj_to_json(object);cJSON *fields=hb__team_json(data,HB_TEAM_CONTENT_MAX);if(!fields)goto out;
    const char *allowed[]={"name","keytype","kind","bits","public","fp","fingerprint","created","confirm","comment"};cJSON *filtered=cJSON_CreateObject();
    for(size_t i=0;i<sizeof allowed/sizeof *allowed;i++){cJSON *field=cJSON_GetObjectItemCaseSensitive(fields,allowed[i]);if(field)cJSON_AddItemToObject(filtered,allowed[i],cJSON_Duplicate(field,1));}cJSON_Delete(fields);
    cJSON_AddStringToObject(item,"id",credential_id);cJSON_AddStringToObject(item,"type",type);cJSON_AddItemToObject(item,"data",filtered);cJSON *secret=cJSON_AddObjectToObject(item,"secret");
    if(!strcmp(type,"cred")){password=hb_vault_get_secret(v,credential_id,"password");if(!password)goto out;cJSON_AddStringToObject(secret,"password",password);}
    else {
        private=hb_vault_get_secret(v,credential_id,"private");passphrase=hb_vault_get_secret(v,credential_id,"passphrase");if(!private)goto out;
        cJSON_AddStringToObject(secret,"private",private);if(passphrase)cJSON_AddStringToObject(secret,"passphrase",passphrase);
    }
    cJSON_AddStringToObject(op,"op","put");cJSON_AddItemToObject(op,"item",item);item=NULL;operation=cJSON_PrintUnformatted(op);
    if(operation)result=hb_team_prepare(raw,vk,operation,body);
out:
    if(operation){sodium_memzero(operation,strlen(operation));free(operation);}free(data);hb_secret_free(password);hb_secret_free(private);hb_secret_free(passphrase);dispose(op);dispose(item);hb_obj_free(object);return result;
}
static cJSON *virtual_state(hb_vault *v,const char *id,char access[37],const char **item)
{
    if(!id||strlen(id)!=78||strncmp(id,"team:",5)||id[41]!=':')return NULL;memcpy(access,id+5,36);access[36]=0;*item=id+42;
    if(!hb__team_uuid(access)||!hb__team_uuid(*item))return NULL;
    if(suspended(v,access))return NULL;
    char *raw=hb_team_load(v,access);cJSON *state=state_parse(raw);hb_secret_free(raw);
    if(!state||strcmp(hb__team_str(state,"status"),"active")){dispose(state);return NULL;}return state;
}
static cJSON *find_item(const cJSON *state,const char *id)
{
    cJSON *item;cJSON_ArrayForEach(item,cJSON_GetObjectItemCaseSensitive(cJSON_GetObjectItemCaseSensitive(state,"content"),"items"))if(!strcmp(hb__team_str(item,"id"),id))return item;return NULL;
}
static hb_obj *virtual_object(const cJSON *state,const cJSON *item,const char *access)
{
    const char *type=hb__team_str(item,"type"),*item_id=hb__team_str(item,"id");if(!type||!item_id)return NULL;
    char id[79];snprintf(id,sizeof id,"team:%s:%s",access,item_id);hb_obj *o=hb_obj_new_with_id(type,id);if(!o)return NULL;
    cJSON_Delete(o->data);o->data=cJSON_Duplicate(cJSON_GetObjectItemCaseSensitive(item,"data"),1);
    const char *name=hb__team_str(o->data,"name"),*library=hb__team_str(cJSON_GetObjectItemCaseSensitive(state,"content"),"name");
    char display[1032];snprintf(display,sizeof display,"%s · %s",name?name:"",library?library:"");hb_obj_set_str(o,"name",display);
    hb_obj_set_str(o,"team_id",access);hb_obj_set_str(o,"team_name",library);return o;
}
hb_err hb__team_virtual_get(hb_vault *v,const char *id,hb_obj **out)
{
    *out=NULL;char access[37];const char *item_id=NULL;cJSON *state=virtual_state(v,id,access,&item_id);if(!state)return HB_ERR_NOT_FOUND;
    cJSON *item=find_item(state,item_id);if(item)*out=virtual_object(state,item,access);dispose(state);return *out?HB_OK:HB_ERR_NOT_FOUND;
}
char *hb__team_virtual_secret(hb_vault *v,const char *id,const char *field)
{
    char access[37];const char *item_id=NULL;cJSON *state=virtual_state(v,id,access,&item_id);if(!state)return NULL;
    cJSON *item=find_item(state,item_id);const char *value=hb__team_str(cJSON_GetObjectItemCaseSensitive(item,"secret"),field);
    char *result=value?hb_secret_strdup(value):NULL;dispose(state);return result;
}
hb_err hb__team_virtual_list(hb_vault *v,const char *type,hb_obj ***out,size_t *count)
{
    hb_obj **accesses=NULL;size_t n=0;hb_err result=hb_vault_list(v,"team_access",&accesses,&n);if(result!=HB_OK)return result;
    for(size_t i=0;i<n;i++){
        const char *access=hb_obj_id(accesses[i]);char *raw=hb_team_load(v,access);cJSON *state=state_parse(raw);hb_secret_free(raw);
        if(suspended(v,access)){dispose(state);continue;}
        if(!state||strcmp(hb__team_str(state,"status"),"active")){dispose(state);continue;}
        cJSON *item;cJSON_ArrayForEach(item,cJSON_GetObjectItemCaseSensitive(cJSON_GetObjectItemCaseSensitive(state,"content"),"items")){
            if(strcmp(type,hb__team_str(item,"type")))continue;
            hb_obj *o=virtual_object(state,item,access);hb_obj **next=o?realloc(*out,(*count+1)*sizeof **out):NULL;
            if(!next){hb_obj_free(o);result=HB_ERR_NOMEM;break;}*out=next;(*out)[(*count)++]=o;
        }
        dispose(state);if(result!=HB_OK)break;
    }
    hb_obj_list_free(accesses,n);return result;
}

hb_err hb_team_pending_body(const char *raw,char **body)
{
    if(body)*body=NULL;cJSON *s=state_parse(raw);
    if(!body||!s||strcmp(hb__team_str(s,"status"),"pending")){dispose(s);return HB_ERR_INVALID;}
    *body=cJSON_PrintUnformatted(cJSON_GetObjectItemCaseSensitive(s,"wire"));dispose(s);return *body?HB_OK:HB_ERR_INVALID;
}

hb_err hb_team_request_code(const char *raw,const uint8_t vk[32],char **code)
{
    if(code)*code=NULL;cJSON *s=state_parse(raw);identity *id=derive(vk);cJSON *request=s&&id?member_new(hb__team_str(s,"account"),id,"viewer"):NULL;
    if(!code||!request){dispose(s);sodium_free(id);cJSON_Delete(request);return HB_ERR_INVALID;}
    const char *fields[]={"server","team","owner_key"};for(int i=0;i<3;i++)cJSON_AddStringToObject(request,fields[i],hb__team_str(s,fields[i]));
    *code=encode_code(REQUEST_PREFIX,request);dispose(s);sodium_free(id);cJSON_Delete(request);return *code?HB_OK:HB_ERR_NOMEM;
}

/* HBBK has no account VK: restore the signed cache under the new local DEK,
 * but never promote its virtual entries or replace device-local trust floors.
 * It stays unusable until the original account binding is present. */
hb_err hb__team_restore_validate(hb_vault *v,const char *id,const cJSON *data,const char *raw)
{
    cJSON *s=state_parse(raw);if(!s)return HB_ERR_INVALID;char expected[37];access_id(s,expected);
    bool valid=hb__team_uuid(id)&&!strcmp(id,expected);const char *fields[]={"server","account","team","owner"};
    if(valid&&v){
        cJSON *guard=NULL;valid=load_guard(v,id,&guard)==HB_OK;
        if(valid&&guard)valid=!strcmp(hb__team_str(guard,"owner_key"),hb__team_str(s,"owner_key"));
        cJSON_Delete(guard);
    }
    for(int i=0;i<4&&valid;i++){const char *value=hb__team_str(data,fields[i]);valid=value&&!strcmp(value,hb__team_str(s,fields[i]));}
    const char *status=hb__team_str(s,"status");cJSON *content=cJSON_GetObjectItemCaseSensitive(s,"content"),*packet=cJSON_GetObjectItemCaseSensitive(s,"wire");
    if(valid&&(!strcmp(status,"active")||!strcmp(status,"pending"))){
        char *json=packet?cJSON_PrintUnformatted(packet):NULL;hb_team_wire wire={0};
        valid=content_ok(content)&&json&&hb__team_wire_parse(json,hb__team_str(s,"team"),hb__team_str(s,"owner_key"),&wire)==HB_OK&&hb__team_member(wire.manifest,hb__team_str(s,"account"));
        hb__team_wire_clear(&wire);free(json);
    }else if(valid)valid=!strcmp(status,"waiting")||!strcmp(status,"revoked")||!strcmp(status,"stale");
    dispose(s);return valid?HB_OK:HB_ERR_INVALID;
}
