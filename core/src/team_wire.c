/* Shared client/server validation. Raw signed bytes, never reserialized JSON,
 * are the integrity boundary. No secret key is required by this module. */
#include "team_wire.h"
#include <sodium.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

const char *hb__team_str(const cJSON *o,const char *key)
{ const cJSON *v=cJSON_GetObjectItemCaseSensitive(o,key);return cJSON_IsString(v)?v->valuestring:NULL; }
int64_t hb__team_num(const cJSON *o,const char *key)
{
    const cJSON *v=cJSON_GetObjectItemCaseSensitive(o,key);
    return cJSON_IsNumber(v)&&isfinite(v->valuedouble)&&v->valuedouble>=0&&v->valuedouble<=9007199254740991.0&&floor(v->valuedouble)==v->valuedouble?(int64_t)v->valuedouble:-1;
}
bool hb__team_uuid(const char *s)
{
    if(!s||strlen(s)!=36)return false;
    for(int i=0;i<36;i++)if(i==8||i==13||i==18||i==23){if(s[i]!='-')return false;}
    else if(!((s[i]>='0'&&s[i]<='9')||(s[i]>='a'&&s[i]<='f')))return false;
    return true;
}
static bool valid_tree(const cJSON *j,unsigned depth,size_t *budget)
{
    if(!j||depth>32||!*budget)return false;--*budget;
    unsigned count=0;
    for(const cJSON *child=j->child;child;child=child->next){
        if(++count>(cJSON_IsObject(j)?64:512))return false;
        if(cJSON_IsObject(j)){
            if(!child->string)return false;
            for(const cJSON *other=j->child;other!=child;other=other->next)if(!strcmp(other->string,child->string))return false;
        }
        if(!valid_tree(child,depth+1,budget))return false;
    }
    return true;
}
cJSON *hb__team_json(const char *s,size_t maximum)
{
    if(!s||strnlen(s,maximum+1)>maximum||strstr(s,"\\u0000"))return NULL;
    cJSON *j=cJSON_ParseWithOpts(s,NULL,1);size_t budget=10000;
    if(!j||!valid_tree(j,0,&budget)){cJSON_Delete(j);return NULL;}return j;
}
void hb__team_wipe_json(cJSON *j)
{
    if(!j)return;
    for(cJSON *c=j->child;c;c=c->next)hb__team_wipe_json(c);
    if(j->valuestring)sodium_memzero(j->valuestring,strlen(j->valuestring));
}
char *hb__team_b64(const uint8_t *bytes,size_t size)
{
    size_t n=sodium_base64_encoded_len(size,sodium_base64_VARIANT_URLSAFE_NO_PADDING);char *s=malloc(n);
    return s?sodium_bin2base64(s,n,bytes,size,sodium_base64_VARIANT_URLSAFE_NO_PADDING):NULL;
}
uint8_t *hb__team_unb64(const char *s,size_t maximum,size_t *size)
{
    if(size)*size=0;if(!s)return NULL;size_t n=strnlen(s,maximum*2+1);
    if(n>maximum*2||n%4==1||strchr(s,'='))return NULL;
    uint8_t *bytes=sodium_malloc(n+1);size_t used=0;
    if(!bytes)return NULL;
    if(sodium_base642bin(bytes,n+1,s,n,NULL,&used,NULL,sodium_base64_VARIANT_URLSAFE_NO_PADDING)||used>maximum){sodium_free(bytes);return NULL;}
    char *canonical=hb__team_b64(bytes,used);bool ok=canonical&&!strcmp(s,canonical);free(canonical);
    if(!ok){sodium_free(bytes);return NULL;}bytes[used]=0;if(size)*size=used;return bytes;
}
cJSON *hb__team_member(const cJSON *manifest,const char *account)
{
    if(!account)return NULL;cJSON *member;
    cJSON_ArrayForEach(member,cJSON_GetObjectItemCaseSensitive(manifest,"members")){
        const char *id=hb__team_str(member,"id");if(id&&!strcmp(id,account))return member;
    }return NULL;
}
static bool binary_field(const cJSON *o,const char *key,size_t length)
{
    size_t n;uint8_t *p=hb__team_unb64(hb__team_str(o,key),length,&n);bool ok=p&&n==length;sodium_free(p);return ok;
}
void hb__team_wire_clear(hb_team_wire *w)
{
    if(!w)return;cJSON_Delete(w->packet);cJSON_Delete(w->manifest);cJSON_Delete(w->document);
    free(w->manifest_bytes);free(w->document_bytes);memset(w,0,sizeof *w);
}
hb_err hb__team_wire_parse(const char *json,const char *team,const char *owner_key,hb_team_wire *w)
{
    memset(w,0,sizeof *w);if(sodium_init()<0||!hb__team_uuid(team))return HB_ERR_INVALID;
    w->packet=hb__team_json(json,HB_TEAM_PACKET_MAX);if(!w->packet)goto invalid;
    const char *fields[]={"manifest","document"};char **buffers[]={&w->manifest_bytes,&w->document_bytes};
    size_t *lengths[]={&w->manifest_len,&w->document_len};cJSON **objects[]={&w->manifest,&w->document};
    for(int i=0;i<2;i++){
        size_t size;uint8_t *bytes=hb__team_unb64(hb__team_str(w->packet,fields[i]),i?1024*1024:128*1024,&size);
        if(!bytes)goto invalid;*buffers[i]=malloc(size+1);if(*buffers[i])memcpy(*buffers[i],bytes,size+1);sodium_free(bytes);
        if(!*buffers[i]||strlen(*buffers[i])!=size)goto invalid;
        *lengths[i]=size;*objects[i]=hb__team_json(*buffers[i],i?1024*1024:128*1024);if(!*objects[i])goto invalid;
    }
    w->team=hb__team_str(w->manifest,"team");w->owner=hb__team_str(w->manifest,"owner");
    w->epoch=hb__team_num(w->manifest,"epoch");w->revision=hb__team_num(w->document,"revision");w->writer=hb__team_str(w->document,"writer");
    if(!w->team||strcmp(w->team,team)||!hb__team_uuid(w->owner)||w->epoch<1||w->revision<1||
       hb__team_num(w->manifest,"v")!=1||hb__team_num(w->document,"v")!=1||!w->writer||
       !hb__team_str(w->document,"team")||strcmp(hb__team_str(w->document,"team"),team)||hb__team_num(w->document,"epoch")!=w->epoch)goto invalid;
    cJSON *members=cJSON_GetObjectItemCaseSensitive(w->manifest,"members"),*member;int count=cJSON_GetArraySize(members),owners=0;
    if(!cJSON_IsArray(members)||count<1||count>HB_TEAM_MEMBERS_MAX)goto invalid;
    cJSON_ArrayForEach(member,members){
        const char *id=hb__team_str(member,"id"),*role=hb__team_str(member,"role");
        if(!hb__team_uuid(id)||!role||(!strcmp(role,"owner")?false:strcmp(role,"editor")&&strcmp(role,"viewer"))||
           !binary_field(member,"box",32)||!binary_field(member,"sign",32)||!binary_field(member,"envelope",160))goto invalid;
        for(cJSON *other=members->child;other!=member;other=other->next)if(!strcmp(id,hb__team_str(other,"id")))goto invalid;
        if(!strcmp(role,"owner")){owners++;if(strcmp(id,w->owner))goto invalid;}
    }
    cJSON *owner=hb__team_member(w->manifest,w->owner),*writer=hb__team_member(w->manifest,w->writer);
    if(owners!=1||!owner||!writer||!strcmp(hb__team_str(writer,"role"),"viewer")||!owner_key||strcmp(owner_key,hb__team_str(owner,"sign")))goto invalid;
    unsigned char digest[32];char hex[65];crypto_hash_sha256(digest,(const unsigned char *)w->manifest_bytes,w->manifest_len);sodium_bin2hex(hex,sizeof hex,digest,sizeof digest);
    if(!hb__team_str(w->document,"manifest")||strcmp(hex,hb__team_str(w->document,"manifest")))goto invalid;
    const char *signatures[]={"manifest_sig","document_sig"};const char *keys[]={owner_key,hb__team_str(writer,"sign")};
    for(int i=0;i<2;i++){
        size_t sn=0,kn=0;uint8_t *sig=hb__team_unb64(hb__team_str(w->packet,signatures[i]),64,&sn),*pk=hb__team_unb64(keys[i],32,&kn);
        bool ok=sig&&pk&&sn==64&&kn==32&&!crypto_sign_verify_detached(sig,(const unsigned char *)*buffers[i],*lengths[i],pk);
        sodium_free(sig);sodium_free(pk);if(!ok)goto invalid;
    }
    if(!hb__team_str(w->document,"blob")||strlen(hb__team_str(w->document,"blob"))>800000)goto invalid;
    return HB_OK;
invalid:hb__team_wire_clear(w);return HB_ERR_CRYPTO;
}
