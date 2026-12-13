#ifndef HB_AGENT_IDENTITY_H
#define HB_AGENT_IDENTITY_H
#include <openssl/evp.h>
#include <openssl/x509.h>
#include <openssl/rand.h>
#include <stdbool.h>
#include <stdint.h>

static inline bool hb_agent_identity(EVP_PKEY **key,X509 **leaf,uint8_t fingerprint[32])
{
    EVP_PKEY *k=EVP_PKEY_Q_keygen(NULL,NULL,"RSA",(size_t)2048);
    X509 *x=X509_new();
    uint64_t serial=0;
    unsigned n=0;
    if (!k || !x || RAND_bytes((unsigned char *)&serial,sizeof serial)!=1 ||
        !ASN1_INTEGER_set_uint64(X509_get_serialNumber(x),serial|1) ||
        !X509_set_version(x,2) || !X509_gmtime_adj(X509_getm_notBefore(x),-300) ||
        !X509_gmtime_adj(X509_getm_notAfter(x),86400) ||
        !X509_NAME_add_entry_by_txt(X509_get_subject_name(x),"CN",MBSTRING_ASC,
            (const unsigned char *)"Harbor Agent Session",-1,-1,0) ||
        !X509_set_issuer_name(x,X509_get_subject_name(x)) || !X509_set_pubkey(x,k) ||
        !X509_sign(x,k,EVP_sha256()) || !X509_digest(x,EVP_sha256(),fingerprint,&n) || n!=32) {
        X509_free(x);
        EVP_PKEY_free(k);
        return false;
    }
    *key=k;
    *leaf=x;
    return true;
}
#endif
