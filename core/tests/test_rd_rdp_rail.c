/* Production RAIL channel/window callbacks; outbound calls are explicit peers. */
#define freerdp_input_send_mouse_event rail_peer_send_mouse
#include "../src/rd_rdp.c"
#undef freerdp_input_send_mouse_event
#include "test.h"
#include <fcntl.h>

typedef struct {
    hb_rd rd;rd_rdp backend;rdpContext context;rdpUpdate update;rdpWindowUpdate window;RailClientContext channel;
    unsigned info,system,execute,activate,deactivate,move,close,minimize,maximize,restore,releases;bool revoke_during_system;
    rdpInput input;
    char wire[128];size_t wire_count;
    RAIL_WINDOW_MOVE_ORDER expected_move;
    const char *extra_program,*extra_arguments,*extra_directory;
    bool fail_execute;
} rail_fixture;
static rail_fixture *current;
static UINT peer_info(RailClientContext *context,const RAIL_CLIENT_STATUS_ORDER *order)
{(void)context;current->info++;CHECK_EQ_INT(order->flags,current->rd.o.remote_app_local_move?(TS_RAIL_CLIENTSTATUS_ALLOWLOCALMOVESIZE|TS_RAIL_CLIENTSTATUS_WINDOW_RESIZE_MARGIN_SUPPORTED):0);return CHANNEL_RC_OK;}
static UINT peer_system(RailClientContext *context,const RAIL_SYSPARAM_ORDER *order)
{
    (void)context;current->system++;CHECK_EQ_INT(order->workArea.right,1600);CHECK_EQ_INT(order->workArea.bottom,1000);
    if(current->revoke_during_system)atomic_store(&current->rd.view_only,true);return CHANNEL_RC_OK;
}
static UINT peer_execute(RailClientContext *context,const RAIL_EXEC_ORDER *order)
{
    (void)context;current->execute++;
    if(current->execute>1){
        CHECK_EQ_STR(order->RemoteApplicationProgram,current->extra_program);
        CHECK_EQ_STR(order->RemoteApplicationArguments,current->extra_arguments?current->extra_arguments:"");
        CHECK_EQ_STR(order->RemoteApplicationWorkingDir,current->extra_directory?current->extra_directory:"");
        return current->fail_execute?ERROR_INTERNAL_ERROR:CHANNEL_RC_OK;
    }
    CHECK_EQ_STR(order->RemoteApplicationProgram,"C:\\Program Files\\Fixture\\app.exe");
    CHECK_EQ_STR(order->RemoteApplicationArguments,"--fixture \"literal arguments\"");CHECK_EQ_STR(order->RemoteApplicationWorkingDir,"C:\\Fixture");return CHANNEL_RC_OK;
}
static UINT peer_activate(RailClientContext *context,const RAIL_ACTIVATE_ORDER *order)
{(void)context;if(order->enabled)current->activate++;else current->deactivate++;CHECK_EQ_INT(order->windowId,10);return CHANNEL_RC_OK;}
static UINT peer_move(RailClientContext *context,const RAIL_WINDOW_MOVE_ORDER *order)
{(void)context;current->move++;if(current->wire_count+1<sizeof current->wire)current->wire[current->wire_count++]='M';CHECK_EQ_INT(order->windowId,10);CHECK_EQ_INT(order->left,current->expected_move.left);CHECK_EQ_INT(order->top,current->expected_move.top);CHECK_EQ_INT(order->right,current->expected_move.right);CHECK_EQ_INT(order->bottom,current->expected_move.bottom);return CHANNEL_RC_OK;}
static UINT peer_close(RailClientContext *context,const RAIL_SYSCOMMAND_ORDER *order)
{
    (void)context;CHECK_EQ_INT(order->windowId,10);
    switch(order->command){case SC_CLOSE:current->close++;break;case SC_MINIMIZE:current->minimize++;break;
        case SC_MAXIMIZE:current->maximize++;break;case SC_RESTORE:current->restore++;break;default:CHECK(false);}
    return CHANNEL_RC_OK;
}
static BOOL peer_release(rdpInput *input,UINT16 flags,UINT16 x,UINT16 y)
{(void)input;CHECK_EQ_INT(flags,PTR_FLAGS_BUTTON1);CHECK_EQ_INT(x,100);CHECK_EQ_INT(y,200);current->releases++;if(current->wire_count+1<sizeof current->wire)current->wire[current->wire_count++]='R';return TRUE;}
BOOL rail_peer_send_mouse(rdpInput *input,UINT16 flags,UINT16 x,UINT16 y)
{return input&&input->MouseEvent?input->MouseEvent(input,flags,x,y):FALSE;}
static void rail_fixture_init(rail_fixture *f)
{
    memset(f,0,sizeof *f);current=f;f->rd.be=&f->backend;f->backend.rd=&f->rd;f->backend.ctx=&f->context;
    f->expected_move=(RAIL_WINDOW_MOVE_ORDER){.windowId=10,.left=-20,.top=30,.right=380,.bottom=230};
    hb_rd_opts opts={.proto=HB_RD_RDP,.host="127.0.0.1",.port=3389,.remote_app="C:\\Program Files\\Fixture\\app.exe",
        .remote_app_arguments="--fixture \"literal arguments\"",.remote_app_directory="C:\\Fixture"};
    CHECK(hb__rd_opts_copy(&f->rd,&opts));pthread_mutex_init(&f->rd.ev_mu,NULL);pthread_mutex_init(&f->rd.in_mu,NULL);
    int events[2];CHECK_EQ_INT(pipe(events),0);f->rd.ev_r=events[0];f->rd.ev_w=events[1];fcntl(events[0],F_SETFL,O_NONBLOCK);fcntl(events[1],F_SETFL,O_NONBLOCK);
    int commands[2];CHECK_EQ_INT(pipe(commands),0);f->rd.cmd_r=commands[0];f->rd.cmd_w=commands[1];fcntl(commands[0],F_SETFL,O_NONBLOCK);fcntl(commands[1],F_SETFL,O_NONBLOCK);
    f->context.settings=freerdp_settings_new(0);CHECK(f->context.settings!=NULL);f->context.update=&f->update;f->update.window=&f->window;
    f->context.input=&f->input;f->input.context=&f->context;f->input.MouseEvent=peer_release;
    freerdp_settings_set_uint32(f->context.settings,FreeRDP_DesktopWidth,1600);freerdp_settings_set_uint32(f->context.settings,FreeRDP_DesktopHeight,1000);
    freerdp_settings_set_bool(f->context.settings,FreeRDP_SupportGraphicsPipeline,TRUE);
    freerdp_settings_set_bool(f->context.settings,FreeRDP_GfxH264,TRUE);
    CHECK(apply_remote_application(f->context.settings,&f->rd.o));CHECK(freerdp_settings_get_bool(f->context.settings,FreeRDP_RemoteApplicationMode));
    CHECK(freerdp_settings_get_bool(f->context.settings,FreeRDP_SupportGraphicsPipeline));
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
static uint64_t rail_begin_move(rail_fixture *f,UINT16 type)
{
    RAIL_LOCALMOVESIZE_ORDER order={.windowId=10,.isMoveSizeStart=TRUE,.moveSizeType=type,.posX=7,.posY=8};
    CHECK_EQ_INT(f->channel.ServerLocalMoveSize(&f->channel,&order),CHANNEL_RC_OK);
    hb_rd_event event;uint64_t epoch=0;if(next_rail(f,HB_RD_RAIL_LOCAL_MOVE,&event)){
        CHECK_EQ_INT(event.id,10);CHECK(event.done>0);epoch=event.total;CHECK(epoch>0);
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){CHECK(cJSON_IsTrue(cJSON_GetObjectItem(json,"start")));
            CHECK_EQ_INT(cJSON_GetObjectItem(json,"type")->valueint,type);CHECK_EQ_INT(cJSON_GetObjectItem(json,"x")->valueint,7);cJSON_Delete(json);}hb_rd_event_clear(&event);
    }return epoch;
}
static void rail_resize_margins(void)
{
    for(int mode=0;mode<3;mode++){
        rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);rail_arc(&f);hb_rd_event event;
        if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
        UINT32 fields=WINDOW_ORDER_FIELD_WND_SIZE|WINDOW_ORDER_FIELD_WND_OFFSET;
        CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|fields,0,0,400,200,NULL,0));
        uint64_t gen=0;
        if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){gen=event.done;hb_rd_event_clear(&event);}
        RAIL_WINDOW_MOVE_ORDER outer={.windowId=10,.left=-27,.top=30,.right=387,.bottom=237};
        if(mode==0){
            WINDOW_ORDER_INFO info={.windowId=10,.fieldFlags=WINDOW_ORDER_FIELD_RESIZE_MARGIN_X|WINDOW_ORDER_FIELD_RESIZE_MARGIN_Y};
            WINDOW_STATE_ORDER state={.resizeMarginLeft=7,.resizeMarginRight=7,.resizeMarginBottom=7};
            CHECK(f.window.WindowUpdate(&f.context,&info,&state));
            f.expected_move=outer;
        }
        CHECK(hb_rd_rail_window(&f.rd,10,gen,HB_RD_RAIL_MOVE,-20,30,400,200,false));
        rail_drain_input(&f);CHECK_EQ_INT(f.move,1);
        f.expected_move=outer;
        for(int i=0;i<2;i++)
            CHECK(window_order(&f,10,fields,-13,30,mode==2?385:386,193,NULL,0));
        CHECK_EQ_INT(f.move,mode==1?2:1);
        rail_fixture_free(&f);
    }
}
static void rail_local_interactions(void)
{
    rail_resize_margins();
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);rail_arc(&f);hb_rd_event event;
    if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
    uint64_t generation=0;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){generation=event.done;hb_rd_event_clear(&event);}
    uint64_t epoch=rail_begin_move(&f,RAIL_WMSZ_MOVE);
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));
    CHECK_EQ_INT(f.move+f.releases,0);rail_drain_input(&f);CHECK_EQ_INT(f.move,1);CHECK_EQ_INT(f.releases,1);
    CHECK_EQ_STR(f.wire,"MR");
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));rail_drain_input(&f);CHECK_EQ_INT(f.move+f.releases,2);
    epoch=rail_begin_move(&f,RAIL_WMSZ_KEYMOVE);
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));rail_drain_input(&f);CHECK_EQ_INT(f.move,2);CHECK_EQ_INT(f.releases,1);
    CHECK_EQ_STR(f.wire,"MRM");
    epoch=rail_begin_move(&f,RAIL_WMSZ_BOTTOMRIGHT);
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));
    /* New interaction supersedes an already queued finish on the same window. */
    RAIL_LOCALMOVESIZE_ORDER restart={.windowId=10,.isMoveSizeStart=TRUE,.moveSizeType=RAIL_WMSZ_MOVE};
    CHECK_EQ_INT(f.channel.ServerLocalMoveSize(&f.channel,&restart),CHANNEL_RC_OK);
    if(next_rail(&f,HB_RD_RAIL_LOCAL_MOVE,&event)){CHECK_EQ_INT(event.total,epoch);CHECK(strstr(event.text,"false")!=NULL);hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_LOCAL_MOVE,&event)){CHECK(event.total>epoch);epoch=event.total;hb_rd_event_clear(&event);}
    rail_drain_input(&f);CHECK_EQ_INT(f.move+f.releases,3);
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));
    hb_rd_set_view_only(&f.rd,true);hb_rd_set_view_only(&f.rd,false);rail_drain_input(&f);CHECK_EQ_INT(f.move+f.releases,3);
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    epoch=rail_begin_move(&f,RAIL_WMSZ_MOVE);
    restart.isMoveSizeStart=FALSE;restart.moveSizeType=0;CHECK_EQ_INT(f.channel.ServerLocalMoveSize(&f.channel,&restart),CHANNEL_RC_OK);
    if(next_rail(&f,HB_RD_RAIL_LOCAL_MOVE,&event)){CHECK_EQ_INT(event.total,epoch);hb_rd_event_clear(&event);}
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));rail_drain_input(&f);CHECK_EQ_INT(f.move+f.releases,3);
    epoch=rail_begin_move(&f,RAIL_WMSZ_MOVE);
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));
    RAIL_MINMAXINFO_ORDER changed={.windowId=10,.minTrackWidth=500};CHECK_EQ_INT(f.channel.ServerMinMaxInfo(&f.channel,&changed),CHANNEL_RC_OK);
    rail_drain_input(&f);CHECK_EQ_INT(f.move,2);CHECK_EQ_INT(f.releases,2);
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    CHECK(!hb_rd_rail_move_finish(&f.rd,10,generation,0,-20,30,400,200,100,200));
    CHECK(!hb_rd_rail_move_finish(&f.rd,10,generation,epoch,32760,0,400,200,100,200));
    CHECK(!hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,-1,200));
    /* Window updates cannot be coalesced backwards across a drag start. */
    changed.minTrackWidth=0;CHECK_EQ_INT(f.channel.ServerMinMaxInfo(&f.channel,&changed),CHANNEL_RC_OK);
    restart.isMoveSizeStart=TRUE;restart.moveSizeType=RAIL_WMSZ_MOVE;CHECK_EQ_INT(f.channel.ServerLocalMoveSize(&f.channel,&restart),CHANNEL_RC_OK);
    CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_WND_OFFSET,500,600,0,0,NULL,0));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){CHECK_EQ_INT(event.x,0);hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_LOCAL_MOVE,&event)){epoch=event.total;hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){CHECK_EQ_INT(event.x,500);hb_rd_event_clear(&event);}
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));
    WINDOW_ORDER_INFO deleted={.windowId=10};CHECK(f.window.WindowDelete(&f.context,&deleted));
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW,0,0,0,0,NULL,0));rail_drain_input(&f);CHECK_EQ_INT(f.move+f.releases,4);
    rail_fixture_free(&f);
    for(UINT16 type=RAIL_WMSZ_LEFT;type<=RAIL_WMSZ_KEYSIZE;type++){
        rail_fixture_init(&f);rail_peer_bind(&f);rail_arc(&f);
        if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
        CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
        if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){generation=event.done;hb_rd_event_clear(&event);}
        epoch=rail_begin_move(&f,type);
        CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));rail_drain_input(&f);
        CHECK_EQ_INT(f.move,1);CHECK_EQ_INT(f.releases,type<RAIL_WMSZ_KEYMOVE?1:0);
        rail_fixture_free(&f);
    }
    rail_fixture_init(&f);rail_peer_bind(&f);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    restart.isMoveSizeStart=TRUE;
    CHECK_EQ_INT(f.channel.ServerLocalMoveSize(&f.channel,&restart),CHANNEL_RC_OK);CHECK(!hb_rd_next_event(&f.rd,&event));
    rail_arc(&f);if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
    hb_rd_set_view_only(&f.rd,true);
    CHECK_EQ_INT(f.channel.ServerLocalMoveSize(&f.channel,&restart),CHANNEL_RC_OK);CHECK(!hb_rd_next_event(&f.rd,&event));
    CHECK(!hb_rd_rail_move_finish(&f.rd,10,1,1,-20,30,400,200,100,200));hb_rd_set_view_only(&f.rd,false);
    epoch=rail_begin_move(&f,RAIL_WMSZ_MOVE);
    CHECK(hb_rd_rail_move_finish(&f.rd,10,1,epoch,-20,30,400,200,100,200));
    WINDOW_ORDER_INFO focus={.fieldFlags=WINDOW_ORDER_TYPE_DESKTOP|WINDOW_ORDER_FIELD_DESKTOP_ACTIVE_WND};
    MONITORED_DESKTOP_ORDER switched={.activeWindowId=20};CHECK(f.window.MonitoredDesktop(&f.context,&focus,&switched));
    if(next_rail(&f,HB_RD_RAIL_LOCAL_MOVE,&event)){CHECK_EQ_INT(event.total,epoch);hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_DESKTOP,&event))hb_rd_event_clear(&event);
    rail_drain_input(&f);CHECK_EQ_INT(f.move+f.releases,0);
    restart.windowId=999;CHECK_EQ_INT(f.channel.ServerLocalMoveSize(&f.channel,&restart),CHANNEL_RC_OK);CHECK(!hb_rd_next_event(&f.rd,&event));
    restart.windowId=10;restart.moveSizeType=12;CHECK_EQ_INT(f.channel.ServerLocalMoveSize(&f.channel,&restart),ERROR_INVALID_DATA);
    if(next_rail(&f,HB_RD_RAIL_UNAVAILABLE,&event)){CHECK_EQ_STR(event.text,"invalid_local_move");hb_rd_event_clear(&event);}rail_fixture_free(&f);
    rail_fixture_init(&f);rail_peer_bind(&f);rail_arc(&f);if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){generation=event.done;hb_rd_event_clear(&event);}
    epoch=rail_begin_move(&f,RAIL_WMSZ_KEYSIZE);
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));
    changed.minTrackWidth=500;CHECK_EQ_INT(f.channel.ServerMinMaxInfo(&f.channel,&changed),CHANNEL_RC_OK);
    f.expected_move=(RAIL_WINDOW_MOVE_ORDER){.windowId=10,.left=0,.top=0,.right=640,.bottom=400};
    rail_drain_input(&f);CHECK_EQ_INT(f.move,1);CHECK_EQ_INT(f.releases,0);CHECK_EQ_STR(f.wire,"M");
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){CHECK_EQ_INT(event.w,640);CHECK_EQ_INT(event.h,400);hb_rd_event_clear(&event);}
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));rail_drain_input(&f);CHECK_EQ_INT(f.move,1);
    rail_fixture_free(&f);
}
static void rail_owner_instances(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);hb_rd_event event;
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,400,200,NULL,0));
    WINDOW_ORDER_INFO ownership={.windowId=10,.fieldFlags=WINDOW_ORDER_TYPE_WINDOW|WINDOW_ORDER_FIELD_OWNER};
    WINDOW_STATE_ORDER owned={.ownerWindowId=20};CHECK(f.window.WindowUpdate(&f.context,&ownership,&owned));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){CHECK_EQ_STR(cJSON_GetObjectItem(json,"owner_generation")->valuestring,"0");cJSON_Delete(json);}hb_rd_event_clear(&event);
    }
    CHECK(window_order(&f,20,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
    uint64_t parent=0;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){CHECK_EQ_INT(event.id,20);parent=event.done;hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        CHECK_EQ_INT(event.id,10);cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){
            char expected[32];snprintf(expected,sizeof expected,"%llu",(unsigned long long)parent);
            CHECK_EQ_STR(cJSON_GetObjectItem(json,"owner_generation")->valuestring,expected);cJSON_Delete(json);
        }hb_rd_event_clear(&event);
    }
    WINDOW_ORDER_INFO removed={.windowId=20};CHECK(f.window.WindowDelete(&f.context,&removed));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_DELETED,&event))hb_rd_event_clear(&event);
    CHECK(window_order(&f,20,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
    uint64_t replacement=0;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){replacement=event.done;CHECK(replacement>parent);hb_rd_event_clear(&event);}
    CHECK(!hb_rd_next_event(&f.rd,&event));
    const WCHAR title[]={'T'};CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_TITLE,0,0,0,0,title,sizeof title));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){char expected[32];snprintf(expected,sizeof expected,"%llu",(unsigned long long)parent);
            CHECK_EQ_STR(cJSON_GetObjectItem(json,"owner_generation")->valuestring,expected);cJSON_Delete(json);}hb_rd_event_clear(&event);
    }
    CHECK(f.window.WindowUpdate(&f.context,&ownership,&owned));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){char expected[32];snprintf(expected,sizeof expected,"%llu",(unsigned long long)replacement);
            CHECK_EQ_STR(cJSON_GetObjectItem(json,"owner_generation")->valuestring,expected);cJSON_Delete(json);}hb_rd_event_clear(&event);
    }
    atomic_store(&f.rd.rail_window_sequence,UINT64_C(9007199254740992));
    CHECK(window_order(&f,30,WINDOW_ORDER_STATE_NEW,0,0,0,0,NULL,0));if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    owned.ownerWindowId=30;CHECK(f.window.WindowUpdate(&f.context,&ownership,&owned));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){CHECK_EQ_STR(cJSON_GetObjectItem(json,"owner_generation")->valuestring,"9007199254740993");cJSON_Delete(json);}hb_rd_event_clear(&event);
    }
    owned.ownerWindowId=0;CHECK(f.window.WindowUpdate(&f.context,&ownership,&owned));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){
        cJSON *json=cJSON_Parse(event.text);CHECK(json!=NULL);if(json){CHECK_EQ_STR(cJSON_GetObjectItem(json,"owner_generation")->valuestring,"0");cJSON_Delete(json);}hb_rd_event_clear(&event);
    }
    rail_fixture_free(&f);
}
static void rail_disabled_window_controls(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);rail_arc(&f);hb_rd_event event;
    if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE|WINDOW_ORDER_FIELD_STYLE,0,0,640,400,NULL,0));
    uint64_t generation=0;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){generation=event.done;hb_rd_event_clear(&event);}
    uint64_t epoch=rail_begin_move(&f,RAIL_WMSZ_MOVE);
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));
    const hb_rd_rail_action actions[]={HB_RD_RAIL_ACTIVATE,HB_RD_RAIL_MOVE,HB_RD_RAIL_CLOSE,HB_RD_RAIL_MINIMIZE,HB_RD_RAIL_MAXIMIZE,HB_RD_RAIL_RESTORE};
    for(size_t i=0;i<6;i++)CHECK(hb_rd_rail_window(&f.rd,10,generation,actions[i],-20,30,400,200,true));
    WINDOW_ORDER_INFO info={.windowId=10,.fieldFlags=WINDOW_ORDER_TYPE_WINDOW|WINDOW_ORDER_FIELD_STYLE};
    WINDOW_STATE_ORDER disabled={.style=WS_POPUP|WS_DISABLED};CHECK(f.window.WindowUpdate(&f.context,&info,&disabled));
    if(next_rail(&f,HB_RD_RAIL_LOCAL_MOVE,&event)){CHECK_EQ_INT(event.total,epoch);CHECK(strstr(event.text,"false")!=NULL);hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    rail_drain_input(&f);CHECK_EQ_INT(f.activate+f.move+f.close+f.minimize+f.maximize+f.restore+f.releases,0);
    RAIL_LOCALMOVESIZE_ORDER start={.windowId=10,.isMoveSizeStart=TRUE,.moveSizeType=RAIL_WMSZ_MOVE};
    CHECK_EQ_INT(f.channel.ServerLocalMoveSize(&f.channel,&start),CHANNEL_RC_OK);CHECK(!hb_rd_next_event(&f.rd,&event));
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_ACTIVATE,0,0,0,0,false));rail_drain_input(&f);CHECK_EQ_INT(f.deactivate,1);
    disabled.style=WS_POPUP;CHECK(f.window.WindowUpdate(&f.context,&info,&disabled));if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    CHECK(hb_rd_rail_move_finish(&f.rd,10,generation,epoch,-20,30,400,200,100,200));rail_drain_input(&f);CHECK_EQ_INT(f.move+f.releases,0);
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_CLOSE,0,0,0,0,false));rail_drain_input(&f);CHECK_EQ_INT(f.close,1);
    CHECK(hb_rd_rail_window(&f.rd,10,generation,HB_RD_RAIL_ACTIVATE,0,0,0,0,true));
    disabled.extendedStyle=WS_EX_NOACTIVATE;CHECK(f.window.WindowUpdate(&f.context,&info,&disabled));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    rail_drain_input(&f);CHECK_EQ_INT(f.activate,0);
    rail_fixture_free(&f);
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
    opts.remote_app_arguments=NULL;opts.remote_app_local_move=true;CHECK(hb_rd_new(&opts)==NULL);
}
static void rail_reply(rail_fixture *f,const char *program,UINT16 status)
{
    size_t count=0;WCHAR *text=program?ConvertUtf8ToWCharAlloc(program,&count):NULL;
    RAIL_EXEC_RESULT_ORDER result={.execResult=status,.exeOrFile={.string=text,.length=(UINT16)(count*2)}};
    CHECK_EQ_INT(f->channel.ServerExecuteResult(&f->channel,&result),CHANNEL_RC_OK);free(text);
}
static void rail_additional_launches(void)
{
    rail_fixture f;rail_fixture_init(&f);hb_rd_event event;
    CHECK(!hb_rd_rail_can_launch(&f.rd));CHECK_EQ_INT(hb_rd_rail_launch(&f.rd,"other.exe",NULL,NULL),0);
    rail_peer_bind(&f);rail_arc(&f);if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
    CHECK(!hb_rd_rail_can_launch(&f.rd));rail_reply(&f,NULL,RAIL_EXEC_S_OK);
    if(next_rail(&f,HB_RD_RAIL_APP_STARTED,&event)){CHECK_EQ_INT(event.id,0);hb_rd_event_clear(&event);}
    CHECK(hb_rd_rail_can_launch(&f.rd));
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,640,400,NULL,0));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    char program[]="C:\\Other Apps\\editor.exe",arguments[]="--literal \"a b\"",directory[]="C:\\Other Apps";
    f.extra_program="C:\\Other Apps\\editor.exe";f.extra_arguments="--literal \"a b\"";f.extra_directory="C:\\Other Apps";
    uint64_t id=hb_rd_rail_launch(&f.rd,program,arguments,directory);CHECK(id>0);CHECK(!hb_rd_rail_can_launch(&f.rd));
    program[0]='X';arguments[0]='X';directory[0]='X'; /* API owns all three strings. */
    CHECK_EQ_INT(hb_rd_rail_launch(&f.rd,"duplicate.exe",NULL,NULL),0);rail_drain_input(&f);CHECK_EQ_INT(f.execute,2);
    rail_reply(&f,"unrelated.exe",RAIL_EXEC_S_OK);CHECK(!hb_rd_next_event(&f.rd,&event));CHECK(!hb_rd_rail_can_launch(&f.rd));
    rail_reply(&f,f.extra_program,RAIL_EXEC_S_OK);
    if(next_rail(&f,HB_RD_RAIL_APP_STARTED,&event)){CHECK_EQ_INT(event.id,id);hb_rd_event_clear(&event);}
    CHECK(hb_rd_rail_can_launch(&f.rd));CHECK_EQ_INT(f.system,1);CHECK_EQ_INT(f.info,1);
    f.extra_program="||published";f.extra_arguments=NULL;f.extra_directory=NULL;
    uint64_t denied=hb_rd_rail_launch(&f.rd,f.extra_program,NULL,NULL);CHECK(denied>id);rail_drain_input(&f);CHECK_EQ_INT(f.execute,3);
    rail_reply(&f,f.extra_program,RAIL_EXEC_E_NOT_IN_ALLOWLIST);
    if(next_rail(&f,HB_RD_RAIL_EXEC_FAILED,&event)){CHECK_EQ_INT(event.id,denied);CHECK_EQ_INT(event.done,RAIL_EXEC_E_NOT_IN_ALLOWLIST);CHECK_EQ_STR(event.text,"not_in_allowlist");hb_rd_event_clear(&event);}
    CHECK(hb_rd_rail_can_launch(&f.rd));
    CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_WND_OFFSET,20,30,0,0,NULL,0));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event); /* Existing windows remain live. */
    CHECK_EQ_INT(hb_rd_rail_launch(&f.rd,"bad\nprogram",NULL,NULL),0);CHECK_EQ_INT(hb_rd_rail_launch(&f.rd,"",NULL,NULL),0);
    CHECK(hb_rd_rail_can_launch(&f.rd));
    id=hb_rd_rail_launch(&f.rd,f.extra_program,NULL,NULL);CHECK(id>denied);
    hb_rd_set_view_only(&f.rd,true);hb_rd_set_view_only(&f.rd,false);rail_drain_input(&f);CHECK_EQ_INT(f.execute,3);
    if(next_rail(&f,HB_RD_RAIL_EXEC_FAILED,&event)){CHECK_EQ_INT(event.id,id);CHECK_EQ_STR(event.text,"request_revoked");hb_rd_event_clear(&event);}
    CHECK(hb_rd_rail_can_launch(&f.rd));
    id=hb_rd_rail_launch(&f.rd,f.extra_program,NULL,NULL);CHECK(id>denied);
    WINDOW_ORDER_INFO reset={.fieldFlags=WINDOW_ORDER_TYPE_DESKTOP|WINDOW_ORDER_FIELD_DESKTOP_ARC_BEGAN};
    CHECK(f.window.MonitoredDesktop(&f.context,&reset,NULL));CHECK(!hb_rd_rail_can_launch(&f.rd));
    if(next_rail(&f,HB_RD_RAIL_CLEARED,&event))hb_rd_event_clear(&event);
    rail_arc(&f);rail_drain_input(&f);CHECK_EQ_INT(f.execute,3);
    if(next_rail(&f,HB_RD_RAIL_EXEC_FAILED,&event)){CHECK_EQ_INT(event.id,id);CHECK_EQ_STR(event.text,"request_revoked");hb_rd_event_clear(&event);}
    CHECK(hb_rd_rail_can_launch(&f.rd));
    id=hb_rd_rail_launch(&f.rd,f.extra_program,NULL,NULL);CHECK(id>denied);
    hb_rd_set_view_only(&f.rd,true);rail_drain_input(&f);CHECK_EQ_INT(f.execute,3);
    if(next_rail(&f,HB_RD_RAIL_EXEC_FAILED,&event)){CHECK_EQ_INT(event.id,id);CHECK_EQ_STR(event.text,"view_only");hb_rd_event_clear(&event);}
    hb_rd_set_view_only(&f.rd,false);CHECK(hb_rd_rail_can_launch(&f.rd));
    hb_rd_set_view_only(&f.rd,true);CHECK_EQ_INT(hb_rd_rail_launch(&f.rd,f.extra_program,NULL,NULL),0);hb_rd_set_view_only(&f.rd,false);
    f.rd.closing=true;CHECK(!hb_rd_rail_can_launch(&f.rd));CHECK_EQ_INT(hb_rd_rail_launch(&f.rd,f.extra_program,NULL,NULL),0);
    rail_fixture_free(&f);
}
static void rail_additional_unknown_result(void)
{
    for(int send_failed=0;send_failed<2;send_failed++){
        rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);rail_arc(&f);hb_rd_event event;
        if(next_rail(&f,HB_RD_RAIL_READY,&event))hb_rd_event_clear(&event);
        rail_reply(&f,NULL,RAIL_EXEC_E_FILE_NOT_FOUND);
        if(next_rail(&f,HB_RD_RAIL_EXEC_FAILED,&event))hb_rd_event_clear(&event);
        f.extra_program="second.exe";f.fail_execute=send_failed!=0;
        uint64_t id=hb_rd_rail_launch(&f.rd,f.extra_program,NULL,NULL);CHECK(id>0);rail_drain_input(&f);CHECK_EQ_INT(f.execute,2);
        if(!send_failed)hb__rd_rail_tick(f.backend.rail,GetTickCount64()+30000);
        if(next_rail(&f,HB_RD_RAIL_EXEC_FAILED,&event)){
            CHECK_EQ_INT(event.id,id);CHECK_EQ_INT(event.done,0);CHECK_EQ_STR(event.text,send_failed?"execute_send_failed":"execute_response_timeout");hb_rd_event_clear(&event);
        }
        hb__rd_rail_tick(f.backend.rail,GetTickCount64()+60000);CHECK(!hb_rd_next_event(&f.rd,&event));
        CHECK(!hb_rd_rail_can_launch(&f.rd));CHECK_EQ_INT(hb_rd_rail_launch(&f.rd,f.extra_program,NULL,NULL),0);
        rail_arc(&f);CHECK_EQ_INT(f.execute,2);
        rail_reply(&f,"wrong.exe",RAIL_EXEC_S_OK);CHECK(!hb_rd_next_event(&f.rd,&event));CHECK(!hb_rd_rail_can_launch(&f.rd));
        rail_reply(&f,f.extra_program,RAIL_EXEC_S_OK);
        if(next_rail(&f,HB_RD_RAIL_APP_STARTED,&event)){CHECK_EQ_INT(event.id,id);hb_rd_event_clear(&event);}
        CHECK(hb_rd_rail_can_launch(&f.rd));CHECK_EQ_INT(f.execute,2);rail_fixture_free(&f);
    }
}
static void rail_icons(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);
    CHECK_EQ_INT(freerdp_settings_get_uint32(f.context.settings,FreeRDP_RemoteAppNumIconCaches),HB_RAIL_ICON_CACHES);
    CHECK_EQ_INT(freerdp_settings_get_uint32(f.context.settings,FreeRDP_RemoteAppNumIconCacheEntries),HB_RAIL_ICON_ENTRIES);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,100,100,NULL,0));
    hb_rd_event event;uint64_t generation=0;
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){generation=event.done;hb_rd_event_clear(&event);}
    BYTE pixels[]={11,22,33,44,55,66,77,88,99,110,121,132,143,154,165,176};
    const BYTE expected[]={99,110,121,132,143,154,165,176,11,22,33,44,55,66,77,88};
    ICON_INFO icon={.width=2,.height=2,.bpp=32,.bitsColor=pixels,.cbBitsColor=sizeof pixels};
    WINDOW_ICON_ORDER order={.iconInfo=&icon};WINDOW_ORDER_INFO info={.windowId=10,.fieldFlags=WINDOW_ORDER_ICON};
    CHECK(f.window.WindowIcon(&f.context,&info,&order));memset(pixels,0,sizeof pixels);
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){
        CHECK_EQ_INT(event.id,10);CHECK_EQ_INT(event.done,generation);CHECK_EQ_INT(event.x,0);
        CHECK_EQ_INT(event.w,2);CHECK_EQ_INT(event.h,2);CHECK(event.px&&memcmp(event.px,expected,sizeof expected)==0);hb_rd_event_clear(&event);
    }
    WINDOW_CACHED_ICON_ORDER cached={0};info.fieldFlags=WINDOW_ORDER_CACHED_ICON|WINDOW_ORDER_FIELD_ICON_BIG;
    CHECK(f.window.WindowCachedIcon(&f.context,&info,&cached));
    /* Replacing cache data cannot mutate an event already in the UI queue. */
    CHECK(f.window.WindowIcon(&f.context,&(WINDOW_ORDER_INFO){.windowId=99,.fieldFlags=WINDOW_ORDER_ICON},&order));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){
        CHECK_EQ_INT(event.x,1);CHECK(event.px&&memcmp(event.px,expected,sizeof expected)==0);hb_rd_event_clear(&event);
    }
    /* Both icon sizes coalesce independently, without crossing delete/reuse. */
    info.fieldFlags=WINDOW_ORDER_CACHED_ICON;
    for(int i=0;i<50;i++)CHECK(f.window.WindowCachedIcon(&f.context,&info,&cached));
    info.fieldFlags|=WINDOW_ORDER_FIELD_ICON_BIG;CHECK(f.window.WindowCachedIcon(&f.context,&info,&cached));
    CHECK(f.window.WindowDelete(&f.context,&info));
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,100,100,NULL,0));
    info.fieldFlags=WINDOW_ORDER_CACHED_ICON;CHECK(f.window.WindowCachedIcon(&f.context,&info,&cached));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK_EQ_INT(event.done,generation);CHECK_EQ_INT(event.x,0);hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK_EQ_INT(event.done,generation);CHECK_EQ_INT(event.x,1);hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_WINDOW_DELETED,&event))hb_rd_event_clear(&event);
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event)){CHECK(event.done>generation);generation=event.done;hb_rd_event_clear(&event);}
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK_EQ_INT(event.done,generation);hb_rd_event_clear(&event);}
    CHECK(!hb_rd_next_event(&f.rd,&event));
    /* Uncached and overlay icons must not overwrite a regular cache slot. */
    icon.cacheId=0xff;pixels[0]=123;info.fieldFlags=WINDOW_ORDER_ICON;CHECK(f.window.WindowIcon(&f.context,&info,&order));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event))hb_rd_event_clear(&event);
    CHECK(f.window.WindowCachedIcon(&f.context,&info,&cached));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK_EQ_INT(event.px[8],0);hb_rd_event_clear(&event);}
    icon.cacheId=0;info.fieldFlags|=WINDOW_ORDER_FIELD_ICON_OVERLAY;CHECK(f.window.WindowIcon(&f.context,&info,&order));
    CHECK(!hb_rd_next_event(&f.rd,&event));
    /* Overlay data can be cached without becoming the main window icon. */
    info.fieldFlags=WINDOW_ORDER_CACHED_ICON;CHECK(f.window.WindowCachedIcon(&f.context,&info,&cached));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK_EQ_INT(event.px[8],123);hb_rd_event_clear(&event);}
    /* A different channel cannot reuse another channel's cached bytes. */
    RailClientContext replacement=f.channel;hb__rd_rail_bind(f.backend.rail,&replacement);
    CHECK(f.window.WindowCachedIcon(&f.context,&info,&cached));CHECK(!hb_rd_next_event(&f.rd,&event));
    rail_fixture_free(&f);
}
static gdiGfxSurface *graphics_surfaces[8];
static void *graphics_get_surface(RdpgfxClientContext *gfx,UINT16 id)
{(void)gfx;return id<8?graphics_surfaces[id]:NULL;}
static UINT graphics_delete_surface(RdpgfxClientContext *gfx,const RDPGFX_DELETE_SURFACE_PDU *order)
{
    gdiGfxSurface *surface=graphics_get_surface(gfx,order->surfaceId);
    if(surface&&gfx->UnmapWindowForSurface)gfx->UnmapWindowForSurface(gfx,surface->windowId);
    if(order->surfaceId<8)graphics_surfaces[order->surfaceId]=NULL;
    return CHANNEL_RC_OK;
}
static void rail_graphics_replacement(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);
    rdpGdi gdi={.context=&f.context};
    RdpgfxClientContext gfx={.custom=&gdi,.GetSurfaceData=graphics_get_surface,.DeleteSurface=graphics_delete_surface};
    InitializeCriticalSection(&gfx.mux);memset(graphics_surfaces,0,sizeof graphics_surfaces);
    hb__rd_rail_graphics(&gfx);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,100,100,NULL,0));
    hb_rd_event event;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    BYTE bytes[4]={11,22,33,255};
    gdiGfxSurface old={.windowId=10,.surfaceId=5,.windowMapped=TRUE,.data=bytes,
        .format=PIXEL_FORMAT_BGRA32,.width=1,.height=1,.mappedWidth=1,.mappedHeight=1,.scanline=4};
    gdiGfxSurface fresh=old;fresh.surfaceId=6;
    region16_init(&old.invalidRegion);region16_init(&fresh.invalidRegion);
    graphics_surfaces[5]=&old;graphics_surfaces[6]=&fresh;
    CHECK_EQ_INT(gfx.MapWindowForSurface(&gfx,5,10),CHANNEL_RC_OK);
    CHECK_EQ_INT(gfx.MapWindowForSurface(&gfx,6,10),CHANNEL_RC_OK);
    const RDPGFX_DELETE_SURFACE_PDU delete_old={.surfaceId=5},delete_fresh={.surfaceId=6};
    CHECK_EQ_INT(gfx.DeleteSurface(&gfx,&delete_old),CHANNEL_RC_OK);
    CHECK(!hb_rd_next_event(&f.rd,&event));hb_rd_event_clear(&event);
    CHECK_EQ_INT(gfx.UpdateWindowFromSurface(&gfx,&fresh),CHANNEL_RC_OK);
    if(next_rail(&f,HB_RD_RAIL_WINDOW_FRAME,&event)){
        CHECK(event.px&&event.px[0]==11&&event.done==1);hb_rd_event_clear(&event);
    }
    CHECK_EQ_INT(gfx.DeleteSurface(&gfx,&delete_fresh),CHANNEL_RC_OK);
    if(next_rail(&f,HB_RD_RAIL_WINDOW_FRAME,&event)){
        CHECK(!event.px&&!event.w&&!event.h&&event.done==1);hb_rd_event_clear(&event);
    }
    DeleteCriticalSection(&gfx.mux);region16_uninit(&old.invalidRegion);region16_uninit(&fresh.invalidRegion);
    rail_fixture_free(&f);
}
static void rail_graphics(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);
    rdpGdi gdi={.context=&f.context};
    RdpgfxClientContext gfx={.custom=&gdi,.GetSurfaceData=graphics_get_surface,.DeleteSurface=graphics_delete_surface};
    InitializeCriticalSection(&gfx.mux);memset(graphics_surfaces,0,sizeof graphics_surfaces);
    hb__rd_rail_graphics(&gfx);
    BYTE bytes[24]={1,2,3,255,4,5,6,255,0,0,0,0,7,8,9,255,10,11,12,255};
    gdiGfxSurface surface={.windowId=10,.surfaceId=5,.windowMapped=TRUE,
        .format=PIXEL_FORMAT_BGRA32,.width=3,.height=2,.mappedWidth=2,.mappedHeight=2,.scanline=12,.data=bytes};
    region16_init(&surface.invalidRegion);
    graphics_surfaces[5]=&surface;
    CHECK_EQ_INT(gfx.MapWindowForSurface(&gfx,5,10),CHANNEL_RC_OK);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,100,100,NULL,0));
    hb_rd_event event;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    CHECK_EQ_INT(gfx.UpdateWindowFromSurface(&gfx,&surface),CHANNEL_RC_OK);
    bytes[0]=99;
    const RECTANGLE_16 damage={0,0,1,1};
    CHECK(region16_union_rect(&surface.invalidRegion,&surface.invalidRegion,&damage));
    CHECK_EQ_INT(gfx.UpdateWindowFromSurface(&gfx,&surface),CHANNEL_RC_OK);
    bytes[0]=0;
    if(next_rail(&f,HB_RD_RAIL_WINDOW_FRAME,&event)){
        CHECK(event.done==1&&event.id==10&&event.w==2&&event.h==2);
        CHECK(event.px&&event.px[0]==99&&event.px[8]==7);
        CHECK(event.total==2);
        CHECK(!event.hx&&!event.hy);
        hb_rd_event_clear(&event);
    }
    const RECTANGLE_16 right={1,1,3,2},left={0,1,1,2};
    CHECK(region16_union_rect(&surface.invalidRegion,&surface.invalidRegion,&right));
    CHECK_EQ_INT(gfx.UpdateWindowFromSurface(&gfx,&surface),CHANNEL_RC_OK);
    if(next_rail(&f,HB_RD_RAIL_WINDOW_FRAME,&event)){
        CHECK(event.x==1&&event.y==1&&event.hx==2&&event.hy==2);
        hb_rd_event_clear(&event);
    }
    bytes[16]=47;
    CHECK(region16_union_rect(&surface.invalidRegion,&surface.invalidRegion,&right));
    CHECK_EQ_INT(gfx.UpdateWindowFromSurface(&gfx,&surface),CHANNEL_RC_OK);
    const uintptr_t queued=f.rd.ev_head?(uintptr_t)f.rd.ev_head->ev.px:0;
    hb_rd_event patch={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_WINDOW_FRAME,.id=10,.done=2,
        .w=2,.h=2,.hx=1,.hy=1};
    CHECK(!hb__rd_patch_rail_frame(&f.rd,&patch,bytes,12));
    patch.done=1;patch.w=3;
    CHECK(!hb__rd_patch_rail_frame(&f.rd,&patch,bytes,12));
    patch.w=2;
    bytes[12]=23;
    CHECK(region16_union_rect(&surface.invalidRegion,&surface.invalidRegion,&left));
    CHECK_EQ_INT(gfx.UpdateWindowFromSurface(&gfx,&surface),CHANNEL_RC_OK);
    bytes[16]=51;
    CHECK(region16_union_rect(&surface.invalidRegion,&surface.invalidRegion,&right));
    CHECK_EQ_INT(gfx.UpdateWindowFromSurface(&gfx,&surface),CHANNEL_RC_OK);
    bytes[12]=bytes[16]=0;
    if(next_rail(&f,HB_RD_RAIL_WINDOW_FRAME,&event)){
        CHECK((uintptr_t)event.px==queued);
        CHECK(event.total==3);
        CHECK(!hb__rd_patch_rail_frame(&f.rd,&patch,bytes,12));
        CHECK(event.px&&event.px[0]==0&&event.px[4]==4&&event.px[8]==23&&event.px[12]==51);
        CHECK(event.x==0&&event.y==1&&event.hx==2&&event.hy==2);
        hb_rd_event_clear(&event);
    }
    const RDPGFX_DELETE_SURFACE_PDU delete_surface={.surfaceId=5};
    CHECK_EQ_INT(gfx.DeleteSurface(&gfx,&delete_surface),CHANNEL_RC_OK);
    if(next_rail(&f,HB_RD_RAIL_WINDOW_FRAME,&event)){
        CHECK(event.done==1&&event.id==10&&!event.px&&!event.w&&!event.h);
        hb_rd_event_clear(&event);
    }
    CHECK_EQ_INT(gfx.UpdateWindowFromSurface(&gfx,&surface),CHANNEL_RC_OK);
    CHECK(!hb_rd_next_event(&f.rd,&event));
    region16_uninit(&surface.invalidRegion);
    DeleteCriticalSection(&gfx.mux);
    rail_fixture_free(&f);
}
static void rail_icon_decoding(void)
{
    rail_fixture f;rail_fixture_init(&f);rail_peer_bind(&f);
    CHECK(window_order(&f,10,WINDOW_ORDER_STATE_NEW|WINDOW_ORDER_FIELD_WND_SIZE,0,0,100,100,NULL,0));
    hb_rd_event event;if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    BYTE palette[]={0,0,255,0,255,0,0,0},indices[]={1,0,0,1},mask[]={0,0,0,0,0x80,0,0,0};
    ICON_INFO icon={.width=2,.height=2,.bpp=8,.bitsColor=indices,.cbBitsColor=sizeof indices,
        .colorTable=palette,.cbColorTable=sizeof palette,.bitsMask=mask,.cbBitsMask=sizeof mask};
    WINDOW_ICON_ORDER order={.iconInfo=&icon};WINDOW_ORDER_INFO info={.windowId=10,.fieldFlags=WINDOW_ORDER_ICON};
    CHECK(f.window.WindowIcon(&f.context,&info,&order));
    const BYTE expected[]={0,0,255,0,255,0,0,255,255,0,0,255,0,0,255,255};
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK(event.px&&memcmp(event.px,expected,sizeof expected)==0);hb_rd_event_clear(&event);}
    BYTE mono[]={0xbf,0xff,0xff,0xff,0x7f,0xff,0xff,0xff},packed[]={0x10,0x01};
    icon.bpp=1;icon.bitsColor=mono;icon.cbBitsColor=sizeof mono;
    CHECK(f.window.WindowIcon(&f.context,&info,&order));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK(event.px&&memcmp(event.px,expected,sizeof expected)==0);hb_rd_event_clear(&event);}
    icon.bpp=4;icon.bitsColor=packed;icon.cbBitsColor=sizeof packed;
    CHECK(f.window.WindowIcon(&f.context,&info,&order));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK(event.px&&memcmp(event.px,expected,sizeof expected)==0);hb_rd_event_clear(&event);}
    BYTE rgb15[]={0x1f,0,0,0x7c,0,0x7c,0x1f,0};icon.bpp=16;icon.bitsColor=rgb15;icon.cbBitsColor=sizeof rgb15;icon.colorTable=NULL;icon.cbColorTable=0;
    CHECK(f.window.WindowIcon(&f.context,&info,&order));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK(event.px&&memcmp(event.px,expected,sizeof expected)==0);hb_rd_event_clear(&event);}
    BYTE rgb24[]={0,0,255,255,0,0,255,0,0,0,0,255};icon.bpp=24;icon.bitsColor=rgb24;icon.cbBitsColor=sizeof rgb24;
    CHECK(f.window.WindowIcon(&f.context,&info,&order));
    if(next_rail(&f,HB_RD_RAIL_WINDOW_ICON,&event)){CHECK(event.px&&memcmp(event.px,expected,sizeof expected)==0);hb_rd_event_clear(&event);}
    /* Bad lengths, missing data, formats and out-of-range caches are optional
     * icon failures, never a partial icon or a fatal desktop error. */
    const ICON_INFO invalid[]={
        {.width=257,.height=1,.bpp=32,.bitsColor=rgb24,.cbBitsColor=sizeof rgb24},
        {.width=1,.height=0,.bpp=32,.bitsColor=rgb24,.cbBitsColor=sizeof rgb24},
        {.width=2,.height=2,.bpp=32,.bitsColor=rgb24,.cbBitsColor=sizeof rgb24},
        {.width=2,.height=2,.bpp=24,.bitsColor=rgb24,.cbBitsColor=65536},
        {.width=2,.height=2,.bpp=24,.bitsColor=rgb24,.cbBitsColor=sizeof rgb24,.cbBitsMask=8},
        {.width=2,.height=2,.bpp=24,.bitsColor=rgb24,.cbBitsColor=sizeof rgb24,.bitsMask=mask,.cbBitsMask=1},
        {.width=2,.height=2,.bpp=8,.bitsColor=indices,.cbBitsColor=4,.cbColorTable=1024},
        {.width=2,.height=2,.bpp=8,.bitsColor=indices,.cbBitsColor=4,.colorTable=palette,.cbColorTable=3},
        {.width=2,.height=2,.bpp=4,.bitsColor=indices,.cbBitsColor=4},
        {.width=2,.height=2,.bpp=1,.bitsColor=mono,.cbBitsColor=7,.colorTable=palette,.cbColorTable=8},
        {.width=2,.height=2,.bpp=4,.bitsColor=packed,.cbBitsColor=2,.colorTable=palette,.cbColorTable=4},
        {.width=2,.height=2,.bpp=24,.bitsColor=rgb24,.cbBitsColor=sizeof rgb24,.cacheId=3},
        {.width=2,.height=2,.bpp=24,.bitsColor=rgb24,.cbBitsColor=sizeof rgb24,.cacheEntry=12},
    };
    WINDOW_CACHED_ICON_ORDER cached={0};
    for(size_t i=0;i<sizeof invalid/sizeof invalid[0];i++){
        ICON_INFO bad=invalid[i];order.iconInfo=&bad;CHECK(f.window.WindowIcon(&f.context,&info,&order));CHECK(!hb_rd_next_event(&f.rd,&event));
    }
    CHECK(f.window.WindowCachedIcon(&f.context,&info,&cached));CHECK(!hb_rd_next_event(&f.rd,&event));
    cached.cachedIcon.cacheId=0xff;CHECK(f.window.WindowCachedIcon(&f.context,&info,&cached));CHECK(!hb_rd_next_event(&f.rd,&event));
    CHECK(window_order(&f,10,WINDOW_ORDER_FIELD_WND_OFFSET,10,20,0,0,NULL,0));
    if(next_rail(&f,HB_RD_RAIL_WINDOW,&event))hb_rd_event_clear(&event);
    rail_fixture_free(&f);
}
static void rail_local_move_capability(void)
{
    rail_fixture f;rail_fixture_init(&f);
    CHECK_EQ_INT(freerdp_settings_get_uint32(f.context.settings,FreeRDP_RemoteAppFeatureFlags),0);
    const UINT32 support=RAIL_LEVEL_SUPPORTED|RAIL_LEVEL_HANDSHAKE_EX_SUPPORTED;
    CHECK_EQ_INT(freerdp_settings_get_uint32(f.context.settings,FreeRDP_RemoteApplicationSupportMask),support);
    f.rd.o.remote_app_local_move=true;CHECK(apply_remote_application(f.context.settings,&f.rd.o));
    CHECK_EQ_INT(freerdp_settings_get_uint32(f.context.settings,FreeRDP_RemoteApplicationSupportMask),support);
    CHECK_EQ_INT(freerdp_settings_get_uint32(f.context.settings,FreeRDP_RemoteAppFeatureFlags),(TS_RAIL_CLIENTSTATUS_ALLOWLOCALMOVESIZE|TS_RAIL_CLIENTSTATUS_WINDOW_RESIZE_MARGIN_SUPPORTED));
    rail_peer_bind(&f);CHECK_EQ_INT(f.info,0);CHECK_EQ_INT(f.execute,0);rail_arc(&f);
    CHECK_EQ_INT(f.info,1);CHECK_EQ_INT(f.system,1);CHECK_EQ_INT(f.execute,1);rail_arc(&f);CHECK_EQ_INT(f.info,1);
    rail_fixture_free(&f);
    hb_rd rd={0};hb_rd_opts options={.proto=HB_RD_RDP,.remote_app="app.exe",.remote_app_local_move=true,.remote_app_avc420=true};
    CHECK(hb__rd_opts_copy(&rd,&options));options.remote_app_local_move=false;CHECK(rd.o.remote_app_local_move);
    CHECK_EQ_INT(hb__rd_rail_client_flags(&rd.o),(TS_RAIL_CLIENTSTATUS_ALLOWLOCALMOVESIZE|TS_RAIL_CLIENTSTATUS_WINDOW_RESIZE_MARGIN_SUPPORTED));hb__rd_opts_free(&rd);
    hb_rd_opts desktop={.remote_app_local_move=true};CHECK_EQ_INT(hb__rd_rail_client_flags(&desktop),0);
    rdpSettings *avc_settings=freerdp_settings_new(0);
    CHECK(avc_settings!=NULL);
    for(int available=0;available<=1;++available){
        freerdp_settings_set_bool(avc_settings,FreeRDP_GfxH264,available);
        CHECK(apply_remote_application(avc_settings,&options));
        CHECK_EQ_INT(freerdp_settings_get_bool(avc_settings,FreeRDP_GfxH264),available);
        CHECK(!freerdp_settings_get_bool(avc_settings,FreeRDP_GfxAVC444));
        CHECK(!freerdp_settings_get_bool(avc_settings,FreeRDP_GfxAVC444v2));
    }
    freerdp_settings_free(avc_settings);
}
int main(void)
{
    CHECK_EQ_INT(classify_rdp_error(FREERDP_ERROR_CONNECT_TRANSPORT_FAILED,true),HB_RD_ERR_DISCONNECTED);
    CHECK_EQ_INT(classify_rdp_error(FREERDP_ERROR_CONNECT_TRANSPORT_FAILED,false),HB_RD_ERR_REFUSED);
    CHECK_EQ_INT(hb_core_init(),0);rail_options();rail_startup();rail_results_and_timeouts();rail_windows();rail_invalid_and_limits();rail_window_controls();rail_window_limits();rail_local_interactions();rail_owner_instances();rail_disabled_window_controls();rail_local_move_capability();rail_icons();rail_icon_decoding();rail_graphics();rail_graphics_replacement();rail_additional_launches();rail_additional_unknown_result();
    printf("rd_rdp_rail: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
