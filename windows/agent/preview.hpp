#pragma once
#include "capture.hpp"
#include "preview_bounds.hpp"
#include <d3d11.h>
#include <dxgi1_2.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <windows.foundation.h>
#include <atomic>
#include <array>
#include <openssl/sha.h>
#include <memory>
#include "conversion.hpp"
#include "hdr.hpp"

namespace harbor {
namespace cap = ABI::Windows::Graphics::Capture;
namespace dx = ABI::Windows::Graphics::DirectX;
using ABI::Windows::Graphics::SizeInt32;
#define HB_TRY(call) do { HRESULT result = (call); if (FAILED(result)) return result; } while (0)

using CloseHandler = ABI::Windows::Foundation::ITypedEventHandler<cap::GraphicsCaptureItem*,IInspectable*>;
template<class Handler>
struct CaptureHandler : Handler {
    std::atomic<ULONG> refs{1};
    virtual ~CaptureHandler()=default;
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void** out) override {
        if (!out) return E_POINTER;
        *out=nullptr;
        if (iid!=__uuidof(IUnknown) && iid!=__uuidof(Handler) && iid!=__uuidof(IAgileObject))
            return E_NOINTERFACE;
        *out=static_cast<Handler*>(this);
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        ULONG remaining=--refs;
        if (!remaining) delete this;
        return remaining;
    }
};
struct Closed final : CaptureHandler<CloseHandler> {
    std::atomic<bool> fired{false};
    HRESULT STDMETHODCALLTYPE Invoke(IGraphicsCaptureItem*,IInspectable*) override {
        fired=true;
        return S_OK;
    }
};

constexpr UINT frameReady=WM_APP+1;
using FrameHandler=ABI::Windows::Foundation::ITypedEventHandler<cap::Direct3D11CaptureFramePool*,IInspectable*>;
struct Arrived final : CaptureHandler<FrameHandler> {
    const HWND parent;
    const uint64_t generation;
    std::atomic_bool queued=false;
    Arrived(HWND window,uint64_t token):parent(window),generation(token) {}
    HRESULT STDMETHODCALLTYPE Invoke(cap::IDirect3D11CaptureFramePool*,IInspectable*) override {
        if (!queued.exchange(true) && !PostMessageW(parent,frameReady,generation,0)) queued=false;
        return S_OK;
    }
};

class LocalEncoding {
    Encoder::Sink pendingSink;
    probe::Bitrate bitrate;
    int64_t nextAdjust=0;
    unsigned pressure=0;
    bool fixed=false;
    probe::Conversion conversion;
    Encoder encoder;
    unsigned serial=0;
    int64_t startTime=0, busy=0;
    probe::CaptureCadence cadence;
    probe::IdleRefresh idle;
    ComPtr<IMFMediaBuffer> latest;
    int boostedMbps=0;
    probe::TrialCPU cpu;
    probe::CaptureOffers offers;
    probe::Cadence completed{};
    probe::TrialWindow trial;
public:
    bool hardware;
    int tier;
    LocalEncoding(bool hw,int hz,Encoder::Sink sink):pendingSink(std::move(sink)),bitrate(hz),hardware(hw),tier(hz) {}

    void feedback(unsigned signal) {
        pressure|=signal;
        if (fixed || !pressure || (boostedMbps && !(pressure&7)) || now()<nextAdjust) return;
        nextAdjust=now()+ticks/2;
        int target=bitrate.target(pressure);
        pressure=0;
        if (target==bitrate.mbps) return;
        if (SUCCEEDED(encoder.setBitrate(target))) {
            bitrate.mbps=target;
            boostedMbps=0;
        } else if (!boostedMbps) fixed=true;
    }

