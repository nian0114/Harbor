/* Real GDI invalidations through the production paint callbacks. */
#include "../src/rd_rdp.c"
#include "test.h"
#include <fcntl.h>

int main(void)
{
    CHECK_EQ_INT(hb_core_init(),0);
    hb_rd rd={0};rd_rdp backend={.rd=&rd};rd.be=&backend;
    pthread_mutex_init(&rd.ev_mu,NULL);pthread_mutex_init(&rd.fb_mu,NULL);
    int events[2];CHECK_EQ_INT(pipe(events),0);rd.ev_r=events[0];rd.ev_w=events[1];
    fcntl(rd.ev_r,F_SETFL,O_NONBLOCK);fcntl(rd.ev_w,F_SETFL,O_NONBLOCK);
    GDI_RGN invalid={.null=TRUE},regions[32]={0};
    GDI_WND wnd={.invalid=&invalid,.cinvalid=regions,.count=32};HGDI_WND window=&wnd;
    GDI_DC dc={.hwnd=window};gdiBitmap primary={.hdc=&dc};
    uint8_t buffer[32*16*4]={0};
    rdpGdi storage={.primary=&primary,.primary_buffer=buffer,.width=32,.height=16,.stride=32*4};
    rdpGdi *gdi=&storage;rdpContext context={.gdi=gdi};backend.ctx=&context;
    rdp_map_put(&context,&rd);
    hb_rd_event ev;while(hb_rd_next_event(&rd,&ev))hb_rd_event_clear(&ev);
    for(int frame=0;frame<3;frame++){
        memset(gdi->primary_buffer,0x30+frame,(size_t)gdi->stride*gdi->height);
        CHECK(gdi_InvalidateRegion(gdi->primary->hdc,frame+1,2,2,3));
        CHECK(rdp_end_paint(&context));
        CHECK(window->ninvalid>=0);
        CHECK(hb_rd_next_event(&rd,&ev));
        CHECK_EQ_INT(ev.type,HB_RD_EV_FRAME);CHECK_EQ_INT(ev.x,frame+1);
        CHECK_EQ_INT(ev.y,2);CHECK_EQ_INT(ev.w,2);CHECK_EQ_INT(ev.h,3);
        hb_rd_event_clear(&ev);
        const uint8_t *pixels=NULL;int stride=0;
        CHECK(hb_rd_fb_lock(&rd,&pixels,NULL,NULL,&stride));
        CHECK_EQ_INT(pixels[2*stride+(frame+1)*4],0x30+frame);hb_rd_fb_unlock(&rd);
        /* Keep the unfixed regression safe: never pass a negative index back
         * into GDI's next invalidation. The preceding invariant must pass. */
        if(window->ninvalid<0)window->ninvalid=0;
    }
    CHECK(rdp_end_paint(&context));
    bool got=hb_rd_next_event(&rd,&ev);CHECK(!got);if(got)hb_rd_event_clear(&ev);
    CHECK(window->ninvalid>=0);
    CHECK(gdi_InvalidateRegion(gdi->primary->hdc,10,10,2,2));
    CHECK(rdp_begin_paint(&context));CHECK(window->invalid->null);CHECK_EQ_INT(window->ninvalid,0);
    CHECK(rdp_end_paint(&context));got=hb_rd_next_event(&rd,&ev);CHECK(!got);if(got)hb_rd_event_clear(&ev);
    rdp_map_del(&context);
    free(rd.fb);close(rd.ev_r);close(rd.ev_w);
    pthread_mutex_destroy(&rd.ev_mu);pthread_mutex_destroy(&rd.fb_mu);
    printf("rd_rdp_paint: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
