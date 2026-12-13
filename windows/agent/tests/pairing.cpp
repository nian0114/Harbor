#include "../pairing.hpp"
#include "rd_pair.h"
#include <cassert>

struct Fixture {
    static inline hb_pair_state state{};
    static inline bool corrupt=false;
    bool open() {
        state.value={};
        auto& p=state.value;
        p.version=1;
        p.action=HB_PAIR_OFFER;
        p.ip[0]=10;
        p.port[1]=1;
        p.mac[0]=3;
        p.nonce[0]=9;
        return true;
    }
    void close() { hb_pair_clear(&state,this); }
    bool exchange(uint8_t *packet,size_t n,uint8_t *reply,size_t expected) {
        uint8_t header[12];
        assert(n==expected && (n==12 || n==100));
        assert(hb_dvc_header(header,2,n==12?HB_DVC_HELLO:HB_DVC_PAIR,n-12));
        assert(!memcmp(packet,header,12));
        if (n==12) return hb_dvc_header(reply,2,HB_DVC_ACCEPT,0);
        hb_agent_pair request,response;
        memcpy(&request,packet+12,sizeof request);
        if (!hb_pair_exchange(&state,this,&request,&response)) return false;
        if (corrupt) response.mac[1]++;
        memcpy(reply,header,12);
        memcpy(reply+12,&response,sizeof response);
        return true;
    }
};

int main() {
    harbor::Pairing<Fixture> client;
    auto& server=Fixture::state;
    assert(!client.begin({}));
    assert(client.begin({1}));
    assert(!client.poll());
    assert(client.begin({1}));
    auto changed=client.snapshot();
    changed.nonce[2]++;
    assert(!client.confirm(changed));
    for (int i=0;i<3;i++) {
        assert(client.begin({1}));
        assert(client.confirm(client.snapshot()));
        assert(client.poll() && client.snapshot().action==HB_PAIR_WAIT);
        auto seen=server.value;
        assert(hb_pair_approve(&server,&seen));
        assert(client.poll() && client.snapshot().action==HB_PAIR_GRANTED);
        if (i==0) client.stop();
        if (i==1) {
            hb_pair_clear(&server,nullptr);
            assert(!client.poll());
        }
        if (i==2) {
            Fixture::corrupt=true;
            assert(!client.poll());
        }
        assert(!client.snapshot().action && !server.owner);
    }
}