    HRESULT start(ID3D11Device* device,ID3D11DeviceContext* context,SizeInt32 size) {
        auto out=encodedSize(size.Width,size.Height);
        HB_TRY(conversion.open(device,context,tier,hardware,size.Width,size.Height,out.width,out.height));
        HB_TRY(encoder.open(hardware,tier,hardware?device:nullptr,out.width,out.height));
        if (hardware) encoder.sink=std::move(pendingSink);
        startTime=now();
        completed={tier,startTime+2*ticks,INT64_MAX};
        return S_OK;
    }
    probe::Trial assessment() const {
        return trial.result;
    }
    bool retryLowerSourceTier() const {
        return trial.retryLowerSourceTier(tier,!hardware && pendingSink);
    }
    bool sharingReady() const { return bool(encoder.sink); }
    bool reduceSoftwareRate() {
        if (hardware || !sharingReady()) return false;
        const int lower=trial.measuredLowerTier(tier);
        if (!lower) return false;
        probe::Bitrate reduced(lower);
        if (bitrate.mbps<reduced.mbps) reduced.mbps=bitrate.mbps;
        if (boostedMbps || reduced.mbps!=bitrate.mbps) {
            if (fixed || FAILED(encoder.setBitrate(reduced.mbps))) {
                if (!reduced.retainFixed(boostedMbps?boostedMbps:bitrate.mbps)) return false;
                fixed=true;
            }
            boostedMbps=0;
        }
        bitrate=reduced;
        tier=completed.target=lower;
        cadence.next=cadence.last+ticks/tier;
        trial.result=probe::Trial::sustained;
        return true;
    }
    std::wstring status() const {
        std::wstring state;
        switch (assessment()) {
        case probe::Trial::warming: state=L"Warm-up"; break;
        case probe::Trial::measuring: state=L"Measuring"; break;
        case probe::Trial::insufficientSource: state=L"Waiting for motion"; break;
        case probe::Trial::sustained: state=L"Steady"; break;
        default: state=L"Below target"; break;
        }
        const auto rate=int(trial.fps+0.5);
        return std::wstring(hardware?L"Hardware":L"Software")+L" H.264   "+
            std::to_wstring(tier)+L" FPS target   "+state+L"   "+
            std::to_wstring(rate)+L" FPS   CPU "+
            (cpu.percent<0?L"--":std::to_wstring(int(cpu.percent))+L"%")+
            L"   "+std::to_wstring(bitrate.mbps)+(fixed?L" Mbps fixed":L" Mbps target");
    }
    HRESULT poll() {
        HB_TRY(encoder.poll(completed));
        const auto previous=trial.start;
        trial.update(tier,now()-startTime,offers.count,completed.samples,busy);
        if (trial.start!=previous) {
            probe::ProcessCPU current;
            current.sample();
            cpu.sample(current.time,current.used);
        }
        if (!hardware && pendingSink && latest && idle.activateSoftware(assessment(),cadence.last,now())) {
            encoder.sink=std::move(pendingSink);
            pendingSink=nullptr;
        }
        return S_OK;
    }
    bool requestKey() {
        idle.requested=true;
        return true;
    }
    HRESULT refresh() {
        if (!latest || !idle.due(now()) || (encoder.events && !encoder.credits)) return S_FALSE;
        if (FAILED(encoder.keyframe())) {
            if (idle.requested) return E_FAIL;
            idle.sent();
            return S_FALSE;
        }
        const int target=bitrate.refreshTarget(idle.requested,pressure);
        if (boostedMbps && target!=boostedMbps) {
            HB_TRY(encoder.setBitrate(bitrate.mbps));
            boostedMbps=0;
        }
        if (!boostedMbps && !fixed && target>bitrate.mbps && SUCCEEDED(encoder.setBitrate(target)))
            boostedMbps=target;
        auto skipped=encoder.skipped;
        HB_TRY(encoder.push(latest.Get(),++serial,idle.capture,true,encoder.rate/tier));
        if (encoder.skipped==skipped) idle.sent();
        return poll();
    }
    HRESULT submit(ID3D11DeviceContext* context,ID3D11Texture2D* frame,int64_t capture,bool retry) {
        auto begin=now();
        if (capture<=cadence.last) {
            // Repeated WGC timestamps must not starve idle or requested IDRs.
            // S_FALSE from refresh means retry later, not retain this old frame.
            HB_TRY(refresh());
            return S_OK;
        }
        auto candidate=cadence;
        if (!offers.qualify(candidate,capture,tier,retry?begin:0,begin>=completed.start)) return S_FALSE;
        if (encoder.events && !encoder.credits) return S_FALSE;
        if (boostedMbps) {
            HB_TRY(encoder.setBitrate(bitrate.mbps));
            boostedMbps=0;
        }
        if (idle.requested) HB_TRY(encoder.keyframe());
        ComPtr<IMFMediaBuffer> buffer;
        HB_TRY(conversion.convert(context,frame,&buffer));
        auto skipped=encoder.skipped;
        HB_TRY(encoder.push(buffer.Get(),++serial,capture,false,encoder.rate/tier));
        if (encoder.skipped!=skipped) return S_FALSE;
        cadence=candidate;
        // The software trial may finish while WGC is already idle.
        if (encoder.sink || pendingSink) latest=buffer;
        if (encoder.sink) idle.update(capture,begin);
        HB_TRY(poll());
        if (begin>=completed.start) busy+=now()-begin;
        return S_OK;
    }
};

