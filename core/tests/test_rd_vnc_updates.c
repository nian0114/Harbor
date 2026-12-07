/* Exercise the real libvncclient update callback without a daemon. */
#include "../src/rd_vnc.c"
#include "test.h"

static void low_depth_updates(int bits)
{
    hb_rd rd = {0};
    pthread_mutex_init(&rd.fb_mu, NULL); pthread_mutex_init(&rd.ev_mu, NULL);
    int events[2]; CHECK(pipe(events) == 0);
    rd.ev_r=events[0]; rd.ev_w=events[1];
    fcntl(rd.ev_r,F_SETFL,O_NONBLOCK); fcntl(rd.ev_w,F_SETFL,O_NONBLOCK);
    rd_vnc be = {0}; rd.be=&be;
    rfbClient *client=rfbGetClient(8,3,4); CHECK(client != NULL);
    if (!client) return;
    client->width=256; client->height=128;
    client->format.bitsPerPixel=bits; client->format.depth=bits;
    client->format.bigEndian=FALSE; client->format.trueColour=TRUE;
    client->format.redMax=bits==8?7:31; client->format.greenMax=bits==8?7:63;
    client->format.blueMax=bits==8?3:31;
    client->format.redShift=bits==8?0:11; client->format.greenShift=bits==8?3:5;
    client->format.blueShift=bits==8?6:0;
    size_t raw_size=(size_t)client->width*client->height*(bits/8);
    client->frameBuffer=calloc(1,raw_size);
    CHECK(client->frameBuffer != NULL);
    rfbClientSetClientData(client,(void *)vnc_get_password,&rd);
    vnc_got_update(client,0,0,client->width,client->height);
    CHECK_EQ_INT(be.converted_size,(size_t)client->width*client->height*4);
    uint8_t *storage=be.converted;
    /* Only this rectangle is announced. Changing the remaining input bytes
     * must not cause the converter to revisit the rest of the framebuffer. */
    memset(client->frameBuffer,255,raw_size);
    for (int i=0;i<50;i++) vnc_got_update(client,7,9,2,3);
    CHECK(be.converted == storage);
    for (int y=0;y<client->height;y++) {
        for (int x=0;x<client->width;x++) {
            size_t at=((size_t)y*client->width+x)*4;
            int expected=x>=7&&x<9&&y>=9&&y<12?255:0;
            CHECK_EQ_INT(be.converted[at],expected);
            CHECK_EQ_INT(be.converted[at+1],expected);
            CHECK_EQ_INT(be.converted[at+2],expected);
            CHECK_EQ_INT(rd.fb[at],expected);
            CHECK_EQ_INT(rd.fb[at+1],expected);
            CHECK_EQ_INT(rd.fb[at+2],expected);
        }
    }
    /* The scratch allocation follows desktop resizing, and never changes
     * the public four-byte BGRX framebuffer format. */
    client->width=128; client->height=64;
    vnc_got_update(client,0,0,client->width,client->height);
    CHECK_EQ_INT(be.converted_size,128*64*4);
    const uint8_t *pixels=NULL; int width=0,height=0,stride=0;
    CHECK(hb_rd_fb_lock(&rd,&pixels,&width,&height,&stride));
    CHECK_EQ_INT(width,128); CHECK_EQ_INT(height,64); CHECK_EQ_INT(stride,512);
    CHECK_EQ_INT(pixels[0],255); CHECK_EQ_INT(pixels[1],255); CHECK_EQ_INT(pixels[2],255);
    hb_rd_fb_unlock(&rd);
    hb_rd_event event;
    while(hb_rd_next_event(&rd,&event)) hb_rd_event_clear(&event);
    free(client->frameBuffer); client->frameBuffer=NULL; rfbClientCleanup(client);
    free(be.converted); free(rd.fb);
    close(rd.ev_r); close(rd.ev_w);
    pthread_mutex_destroy(&rd.fb_mu); pthread_mutex_destroy(&rd.ev_mu);
}

int main(void)
{
    CHECK_EQ_INT(hb_core_init(),0);
    low_depth_updates(8); low_depth_updates(16);
    printf("rd_vnc_updates: %d checks, %d failures\n",hb_t_checks,hb_t_failures);
    TEST_RETURN();
}
