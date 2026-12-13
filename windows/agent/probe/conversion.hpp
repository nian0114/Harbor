#pragma once

namespace probe {
struct Conversion {
    ComPtr<ID3D11VideoDevice> video;
    ComPtr<ID3D11VideoContext> processorContext;
    ComPtr<ID3D11VideoProcessorEnumerator> formats;
    ComPtr<ID3D11VideoProcessor> processor;
    ComPtr<ID3D11VideoProcessorOutputView> view;
    ComPtr<ID3D11Texture2D> output, readback;

    HRESULT open(ID3D11Device* device, ID3D11DeviceContext* context, UINT hz) {
        PROBE_CHECK(device->QueryInterface(IID_PPV_ARGS(&video)));
        PROBE_CHECK(context->QueryInterface(IID_PPV_ARGS(&processorContext)));
        D3D11_VIDEO_PROCESSOR_CONTENT_DESC content{};
        content.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
        content.InputWidth = content.OutputWidth = width;
        content.InputHeight = content.OutputHeight = height;
        content.InputFrameRate = content.OutputFrameRate = {hz,1};
        content.Usage = D3D11_VIDEO_USAGE_PLAYBACK_NORMAL;
        PROBE_CHECK(video->CreateVideoProcessorEnumerator(&content,&formats));
        PROBE_CHECK(video->CreateVideoProcessor(formats.Get(),0,&processor));
        D3D11_VIDEO_PROCESSOR_COLOR_SPACE rgb{}, yuv{};
        rgb.Nominal_Range = 2; // Full RGB
        yuv.YCbCr_Matrix = 1; // BT.709
        yuv.Nominal_Range = 1; // Studio range
        processorContext->VideoProcessorSetStreamColorSpace(processor.Get(),0,&rgb);
        processorContext->VideoProcessorSetOutputColorSpace(processor.Get(),&yuv);
        processorContext->VideoProcessorSetStreamAutoProcessingMode(processor.Get(),0,FALSE);
        D3D11_TEXTURE2D_DESC desc{};
        desc.Width = width;
        desc.Height = height;
        desc.Format = DXGI_FORMAT_NV12;
        desc.ArraySize = desc.MipLevels = desc.SampleDesc.Count = 1;
        desc.BindFlags = D3D11_BIND_RENDER_TARGET;
        PROBE_CHECK(device->CreateTexture2D(&desc,nullptr,&output));
        D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC out{};
        out.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
        PROBE_CHECK(video->CreateVideoProcessorOutputView(output.Get(),formats.Get(),&out,&view));
        desc.BindFlags = 0;
        desc.Usage = D3D11_USAGE_STAGING;
        desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        return device->CreateTexture2D(&desc,nullptr,&readback);
    }

    HRESULT convert(ID3D11DeviceContext* context, ID3D11Texture2D* frame, IMFMediaBuffer** result) {
        D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC desc{};
        desc.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
        ComPtr<ID3D11VideoProcessorInputView> input;
        PROBE_CHECK(video->CreateVideoProcessorInputView(frame,formats.Get(),&desc,&input));
        D3D11_VIDEO_PROCESSOR_STREAM stream{};
        stream.Enable = TRUE;
        stream.pInputSurface = input.Get();
        PROBE_CHECK(processorContext->VideoProcessorBlt(processor.Get(),view.Get(),0,1,&stream));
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
