#pragma once

#include "../encoder.hpp"
#include "../session_policy.hpp"
#include <dxgi1_2.h>
#include <vector>
#include <psapi.h>
#include <pdh.h>
#include <pdhmsg.h>
#include <thread>
#include "gpu_usage.hpp"
#include <cwchar>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <windows.foundation.h>

namespace probe {
namespace cap = ABI::Windows::Graphics::Capture;
namespace dx = ABI::Windows::Graphics::DirectX;
using ABI::Windows::Foundation::IClosable;
using ABI::Windows::Graphics::SizeInt32;

#define PROBE_CHECK(expr) do { const HRESULT result_ = (expr); if (FAILED(result_)) return result_; } while (0)

using harbor::now;
using harbor::Encoder;

template<class T>
static void closeObject(ComPtr<T>& object) {
    ComPtr<IClosable> close;
    if (object && SUCCEEDED(object.As(&close))) close->Close();
    object.Reset();
}

}
#include "../conversion.hpp"

namespace probe {

struct ResourceTrace {
    struct Point { double seconds; SIZE_T bytes; double cpu; };
    std::vector<Point> samples;
    void sample(HANDLE process, int64_t start) {
        PROCESS_MEMORY_COUNTERS memory{};
        ProcessCPU cpu;
        cpu.sample(process);
        if (cpu.time && GetProcessMemoryInfo(process,&memory,sizeof(memory))) {
            samples.push_back({double(cpu.time-start)/ticks,memory.WorkingSetSize,double(cpu.used)/ticks});
        }
    }
    void print() const {
        std::putchar('[');
        bool first = true;
        for (const auto& s : samples) {
            if (!first) std::putchar(',');
            first = false;
            std::printf("{\"seconds\":%.6f,\"residentBytes\":%llu,\"cpuSeconds\":%.6f}",
                        s.seconds,static_cast<unsigned long long>(s.bytes),s.cpu);
        }
        std::putchar(']');
    }
};

struct AgentProcess {
    HANDLE handle = nullptr;
    ~AgentProcess() { if (handle) CloseHandle(handle); }
    bool open(DWORD pid,DWORD session) {
        handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE,FALSE,pid);
        DWORD actual = 0;
        wchar_t path[1024];
        DWORD length = 1024;
        if (!handle || !ProcessIdToSessionId(pid,&actual) || actual != session ||
            !QueryFullProcessImageNameW(handle,0,path,&length)) return false;
        const auto name = std::wcsrchr(path,L'\\');
        return name && !_wcsicmp(name+1,L"HarborAgent.exe") && running();
    }
    bool running() const { return handle && WaitForSingleObject(handle,0)==WAIT_TIMEOUT; }
};

struct GPUTrace {
    struct Point { double seconds; GPUUsage::Values values; };
    std::vector<Point> samples;
    HANDLE stop = nullptr;
    std::thread worker;
    PDH_HQUERY query = nullptr;
    PDH_HCOUNTER counter = nullptr;

