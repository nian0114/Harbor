#include "test.h"
#include <freerdp/config.h>
#if defined(WITH_VIDEOTOOLBOX)
#include <freerdp/codec/harbor-videotoolbox.h>
#include <freerdp/codec/color.h>
#include "../../macos/FreeRDP/probe.h"
#include <stdlib.h>

static BOOL picture(BOOL hardware)
{
    H264_CONTEXT *context=h264_context_new(FALSE); CHECK(context!=NULL);
    if (!context) return FALSE;
    CHECK(h264_context_set_option(context,H264_CONTEXT_OPTION_HW_ACCEL,hardware));
    CHECK(h264_context_reset(context,64,64));
    BYTE pixels[64*64*4]; memset(pixels,0x11,sizeof(pixels));
    const RECTANGLE_16 rect={7,9,29,35};
    CHECK(avc420_decompress(context,hb_vt_probe_idr,sizeof(hb_vt_probe_idr),pixels,
                           PIXEL_FORMAT_BGRX32,256,64,64,&rect,1)>0);
    CHECK_EQ_INT(freerdp_videotoolbox_frames(context),1);
    for (unsigned y=0;y<64;y++) {
        for (unsigned x=0;x<64;x++) {
            BYTE *pixel=pixels+y*256+x*4;
            if (x>=7 && x<29 && y>=9 && y<35) {
                CHECK(abs(pixel[0]-0xcc)<=16); CHECK(abs(pixel[1]-0x66)<=16); CHECK(abs(pixel[2]-0x33)<=16);
            } else for (int c=0;c<4;c++) CHECK_EQ_INT(pixel[c],0x11);
        }
    }
    BOOL actual_hardware=h264_context_get_option(context,H264_CONTEXT_OPTION_HW_ACCEL)!=0;
    printf("  actual hardware=%u, decoded pictures=%llu\n",
           h264_context_get_option(context,H264_CONTEXT_OPTION_HW_ACCEL),
           (unsigned long long)freerdp_videotoolbox_frames(context));
    /* Repeated parameter sets must not destroy the session; resetting must
     * cleanly release its output and decode the next IDR without a frame lag. */
    CHECK(avc420_decompress(context,hb_vt_probe_idr,sizeof(hb_vt_probe_idr),pixels,
                           PIXEL_FORMAT_BGRX32,256,64,64,&rect,1)>0);
    CHECK_EQ_INT(freerdp_videotoolbox_frames(context),2);
    CHECK(h264_context_reset(context,64,64));
    CHECK_EQ_INT(freerdp_videotoolbox_frames(context),0);
    CHECK(avc420_decompress(context,hb_vt_probe_idr,sizeof(hb_vt_probe_idr),pixels,
                           PIXEL_FORMAT_BGRX32,256,64,64,&rect,1)>0);
    CHECK_EQ_INT(freerdp_videotoolbox_frames(context),1);
    h264_context_free(context);
    return actual_hardware;
}
#endif
int main(int argc, char **argv)
{
#if defined(WITH_VIDEOTOOLBOX)
    if (!freerdp_videotoolbox_available()) {
        fprintf(stderr,"VideoToolbox first-picture probe failed; Harbor must not advertise AVC in this process.\n");
        return 77;
    }
    BOOL hardware=picture(TRUE);
    if (argc>1 && strcmp(argv[1],"--hardware")==0) {
        if (!hb_t_failures && !hardware) {
            fprintf(stderr,"Pictures decoded in software; hardware decoding was not verified.\n");
            return 77;
        }
    } else picture(FALSE);
    printf("rd_h264_decode: %d checks, %d failures\n",hb_t_checks,hb_t_failures);
    TEST_RETURN();
#else
    (void)argc; (void)argv;
    fprintf(stderr,"This SDK has no native VideoToolbox backend.\n");
    return 77;
#endif
}
