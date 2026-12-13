#pragma once
#include "tone_map.hpp"
#include <d3d11.h>
#include <d3dcompiler.h>
#include <wrl/client.h>

namespace harbor {
using Microsoft::WRL::ComPtr;
class HDRConverter {
    ComPtr<ID3D11VertexShader> vertex;
    ComPtr<ID3D11PixelShader> pixel;
    ComPtr<ID3D11Texture2D> input, output;
    ComPtr<ID3D11ShaderResourceView> view;
    ComPtr<ID3D11RenderTargetView> target;
    UINT width=0,height=0;

    bool resize(ID3D11Device* device,UINT w,UINT h) {
        width=height=0;
        D3D11_TEXTURE2D_DESC desc{};
        desc.Width=w;
        desc.Height=h;
        desc.MipLevels=desc.ArraySize=desc.SampleDesc.Count=1;
        desc.Format=DXGI_FORMAT_R16G16B16A16_FLOAT;
        desc.BindFlags=D3D11_BIND_SHADER_RESOURCE;
        if (FAILED(device->CreateTexture2D(&desc,nullptr,&input)) ||
            FAILED(device->CreateShaderResourceView(input.Get(),nullptr,&view))) return false;
        desc.Format=DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.BindFlags=D3D11_BIND_RENDER_TARGET;
        if (FAILED(device->CreateTexture2D(&desc,nullptr,&output)) ||
            FAILED(device->CreateRenderTargetView(output.Get(),nullptr,&target))) return false;
        width=w;
        height=h;
        return true;
    }
public:
    bool open(ID3D11Device* device,UINT w,UINT h) {
        ComPtr<ID3DBlob> vs,ps;
        static const auto compiler=LoadLibraryExW(L"d3dcompiler_47.dll",nullptr,LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (!compiler) return false;
        static const auto build=reinterpret_cast<decltype(&D3DCompile)>(GetProcAddress(compiler,"D3DCompile"));
        if (!build) return false;
        auto compile=[](const char* entry,const char* profile,ID3DBlob** blob) {
            return build(toneShader,sizeof(toneShader)-1,nullptr,nullptr,nullptr,
                              entry,profile,D3DCOMPILE_OPTIMIZATION_LEVEL3,0,blob,nullptr);
        };
        return SUCCEEDED(compile("vertex","vs_4_0",&vs)) &&
               SUCCEEDED(compile("pixel","ps_4_0",&ps)) &&
               SUCCEEDED(device->CreateVertexShader(vs->GetBufferPointer(),vs->GetBufferSize(),nullptr,&vertex)) &&
               SUCCEEDED(device->CreatePixelShader(ps->GetBufferPointer(),ps->GetBufferSize(),nullptr,&pixel)) &&
               resize(device,w,h);
    }

    ID3D11Texture2D* convert(ID3D11Device* device,ID3D11DeviceContext* context,ID3D11Texture2D* source) {
        D3D11_TEXTURE2D_DESC desc{};
        source->GetDesc(&desc);
        if (desc.Format!=DXGI_FORMAT_R16G16B16A16_FLOAT ||
            ((desc.Width!=width || desc.Height!=height) && !resize(device,desc.Width,desc.Height))) return nullptr;
        // Capture pool textures need not support shader resource views.
        context->CopyResource(input.Get(),source);
        D3D11_VIEWPORT viewport{0,0,float(width),float(height),0,1};
        context->RSSetViewports(1,&viewport);
        context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        context->VSSetShader(vertex.Get(),nullptr,0);
        context->PSSetShader(pixel.Get(),nullptr,0);
        context->PSSetShaderResources(0,1,view.GetAddressOf());
        context->OMSetRenderTargets(1,target.GetAddressOf(),nullptr);
        context->Draw(3,0);
        ID3D11ShaderResourceView* empty=nullptr;
        context->PSSetShaderResources(0,1,&empty);
        context->OMSetRenderTargets(0,nullptr,nullptr);
        return output.Get();
    }
};
}
