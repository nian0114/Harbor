#pragma once
#include "../video_processor.hpp"
namespace probe {
struct Conversion {
    harbor::VideoProcessor gpu;
    ComPtr<ID3D11VideoProcessorOutputView> view;
    ComPtr<ID3D11Texture2D> output, readback;
    ComPtr<ID3D11Device> device;
    bool direct = false;
    HRESULT open(ID3D11Device* source,ID3D11DeviceContext* context,UINT hz,bool dxgi) {
        device=source;
        direct=dxgi;
        PROBE_CHECK(gpu.open(source,context,hz,width,height,width,height));
        if (direct) return S_OK;
        PROBE_CHECK(gpu.surface(source,&output,&view));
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
            PROBE_CHECK(gpu.surface(device.Get(),&texture,&target));
            PROBE_CHECK(gpu.blit(frame,target.Get()));
            PROBE_CHECK(MFCreateDXGISurfaceBuffer(__uuidof(ID3D11Texture2D),texture.Get(),0,FALSE,result));
            return (*result)->SetCurrentLength(width*height*3/2);
        }
        PROBE_CHECK(gpu.blit(frame,view.Get()));
        context->CopyResource(readback.Get(),output.Get());
        constexpr DWORD bytes = width*height*3/2;
        ComPtr<IMFMediaBuffer> buffer;
        PROBE_CHECK(MFCreateMemoryBuffer(bytes,&buffer));
        D3D11_MAPPED_SUBRESOURCE data{};
        PROBE_CHECK(context->Map(readback.Get(),0,D3D11_MAP_READ,0,&data));
        BYTE* dest = nullptr;
        HRESULT hr = buffer->Lock(&dest,nullptr,nullptr);
        if (SUCCEEDED(hr)) {
            bool ok = packNV12(dest,bytes,static_cast<BYTE*>(data.pData),data.RowPitch);
            hr = buffer->Unlock();
            if (!ok) hr = E_INVALIDARG;
        }
        context->Unmap(readback.Get(),0);
        PROBE_CHECK(hr);
        PROBE_CHECK(buffer->SetCurrentLength(bytes));
        *result = buffer.Detach();
        return S_OK;
    }
};
}
