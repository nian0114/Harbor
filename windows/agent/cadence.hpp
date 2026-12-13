#pragma once

#include <cstdint>
#include <cstring>
#include <vector>

namespace probe {
struct SharedOutputCounts {
    uint64_t hardware[3]{},software[3]{},refreshes=0,lastCapture=0;
    void record(bool hw,int tier,uint64_t capture,bool refresh=false) {
        if (refresh || (capture && capture==lastCapture)) {
            ++refreshes;
            return;
        }
        lastCapture=capture;
        ++(hw?hardware:software)[tier==120?0:tier==60?1:2];
    }
};

struct EncoderChoice {
    bool hardware=true;
    int tier=60;
    static EncoderChoice initial(bool test120) { return {true,test120 ? 120 : 60}; }

    // Try hardware at lower rates before concluding it is unavailable.
    EncoderChoice unavailable(int ceiling) const {
        if (hardware && tier==30) return {false,ceiling};
        return {hardware,tier/2};
    }
    EncoderChoice slower() const {
        if (hardware && tier==30) return {false,30};
        return {hardware,tier/2};
    }
};

constexpr int width = 1920, height = 1080;
// Keep the marker clear of any system border or rounded corners.
constexpr unsigned markerX = 64, markerY = 64;
constexpr int64_t ticks = 10000000; // WinRT TimeSpan units, 100 ns

constexpr bool idleWindow(int64_t elapsed) {
    return elapsed>=10*ticks && elapsed<50*ticks;
}

// Round up so a wake exactly on the deadline belongs to the new frame slot.
constexpr int64_t nextFrameDeadline(int64_t elapsed, int hz) {
    const int64_t slot = elapsed*hz/ticks + 1;
    return (slot*ticks + hz-1)/hz;
}

struct OutputWatchdog {
    int64_t newest=-1, delivered=-1, deadline=0;
    void resizing(int64_t when) {
        // The old encoder is gone. Its outstanding frames cannot complete.
        newest=delivered;
        if (delivered>=0 && !deadline) deadline=when+ticks;
    }
    void awaitingFirst(bool ready,int64_t when) {
        if (delivered>=0) return;
        if (!ready) deadline=0;
        else if (newest>=0 && !deadline) deadline=when+ticks;
    }
    void captured(int64_t stamp,int64_t when) {
        if (stamp<=newest) return;
        newest=stamp;
        if (delivered>=0 && newest>delivered && !deadline) deadline=when+ticks;
    }
    void sent(int64_t stamp,int64_t when) {
        if (stamp<=delivered) return;
        delivered=stamp;
        deadline=newest>delivered ? when+ticks : 0;
    }
    bool expired(int64_t when) const { return deadline && when>=deadline; }
};

inline bool packNV12(uint8_t* dest, size_t capacity, const uint8_t* source, size_t pitch,
                     unsigned w=width, unsigned h=height) {
    if (!dest || !source || !w || !h || ((w|h)&1) || w>width || h>height ||
        pitch < w || capacity < w*h*3/2 || pitch>SIZE_MAX/(h*3/2)) return false;
    for (unsigned row = 0; row < h*3/2; ++row)
        std::memcpy(dest+row*w,source+row*pitch,w);
    return true;
}

enum class Trial { warming, measuring, insufficientSource, sustained, slower, unavailable };

struct CaptureCadence {
    int64_t last=-1,next=0;
    bool accept(int64_t capture,int hz,int64_t retryAt=0) {
        if (capture<=last || hz<=0) return false;
        const auto period=ticks/hz;
        if (capture<next-period/4 && retryAt<next) return false;
        // Keep the target phase under jitter, but never catch up after a pause.
        next=(last<0 || capture-next>=period ? capture : next)+period;
        last=capture;
        return true;
    }
};

struct CaptureOffers {
    int64_t last=-1;
    unsigned count=0;
    // A deferred picture may first qualify on retry, then wait for MF credits.
    bool qualify(CaptureCadence& candidate,int64_t capture,int hz,int64_t retryAt,bool measuring) {
        if (!candidate.accept(capture,hz,retryAt)) return false;
        if (capture>last) {
            last=capture;
            if (measuring) ++count;
        }
        return true;
    }
};

struct IdleRefresh {
    int64_t capture=-1,submitted=0;
    bool refreshed=false,requested=false;
    void update(int64_t source,int64_t when) {
        capture=source;
        submitted=when;
        refreshed=requested=false;
    }
    bool activateSoftware(Trial result,int64_t lastAccepted,int64_t when) {
        if (result!=Trial::sustained || lastAccepted<0) return false;
        update(lastAccepted,when);
        requested=true;
        return true;
    }
    bool due(int64_t when) const {
        return capture>=0 && (requested || (!refreshed && when-submitted>=ticks/2));
    }
    void sent() { refreshed=true; requested=false; }
};

struct Bitrate {
    int minimum,maximum,mbps;
    unsigned quiet=0;
    explicit Bitrate(int hz):minimum(hz/6),maximum(hz/2),mbps(maximum) {}
    int ceiling() const { return maximum>50 ? 100 : maximum*2; }
    bool retainFixed(int accepted) {
        if (accepted<minimum || accepted>ceiling()) return false;
        mbps=accepted;
        return true;
    }
    int refreshTarget(bool requested,unsigned pendingPressure) const {
        if (requested || (pendingPressure&7) || mbps!=maximum) return mbps;
        return ceiling();
    }
    int target(unsigned signal) {
        if (signal&7) {
            quiet=0;
            int next=mbps*3/4;
            return next<minimum?minimum:next;
        }
        if (signal==0x10 && ++quiet>=3) return mbps+2>maximum?maximum:mbps+2;
        return mbps;
    }
};

inline Trial assess(int target,int64_t elapsed,unsigned inputs,unsigned outputs,bool overloaded) {
    if (elapsed<2*ticks) return Trial::warming;
    if (elapsed<4*ticks) return Trial::measuring;
    auto enough=[&](unsigned count) {
        return double(count)*ticks/(elapsed-2*ticks)>=target-0.5;
    };
    if (!enough(inputs) && !overloaded) return Trial::insufficientSource;
    if (enough(outputs)) return Trial::sustained;
    return target>30 ? Trial::slower : Trial::unavailable;
}

struct TrialCPU {
    int64_t lastTime=0;
    uint64_t lastUsed=0;
    double percent=-1;

