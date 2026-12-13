#pragma once
#include "capture.hpp"
#include "preview_bounds.hpp"
#include <d3d11.h>
#include <dxgi1_2.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <windows.foundation.h>
#include <atomic>
#include <memory>
#include "video_processor.hpp"
#include "encoder.hpp"

namespace harbor {
namespace cap = ABI::Windows::Graphics::Capture;
namespace dx = ABI::Windows::Graphics::DirectX;
using ABI::Windows::Graphics::SizeInt32;
#define HB_TRY(call) do { HRESULT result = (call); if (FAILED(result)) return result; } while (0)

using CloseHandler = ABI::Windows::Foundation::ITypedEventHandler<cap::GraphicsCaptureItem*,IInspectable*>;
struct Closed final : CloseHandler {
    std::atomic<ULONG> refs{1};
    std::atomic<bool> fired{false};
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void** out) override {
        if (!out) return E_POINTER;
        *out=nullptr;
        if (iid!=__uuidof(IUnknown) && iid!=__uuidof(CloseHandler) && iid!=__uuidof(IAgileObject))
            return E_NOINTERFACE;
        *out=static_cast<CloseHandler*>(this);
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        ULONG remaining=--refs;
        if (!remaining) delete this;
        return remaining;
    }
    HRESULT STDMETHODCALLTYPE Invoke(IGraphicsCaptureItem*,IInspectable*) override {
        fired=true;
        return S_OK;
    }
};

class LocalEncoding {
    VideoProcessor gpu;
    Encoder encoder;
    unsigned serial=0;
public:
    probe::Cadence completed{60,0,INT64_MAX};

    HRESULT start(ID3D11Device* device,ID3D11DeviceContext* context,SizeInt32 size) {
        auto out=encodedSize(size.Width,size.Height);
        HB_TRY(gpu.open(device,context,60,size.Width,size.Height,out.width,out.height));
        return encoder.open(true,60,device,out.width,out.height);
    }
    HRESULT poll() { return encoder.poll(completed); }
    HRESULT submit(ID3D11Device* device,ID3D11Texture2D* frame) {
        if (encoder.events && !encoder.credits) return S_FALSE;
        ComPtr<ID3D11Texture2D> texture;
        ComPtr<ID3D11VideoProcessorOutputView> view;
        HB_TRY(gpu.surface(device,&texture,&view));
        HB_TRY(gpu.blit(frame,view.Get()));
        ComPtr<IMFMediaBuffer> buffer;
        HB_TRY(MFCreateDXGISurfaceBuffer(__uuidof(ID3D11Texture2D),texture.Get(),0,FALSE,&buffer));
        HB_TRY(buffer->SetCurrentLength(gpu.width*gpu.height*3/2));
        HB_TRY(encoder.push(buffer.Get(),++serial));
        return poll();
    }
};

class Preview {
    ComPtr<IGraphicsCaptureItem> watched;
    ComPtr<Closed> closed;
    EventRegistrationToken cookie{};
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<IDXGISwapChain1> swap;
    ComPtr<dx::Direct3D11::IDirect3DDevice> winrt;
    ComPtr<cap::IDirect3D11CaptureFramePool> pool;
    ComPtr<cap::IGraphicsCaptureSession> session;
    SizeInt32 size{};
    bool requested=false;
    std::unique_ptr<LocalEncoding> encoding;
    void resetEncoding() {
        encoding.reset();
        if (!requested) return;
        auto candidate=std::make_unique<LocalEncoding>();
        if (SUCCEEDED(candidate->start(device.Get(),context.Get(),size)))
            encoding=std::move(candidate);
    }
    HWND canvas = nullptr;
    bool fit() {
        auto rect=previewBounds(size.Width,size.Height);
        return MoveWindow(canvas,rect.x,rect.y,rect.width,rect.height,TRUE);
    }
    static constexpr auto format = dx::DirectXPixelFormat_B8G8R8A8UIntNormalized;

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
    ~Preview() {
        if (watched) watched->remove_Closed(cookie);
        close(session);
        close(pool);
    }

    int64_t encoded() const { return encoding ? int64_t(encoding->completed.samples) : -1; }
    HRESULT start(IGraphicsCaptureItem* item, HWND output,bool encode) {
        closed.Attach(new Closed);
        HB_TRY(item->add_Closed(closed.Get(),&cookie));
        watched=item;
        HB_TRY(item->get_Size(&size));
        if (!supported(size)) return E_INVALIDARG;
        canvas=output;
        if (!fit()) return E_FAIL;
        HB_TRY(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT,nullptr,0,D3D11_SDK_VERSION,&device,nullptr,&context));
        ComPtr<IDXGIDevice> gpu;
        ComPtr<IDXGIAdapter> adapter;
        ComPtr<IDXGIFactory2> factory;
        HB_TRY(device.As(&gpu));
        HB_TRY(gpu->GetAdapter(&adapter));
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
        HB_TRY(pool->CreateCaptureSession(item,&session));
        requested=encode;
        resetEncoding();
        return session->StartCapture();
    }

    HRESULT draw() {
        if (closed->fired) return E_ABORT;
        if (encoding && FAILED(encoding->poll())) encoding.reset();
        ComPtr<cap::IDirect3D11CaptureFrame> frame;
        HB_TRY(pool->TryGetNextFrame(&frame));
        if (!frame) return S_FALSE;
        SizeInt32 current{};
        HB_TRY(frame->get_ContentSize(&current));
        if (!supported(current)) return E_INVALIDARG;
        if (current.Width!=size.Width || current.Height!=size.Height) {
            close(frame);
            size=current;
            resetEncoding();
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
        HB_TRY(swap->GetBuffer(0,IID_PPV_ARGS(&back)));
        context->CopyResource(back.Get(),source.Get());
        if (encoding && FAILED(encoding->submit(device.Get(),source.Get()))) encoding.reset();
        close(frame);
        return swap->Present(0,0);
    }
};
#undef HB_TRY
}
