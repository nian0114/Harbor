#include "../session_policy.hpp"
#include <cassert>

int main() {
    using namespace harbor;
    const PolicyValue missing{PolicyValue::absent}, unknown{}, disabled{PolicyValue::present,0};
    assert(unknown.json()=="null" && missing.json()=="null" && disabled.json()=="0");
    assert(unknown.snapshot()=="null" && missing.snapshot()=="\"absent\"" && disabled.snapshot()=="0");
    const auto guide=sessionGuide(missing,disabled);
    assert(guide.find(LR"(reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations" /v DWMFRAMEINTERVAL /t REG_DWORD /d 15)")!=std::wstring::npos);
    assert(guide.find(LR"(reg.exe delete "HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations" /v DWMFRAMEINTERVAL)")!=std::wstring::npos);
    assert(guide.find(L"bEnumerateHWBeforeSW /t REG_DWORD /d 1")!=std::wstring::npos);
    assert(guide.find(L"bEnumerateHWBeforeSW /t REG_DWORD /d 0")!=std::wstring::npos);
    const auto failed=sessionGuide(unknown,unknown);
    assert(failed.find(L"reg.exe query")!=std::wstring::npos);
    assert(failed.find(L"reg.exe add")==std::wstring::npos);
    assert(failed.find(L"reg.exe delete")==std::wstring::npos);
    assert(policyText(frameInterval,{PolicyValue::present,15}).find(L"reg.exe")==std::wstring::npos);
    assert(policyText(frameInterval,{PolicyValue::present,33}).find(L"/d 33")!=std::wstring::npos);
}