class Preview {
    std::array<uint8_t,16> environment{};
    void identifyAdapter(IDXGIAdapter* adapter) {
        DXGI_ADAPTER_DESC desc{};
        LARGE_INTEGER driver{};
        constexpr wchar_t subkey[]=L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";
        wchar_t build[32]{};
        DWORD revision=0,bytes=sizeof build,n=sizeof revision;
        if (FAILED(adapter->GetDesc(&desc)) ||
            FAILED(adapter->CheckInterfaceSupport(__uuidof(IDXGIDevice),&driver)) ||
            RegGetValueW(HKEY_LOCAL_MACHINE,subkey,L"CurrentBuildNumber",RRF_RT_REG_SZ,nullptr,build,&bytes) ||
            RegGetValueW(HKEY_LOCAL_MACHINE,subkey,L"UBR",RRF_RT_REG_DWORD,nullptr,&revision,&n)) return;
        uint64_t fields[]={wcstoull(build,nullptr,10),revision,desc.VendorId,desc.DeviceId,
                           desc.SubSysId,desc.Revision,uint64_t(driver.QuadPart)};
        if (!fields[0] || !fields[6]) return;
        uint8_t digest[32];
        if (SHA256(reinterpret_cast<const unsigned char*>(fields),sizeof fields,digest))
            memcpy(environment.data()+4,digest,12);
    }
    ComPtr<IGraphicsCaptureItem> watched;
    ComPtr<Closed> closed;
    EventRegistrationToken cookie{};
    EventRegistrationToken arrivalCookie{};
    ComPtr<Arrived> arrived;
    bool listening=false;
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<IDXGISwapChain1> swap;
    bool previewPending=false;
    HRESULT presentPreview() {
        if (!previewPending) return S_FALSE;
        auto hr=swap->Present(0,DXGI_PRESENT_DO_NOT_WAIT);
        if (hr==DXGI_ERROR_WAS_STILL_DRAWING) return S_FALSE;
        previewPending=false;
        return hr;
    }
    ComPtr<dx::Direct3D11::IDirect3DDevice> winrt;
    ComPtr<cap::IDirect3D11CaptureFramePool> pool;
    ComPtr<cap::IDirect3D11CaptureFrame> deferred;
    ComPtr<cap::IGraphicsCaptureSession> session;
    SizeInt32 size{};
    bool requested=false;
    std::unique_ptr<LocalEncoding> encoding;
    enum class FallbackReason : uint8_t { none, initialization, failure, throughput, sourceRate };
    FallbackReason reason=FallbackReason::none;
    probe::EncoderChoice requestedChoice;
    probe::SharedOutputCounts sharedOutputs;
    probe::OutputWatchdog outputWatchdog;
    void resetEncoding(probe::EncoderChoice choice,FallbackReason cause=FallbackReason::none) {
        reason=cause;
        encoding.reset();
        if (!requested) return;
        const int ceiling=choice.tier;
        while (choice.tier>=30) {
            Encoder::Sink sink;
            if (deliver) {
                auto out=encodedSize(size.Width,size.Height);
                sink=[this,out,hw=choice.hardware](auto sample,auto capture,auto encoded,int tier,bool refresh) {
                    if (closed->fired || !deliver(sample,out.width,out.height,capture,encoded)) return false;
                    sharedOutputs.record(hw,tier,capture,refresh);
                    outputWatchdog.sent(capture/100,now());
                    return true;
                };
            }
            auto candidate=std::make_unique<LocalEncoding>(choice.hardware,choice.tier,std::move(sink));
            if (SUCCEEDED(candidate->start(device.Get(),context.Get(),size))) {
                encoding=std::move(candidate);
                return;
            }
            reason=FallbackReason::initialization;
            choice=choice.unavailable(ceiling);
        }
    }
    void fallback(FallbackReason cause) {
        probe::EncoderChoice current{encoding->hardware,encoding->tier};
        resetEncoding(current.slower(),cause);
    }
    HWND canvas = nullptr;
    bool fit() {
        auto rect=previewBounds(size.Width,size.Height);
        return MoveWindow(canvas,rect.x,rect.y,rect.width,rect.height,TRUE);
    }
    dx::DirectXPixelFormat format = dx::DirectXPixelFormat_B8G8R8A8UIntNormalized;
    std::unique_ptr<HDRConverter> toneMap;

