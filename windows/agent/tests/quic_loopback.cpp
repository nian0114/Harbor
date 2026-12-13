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
#include <fstream>
#include <vector>
#include "../picture.hpp"
#include <thread>

static ngtcp2_tstamp stamp() {
    using namespace std::chrono;
    return duration_cast<nanoseconds>(steady_clock::now().time_since_epoch()).count();
}

static void randomBytes(uint8_t* bytes, size_t length, const ngtcp2_rand_ctx*) {
    if (RAND_bytes(bytes,length)!=1) std::abort();
}

struct Client {
    ngtcp2_conn* conn = nullptr;
    ngtcp2_crypto_ossl_ctx* adapter = nullptr;
    SSL_CTX* ctx = nullptr;
    SSL* tls = nullptr;
    ngtcp2_crypto_conn_ref ref{};
    int64_t stream = -1;
    size_t received = 0;
    bool split = false;
    bool live = false;
    unsigned requests = 0, resets = 0, reports = 0, delayedReports = 0;
    bool ended = false;
    ngtcp2_tstamp resetAt = 0, requestAt = 0, keyAt = 0;
    std::vector<uint8_t> message{'p','i','n','g'};
    ~Client() {
        if (tls) SSL_set_app_data(tls,nullptr);
        if (conn) ngtcp2_conn_del(conn);
        SSL_free(tls);
        if (adapter) ngtcp2_crypto_ossl_ctx_del(adapter);
        SSL_CTX_free(ctx);
    }

