#pragma once
#include "quic_client.hpp"
#include "preview_bounds.hpp"
#include <harbor/agent_pair.h>
#include <map>
#include <vector>
#include <array>
#include <algorithm>

namespace harbor {
class AgentLink : private QuicClient {
#ifdef _WIN32
    SOCKET fd=INVALID_SOCKET;
#else
    int fd=-1;
#endif
    sockaddr_in peer{},local{};
    ngtcp2_path path{};
    int64_t stream=-1;
    uint8_t nonce[16]{};
    size_t sent=0,received=0;
    bool mismatch=false;
    bool requested=false;
    unsigned feedback=0;
    std::array<uint8_t,16> capability{},heartbeatCapability{};
    EncodedSize size{},heartbeatSize{};
    size_t replies=0,acknowledged=0;
    std::array<std::array<uint8_t,16>,16> heartbeats{};
    static int ack(ngtcp2_conn*,int64_t id,uint64_t offset,uint64_t length,void* context,void*) {
        auto& link=*static_cast<AgentLink*>(context);
        if (id==link.stream) link.acknowledged=offset+length;
        return 0;
    }
    bool previousCapability=false;
    unsigned snapshotReplies=0;
    bool heartbeat(uint8_t type) {
        if (16*(replies+1)-acknowledged>=sizeof heartbeats) return false;
        auto& reply=heartbeats[replies++%heartbeats.size()];
        if (type==3) {
            if (snapshotReplies==1) {
                --snapshotReplies;
                reply={4,heartbeatCapability[1],heartbeatCapability[2],1,
                    uint8_t(heartbeatSize.width),uint8_t(heartbeatSize.width>>8),
                    uint8_t(heartbeatSize.height),uint8_t(heartbeatSize.height>>8)};
                return true;
            }
            reply=snapshotReplies ? heartbeatCapability : capability;
            if (snapshotReplies) --snapshotReplies;
            reply[0]=3;
            // A single query retains the original boolean assessment byte.
            if (!previousCapability) reply[3]&=1;
            previousCapability=true;
            return true;
        }
        previousCapability=false;
        // The following capability queries may arrive in later QUIC reads.
        heartbeatCapability=capability;
        heartbeatSize=size;
        snapshotReplies=3;
        reply.fill(0);
        reply[0]=2;
        reply[1]=heartbeatCapability[1];
        reply[2]=heartbeatCapability[2];
        auto time=stamp();
#ifdef _WIN32
        // Use the QPC epoch used by WGC SystemRelativeTime.
        LARGE_INTEGER qpc,hz;
        QueryPerformanceCounter(&qpc);
        QueryPerformanceFrequency(&hz);
        time=qpc.QuadPart/hz.QuadPart*1000000000ULL+
             qpc.QuadPart%hz.QuadPart*1000000000ULL/hz.QuadPart;
#endif
        for (unsigned i=0;i<8;i++) reply[8+i]=uint8_t(time>>(8*i));
        return true;
    }
    ngtcp2_tstamp deadline=0;
    struct InFlight {
        std::vector<uint8_t> bytes;
        ngtcp2_tstamp expires;
    };
    std::map<int64_t,InFlight> pictures;
    int64_t writing=-1;
    size_t offset=0,retained=0;

    static int closed(ngtcp2_conn*,uint32_t,int64_t id,uint64_t,void* context,void*) {
        auto& link=*static_cast<AgentLink*>(context);
        auto it=link.pictures.find(id);
        if (it==link.pictures.end() || id==link.writing) return NGTCP2_ERR_CALLBACK_FAILURE;
        link.retained-=it->second.bytes.size();
        link.pictures.erase(it);
        return 0;
    }

    static int receive(ngtcp2_conn*,uint32_t flags,int64_t id,uint64_t offset,
                       const uint8_t* bytes,size_t n,void* context,void*) {
        auto& link=*static_cast<AgentLink*>(context);
        if (id!=link.stream || offset!=link.received || flags&NGTCP2_STREAM_DATA_FLAG_FIN)
            return NGTCP2_ERR_CALLBACK_FAILURE;
        auto prefix=link.ready()?0:std::min(n,sizeof link.nonce-link.received);
        if (prefix && memcmp(bytes,link.nonce+link.received,prefix)) {
            link.mismatch=true;
            return NGTCP2_ERR_CALLBACK_FAILURE;
        }
        for (size_t i=prefix;i<n;i++) {
            if ((bytes[i]&0xfc)==0x10) { link.feedback|=bytes[i]; continue; }
            if ((bytes[i]==2 || bytes[i]==3) && link.heartbeat(bytes[i])) continue;
            if (bytes[i]!=1) return NGTCP2_ERR_CALLBACK_FAILURE;
            link.requested=true;
        }
        link.received+=n;
        ngtcp2_conn_extend_max_stream_offset(link.conn,id,n);
        ngtcp2_conn_extend_max_offset(link.conn,n);
        return 0;
    }
public:
#ifdef HARBOR_TEST_AGENT_LINK
    std::array<uint8_t,16> testHeartbeat(uint8_t type) {
        if (!heartbeat(type)) return {};
        return heartbeats[(replies-1)%heartbeats.size()];
    }
#endif
    ~AgentLink() {
        // Closing a UDP socket alone leaves the viewer waiting for a heartbeat.
        if (conn && ready()) {
            uint8_t packet[1350];
            ngtcp2_ccerr reason;
            ngtcp2_ccerr_default(&reason);
            auto count=ngtcp2_conn_write_connection_close(conn,nullptr,nullptr,packet,
                                                           sizeof packet,&reason,stamp());
            if (count>0) (void)send(fd,(const char*)packet,int(count),0);
        }
#ifdef _WIN32
        if (fd!=INVALID_SOCKET) closesocket(fd);
#else
        if (fd>=0) close(fd);
#endif
    }
    bool ready() const { return received>=sizeof nonce; }
    void setCapability(const std::array<uint8_t,16>& value, EncodedSize dimensions) {
        capability=value;
        size=dimensions;
    }
    bool takeKeyRequest() {
        bool result=requested;
        requested=false;
        return result;
    }
    bool nonceMismatch() const { return mismatch; }
    unsigned takeFeedback() {
        auto value=feedback;
        feedback=0;
        return value;
    }
    size_t retainedBytes() const { return retained; }
#ifdef HARBOR_TEST_AGENT_LINK
    bool stallPicture=false;
#endif
    bool pictureExpired(ngtcp2_tstamp now) const {
        // Unidirectional stream IDs increase in submission order.
        return !pictures.empty() && now>=pictures.begin()->second.expires;
    }
    bool writable() const {
        return ready() && writing<0 && pictures.size()<8 && retained<=8*1024*1024 &&
            ngtcp2_conn_get_streams_uni_left(conn)>0;
    }
    bool submit(std::vector<uint8_t>&& frame) {
        if (!writable() || frame.empty() || frame.size()>8*1024*1024+40) return false;
        int64_t id=-1;
        if (ngtcp2_conn_open_uni_stream(conn,&id,nullptr)) return false;
        retained+=frame.size();
        pictures.emplace(id,InFlight{std::move(frame),stamp()+NGTCP2_SECONDS});
        writing=id;
        offset=0;
        return true;
    }