    template<class T> static void close(ComPtr<T>& object) {
        ComPtr<ABI::Windows::Foundation::IClosable> closer;
        if (object && SUCCEEDED(object.As(&closer))) closer->Close();
        object.Reset();
    }
    static bool supported(SizeInt32 s) {
        return s.Width>0 && s.Height>0 && s.Width<=8192 && s.Height<=8192 &&
            s.Width*s.Height<=16777216;
    }

public:
    using Output=std::function<bool(std::span<const uint8_t>,uint16_t,uint16_t,uint64_t,uint64_t)>;
    Output deliver;
    bool available() const { return encoding!=nullptr; }
    std::wstring outputSummary() const {
        auto counts=[](const uint64_t* values) {
            return std::to_wstring(values[0])+L"/"+std::to_wstring(values[1])+L"/"+std::to_wstring(values[2]);
        };
        return L"Encoded 120/60/30 FPS   HW "+counts(sharedOutputs.hardware)+
               L"   SW "+counts(sharedOutputs.software)+L"   Refresh "+std::to_wstring(sharedOutputs.refreshes);
    }
    void feedback(unsigned signal) { if (encoding) encoding->feedback(signal); }
    EncodedSize outputSize() const { return encodedSize(size.Width,size.Height); }
    std::array<uint8_t,16> capability() const {
        auto value=environment;
        if (encoding) {
            value[1]=encoding->hardware?1:2;
            value[2]=uint8_t(encoding->tier);
            value[3]=(uint8_t(reason)<<1) | (encoding->assessment()==probe::Trial::sustained);
        }
        return value;
    }
    bool requestKey() { return encoding && encoding->requestKey(); }
    ~Preview() {
        close(deferred);
        if (listening) pool->remove_FrameArrived(arrivalCookie);
        if (watched) watched->remove_Closed(cookie);
        close(session);
        close(pool);
    }