    bool setup(ngtcp2_path& path, const char* pin, const char* protocol) {
        ctx = SSL_CTX_new(TLS_client_method());
        if (!ctx || !SSL_CTX_load_verify_locations(ctx,pin,nullptr) ||
            !SSL_CTX_use_certificate_file(ctx,"client.pem",SSL_FILETYPE_PEM) ||
            !SSL_CTX_use_PrivateKey_file(ctx,"client.key",SSL_FILETYPE_PEM)) return false;
        SSL_CTX_set_verify(ctx,SSL_VERIFY_PEER,nullptr);
        tls = SSL_new(ctx);
        auto length = strlen(protocol);
        if (!tls || length > 255 || !SSL_set1_host(tls,"localhost") ||
            !SSL_set_tlsext_host_name(tls,"localhost")) return false;
        uint8_t alpn[256]{};
        alpn[0] = uint8_t(length);
        memcpy(alpn+1,protocol,length);
        if (SSL_set_alpn_protos(tls,alpn,length+1) ||
            ngtcp2_crypto_ossl_configure_client_session(tls) ||
            ngtcp2_crypto_ossl_ctx_new(&adapter,tls)) return false;
        ref.user_data = this;
        ref.get_conn = [](ngtcp2_crypto_conn_ref* r){ return static_cast<Client*>(r->user_data)->conn; };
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
        cb.recv_stream_data = [](ngtcp2_conn*,uint32_t,int64_t id,uint64_t offset,const uint8_t* bytes,
                                 size_t size,void* context,void*) -> int {
            auto& client = *static_cast<Client*>(context);
            if (id != client.stream || offset != client.received+client.requests+client.reports)
                return NGTCP2_ERR_CALLBACK_FAILURE;
#ifndef _WIN32
            while (client.live && size && !client.received && (*bytes==1 || (*bytes&0xfc)==0x10)) {
                if (!client.ended && send(STDIN_FILENO,bytes,1,MSG_DONTWAIT)!=1) return NGTCP2_ERR_CALLBACK_FAILURE;
                if (*bytes==1) {
                    ++client.requests;
                    client.requestAt = stamp();
                } else {
                    ++client.reports;
                    if (*bytes & 1) ++client.delayedReports;
                }
                ++bytes;
                --size;
            }
#endif
            if (size > 4-client.received || (size && memcmp(bytes,"pong"+client.received,size)))
                return NGTCP2_ERR_CALLBACK_FAILURE;
            client.received += size;
            return 0;
        };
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
                                   &cb,&settings,&params,nullptr,this)) return false;
        ngtcp2_conn_set_tls_native_handle(conn,adapter);
        return true;
    }

    int run(int port, const char* pin, const char* protocol) {
        auto fd = socket(AF_INET,SOCK_DGRAM,0);
        sockaddr_in peer{},local{};
        peer.sin_family = AF_INET;
        peer.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        peer.sin_port = htons(port);
        socklen_t size = sizeof(local);
        if (connect(fd,(sockaddr*)&peer,sizeof(peer)) || getsockname(fd,(sockaddr*)&local,&size)) return 1;
        ngtcp2_path path{{(sockaddr*)&local,size},{(sockaddr*)&peer,sizeof(peer)},nullptr};
        if (!setup(path,pin,protocol)) return 2;
        const bool paced = split && std::getenv("HARBOR_TEST_QUIC_PACED");
        auto deadline = stamp()+(paced || live ? 70 : 4)*NGTCP2_SECONDS;
        ngtcp2_tstamp origin = 0, frame = 0;
        size_t sent = 0, end = live ? 0 : split ? 16 : message.size();
        int64_t picture = -1;
        size_t trailer = 0;
        const bool adaptive = live && std::getenv("HARBOR_VIDEO_ADAPT");
        const bool motion = adaptive && std::getenv("HARBOR_TEST_QUIC_MOTION");
        const bool expiry = adaptive && std::getenv("HARBOR_TEST_QUIC_EXPIRY");
        ngtcp2_tstamp baseline = UINT64_MAX;
        size_t skipEnd = 0;
        unsigned skipped = 0;
        harbor::ExpiryPolicy policy;
        bool resetPicture = false;
        uint64_t sizes[6]{};
        ngtcp2_tstamp available = 0;
        const bool stress = std::getenv("HARBOR_TEST_QUIC_LOSS") != nullptr;
        unsigned packets = 0, drops = 0, delayed = 0;
        uint8_t packet[65536];
        while (stamp()<deadline) {
#ifndef _WIN32
            // Test encoder on a local socket. Keep bytes stable while ngtcp2
            // can retransmit them, with a hard cap for this short run.
            if (live && !ended && message.size()<message.capacity()) {
                uint8_t buffer[65536];
                auto n = recv(STDIN_FILENO,buffer,std::min(sizeof(buffer),message.capacity()-message.size()),MSG_DONTWAIT);
                if (n>0) message.insert(message.end(),buffer,buffer+n);
                if (n==0) ended = true;
                if (!end && message.size()>=16) end = 16;
            }
#endif
            if (stream < 0 && ngtcp2_conn_get_handshake_completed(conn)) {
                if (SSL_get_verify_result(tls)!=X509_V_OK || !SSL_get0_peer_certificate(tls)) return 3;
                if (ngtcp2_conn_open_bidi_stream(conn,&stream,nullptr)) return 4;
            }
            ngtcp2_ssize used = 0;
            const auto now = stamp();
            const bool limited = adaptive && origin && now>=origin+2*NGTCP2_SECONDS &&
                                 now<origin+3*NGTCP2_SECONDS;
            if (split && end && sent==end && sent<message.size() &&
                (!limited || now>=available) &&
                (!live || message.size()-sent >= 48) &&
                (!paced || stamp() >= origin+frame*NGTCP2_SECONDS/120)) {
                if (message.size()-sent < 48 || memcmp(message.data()+sent,"HAV2",4)) return 18;
                uint32_t payload = 0;
                memcpy(&payload,message.data()+sent+40,sizeof(payload));
                if (!payload || payload>1024*1024-48) return 19;
                if (payload>message.size()-sent-48) {
                    if (!live) return 19;
                } else {
                    picture = -1;
                    int opened = ngtcp2_conn_open_uni_stream(conn,&picture,nullptr);
                    if (!opened) {
                        if (frame==0) origin = stamp();
                        ++frame;
                        if (resetAt && !keyAt && (message[sent+6]&1)) keyAt = stamp();
                        if (expiry) {
                            uint64_t encoded = 0;
                            memcpy(&encoded,message.data()+sent+32,sizeof(encoded));
                            if (encoded>now) return 25;
                            baseline = std::min(baseline,now-encoded);
                            if (frame>1) {
                                // Preserve the last available picture until a successor is queued.
                                bool successor = message.size()-sent-48-payload >= 48;
                                auto kind = message[sent+6] || !successor ? harbor::Picture::protectedUnit :
                                    harbor::classify({message.data()+sent+48,payload});
                                auto action = policy.decide(kind,now-encoded-baseline,message[sent+6]&1);
                                if (action==harbor::Delivery::skip) {
                                    skipEnd = sent+48+payload;
                                    message[sent+6]=8;
                                    memset(message.data()+sent+40,0,4);
                                    payload=0;
                                    ++skipped;
                                } else if (action==harbor::Delivery::reset) {
                                    resetPicture=true;
                                }
                            }
                        }
                        end += 48+payload;
                        if (limited) available = now+(48+payload)*NGTCP2_SECONDS/(motion ? 1450000 : 20000);
                        if (adaptive) {
                            uint64_t capture = 0;
                            memcpy(&capture,message.data()+sent+24,sizeof(capture));
                            if (capture/NGTCP2_SECONDS<6) sizes[capture/NGTCP2_SECONDS]+=48+payload;
                        }
                    }
                    else if (opened!=NGTCP2_ERR_STREAM_ID_BLOCKED) return 20;
                }
            }
            const bool finish = ended && sent==message.size() && trailer<sizeof(frame);
            const auto current = finish ? stream : sent==end ? -1 : picture>=0 ? picture : stream;
            bool expire = (resetPicture || (live && !adaptive && frame==241 && !resets))
                          && current==picture && current>=0;
            auto n = ngtcp2_conn_write_stream(conn,nullptr,nullptr,packet,1350,&used,
                !expire && current>=0 && current==picture ? NGTCP2_WRITE_STREAM_FLAG_FIN : 0,
                current,finish ? reinterpret_cast<uint8_t*>(&frame)+trailer : message.data()+sent,
                finish ? sizeof(frame)-trailer : current<0 ? 0 : expire ? 48 : end-sent,stamp());
            if (n<0) return 5;
            if (used>0) (finish ? trailer : sent)+=used;
            if (skipEnd && sent==end) {
                sent=end=skipEnd;
                skipEnd=0;
            }
            if (n && stress && stream >= 0) {
                if (++packets % 20 == 0) {
                    ++drops;
                    n = 0;
                } else if (packets % 7 == 0) {
                    ++delayed;
                    std::this_thread::sleep_for(std::chrono::milliseconds(3));
                }
            }
            if (n && send(fd,(const char*)packet,n,0)!=n) return 6;
            if (expire && used>0) {
                if (ngtcp2_conn_shutdown_stream_write(conn,0,picture,1)) return 22;
                ++resets;
                resetPicture=false;
                resetAt = stamp();
#ifdef __APPLE__
                printf("%.9f\n",clock_gettime_nsec_np(CLOCK_UPTIME_RAW)/1e9);
#endif
                sent = end;
            }
            fd_set readable;
            FD_ZERO(&readable);
            FD_SET(fd,&readable);
#ifndef _WIN32
            if (live && !ended) FD_SET(STDIN_FILENO,&readable);
#endif
            timeval timeout{0,2000};
            // Drain packets for the current access unit without waiting for
            // a peer ACK after every datagram. Still poll reads between sends.
            if (n>0 && sent<message.size() && (!limited || sent<end)) timeout.tv_usec=0;
            if (paced && sent==end && sent<message.size()) {
                auto due = origin+frame*NGTCP2_SECONDS/120;
                auto now = stamp();
                if (due>now) timeout.tv_usec = long((due-now+999)/1000);
            }
            int ready = select(int(fd)+1,&readable,nullptr,nullptr,&timeout);
            if (ready<0) return 7;
            if (ready && FD_ISSET(fd,&readable)) {
                auto count = recv(fd,(char*)packet,sizeof(packet),0);
                if (count<=0) return 8;
                int result = ngtcp2_conn_read_pkt(conn,&path,nullptr,packet,count,stamp());
                if (result) {
                    fprintf(stderr,"QUIC %s TLS verify %ld\n",ngtcp2_strerror(result),SSL_get_verify_result(tls));
                    return 9;
                }
                if (received==4) {
                    if (adaptive) {
                        for (auto bytes : sizes) printf("%.3f ",bytes*8e-6);
                        puts("Mbps");
                        printf("reports=%u delayed=%u frames=%llu skipped=%u resets=%u requests=%u\n",
                               reports,delayedReports,(unsigned long long)frame,skipped,resets,requests);
                        if (!frame || !ended || !reports || (expiry ? !(skipped+resets) : !delayedReports)) return 24;
                    } else if (live) {
                        printf("resets=%u requests=%u frames=%llu\n",resets,requests,(unsigned long long)frame);
                        if (resets!=1 || requests!=1 || frame!=720 || keyAt<requestAt) return 23;
                        printf("resetToRequestMS=%.3f resetToKeyMS=%.3f\n",
                               (requestAt-resetAt)/1e6,(keyAt-resetAt)/1e6);
                    }
                    if (stress) {
                        printf("packets=%u dropped=%u delayed=%u\n",packets,drops,delayed);
                        if (!drops || !delayed) return 21;
                    }
                    return sent == message.size() ? 0 : 15;
                }
            }
            if (ngtcp2_conn_handle_expiry(conn,stamp())) return 10;
        }
        fprintf(stderr,"timeout sent=%zu of %zu stream=%lld\n",sent,message.size(),(long long)picture);
        return 11;
    }
};

int main(int argc,char** argv) {
    if (argc<4 || argc>6) return 12;
#ifdef _WIN32
    WSADATA wsa{};
    if (WSAStartup(MAKEWORD(2,2),&wsa)) return 13;
#endif
    if (ngtcp2_crypto_ossl_init()) return 14;
    int result;
    {
        Client client;
        if (argc>=5) {
            client.split = argc==6 && !strcmp(argv[5],"split");
#ifndef _WIN32
            if (client.split && !strcmp(argv[4],"-")) {
                client.live = true;
                client.message.clear();
                client.message.reserve(16*1024*1024);
            } else
#endif
            {
            std::ifstream file(argv[4],std::ios::binary|std::ios::ate);
            if (!file || file.tellg()<64 || file.tellg()>16*1024*1024) return 16;
            client.message.resize(file.tellg());
            file.seekg(0);
            if (!file.read((char*)client.message.data(),client.message.size())) return 17;
            }
        }
        result = client.run(atoi(argv[1]),argv[2],argv[3]);
    }
    if (result) ERR_print_errors_fp(stderr);
    ngtcp2_crypto_ossl_free();
    return result;
}
