#pragma once
#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#include <sys/socket.h>
#include <unistd.h>
#endif
#include <ngtcp2/ngtcp2.h>
#include <ngtcp2/ngtcp2_crypto.h>
#include <ngtcp2/ngtcp2_crypto_ossl.h>
#include <openssl/rand.h>
#include <openssl/ssl.h>
#include <openssl/err.h>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace harbor {
static ngtcp2_tstamp stamp() {
    using namespace std::chrono;
    return duration_cast<nanoseconds>(steady_clock::now().time_since_epoch()).count();
}

static void randomBytes(uint8_t* bytes, size_t length, const ngtcp2_rand_ctx*) {
    if (RAND_bytes(bytes,length)!=1) std::abort();
}


struct QuicClient {
    ngtcp2_conn* conn = nullptr;
    ngtcp2_crypto_ossl_ctx* adapter = nullptr;
    SSL_CTX* ctx = nullptr;
    SSL* tls = nullptr;
    ngtcp2_crypto_conn_ref ref{};
    uint8_t pin[32]{};
    QuicClient()=default;
    QuicClient(const QuicClient&)=delete;
    QuicClient& operator=(const QuicClient&)=delete;
    ~QuicClient() {
        if (tls) SSL_set_app_data(tls,nullptr);
        if (conn) ngtcp2_conn_del(conn);
        SSL_free(tls);
        if (adapter) ngtcp2_crypto_ossl_ctx_del(adapter);
        SSL_CTX_free(ctx);
    }


    bool initialize(ngtcp2_path& path, X509* cert, EVP_PKEY* key, const uint8_t expected[32],
                    const char* protocol, ngtcp2_recv_stream_data receive, void* owner,
                    ngtcp2_stream_close closed=nullptr,ngtcp2_acked_stream_data_offset ack=nullptr) {
        memcpy(pin,expected,sizeof pin);
        ctx=SSL_CTX_new(TLS_client_method());
        if (!ctx || !SSL_CTX_use_certificate(ctx,cert) || !SSL_CTX_use_PrivateKey(ctx,key) ||
            !SSL_CTX_check_private_key(ctx) || !SSL_CTX_set_min_proto_version(ctx,TLS1_3_VERSION)) return false;
        SSL_CTX_set_verify(ctx,SSL_VERIFY_PEER,nullptr);
        SSL_CTX_set_cert_verify_callback(ctx,[](X509_STORE_CTX* store,void* arg)->int {
            X509* leaf=X509_STORE_CTX_get0_cert(store);
            unsigned n=0;
            uint8_t digest[32];
            if (leaf && X509_digest(leaf,EVP_sha256(),digest,&n) && n==32 &&
                CRYPTO_memcmp(digest,arg,32)==0) return 1;
            X509_STORE_CTX_set_error(store,X509_V_ERR_CERT_REJECTED);
            return 0;
        },pin);
        tls=SSL_new(ctx);
        auto length=strlen(protocol);
        if (!tls || !length || length>255 || !SSL_set_tlsext_host_name(tls,"harbor-agent.local")) return false;
        uint8_t alpn[256]{};
        alpn[0] = uint8_t(length);
        memcpy(alpn+1,protocol,length);
        if (SSL_set_alpn_protos(tls,alpn,length+1) ||
            ngtcp2_crypto_ossl_configure_client_session(tls) ||
            ngtcp2_crypto_ossl_ctx_new(&adapter,tls)) return false;
        ref.user_data = this;
        ref.get_conn = [](ngtcp2_crypto_conn_ref* r){ return static_cast<QuicClient*>(r->user_data)->conn; };
        SSL_set_app_data(tls,&ref);
        SSL_set_connect_state(tls);
        ngtcp2_callbacks cb{};
        cb.client_initial = ngtcp2_crypto_client_initial_cb;
        cb.recv_crypto_data = ngtcp2_crypto_recv_crypto_data_cb;
        cb.encrypt = ngtcp2_crypto_encrypt_cb;
        cb.decrypt = ngtcp2_crypto_decrypt_cb;
        cb.hp_mask = ngtcp2_crypto_hp_mask_cb;
        cb.recv_retry = ngtcp2_crypto_recv_retry_cb;
        cb.rand = randomBytes;
        cb.update_key = ngtcp2_crypto_update_key_cb;
        cb.delete_crypto_aead_ctx = ngtcp2_crypto_delete_crypto_aead_ctx_cb;
        cb.delete_crypto_cipher_ctx = ngtcp2_crypto_delete_crypto_cipher_ctx_cb;
        cb.version_negotiation = ngtcp2_crypto_version_negotiation_cb;
        cb.get_path_challenge_data2 = ngtcp2_crypto_get_path_challenge_data2_cb;
        cb.get_new_connection_id2 = [](ngtcp2_conn*,ngtcp2_cid* cid,ngtcp2_stateless_reset_token* token,
                                        size_t size,void*) {
            cid->datalen = size;
            randomBytes(cid->data,size,nullptr);
            randomBytes(token->data,sizeof(token->data),nullptr);
            return 0;
        };
        cb.recv_stream_data=receive;
        cb.stream_close=closed;
        cb.acked_stream_data_offset=ack;
        ngtcp2_cid src{},dst{};
        src.datalen = dst.datalen = 12;
        randomBytes(src.data,12,nullptr);
        randomBytes(dst.data,12,nullptr);
        ngtcp2_settings settings;
        ngtcp2_settings_default(&settings);
        settings.initial_ts = stamp();
        ngtcp2_transport_params params;
        ngtcp2_transport_params_default(&params);
        params.initial_max_data = params.initial_max_stream_data_bidi_local = 65536;
        if (ngtcp2_conn_client_new(&conn,&dst,&src,&path,NGTCP2_PROTO_VER_V1,
                                   &cb,&settings,&params,nullptr,owner)) return false;
        ngtcp2_conn_set_tls_native_handle(conn,adapter);
        return true;
    }

};
}
