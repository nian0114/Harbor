/* Harbor's decoder-only FreeRDP 3.32.2 VideoToolbox backend.
 * No FFmpeg/OpenH264 dependency; the remaining GDI/YUV conversion is unchanged.
 * Decode runs on the RDP worker and completes before returning to FreeRDP. */
#include "h264.h"
#include "harbor-videotoolbox.h"
#include "annexb.h"
#include "nv12.h"
#include "probe.h"
#include <VideoToolbox/VideoToolbox.h>
#include <CoreVideo/CoreVideo.h>
#include <pthread.h>
#include <freerdp/codec/color.h>


typedef struct {
    VTDecompressionSessionRef session;
    CMVideoFormatDescriptionRef format;
    CVPixelBufferRef image;
    OSStatus output_status;
    uint8_t *sps, *pps;
    size_t sps_size, pps_size;
    hb_vt_i420 frame;
    BOOL hardware;
    BOOL prefer_hardware;
    UINT64 frames;
} hb_vt;

static void vt_drop_session(hb_vt *vt)
{
    if (vt->session) {
        VTDecompressionSessionWaitForAsynchronousFrames(vt->session);
        VTDecompressionSessionInvalidate(vt->session);
        CFRelease(vt->session); vt->session=NULL;
    }
    if (vt->format) { CFRelease(vt->format); vt->format=NULL; }
    vt->hardware=FALSE;
}

static void vt_output(void *context, void *source, OSStatus status,
                      VTDecodeInfoFlags flags, CVImageBufferRef image,
                      CMTime pts, CMTime duration)
{
    (void)source; (void)flags; (void)pts; (void)duration;
    hb_vt *vt=context;
    vt->output_status=status;
    if (vt->image) CVPixelBufferRelease(vt->image);
    vt->image=image ? CVPixelBufferRetain(image) : NULL;
}

static BOOL vt_init(H264_CONTEXT *h264)
{
    if (h264->Compressor) return FALSE;
    hb_vt *vt=calloc(1,sizeof(*vt));
    if (!vt) return FALSE;
    vt->prefer_hardware=h264->hwAccel != 0;
    h264->pSystemData=vt;
    return TRUE;
}

static void vt_uninit(H264_CONTEXT *h264)
{
    hb_vt *vt=h264->pSystemData;
    if (!vt) return;
    vt_drop_session(vt);
    if (vt->image) CVPixelBufferRelease(vt->image);
    free(vt->sps); free(vt->pps); free(vt->frame.data); free(vt);
    h264->pSystemData=NULL;
    memset(h264->pYUVData,0,sizeof(h264->pYUVData));
    memset(h264->iStride,0,sizeof(h264->iStride));
    h264->YUVWidth=0; h264->YUVHeight=0;
}

static BOOL vt_parameters(hb_vt *vt, const hb_vt_packet *p)
{
    BOOL sps=p->sps && (p->sps_size!=vt->sps_size || memcmp(p->sps,vt->sps,p->sps_size));
    BOOL pps=p->pps && (p->pps_size!=vt->pps_size || memcmp(p->pps,vt->pps,p->pps_size));
    uint8_t *new_sps=NULL, *new_pps=NULL;
    if (sps) {
        new_sps=malloc(p->sps_size);
        if (!new_sps) return FALSE;
        memcpy(new_sps,p->sps,p->sps_size);
    }
    if (pps) {
        new_pps=malloc(p->pps_size);
        if (!new_pps) { free(new_sps); return FALSE; }
        memcpy(new_pps,p->pps,p->pps_size);
    }
    if (sps || pps) vt_drop_session(vt);
    if (sps) { free(vt->sps); vt->sps=new_sps; vt->sps_size=p->sps_size; }
    if (pps) { free(vt->pps); vt->pps=new_pps; vt->pps_size=p->pps_size; }
    return TRUE;
}

static BOOL vt_hardware_property(VTDecompressionSessionRef session)
{
    CFTypeRef value=NULL;
    BOOL hardware=FALSE;
    if (VTSessionCopyProperty(session,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                             NULL,&value)==noErr && value) hardware=CFEqual(value,kCFBooleanTrue);
    if (value) CFRelease(value);
    return hardware;
}

