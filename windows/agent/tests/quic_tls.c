#include <ngtcp2/ngtcp2.h>
#include <ngtcp2/ngtcp2_crypto_ossl.h>
#include <openssl/ssl.h>
#include <stdio.h>

int main(void) {
    const ngtcp2_info *info = ngtcp2_version(NGTCP2_VERSION_NUM);
    if (!info || ngtcp2_crypto_ossl_init() != 0) return 1;
    SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());
    if (!ctx) return 2;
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