    void begin(int64_t start, DWORD agentPID, HANDLE agent) {
        stop=CreateEventW(nullptr,TRUE,FALSE,nullptr);
        if (!stop) return;
        worker=std::thread([this,start,agentPID,agent] {
            if (PdhOpenQueryW(nullptr,0,&query)!=ERROR_SUCCESS ||
                PdhAddEnglishCounterW(query,L"\\GPU Engine(*)\\Utilization Percentage",0,&counter)!=ERROR_SUCCESS)
                return;
            if (WaitForSingleObject(stop,DWORD(std::max<int64_t>(0,(start-now())/10000)))!=WAIT_TIMEOUT) return;
            PdhCollectQueryData(query);
            while (WaitForSingleObject(stop,5000)==WAIT_TIMEOUT) {
                if (PdhCollectQueryData(query)!=ERROR_SUCCESS) continue;
                DWORD bytes=0,count=0;
                if (PdhGetFormattedCounterArrayW(counter,PDH_FMT_DOUBLE,&bytes,&count,nullptr)!=static_cast<PDH_STATUS>(PDH_MORE_DATA) ||
                    !bytes || bytes>16*1024*1024) continue;
                std::vector<PDH_FMT_COUNTERVALUE_ITEM_W> items(1+bytes/sizeof(PDH_FMT_COUNTERVALUE_ITEM_W));
                if (PdhGetFormattedCounterArrayW(counter,PDH_FMT_DOUBLE,&bytes,&count,items.data())!=ERROR_SUCCESS)
                    continue;
                GPUUsage usage;
                const auto activePID=agent && WaitForSingleObject(agent,0)==WAIT_TIMEOUT ? agentPID : 0;
                for (DWORD i=0;i<count;++i) {
                    const auto& item=items[i];
                    if (item.szName && (item.FmtValue.CStatus==PDH_CSTATUS_VALID_DATA ||
                                        item.FmtValue.CStatus==PDH_CSTATUS_NEW_DATA))
                        usage.add(item.szName,item.FmtValue.doubleValue,GetCurrentProcessId(),activePID);
                }
                if (!usage.engines.empty()) samples.push_back({double(now()-start)/ticks,usage.busiest()});
            }
        });
    }
    void finish() {
        if (worker.joinable()) { SetEvent(stop); worker.join(); }
    }
    ~GPUTrace() {
        finish();
        if (query) PdhCloseQuery(query);
        if (stop) CloseHandle(stop);
    }
    void print(bool agent) const {
        std::fputs(",\"gpuSamples\":[",stdout);
        const char* names[]={"system","probe","agent"};
        bool first=true;
        for (const auto& point:samples) {
            std::printf("%s{\"seconds\":%.4f",first ? "" : ",",point.seconds);
            first=false;
            for (int i=0;i<(agent ? 3 : 2);++i) {
                const auto& v=point.values[i];
                std::printf(",\"%s\":[",names[i]);
                for (int j=0;j<3;++j) {
                    if (j) std::putchar(',');
                    if (v[j]<0) std::fputs("null",stdout);
                    else std::printf("%.3f",v[j]);
                }
                std::putchar(']');
            }
            std::putchar('}');
        }
        std::putchar(']');
    }
};

struct Measurement {
    Conversion converter;
    Encoder encoder;
    Cadence converted{}, encoded{};
    uint32_t lastInput = 0;
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<IDXGISwapChain1> swap;
    ComPtr<ID3D11Texture2D> staging;
    ComPtr<cap::IDirect3D11CaptureFramePool> pool;
    ComPtr<cap::IGraphicsCaptureSession> session;
    HWND window = nullptr;
    uint32_t invalid = 0;

    ~Measurement() {
        closeObject(session);
        closeObject(pool);
        swap.Reset();
        if (window && IsWindow(window)) DestroyWindow(window);
    }

    HRESULT setup(bool sourceOnly) {
        WNDCLASSW cls{};
        cls.lpfnWndProc = DefWindowProcW;
        cls.hInstance = GetModuleHandleW(nullptr);
        cls.lpszClassName = L"HarborMotionProbe";
        if (!RegisterClassW(&cls)) return HRESULT_FROM_WIN32(GetLastError());
        window = CreateWindowExW(0,cls.lpszClassName,L"Harbor 1080p probe",
            WS_POPUP | WS_VISIBLE,0,0,width,height,nullptr,nullptr,cls.hInstance,nullptr);
        if (!window) return HRESULT_FROM_WIN32(GetLastError());
        PROBE_CHECK(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT,nullptr,0,D3D11_SDK_VERSION,
            &device,nullptr,&context));
        ComPtr<IDXGIDevice> gpu;
        ComPtr<IDXGIAdapter> adapter;
        ComPtr<IDXGIFactory2> factory;
        PROBE_CHECK(device.As(&gpu));
        PROBE_CHECK(gpu->GetAdapter(&adapter));
        PROBE_CHECK(adapter->GetParent(IID_PPV_ARGS(&factory)));
        DXGI_SWAP_CHAIN_DESC1 desc{};
        desc.Width = width;
        desc.Height = height;
        desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.SampleDesc.Count = 1;
        desc.BufferCount = 3;
        desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
        PROBE_CHECK(factory->CreateSwapChainForHwnd(device.Get(),window,&desc,nullptr,nullptr,&swap));
        if (sourceOnly) return S_OK;
        D3D11_TEXTURE2D_DESC readback{};
        readback.Width = HB_MARKER_WIDTH;
        readback.Height = HB_MARKER_HEIGHT;
        readback.Format = desc.Format;
        readback.ArraySize = readback.MipLevels = readback.SampleDesc.Count = 1;
        readback.Usage = D3D11_USAGE_STAGING;
        readback.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        PROBE_CHECK(device->CreateTexture2D(&readback,nullptr,&staging));

