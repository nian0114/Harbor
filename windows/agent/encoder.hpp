#pragma once
#include <functional>
#include <span>
#include <mfapi.h>
#include <mfidl.h>
#include <mferror.h>
#include <wrl/client.h>
#include "cadence.hpp"
#include <codecapi.h>
#include <icodecapi.h>
#include <d3d10.h>

namespace harbor {
using Microsoft::WRL::ComPtr;
using probe::Cadence;
using probe::Pending;
using probe::ticks;
static int64_t now() {
    static const auto frequency = [] {
        LARGE_INTEGER value{};
        QueryPerformanceFrequency(&value);
        return value.QuadPart;
    }();
    LARGE_INTEGER counter{};
    QueryPerformanceCounter(&counter);
    return counter.QuadPart / frequency * ticks + counter.QuadPart % frequency * ticks / frequency;
}

#define MF_CHECK(call) do { const HRESULT hr_=(call); if (FAILED(hr_)) return hr_; } while (0)
struct Encoder {
    using Sink=std::function<bool(std::span<const uint8_t>,uint64_t,uint64_t,int,bool)>;
    HRESULT setBitrate(unsigned mbps) {
        ComPtr<ICodecAPI> codec;
        MF_CHECK(transform.As(&codec));
        VARIANT value{};
        value.vt=VT_UI4;
        value.ulVal=mbps*1000000;
        return codec->SetValue(&CODECAPI_AVEncCommonMeanBitRate,&value);
    }
    Sink sink;
    HRESULT keyframe() {
        ComPtr<ICodecAPI> codec;
        MF_CHECK(transform.As(&codec));
        VARIANT value{};
        value.vt=VT_UI4;
        value.ulVal=1;
        return codec->SetValue(&CODECAPI_AVEncVideoForceKeyFrame,&value);
    }
    ComPtr<IMFActivate> activation;
    ComPtr<IMFTransform> transform;
    ComPtr<IMFMediaEventGenerator> events;
    ComPtr<IMFDXGIDeviceManager> manager;
    Pending pending;
    probe::SampleClock sampleClock;
    unsigned credits = 0, skipped = 0, unmatched = 0;
    uint64_t bytes = 0;
    int rate = 0;
    HANDLE recording = INVALID_HANDLE_VALUE;
    unsigned recorded = 0;

    HRESULT record(IMFSample* sample) {
        ComPtr<IMFMediaBuffer> buffer;
        MF_CHECK(sample->ConvertToContiguousBuffer(&buffer));
        BYTE* data = nullptr;
        DWORD size = 0, written = 0;
        MF_CHECK(buffer->Lock(&data,nullptr,&size));
        bool annexB = size >= 4 && !data[0] && !data[1] &&
            (data[2] == 1 || (!data[2] && data[3] == 1));
        HRESULT hr = annexB ? S_OK : MF_E_INVALIDMEDIATYPE;
        if (annexB && !WriteFile(recording,data,size,&written,nullptr))
            hr = HRESULT_FROM_WIN32(GetLastError());
        MF_CHECK(buffer->Unlock());
        MF_CHECK(hr);
        if (written != size) return STG_E_WRITEFAULT;
        ++recorded;
        return S_OK;
    }

    ~Encoder() {
        if (recording != INVALID_HANDLE_VALUE) CloseHandle(recording);
        if (transform) transform->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH,0);
        if (activation) activation->ShutdownObject();
    }

