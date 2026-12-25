/* Real TLS/RDP negotiation and native-depth bitmap decoding, loopback only.
 * No desktop, credentials, trust-store files, external daemon or speaker. */
#include "harbor/rd.h"
#include "test.h"
#include <freerdp/freerdp.h>
#include <freerdp/listener.h>
#include <freerdp/peer.h>
#include <freerdp/error.h>
#include <freerdp/crypto/certificate.h>
#include <freerdp/crypto/privatekey.h>
#include <winpr/ssl.h>
#include <winpr/synch.h>
#include <openssl/pem.h>
#include <openssl/rsa.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <unistd.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <time.h>
#include <sodium.h>

#define SIDE 256
#define TILE 64

typedef enum { NATIVE, REQUIRE_32, SELECT_32, REJECT_ALL, LOGON_ERROR, CHANGE_CERT } server_mode;
typedef struct {
    freerdp_listener *listener;
    pthread_t thread;
    atomic_bool stop;
    atomic_int attempts, depths[33], gfx, bytes;
    server_mode mode;
    bool hold_32;
    int port;
    const char *cert, *key;
    char *next_cert, *next_key;
} fixture;
typedef struct { rdpContext context; fixture *fx; } peer_context;

static double now(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static char *pem_text(BIO *bio)
{
    char *data = NULL;
    long len = BIO_get_mem_data(bio, &data);
    return len > 0 ? strndup(data, (size_t)len) : NULL;
}

static int certificate(char **cert, char **key)
{
    EVP_PKEY_CTX *ctx = EVP_PKEY_CTX_new_id(EVP_PKEY_RSA, NULL);
    EVP_PKEY *pkey = NULL;
    X509 *x = X509_new();
    BIO *cb = BIO_new(BIO_s_mem()), *kb = BIO_new(BIO_s_mem());
    int ok = ctx && x && cb && kb && EVP_PKEY_keygen_init(ctx) > 0 &&
        EVP_PKEY_CTX_set_rsa_keygen_bits(ctx, 2048) > 0 && EVP_PKEY_keygen(ctx, &pkey) > 0;
    if (ok) {
        X509_NAME *name = X509_get_subject_name(x);
        ok = X509_set_version(x, 2) && ASN1_INTEGER_set(X509_get_serialNumber(x), 1) &&
            X509_gmtime_adj(X509_getm_notBefore(x), -60) &&
            X509_gmtime_adj(X509_getm_notAfter(x), 3600) && X509_set_pubkey(x, pkey) &&
            X509_NAME_add_entry_by_txt(name, "CN", MBSTRING_ASC,
                                      (const unsigned char *)"127.0.0.1", -1, -1, 0) &&
            X509_set_issuer_name(x, name) && X509_sign(x, pkey, EVP_sha256()) > 0 &&
            PEM_write_bio_X509(cb, x) && PEM_write_bio_PrivateKey(kb, pkey, NULL, NULL, 0, NULL, NULL);
    }
    if (ok) { *cert = pem_text(cb); *key = pem_text(kb); ok = *cert && *key; }
    BIO_free(cb); BIO_free(kb); X509_free(x); EVP_PKEY_free(pkey); EVP_PKEY_CTX_free(ctx);
    return ok;
}

static BOOL capabilities(freerdp_peer *peer)
{
    fixture *fx = ((peer_context *)peer->context)->fx;
    rdpSettings *s = peer->context->settings;
    UINT32 depth = freerdp_settings_get_uint32(s, FreeRDP_ColorDepth);
    atomic_fetch_add(&fx->attempts, 1);
    if (depth <= 32) atomic_fetch_add(&fx->depths[depth], 1);
    if (freerdp_settings_get_bool(s, FreeRDP_SupportGraphicsPipeline))
        atomic_fetch_add(&fx->gfx, 1);
    if (fx->hold_32 && depth == 32) {
        /* Keep the retry in negotiation until the client cancellation has
         * finished; do not race a successful activation against the UI. */
        while (!atomic_load(&fx->stop)) usleep(1000);
        return FALSE;
    }
    if (fx->mode == LOGON_ERROR) {
        freerdp_set_error_info(peer->context->rdp, ERRINFO_LOGON_TIMEOUT);
        BOOL sent = freerdp_send_error_info(peer->context->rdp);
        (void)sent;
        return FALSE;
    }
    if (fx->mode == REJECT_ALL ||
        ((fx->mode == REQUIRE_32 || fx->mode == CHANGE_CERT) && depth != 32)) {
        freerdp_set_error_info(peer->context->rdp, ERRINFO_GRAPHICS_MODE_NOT_SUPPORTED);
        BOOL sent = freerdp_send_error_info(peer->context->rdp);
        (void)sent;
        return FALSE;
    }
    if (fx->mode == SELECT_32)
        freerdp_settings_set_uint32(s, FreeRDP_ColorDepth, 32);
    return freerdp_settings_set_uint32(s, FreeRDP_DesktopWidth, SIDE) &&
           freerdp_settings_set_uint32(s, FreeRDP_DesktopHeight, SIDE);
}

static BOOL activate(freerdp_peer *peer)
{
    rdpContext *c = peer->context;
    fixture *fx = ((peer_context *)c)->fx;
    UINT32 depth = freerdp_settings_get_uint32(c->settings, FreeRDP_ColorDepth);
    BYTE pixels[TILE * TILE * 4];
    UINT32 bytes = (depth + 7) / 8;
    if (depth == 8) {
        /* xrdp primes the color table cache before the first indexed bitmap. */
        CACHE_COLOR_TABLE_ORDER table = { .cacheIndex = 0, .numberColors = 256 };
        if (!c->update->BeginPaint(c) ||
            !c->update->secondary->CacheColorTable(c, &table) ||
            !c->update->EndPaint(c))
            return FALSE;
    }
    for (size_t i = 0; i < TILE * TILE; i++) {
        BYTE *p = pixels + i * bytes;
        /* The peer API has no Palette sender; use the initial black entry.
         * This still sends/decodes one-byte indexed pixels over the wire. */
        if (depth == 8) p[0] = 0;
        else if (depth == 16) {
            UINT16 rgb = (24u << 11) | (32u << 5) | 8u;
            p[0] = rgb & 255; p[1] = rgb >> 8;
        } else {
            p[0] = 64; p[1] = 128; p[2] = 192;
            if (bytes == 4) p[3] = 255;
        }
    }
    BITMAP_DATA bitmap = {0};
    bitmap.destRight = bitmap.destBottom = TILE - 1;
    bitmap.width = bitmap.height = TILE;
    bitmap.bitsPerPixel = depth;
    bitmap.bitmapLength = TILE * TILE * bytes;
    bitmap.bitmapDataStream = pixels;
    BITMAP_UPDATE update = { .number = 1, .rectangles = &bitmap, .skipCompression = TRUE };
    atomic_store(&fx->bytes, (int)bitmap.bitmapLength);
    return c->update->BitmapUpdate(c, &update);
}

static BOOL post_connect(freerdp_peer *peer)
{
    (void)peer;
    return TRUE;
}

static BOOL accepted(freerdp_listener *listener, freerdp_peer *peer)
{
    fixture *fx = listener->info;
    peer->ContextSize = sizeof(peer_context);
    if (!freerdp_peer_context_new(peer)) { freerdp_peer_free(peer); return TRUE; }
    ((peer_context *)peer->context)->fx = fx;
    rdpSettings *s = peer->context->settings;
    bool changed = fx->mode == CHANGE_CERT && atomic_load(&fx->attempts) > 0;
    rdpPrivateKey *key = freerdp_key_new_from_pem(changed ? fx->next_key : fx->key);
    rdpCertificate *cert = freerdp_certificate_new_from_pem(changed ? fx->next_cert : fx->cert);
    if (!key || !cert) {
        freerdp_key_free(key); freerdp_certificate_free(cert);
        goto done;
    }
    if (!freerdp_settings_set_pointer_len(s, FreeRDP_RdpServerRsaKey, key, 1) ||
        !freerdp_settings_set_pointer_len(s, FreeRDP_RdpServerCertificate, cert, 1)) goto done;
    freerdp_settings_set_bool(s, FreeRDP_RdpSecurity, FALSE);
    freerdp_settings_set_bool(s, FreeRDP_TlsSecurity, TRUE);
    freerdp_settings_set_bool(s, FreeRDP_NlaSecurity, FALSE);
    freerdp_settings_set_bool(s, FreeRDP_ExtSecurity, FALSE);
    freerdp_settings_set_bool(s, FreeRDP_SupportGraphicsPipeline, TRUE);
    freerdp_settings_set_uint32(s, FreeRDP_ColorDepth, 32);
    peer->Capabilities = capabilities;
    peer->PostConnect = post_connect;
    peer->Activate = activate;
    if (peer->Initialize(peer)) {
        while (!atomic_load(&fx->stop)) {
            HANDLE handles[32];
            DWORD count = peer->GetEventHandles(peer, handles, 32);
            if (!count || count > 32 || WaitForMultipleObjects(count, handles, FALSE, 20) == WAIT_FAILED ||
                !peer->CheckFileDescriptor(peer)) break;
        }
        peer->Disconnect(peer);
    }
done:
    freerdp_peer_context_free(peer);
    freerdp_peer_free(peer);
    return TRUE;
}

static void *serve(void *arg)
{
    fixture *fx = arg;
    while (!atomic_load(&fx->stop)) {
        HANDLE handles[32];
        DWORD n = fx->listener->GetEventHandles(fx->listener, handles, 32);
        if (!n || n > 32 || WaitForMultipleObjects(n, handles, FALSE, 20) == WAIT_FAILED ||
            !fx->listener->CheckFileDescriptor(fx->listener)) break;
    }
    return NULL;
}

static int start(fixture *fx, server_mode mode, bool hold_32, const char *cert, const char *key)
{
    memset(fx, 0, sizeof *fx);
    atomic_init(&fx->stop, false); atomic_init(&fx->attempts, 0);
    atomic_init(&fx->gfx, 0); atomic_init(&fx->bytes, 0);
    for (size_t i = 0; i < 33; i++) atomic_init(&fx->depths[i], 0);
    fx->mode = mode; fx->hold_32 = hold_32; fx->cert = cert; fx->key = key;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in addr = { .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t len = sizeof addr;
    if (fd < 0 || bind(fd, (struct sockaddr *)&addr, len) ||
        getsockname(fd, (struct sockaddr *)&addr, &len) || listen(fd, 4)) {
        if (fd >= 0) close(fd);
        return -1;
    }
    fx->port = ntohs(addr.sin_port);
    fx->listener = freerdp_listener_new();
    if (!fx->listener) { close(fd); return -1; }
    fx->listener->info = fx; fx->listener->PeerAccepted = accepted;
    if (!fx->listener->OpenFromSocket(fx->listener, fd)) {
        close(fd); freerdp_listener_free(fx->listener); return -1;
    }
    if (mode == CHANGE_CERT && !certificate(&fx->next_cert, &fx->next_key)) {
        fx->listener->Close(fx->listener); freerdp_listener_free(fx->listener);
        free(fx->next_cert); free(fx->next_key); return -1;
    }
    if (pthread_create(&fx->thread, NULL, serve, fx)) {
        fx->listener->Close(fx->listener); freerdp_listener_free(fx->listener);
        free(fx->next_cert); free(fx->next_key); return -1;
    }
    return 0;
}

static void stop(fixture *fx)
{
    atomic_store(&fx->stop, true);
    pthread_join(fx->thread, NULL);
    fx->listener->Close(fx->listener);
    freerdp_listener_free(fx->listener);
    free(fx->next_cert); free(fx->next_key);
}

static void scenario(server_mode mode, int depth, bool reject_cert, bool cancel,
                     const char *cert, const char *key)
{
    fixture fx;
    int started = start(&fx, mode, cancel, cert, key);
    CHECK(started == 0);
    if (started != 0) return;
    hb_rd_opts opts = { .proto = HB_RD_RDP, .host = "127.0.0.1", .port = fx.port,
        .user = "fixture", .password = "fixture", .color_depth = depth,
        .quality = HB_RD_Q_BALANCED, .width = SIDE, .height = SIDE,
        .view_only = true, .connect_timeout_s = 3 };
    hb_rd *rd = hb_rd_new(&opts);
    CHECK(rd != NULL);
    if (!rd) { stop(&fx); return; }
    int connected = 0, actual = 0, error = 0, certs = 0, fallback = 0;
    bool frame = false, exited = false;
    double deadline = now() + 8;
    while (now() < deadline && !exited && !frame && !error) {
        struct pollfd fd = { .fd = hb_rd_event_fd(rd), .events = POLLIN };
        poll(&fd, 1, 50);
        hb_rd_event ev;
        while (hb_rd_next_event(rd, &ev)) {
            if (ev.type == HB_RD_EV_CERT) { certs++; hb_rd_cert_reply(rd, !reject_cert); }
            if (ev.type == HB_RD_EV_CONNECTED) connected++;
            if (ev.type == HB_RD_EV_COLOR_DEPTH) { actual = ev.code; CHECK_EQ_INT(ev.x, depth); }
            if (ev.type == HB_RD_EV_ERROR) {
                error = ev.code;
                fprintf(stderr, "RDP error: %s %s\n", ev.text ? ev.text : "", ev.text2 ? ev.text2 : "");
            }
            if (ev.type == HB_RD_EV_EXIT) exited = true;
            if (ev.type == HB_RD_EV_STAGE && ev.text && strstr(ev.text, "32-bit")) {
                fallback++;
                if (cancel) hb_rd_close(rd);
            }
            if (ev.type == HB_RD_EV_FRAME) {
                const uint8_t *pixels; int w, h, stride;
                if (hb_rd_fb_lock(rd, &pixels, &w, &h, &stride)) {
                    const uint8_t *p = pixels + (TILE / 2) * stride + (TILE / 2) * 4;
                    CHECK_EQ_INT(w, SIDE); CHECK_EQ_INT(h, SIDE); CHECK_EQ_INT(stride, SIDE * 4);
                    if (actual == 8) {
                        CHECK_EQ_INT(p[0], 0); CHECK_EQ_INT(p[1], 0); CHECK_EQ_INT(p[2], 0);
                    } else {
                        CHECK(abs(p[0] - 64) <= 8); CHECK(abs(p[1] - 128) <= 4); CHECK(abs(p[2] - 192) <= 8);
                    }
                    hb_rd_fb_unlock(rd); frame = true;
                }
            }
            hb_rd_event_clear(&ev);
        }
    }
    /* These peers send legacy bitmap updates, even when GFX is available.
     * Capability/probe success must never be counted as hardware decoding. */
    CHECK_EQ_INT(hb_rd_h264_frames(rd), 0);
    if (frame) CHECK(hb_rd_rdp_received(rd) > 0);
    CHECK(!hb_rd_h264_hardware(rd));
    hb_rd_free(rd);
    stop(&fx);
    bool success = !reject_cert && !cancel && mode != REJECT_ALL &&
        mode != LOGON_ERROR && mode != CHANGE_CERT;
    CHECK_EQ_INT(certs, 1);
    CHECK_EQ_INT(frame, success);
    CHECK_EQ_INT(connected, success ? 1 : 0);
    if (success) {
        CHECK_EQ_INT(error, 0);
        CHECK_EQ_INT(actual, mode == NATIVE ? depth : 32);
        CHECK_EQ_INT(atomic_load(&fx.bytes), TILE * TILE * ((actual + 7) / 8));
    }
    if (reject_cert) { CHECK_EQ_INT(error, HB_RD_ERR_CERT_REJECTED); CHECK_EQ_INT(atomic_load(&fx.attempts), 0); }
    else if (mode == CHANGE_CERT) {
        CHECK_EQ_INT(error, HB_RD_ERR_CERT_REJECTED);
        CHECK_EQ_INT(atomic_load(&fx.attempts), 1); CHECK_EQ_INT(fallback, 1);
    }
    else if (mode == LOGON_ERROR) { CHECK_EQ_INT(error, HB_RD_ERR_AUTH); CHECK_EQ_INT(atomic_load(&fx.attempts), 1); }
    else if (cancel) { CHECK_EQ_INT(fallback, 1); CHECK(atomic_load(&fx.attempts) <= 2); }
    else if (!cancel) {
        int expected = (mode == REQUIRE_32 && depth != 32) || mode == REJECT_ALL ? 2 : 1;
        CHECK_EQ_INT(atomic_load(&fx.attempts), expected);
        CHECK_EQ_INT(atomic_load(&fx.gfx), expected);
        CHECK_EQ_INT(atomic_load(&fx.depths[depth]), 1);
        if (expected == 2) { CHECK_EQ_INT(fallback, 1); CHECK_EQ_INT(atomic_load(&fx.depths[32]), 1); }
    }
    printf("  mode=%d requested=%d actual=%d attempts=%d frame=%d error=%d\n",
           mode, depth, actual, atomic_load(&fx.attempts), frame, error);
}

static void unattended_scenario(const char *cert,const char *key,int pin_mode)
{
    fixture fx;CHECK_EQ_INT(start(&fx,NATIVE,false,cert,key),0);
    if(!fx.listener)return;
    rdpCertificate *parsed=freerdp_certificate_new_from_pem(cert);size_t length=0;
    BYTE *der=freerdp_certificate_get_der(parsed,&length);char base64[64],pin[96];unsigned char hash[32];
    CHECK(parsed&&der&&length);if(!parsed||!der){freerdp_certificate_free(parsed);free(der);stop(&fx);return;}
    crypto_hash_sha256(hash,der,length);free(der);freerdp_certificate_free(parsed);
    sodium_bin2base64(base64,sizeof base64,hash,sizeof hash,sodium_base64_VARIANT_ORIGINAL_NO_PADDING);
    snprintf(pin,sizeof pin,"SHA256:%s",base64);if(pin_mode==2)pin[7]=pin[7]=='A'?'B':'A';
    hb_rd_opts opts={.proto=HB_RD_RDP,.host="127.0.0.1",.port=fx.port,.user="fixture",.password="fixture",
        .cert_fp=pin_mode?pin:NULL,.noninteractive=true,.view_only=true,.width=SIDE,.height=SIDE,.connect_timeout_s=3};
    hb_rd *rd=hb_rd_new(&opts);CHECK(rd!=NULL);if(!rd){stop(&fx);return;}
    int challenges=0,error=0,connected=0,frames=0;double deadline=now()+8;
    while(now()<deadline&&!error&&!frames){
        struct pollfd p={.fd=hb_rd_event_fd(rd),.events=POLLIN};poll(&p,1,50);
        hb_rd_event ev;while(hb_rd_next_event(rd,&ev)){
            if(ev.type==HB_RD_EV_CERT){challenges++;hb_rd_cert_reply(rd,false);}
            if(ev.type==HB_RD_EV_PROMPT){challenges++;hb_rd_prompt_reply(rd,NULL,NULL,NULL);}
            if(ev.type==HB_RD_EV_ERROR)error=ev.code;
            if(ev.type==HB_RD_EV_CONNECTED)connected++;
            if(ev.type==HB_RD_EV_FRAME)frames++;
            hb_rd_event_clear(&ev);
        }
    }
    CHECK_EQ_INT(challenges,0);CHECK_EQ_INT(connected,pin_mode==1?1:0);
    if(pin_mode==1){CHECK(frames>0);CHECK_EQ_INT(error,0);}
    else CHECK_EQ_INT(error,HB_RD_ERR_CERT_REJECTED);
    hb_rd_free(rd);stop(&fx);
}

/* Raw TCP accept but never answer RDP negotiation: connect_timeout_s must bound
 * the whole handshake, not just the TCP connect. */
static void handshake_timeout(void)
{
    int ls = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1;
    setsockopt(ls, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in sa = { .sin_family = AF_INET, .sin_port = 0,
                              .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    CHECK(ls >= 0 && bind(ls, (struct sockaddr *)&sa, sizeof sa) == 0 && listen(ls, 4) == 0);
    socklen_t sl = sizeof sa;
    getsockname(ls, (struct sockaddr *)&sa, &sl);
    int port = ntohs(sa.sin_port);
    hb_rd_opts opts = { .proto = HB_RD_RDP, .host = "127.0.0.1", .port = port,
        .user = "u", .password = "p", .view_only = true, .width = SIDE, .height = SIDE,
        .connect_timeout_s = 1 };
    double t0 = now();
    hb_rd *rd = hb_rd_new(&opts);
    CHECK(rd != NULL);
    int error = 0, exited = 0;
    if (rd) {
        double deadline = now() + 4;
        while (now() < deadline && !error && !exited) {
            struct pollfd p = { .fd = hb_rd_event_fd(rd), .events = POLLIN };
            poll(&p, 1, 20);
            hb_rd_event ev;
            while (hb_rd_next_event(rd, &ev)) {
                if (ev.type == HB_RD_EV_ERROR) error = ev.code;
                if (ev.type == HB_RD_EV_EXIT) exited = true;
                hb_rd_event_clear(&ev);
            }
        }
        double elapsed = now() - t0;
        printf("  handshake_timeout error=%d elapsed=%.2fs\n", error, elapsed);
        CHECK_EQ_INT(error, HB_RD_ERR_TIMEOUT);
        CHECK(elapsed < 3.0);
        hb_rd_free(rd);
    }
    close(ls);
}

int main(void)
{
    CHECK_EQ_INT(hb_core_init(), 0);
    CHECK(winpr_InitializeSSL(WINPR_SSL_INIT_DEFAULT));
    handshake_timeout();
    char *cert = NULL, *key = NULL;
    if (!certificate(&cert, &key)) { fprintf(stderr, "Cannot generate fixture certificate\n"); return 1; }
    for (int i = 0; i < 4; i++) {
        int depth = (int[]){8, 16, 24, 32}[i];
        scenario(NATIVE, depth, false, false, cert, key);
        scenario(REQUIRE_32, depth, false, false, cert, key);
    }
    scenario(SELECT_32, 16, false, false, cert, key);
    scenario(REJECT_ALL, 16, false, false, cert, key);
    scenario(REQUIRE_32, 16, true, false, cert, key);
    scenario(LOGON_ERROR, 16, false, false, cert, key);
    scenario(CHANGE_CERT, 16, false, false, cert, key);
    scenario(REQUIRE_32, 16, false, true, cert, key);
    unattended_scenario(cert,key,0);unattended_scenario(cert,key,1);unattended_scenario(cert,key,2);
    free(cert); free(key);
    printf("rd_rdp: %d checks, %d failures\n", hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
