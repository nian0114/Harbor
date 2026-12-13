#pragma once
#include <cstddef>
#include <cstdint>
#include <span>
#include <vector>

namespace harbor {
class HAV2 {
    uint64_t sequence=0;
    uint64_t lastCapture=0;
    uint16_t width=0,height=0;
    static void put(std::span<uint8_t> data,size_t offset,uint64_t value,size_t n) {
        for (size_t i=0;i<n;i++) data[offset+i]=uint8_t(value>>(8*i));
    }
public:
    // Repair a validated picture's transport header after dropping a queued prefix.
    void rebase(const HAV2& previous,std::span<uint8_t> data) {
        const bool resized=width!=previous.width || height!=previous.height;
        const bool refresh=previous.sequence && lastCapture==previous.lastCapture && !resized;
        sequence=previous.sequence+!refresh;
        data[6]=(data[6]&1)|(resized && previous.sequence?2:0)|(refresh?4:0);
        put(data,16,sequence,8);
    }
    std::vector<uint8_t> picture(std::span<const uint8_t> sample,uint16_t w,uint16_t h,
                                 uint64_t capture,uint64_t encoded) {
        constexpr size_t limit=8*1024*1024;
        if (sample.empty() || sample.size()>limit-48 || !w || !h || w>1920 || h>1080 ||
            ((w|h)&1) || encoded<capture || sequence==UINT64_MAX) return {};
        std::vector<uint8_t> data(48);
        data.reserve(48+sample.size());
        bool sps=false,pps=false,idr=false,delta=false;
        size_t zeros=0,begin=0;
        for (size_t i=0;i<sample.size();i++) {
            if (!sample[i]) { ++zeros; continue; }
            if (sample[i]==1 && zeros>=2) {
                if (begin) {
                    if (i-zeros<=begin+1) return {};
                    data.insert(data.end(),sample.begin()+begin,sample.begin()+i-zeros);
                }
                begin=i+1;
                if (begin+1>=sample.size() || sample[begin]&128) return {};
                switch (sample[begin]&31) {
                case 7: sps=true; break;
                case 8: pps=true; break;
                case 5:
                    if (!sps || !pps) return {};
                    idr=true; break;
                case 1: delta=true; break;
                case 6: case 9: case 12: break;
                default: return {};
                }
                data.insert(data.end(),{0,0,0,1});
            } else if (!begin) return {};
            zeros=0;
            if (data.size()>limit) return {};
        }
        bool resized=width!=w || height!=h;
        bool refresh=sequence && capture==lastCapture && !resized;
        if (refresh && !idr) return {};
        if (!begin || sample.size()-zeros<=begin+1 || idr==delta || (resized && !idr)) return {};
        data.insert(data.end(),sample.begin()+begin,sample.end());
        if (data.size()>limit) return {};
        data[0]='H'; data[1]='A'; data[2]='V'; data[3]='2';
        data[4]=48;
        data[6]=(idr?1:0)|(resized && sequence?2:0)|(refresh?4:0);
        data[8]=1; data[9]=2;
        put(data,10,width=w,2);
        put(data,12,height=h,2);
        if (!refresh) ++sequence;
        lastCapture=capture;
        put(data,16,sequence,8);
        put(data,24,capture,8);
        put(data,32,encoded,8);
        put(data,40,data.size()-48,4);
        return data;
    }
};
}
