#include "test.h"
#include "../../macos/FreeRDP/annexb.h"
#include "../../macos/FreeRDP/nv12.h"

static void packet_inputs(void)
{
    const uint8_t input[]={0,0,0,0,1,0x67,0x42, 0,0,1,0x68,0xcb,
                           0,0,0,1,0x09,0xf0, 0,0,1,0x65,0,0,3,1,0,0};
    const uint8_t expected[]={0,0,0,2,0x09,0xf0,0,0,0,5,0x65,0,0,3,1};
    hb_vt_packet p;
    CHECK(hb_vt_parse_annexb(input,sizeof(input),&p));
    CHECK(p.picture); CHECK_EQ_INT(p.sps_size,2); CHECK_EQ_INT(p.pps_size,2);
    CHECK_EQ_INT(p.sps[0],0x67); CHECK_EQ_INT(p.pps[0],0x68);
    CHECK_EQ_INT(p.size,sizeof(expected)); CHECK(memcmp(p.data,expected,sizeof(expected))==0);
    free(p.data);
    const uint8_t header[]={0,0,1,0x67,0x42,0,0,0,1,0x68,0xcb};
    CHECK(hb_vt_parse_annexb(header,sizeof(header),&p));
    CHECK(!p.picture); CHECK_EQ_INT(p.size,0); free(p.data);
    const uint8_t invalid[][9]={
        {0,0,1,0x65,0xaa,0,0,0,1}, /* empty final NAL */
        {0,0,1,0xe5,0xaa,0,0,0,0}, /* forbidden bit */
        {0,0,1,0,0xaa,0,0,0,0}, /* unspecified NAL */
        {0,0,1,0x78,0xaa,0,0,0,0}, /* RTP aggregation is not Annex B */
        {1,0,0,1,0x65,0xaa,0,0,0}, /* junk before start code */
        {0,0,0,2,0x65,0xaa,0,0,0}, /* AVCC is not accepted as Annex B */
        {0,0,0,0,0,0,0,0,0}
    };
    for (size_t i=0;i<sizeof(invalid)/sizeof(invalid[0]);i++) {
        CHECK(!hb_vt_parse_annexb(invalid[i],sizeof(invalid[i]),&p)); CHECK(p.data==NULL);
    }
    CHECK(!hb_vt_parse_annexb(NULL,0,&p));
    CHECK(!hb_vt_parse_annexb(input,32*1024*1024+1,&p));
    for (size_t n=0;n<4;n++) CHECK(!hb_vt_parse_annexb(input,n,&p));
}

static void padded_nv12(unsigned width, unsigned height, hb_vt_i420 *frame)
{
    CVPixelBufferRef image=NULL;
    CHECK_EQ_INT(CVPixelBufferCreate(NULL,width,height,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,NULL,&image),0);
    if (!image) return;
    CHECK_EQ_INT(CVPixelBufferLockBaseAddress(image,0),0);
    uint8_t *y=CVPixelBufferGetBaseAddressOfPlane(image,0), *uv=CVPixelBufferGetBaseAddressOfPlane(image,1);
    size_t ys=CVPixelBufferGetBytesPerRowOfPlane(image,0), cs=CVPixelBufferGetBytesPerRowOfPlane(image,1);
    memset(y,255,ys*height); memset(uv,255,cs*((height+1)/2));
    for (unsigned row=0;row<height;row++)
        for (unsigned col=0;col<width;col++) y[row*ys+col]=(uint8_t)(row*3+col);
    for (unsigned row=0;row<(height+1)/2;row++) {
        for (unsigned col=0;col<(width+1)/2;col++) {
            uv[row*cs+2*col]=(uint8_t)(40+row+col); uv[row*cs+2*col+1]=(uint8_t)(180+row+col);
        }
    }
    CVPixelBufferUnlockBaseAddress(image,0);
    CHECK(hb_vt_copy_nv12(image,width,height,frame));
    uint8_t *allocation=frame->data;
    CHECK(hb_vt_copy_nv12(image,width,height,frame)); CHECK(frame->data==allocation);
    CHECK_EQ_INT(frame->width,width); CHECK_EQ_INT(frame->height,height);
    for (unsigned row=0;row<height;row++) {
        for (unsigned col=0;col<frame->strides[0];col++)
            CHECK_EQ_INT(frame->planes[0][row*frame->strides[0]+col],col<width?row*3+col:0);
    }
    for (unsigned row=0;row<(height+1)/2;row++) {
        for (unsigned col=0;col<frame->strides[1];col++) {
            CHECK_EQ_INT(frame->planes[1][row*frame->strides[1]+col],col<(width+1)/2?40+row+col:0);
            CHECK_EQ_INT(frame->planes[2][row*frame->strides[2]+col],col<(width+1)/2?180+row+col:0);
        }
    }
    CHECK(hb_vt_copy_nv12(image,width-1,height-1,frame));
    CHECK_EQ_INT(frame->width,width-1); CHECK_EQ_INT(frame->height,height-1);
    if (width>16) CHECK(!hb_vt_copy_nv12(image,16,height,frame));
    CVPixelBufferRelease(image);
}

int main(void)
{
    packet_inputs();
    hb_vt_i420 frame={0};
    padded_nv12(18,10,&frame); padded_nv12(10,6,&frame);
    CHECK(!hb_vt_copy_nv12(NULL,0,0,&frame));
    CVPixelBufferRef rgb=NULL;
    CHECK_EQ_INT(CVPixelBufferCreate(NULL,16,16,kCVPixelFormatType_32BGRA,NULL,&rgb),0);
    CHECK(!hb_vt_copy_nv12(rgb,16,16,&frame));
    if (rgb) CVPixelBufferRelease(rgb);
    free(frame.data);
    printf("rd_h264_input: %d checks, %d failures\n",hb_t_checks,hb_t_failures);
    TEST_RETURN();
}
