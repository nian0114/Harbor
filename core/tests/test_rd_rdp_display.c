/* Exercise the production settings, public queue and Display Control callbacks
 * without a server, desktop changes or synthetic network success. */
#include "../src/rd_rdp.c"
#include "test.h"
#include <fcntl.h>

static unsigned sends;
static DISPLAY_CONTROL_MONITOR_LAYOUT sent;
static UINT capture_layout(DispClientContext *context,UINT32 count,DISPLAY_CONTROL_MONITOR_LAYOUT *layout)
{
    (void)context;CHECK_EQ_INT(count,1);sent=*layout;sends++;return CHANNEL_RC_OK;
}
int main(void)
{
    rdpSettings *settings=freerdp_settings_new(0);CHECK(settings!=NULL);
    hb_rd_opts options={.width=2400,.height=1600,.desktop_scale_factor=200,.device_scale_factor=180};
    hb_rd copy={0};CHECK(hb__rd_opts_copy(&copy,&options));
    CHECK_EQ_INT(copy.o.desktop_scale_factor,200);CHECK_EQ_INT(copy.o.device_scale_factor,180);
    apply_initial_display(settings,&copy.o);
    CHECK_EQ_INT(freerdp_settings_get_uint32(settings,FreeRDP_DesktopScaleFactor),200);
    CHECK_EQ_INT(freerdp_settings_get_uint32(settings,FreeRDP_DeviceScaleFactor),180);
    hb__rd_opts_free(&copy);
    apply_initial_display(settings,&options);
    CHECK_EQ_INT(freerdp_settings_get_uint32(settings,FreeRDP_DesktopWidth),2400);
    CHECK_EQ_INT(freerdp_settings_get_uint32(settings,FreeRDP_DesktopScaleFactor),200);
    CHECK_EQ_INT(freerdp_settings_get_uint32(settings,FreeRDP_DeviceScaleFactor),180);
    CHECK_EQ_INT(freerdp_settings_get_uint32(settings,FreeRDP_DesktopPhysicalWidth),317);
    options.desktop_scale_factor=0;options.device_scale_factor=200;
    apply_initial_display(settings,&options);
    CHECK_EQ_INT(freerdp_settings_get_uint32(settings,FreeRDP_DesktopScaleFactor),100);
    CHECK_EQ_INT(freerdp_settings_get_uint32(settings,FreeRDP_DeviceScaleFactor),100);
    freerdp_settings_free(settings);

    hb_rd rd={0};rd.o.proto=HB_RD_RDP;
    rdpInput input={0};rdpContext context={.input=&input};
    rd_rdp backend={.rd=&rd,.ctx=&context};rd.be=&backend;
    pthread_mutex_init(&backend.display_mu,NULL);
    pthread_mutex_init(&rd.in_mu,NULL);atomic_init(&rd.view_only,false);
    int wake[2];CHECK_EQ_INT(pipe(wake),0);rd.cmd_r=wake[0];rd.cmd_w=wake[1];
    fcntl(rd.cmd_r,F_SETFL,O_NONBLOCK);fcntl(rd.cmd_w,F_SETFL,O_NONBLOCK);
    rdp_map_put(&context,&rd);
    hb_rd_request_scaled_size(&rd,2400,1600,200,180);
    rd_in request;CHECK_EQ_INT(hb__rd_in_drain(&rd,&request,1),1);
    rdp_send_input(&rd,&backend,&request);CHECK_EQ_INT(sends,0);
    /* Channel arrival alone is insufficient: wait for its actual caps. */
    DispClientContext display={.SendMonitorLayout=capture_layout};
    ChannelConnectedEventArgs channel={.name=DISP_DVC_CHANNEL_NAME,.pInterface=&display};
    rdp_channel_connected(&context,&channel);CHECK_EQ_INT(sends,0);
    CHECK(display.DisplayControlCaps!=NULL);
    display.DisplayControlCaps(&display,1,8192,8192);
    CHECK_EQ_INT(sends,1);CHECK_EQ_INT(sent.Width,2400);CHECK_EQ_INT(sent.Height,1600);
    CHECK_EQ_INT(sent.DesktopScaleFactor,200);CHECK_EQ_INT(sent.DeviceScaleFactor,180);
    CHECK_EQ_INT(sent.PhysicalWidth,317);
    hb_rd_request_scaled_size(&rd,2400,1600,300,180);
    CHECK_EQ_INT(hb__rd_in_drain(&rd,&request,1),1);rdp_send_input(&rd,&backend,&request);
    CHECK_EQ_INT(sends,2);CHECK_EQ_INT(sent.DesktopScaleFactor,300);
    hb_rd_request_scaled_size(&rd,2400,1600,99,100);
    hb_rd_request_scaled_size(&rd,2400,1600,200,200);
    hb_rd_request_scaled_size(&rd,6000,1600,200,180);
    CHECK_EQ_INT(hb__rd_in_pending(&rd),0);
    display.DisplayControlCaps(&display,1,640,480);
    hb_rd_request_scaled_size(&rd,2400,1600,200,180);
    CHECK_EQ_INT(hb__rd_in_drain(&rd,&request,1),1);rdp_send_input(&rd,&backend,&request);
    CHECK_EQ_INT(sends,2); /* unsupported area falls back, no false resize ack */
    rd.o.proto=HB_RD_VNC;
    hb_rd_request_scaled_size(&rd,1600,900,200,180);CHECK_EQ_INT(hb__rd_in_pending(&rd),0);
    hb_rd_request_size(&rd,1600,900);CHECK_EQ_INT(hb__rd_in_drain(&rd,&request,1),1);
    CHECK_EQ_INT(request.desktop_scale,100);CHECK_EQ_INT(request.device_scale,100);
    rdp_map_del(&context);free(rd.in_q);close(rd.cmd_r);close(rd.cmd_w);pthread_mutex_destroy(&rd.in_mu);
    pthread_mutex_destroy(&backend.display_mu);
    printf("rd_rdp_display: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
