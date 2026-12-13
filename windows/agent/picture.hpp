#pragma once
#include <cstdint>
#include <span>

namespace harbor {
enum class Picture { disposable, reference, protectedUnit };

// Only ordinary non-reference slices with optional AUD/filler may be omitted.
// Never discard parameter sets, side information or unfamiliar NAL types.
inline Picture classify(std::span<const uint8_t> data) {
    bool slice = false, reference = false;
    size_t zeros = 0, begin = 0;
    for (size_t i=0; i<data.size(); ++i) {
        if (!data[i]) { ++zeros; continue; }
        if (data[i]==1 && zeros>=2) {
            if (begin && i-zeros<=begin+1) return Picture::protectedUnit;
            if (i+2>=data.size()) return Picture::protectedUnit;
            begin = i+1;
            auto header = data[begin];
            if (header&0x80) return Picture::protectedUnit;
            switch (header&31) {
            case 1:
                slice = true;
                reference |= (header&0x60)!=0;
                break;
            case 9:
            case 12:
                if (header&0x60) return Picture::protectedUnit;
                break;
            default: return Picture::protectedUnit;
            }
        } else if (!begin) return Picture::protectedUnit;
        zeros = 0;
    }
    if (!slice || data.size()-zeros<=begin+1) return Picture::protectedUnit;
    return reference ? Picture::reference : Picture::disposable;
}

enum class Delivery { send, skip, reset };
inline Delivery delivery(Picture kind, uint64_t queuedNS) {
    if (kind==Picture::disposable && queuedNS>=12500000) return Delivery::skip;
    if (kind==Picture::reference && queuedNS>=25000000) return Delivery::reset;
    return Delivery::send;
}

struct ExpiryPolicy {
    bool waitingForIDR = false;
    bool congested = false;

    Delivery decide(Picture kind, uint64_t queuedNS, bool idr, uint64_t replacementNS=0) {
        if (idr) waitingForIDR = false;
        if (waitingForIDR) return Delivery::send;
        if (queuedNS <= 8333333) congested = false;
        if (idr) return Delivery::send;
        auto action = delivery(kind,queuedNS);
        if (action == Delivery::reset) {
            // Don't replace a short backlog with a much larger recovery picture.
            if (queuedNS < replacementNS && queuedNS < 100000000) return Delivery::send;
            if (congested) return Delivery::send;
            waitingForIDR = congested = true;
        }
        return action;
    }
};
}
