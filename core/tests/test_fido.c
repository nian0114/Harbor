#include "test.h"
#include "harbor/keys.h"
#include "harbor/fido.h"
#include "fido_priv.h"
#include <sodium.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void)
{
    hb_core_init();unsigned char pk[32],sk[64],handle[64];
    crypto_sign_keypair(pk,sk);randombytes_buf(handle,sizeof handle);
    hb_key_info key={0},inspected={0};hb_sk_key parsed={0};
    CHECK_EQ_INT(hb__key_sk_stub(pk,"ssh:",1,handle,sizeof handle,"fixture",&key),HB_OK);
    CHECK(key.kind&&!strcmp(key.kind,"ed25519-sk"));CHECK_EQ_INT(key.bits,256);
    CHECK(key.public_line&&!strncmp(key.public_line,"sk-ssh-ed25519@openssh.com ",26));
    CHECK_EQ_INT(hb_key_inspect((unsigned char *)key.private_text,strlen(key.private_text),NULL,&inspected),HB_OK);
    CHECK(inspected.kind&&!strcmp(inspected.kind,"ed25519-sk"));CHECK(!inspected.encrypted);
    CHECK_EQ_INT(hb__key_sk_parse(key.private_text,&parsed),HB_OK);
    CHECK_EQ_INT(parsed.handle_len,sizeof handle);CHECK(!memcmp(parsed.handle,handle,sizeof handle));
    CHECK(!memcmp(parsed.public_key,pk,32));CHECK_EQ_INT(parsed.flags,1);CHECK(!strcmp(parsed.application,"ssh:"));
    hb__key_sk_clear(&parsed);
    CHECK_EQ_INT(hb__key_sk_parse("-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----",&parsed),HB_ERR_INVALID);
    hb_key_info_clear(&inspected);
    CHECK_EQ_INT(hb__key_sk_stub(pk,"web:",1,handle,sizeof handle,NULL,&inspected),HB_ERR_INVALID);
    unsigned char raw[64];memset(raw,0x42,sizeof raw);size_t len=0;
    unsigned char *wire=hb__sk_signature_encode(raw,5,0x12345678,&len);
    CHECK(wire!=NULL);CHECK_EQ_INT(len,73);
    if(wire){CHECK_EQ_INT(wire[3],64);CHECK(!memcmp(wire+4,raw,64));CHECK_EQ_INT(wire[68],5);CHECK_EQ_INT(wire[69],0x12);CHECK_EQ_INT(wire[70],0x34);CHECK_EQ_INT(wire[71],0x56);CHECK_EQ_INT(wire[72],0x78);free(wire);}
    char *error=NULL;hb_key_info absent={0};
    CHECK(hb_fido_generate("/nonexistent/harbor-fido-test",NULL,"fixture",&absent,&error)!=HB_OK);
    CHECK(absent.private_text==NULL);CHECK(absent.public_line==NULL);free(error);
    /* Export an ephemeral stub for optional independent OpenSSH format checks. */
    const char *path=getenv("HARBOR_TEST_SK_STUB");if(path){FILE *f=fopen(path,"w");CHECK(f!=NULL);if(f){fputs(key.private_text,f);fclose(f);}}
    hb_key_info_clear(&key);hb_key_info_clear(&inspected);hb_key_info_clear(&absent);
    sodium_memzero(sk,sizeof sk);sodium_memzero(handle,sizeof handle);
    printf("fido: %d checks, %d failures\n",hb_t_checks,hb_t_failures);return hb_t_failures?1:0;
}
