#include <windows.h>
#include <d3d11.h>
#include <mfapi.h>
#include <mfidl.h>
#include <roapi.h>
#include <winstring.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.capture.h>
#include <wrl/client.h>
#include <wtsapi32.h>
#include <cstdio>
#include <array>
#include <charconv>
#include <cstring>
#include <mmsystem.h>
#include <string>
#include "../../../core/include/harbor/frame_marker.h"

using Microsoft::WRL::ComPtr;
using ABI::Windows::Graphics::Capture::IGraphicsCaptureItem;

static std::string policy(const wchar_t *path, const wchar_t *name) {
    DWORD value{}, size = sizeof(value);
    if (RegGetValueW(HKEY_LOCAL_MACHINE, path, name, RRF_RT_REG_DWORD,
                     nullptr, &value, &size) != ERROR_SUCCESS) return "null";
    return std::to_string(value);
}

static int encoderCount(UINT32 flags) {
    MFT_REGISTER_TYPE_INFO input{MFMediaType_Video, MFVideoFormat_NV12};
    MFT_REGISTER_TYPE_INFO output{MFMediaType_Video, MFVideoFormat_H264};
    IMFActivate **list = nullptr;
    UINT32 n = 0;
    HRESULT hr = MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, flags, &input, &output, &list, &n);
    if (FAILED(hr)) return -1;
    for (UINT32 i = 0; i < n; ++i) list[i]->Release();
    CoTaskMemFree(list);
    return int(n);
}

#include "../capture.hpp"

#include "measurement.hpp"
#include "color_test.hpp"

static int capabilities() {
    ComPtr<ID3D11Device> device;
    HRESULT gpu = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
        D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION,
        &device, nullptr, nullptr);
    HWND window = CreateWindowExW(0, L"STATIC", L"Harbor video probe",
        WS_OVERLAPPEDWINDOW | WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, 640, 360,
        nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
    ComPtr<IGraphicsCaptureItem> item;
    HRESULT wgc = window ? captureItem(window, &item) : E_FAIL;
    item.Reset();
    if (window) DestroyWindow(window);
    HRESULT mf = MFStartup(MF_VERSION);
    int hw = SUCCEEDED(mf) ? encoderCount(MFT_ENUM_FLAG_HARDWARE) : -1;
    int sw = SUCCEEDED(mf) ? encoderCount(MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_ASYNCMFT) : -1;
    if (SUCCEEDED(mf)) MFShutdown();
    auto interval = policy(L"SYSTEM\\CurrentControlSet\\Control\\Terminal Server\\WinStations",
                           L"DWMFRAMEINTERVAL");
    auto graphics = policy(L"SOFTWARE\\Policies\\Microsoft\\Windows NT\\Terminal Services",
                           L"bEnumerateHWBeforeSW");
    HANDLE channel = WTSVirtualChannelOpenEx(WTS_CURRENT_SESSION,
        const_cast<char*>("HarborAgent"), WTS_CHANNEL_OPTION_DYNAMIC);
    DWORD dvcError = channel ? ERROR_SUCCESS : GetLastError();
    if (channel) WTSVirtualChannelClose(channel);
    std::printf("{\"remoteSession\":%s,\"d3d11HRESULT\":%ld,\"captureItemHRESULT\":%ld,"
                "\"mfHRESULT\":%ld,\"hardwareEncoders\":%d,\"softwareEncoders\":%d,"
                "\"dvcOpenError\":%lu,\"DWMFRAMEINTERVAL\":%s,\"gpuPolicy\":%s}\n",
                GetSystemMetrics(SM_REMOTESESSION) ? "true" : "false",
                gpu, wgc, mf, hw, sw, dvcError, interval.c_str(), graphics.c_str());
    return FAILED(gpu) || FAILED(wgc) || FAILED(mf) || (hw < 1 && sw < 1);
}

static int parse(const char *text) {
    int value = 0;
    auto result = std::from_chars(text,text+std::strlen(text),value);
    return result.ec == std::errc{} && !*result.ptr ? value : 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && std::strcmp(argv[1], "--color-test") == 0) return probe::colorTest();
    if (argc == 2 && std::strcmp(argv[1], "--version") == 0) {
        std::puts("HarborProbe " HB_VERSION);
        return 0;
    }
    int hz = 0, seconds = 0;
    const bool source = argc >= 4 && std::strcmp(argv[1],"--source")==0;
    const std::string scene = source && argc >= 5 && std::strcmp(argv[4],"--agent-pid") ? argv[4] : "block";
    int agentPID = 0;
    const std::string mode = source ? "source" : argc >= 5 ? argv[4] : "capture";
    bool record = !source && argc == 6;
    if (source) {
        hz=parse(argv[2]);
        seconds=parse(argv[3]);
        const int option = argc >= 5 && std::strcmp(argv[4],"--agent-pid") ? 5 : 4;
        if (argc == option+2 && std::strcmp(argv[option],"--agent-pid")==0) agentPID=parse(argv[option+1]);
        if ((scene!="block" && scene!="motion" && scene!="scroll" && scene!="idle") ||
            (scene=="idle" && seconds!=60) ||
            (argc != option && agentPID <= 0) || (hz!=60 && hz!=120) || (seconds!=60 && seconds!=3600)) {
            std::fputs("Usage: HarborProbe.exe --source 60|120 60|3600 [block|motion|scroll|idle] [--agent-pid PID] (idle: 60 seconds only)\n",stderr);
            return 2;
        }
    } else if (argc != 1) {
        if (argc < 4 || argc > 6 || std::string(argv[1]) != "--measure" ||
            (record && (std::strcmp(argv[5],"--record") || (mode != "hardware" && mode != "software" && mode != "dxgi"))) ||
            (mode != "capture" && mode != "convert" && mode != "hardware" && mode != "software" && mode != "dxgi") ||
            ((hz=parse(argv[2])) != 30 && hz != 60 && hz != 120 && hz != 144) ||
            (seconds=parse(argv[3])) < 1 || seconds > 120) {
            std::fputs("Usage: HarborProbe.exe [--measure 30|60|120|144 seconds [capture|convert|hardware|software|dxgi] [--record]]\n",stderr);
            return 2;
        }
    }
    uint8_t marker[HB_MARKER_HEIGHT][HB_MARKER_WIDTH*4]{};
    uint32_t value = 0;
    if (hb_marker_crc(0x12345678) != 8 ||
        !hb_marker_write(&marker[0][0], sizeof(marker), sizeof(marker[0]), 0x12345678) ||
        !hb_marker_read(&marker[0][0], sizeof(marker), sizeof(marker[0]), &value) ||
        value != 0x12345678) {
        std::puts("{\"markerSelfTest\":false}");
        return 1;
    }
    HRESULT hr = RoInitialize(RO_INIT_MULTITHREADED);
    if (FAILED(hr)) {
        std::printf("{\"roHRESULT\":%ld}\n",hr);
        return 1;
    }
    int status = 0;
    if (hz) {
        SetProcessDPIAware();
        const bool fine = timeBeginPeriod(1) == TIMERR_NOERROR;
        const bool usesMF = !source && mode != "capture";
        if (usesMF) hr = MFStartup(MF_VERSION);
        if (SUCCEEDED(hr)) {
            hr = probe::Measurement{}.run(hz,seconds,mode,record,scene,agentPID);
            if (usesMF) MFShutdown();
        }
        if (fine) timeEndPeriod(1);
        if (FAILED(hr)) {
            std::printf("{\"measurementHRESULT\":%ld}\n",hr);
            status = 1;
        }
    } else status = capabilities();
    RoUninitialize();
    return status;
}
