#pragma once
#include <array>
#include <cmath>

namespace probe {
using Channels = std::array<int,3>;
struct ColorPatch {
    const char* name;
    std::array<float,4> linear;
    Channels rgb;
};

inline constexpr ColorPatch patches[] = {
    {"black",{0,0,0,1},{0,0,0}},
    {"gray",{.25f,.25f,.25f,1},{137,137,137}},
    {"knee",{.75f,.75f,.75f,1},{225,225,225}},
    {"white",{1,1,1,1},{240,240,240}},
    {"highlight",{4,1,.25f,1},{253,136,70}},
    {"red",{64,0,0,1},{255,0,0}},
    {"green",{0,64,0,1},{0,255,0}},
    {"blue",{0,0,64,1},{0,0,255}},
    {"peak",{64,64,64,1},{255,255,255}}
};

inline Channels studio709(Channels rgb) {
    const auto [r,g,b]=rgb;
    const double y=.2126*r+.7152*g+.0722*b;
    return {int(std::lround(16+219*y/255)),
            int(std::lround(128+112*(b-y)/(.9278*255))),
            int(std::lround(128+112*(r-y)/(.7874*255)))};
}

inline int channelError(Channels actual,Channels expected) {
    int worst=0;
    for (int i=0;i<3;++i) {
        const int diff=std::abs(actual[i]-expected[i]);
        if (diff>worst) worst=diff;
    }
    return worst;
}
}