    bool open(const hb_agent_pair& grant,X509* cert,EVP_PKEY* key) {
        uint8_t digest[32];
        unsigned len=0;
        if (grant.version!=1 || grant.action!=HB_PAIR_GRANTED || !hb_pair_endpoint(&grant) ||
            !X509_digest(cert,EVP_sha256(),digest,&len) || len!=32 || memcmp(grant.agent,digest,32))
            return false;
        memcpy(nonce,grant.nonce,sizeof nonce);
        fd=socket(AF_INET,SOCK_DGRAM,0);
        peer.sin_family=AF_INET;
#ifdef HARBOR_TEST_AGENT_LINK
        peer.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
#else
        memcpy(&peer.sin_addr,grant.ip,4);
#endif
        memcpy(&peer.sin_port,grant.port,2);
        socklen_t size=sizeof local;
        if (connect(fd,(sockaddr*)&peer,sizeof peer) || getsockname(fd,(sockaddr*)&local,&size)) return false;
        path={{(sockaddr*)&local,size},{(sockaddr*)&peer,sizeof peer},nullptr};
        if (!initialize(path,cert,key,grant.mac,"harbor-agent-v1",receive,this,closed,ack)) return false;
        deadline=stamp()+5*NGTCP2_SECONDS;
        ngtcp2_conn_set_keep_alive_timeout(conn,NGTCP2_SECONDS);
        return true;
    }

    bool pump() {
        auto now=stamp();
        if ((!ready() && now>=deadline) || pictureExpired(now)) return false;
        if (stream<0 && ngtcp2_conn_get_handshake_completed(conn)) {
            if (SSL_get_verify_result(tls)!=X509_V_OK || !SSL_get0_peer_certificate(tls) ||
                ngtcp2_conn_open_bidi_stream(conn,&stream,nullptr)) return false;
        }
        uint8_t packet[65536];
        ngtcp2_ssize used=-1;
        auto pending=stream>=0 && sent<16*(1+replies);
        auto bytes=sent<16 ? nonce : heartbeats[(sent/16-1)%heartbeats.size()].data();
        auto frame=!pending && writing>=0 ? &pictures.at(writing).bytes : nullptr;
#ifdef HARBOR_TEST_AGENT_LINK
        if (stallPicture && offset>0) frame=nullptr;
#endif
        auto count=ngtcp2_conn_write_stream(conn,nullptr,nullptr,packet,1350,&used,
            frame?NGTCP2_WRITE_STREAM_FLAG_FIN:NGTCP2_WRITE_STREAM_FLAG_NONE,
            frame?writing:(pending?stream:-1),frame?frame->data()+offset:bytes+sent%16,
            frame?frame->size()-offset:(pending?16-sent%16:0),stamp());
        if (count==NGTCP2_ERR_STREAM_DATA_BLOCKED)
            count=ngtcp2_conn_write_pkt(conn,nullptr,nullptr,packet,1350,stamp());
        if (count<0 || (count && send(fd,(const char*)packet,int(count),0)!=count)) return false;
        if (used>0 && frame) {
            offset+=size_t(used);
            if (offset==frame->size()) writing=-1;
        } else if (used>0) sent+=size_t(used);
        fd_set readable;
        FD_ZERO(&readable);
        FD_SET(fd,&readable);
        timeval wait{0,frame && count>0 ? 0 : 2000};
        int result=select(int(fd)+1,&readable,nullptr,nullptr,&wait);
        if (result<0) return false;
        if (result) {
            auto n=recv(fd,(char*)packet,sizeof packet,0);
            if (n<=0 || ngtcp2_conn_read_pkt(conn,&path,nullptr,packet,n,stamp())) return false;
            if (ready()) deadline=stamp()+5*NGTCP2_SECONDS;
        }
        return stamp()<deadline && !ngtcp2_conn_handle_expiry(conn,stamp());
    }
};
}
