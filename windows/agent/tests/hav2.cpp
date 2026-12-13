#include "../hav2.hpp"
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
    assert(pack.picture(delta,320,240,2,3).empty());
    assert(pack.picture(delta,640,480,2,3).at(16)==2);
    auto next=pack.picture(key,320,240,4,5);
    assert(next.at(6)==3 && next.at(16)==3);
    if (argc==1) return 0;
    std::ifstream file(argv[1],std::ios::binary);
    std::vector<uint8_t> data(std::istreambuf_iterator<char>(file),{});
    assert(data.size()>64);
    harbor::HAV2 stream;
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
        i+=48+length;
    }
}
