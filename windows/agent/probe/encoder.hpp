#pragma once
#include <mferror.h>
#include <codecapi.h>
#include <icodecapi.h>
#include <d3d10.h>

namespace probe {
struct Encoder {
    ComPtr<IMFActivate> activation;
    ComPtr<IMFTransform> transform;
    ComPtr<IMFMediaEventGenerator> events;
    ComPtr<IMFDXGIDeviceManager> manager;
    Pending pending;
    unsigned credits = 0, skipped = 0, unmatched = 0;
    uint64_t bytes = 0;
    int rate = 0;
    HANDLE recording = INVALID_HANDLE_VALUE;
    unsigned recorded = 0;

    HRESULT record(IMFSample* sample) {
        ComPtr<IMFMediaBuffer> buffer;
        PROBE_CHECK(sample->ConvertToContiguousBuffer(&buffer));
        BYTE* data = nullptr;
        DWORD size = 0, written = 0;
        PROBE_CHECK(buffer->Lock(&data,nullptr,&size));
        bool annexB = size >= 4 && !data[0] && !data[1] &&
            (data[2] == 1 || (!data[2] && data[3] == 1));
        HRESULT hr = annexB ? S_OK : MF_E_INVALIDMEDIATYPE;
        if (annexB && !WriteFile(recording,data,size,&written,nullptr))
            hr = HRESULT_FROM_WIN32(GetLastError());
        PROBE_CHECK(buffer->Unlock());
        PROBE_CHECK(hr);
        if (written != size) return STG_E_WRITEFAULT;
        ++recorded;
        return S_OK;
    }

    ~Encoder() {
        if (recording != INVALID_HANDLE_VALUE) CloseHandle(recording);
        if (transform) transform->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH,0);
        if (activation) activation->ShutdownObject();
    }

