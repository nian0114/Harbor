#pragma once
namespace harbor {
struct EncodedSize {
    unsigned width,height;
    bool operator==(const EncodedSize&) const = default;
};
constexpr EncodedSize encodedSize(unsigned w,unsigned h) {
    if (w<2 || h<2) return {};
    if (w>1920 || h>1080) {
        if (w*1080ULL>h*1920ULL) {
            h=unsigned(h*1920ULL/w);
            w=1920;
        } else {
            w=unsigned(w*1080ULL/h);
            h=1080;
        }
    }
    return {w&~1u,h&~1u};
}
struct PreviewBounds {
    int x,y,width,height;
    bool operator==(const PreviewBounds&) const = default;
};

constexpr PreviewBounds previewBounds(int width,int height) {
    if (width<=0 || height<=0) return {};
    int w=640,h=360;
    if (width*360LL>height*640LL) h=int((height*640LL+width/2)/width);
    else w=int((width*360LL+height/2)/height);
    if (!w) w=1;
    if (!h) h=1;
    return {12+(640-w)/2,197+(360-h)/2,w,h};
}
}
