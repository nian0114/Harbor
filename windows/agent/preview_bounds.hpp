#pragma once
namespace harbor {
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
