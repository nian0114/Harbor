#include <ngtcp2/ngtcp2.h>
#include <ngtcp2/ngtcp2_crypto_ossl.h>
#include <openssl/ssl.h>
#include <stdio.h>
#include "../../../core/src/agent_identity.h"
#ifdef __APPLE__
#include <Security/Security.h>
static int check_identity(EVP_PKEY *key,X509 *cert) {
    unsigned char *der=NULL,*priv=NULL;
    int n=i2d_X509(cert,&der),m=i2d_PrivateKey(key,&priv);
    if (n<=0 || m<=0) return 0;
    CFDataRef bytes=CFDataCreate(NULL,der,n);
    CFDataRef secret=CFDataCreateWithBytesNoCopy(NULL,priv,m,kCFAllocatorNull);
    const void *names[]={kSecAttrKeyType,kSecAttrKeyClass};
    const void *values[]={kSecAttrKeyTypeRSA,kSecAttrKeyClassPrivate};
    CFDictionaryRef attrs=CFDictionaryCreate(NULL,names,values,2,NULL,NULL);
    SecCertificateRef leaf=SecCertificateCreateWithData(NULL,bytes);
    SecKeyRef signing=SecKeyCreateWithData(secret,attrs,NULL);
    SecIdentityRef identity=leaf && signing ? SecIdentityCreate(NULL,leaf,signing) : NULL;
    int ok=identity!=NULL;
    if (identity) CFRelease(identity);
    if (signing) CFRelease(signing);
    if (leaf) CFRelease(leaf);
    CFRelease(attrs);
    CFRelease(secret);
    CFRelease(bytes);
    OPENSSL_clear_free(priv,m);
    OPENSSL_free(der);
    return ok;
}
#endif

int main(void) {
    const ngtcp2_info *info = ngtcp2_version(NGTCP2_VERSION_NUM);
    if (!info || ngtcp2_crypto_ossl_init() != 0) return 1;
    SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());
    if (!ctx) return 2;
    unsigned char previous[32]={0};
    for (int i=0;i<2;i++) {
        EVP_PKEY *key=NULL;
        X509 *cert=NULL;
        uint8_t fingerprint[32];
        if (!hb_agent_identity(&key,&cert,fingerprint) || !memcmp(previous,fingerprint,32) ||
            !SSL_CTX_use_certificate(ctx,cert) || !SSL_CTX_use_PrivateKey(ctx,key) ||
            !SSL_CTX_check_private_key(ctx)) return 5;
#ifdef __APPLE__
        if (!check_identity(key,cert)) return 6;
#endif
        memcpy(previous,fingerprint,32);
        EVP_PKEY_free(key);
        X509_free(cert);
    }
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER, NULL);
    if (!SSL_CTX_set_min_proto_version(ctx, TLS1_3_VERSION)) return 3;
    SSL *ssl = SSL_new(ctx);
    if (!ssl || ngtcp2_crypto_ossl_configure_client_session(ssl) != 0) return 4;
    printf("ngtcp2 %s, %s, QUIC client TLS configured\n", info->version_str,
           OpenSSL_version(OPENSSL_VERSION));
    SSL_free(ssl);
    SSL_CTX_free(ctx);
    ngtcp2_crypto_ossl_free();
    return 0;
}
