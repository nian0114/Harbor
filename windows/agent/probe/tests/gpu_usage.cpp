#include "../gpu_usage.hpp"
#include <cassert>

int main() {
    probe::GPUUsage usage;
    usage.add(L"pid_12_luid_0_phys_0_eng_0_engtype_3D",35,12,123);
    usage.add(L"pid_123_luid_0_phys_0_eng_0_engtype_3D",25,12,123);
    usage.add(L"pid_99_luid_1_phys_0_eng_0_engtype_3D",55,12,123);
    usage.add(L"pid_123_luid_0_phys_0_eng_1_engtype_VideoEncode",80,12,123);
    usage.add(L"pid_12_luid_0_phys_0_eng_2_engtype_Copy",10,12,123);
    usage.add(L"invalid",100,12,123);
    usage.add(L"pid_12_luid_0_phys_0_eng_2_engtype_Copy",NAN,12,123);
    auto data=usage.busiest();
    assert(data[0][0]==60 && data[1][0]==35 && data[2][0]==25);
    assert(data[0][1]==80 && data[1][1]<0 && data[2][1]==80);
    assert(data[0][2]==10 && data[2][2]<0);
    usage.add(L"pid_123_luid_0_phys_0_eng_2_engtype_Copy",0,12,123);
    assert(usage.busiest()[2][2]==0);
}
