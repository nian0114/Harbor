#ifndef HB_RD_PAIR_H
#define HB_RD_PAIR_H
#include "../include/harbor/agent_pair.h"

typedef struct {
    hb_agent_pair value;
    const void *owner;
} hb_pair_state;

static inline void hb_pair_clear(hb_pair_state *s,const void *owner)
{
    if (!owner || s->owner==owner) memset(s,0,sizeof(*s));
}

static inline bool hb_pair_approve(hb_pair_state *s,const hb_agent_pair *seen)
{
    if (!seen || seen->action!=HB_PAIR_WAIT || s->value.action!=HB_PAIR_WAIT ||
        !hb_pair_matches(&s->value,seen)) return false;
    s->value.action=HB_PAIR_GRANTED;
    return true;
}

static inline bool hb_pair_exchange(hb_pair_state *s,const void *owner,
                                    const hb_agent_pair *request,hb_agent_pair *reply)
{
    hb_agent_pair *p=&s->value;
    if (!owner || request->version!=1 || (s->owner && s->owner!=owner)) return false;
    if (request->action==HB_PAIR_QUERY) {
        if (s->owner || p->action!=HB_PAIR_OFFER || !hb_pair_endpoint(p) ||
            hb_pair_nonzero(request->ip,4) || hb_pair_nonzero(request->port,2) ||
            hb_pair_nonzero(request->nonce,16) || hb_pair_nonzero(request->mac,32) ||
            !hb_pair_nonzero(request->agent,32)) return false;
        memcpy(p->agent,request->agent,32);
        s->owner=owner;
    } else {
        if (s->owner!=owner || !hb_pair_matches(p,request)) return false;
        if (request->action==HB_PAIR_STOP) {
            *reply=*request;
            hb_pair_clear(s,owner);
            return true;
        }
        if (request->action==HB_PAIR_CONFIRM && p->action==HB_PAIR_OFFER)
            p->action=HB_PAIR_WAIT;
        else if (request->action!=HB_PAIR_POLL ||
                 (p->action!=HB_PAIR_WAIT && p->action!=HB_PAIR_GRANTED)) return false;
    }
    *reply=*p;
    return true;
}
#endif