static BOOL vt_create_session(H264_CONTEXT *h264, hb_vt *vt)
{
    const uint8_t *parameters[]={vt->sps,vt->pps};
    size_t sizes[]={vt->sps_size,vt->pps_size};
    if (!parameters[0] || !parameters[1]) return FALSE;
    OSStatus status=CMVideoFormatDescriptionCreateFromH264ParameterSets(NULL,2,parameters,sizes,4,&vt->format);
    if (status) return FALSE;
    CMVideoDimensions dim=CMVideoFormatDescriptionGetDimensions(vt->format);
    if (dim.width<=0 || dim.height<=0 || dim.width>VT_MAX_DIMENSION || dim.height>VT_MAX_DIMENSION ||
        (uint64_t)dim.width*dim.height>VT_MAX_PIXELS ||
        (h264->width && (UINT32)dim.width>((h264->width+15u)&~15u)) ||
        (h264->height && (UINT32)dim.height>((h264->height+15u)&~15u))) {
        status=kVTVideoDecoderUnsupportedDataFormatErr; goto fail;
    }
    int32_t pixel_format=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    CFNumberRef number=CFNumberCreate(NULL,kCFNumberSInt32Type,&pixel_format);
    if (!number) goto fail;
    const void *keys[]={kCVPixelBufferPixelFormatTypeKey};
    const void *values[]={number};
    CFDictionaryRef attributes=CFDictionaryCreate(NULL,keys,values,1,
                                                  &kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFRelease(number);
    if (!attributes) goto fail;
    const void *hw_key[]={kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder};
    VTDecompressionOutputCallbackRecord callback={vt_output,vt};
    for (unsigned attempt=0;attempt<(vt->prefer_hardware?2u:1u);attempt++) {
        const void *hw_value[]={vt->prefer_hardware && attempt==0 ? kCFBooleanTrue : kCFBooleanFalse};
        CFDictionaryRef specification=CFDictionaryCreate(NULL,hw_key,hw_value,1,
                                                        &kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
        status=specification ? VTDecompressionSessionCreate(NULL,vt->format,specification,attributes,&callback,&vt->session) : memFullErr;
        if (specification) CFRelease(specification);
        if (!status) break;
        if (vt->session) {
            VTDecompressionSessionInvalidate(vt->session); CFRelease(vt->session); vt->session=NULL;
        }
    }
    CFRelease(attributes);
    if (status) goto fail;
    /* RealTime is a hint; lack of this optional property is not a failure. */
    VTSessionSetProperty(vt->session,kVTDecompressionPropertyKey_RealTime,kCFBooleanTrue);
    vt->hardware=vt_hardware_property(vt->session);
    h264->hwAccel=vt->hardware;
    WLog_Print(h264->log,WLOG_INFO,"VideoToolbox H.264 decoder created (hardware=%s)",vt->hardware?"yes":"no");
    return TRUE;
fail:
    WLog_Print(h264->log,WLOG_WARN,"VideoToolbox H.264 session unavailable (%d)",(int)status);
    vt_drop_session(vt); h264->hwAccel=FALSE; return FALSE;
}

/* Keep planar I420 ownership here, not in FreeRDP's generic context. Pixel
 * buffer rows may be padded. Deinterleave only valid chroma samples and expose
 * real dimensions to FreeRDP's rectangle validation and NEON color converter. */
static BOOL vt_copy_image(H264_CONTEXT *h264, hb_vt *vt)
{
    if (!hb_vt_copy_nv12(vt->image,h264->width,h264->height,&vt->frame)) return FALSE;
    for (size_t i=0;i<3;i++) {
        h264->pYUVData[i]=vt->frame.planes[i];
        h264->iStride[i]=vt->frame.strides[i];
    }
    h264->YUVWidth=vt->frame.width; h264->YUVHeight=vt->frame.height;
    return TRUE;
}

static int vt_decompress(H264_CONTEXT *h264, const BYTE *src, UINT32 size)
{
    hb_vt *vt=h264->pSystemData;
    hb_vt_packet packet;
    if (!vt || !hb_vt_parse_annexb(src,size,&packet)) return -2101;
    int result=-2102;
    CMBlockBufferRef block=NULL;
    CMSampleBufferRef sample=NULL;
    if (!vt_parameters(vt,&packet)) goto done;
    if (!packet.picture) { result=0; goto done; }
    if (!vt->session && !vt_create_session(h264,vt)) goto done;
    OSStatus status=CMBlockBufferCreateWithMemoryBlock(NULL,NULL,packet.size,NULL,NULL,0,packet.size,0,&block);
    if (status) goto done;
    status=CMBlockBufferReplaceDataBytes(packet.data,block,0,packet.size);
    if (status) goto done;
    const size_t sample_size=packet.size;
    status=CMSampleBufferCreateReady(NULL,block,vt->format,1,0,NULL,1,&sample_size,&sample);
    if (status) goto done;
    if (vt->image) { CVPixelBufferRelease(vt->image); vt->image=NULL; }
    vt->output_status=noErr;
    VTDecodeInfoFlags info=0;
    /* RDP access units must produce output immediately. No asynchronous flag
     * and no temporal processing/reordering: there is no display frame queue. */
    status=VTDecompressionSessionDecodeFrame(vt->session,sample,0,NULL,&info);
    if (status || vt->output_status || !vt->image || !vt_copy_image(h264,vt)) {
        WLog_Print(h264->log,WLOG_WARN,"VideoToolbox H.264 decode failed (%d/%d)",(int)status,(int)vt->output_status);
        if (status==kVTInvalidSessionErr || status==kVTVideoDecoderMalfunctionErr ||
            status==kVTVideoDecoderNotAvailableNowErr) vt_drop_session(vt);
        goto done;
    }
    vt->hardware=vt_hardware_property(vt->session);
    h264->hwAccel=vt->hardware;
    vt->frames++; result=1;
done:
    if (sample) CFRelease(sample);
    if (block) CFRelease(block);
    free(packet.data);
    return result;
}

const H264_CONTEXT_SUBSYSTEM g_Subsystem_VideoToolbox={"VideoToolbox",vt_init,vt_uninit,vt_decompress,NULL};

UINT64 freerdp_videotoolbox_frames(const H264_CONTEXT *h264)
{
    if (!h264 || h264->subsystem!=&g_Subsystem_VideoToolbox || !h264->pSystemData) return 0;
    return ((const hb_vt *)h264->pSystemData)->frames;
}

static pthread_once_t probe_once=PTHREAD_ONCE_INIT;
static BOOL probe_ok=FALSE;
static void vt_probe(void)
{
    /* 64x64 solid 0x3366CC, x264 baseline Annex B IDR (no SEI).
     * An actual first-call picture is required; presence of a device is not
     * evidence that the current process can use the video decoder service. */

    H264_CONTEXT *context=h264_context_new(FALSE);
    BYTE pixels[64*64*4]={0};
    const RECTANGLE_16 rect={0,0,64,64};
    if (!context) return;
    if (h264_context_set_option(context,H264_CONTEXT_OPTION_HW_ACCEL,1) &&
        h264_context_reset(context,64,64) &&
        avc420_decompress(context,hb_vt_probe_idr,sizeof(hb_vt_probe_idr),pixels,PIXEL_FORMAT_BGRX32,256,64,64,&rect,1)>0 &&
        freerdp_videotoolbox_frames(context)==1) {
        probe_ok=TRUE;
        for (size_t i=0;i<64*64;i++) {
            if (abs(pixels[i*4]-0xcc)>16 || abs(pixels[i*4+1]-0x66)>16 || abs(pixels[i*4+2]-0x33)>16) {
                probe_ok=FALSE; break;
            }
        }
    }
    h264_context_free(context);
}
BOOL freerdp_videotoolbox_available(void)
{
    pthread_once(&probe_once,vt_probe);
    return probe_ok;
}
