#pragma once
#include "color_reference.hpp"
#include "../hdr.hpp"
#include "../video_processor.hpp"

namespace probe {
using Microsoft::WRL::ComPtr;

inline HRESULT readColor(ID3D11Device* device,ID3D11DeviceContext* context,
                         ID3D11Texture2D* texture,Channels& result) {
    D3D11_TEXTURE2D_DESC desc{};
    texture->GetDesc(&desc);
    desc.Usage=D3D11_USAGE_STAGING;
    desc.BindFlags=desc.MiscFlags=0;
    desc.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
    ComPtr<ID3D11Texture2D> staging;
    HRESULT hr=device->CreateTexture2D(&desc,nullptr,&staging);
    if (FAILED(hr)) return hr;
    context->CopyResource(staging.Get(),texture);
    D3D11_MAPPED_SUBRESOURCE map{};
    hr=context->Map(staging.Get(),0,D3D11_MAP_READ,0,&map);
    if (FAILED(hr)) return hr;
    auto bytes=static_cast<const BYTE*>(map.pData);
    const UINT x=desc.Width/2,y=desc.Height/2;
    if (desc.Format==DXGI_FORMAT_NV12) {
        auto uv=bytes+(desc.Height+y/2)*map.RowPitch+(x&~1u);
        result={bytes[y*map.RowPitch+x],uv[0],uv[1]};
    } else {
        auto pixel=bytes+y*map.RowPitch+x*4;
        result={pixel[2],pixel[1],pixel[0]};
    }
    context->Unmap(staging.Get(),0);
    return S_OK;
}

inline int colorTest() {
    auto fail=[](const char* stage,HRESULT hr) {
        std::printf("{\"colorTest\":false,\"stage\":\"%s\",\"hresult\":%ld}\n",stage,hr);
        return 1;
    };
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    HRESULT hr=D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,
        D3D11_CREATE_DEVICE_BGRA_SUPPORT,nullptr,0,D3D11_SDK_VERSION,&device,nullptr,&context);
    if (FAILED(hr)) return fail("device",hr);
    constexpr UINT width=1920,height=1080;
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width=width;
    desc.Height=height;
    desc.MipLevels=desc.ArraySize=desc.SampleDesc.Count=1;
    desc.Format=DXGI_FORMAT_R16G16B16A16_FLOAT;
    desc.BindFlags=D3D11_BIND_RENDER_TARGET;
    ComPtr<ID3D11Texture2D> input,nv12;
    ComPtr<ID3D11RenderTargetView> patch;
    hr=device->CreateTexture2D(&desc,nullptr,&input);
    if (FAILED(hr)) return fail("floatTexture",hr);
    hr=device->CreateRenderTargetView(input.Get(),nullptr,&patch);
    if (FAILED(hr)) return fail("floatView",hr);
    harbor::HDRConverter hdr;
    if (!hdr.open(device.Get(),width,height)) return fail("toneMap",E_FAIL);
    harbor::VideoProcessor processor;
    hr=processor.open(device.Get(),context.Get(),60,width,height,width,height);
    if (FAILED(hr)) return fail("processor",hr);
    ComPtr<ID3D11VideoProcessorOutputView> view;
    hr=processor.surface(device.Get(),&nv12,&view);
    if (FAILED(hr)) return fail("nv12",hr);
    struct Sample { Channels rgb,yuv; };
    Sample samples[std::size(patches)]{};
    for (size_t i=0;i<std::size(patches);++i) {
        context->ClearRenderTargetView(patch.Get(),patches[i].linear.data());
        auto frame=hdr.convert(device.Get(),context.Get(),input.Get());
        if (!frame) return fail("convert",E_FAIL);
        hr=readColor(device.Get(),context.Get(),frame,samples[i].rgb);
        if (FAILED(hr)) return fail("rgbRead",hr);
        hr=processor.blit(frame,view.Get());
        if (FAILED(hr)) return fail("blit",hr);
        hr=readColor(device.Get(),context.Get(),nv12.Get(),samples[i].yuv);
        if (FAILED(hr)) return fail("yuvRead",hr);
    }
    bool pass=true;
    std::printf("{\"patches\":[");
    for (size_t i=0;i<std::size(patches);++i) {
        const auto& [rgb,yuv]=samples[i];
        const int rgbError=channelError(rgb,patches[i].rgb);
        const int yuvError=channelError(yuv,studio709(rgb));
        pass=pass && rgbError<=2 && yuvError<=2;
        std::printf("%s{\"name\":\"%s\",\"rgb\":[%d,%d,%d],\"yuv\":[%d,%d,%d],"
                    "\"rgbError\":%d,\"yuvError\":%d}",i?",":"",patches[i].name,
                    rgb[0],rgb[1],rgb[2],yuv[0],yuv[1],yuv[2],rgbError,yuvError);
    }
    std::printf("],\"colorTest\":%s}\n",pass?"true":"false");
    return pass?0:1;
}
}
