#include "../hav2.hpp"
#include "../picture_queue.hpp"
#include <cassert>
#include <fstream>
#include <iterator>

int main(int argc,char** argv) {
    harbor::HAV2 pack;
    uint8_t key[]={0,0,1,0x67,1,0,0,1,0x68,2,0,0,1,0x65,3};
    uint8_t delta[]={0,0,0,1,0x41,1};
    assert(pack.picture(delta,640,480,0,1).empty());
    assert(pack.picture(key,640,480,2,1).empty());
    assert(pack.picture(std::span(key).last(5),640,480,0,1).empty());
    auto first=pack.picture(key,640,480,1,2);
    assert(first.size()==66 && first[6]==1 && first[16]==1 && first[51]==1);
    auto refresh=pack.picture(key,640,480,1,5);
    assert(refresh.at(6)==5 && refresh.at(16)==1);
    assert(pack.picture(delta,640,480,1,6).empty());
    assert(pack.picture(delta,320,240,2,3).empty());
    assert(pack.picture(delta,640,480,2,3).at(16)==2);
    auto next=pack.picture(key,320,240,4,5);
    assert(next.at(6)==3 && next.at(16)==3);
    harbor::PictureQueue queue;
    std::array<uint8_t,40> header{'H','A','W','1'};
    auto push=[&](std::span<const uint8_t> sample,uint64_t at,uint16_t width=640) {
        return queue.push(header,sample,width,480,at,at+1,at);
    };
    assert(push(key,10));
    assert(queue.pop().at(40+16)==1);
    assert(push(delta,20) && push(delta,30) && push(delta,40));
    assert(push(delta,50) && queue.empty() && queue.discarded()==4);
    assert(queue.congestionDrops()==4);
    assert(queue.requestKey(50) && !queue.requestKey(299) && queue.requestKey(300));
    assert(push(delta,301) && queue.empty());
    assert(push(key,320,320) && !queue.requestKey(321));
    auto resized=queue.pop();
    assert(resized.at(40+16)==2 && resized.at(40+6)==3 && queue.discarded()==5);
    assert(push(key,330) && push(delta,340) && push(delta,350));
    assert(push(key,360,320));
    auto immediate=queue.pop();
    assert(immediate.at(40+16)==3 && immediate.at(40+6)==1 && queue.empty());
    assert(push(key,380) && push(delta,390) && push(delta,400) && push(delta,410));
    assert(!queue.expired(1379) && queue.expired(1380) && !push(key,1380));
    // An IDR queued behind a blocked transport has not recovered the link.
    harbor::PictureQueue blocked;
    auto offer=[&](std::span<const uint8_t> sample,uint64_t at) {
        return blocked.push(header,sample,640,480,at,at+1,at);
    };
    assert(offer(key,10) && offer(delta,20) && offer(delta,30));
    assert(offer(delta,40) && blocked.requestKey(40));
    assert(offer(key,50) && !blocked.requestKey(60));
    assert(offer(delta,70) && offer(delta,80) && offer(delta,90));
    assert(!blocked.requestKey(100) && blocked.requestKey(290));
    assert(offer(key,300) && !blocked.requestKey(600));
    assert(!blocked.expired(1009) && blocked.expired(1010));
    assert(!offer(key,1010));
    // A sparse burst just before timeout cannot buy a second stall window.
    harbor::PictureQueue burst;
    assert(burst.push(header,key,640,480,10,11,0));
    for (uint64_t t=996;t<=998;++t) {
        assert(burst.push(header,delta,640,480,t,t+1,t));
    }
    assert(burst.empty() && burst.requestKey(998));
    assert(burst.push(header,key,640,480,999,1000,999));
    assert(!burst.expired(999) && burst.expired(1000));
    harbor::PictureQueue suffix;
    assert(suffix.push(header,key,640,480,1,2,1));
    suffix.pop();
    assert(suffix.push(header,delta,640,480,2,3,2));
    assert(suffix.push(header,key,320,240,3,4,3));
    assert(suffix.discarded()==1); // resize supersedes even a 1 ms old delta
    assert(suffix.push(header,delta,320,240,4,5,4));
    assert(suffix.push(header,delta,320,240,5,6,5));
    assert(suffix.discarded()==1 && !suffix.requestKey(6));
    for (unsigned seq=2;seq<=4;++seq) {
        auto frame=suffix.pop();
        assert(frame.at(46)==(seq==2?3:0) && frame.at(56)==seq && frame.at(64)==seq+1);
    }
    assert(suffix.empty());
    assert(suffix.push(header,delta,320,240,6,7,6));
    assert(suffix.pop().at(56)==5);
    assert(suffix.push(header,key,640,480,7,8,7));
    assert(suffix.push(header,key,640,480,8,9,8));
    assert(suffix.push(header,key,320,240,9,10,9));
    assert(suffix.discarded()==3);
    assert(suffix.push(header,delta,320,240,10,11,10));
    assert(suffix.discarded()==3 && !suffix.expired(1006) && suffix.expired(1007));
    assert(suffix.congestionDrops()==0);
    auto retained=suffix.pop();
    assert(retained.at(46)==1 && retained.at(56)==6 && retained.at(64)==9);
    assert(suffix.pop().at(56)==7 && suffix.empty());
    harbor::PictureQueue sparse;
    assert(!sparse.expired(10000));
    assert(sparse.push(header,key,640,480,10,11,10000));
    assert(sparse.push(header,delta,640,480,20,21,10500));
    assert(!sparse.expired(10999) && sparse.expired(11000));
    assert(!sparse.push(header,delta,640,480,30,31,11000));
    harbor::PictureQueue draining;
    assert(draining.push(header,key,640,480,10,11,10000));
    assert(draining.push(header,delta,640,480,20,21,10500));
    draining.pop();
    assert(!draining.expired(11000));
    assert(!draining.expired(11499) && draining.expired(11500));
    draining.pop();
    assert(!draining.expired(60000));
    harbor::PictureQueue aging;
    assert(aging.push(header,key,640,480,10,11,1000));
    aging.pop();
    assert(aging.push(header,delta,640,480,20,21,1010));
    assert(aging.push(header,key,640,480,30,31,1059));
    assert(aging.discarded()==0);
    assert(aging.push(header,key,320,240,40,41,1060));
    assert(aging.discarded()==2 && !aging.requestKey(1061));
    auto latest=aging.pop();
    assert(aging.empty() && latest.at(40+6)==3 && latest.at(40+16)==2);
    assert(aging.push(header,delta,320,240,50,51,1070));
    assert(aging.pop().at(40+16)==3);
    // Repeated replacement cannot extend the blocked transport's deadline.
    assert(aging.push(header,key,320,240,60,61,2000));
    assert(aging.push(header,key,320,240,70,71,2100));
    assert(aging.push(header,key,320,240,80,81,2900));
    assert(aging.congestionDrops()==2);
    assert(!aging.expired(2999) && aging.expired(3000));
    harbor::PictureQueue initial;
    assert(initial.push(header,key,640,480,1,2,0));
    assert(initial.push(header,key,320,240,2,3,1));
    assert(initial.discarded()==1);
    assert(initial.expired(1000));
    auto initialIDR=initial.pop();
    assert(initialIDR.at(40+6)==1 && initialIDR.at(40+16)==1 && initial.empty());
    // Pairing may sit idle before sharing. Once started, an empty queue
    // cannot distinguish a static window from a stalled capture thread.
    harbor::PictureQueue stationary;
    assert(!stationary.expired(120000));
    for (uint64_t now=120000;now<=180000;now+=16) {
        assert(!stationary.expired(now));
        stationary.captureTick(now);
    }
    assert(!stationary.expired(180999));
    assert(stationary.expired(181000));
    stationary.captureTick(181001);
    assert(stationary.expired(181001));
    if (argc==1) return 0;
    std::ifstream file(argv[1],std::ios::binary);
    std::vector<uint8_t> data(std::istreambuf_iterator<char>(file),{});
    assert(data.size()>64);
    harbor::HAV2 stream;
    harbor::PictureQueue congested;
    harbor::PictureQueue buffered;
    std::vector<uint8_t> recovered;
    std::ofstream output;
    if (argc==3) output.open(argv[2],std::ios::binary);
    unsigned source=0;
    for (size_t i=16;i<data.size();) {
        auto field=[&](size_t pos,size_t n) {
            uint64_t v=0;
            for (size_t j=0;j<n;j++) v|=uint64_t(data.at(i+pos+j))<<(8*j);
            return v;
        };
        size_t length=field(40,4);
        assert(data.size()-i>=48+length);
        auto picture=stream.picture(std::span(data).subspan(i+48,length),field(10,2),field(12,2),
                                    field(24,8),field(32,8));
        assert(picture.size()==48+length && std::equal(picture.begin(),picture.end(),data.begin()+i));
        ++source;
        if (source==1 || (source>=59 && source<=62)) {
            assert(buffered.push(header,std::span(data).subspan(i+48,length),field(10,2),field(12,2),
                                 field(24,8),field(32,8),source*8));
            if (source==1) buffered.pop();
        }
        if (source<=62) {
            assert(congested.push(header,std::span(data).subspan(i+48,length),field(10,2),field(12,2),
                                  field(24,8),field(32,8),source*8));
            if (source==1 || source>=61) {
                assert(!congested.empty());
                auto record=congested.pop();
                if (source==61) recovered=record;
                if (source==62) {
                    assert(buffered.discarded()==2 && !buffered.empty());
                    assert(buffered.pop()==recovered);
                    assert(!buffered.empty() && buffered.pop()==record && buffered.empty());
                }
                if (argc==3) {
                    output.write(reinterpret_cast<const char*>(record.data()+40),record.size()-40);
                    assert(output.good());
                }
            }
        }
        i+=48+length;
    }
    if (argc==3) assert(source>=62 && congested.discarded()==59);
}
