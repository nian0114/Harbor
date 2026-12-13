#pragma once
#include <windows.h>
#include <roapi.h>
#include <winstring.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.capture.h>
#include <wrl/client.h>
#include <wtsapi32.h>
using Microsoft::WRL::ComPtr;
using ABI::Windows::Graphics::Capture::IGraphicsCaptureItem;

static HRESULT captureItem(HWND window, IGraphicsCaptureItem **item) {
    constexpr wchar_t type[] = L"Windows.Graphics.Capture.GraphicsCaptureItem";
    HSTRING name{};
    HRESULT hr = WindowsCreateString(type, ARRAYSIZE(type)-1, &name);
    if (FAILED(hr)) return hr;
    ComPtr<IGraphicsCaptureItemInterop> factory;
    hr = RoGetActivationFactory(name, IID_PPV_ARGS(&factory));
    WindowsDeleteString(name);
    if (FAILED(hr)) return hr;
    return factory->CreateForWindow(window, IID_PPV_ARGS(item));
}

static HRESULT remoteSession(DWORD& sessionId) {
    LPWSTR info = nullptr;
    DWORD bytes = 0;
    if (!ProcessIdToSessionId(GetCurrentProcessId(),&sessionId) ||
        !WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE,sessionId,
            WTSClientProtocolType,&info,&bytes)) return HRESULT_FROM_WIN32(GetLastError());
    const bool remote = info && bytes >= sizeof(USHORT) &&
        *reinterpret_cast<USHORT*>(info) == WTS_PROTOCOL_TYPE_RDP;
    WTSFreeMemory(info);
    if (!remote) return HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);
    return S_OK;
}
