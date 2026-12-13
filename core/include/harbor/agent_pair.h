#ifndef HB_AGENT_PAIR_H
#define HB_AGENT_PAIR_H
#include <stdint.h>
#include <stdbool.h>
#include <string.h>

enum {
    HB_PAIR_QUERY=1, HB_PAIR_OFFER, HB_PAIR_CONFIRM, HB_PAIR_WAIT,
    HB_PAIR_POLL, HB_PAIR_GRANTED, HB_PAIR_STOP
};

/* Byte fields only. IP and port use network order. */
typedef struct {
    uint8_t version, action, ip[4], port[2], nonce[16], mac[32], agent[32];
} hb_agent_pair;

static inline bool hb_pair_nonzero(const uint8_t *data,size_t length)
{
    for (size_t i=0;i<length;i++) if (data[i]) return true;
    return false;
}

static inline bool hb_pair_endpoint(const hb_agent_pair *p)
{
    return p->ip[0] && p->ip[0]!=127 && p->ip[0]<224 && (p->port[0] || p->port[1]) &&
           hb_pair_nonzero(p->mac,32) && hb_pair_nonzero(p->nonce,16);
}

static inline bool hb_pair_matches(const hb_agent_pair *a,const hb_agent_pair *b)
{
    return a->version==1 && b->version==1 &&
           !memcmp(a->ip,b->ip,4) && !memcmp(a->port,b->port,2) &&
           !memcmp(a->nonce,b->nonce,16) && !memcmp(a->mac,b->mac,32) &&
           !memcmp(a->agent,b->agent,32);
}
#endif
