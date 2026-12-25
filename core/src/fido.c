#include "harbor/platform.h"
#include "harbor/fido.h"
#include "fido_priv.h"
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <pthread.h>
#include <sodium.h>
#ifdef HAVE_FIDO2
#include <fido.h>
#include <fido/eddsa.h>

static pthread_once_t once=PTHREAD_ONCE_INIT;
static void initialize(void){fido_init(0);}
static hb_err fido_result(int code,char **error)
{
    if(error)*error=code==FIDO_OK?NULL:strdup(fido_strerr(code));
    if(code==FIDO_OK)return HB_OK;
    if(code==FIDO_ERR_PIN_REQUIRED||code==FIDO_ERR_PIN_INVALID)return HB_ERR_PASSPHRASE;
    if(code==FIDO_ERR_NO_CREDENTIALS)return HB_ERR_NOT_FOUND;
    return HB_ERR_CRYPTO;
}
#endif
void hb_fido_devices_free(hb_fido_device *devices,size_t count)
{
    for(size_t i=0;i<count;i++){free(devices[i].path);free(devices[i].name);}free(devices);
}
hb_err hb_fido_devices(hb_fido_device **out,size_t *count)
{
    if(!out||!count)return HB_ERR_INVALID;*out=NULL;*count=0;
    if (hb_platform_probe(HB_PLATFORM_FIDO2)) return HB_ERR_UNSUPPORTED;
#ifdef HAVE_FIDO2
    pthread_once(&once,initialize);size_t n=0;
    fido_dev_info_t *info=fido_dev_info_new(64);if(!info)return HB_ERR_NOMEM;
    int rc=fido_dev_info_manifest(info,64,&n);
    if(rc!=FIDO_OK){fido_dev_info_free(&info,64);return HB_ERR_IO;}
    hb_fido_device *devices=calloc(n?n:1,sizeof *devices);if(!devices){fido_dev_info_free(&info,64);return HB_ERR_NOMEM;}
    for(size_t i=0;i<n;i++) {
        const fido_dev_info_t *entry=fido_dev_info_ptr(info,i);
        const char *manufacturer=fido_dev_info_manufacturer_string(entry),*product=fido_dev_info_product_string(entry),*path=fido_dev_info_path(entry);
        if(!path)continue;
        devices[*count].path=strdup(path);char name[512];snprintf(name,sizeof name,"%s %s",manufacturer?manufacturer:"FIDO2",product?product:"");
        devices[*count].name=strdup(name);
        if(!devices[*count].path||!devices[*count].name){hb_fido_devices_free(devices,*count+1);fido_dev_info_free(&info,64);*count=0;return HB_ERR_NOMEM;}
        (*count)++;
    }
    fido_dev_info_free(&info,64);*out=devices;return HB_OK;
#else
    return HB_ERR_UNSUPPORTED;
#endif
}
hb_err hb_fido_generate(const char *path,const char *pin,const char *comment,hb_key_info *out,char **error)
{
    if(error)*error=NULL;if(!out)return HB_ERR_INVALID;memset(out,0,sizeof *out);
    if (hb_platform_probe(HB_PLATFORM_FIDO2)) return HB_ERR_UNSUPPORTED;
    if(!path||!*path)return HB_ERR_NOT_FOUND;
#ifdef HAVE_FIDO2
    hb_core_init();pthread_once(&once,initialize);
    fido_dev_t *dev=fido_dev_new();fido_cred_t *cred=fido_cred_new();hb_err e=HB_ERR_NOMEM;bool opened=false;
    if(!dev||!cred)goto done;
    fido_dev_set_timeout(dev,25000);int rc=fido_dev_open(dev,path);
    if(rc!=FIDO_OK){e=fido_result(rc,error);goto done;}opened=true;
    unsigned char challenge[32],user[32];randombytes_buf(challenge,32);randombytes_buf(user,32);
    rc=fido_cred_set_type(cred,COSE_EDDSA);
    if(rc==FIDO_OK)rc=fido_cred_set_clientdata_hash(cred,challenge,32);
    if(rc==FIDO_OK)rc=fido_cred_set_rp(cred,"ssh:","Harbor SSH");
    if(rc==FIDO_OK)rc=fido_cred_set_user(cred,user,32,"Harbor",comment?comment:"Harbor SSH",NULL);
    if(rc==FIDO_OK)rc=fido_cred_set_rk(cred,FIDO_OPT_FALSE);
    if(rc==FIDO_OK)rc=fido_dev_make_cred(dev,cred,pin&&*pin?pin:NULL);
    if(rc==FIDO_OK && fido_cred_fmt(cred) && strcmp(fido_cred_fmt(cred),"none"))
        rc=fido_cred_x5c_len(cred)?fido_cred_verify(cred):fido_cred_verify_self(cred);
    e=fido_result(rc,error);
    if(e==HB_OK) {
        if(fido_cred_pubkey_len(cred)!=32)e=HB_ERR_CRYPTO;
        else e=hb__key_sk_stub(fido_cred_pubkey_ptr(cred),"ssh:",1,fido_cred_id_ptr(cred),fido_cred_id_len(cred),comment,out);
    }
    sodium_memzero(user,sizeof user);sodium_memzero(challenge,sizeof challenge);
done:
    if(opened)fido_dev_close(dev);fido_dev_free(&dev);fido_cred_free(&cred);return e;
#else
    (void)pin;(void)comment;return HB_ERR_UNSUPPORTED;
#endif
}
hb_err hb__fido_sign(const hb_sk_key *key,const unsigned char *data,size_t len,
                     const char *pin,unsigned char signature[64],uint8_t *flags,uint32_t *counter,char **error)
{
    if(error)*error=NULL;
    if(!key||!key->application||!key->handle||!data||!signature||!flags||!counter)return HB_ERR_INVALID;
    if (hb_platform_probe(HB_PLATFORM_FIDO2)) return HB_ERR_UNSUPPORTED;
#ifdef HAVE_FIDO2
    hb_core_init();hb_fido_device *devices=NULL;size_t n=0;hb_err e=hb_fido_devices(&devices,&n);
    if(e!=HB_OK)return e;if(!n){hb_fido_devices_free(devices,n);return HB_ERR_NOT_FOUND;}
    /* Never send a PIN to a different authenticator while searching for a
     * credential: devices can have independent PINs and retry counters. */
    if(n!=1){hb_fido_devices_free(devices,n);if(error)*error=strdup("Connect only the intended security key while authenticating");return HB_ERR_INVALID;}
    unsigned char hash[32];crypto_hash_sha256(hash,data,len);e=HB_ERR_NOT_FOUND;
    for(size_t i=0;i<n;i++) {
        fido_dev_t *dev=fido_dev_new();fido_assert_t *assertion=fido_assert_new();eddsa_pk_t *pub=eddsa_pk_new();bool opened=false;
        if(!dev||!assertion||!pub){e=HB_ERR_NOMEM;goto next;}
        fido_dev_set_timeout(dev,25000);int rc=fido_dev_open(dev,devices[i].path);
        if(rc!=FIDO_OK){e=fido_result(rc,error);goto next;}opened=true;
        rc=fido_assert_set_clientdata_hash(assertion,hash,32);
        if(rc==FIDO_OK)rc=fido_assert_set_rp(assertion,key->application);
        if(rc==FIDO_OK)rc=fido_assert_allow_cred(assertion,key->handle,key->handle_len);
        if(rc==FIDO_OK)rc=fido_assert_set_up(assertion,(key->flags&1)?FIDO_OPT_TRUE:FIDO_OPT_OMIT);
        if(rc==FIDO_OK && (key->flags&4))rc=fido_assert_set_uv(assertion,FIDO_OPT_TRUE);
        if(rc==FIDO_OK)rc=fido_dev_get_assert(dev,assertion,pin&&*pin?pin:NULL);
        if(rc==FIDO_OK)rc=eddsa_pk_from_ptr(pub,key->public_key,32);
        if(rc==FIDO_OK)rc=fido_assert_verify(assertion,0,COSE_EDDSA,pub);
        e=fido_result(rc,error);
        if(e==HB_OK) {
            if(fido_assert_count(assertion)!=1||fido_assert_sig_len(assertion,0)!=64)e=HB_ERR_CRYPTO;
            else {memcpy(signature,fido_assert_sig_ptr(assertion,0),64);*flags=fido_assert_flags(assertion,0);*counter=fido_assert_sigcount(assertion,0);}
        }
next:
        if(opened)fido_dev_close(dev);fido_dev_free(&dev);fido_assert_free(&assertion);eddsa_pk_free(&pub);
        if(e==HB_OK||e==HB_ERR_PASSPHRASE||e!=HB_ERR_NOT_FOUND)break;
        if(error){free(*error);*error=NULL;}
    }
    sodium_memzero(hash,sizeof hash);hb_fido_devices_free(devices,n);return e;
#else
    (void)len;(void)pin;return HB_ERR_UNSUPPORTED;
#endif
}