    void sample(int64_t time,uint64_t used) {
        percent=lastTime>0 && time>lastTime && used>=lastUsed
            ? 100.0*(used-lastUsed)/(time-lastTime) : -1;
        lastTime=time;
        lastUsed=used;
    }
};

// Compare completed measurement windows so idle time cannot mask later motion.
struct TrialWindow {
    int64_t start=0, busy=0;
    unsigned inputs=0, outputs=0;
    Trial result=Trial::warming;
    double fps=0;
    double sourceFps=0;
    int measuredLowerTier(int tier) const {
        if (result!=Trial::slower) return 0;
        for (int lower=tier/2;lower>=30;lower/=2) {
            if (fps>=lower-0.5 && sourceFps>=lower-0.5) return lower;
        }
        return 0;
    }
    bool retryLowerSourceTier(int tier,bool awaitingSoftware) const {
        return awaitingSoftware && tier>30 && result==Trial::insufficientSource && sourceFps>=29.5;
    }
    void update(int tier,int64_t elapsed,unsigned offered,unsigned encoded,int64_t work) {
        if (elapsed<2*ticks) return;
        if (!start) {
            start=2*ticks;
            result=Trial::measuring;
        }
        auto duration=elapsed-start;
        if (duration<2*ticks) return;
        result=assess(tier,duration+2*ticks,offered-inputs,encoded-outputs,
                      (work-busy)*10>duration*9);
        fps=(encoded-outputs)*double(ticks)/duration;
        sourceFps=(offered-inputs)*double(ticks)/duration;
        start=elapsed;
        busy=work;
        inputs=offered;
        outputs=encoded;
    }
};

// Keep the original MF time base across live cadence changes.
struct SampleClock {
    int64_t extraPeriods=0;
    int64_t at(uint32_t serial,int rate,int offset=0) const {
        return (int64_t(serial)-1+extraPeriods+offset)*ticks/rate;
    }
    void accepted(int periods) { extraPeriods+=periods-1; }
};

// Match an output timestamp only once, and only to a submitted picture.
struct Pending {
    struct Picture { int64_t pts; uint32_t serial; int64_t capture; bool refresh,share; int tier; };
    Picture frames[32]{};
    bool submit(int64_t pts, uint32_t serial,int64_t capture=0,bool refresh=false,bool share=false,int tier=0) {
        for (auto& frame : frames) {
            if (!frame.serial) {
                frame = {pts,serial,capture,refresh,share,tier};
                return true;
            }
        }
        return false;
    }
    uint32_t take(int64_t pts,int64_t* capture=nullptr,bool* refresh=nullptr,bool* share=nullptr,int* tier=nullptr) {
        for (auto& frame : frames) {
            if (frame.serial && frame.pts == pts) {
                auto id = frame.serial;
                if (capture) *capture=frame.capture;
                if (refresh) *refresh=frame.refresh;
                if (share) *share=frame.share;
                if (tier) *tier=frame.tier;
                frame = {};
                return id;
            }
        }
        return 0;
    }
};

struct Cadence {
    int target;
    int64_t start, end;
    uint32_t last = 0, samples = 0, duplicates = 0, stale = 0, longIntervals = 0;
    int64_t firstTime = 0, lastTime = 0;
    uint32_t first = 0;

    void add(uint32_t id, int64_t time, std::vector<uint32_t>* perSecond=nullptr) {
        if (time < start || time >= end || !id) return;
        if (id == last) {
            ++duplicates;
            return;
        }
        if (id < last || (samples && time <= lastTime)) {
            ++stale;
            return;
        }
        if (!samples) { firstTime = time; first = id; }
        else if ((time-lastTime)*2*target > 3*ticks) ++longIntervals;
        ++samples;
        lastTime = time;
        last = id;
        if (perSecond) ++perSecond->at((time-start)/ticks);
    }

    double fps() const {
        return samples < 2 ? 0 : double(samples-1)*ticks/(lastTime-firstTime);
    }
    // Also report the entire window: a short burst followed by a stall
    // must not qualify the session for a high frame rate.
    double sustained() const {
        return double(samples)*ticks/(end-start);
    }
    double longRatio() const {
        return samples < 2 ? 0 : double(longIntervals)/(samples-1);
    }
};
}