        ComPtr<IGraphicsCaptureItem> item;
        PROBE_CHECK(captureItem(window,&item));
        SizeInt32 size{};
        PROBE_CHECK(item->get_Size(&size));
        if (size.Width != width || size.Height != height) return E_INVALIDARG;
        ComPtr<IInspectable> wrapped;
        PROBE_CHECK(CreateDirect3D11DeviceFromDXGIDevice(gpu.Get(),&wrapped));
        ComPtr<dx::Direct3D11::IDirect3DDevice> winrt;
        PROBE_CHECK(wrapped.As(&winrt));
        constexpr wchar_t type[] = L"Windows.Graphics.Capture.Direct3D11CaptureFramePool";
        HSTRING name{};
        PROBE_CHECK(WindowsCreateString(type,ARRAYSIZE(type)-1,&name));
        ComPtr<cap::IDirect3D11CaptureFramePoolStatics2> frames;
        HRESULT hr = RoGetActivationFactory(name,IID_PPV_ARGS(&frames));
        WindowsDeleteString(name);
        PROBE_CHECK(hr);
        PROBE_CHECK(frames->CreateFreeThreaded(winrt.Get(),
            dx::DirectXPixelFormat_B8G8R8A8UIntNormalized,3,size,&pool));
        return pool->CreateCaptureSession(item.Get(),&session);
    }

    ComPtr<ID3D11Texture2D> panorama;
    UINT scrollStep = 0;
    HRESULT prepareScroll(int hz) {
        BITMAPINFO info{};
        info.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);
        info.bmiHeader.biWidth=width;
        info.bmiHeader.biHeight=-static_cast<LONG>(height);
        info.bmiHeader.biPlanes=1;
        info.bmiHeader.biBitCount=32;
        HDC dc=CreateCompatibleDC(nullptr);
        if (!dc) return E_FAIL;
        void *bits=nullptr;
        HBITMAP bitmap=CreateDIBSection(dc,&info,DIB_RGB_COLORS,&bits,nullptr,0);
        HFONT font=CreateFontW(-19,0,0,0,FW_NORMAL,FALSE,FALSE,FALSE,DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS,CLIP_DEFAULT_PRECIS,ANTIALIASED_QUALITY,FIXED_PITCH,L"Consolas");
        bool ok=bitmap && font && SelectObject(dc,bitmap) && SelectObject(dc,font);
        if (ok) {
            RECT bounds{0,0,width,height};
            SetDCBrushColor(dc,RGB(28,31,36));
            ok=FillRect(dc,&bounds,static_cast<HBRUSH>(GetStockObject(DC_BRUSH))) && SetBkMode(dc,TRANSPARENT);
        }
        constexpr const wchar_t *lines[] = {
            L"function sample(frame, time) {", L"    const delta = time - frame.start;",
            L"    if (delta > 0) {", L"        rates.push(frame.count / delta);",
            L"    }", L"    return rates.slice(-120);", L"}", L"// Collect the latest presentation times",
            L"const windowSize = 120;"
        };
        constexpr COLORREF colors[]={RGB(209,156,255),RGB(104,213,236),RGB(255,183,111),
            RGB(205,220,233),RGB(255,183,111),RGB(126,216,167),RGB(209,156,255),RGB(143,154,166),RGB(104,213,236)};
        for (int column=0;ok && column<2;++column) {
            for (int row=0;ok && row<45;++row) {
                const int x=column*960+20,y=row*24,line=(row+column*4)%9;
                wchar_t number[12];
                int length=std::swprintf(number,12,L"%04d",column*45+row+1);
                SetTextColor(dc,RGB(145,158,176));
                ok=length>0 && TextOutW(dc,x,y,number,length);
                SetTextColor(dc,colors[line]);
                ok=ok && TextOutW(dc,x+70,y,lines[line],static_cast<int>(std::wcslen(lines[line])));
            }
        }
        ok=ok && GdiFlush();
        DeleteDC(dc);
        if (font) DeleteObject(font);
        if (!ok) {
            if (bitmap) DeleteObject(bitmap);
            return E_FAIL;
        }
        // GDI leaves alpha undefined. Repeat vertically for a single wrapping GPU copy.
        std::vector<uint32_t> pixels(2*width*height);
        for (UINT i=0;i<width*height;++i)
            pixels[i]=pixels[i+width*height]=static_cast<uint32_t*>(bits)[i] | 0xff000000u;
        DeleteObject(bitmap);
        scrollStep=480/hz;
        return uploadPanorama(pixels,width,height*2);
    }

    HRESULT prepareMotion() {
        // Duplicate each row so every panning strip is a single GPU copy.
        std::vector<uint32_t> pixels(2*width*height);
        for (UINT y=0;y<height;++y) {
            for (UINT x=0;x<width;++x) {
                uint32_t seed = (x/8)*73856093u ^ (y/8)*19349663u;
                seed = (seed ^ (seed>>16))*0x45d9f3bu;
                const auto color = 0xff000000u | (seed & 0xffffffu);
                pixels[y*2*width+x] = pixels[y*2*width+x+width] = color;
            }
        }
        return uploadPanorama(pixels,width*2,height);
    }

    HRESULT uploadPanorama(const std::vector<uint32_t>& pixels,UINT w,UINT h) {
        D3D11_TEXTURE2D_DESC desc{};
        desc.Width=w;
        desc.Height=h;
        desc.MipLevels=desc.ArraySize=desc.SampleDesc.Count=1;
        desc.Format=DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.Usage=D3D11_USAGE_IMMUTABLE;
        desc.BindFlags=D3D11_BIND_SHADER_RESOURCE;
        D3D11_SUBRESOURCE_DATA data{pixels.data(),w*4,0};
        return device->CreateTexture2D(&desc,&data,&panorama);
    }

    HRESULT render(uint32_t serial,bool waiting=false,int64_t* presentStart=nullptr) {
        ComPtr<ID3D11Texture2D> target;
        ComPtr<ID3D11RenderTargetView> view;
        PROBE_CHECK(swap->GetBuffer(0,IID_PPV_ARGS(&target)));
        if (scrollStep) {
            const UINT top=serial*scrollStep%height;
            D3D11_BOX region{0,top,0,width,top+height,1};
            context->CopySubresourceRegion(target.Get(),0,0,0,0,panorama.Get(),0,&region);
        } else if (panorama) {
            for (UINT i=0;i<12;++i) {
                const UINT shift = (serial*(5+2*i))%width;
                const UINT left = i%2 ? width-shift : shift;
                D3D11_BOX strip{left,i*height/12,0,left+width,(i+1)*height/12,1};
                context->CopySubresourceRegion(target.Get(),0,0,strip.top,0,panorama.Get(),0,&strip);
            }
        } else {
            PROBE_CHECK(device->CreateRenderTargetView(target.Get(),nullptr,&view));
            const float background[]{0.04f,0.13f,0.18f,1};
            context->ClearRenderTargetView(view.Get(),background);
        }
        uint8_t marker[HB_MARKER_HEIGHT * HB_MARKER_WIDTH * 4];
        hb_marker_write(marker,sizeof(marker),HB_MARKER_WIDTH*4,waiting ? UINT32_MAX : serial);
        D3D11_BOX box{markerX,markerY,0,markerX+HB_MARKER_WIDTH,markerY+HB_MARKER_HEIGHT,1};
        context->UpdateSubresource(target.Get(),0,&box,marker,HB_MARKER_WIDTH*4,0);
        auto present = [&] {
            if (presentStart) *presentStart=now();
            return swap->Present(0,0);
        };
        if (scrollStep) return present();
        static const auto block = [] {
            std::array<uint32_t,128*128> pixels;
            pixels.fill(0xff38bda4);
            return pixels;
        }();
        const UINT x = (serial*8) % (width-128);
        D3D11_BOX move{x,480,0,x+128,608,1};
        context->UpdateSubresource(target.Get(),0,&move,block.data(),128*4,0);
        return present();
    }

    HRESULT sample(Cadence& stats) {
        ComPtr<cap::IDirect3D11CaptureFrame> frame;
        PROBE_CHECK(pool->TryGetNextFrame(&frame));
        if (!frame) return S_FALSE;
        ABI::Windows::Foundation::TimeSpan time{};
        PROBE_CHECK(frame->get_SystemRelativeTime(&time));
        SizeInt32 size{};
        PROBE_CHECK(frame->get_ContentSize(&size));
        if (size.Width != width || size.Height != height) return E_INVALIDARG;
        ComPtr<dx::Direct3D11::IDirect3DSurface> surface;
        ComPtr<Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess> access;
        ComPtr<ID3D11Texture2D> texture;
        PROBE_CHECK(frame->get_Surface(&surface));
        PROBE_CHECK(surface.As(&access));
        PROBE_CHECK(access->GetInterface(IID_PPV_ARGS(&texture)));
        D3D11_BOX box{markerX,markerY,0,markerX+HB_MARKER_WIDTH,markerY+HB_MARKER_HEIGHT,1};
        context->CopySubresourceRegion(staging.Get(),0,0,0,0,texture.Get(),0,&box);
        D3D11_MAPPED_SUBRESOURCE data{};
        PROBE_CHECK(context->Map(staging.Get(),0,D3D11_MAP_READ,0,&data));
        uint32_t id = 0;
        const bool ok = hb_marker_read(static_cast<uint8_t*>(data.pData),
            data.RowPitch*HB_MARKER_HEIGHT,data.RowPitch,&id);
        context->Unmap(staging.Get(),0);
        if (ok) stats.add(id,time.Duration);
        else if (time.Duration >= stats.start && time.Duration < stats.end) ++invalid;
        if (ok && id > lastInput && converter.gpu.processor && time.Duration < stats.end) {
            lastInput = id;
            ComPtr<IMFMediaBuffer> buffer;
            PROBE_CHECK(converter.convert(context.Get(),texture.Get(),&buffer));
            converted.add(id,now());
            if (encoder.transform) PROBE_CHECK(encoder.push(buffer.Get(),id));
        }
        closeObject(frame);
        return S_OK;
    }

    HRESULT run(int hz, int seconds, const std::string& mode, bool record, const std::string& scene, DWORD agentPID) {
        DWORD sessionId = 0;
        PROBE_CHECK(remoteSession(sessionId));
        const auto policyStart=harbor::sessionPolicySnapshot();
        AgentProcess agent;
        if (agentPID && !agent.open(agentPID,sessionId)) return E_INVALIDARG;
        ResourceTrace probeTrace, agentTrace;
        const bool sourceOnly=mode=="source";
        PROBE_CHECK(setup(sourceOnly));
        if (scene=="motion") PROBE_CHECK(prepareMotion());
        if (scene=="scroll") PROBE_CHECK(prepareScroll(hz));
        if (!sourceOnly && mode != "capture") PROBE_CHECK(converter.open(device.Get(),context.Get(),hz,mode=="dxgi"));
        if (mode == "hardware" || mode == "software" || mode == "dxgi")
            PROBE_CHECK(encoder.open(mode != "software",hz,mode=="dxgi" ? device.Get() : nullptr));
        if (record) {
            encoder.recording = CreateFileW(L"HarborProbe.h264",GENERIC_WRITE,0,nullptr,
                CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr);
            if (encoder.recording == INVALID_HANDLE_VALUE) return HRESULT_FROM_WIN32(GetLastError());
        }
        if (sourceOnly) {
            std::fputs("Select the probe window, then press Enter there to start or Esc to cancel.\n",stderr);
            uint32_t preview=0;
            const auto previewStart=now();
            auto due=previewStart;
            bool ready=false;
            while (!ready) {
                MSG msg{};
                while (PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)) {
                    if (msg.message==WM_KEYDOWN && msg.wParam==VK_ESCAPE) return E_ABORT;
                    if (msg.message==WM_KEYDOWN && msg.wParam==VK_RETURN && msg.hwnd==window) ready=true;
                    DispatchMessageW(&msg);
                }
                if (!IsWindow(window)) return E_ABORT;
                if (ready) break;
                const auto current=now();
                if (current<due) { Sleep(1); continue; }
                auto hr=render(++preview,true);
                if (FAILED(hr)) return hr;
                due=previewStart+nextFrameDeadline(current-previewStart,hz);
            }
        } else PROBE_CHECK(session->StartCapture());
        const auto origin = now(), start = origin+ticks, end = start+seconds*ticks;
        GPUTrace gpu;
        if (sourceOnly) gpu.begin(start,agentPID,agent.handle);
        Cadence generated{hz,start,end}, captured{hz,start,end};
        std::vector<uint32_t> submissions(seconds);
        converted = encoded = generated;
        ProcessCPU baseline, finalCPU;
        uint32_t serial = 0;
        int64_t next = origin;
        int64_t nextSample = start;
        const bool idle=scene=="idle";
        uint32_t resumeMarker=0;
        int64_t resumeTime=0,resumeStart=0;
        while (now() < end+ticks/4) {
            MSG msg{};
            while (PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)) {
                if (msg.message == WM_KEYDOWN && msg.wParam == VK_ESCAPE) return E_ABORT;
                DispatchMessageW(&msg);
            }
            if (!IsWindow(window)) return E_ABORT;
            auto t = now();
            if (!baseline.time && t >= start && t < end) baseline.sample();
            if (!finalCPU.time && t >= end) finalCPU.sample();
            if (t < end && t >= next && !(idle && idleWindow(t-start))) {
                const bool resuming=idle && !resumeMarker && t>=start+50*ticks;
                HRESULT hr = render(++serial,false,resuming ? &resumeStart : nullptr);
                if (hr != S_OK) return FAILED(hr) ? hr : E_FAIL;
                const auto submitted=now();
                if (resuming) {
                    resumeMarker=serial;
                    resumeTime=submitted;
                }
                generated.add(serial,submitted,&submissions);
                next = origin+nextFrameDeadline(t-origin,hz);
            }
            if (sourceOnly) {
                if (t >= nextSample && t < end) {
                    probeTrace.sample(GetCurrentProcess(),start);
                    if (agent.running()) agentTrace.sample(agent.handle,start);
                    nextSample += 5*ticks;
                }
                Sleep(1);
                continue;
            }
            if (encoder.events) PROBE_CHECK(encoder.poll(encoded));
            const HRESULT hr = sample(captured);
            PROBE_CHECK(hr);
            if (hr == S_OK && !encoder.events) PROBE_CHECK(encoder.poll(encoded));
            if (hr == S_FALSE) Sleep(1);
        }
        gpu.finish();
        if (record && !FlushFileBuffers(encoder.recording)) return HRESULT_FROM_WIN32(GetLastError());
        std::printf("{\"startQPC100ns\":%lld,\"recordedFrames\":%u,\"targetFPS\":%d,\"seconds\":%d,\"session\":%lu,"
                    "\"width\":%d,\"height\":%d,\"hwnd\":%llu,"
                    "\"firstSubmittedMarker\":%u,\"lastSubmittedMarker\":%u,"
                    "\"firstSubmitQPC100ns\":%lld,\"lastSubmitQPC100ns\":%lld,"
                    "\"firstCapturedMarker\":%u,\"lastCapturedMarker\":%u,"
                    "\"submitted\":%u,\"submitHz\":%.4f,\"captured\":%u,\"captureHz\":%.4f,"
                    "\"captureFPS\":%.4f,\"longIntervalRatio\":%.6f,"
                    "\"duplicates\":%u,\"stale\":%u,\"invalidMarkers\":%u,"
                    "\"mode\":\"%s\",\"scene\":\"%s\",\"converted\":%u,\"conversionHz\":%.4f,"
                    "\"encoded\":%u,\"encodeHz\":%.4f,\"encodeFPS\":%.4f,"
                    "\"encodeLongRatio\":%.6f,\"backpressure\":%u,\"unmatched\":%u,"
                    "\"encodedBytes\":%llu,\"processCPUPercent\":%s",
                    start,encoder.recorded,hz,seconds,sessionId,width,height,(unsigned long long)window,
                    generated.first,generated.last,generated.firstTime,generated.lastTime,
                    captured.first,captured.last,
                    generated.samples,generated.sustained(),
                    captured.samples,captured.sustained(),captured.fps(),captured.longRatio(),
                    captured.duplicates,captured.stale,invalid,mode.c_str(),scene.c_str(),
                    converted.samples,converted.sustained(),encoded.samples,encoded.sustained(),
                    encoded.fps(),encoded.longRatio(),encoder.skipped,encoder.unmatched,encoder.bytes,
                    finalCPU.percent(baseline).c_str());
        std::printf(",\"policyStart\":%s,\"policyEnd\":%s",policyStart.c_str(),harbor::sessionPolicySnapshot().c_str());
        if (sourceOnly) {
            if (idle) std::printf(",\"resumeMarker\":%u,\"resumeQPC100ns\":%lld,\"resumePresentStartQPC100ns\":%lld",
                                  resumeMarker,resumeTime,resumeStart);
            std::fputs(",\"submittedPerSecond\":[",stdout);
            for (size_t i=0;i<submissions.size();++i)
                std::printf("%s%u",i?",":"",submissions[i]);
            std::putchar(']');
            std::fputs(",\"probeResources\":",stdout);
            probeTrace.print();
            gpu.print(agentPID!=0);
            if (agentPID) {
                std::printf(",\"agentRunning\":%s,\"agentResources\":",agent.running() ? "true" : "false");
                agentTrace.print();
            }
        }
        std::puts("}");
        if (sourceOnly) return generated.samples>1 ? S_OK : E_FAIL;
        return captured.samples > 1 && (!converter.gpu.processor || converted.samples > 1)
            && (!encoder.transform || (encoded.samples > 1 && !encoder.unmatched)) ? S_OK : E_FAIL;
    }
};
#undef PROBE_CHECK
}
