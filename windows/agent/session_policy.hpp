#pragma once
#include <cstdint>
#include <string>

namespace harbor {
struct SessionPolicy {
    const wchar_t* path;
    const wchar_t* name;
    uint32_t target;
};
inline constexpr SessionPolicy frameInterval{
    LR"(SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations)",L"DWMFRAMEINTERVAL",15};
inline constexpr SessionPolicy graphicsPolicy{
    LR"(SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services)",L"bEnumerateHWBeforeSW",1};

struct PolicyValue {
    enum State { unknown, absent, present } state=unknown;
    uint32_t value=0;
    std::string json() const {
        return state==present ? std::to_string(value) : "null";
    }
    std::string snapshot() const {
        return state==absent ? "\"absent\"" : json();
    }
};

#ifdef _WIN32
inline PolicyValue readPolicy(SessionPolicy policy) {
    DWORD value=0,size=sizeof(value);
    auto status=RegGetValueW(HKEY_LOCAL_MACHINE,policy.path,policy.name,RRF_RT_REG_DWORD,
                             nullptr,&value,&size);
    if (status==ERROR_SUCCESS) return {PolicyValue::present,value};
    if (status==ERROR_FILE_NOT_FOUND || status==ERROR_PATH_NOT_FOUND) return {PolicyValue::absent};
    return {};
}
inline std::string sessionPolicySnapshot() {
    return "{\"DWMFRAMEINTERVAL\":"+readPolicy(frameInterval).snapshot()+
           ",\"gpuPolicy\":"+readPolicy(graphicsPolicy).snapshot()+"}";
}
#endif

inline std::wstring policyText(SessionPolicy policy,PolicyValue current) {
    const auto key=std::wstring(L" \"HKLM\\")+policy.path+L"\" /v "+policy.name;
    const auto set=L"reg.exe add"+key+L" /t REG_DWORD /d ";
    std::wstring text=std::wstring(policy.name)+L" = ";
    if (current.state==PolicyValue::unknown)
        return text+L"unknown\r\nreg.exe query"+key+L"\r\n";
    text+=current.state==PolicyValue::absent ? L"not configured" : std::to_wstring(current.value);
    if (current.state==PolicyValue::present && current.value==policy.target)
        return text+L" (already set)\r\n";
    text+=L"\r\nOptional change\r\n"+set+std::to_wstring(policy.target)+L"\r\n";
    text+=L"Restore original setting\r\n";
    text+=current.state==PolicyValue::absent ? L"reg.exe delete"+key : set+std::to_wstring(current.value);
    return text+L"\r\n";
}

inline std::wstring sessionGuide(PolicyValue fps,PolicyValue gpu) {
    return L"Windows Remote Desktop host\r\n"
        L"These settings affect all RDP sessions. Changes require an administrator. "
        L"Record the original values before making changes. Restart Windows after changing the frame interval. "
        L"Group Policy may override local settings.\r\n\r\n"
        L"Frame rate (KB2885213)\r\n"
        L"The documented default limit is 30 FPS. Decimal 15 sets a 60 FPS limit. "
        L"Actual frame rate depends on the workload and hardware.\r\n"+policyText(frameInterval,fps)+
        L"\r\nGraphics adapter\r\n"
        L"1 selects hardware graphics, 0 selects the Microsoft Basic Render Driver. "
        L"The unconfigured default depends on the server role. Reconnect after a policy change.\r\n"+
        policyText(graphicsPolicy,gpu)+
        L"\r\nNetwork\r\nAgent connects to the Mac. No Windows inbound rule is required. "
        L"Allow incoming connections for Harbor in the macOS firewall prompt on the paired Mac.";
}
}
