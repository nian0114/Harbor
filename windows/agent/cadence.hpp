#pragma once

#include <cstdint>
#include <cstring>

namespace probe {
constexpr int width = 1920, height = 1080;
// Keep the marker clear of any system border or rounded corners.
constexpr unsigned markerX = 64, markerY = 64;
constexpr int64_t ticks = 10000000; // WinRT TimeSpan units, 100 ns

inline bool packNV12(uint8_t* dest, size_t capacity, const uint8_t* source, size_t pitch) {
    if (!dest || !source || pitch < width || capacity < width*height*3/2) return false;
    for (int row = 0; row < height*3/2; ++row)
        std::memcpy(dest+row*width,source+row*pitch,width);
    return true;
}

// Match an output timestamp only once, and only to a submitted picture.
struct Pending {
    struct Picture { int64_t pts; uint32_t serial; };
    Picture frames[32]{};
    bool submit(int64_t pts, uint32_t serial) {
        for (auto& frame : frames) {
            if (!frame.serial) {
                frame = {pts,serial};
                return true;
            }
        }
        return false;
    }
    uint32_t take(int64_t pts) {
        for (auto& frame : frames) {
            if (frame.serial && frame.pts == pts) {
                auto id = frame.serial;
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

    void add(uint32_t id, int64_t time) {
        if (time < start || time >= end || !id) return;
        if (id == last) {
            ++duplicates;
            return;
        }
        if (id < last || (samples && time <= lastTime)) {
            ++stale;
            return;
        }
        if (!samples) firstTime = time;
        else if ((time-lastTime)*2*target > 3*ticks) ++longIntervals;
        ++samples;
        lastTime = time;
        last = id;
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