    HRESULT open(bool hardware, int hz, ID3D11Device* device=nullptr, UINT width=1920, UINT height=1080) {
        if (!width || !height || width>1920 || height>1080 || ((width|height)&1)) return E_INVALIDARG;
        rate = hz;
        MFT_REGISTER_TYPE_INFO in{MFMediaType_Video,MFVideoFormat_NV12};
        MFT_REGISTER_TYPE_INFO out{MFMediaType_Video,MFVideoFormat_H264};
        IMFActivate** list = nullptr;
        UINT32 count = 0;
        if (hardware && device) {
            // llvm-mingw lacks the Windows SDK MFTEnum2 declaration and MFT_ENUM_ADAPTER_LUID.
            using Enumerate=HRESULT (WINAPI *)(GUID,UINT32,const MFT_REGISTER_TYPE_INFO*,
                const MFT_REGISTER_TYPE_INFO*,IMFAttributes*,IMFActivate***,UINT32*);
            constexpr GUID adapterKey{0x1d39518c,0xe220,0x4da8,{0xa0,0x7f,0xba,0x17,0x25,0x52,0xd6,0xb1}};
            auto mf=GetModuleHandleW(L"mfplat.dll");
            auto enumerate=mf ? reinterpret_cast<Enumerate>(GetProcAddress(mf,"MFTEnum2")) : nullptr;
            if (!enumerate) return HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);
            ComPtr<IDXGIDevice> dxgi;
            ComPtr<IDXGIAdapter> adapter;
            DXGI_ADAPTER_DESC desc{};
            MF_CHECK(device->QueryInterface(IID_PPV_ARGS(&dxgi)));
            MF_CHECK(dxgi->GetAdapter(&adapter));
            MF_CHECK(adapter->GetDesc(&desc));
            ComPtr<IMFAttributes> filter;
            MF_CHECK(MFCreateAttributes(&filter,1));
            MF_CHECK(filter->SetBlob(adapterKey,reinterpret_cast<const BYTE*>(&desc.AdapterLuid),sizeof(LUID)));
            MF_CHECK(enumerate(MFT_CATEGORY_VIDEO_ENCODER,MFT_ENUM_FLAG_HARDWARE,&in,&out,filter.Get(),&list,&count));
        } else {
            MF_CHECK(MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER,
                hardware ? MFT_ENUM_FLAG_HARDWARE : MFT_ENUM_FLAG_SYNCMFT,&in,&out,&list,&count));
        }
        if (count) activation = list[0];
        for (UINT32 i=0;i<count;++i) list[i]->Release();
        CoTaskMemFree(list);
        if (!activation) return MF_E_TOPO_CODEC_NOT_FOUND;
        MF_CHECK(activation->ActivateObject(IID_PPV_ARGS(&transform)));
        ComPtr<IMFAttributes> attributes;
        if (SUCCEEDED(transform->GetAttributes(&attributes))) {
            UINT32 async = 0;
            if (SUCCEEDED(attributes->GetUINT32(MF_TRANSFORM_ASYNC,&async)) && async) {
                MF_CHECK(attributes->SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK,TRUE));
                MF_CHECK(transform.As(&events));
            }
        }
        if (device) {
            UINT32 aware=0;
            if (!attributes || FAILED(attributes->GetUINT32(MF_SA_D3D11_AWARE,&aware)) || !aware)
                return HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);
            ComPtr<ID3D10Multithread> threading;
            MF_CHECK(device->QueryInterface(IID_PPV_ARGS(&threading)));
            threading->SetMultithreadProtected(TRUE);
            UINT token=0;
            MF_CHECK(MFCreateDXGIDeviceManager(&token,&manager));
            MF_CHECK(manager->ResetDevice(device,token));
            MF_CHECK(transform->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,
                reinterpret_cast<ULONG_PTR>(manager.Get())));
        }
        ComPtr<ICodecAPI> codec;
        MF_CHECK(transform.As(&codec));
        VARIANT setting{};
        setting.vt = VT_BOOL;
        setting.boolVal = VARIANT_TRUE;
        MF_CHECK(codec->SetValue(&CODECAPI_AVLowLatencyMode,&setting));
        setting.vt = VT_UI4;
        setting.ulVal = 0;
        MF_CHECK(codec->SetValue(&CODECAPI_AVEncMPVDefaultBPictureCount,&setting));
        for (bool output : {true,false}) {
            ComPtr<IMFMediaType> type;
            MF_CHECK(MFCreateMediaType(&type));
            MF_CHECK(type->SetGUID(MF_MT_MAJOR_TYPE,MFMediaType_Video));
            MF_CHECK(type->SetGUID(MF_MT_SUBTYPE,output ? MFVideoFormat_H264 : MFVideoFormat_NV12));
            MF_CHECK(MFSetAttributeSize(type.Get(),MF_MT_FRAME_SIZE,width,height));
            MF_CHECK(MFSetAttributeRatio(type.Get(),MF_MT_FRAME_RATE,hz,1));
            MF_CHECK(MFSetAttributeRatio(type.Get(),MF_MT_PIXEL_ASPECT_RATIO,1,1));
            MF_CHECK(type->SetUINT32(MF_MT_INTERLACE_MODE,MFVideoInterlace_Progressive));
            MF_CHECK(type->SetUINT32(MF_MT_YUV_MATRIX,MFVideoTransferMatrix_BT709));
            MF_CHECK(type->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE,MFNominalRange_16_235));
            MF_CHECK(type->SetUINT32(MF_MT_VIDEO_PRIMARIES,MFVideoPrimaries_BT709));
            MF_CHECK(type->SetUINT32(MF_MT_TRANSFER_FUNCTION,MFVideoTransFunc_709));
            if (output) {
                MF_CHECK(type->SetUINT32(MF_MT_AVG_BITRATE,hz<=30 ? 15000000 : hz<=60 ? 30000000 : 60000000));
                MF_CHECK(type->SetUINT32(MF_MT_MPEG2_PROFILE,100));
                MF_CHECK(type->SetUINT32(MF_MT_MPEG2_LEVEL,hz<=30 ? 41 : hz<=60 ? 42 : hz<=120 ? 51 : 52));
                MF_CHECK(transform->SetOutputType(0,type.Get(),0));
            } else {
                MF_CHECK(type->SetUINT32(MF_MT_DEFAULT_STRIDE,width));
                MF_CHECK(transform->SetInputType(0,type.Get(),0));
            }
        }
        MF_CHECK(transform->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING,0));
        return transform->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM,0);
    }

    HRESULT push(IMFMediaBuffer* data, uint32_t serial,int64_t captured=0,bool refresh=false,int periods=1) {
        if (events && !credits) { ++skipped; return S_OK; }
        ComPtr<IMFSample> input;
        MF_CHECK(MFCreateSample(&input));
        MF_CHECK(input->AddBuffer(data));
        int64_t pts = sampleClock.at(serial,rate);
        MF_CHECK(input->SetSampleTime(pts));
        MF_CHECK(input->SetSampleDuration(sampleClock.at(serial,rate,periods)-pts));
        HRESULT hr = transform->ProcessInput(0,input.Get(),0);
        if (hr == MF_E_NOTACCEPTING) { ++skipped; return S_OK; }
        MF_CHECK(hr);
        sampleClock.accepted(periods);
        if (events) --credits;
        // MF can return warm-up samples after the sharing sink has been enabled.
        return pending.submit(pts,serial,captured,refresh,bool(sink),rate/periods) ? S_OK : MF_E_BUFFERTOOSMALL;
    }

    HRESULT pull(Cadence& stats) {
        MFT_OUTPUT_STREAM_INFO info{};
        MF_CHECK(transform->GetOutputStreamInfo(0,&info));
        ComPtr<IMFSample> sample;
        if (!(info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES | MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES))) {
            ComPtr<IMFMediaBuffer> buffer;
            MF_CHECK(MFCreateAlignedMemoryBuffer(info.cbSize,info.cbAlignment ? info.cbAlignment-1 : 0,&buffer));
            MF_CHECK(MFCreateSample(&sample));
            MF_CHECK(sample->AddBuffer(buffer.Get()));
        }
        MFT_OUTPUT_DATA_BUFFER output{};
        output.pSample = sample.Get();
        DWORD status = 0;
        HRESULT hr = transform->ProcessOutput(0,1,&output,&status);
        if (output.pEvents) output.pEvents->Release();
        if (!sample && output.pSample) sample.Attach(output.pSample);
        MF_CHECK(hr);
        if (!sample || output.dwStatus & MFT_OUTPUT_DATA_BUFFER_NO_SAMPLE) return E_FAIL;
        LONGLONG pts{};
        DWORD length{};
        MF_CHECK(sample->GetSampleTime(&pts));
        MF_CHECK(sample->GetTotalLength(&length));
        int64_t captured=0;
        bool refresh=false,share=false;
        int tier=0;
        auto serial = pending.take(pts,&captured,&refresh,&share,&tier);
        if (!serial || !length) { ++unmatched; return S_OK; }
        if (recording != INVALID_HANDLE_VALUE) MF_CHECK(record(sample.Get()));
        if (share && sink) {
            auto encoded=now();
            ComPtr<IMFMediaBuffer> buffer;
            MF_CHECK(sample->ConvertToContiguousBuffer(&buffer));
            BYTE* data=nullptr;
            DWORD size=0;
            MF_CHECK(buffer->Lock(&data,nullptr,&size));
            bool ok=captured>=0 && encoded>=captured && sink({data,size},captured*100,encoded*100,tier,refresh);
            MF_CHECK(buffer->Unlock());
            if (!ok) return E_ABORT;
        }
        if (refresh) return S_OK;
        auto before = stats.samples;
        stats.add(serial,now());
        if (stats.samples != before) bytes += length;
        return S_OK;
    }

    HRESULT poll(Cadence& stats) {
        if (!transform) return S_OK;
        for (int i=0;i<64;++i) {
            if (events) {
                ComPtr<IMFMediaEvent> event;
                HRESULT hr = events->GetEvent(MF_EVENT_FLAG_NO_WAIT,&event);
                if (hr == MF_E_NO_EVENTS_AVAILABLE) return S_OK;
                MF_CHECK(hr);
                MediaEventType type{};
                MF_CHECK(event->GetStatus(&hr));
                MF_CHECK(hr);
                MF_CHECK(event->GetType(&type));
                if (type == METransformNeedInput) ++credits;
                if (type != METransformHaveOutput) continue;
            }
            HRESULT hr = pull(stats);
            if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) return S_OK;
            MF_CHECK(hr);
        }
        return S_OK;
    }
};
}
#undef MF_CHECK
