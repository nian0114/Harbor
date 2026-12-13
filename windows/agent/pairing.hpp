#pragma once
#include <harbor/agent_pair.h>
#include <harbor/dvc.h>
#include <array>
#ifdef _WIN32
#include <windows.h>
#include <wtsapi32.h>
#endif

namespace harbor {
static_assert(sizeof(hb_agent_pair)==88);
using Fingerprint=std::array<uint8_t,32>;

#ifdef _WIN32
class WtsAgentChannel {
    HANDLE handle=nullptr;
public:
    WtsAgentChannel()=default;
    WtsAgentChannel(const WtsAgentChannel&)=delete;
    WtsAgentChannel& operator=(const WtsAgentChannel&)=delete;
    ~WtsAgentChannel() { close(); }
    void close() {
        if (handle) WTSVirtualChannelClose(handle);
        handle=nullptr;
    }
    bool open() {
        char name[]="HarborAgent";
        handle=WTSVirtualChannelOpenEx(WTS_CURRENT_SESSION,name,WTS_CHANNEL_OPTION_DYNAMIC);
        return handle!=nullptr;
    }
    bool exchange(uint8_t *packet,size_t n,uint8_t *reply,size_t expected) {
        ULONG count=0;
        if (!handle || !WTSVirtualChannelWrite(handle,reinterpret_cast<char*>(packet),
                static_cast<ULONG>(n),&count) || count!=n) return false;
        uint8_t pdu[1608];
        if (!WTSVirtualChannelRead(handle,1000,reinterpret_cast<char*>(pdu),sizeof pdu,&count)
            || count!=8+expected) return false;
        uint32_t length,flags;
        memcpy(&length,pdu,4);
        memcpy(&flags,pdu+4,4);
        // ACCEPT and PAIR each fit in a single WTS channel PDU.
        if (length!=expected || (flags&3)!=3) return false;
        memcpy(reply,pdu+8,expected);
        return true;
    }
};
#endif

template<class Channel>
class Pairing {
    Channel channel;
    hb_agent_pair current{};
    bool exchange(unsigned action,hb_agent_pair& result) {
        uint8_t packet[HB_DVC_HEADER+sizeof current],reply[sizeof packet],header[HB_DVC_HEADER];
        size_t length=action?sizeof current:0;
        if (!hb_dvc_header(packet,HB_DVC_AGENT,action?HB_DVC_PAIR:HB_DVC_HELLO,length) ||
            !hb_dvc_header(header,HB_DVC_AGENT,action?HB_DVC_PAIR:HB_DVC_ACCEPT,length)) return false;
        if (action) {
            auto request=current;
            request.action=static_cast<uint8_t>(action);
            memcpy(packet+HB_DVC_HEADER,&request,length);
        }
        if (!channel.exchange(packet,HB_DVC_HEADER+length,reply,HB_DVC_HEADER+length) ||
            memcmp(header,reply,HB_DVC_HEADER)) return false;
        if (action) memcpy(&result,reply+HB_DVC_HEADER,length);
        return !action || (result.version==1 && (action==HB_PAIR_QUERY || hb_pair_matches(&current,&result)));
    }
    bool clear() {
        current={};
        channel.close();
        return false;
    }
public:
    hb_agent_pair snapshot() const { return current; }
    bool begin(const Fingerprint& fingerprint) {
        clear();
        hb_agent_pair offer{};
        if (!hb_pair_nonzero(fingerprint.data(),32) || !channel.open() || !exchange(0,offer)) return clear();
        current.version=1;
        memcpy(current.agent,fingerprint.data(),32);
        if (!exchange(HB_PAIR_QUERY,offer) || offer.action!=HB_PAIR_OFFER ||
            !hb_pair_endpoint(&offer) || memcmp(current.agent,offer.agent,32)) return clear();
        current=offer;
        return true;
    }
    bool confirm(const hb_agent_pair& seen) {
        hb_agent_pair response{};
        if (current.action!=HB_PAIR_OFFER || seen.action!=HB_PAIR_OFFER ||
            !hb_pair_matches(&current,&seen) || !exchange(HB_PAIR_CONFIRM,response) ||
            response.action!=HB_PAIR_WAIT) return clear();
        current=response;
        return true;
    }
    bool poll() {
        hb_agent_pair response{};
        if ((current.action!=HB_PAIR_WAIT && current.action!=HB_PAIR_GRANTED) ||
            !exchange(HB_PAIR_POLL,response) || (response.action!=HB_PAIR_GRANTED &&
            !(response.action==HB_PAIR_WAIT && current.action==HB_PAIR_WAIT))) return clear();
        current=response;
        return true;
    }
    void stop() {
        hb_agent_pair response{};
        if (current.action) exchange(HB_PAIR_STOP,response);
        clear();
    }
};
}
