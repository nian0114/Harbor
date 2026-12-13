#pragma once
#include <d3d11.h>
#include <wrl/client.h>

namespace harbor {
using Microsoft::WRL::ComPtr;
#define GPU_CHECK(call) do { const HRESULT hr_=(call); if (FAILED(hr_)) return hr_; } while (0)
struct VideoProcessor {
    ComPtr<ID3D11VideoDevice> video;
    ComPtr<ID3D11VideoContext> processorContext;
    ComPtr<ID3D11VideoProcessorEnumerator> formats;
    ComPtr<ID3D11VideoProcessor> processor;
    UINT width=0,height=0;

    HRESULT open(ID3D11Device* device, ID3D11DeviceContext* context, UINT hz,UINT sourceWidth,UINT sourceHeight,UINT w,UINT h) {
        if (!w || !h || !sourceWidth || !sourceHeight || (w|h)&1) return E_INVALIDARG;
        width=w; height=h;
        GPU_CHECK(device->QueryInterface(IID_PPV_ARGS(&video)));
        GPU_CHECK(context->QueryInterface(IID_PPV_ARGS(&processorContext)));
        D3D11_VIDEO_PROCESSOR_CONTENT_DESC content{};
        content.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
        content.InputWidth = sourceWidth;
        content.OutputWidth = width;
        content.InputHeight = sourceHeight;
        content.OutputHeight = height;
        content.InputFrameRate = content.OutputFrameRate = {hz,1};
        content.Usage = D3D11_VIDEO_USAGE_PLAYBACK_NORMAL;
        GPU_CHECK(video->CreateVideoProcessorEnumerator(&content,&formats));
        GPU_CHECK(video->CreateVideoProcessor(formats.Get(),0,&processor));
        D3D11_VIDEO_PROCESSOR_COLOR_SPACE rgb{}, yuv{};
        rgb.Nominal_Range = 2; // Full RGB
        yuv.YCbCr_Matrix = 1; // BT.709
        yuv.Nominal_Range = 1; // Studio range
        processorContext->VideoProcessorSetStreamColorSpace(processor.Get(),0,&rgb);
        processorContext->VideoProcessorSetOutputColorSpace(processor.Get(),&yuv);
        processorContext->VideoProcessorSetStreamAutoProcessingMode(processor.Get(),0,FALSE);
        return S_OK;
    }

    HRESULT surface(ID3D11Device* device,ID3D11Texture2D** output,ID3D11VideoProcessorOutputView** view) {
        D3D11_TEXTURE2D_DESC desc{};
        desc.Width = width;
        desc.Height = height;
        desc.Format = DXGI_FORMAT_NV12;
        desc.ArraySize = desc.MipLevels = desc.SampleDesc.Count = 1;
        desc.BindFlags = D3D11_BIND_RENDER_TARGET;
        GPU_CHECK(device->CreateTexture2D(&desc,nullptr,output));
        D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC out{};
        out.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
        GPU_CHECK(video->CreateVideoProcessorOutputView(*output,formats.Get(),&out,view));
        return S_OK;
    }

    HRESULT blit(ID3D11Texture2D* frame,ID3D11VideoProcessorOutputView* view) {
        D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC desc{};
        desc.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
        ComPtr<ID3D11VideoProcessorInputView> input;
        GPU_CHECK(video->CreateVideoProcessorInputView(frame,formats.Get(),&desc,&input));
        D3D11_VIDEO_PROCESSOR_STREAM stream{};
        stream.Enable = TRUE;
        stream.pInputSurface = input.Get();
        GPU_CHECK(processorContext->VideoProcessorBlt(processor.Get(),view,0,1,&stream));
        return S_OK;
    }
};
#undef GPU_CHECK
}