    std::wstring status() const {
        return encoding ? encoding->status() : L"Encoding unavailable. Native RDP active.";
    }
    void acknowledgeArrival() { arrived->queued=false; }
    HRESULT start(IGraphicsCaptureItem* item, HWND output,bool encode,uint64_t generation,bool test120,bool hdr) {
        closed.Attach(new Closed);
        HB_TRY(item->add_Closed(closed.Get(),&cookie));
        watched=item;
        HB_TRY(item->get_Size(&size));
        if (!supported(size)) return E_INVALIDARG;
        canvas=output;
        if (!fit()) return E_FAIL;
        HB_TRY(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT,nullptr,0,D3D11_SDK_VERSION,&device,nullptr,&context));
        if (hdr) {
            format=dx::DirectXPixelFormat_R16G16B16A16Float;
            toneMap=std::make_unique<HDRConverter>();
            if (!toneMap->open(device.Get(),size.Width,size.Height)) return E_FAIL;
        }
        ComPtr<IDXGIDevice> gpu;
        ComPtr<IDXGIAdapter> adapter;
        ComPtr<IDXGIFactory2> factory;
        HB_TRY(device.As(&gpu));
        HB_TRY(gpu->GetAdapter(&adapter));
        identifyAdapter(adapter.Get());
        HB_TRY(adapter->GetParent(IID_PPV_ARGS(&factory)));
        DXGI_SWAP_CHAIN_DESC1 desc{};
        desc.Width=size.Width;
        desc.Height=size.Height;
        desc.Format=DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.SampleDesc.Count=1;
        desc.BufferCount=2;
        desc.BufferUsage=DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.SwapEffect=DXGI_SWAP_EFFECT_FLIP_DISCARD;
        HB_TRY(factory->CreateSwapChainForHwnd(device.Get(),output,&desc,nullptr,nullptr,&swap));
        ComPtr<IInspectable> wrapped;
        HB_TRY(CreateDirect3D11DeviceFromDXGIDevice(gpu.Get(),&wrapped));
        HB_TRY(wrapped.As(&winrt));
        constexpr wchar_t type[]=L"Windows.Graphics.Capture.Direct3D11CaptureFramePool";
        HSTRING name{};
        HB_TRY(WindowsCreateString(type,ARRAYSIZE(type)-1,&name));
        ComPtr<cap::IDirect3D11CaptureFramePoolStatics2> frames;
        HRESULT hr=RoGetActivationFactory(name,IID_PPV_ARGS(&frames));
        WindowsDeleteString(name);
        HB_TRY(hr);
        HB_TRY(frames->CreateFreeThreaded(winrt.Get(),format,2,size,&pool));
        arrived.Attach(new Arrived(GetParent(output),generation));
        HB_TRY(pool->add_FrameArrived(arrived.Get(),&arrivalCookie));
        listening=true;
        HB_TRY(pool->CreateCaptureSession(item,&session));
        requested=encode;
        requestedChoice=probe::EncoderChoice::initial(test120);
        resetEncoding(requestedChoice);
        return session->StartCapture();
    }

    HRESULT draw() {
        if (closed->fired) return E_ABORT;
        if (deliver) {
            const auto when=now();
            outputWatchdog.awaitingFirst(encoding && encoding->sharingReady(),when);
            if (outputWatchdog.expired(when)) return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
        }
        if (encoding) {
            if (FAILED(encoding->poll())) fallback(FallbackReason::failure);
            else if (encoding->retryLowerSourceTier()) fallback(FallbackReason::sourceRate);
            else if (auto result=encoding->assessment(); result==probe::Trial::slower || result==probe::Trial::unavailable) {
                if (encoding->reduceSoftwareRate()) reason=FallbackReason::throughput;
                else fallback(FallbackReason::throughput);
            }
        }
        ComPtr<cap::IDirect3D11CaptureFrame> frame;
        HB_TRY(pool->TryGetNextFrame(&frame));
        const bool retry=!frame && deferred;
        if (retry) frame=std::move(deferred);
        else if (deferred) close(deferred);
        if (!frame) {
            if (encoding) HB_TRY(encoding->refresh());
            return presentPreview();
        }
        SizeInt32 current{};
        HB_TRY(frame->get_ContentSize(&current));
        if (!supported(current)) return E_INVALIDARG;
        if (current.Width!=size.Width || current.Height!=size.Height) {
            if (deliver) outputWatchdog.resizing(now());
            close(frame);
            size=current;
            previewPending=false;
            resetEncoding(requestedChoice);
            if (!fit()) return E_FAIL;
            HB_TRY(swap->ResizeBuffers(0,size.Width,size.Height,DXGI_FORMAT_UNKNOWN,0));
            return pool->Recreate(winrt.Get(),format,2,size);
        }
        ComPtr<dx::Direct3D11::IDirect3DSurface> surface;
        ComPtr<Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess> access;
        ComPtr<ID3D11Texture2D> source,back;
        HB_TRY(frame->get_Surface(&surface));
        HB_TRY(surface.As(&access));
        HB_TRY(access->GetInterface(IID_PPV_ARGS(&source)));
        if (toneMap) {
            auto mapped=toneMap->convert(device.Get(),context.Get(),source.Get());
            if (!mapped) return E_FAIL;
            source=mapped;
        }
        if (!retry) {
            HB_TRY(swap->GetBuffer(0,IID_PPV_ARGS(&back)));
            context->CopyResource(back.Get(),source.Get());
            previewPending=true;
        }
        ABI::Windows::Foundation::TimeSpan capture{};
        HB_TRY(frame->get_SystemRelativeTime(&capture));
        if (deliver) outputWatchdog.captured(capture.Duration,now());
        if (encoding) {
            auto hr=encoding->submit(context.Get(),source.Get(),capture.Duration,retry);
            if (FAILED(hr)) fallback(FallbackReason::failure);
            else if (hr==S_FALSE) deferred=std::move(frame);
        }
        if (frame) close(frame);
        return presentPreview();
    }
};
#undef HB_TRY
}