    HRESULT open(bool hardware, int hz, ID3D11Device* device=nullptr) {
        rate = hz;
        MFT_REGISTER_TYPE_INFO in{MFMediaType_Video,MFVideoFormat_NV12};
        MFT_REGISTER_TYPE_INFO out{MFMediaType_Video,MFVideoFormat_H264};
        IMFActivate** list = nullptr;
        UINT32 count = 0;
        PROBE_CHECK(MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER,
            hardware ? MFT_ENUM_FLAG_HARDWARE : MFT_ENUM_FLAG_SYNCMFT,&in,&out,&list,&count));
        if (count) activation = list[0];
        for (UINT32 i=0;i<count;++i) list[i]->Release();
        CoTaskMemFree(list);
        if (!activation) return MF_E_TOPO_CODEC_NOT_FOUND;
        PROBE_CHECK(activation->ActivateObject(IID_PPV_ARGS(&transform)));
        ComPtr<IMFAttributes> attributes;
        if (SUCCEEDED(transform->GetAttributes(&attributes))) {
            UINT32 async = 0;
            if (SUCCEEDED(attributes->GetUINT32(MF_TRANSFORM_ASYNC,&async)) && async) {
                PROBE_CHECK(attributes->SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK,TRUE));
                PROBE_CHECK(transform.As(&events));
            }
        }
        if (device) {
            UINT32 aware=0;
            if (!attributes || FAILED(attributes->GetUINT32(MF_SA_D3D11_AWARE,&aware)) || !aware)
                return HRESULT_FROM_WIN32(ERROR_NOT_SUPPORTED);
            ComPtr<ID3D10Multithread> threading;
            PROBE_CHECK(device->QueryInterface(IID_PPV_ARGS(&threading)));
            threading->SetMultithreadProtected(TRUE);
            UINT token=0;
            PROBE_CHECK(MFCreateDXGIDeviceManager(&token,&manager));
            PROBE_CHECK(manager->ResetDevice(device,token));
            PROBE_CHECK(transform->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,
                reinterpret_cast<ULONG_PTR>(manager.Get())));
        }
        ComPtr<ICodecAPI> codec;
        PROBE_CHECK(transform.As(&codec));
        VARIANT setting{};
        setting.vt = VT_BOOL;
        setting.boolVal = VARIANT_TRUE;
        PROBE_CHECK(codec->SetValue(&CODECAPI_AVLowLatencyMode,&setting));
        setting.vt = VT_UI4;
        setting.ulVal = 0;
        PROBE_CHECK(codec->SetValue(&CODECAPI_AVEncMPVDefaultBPictureCount,&setting));
        for (bool output : {true,false}) {
            ComPtr<IMFMediaType> type;
            PROBE_CHECK(MFCreateMediaType(&type));
            PROBE_CHECK(type->SetGUID(MF_MT_MAJOR_TYPE,MFMediaType_Video));
            PROBE_CHECK(type->SetGUID(MF_MT_SUBTYPE,output ? MFVideoFormat_H264 : MFVideoFormat_NV12));
            PROBE_CHECK(MFSetAttributeSize(type.Get(),MF_MT_FRAME_SIZE,width,height));
            PROBE_CHECK(MFSetAttributeRatio(type.Get(),MF_MT_FRAME_RATE,hz,1));
            PROBE_CHECK(MFSetAttributeRatio(type.Get(),MF_MT_PIXEL_ASPECT_RATIO,1,1));
            PROBE_CHECK(type->SetUINT32(MF_MT_INTERLACE_MODE,MFVideoInterlace_Progressive));
            PROBE_CHECK(type->SetUINT32(MF_MT_YUV_MATRIX,MFVideoTransferMatrix_BT709));
            PROBE_CHECK(type->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE,MFNominalRange_16_235));
            PROBE_CHECK(type->SetUINT32(MF_MT_VIDEO_PRIMARIES,MFVideoPrimaries_BT709));
            PROBE_CHECK(type->SetUINT32(MF_MT_TRANSFER_FUNCTION,MFVideoTransFunc_709));
            if (output) {
                PROBE_CHECK(type->SetUINT32(MF_MT_AVG_BITRATE,hz<=30 ? 15000000 : hz<=60 ? 30000000 : 60000000));
                PROBE_CHECK(type->SetUINT32(MF_MT_MPEG2_PROFILE,100));
                PROBE_CHECK(type->SetUINT32(MF_MT_MPEG2_LEVEL,hz<=30 ? 41 : hz<=60 ? 42 : hz<=120 ? 51 : 52));
                PROBE_CHECK(transform->SetOutputType(0,type.Get(),0));
            } else {
                PROBE_CHECK(type->SetUINT32(MF_MT_DEFAULT_STRIDE,width));
                PROBE_CHECK(transform->SetInputType(0,type.Get(),0));
            }
        }
        PROBE_CHECK(transform->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING,0));
        return transform->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM,0);
    }

    HRESULT push(IMFMediaBuffer* data, uint32_t serial) {
        if (events && !credits) { ++skipped; return S_OK; }
        ComPtr<IMFSample> input;
        PROBE_CHECK(MFCreateSample(&input));
        PROBE_CHECK(input->AddBuffer(data));
        int64_t pts = (serial-1)*ticks/rate;
        PROBE_CHECK(input->SetSampleTime(pts));
        PROBE_CHECK(input->SetSampleDuration(serial*ticks/rate-pts));
        HRESULT hr = transform->ProcessInput(0,input.Get(),0);
        if (hr == MF_E_NOTACCEPTING) { ++skipped; return S_OK; }
        PROBE_CHECK(hr);
        if (events) --credits;
        return pending.submit(pts,serial) ? S_OK : MF_E_BUFFERTOOSMALL;
    }

    HRESULT pull(Cadence& stats) {
        MFT_OUTPUT_STREAM_INFO info{};
        PROBE_CHECK(transform->GetOutputStreamInfo(0,&info));
        ComPtr<IMFSample> sample;
        if (!(info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES | MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES))) {
            ComPtr<IMFMediaBuffer> buffer;
            PROBE_CHECK(MFCreateAlignedMemoryBuffer(info.cbSize,info.cbAlignment ? info.cbAlignment-1 : 0,&buffer));
            PROBE_CHECK(MFCreateSample(&sample));
            PROBE_CHECK(sample->AddBuffer(buffer.Get()));
        }
        MFT_OUTPUT_DATA_BUFFER output{};
        output.pSample = sample.Get();
        DWORD status = 0;
        HRESULT hr = transform->ProcessOutput(0,1,&output,&status);
        if (output.pEvents) output.pEvents->Release();
        if (!sample && output.pSample) sample.Attach(output.pSample);
        PROBE_CHECK(hr);
        if (!sample || output.dwStatus & MFT_OUTPUT_DATA_BUFFER_NO_SAMPLE) return E_FAIL;
        LONGLONG pts{};
        DWORD length{};
        PROBE_CHECK(sample->GetSampleTime(&pts));
        PROBE_CHECK(sample->GetTotalLength(&length));
        auto serial = pending.take(pts);
        if (!serial || !length) { ++unmatched; return S_OK; }
        if (recording != INVALID_HANDLE_VALUE) PROBE_CHECK(record(sample.Get()));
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
                PROBE_CHECK(hr);
                MediaEventType type{};
                PROBE_CHECK(event->GetStatus(&hr));
                PROBE_CHECK(hr);
                PROBE_CHECK(event->GetType(&type));
                if (type == METransformNeedInput) ++credits;
                if (type != METransformHaveOutput) continue;
            }
            HRESULT hr = pull(stats);
            if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) return S_OK;
            PROBE_CHECK(hr);
        }
        return S_OK;
    }
};
}
