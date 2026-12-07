#ifndef HARBOR_VT_NV12_H
#define HARBOR_VT_NV12_H
#include <CoreVideo/CoreVideo.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define VT_MAX_DIMENSION 16384
#define VT_MAX_PIXELS (64ULL*1024*1024)
typedef struct {
    uint8_t *data, *planes[3];
    size_t capacity;
    uint32_t strides[3], width, height;
} hb_vt_i420;

static bool hb_vt_copy_nv12(CVPixelBufferRef image, uint32_t max_width,
                            uint32_t max_height, hb_vt_i420 *frame)
{
    if (!image) return false;
    size_t width=CVPixelBufferGetWidth(image), height=CVPixelBufferGetHeight(image);
    if (!width || !height || width>VT_MAX_DIMENSION || height>VT_MAX_DIMENSION || width*height>VT_MAX_PIXELS ||
        (max_width && width>((max_width+15u)&~15u)) ||
        (max_height && height>((max_height+15u)&~15u)) ||
        CVPixelBufferGetPixelFormatType(image)!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
        CVPixelBufferGetPlaneCount(image)!=2) return false;
    /* Encoders may pad a 1080-line desktop to 1088 coded lines. Crop only the
     * right/bottom macroblock padding, never expose it as desktop pixels. */
    if (max_width && width>max_width) width=max_width;
    if (max_height && height>max_height) height=max_height;
    size_t cw=(width+1)/2, ch=(height+1)/2;
    size_t ys=(width+15)&~15ULL, cs=(cw+15)&~15ULL;
    size_t size=ys*height+2*cs*ch;
    bool clear=size!=frame->capacity || frame->width!=width || frame->height!=height;
    if (size!=frame->capacity) {
        uint8_t *planes=realloc(frame->data,size);
        if (!planes) return false;
        frame->data=planes; frame->capacity=size;
    }
    if (CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly)) return false;
    bool ok=false;
    const uint8_t *y=CVPixelBufferGetBaseAddressOfPlane(image,0);
    const uint8_t *uv=CVPixelBufferGetBaseAddressOfPlane(image,1);
    size_t y_stride=CVPixelBufferGetBytesPerRowOfPlane(image,0);
    size_t uv_stride=CVPixelBufferGetBytesPerRowOfPlane(image,1);
    if (!y || !uv || y_stride<width || uv_stride<cw*2 ||
        CVPixelBufferGetHeightOfPlane(image,0)<height || CVPixelBufferGetHeightOfPlane(image,1)<ch) goto done;
    uint8_t *u=frame->data+ys*height, *v=u+cs*ch;
    if (clear) memset(frame->data,0,size);
    for (size_t row=0;row<height;row++) memcpy(frame->data+row*ys,y+row*y_stride,width);
    for (size_t row=0;row<ch;row++) {
        for (size_t x=0;x<cw;x++) {
            u[row*cs+x]=uv[row*uv_stride+x*2]; v[row*cs+x]=uv[row*uv_stride+x*2+1];
        }
    }
    frame->planes[0]=frame->data; frame->planes[1]=u; frame->planes[2]=v;
    frame->strides[0]=(uint32_t)ys; frame->strides[1]=(uint32_t)cs; frame->strides[2]=(uint32_t)cs;
    frame->width=(uint32_t)width; frame->height=(uint32_t)height;
    ok=true;
done:
    CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly);
    return ok;
}
#endif
