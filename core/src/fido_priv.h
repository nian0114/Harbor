#ifndef HB_FIDO_PRIV_H
#define HB_FIDO_PRIV_H
#include "harbor/fido.h"
typedef struct {
    unsigned char public_key[32];
    char *application;
    unsigned char *handle;
    size_t handle_len;
    uint8_t flags;
} hb_sk_key;
/* Stub material, not a software private key. Handle storage is locked/cleared. */
hb_err hb__key_sk_stub(const unsigned char pub[32],const char *application,
                       uint8_t flags,const unsigned char *handle,size_t len,
                       const char *comment,hb_key_info *out);
unsigned char *hb__key_public_blob(const char *line,size_t *len);
unsigned char *hb__sk_signature_encode(const unsigned char raw[64],uint8_t flags,uint32_t counter,size_t *len);
hb_err hb__key_sk_parse(const char *private_text,hb_sk_key *out);
void hb__key_sk_clear(hb_sk_key *key);
hb_err hb__fido_sign(const hb_sk_key *key,const unsigned char *data,size_t len,
                     const char *pin,unsigned char signature[64],uint8_t *flags,
                     uint32_t *counter,char **error);
#endif
