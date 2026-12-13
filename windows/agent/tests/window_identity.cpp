#include "../window_identity.hpp"
#include "../preview_bounds.hpp"
#include "../tone_map.hpp"
#include "../probe/color_reference.hpp"
#include <cassert>
#include <cstdio>
#include <string_view>
int main(int argc,char** argv) {
    if (argc==2 && std::string_view(argv[1])=="--shader") {
        std::puts(harbor::toneShader);
        return 0;
    }
    assert(harbor::sdrScale(0)==1 && harbor::sdrScale(0.75f)==1);
    assert(harbor::sdrScale(1)==0.875f);
    using namespace probe;
    assert((studio709({0,0,0})==Channels{16,128,128}));
    assert((studio709({255,255,255})==Channels{235,128,128}));
    assert((studio709({255,0,0})==Channels{63,102,240}));
    assert((studio709({0,255,0})==Channels{173,42,26}));
    assert((studio709({0,0,255})==Channels{32,240,118}));
    assert(channelError({16,126,130},{16,128,128})==2);
    assert(channelError({16,128,131},{16,128,128})==3);
    for (const auto& p:patches) {
        float scale=harbor::sdrScale(std::max(p.linear[0],std::max(p.linear[1],p.linear[2])));
        for (int i=0;i<3;++i) {
            const double x=p.linear[i]*scale;
            assert(std::lround(255*(x<=.0031308 ? 12.92*x : 1.055*std::pow(x,1/2.4)-.055))==p.rgb[i]);
        }
    }
    float previous=0;
    for (int i=1;i<=1600;++i) {
        float peak=i/16.f;
        float mapped=peak*harbor::sdrScale(peak);
        assert(mapped>=previous && mapped<=1);
        previous=mapped;
    }
    using harbor::EncodedSize;
    using harbor::encodedSize;
    static_assert(encodedSize(1,1)==EncodedSize{});
    static_assert(encodedSize(3840,2160)==EncodedSize{1920,1080});
    static_assert(encodedSize(1080,1920)==EncodedSize{606,1080});
    static_assert(encodedSize(801,601)==EncodedSize{800,600});
    using harbor::PreviewBounds;
    using harbor::previewBounds;
    static_assert(previewBounds(1920,1080)==PreviewBounds{12,197,640,360});
    static_assert(previewBounds(720,1280)==PreviewBounds{230,197,203,360});
    static_assert(previewBounds(2400,900)==PreviewBounds{12,257,640,240});
    static_assert(previewBounds(1024,1024)==PreviewBounds{152,197,360,360});
    static_assert(previewBounds(1,8192).width==1);
    static_assert(previewBounds(8192,1).height==1);
    harbor::WindowConsent consent;
    harbor::WindowIdentity w{1,2,3,4,5};
    auto header=w.header(0x0102030405060708ULL);
    assert(header[0]=='H' && header[3]=='1' && header[4]==2 && header[8]==1 &&
           header[16]==3 && header[20]==4 && header[24]==5 && header[32]==8 && header[39]==1);
    assert(!consent.confirm(w,w,1));
    assert(!consent.confirm({}, {},0));
    auto generation = consent.confirm(w,w,2);
    assert(consent.valid(generation,w));
    // A minimized window produces no usable identity. Restoring the same HWND
    // cannot resume the previous capture without a new confirmation.
    assert(!consent.valid(generation,{}));
    consent.stop();
    assert(!consent.valid(generation,w));
    generation = consent.confirm(w,w,2);
    assert(consent.valid(generation,w));
    for (auto other : {harbor::WindowIdentity{2,2,3,4,5},{1,1,3,4,5},{1,2,4,4,5},
                       {1,2,3,3,5},{1,2,3,4,6}}) {
        assert(!consent.valid(generation,other));
        assert(!consent.confirm(w,other,2));
        assert(!consent.valid(generation,w));
        generation = consent.confirm(w,w,2);
    }
    consent.stop();
    assert(!consent.valid(generation,w));
    auto next = consent.confirm(w,w,2);
    assert(!consent.valid(generation,w) && consent.valid(next,w));
}
