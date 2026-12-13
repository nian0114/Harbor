#include "../../cadence.hpp"
#include "../../../../core/include/harbor/frame_marker.h"
#include <cassert>
#include <vector>

int main() {
    using namespace probe;
    assert(!idleWindow(10*ticks-1) && idleWindow(10*ticks));
    assert(idleWindow(50*ticks-1) && !idleWindow(50*ticks));
    Cadence source{120,ticks,4*ticks};
    std::vector<uint32_t> bins(3);
    source.add(1,ticks-1,&bins);
    source.add(2,ticks,&bins);
    source.add(2,ticks+1,&bins);
    source.add(3,2*ticks,&bins);
    source.add(4,2*ticks-1,&bins);
    source.add(5,3*ticks-1,&bins);
    source.add(6,4*ticks,&bins);
    assert((bins==std::vector<uint32_t>{1,2,0}));
    assert(source.samples==3 && source.duplicates==1 && source.stale==1);
    Cadence bounds{60,ticks,2*ticks};
    bounds.add(60,ticks-1);
    bounds.add(61,ticks);
    bounds.add(61,ticks+1);
    bounds.add(60,ticks+2);
    bounds.add(120,2*ticks-1);
    bounds.add(121,2*ticks);
    assert(bounds.first==61 && bounds.last==120 && bounds.samples==2);
    assert(bounds.firstTime==ticks && bounds.lastTime==2*ticks-1);
    SharedOutputCounts counts;
    counts.record(true,120,100);
    counts.record(true,120,100);
    counts.record(false,60,200);
    counts.record(false,30,300);
    counts.record(true,120,400);
    assert(counts.hardware[0]==2 && counts.software[1]==1 && counts.software[2]==1);
    assert(counts.refreshes==1 && counts.hardware[1]==0 && counts.software[0]==0);
    for (bool test120 : {false,true}) {
        const auto requested=EncoderChoice::initial(test120);
        assert(requested.hardware && requested.tier==(test120 ? 120 : 60));
        auto choice=requested;
        for (int rate=requested.tier;rate>=30;rate/=2) {
            assert(choice.hardware && choice.tier==rate);
            choice=choice.unavailable(requested.tier);
        }
        for (int rate=requested.tier;rate>=30;rate/=2) {
            assert(!choice.hardware && choice.tier==rate);
            choice=choice.slower();
        }
        assert(choice.tier<30);
        choice=requested;
        for (int rate=requested.tier;rate>=30;rate/=2) {
            assert(choice.hardware && choice.tier==rate);
            choice=choice.slower();
        }
        assert(!choice.hardware && choice.tier==30);
        assert(choice.unavailable(30).tier<30);
    }
    assert(assess(60,2*ticks-1,0,0,false)==Trial::warming);
    assert(assess(60,2*ticks,0,0,false)==Trial::measuring);
    assert(assess(60,4*ticks,0,0,false)==Trial::insufficientSource);
    assert(assess(120,4*ticks,240,238,false)==Trial::slower);
    assert(assess(60,4*ticks,120,119,false)==Trial::sustained);
    assert(assess(60,4*ticks,80,80,true)==Trial::slower);
    assert(assess(30,4*ticks,60,58,false)==Trial::unavailable);
    TrialWindow window;
    OutputWatchdog output;
    output.awaitingFirst(true,0);
    assert(!output.expired(2*ticks)); // no capture to encode
    output.captured(1,0);
    output.awaitingFirst(false,1);
    assert(!output.expired(5*ticks)); // software trial
    output.awaitingFirst(true,5*ticks);
    output.awaitingFirst(true,5*ticks+1);
    assert(!output.expired(6*ticks-1) && output.expired(6*ticks));
    output.awaitingFirst(false,6*ticks);
    assert(!output.expired(10*ticks));
    output.awaitingFirst(true,10*ticks);
    output.captured(2,10*ticks);
    output.sent(2,10*ticks);
    assert(!output.expired(60*ticks)); // stationary
    output.captured(3,60*ticks);
    output.captured(4,60*ticks+10);
    output.awaitingFirst(false,60*ticks+11); // fallback cannot extend an active stream's deadline
    output.sent(2,60*ticks+20); // refresh cannot hide missing output
    assert(!output.expired(61*ticks-1) && output.expired(61*ticks));
    OutputWatchdog pipeline;
    pipeline.sent(1,0);
    pipeline.captured(2,1);
    pipeline.captured(3,2);
    pipeline.sent(2,ticks/2);
    assert(!pipeline.expired(ticks+1));
    pipeline.sent(3,ticks+2);
    assert(!pipeline.expired(60*ticks));
    pipeline.resizing(60*ticks);
    pipeline.resizing(60*ticks+ticks/2);
    pipeline.awaitingFirst(false,60*ticks+ticks/2);
    assert(!pipeline.expired(61*ticks-1) && pipeline.expired(61*ticks));
    OutputWatchdog resized;
    resized.resizing(0);
    resized.awaitingFirst(false,1);
    assert(!resized.expired(5*ticks)); // initial software measurement
    resized.captured(1,5*ticks);
    resized.sent(1,5*ticks);
    resized.captured(2,6*ticks);
    resized.resizing(6*ticks+ticks/2);
    assert(resized.expired(7*ticks)); // preserve the earlier output timeout
    OutputWatchdog resumed;
    resumed.sent(1,0);
    resumed.resizing(ticks);
    resumed.captured(2,ticks+1);
    resumed.sent(2,ticks+2);
    assert(!resumed.expired(300*ticks)); // static after resize
    TrialCPU cpu;
    cpu.sample(2*ticks,ticks);
    assert(cpu.percent<0);
    cpu.sample(600*ticks,ticks);
    assert(cpu.percent==0);
    cpu.sample(602*ticks,4*ticks);
    assert(cpu.percent==150);
    cpu.sample(0,0);
    assert(cpu.percent<0);
    cpu.sample(606*ticks,6*ticks);
    assert(cpu.percent<0);
    cpu.sample(608*ticks,7*ticks);
    assert(cpu.percent==50);
    cpu.sample(610*ticks,ticks);
    assert(cpu.percent<0);
    window.update(60,2*ticks,0,0,0);
    assert(window.result==Trial::measuring);
    window.update(60,600*ticks,1,1,0);
    assert(window.result==Trial::insufficientSource);
    window.update(60,602*ticks,121,121,0);
    assert(window.result==Trial::sustained && window.fps==60);
    window.update(60,604*ticks,241,201,0);
    assert(window.result==Trial::slower && window.fps==40);
    assert(window.measuredLowerTier(60)==30);
    for (unsigned frames : {120u,119u,118u,60u,59u,58u}) {
        TrialWindow live;
        live.update(120,4*ticks,240,frames,0);
        assert(live.measuredLowerTier(120)==(frames>=119?60:frames>=59?30:0));
    }
    TrialWindow idleWindow;
    idleWindow.update(120,4*ticks,120,120,0);
    assert(!idleWindow.measuredLowerTier(120));
    SampleClock clock;
    uint32_t sequence=1;
    int64_t end=0;
    for (int hz : {120,60,30}) {
        const int periods=120/hz;
        auto begin=end;
        for (int i=0;i<hz;++i) {
            assert(clock.at(sequence,120)==end);
            end=clock.at(sequence,120,periods);
            clock.accepted(periods);
            ++sequence;
        }
        assert(end-begin==ticks);
    }
    TrialWindow limited;
    limited.update(120,4*ticks,120,120,0);
    assert(limited.retryLowerSourceTier(120,true));
    assert(!limited.retryLowerSourceTier(120,false));
    limited.update(120,6*ticks,120,120,0);
    assert(!limited.retryLowerSourceTier(120,true));
    limited.update(120,8*ticks,178,178,0);
    assert(!limited.retryLowerSourceTier(120,true));
    limited.update(120,10*ticks,237,237,0);
    assert(limited.retryLowerSourceTier(120,true));
    TrialWindow lower;
    lower.update(60,4*ticks,60,60,0);
    assert(lower.retryLowerSourceTier(60,true));
    TrialWindow minimum;
    minimum.update(30,4*ticks,60,60,0);
    assert(minimum.result==Trial::sustained && !minimum.retryLowerSourceTier(30,true));
    uint8_t rows[]{1,2,0,3,4,0,5,6,0}, compact[6]{};
    assert(packNV12(compact,6,rows,3,2,2) && compact[4]==5 && compact[5]==6);
    assert(!packNV12(compact,6,rows,3,1,2));
    Pending pending;
    assert(pending.submit(100,1,10,false,false));
    assert(pending.submit(200,2,20,false,true));
    assert(pending.submit(300,3,20,true,true));
    bool share=false,refresh=false;
    assert(pending.take(200,nullptr,&refresh,&share)==2 && share && !refresh);
    assert(pending.take(100,nullptr,&refresh,&share)==1 && !share && !refresh);
    assert(pending.take(300,nullptr,&refresh,&share)==3 && share && refresh);
    // Output may lag a live software rate change. Attribute by submission.
    SharedOutputCounts changedRate;
    assert(pending.submit(400,4,40,false,true,120));
    assert(pending.submit(500,5,50,false,true,60));
    assert(pending.submit(600,6,60,false,true,30));
    assert(pending.submit(700,7,60,true,true,30));
    for (int pts : {500,600,400,700}) {
        int tier=0;
        int64_t stamp=0;
        assert(pending.take(pts,&stamp,&refresh,&share,&tier) && share);
        assert(tier==(pts==400?120:pts==500?60:30));
        changedRate.record(false,tier,stamp,refresh);
    }
    assert(changedRate.software[0]==1 && changedRate.software[1]==1 &&
           changedRate.software[2]==1 && changedRate.refreshes==1);
    IdleRefresh idle;
    IdleRefresh software;
    for (auto state : {Trial::warming,Trial::measuring,Trial::insufficientSource,Trial::slower,Trial::unavailable}) {
        assert(!software.activateSoftware(state,123,ticks));
        assert(!software.due(2*ticks));
    }
    assert(!software.activateSoftware(Trial::sustained,-1,ticks));
    assert(software.activateSoftware(Trial::sustained,123,4*ticks));
    assert(software.capture==123 && software.due(4*ticks));
    assert(software.due(4*ticks+1));
    software.sent();
    assert(!software.due(5*ticks));
    assert(software.activateSoftware(Trial::sustained,222,6*ticks));
    software.update(333,6*ticks+1);
    assert(!software.requested && !software.due(6*ticks+2) && software.capture==333);
    assert(!idle.due(ticks));
    idle.update(123,ticks);
    assert(!idle.due(ticks+ticks/2-1) && idle.due(ticks+ticks/2));
    idle.sent();
    assert(!idle.due(100*ticks));
    idle.requested=true;
    assert(idle.due(100*ticks));
    idle.update(456,101*ticks);
    assert(!idle.due(101*ticks) && idle.capture==456);
    CaptureCadence duplicate;
    assert(duplicate.accept(idle.capture,60));
    unsigned refreshed=0;
    for (int i=1;i<=120;i++) {
        auto stamp=456-i%2;
        auto when=101*ticks+i*ticks/60;
        if (i==80) idle.requested=true;
        assert(!duplicate.accept(stamp,60));
        if (idle.due(when)) {
            assert(idle.capture==456 && (i==30 || i==80 || i==81));
            if (i==80) continue; // MF has no input credit yet.
            idle.sent();
            ++refreshed;
        }
    }
    assert(refreshed==2 && !idle.requested);
    for (int tier : {30,60,120}) {
        CaptureCadence cadence;
        CaptureCadence trailing;
        assert(trailing.accept(ticks,tier));
        CaptureOffers offers;
        auto candidate=trailing;
        const auto deferred=ticks+ticks/(2*tier);
        assert(!offers.qualify(candidate,deferred,tier,0,true));
        assert(offers.count==0);
        for (int i=0;i<2*tier;++i) {
            const auto stamp=deferred+i*(ticks/tier);
            candidate=trailing;
            assert(offers.qualify(candidate,stamp,tier,trailing.next,true));
            // A second attempt after backpressure still counts as one input.
            candidate=trailing;
            assert(offers.qualify(candidate,stamp,tier,trailing.next+1,true));
            trailing=candidate;
        }
        TrialWindow trial;
        trial.update(tier,4*ticks,offers.count,2*tier,0);
        assert(trial.result==Trial::sustained && trial.sourceFps==tier);
        trailing={};
        assert(trailing.accept(ticks,tier));
        auto early=ticks+ticks/(2*tier);
        assert(!trailing.accept(early,tier));
        assert(!trailing.accept(early,tier,trailing.next-1));
        assert(trailing.accept(early,tier,trailing.next));
        assert(!trailing.accept(early,tier,trailing.next));
        assert(trailing.last==early);
        for (int i=0;i<60*tier;i++) {
            auto capture=ticks+i*ticks/tier+(i%2 ? -5000 : 5000);
            assert(cadence.accept(capture,tier));
            assert(!cadence.accept(capture,tier));
            assert(!cadence.accept(capture-1,tier));
            assert(!cadence.accept(capture+ticks/(2*tier),tier));
        }
        assert(cadence.accept(90*ticks,tier));
        assert(!cadence.accept(90*ticks+1,tier));
        assert(cadence.accept(90*ticks+ticks/tier,tier));
        Bitrate rate(tier);
        Bitrate fixed(tier);
        assert(!fixed.retainFixed(101));
        assert(!fixed.retainFixed(fixed.minimum-1));
        assert(fixed.mbps==tier/2);
        assert(fixed.retainFixed(fixed.ceiling()));
        assert(fixed.mbps==(tier==120 ? 100 : tier));
        if (tier<120) {
            Bitrate previous(tier*2);
            assert(!fixed.retainFixed(previous.refreshTarget(false,0)));
            assert(fixed.retainFixed(previous.mbps));
        }
        assert(rate.mbps==tier/2 && rate.target(0)==rate.mbps);
        assert(rate.refreshTarget(false,0)==(tier==120 ? 100 : tier));
        assert(rate.refreshTarget(false,0x10)==rate.refreshTarget(false,0));
        assert(rate.refreshTarget(true,0)==rate.mbps);
        for (unsigned cause : {0x11,0x12,0x14}) {
            assert(rate.refreshTarget(false,cause)==rate.mbps);
            auto before=rate.mbps;
            rate.mbps=rate.target(cause);
            assert(rate.refreshTarget(false,0)==rate.mbps);
            assert(rate.mbps<before || rate.mbps==rate.minimum);
        }
        for (int i=0;i<20;i++) rate.mbps=rate.target(0x13);
        assert(rate.mbps==tier/6);
        assert(rate.target(0x10)==rate.mbps && rate.target(0x10)==rate.mbps);
        assert(rate.target(0x10)==rate.mbps+2);
        for (int i=0;i<50;i++) rate.mbps=rate.target(0x10);
        assert(rate.mbps==tier/2);
    }
    for (int i=0;i<32;++i) assert(pending.submit(i*100,i+1));
    assert(!pending.submit(3200,33));
    assert(pending.take(17)==0 && pending.take(300)==4 && pending.take(300)==0);
    int64_t capture=-1;
    assert(pending.submit(3200,33,1099) && pending.take(3200,&capture)==33 && capture==1099);
    assert(pending.take(0,&capture)==1 && capture==0);
    std::vector<uint8_t> padded(2048*height*3/2,0), packed(width*height*3/2);
    padded[2048*height]=128;
    padded[2048*(height*3/2-1)+width-1]=42;
    assert(!packNV12(packed.data(),packed.size()-1,padded.data(),2048));
    assert(!packNV12(packed.data(),packed.size(),padded.data(),width-1));
    assert(packNV12(packed.data(),packed.size(),padded.data(),2048));
    assert(packed[width*height]==128 && packed.back()==42);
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
        int64_t deadline=0;
        for (int slot=1;slot<=3600*hz;++slot) {
            deadline=nextFrameDeadline(deadline,hz);
            assert(deadline*hz>=slot*ticks && (deadline-1)*hz<slot*ticks);
            assert(nextFrameDeadline(deadline-1,hz)==deadline);
            assert(nextFrameDeadline(deadline+ticks/(2*hz),hz)==nextFrameDeadline(deadline,hz));
        }
        assert(deadline==3600*ticks);
        Cadence s{hz,0,60*ticks};
        for (int n=0;n<hz*60;++n) s.add(n+1,n*ticks/hz);
        assert(s.sustained()==hz && s.longRatio()==0);
    }
    constexpr size_t pitch = 768;
    std::vector<uint8_t> image(HB_MARKER_HEIGHT*pitch);
    uint32_t result = 0;
    for (uint32_t n : {1u,65536u,432000u,UINT32_MAX}) {
        assert(hb_marker_write(image.data(),image.size(),pitch,n));
        assert(hb_marker_read(image.data(),image.size(),pitch,&result) && result==n);
    }
}
