#include "../cadence.hpp"
#include "../../../../core/include/harbor/frame_marker.h"
#include <cassert>
#include <vector>

int main() {
    using namespace probe;
    Cadence stats{120,ticks,2*ticks};
    stats.add(1,ticks-1);
    stats.add(2,ticks);
    stats.add(2,ticks+500);
    stats.add(1,ticks+600);
    stats.add(3,ticks);
    stats.add(3,ticks+125000);
    stats.add(5,ticks+250001);
    stats.add(6,2*ticks);
    assert(stats.samples==3 && stats.stale==2 && stats.duplicates==1);
    assert(stats.longIntervals==1 && stats.longRatio()==0.5);
    assert(stats.fps()>79 && stats.sustained()==3);
    for (int hz : {30,60,120,144}) {
        Cadence s{hz,0,60*ticks};
        for (int n=0;n<hz*60;++n) s.add(n+1,n*ticks/hz);
        assert(s.sustained()==hz && s.longRatio()==0);
    }
    constexpr size_t pitch = 768;
    std::vector<uint8_t> image(HB_MARKER_HEIGHT*pitch);
    uint32_t result = 0;
    for (uint32_t n : {1u,65536u,432000u}) {
        assert(hb_marker_write(image.data(),image.size(),pitch,n));
        assert(hb_marker_read(image.data(),image.size(),pitch,&result) && result==n);
    }
}
