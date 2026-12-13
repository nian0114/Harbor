#pragma once
#include "video_processor.hpp"
#include "encoder.hpp"
#include <string>
#define CONV_CHECK(expr) do { HRESULT hr_=(expr); if (FAILED(hr_)) return hr_; } while (0)
namespace probe {
using harbor::now;
struct ProcessCPU {
    int64_t time = 0;
    uint64_t used = 0;

    void sample(HANDLE process = GetCurrentProcess()) {
        FILETIME created{}, ended{}, kernel{}, user{};
        if (GetProcessTimes(process,&created,&ended,&kernel,&user)) {
            auto value = [](FILETIME t) { return (uint64_t(t.dwHighDateTime)<<32) | t.dwLowDateTime; };
            used = value(kernel)+value(user);
            time = now();
        }
    }
    std::string percent(const ProcessCPU& base) const {
        if (!base.time || time <= base.time || used < base.used) return "null";
        return std::to_string(100.0*(used-base.used)/(time-base.time));
    }
};

struct Conversion {
    harbor::VideoProcessor gpu;
    ComPtr<ID3D11VideoProcessorOutputView> view;
    ComPtr<ID3D11Texture2D> output, readback;
    ComPtr<ID3D11Device> device;
    bool direct = false;
    HRESULT open(ID3D11Device* source,ID3D11DeviceContext* context,UINT hz,bool dxgi,
                 UINT sw=width,UINT sh=height,UINT w=width,UINT h=height) {
        device=source;
        direct=dxgi;
        CONV_CHECK(gpu.open(source,context,hz,sw,sh,w,h));
        if (direct) return S_OK;
        CONV_CHECK(gpu.surface(source,&output,&view));
        D3D11_TEXTURE2D_DESC desc{};
        output->GetDesc(&desc);
        desc.BindFlags = 0;
        desc.Usage = D3D11_USAGE_STAGING;
        desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        return device->CreateTexture2D(&desc,nullptr,&readback);
    }

    HRESULT convert(ID3D11DeviceContext* context, ID3D11Texture2D* frame, IMFMediaBuffer** result) {
        if (direct) {
            ComPtr<ID3D11Texture2D> texture;
            ComPtr<ID3D11VideoProcessorOutputView> target;
            CONV_CHECK(gpu.surface(device.Get(),&texture,&target));
            CONV_CHECK(gpu.blit(frame,target.Get()));
            CONV_CHECK(MFCreateDXGISurfaceBuffer(__uuidof(ID3D11Texture2D),texture.Get(),0,FALSE,result));
            return (*result)->SetCurrentLength(gpu.width*gpu.height*3/2);
        }
        CONV_CHECK(gpu.blit(frame,view.Get()));
        context->CopyResource(readback.Get(),output.Get());
        const DWORD bytes = gpu.width*gpu.height*3/2;
        ComPtr<IMFMediaBuffer> buffer;
        CONV_CHECK(MFCreateMemoryBuffer(bytes,&buffer));
        D3D11_MAPPED_SUBRESOURCE data{};
        CONV_CHECK(context->Map(readback.Get(),0,D3D11_MAP_READ,0,&data));
        BYTE* dest = nullptr;
        HRESULT hr = buffer->Lock(&dest,nullptr,nullptr);
        if (SUCCEEDED(hr)) {
            bool ok = packNV12(dest,bytes,static_cast<BYTE*>(data.pData),data.RowPitch,gpu.width,gpu.height);
            hr = buffer->Unlock();
            if (!ok) hr = E_INVALIDARG;
        }
        context->Unmap(readback.Get(),0);
        CONV_CHECK(hr);
        CONV_CHECK(buffer->SetCurrentLength(bytes));
        *result = buffer.Detach();
        return S_OK;
    }
};
}
#undef CONV_CHECK
