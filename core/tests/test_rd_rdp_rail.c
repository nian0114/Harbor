/* Production RAIL channel/window callbacks; outbound calls are explicit peers. */
#include "../src/rd_rdp.c"
#include "test.h"
#include <fcntl.h>

typedef struct {
    hb_rd rd;rd_rdp backend;rdpContext context;rdpUpdate update;rdpWindowUpdate window;RailClientContext channel;
    unsigned info,system,execute,activate,move,close,minimize,maximize,restore;bool revoke_during_system;
} rail_fixture;
static rail_fixture *current;
static UINT peer_info(RailClientContext *context,const RAIL_CLIENT_STATUS_ORDER *order)
{(void)context;current->info++;CHECK_EQ_INT(order->flags,0);return CHANNEL_RC_OK;}
static UINT peer_system(RailClientContext *context,const RAIL_SYSPARAM_ORDER *order)
{
    (void)context;current->system++;CHECK_EQ_INT(order->workArea.right,1600);CHECK_EQ_INT(order->workArea.bottom,1000);
    if(current->revoke_during_system)atomic_store(&current->rd.view_only,true);return CHANNEL_RC_OK;
}
static UINT peer_execute(RailClientContext *context,const RAIL_EXEC_ORDER *order)
{
    (void)context;current->execute++;CHECK_EQ_STR(order->RemoteApplicationProgram,"C:\\Program Files\\Fixture\\app.exe");
    CHECK_EQ_STR(order->RemoteApplicationArguments,"--fixture \"literal arguments\"");CHECK_EQ_STR(order->RemoteApplicationWorkingDir,"C:\\Fixture");return CHANNEL_RC_OK;
}
static UINT peer_activate(RailClientContext *context,const RAIL_ACTIVATE_ORDER *order)
{(void)context;current->activate++;CHECK_EQ_INT(order->windowId,10);CHECK(order->enabled);return CHANNEL_RC_OK;}
static UINT peer_move(RailClientContext *context,const RAIL_WINDOW_MOVE_ORDER *order)
{(void)context;current->move++;CHECK_EQ_INT(order->windowId,10);CHECK_EQ_INT(order->left,-20);CHECK_EQ_INT(order->top,30);CHECK_EQ_INT(order->right,380);CHECK_EQ_INT(order->bottom,230);return CHANNEL_RC_OK;}
static UINT peer_close(RailClientContext *context,const RAIL_SYSCOMMAND_ORDER *order)
{
    (void)context;CHECK_EQ_INT(order->windowId,10);
    switch(order->command){case SC_CLOSE:current->close++;break;case SC_MINIMIZE:current->minimize++;break;
        case SC_MAXIMIZE:current->maximize++;break;case SC_RESTORE:current->restore++;break;default:CHECK(false);}
    return CHANNEL_RC_OK;
}
static void rail_fixture_init(rail_fixture *f)
{
    memset(f,0,sizeof *f);current=f;f->rd.be=&f->backend;f->backend.rd=&f->rd;f->backend.ctx=&f->context;
    hb_rd_opts opts={.proto=HB_RD_RDP,.host="127.0.0.1",.port=3389,.remote_app="C:\\Program Files\\Fixture\\app.exe",
        .remote_app_arguments="--fixture \"literal arguments\"",.remote_app_directory="C:\\Fixture"};
    CHECK(hb__rd_opts_copy(&f->rd,&opts));pthread_mutex_init(&f->rd.ev_mu,NULL);pthread_mutex_init(&f->rd.in_mu,NULL);
    int events[2];CHECK_EQ_INT(pipe(events),0);f->rd.ev_r=events[0];f->rd.ev_w=events[1];fcntl(events[0],F_SETFL,O_NONBLOCK);fcntl(events[1],F_SETFL,O_NONBLOCK);
    int commands[2];CHECK_EQ_INT(pipe(commands),0);f->rd.cmd_r=commands[0];f->rd.cmd_w=commands[1];fcntl(commands[0],F_SETFL,O_NONBLOCK);fcntl(commands[1],F_SETFL,O_NONBLOCK);
    f->context.settings=freerdp_settings_new(0);CHECK(f->context.settings!=NULL);f->context.update=&f->update;f->update.window=&f->window;
    freerdp_settings_set_uint32(f->context.settings,FreeRDP_DesktopWidth,1600);freerdp_settings_set_uint32(f->context.settings,FreeRDP_DesktopHeight,1000);
    freerdp_settings_set_bool(f->context.settings,FreeRDP_SupportGraphicsPipeline,TRUE);
    freerdp_settings_set_bool(f->context.settings,FreeRDP_GfxH264,TRUE);
    CHECK(apply_remote_application(f->context.settings,&f->rd.o));CHECK(freerdp_settings_get_bool(f->context.settings,FreeRDP_RemoteApplicationMode));
    CHECK(!freerdp_settings_get_bool(f->context.settings,FreeRDP_SupportGraphicsPipeline));
    CHECK(!freerdp_settings_get_bool(f->context.settings,FreeRDP_GfxH264));
    CHECK_EQ_STR(freerdp_settings_get_string(f->context.settings,FreeRDP_RemoteApplicationProgram),opts.remote_app);
    f->backend.rail=hb__rd_rail_new(&f->rd,&f->context);CHECK(f->backend.rail!=NULL);rdp_map_put(&f->context,&f->rd);
    f->channel.ClientInformation=peer_info;f->channel.ClientSystemParam=peer_system;f->channel.ClientExecute=peer_execute;
    f->channel.ClientActivate=peer_activate;f->channel.ClientWindowMove=peer_move;f->channel.ClientSystemCommand=peer_close;
}
static void rail_peer_bind(rail_fixture *f)
{ChannelConnectedEventArgs event={.name=RAIL_SVC_CHANNEL_NAME,.pInterface=&f->channel};rdp_channel_connected(&f->context,&event);}
static void rail_fixture_free(rail_fixture *f)
{
    f->rd.closing=true;hb__rd_rail_free(f->backend.rail);f->backend.rail=NULL;rdp_map_del(&f->context);
    hb_rd_event event;while(hb_rd_next_event(&f->rd,&event))hb_rd_event_clear(&event);
    freerdp_settings_free(f->context.settings);hb__rd_opts_free(&f->rd);close(f->rd.ev_r);close(f->rd.ev_w);close(f->rd.cmd_r);close(f->rd.cmd_w);free(f->rd.in_q);
    pthread_mutex_destroy(&f->rd.ev_mu);pthread_mutex_destroy(&f->rd.in_mu);
}
static void rail_arc(rail_fixture *f)
{WINDOW_ORDER_INFO info={.fieldFlags=WINDOW_ORDER_TYPE_DESKTOP|WINDOW_ORDER_FIELD_DESKTOP_ARC_COMPLETED};MONITORED_DESKTOP_ORDER desktop={0};CHECK(f->window.MonitoredDesktop(&f->context,&info,&desktop));}
static bool next_rail(rail_fixture *f,int stage,hb_rd_event *event)
{
    bool found=hb_rd_next_event(&f->rd,event);CHECK(found);
    if(found){CHECK_EQ_INT(event->type,HB_RD_EV_RAIL);CHECK_EQ_INT(event->code,stage);}return found;
}
static void rail_startup(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);CHECK_EQ_INT(f.execute,0);rail_arc(&f);
    CHECK_EQ_INT(f.info,1);CHECK_EQ_INT(f.system,1);CHECK_EQ_INT(f.execute,1);
    hb_rd_event event;if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
    CHECK(!hb_rd_next_event(&f.rd,&event));
    RAIL_EXEC_RESULT_ORDER result={.execResult=RAIL_EXEC_S_OK};CHECK_EQ_INT(f.channel.ServerExecuteResult(&f.channel,&result),CHANNEL_RC_OK);
    if(next_rail(&f,HB_RD_RAIL_APP_STARTED,&event))hb_rd_event_clear(&event);
    rail_arc(&f);f.channel.ServerExecuteResult(&f.channel,&result);CHECK_EQ_INT(f.execute,1);CHECK(!hb_rd_next_event(&f.rd,&event));rail_fixture_free(&f);
    rail_fixture_init(&f);rail_arc(&f);CHECK_EQ_INT(f.execute,0);rail_peer_bind(&f);CHECK_EQ_INT(f.execute,1);rail_fixture_free(&f);
    rail_fixture_init(&f);rail_peer_bind(&f);f.revoke_during_system=true;rail_arc(&f);CHECK_EQ_INT(f.execute,0);
    if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
    if(next_rail(&f,HB_RD_RAIL_UNAVAILABLE,&event)){CHECK_EQ_STR(event.text,"view_only");hb_rd_event_clear(&event);}rail_fixture_free(&f);
}
static void rail_results_and_timeouts(void)
{
    rail_fixture f;hb_rd_event event;
    const UINT16 failures[]={RAIL_EXEC_E_NOT_IN_ALLOWLIST,RAIL_EXEC_E_FILE_NOT_FOUND,RAIL_EXEC_E_SESSION_LOCKED};
    const char *keys[]={"not_in_allowlist","file_not_found","session_locked"};
    for(size_t i=0;i<3;i++){
        rail_fixture_init(&f);rail_peer_bind(&f);rail_arc(&f);if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
        RAIL_EXEC_RESULT_ORDER result={.execResult=failures[i]};CHECK_EQ_INT(f.channel.ServerExecuteResult(&f.channel,&result),CHANNEL_RC_OK);
        if(next_rail(&f,HB_RD_RAIL_EXEC_FAILED,&event)){CHECK_EQ_STR(event.text,keys[i]);CHECK_EQ_INT(event.done,failures[i]);hb_rd_event_clear(&event);}
        rail_arc(&f);CHECK_EQ_INT(f.execute,1);rail_fixture_free(&f);
    }
    for(int mode=0;mode<3;mode++){
        rail_fixture_init(&f);uint64_t now=GetTickCount64();hb__rd_rail_connected(f.backend.rail,now);
        if(next_rail(&f,HB_RD_RAIL_NEGOTIATED,&event))hb_rd_event_clear(&event);
        if(mode>0)rail_peer_bind(&f);if(mode==2){rail_arc(&f);if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);}
        hb__rd_rail_tick(f.backend.rail,now+30000);
        if(next_rail(&f,HB_RD_RAIL_UNAVAILABLE,&event)){CHECK_EQ_STR(event.text,mode==0?"channel_unavailable":mode==1?"desktop_not_ready":"execute_response_timeout");hb_rd_event_clear(&event);}
        if(mode==2){RAIL_EXEC_RESULT_ORDER result={.execResult=RAIL_EXEC_S_OK};f.channel.ServerExecuteResult(&f.channel,&result);CHECK(!hb_rd_next_event(&f.rd,&event));}
        rail_fixture_free(&f);
    }
}
static BOOL window_order(rail_fixture *f,UINT32 id,UINT32 flags,int x,int y,UINT32 w,UINT32 h,const WCHAR *title,UINT16 bytes)
{
    WINDOW_ORDER_INFO info={.windowId=id,.fieldFlags=WINDOW_ORDER_TYPE_WINDOW|flags};
    WINDOW_STATE_ORDER state={.windowOffsetX=x,.windowOffsetY=y,.windowWidth=w,.windowHeight=h,.style=WS_POPUP,.showState=WINDOW_SHOW,
        .titleInfo={.string=(WCHAR *)title,.length=bytes}};
    return flags&WINDOW_ORDER_STATE_NEW?f->window.WindowCreate(&f->context,&info,&state):f->window.WindowUpdate(&f->context,&info,&state);
}
static void rail_windows(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);
    UINT32 create=WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_OFFSET|WINDOW_ORDER_FIELD_WND_SIZE|WINDOW_ORDER_FIELD_TITLE|WINDOW_ORDER_FIELD_STYLE|WINDOW_ORDER_FIELD_SHOW;
    const WCHAR first[]={'N','o','t','e',0x7a97,0x53e3},second[]={'N','e','w'};
    CHECK(window_order(&f,10,create,10,20,640,400,first,sizeof first));
    CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_TITLE,0,0,0,0,second,sizeof second));
    hb_rd_event event;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        CHECK_EQ_INT(event.id,10);CHECK_EQ_INT(event.x,10);CHECK_EQ_INT(event.y,20);CHECK_EQ_INT(event.w,640);CHECK_EQ_INT(event.h,400);
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){CHECK_EQ_STR(cJSON_GetObjectItem(json,"title")->valuestring,"New");CHECK_EQ_INT((uint32_t)cJSON_GetObjectItem(json,"style")->valuedouble,WS_POPUP);cJSON_Delete(json);}hb_rd_event_clear(&event);
    }
    CHECK(!hb_rd_next_event(&f.rd,&event));
    CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_TITLE,0,0,0,0,second,sizeof second));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){
            CHECK(cJSON_IsFalse(cJSON_GetObjectItem(json,"rects_known")));
            CHECK(cJSON_IsFalse(cJSON_GetObjectItem(json,"visibility_known")));cJSON_Delete(json);
        }hb_rd_event_clear(&event);
    }
    CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_WND_OFFSET,-300,80,0,0,NULL,0));
    WINDOW_ORDER_INFO deleted={.windowId=10};CHECK(f.window.WindowDelete(&f.context,&deleted));
    CHECK(window_order(&f,10,create,200,300,320,200,first,sizeof first));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){CHECK_EQ_INT(event.x,-300);hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_WINDOW_DELETED,&event))hb_rd_event_clear(&event);
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){CHECK_EQ_INT(event.x,200);CHECK_EQ_INT(event.w,320);hb_rd_event_clear(&event);}
    WINDOW_ORDER_INFO geometry={.windowId=10,.fieldFlags=WINDOW_ORDER_TYPE_WINDOW|WINDOW_ORDER_FIELD_WND_RECTS|WINDOW_ORDER_FIELD_VISIBILITY|WINDOW_ORDER_FIELD_VIS_OFFSET|WINDOW_ORDER_FIELD_WND_CLIENT_DELTA};
    RECTANGLE_16 regions[]={{.left=0,.top=0,.right=320,.bottom=200}},visible[]={{.left=5,.top=6,.right=300,.bottom=180}};
    WINDOW_STATE_ORDER geometry_state={.numWindowRects=1,.windowRects=regions,.numVisibilityRects=1,.visibilityRects=visible,
        .visibleOffsetX=200,.visibleOffsetY=300,.windowClientDeltaX=8,.windowClientDeltaY=30};
    CHECK(f.window.WindowUpdate(&f.context,&geometry,&geometry_state));regions[0].right=100;visible[0].left=100;
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){
            CHECK_EQ_INT(cJSON_GetArrayItem(cJSON_GetArrayItem(cJSON_GetObjectItem(json,"rects"),0),2)->valueint,320);
            CHECK_EQ_INT(cJSON_GetArrayItem(cJSON_GetArrayItem(cJSON_GetObjectItem(json,"visibility"),0),0)->valueint,5);
            CHECK(cJSON_IsTrue(cJSON_GetObjectItem(json,"rects_known")));CHECK(cJSON_IsTrue(cJSON_GetObjectItem(json,"visibility_known")));
            CHECK_EQ_INT(cJSON_GetObjectItem(json,"visible_x")->valueint,200);CHECK_EQ_INT(cJSON_GetObjectItem(json,"client_delta_y")->valueint,30);cJSON_Delete(json);
        }hb_rd_event_clear(&event);
    }
    geometry.fieldFlags=WINDOW_ORDER_TYPE_WINDOW|WINDOW_ORDER_FIELD_VISIBILITY;
    geometry_state.numVisibilityRects=0;geometry_state.visibilityRects=NULL;
    CHECK(f.window.WindowUpdate(&f.context,&geometry,&geometry_state));
    CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_TITLE,0,0,0,0,second,sizeof second));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){
            CHECK(cJSON_IsTrue(cJSON_GetObjectItem(json,"visibility_known")));CHECK_EQ_INT(cJSON_GetArraySize(cJSON_GetObjectItem(json,"visibility")),0);
            CHECK(cJSON_IsTrue(cJSON_GetObjectItem(json,"rects_known")));CHECK_EQ_INT(cJSON_GetArraySize(cJSON_GetObjectItem(json,"rects")),1);cJSON_Delete(json);
        }hb_rd_event_clear(&event);
    }
    geometry.fieldFlags=WINDOW_ORDER_TYPE_WINDOW|WINDOW_ORDER_FIELD_CLIENT_AREA_OFFSET;
    geometry_state.clientOffsetX=0;geometry_state.clientOffsetY=0;
    CHECK(f.window.WindowUpdate(&f.context,&geometry,&geometry_state));
    CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_TITLE,0,0,0,0,second,sizeof second));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){
            CHECK(cJSON_IsTrue(cJSON_GetObjectItem(json,"client_offset_known")));CHECK_EQ_INT(cJSON_GetObjectItem(json,"client_x")->valueint,0);cJSON_Delete(json);
        }hb_rd_event_clear(&event);
    }
    UINT32 ids[]={10,20};MONITORED_DESKTOP_ORDER desktop={.activeWindowId=10,.numWindowIds=2,.windowIds=ids};
    WINDOW_ORDER_INFO desk={.fieldFlags=WINDOW_ORDER_TYPE_DESKTOP|WINDOW_ORDER_FIELD_DESKTOP_ACTIVE_WND|WINDOW_ORDER_FIELD_DESKTOP_ZORDER};
    CHECK(f.window.MonitoredDesktop(&f.context,&desk,&desktop));if(next_rail(&f,HB_RD_RAIL_DESKTOP,&event)){CHECK_EQ_INT(event.id,10);CHECK(strstr(event.text,"[10,20]")!=NULL);hb_rd_event_clear(&event);}
    desk.fieldFlags=WINDOW_ORDER_TYPE_DESKTOP|WINDOW_ORDER_FIELD_DESKTOP_ACTIVE_WND;MONITORED_DESKTOP_ORDER activation={.activeWindowId=20};
    CHECK(f.window.MonitoredDesktop(&f.context,&desk,&activation));if(next_rail(&f,HB_RD_RAIL_DESKTOP,&event)){CHECK_EQ_INT(event.id,20);CHECK(strstr(event.text,"[10,20]")!=NULL);hb_rd_event_clear(&event);}
    ChannelDisconnectedEventArgs disconnected={.name=RAIL_SVC_CHANNEL_NAME,.pInterface=&f.channel};rdp_channel_disconnected(&f.context,&disconnected);
    CHECK(f.channel.custom==NULL);if(next_rail(&f,HB_RD_RAIL_CLEARED,&event))hb_rd_event_clear(&event);
    if(next_rail(&f,HB_RD_RAIL_UNAVAILABLE,&event))hb_rd_event_clear(&event);
    rail_fixture_free(&f);
}
static void rail_invalid_and_limits(void)
{
    const WCHAR invalid[][2]={{0xd800,0},{0xdc00,0},{0,0}};
    for(size_t i=0;i<3;i++){
        rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);
        CHECK(!window_order(&f,1,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_TITLE,0,0,0,0,invalid[i],2));
        hb_rd_event event;if(next_rail(&f,HB_RD_RAIL_UNAVAILABLE,&event)){CHECK_EQ_STR(event.text,"invalid_window_order");hb_rd_event_clear(&event);}rail_fixture_free(&f);
    }
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);
    for(UINT32 id=1;id<=256;id++)CHECK(window_order(&f,id,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,20,20,NULL,0));
    CHECK(!window_order(&f,257,WINDOW_ORDER_STATE_NEW,0,0,0,0,NULL,0));rail_fixture_free(&f);
}
static void rail_drain_input(rail_fixture *f)
{rd_in input[16];size_t count=hb__rd_in_drain(&f->rd,input,16);for(size_t i=0;i<count;i++)rdp_send_input(&f->rd,&f->backend,&input[i]);}
static void rail_window_controls(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);rail_arc(&f);hb_rd_event event;
    if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
    uint64_t generation=0;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){generation=event.done;CHECK(generation>0);hb_rd_event_clear(&event);}
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_ACTIVATE,0,0,0,0,true));
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_MOVE,-20,30,400,200,false));
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_CLOSE,0,0,0,0,false));
    CHECK_EQ_INT(f.activate+f.move+f.close,0);rail_drain_input(&f);CHECK_EQ_INT(f.activate,1);CHECK_EQ_INT(f.move,1);CHECK_EQ_INT(f.close,1);
    CHECK(hb_rd_rail_window(&f.rd,10,generation+1,HB_RD_RAIL_CLOSE,0,0,0,0,false));rail_drain_input(&f);CHECK_EQ_INT(f.close,1);
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_CLOSE,0,0,0,0,false));
    WINDOW_ORDER_INFO deleted={.windowId=10};CHECK(f.window.WindowDelete(&f.context,&deleted));
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,320,200,NULL,0));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_DELETED,&event))hb_rd_event_clear(&event);
    uint64_t replacement=0;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){replacement=event.done;CHECK(replacement>generation);hb_rd_event_clear(&event);}
    rail_drain_input(&f);CHECK_EQ_INT(f.close,1);
    CHECK(hb_rd_rail_window(&f.rd,10,replacement,HB_RD_RAIL_CLOSE,0,0,0,0,false));rail_drain_input(&f);CHECK_EQ_INT(f.close,2);
    CHECK(hb_rd_rail_window(&f.rd,10,replacement,HB_RD_RAIL_ACTIVATE,0,0,0,0,true));hb_rd_set_view_only(&f.rd,true);rail_drain_input(&f);CHECK_EQ_INT(f.activate,1);
    CHECK(!hb_rd_rail_window(&f.rd,10,replacement,HB_RD_RAIL_ACTIVATE,0,0,0,0,true));hb_rd_set_view_only(&f.rd,false);
    CHECK(!hb_rd_rail_window(&f.rd,10,replacement,HB_RD_RAIL_MOVE,32760,0,200,200,false));
    CHECK(!hb_rd_rail_window(&f.rd,10,replacement,HB_RD_RAIL_MOVE,0,0,0,100,false));
    CHECK(!hb_rd_rail_window(&f.rd,10,0,HB_RD_RAIL_CLOSE,0,0,0,0,false));
    const hb_rd_rail_action modes[]={HB_RD_RAIL_MINIMIZE,HB_RD_RAIL_MAXIMIZE,HB_RD_RAIL_RESTORE};
    for(size_t i=0;i<3;i++)CHECK(hb_rd_rail_window(&f.rd,10,replacement,modes[i],0,0,0,0,false));
    CHECK_EQ_INT(f.minimize+f.maximize+f.restore,0);rail_drain_input(&f);
    CHECK_EQ_INT(f.minimize,1);CHECK_EQ_INT(f.maximize,1);CHECK_EQ_INT(f.restore,1);
    for(size_t i=0;i<3;i++)CHECK(hb_rd_rail_window(&f.rd,10,replacement,modes[i],0,0,0,0,false));
    hb_rd_set_view_only(&f.rd,true);rail_drain_input(&f);CHECK_EQ_INT(f.minimize+f.maximize+f.restore,3);
    for(size_t i=0;i<3;i++)CHECK(!hb_rd_rail_window(&f.rd,10,replacement,modes[i],0,0,0,0,false));
    hb_rd_set_view_only(&f.rd,false);
    for(size_t i=0;i<3;i++)CHECK(hb_rd_rail_window(&f.rd,10,generation,modes[i],0,0,0,0,false));
    rail_drain_input(&f);CHECK_EQ_INT(f.minimize+f.maximize+f.restore,3);
    CHECK(!hb_rd_rail_window(&f.rd,10,replacement,(hb_rd_rail_action)(HB_RD_RAIL_RESTORE+1),0,0,0,0,false));
    rail_fixture_free(&f);
}
static void rail_window_limits(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);rail_arc(&f);hb_rd_event event;
    if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
    uint64_t generation=0;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){generation=event.done;
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){CHECK(cJSON_IsNull(cJSON_GetObjectItem(json,"minmax")));cJSON_Delete(json);}hb_rd_event_clear(&event);}
    RAIL_MINMAXINFO_ORDER limits={.windowId=10,.maxWidth=1600,.maxHeight=900,.maxPosX=-10,.maxPosY=20,
        .minTrackWidth=401,.minTrackHeight=200,.maxTrackWidth=1000,.maxTrackHeight=800};
    CHECK_EQ_INT(f.channel.ServerMinMaxInfo(&f.channel,&limits),CHANNEL_RC_OK);
    const WCHAR title[]={'T'};CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_TITLE,0,0,0,0,title,sizeof title));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        CHECK_EQ_INT(event.done,generation);cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){
            cJSON *mm=cJSON_GetObjectItem(json,"minmax");CHECK_EQ_INT(cJSON_GetObjectItem(mm,"min_track_width")->valueint,401);
            CHECK_EQ_INT(cJSON_GetObjectItem(mm,"max_x")->valueint,-10);CHECK_EQ_INT(cJSON_GetObjectItem(mm,"max_width")->valueint,1600);cJSON_Delete(json);
        }hb_rd_event_clear(&event);
    }
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_MOVE,-20,30,400,200,false));rail_drain_input(&f);CHECK_EQ_INT(f.move,0);
    limits.minTrackWidth=400;limits.maxTrackWidth=0;limits.maxTrackHeight=0;
    CHECK_EQ_INT(f.channel.ServerMinMaxInfo(&f.channel,&limits),CHANNEL_RC_OK);
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_MOVE,-20,30,400,200,false));rail_drain_input(&f);CHECK_EQ_INT(f.move,1);
    /* A limit that arrives after enqueue must still govern worker dispatch. */
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_MOVE,-20,30,400,200,false));limits.maxTrackWidth=399;limits.minTrackWidth=0;
    CHECK_EQ_INT(f.channel.ServerMinMaxInfo(&f.channel,&limits),CHANNEL_RC_OK);rail_drain_input(&f);CHECK_EQ_INT(f.move,1);
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    WINDOW_ORDER_INFO deleted={.windowId=10};CHECK(f.window.WindowDelete(&f.context,&deleted));
    CHECK_EQ_INT(f.channel.ServerMinMaxInfo(&f.channel,&limits),CHANNEL_RC_OK);
    if(next_rail(&f,HB_RD_RAIL_WINDOW_DELETED,&event))hb_rd_event_clear(&event);CHECK(!hb_rd_next_event(&f.rd,&event));
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){CHECK(event.done>generation);cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);
        if(json){CHECK(cJSON_IsNull(cJSON_GetObjectItem(json,"minmax")));cJSON_Delete(json);}hb_rd_event_clear(&event);}
    rail_fixture_free(&f);
    for(int invalid=0;invalid<8;invalid++){
        rail_fixture_init(&f);rail_peer_bind(&f);CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW,0,0,0,0,NULL,0));
        if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
        RAIL_MINMAXINFO_ORDER bad={.windowId=10};
        switch(invalid){case 0:bad.maxWidth=-1;break;case 1:bad.maxHeight=-1;break;case 2:bad.minTrackWidth=-1;break;
            case 3:bad.minTrackHeight=-1;break;case 4:bad.maxTrackWidth=-1;break;case 5:bad.maxTrackHeight=-1;break;
            case 6:bad.minTrackWidth=200;bad.maxTrackWidth=100;break;case 7:bad.minTrackHeight=200;bad.maxTrackHeight=100;break;}
        CHECK_EQ_INT(f.channel.ServerMinMaxInfo(&f.channel,&bad),ERROR_INVALID_DATA);
        if(next_rail(&f,HB_RD_RAIL_UNAVAILABLE,&event)){CHECK_EQ_STR(event.text,"invalid_minmax_info");hb_rd_event_clear(&event);}rail_fixture_free(&f);
    }
}
static void rail_options(void)
{
    rdpSettings *settings=freerdp_settings_new(0);CHECK(settings!=NULL);
    if(settings){hb_rd_opts desktop={0};freerdp_settings_set_bool(settings,FreeRDP_SupportGraphicsPipeline,TRUE);
        CHECK(apply_remote_application(settings,&desktop));CHECK(freerdp_settings_get_bool(settings,FreeRDP_SupportGraphicsPipeline));freerdp_settings_free(settings);}
    int input_before=fcntl(STDIN_FILENO,F_GETFD);hb_rd_opts opts={.proto=HB_RD_RDP,.host="127.0.0.1",.port=3389,.remote_app="app.exe",.view_only=true};
    CHECK(hb_rd_new(&opts)==NULL);CHECK_EQ_INT(fcntl(STDIN_FILENO,F_GETFD),input_before);
    opts.view_only=false;opts.proto=HB_RD_VNC;CHECK(hb_rd_new(&opts)==NULL);
    opts.proto=HB_RD_RDP;opts.remote_app="bad\napp.exe";CHECK(hb_rd_new(&opts)==NULL);
    opts.remote_app=NULL;opts.remote_app_arguments="orphaned";CHECK(hb_rd_new(&opts)==NULL);
}
int main(void)
{
    CHECK_EQ_INT(hb_core_init(),0);rail_options();rail_startup();rail_results_and_timeouts();rail_windows();rail_invalid_and_limits();rail_window_controls();rail_window_limits();
    printf("rd_rdp_rail: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
