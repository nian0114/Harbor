#pragma once
#include "hav2.hpp"
#include <array>
#include <deque>
#include <optional>

namespace harbor {
class PictureQueue {
    struct Entry {
        std::vector<uint8_t> bytes;
        HAV2 after;
        uint64_t queuedAt;
    };
    std::deque<Entry> frames;
    HAV2 submitted,encoded;
    std::optional<uint64_t> waitingSince;
    uint64_t lastRequest=0;
    uint64_t captureDeadline=0;
    uint64_t dropped=0;
    uint64_t resizeDrops=0;

public:
    bool empty() const { return frames.empty(); }
    uint64_t discarded() const { return dropped; }
    uint64_t congestionDrops() const { return dropped-resizeDrops; }
    // The capture timer runs even when WGC has no new frame for a static window.
    void captureTick(uint64_t now) {
        if (!captureDeadline || now<captureDeadline) captureDeadline=now+1000;
    }
    bool expired(uint64_t now) const {
        if (captureDeadline && now>=captureDeadline) return true;
        if (waitingSince) return now-*waitingSince>=1000;
        return !frames.empty() && now-frames.front().queuedAt>=1000;
    }
    bool requestKey(uint64_t now) {
        if (!waitingSince || !frames.empty() || (lastRequest && now-lastRequest<250)) return false;
        lastRequest=now;
        return true;
    }

    bool push(const std::array<uint8_t,40>& header,std::span<const uint8_t> sample,
              uint16_t w,uint16_t h,uint64_t capture,uint64_t completion,uint64_t now) {
        auto next=encoded;
        auto data=next.picture(sample,w,h,capture,completion);
        if (data.empty() || expired(now)) return false;
        // A resize IDR invalidates the old geometry even within the latency budget.
        const bool resize=(data[6]&2)!=0;
        const bool supersede=(data[6]&1) && !frames.empty() && (resize || now-frames.front().queuedAt>=50);
        if (frames.size()>=3 || supersede) {
            if (!waitingSince) waitingSince=frames.front().queuedAt;
            size_t discard=frames.size();
            if (!(data[6]&1)) {
                for (size_t i=1;i<frames.size();++i) {
                    if (frames[i].bytes[header.size()+6]&1) discard=i;
                }
            }
            dropped+=discard;
            if (resize) resizeDrops+=discard;
            for (size_t i=0;i<discard;++i) frames.pop_front();
            if (!frames.empty()) {
                auto previous=submitted;
                for (auto& entry:frames) {
                    entry.after.rebase(previous,std::span(entry.bytes).subspan(header.size()));
                    previous=entry.after;
                }
                next.rebase(previous,data);
            }
        }
        if (waitingSince && frames.empty()) {
            // Only a self-contained IDR can replace the discarded dependency chain.
            if (!(data[6]&1)) {
                ++dropped;
                encoded=next;
                return true;
            }
            next=submitted;
            data=next.picture(sample,w,h,capture,completion);
            if (data.empty()) return false;
        }
        data.insert(data.begin(),header.begin(),header.end());
        frames.push_back({std::move(data),next,now});
        encoded=next;
        return true;
    }

    std::vector<uint8_t> pop() {
        auto front=std::move(frames.front());
        frames.pop_front();
        submitted=front.after;
        // The recovery IDR must leave the queue before another overflow
        // gets a fresh deadline. The transport cancels on failed submission.
        waitingSince.reset();
        lastRequest=0;
        return std::move(front.bytes);
    }
};
}
