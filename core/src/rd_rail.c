#include "rd_rail.h"
#include "cJSON.h"
#include <freerdp/window.h>
#include <freerdp/gdi/gfx.h>
#include <freerdp/gdi/gdi.h>
#include <freerdp/codec/color.h>
#include <winpr/string.h>
#include <winpr/sysinfo.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

#define RAIL_WINDOWS 256
#define RAIL_TIMEOUT 15000
#define RAIL_RECTS 256
typedef struct {
    uint64_t generation;
    uint64_t owner_generation;
    bool owner_pending;
    uint32_t id,owner,style,extended,show,client_width,client_height;
    int32_t x,y,width,height,client_x,client_y;
    int32_t delta_x,delta_y,visible_x,visible_y;
    uint32_t margin_left,margin_right,margin_top,margin_bottom;
    bool margins_known,check_move;
    int32_t moved_x,moved_y;
    uint64_t moved_policy;
    uint32_t rect_count,visible_count;
    bool rects_known,visibility_known,client_offset_known;
    bool minmax_known;
    RAIL_MINMAXINFO_ORDER minmax;
    RECTANGLE_16 rects[RAIL_RECTS],visibility[RAIL_RECTS];
    char title[8193];
} rail_window;
static UINT rail_send_move(hb_rd_rail *,const rail_window *,int,int,int,int);
typedef struct { uint8_t *pixels; uint32_t width,height; } rail_icon;
typedef struct {
    uint32_t id;
    uint16_t surface;
    uint64_t generation;
    bool initial;
} rail_mapping;
struct hb_rd_rail {
    hb_rd *rd;rdpContext *context;RailClientContext *channel;
    pthread_mutex_t mutex;
    bool arc_ready,ready,exec_sent,result_received,failed;
    uint64_t deadline;
    uint64_t launch_id;
    char *launch_program;
    rail_window windows[RAIL_WINDOWS];size_t count;
    UINT32 active,zorder[RAIL_WINDOWS],z_count;
    uint64_t move_sequence,move_generation,move_epoch,move_policy;
    UINT32 move_window;
    UINT16 move_type;
    rail_icon icons[HB_RAIL_ICON_CACHES][HB_RAIL_ICON_ENTRIES];
    rail_mapping mappings[RAIL_WINDOWS];
    pcRdpgfxDeleteSurface delete_surface;
};

static uint64_t window_generation(hb_rd_rail *r,uint32_t id)
{
    for(size_t i=0;i<r->count;i++)if(r->windows[i].id==id)return r->windows[i].generation;
    return 0;
}
static hb_rd_rail *graphics_rail(RdpgfxClientContext *gfx)
{
    rdpGdi *gdi=gfx->custom;
    return gdi ? hb__rd_rdp_rail_context(gdi->context) : NULL;
}
static UINT map_window(RdpgfxClientContext *gfx,UINT16 surface,UINT64 id)
{
    hb_rd_rail *r=graphics_rail(gfx);
    if(!r||!id||id>UINT32_MAX)return CHANNEL_RC_OK;
    pthread_mutex_lock(&r->mutex);
    rail_mapping *slot=NULL;
    for(size_t i=0;i<RAIL_WINDOWS;i++){
        rail_mapping *m=&r->mappings[i];
        if(m->id==id||m->surface==surface)*m=(rail_mapping){0};
        if(!m->id&&!slot)slot=m;
    }
    if(slot)*slot=(rail_mapping){(uint32_t)id,surface,window_generation(r,id),true};
    pthread_mutex_unlock(&r->mutex);
    return CHANNEL_RC_OK;
}
static UINT delete_window_surface(RdpgfxClientContext *gfx,const RDPGFX_DELETE_SURFACE_PDU *order)
{
    hb_rd_rail *r=graphics_rail(gfx);
    if(!r||!order)return ERROR_INTERNAL_ERROR;
    EnterCriticalSection(&gfx->mux);
    const gdiGfxSurface *surface=gfx->GetSurfaceData?gfx->GetSurfaceData(gfx,order->surfaceId):NULL;
    pthread_mutex_lock(&r->mutex);
    for(size_t i=0;surface&&surface->windowMapped&&i<RAIL_WINDOWS;i++)
    if(r->mappings[i].id==surface->windowId&&r->mappings[i].surface==order->surfaceId){
        uint64_t generation=r->mappings[i].generation;
        uint32_t id=r->mappings[i].id;
        if(generation&&generation==window_generation(r,id)){
            hb_rd_event ev={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_WINDOW_FRAME,.id=id,.done=generation};
            hb__rd_push(r->rd,&ev);
        }
        r->mappings[i]=(rail_mapping){0};
    }
    pcRdpgfxDeleteSurface original=r->delete_surface;
    pthread_mutex_unlock(&r->mutex);
    UINT result=original?original(gfx,order):ERROR_INVALID_FUNCTION;
    LeaveCriticalSection(&gfx->mux);
    return result;
}
static UINT update_window(RdpgfxClientContext *gfx,gdiGfxSurface *s)
{
    hb_rd_rail *r=graphics_rail(gfx);
    if(!r||!s||!s->windowMapped||!s->windowId||s->windowId>UINT32_MAX)return CHANNEL_RC_OK;
    const UINT32 w=s->mappedWidth,h=s->mappedHeight;
    if(!s->data||!w||!h||w>s->width||h>s->height||w>8192||h>8192||
       w*h>16777216||s->scanline<w*4||
       (s->format!=PIXEL_FORMAT_BGRA32&&s->format!=PIXEL_FORMAT_BGRX32))return CHANNEL_RC_OK;
    pthread_mutex_lock(&r->mutex);
    if(!r->failed&&r->channel)for(size_t i=0;i<RAIL_WINDOWS;i++){
        rail_mapping *m=&r->mappings[i];
        if(m->id!=s->windowId||m->surface!=s->surfaceId)continue;
        uint64_t generation=window_generation(r,m->id);
        if(!generation||(m->generation&&m->generation!=generation))break;
        m->generation=generation;
        if(!m->initial&&region16_is_empty(&s->invalidRegion))break;
        hb_rd_event ev={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_WINDOW_FRAME,
            .id=m->id,.done=generation,.total=1,.w=w,.h=h};
        if(!m->initial){
            const RECTANGLE_16 *rect=region16_extents(&s->invalidRegion);
            if(rect&&rect->left<rect->right&&rect->top<rect->bottom&&rect->left<w&&rect->top<h){
                ev.x=rect->left;ev.y=rect->top;
                ev.hx=rect->right<w?rect->right:w;
                ev.hy=rect->bottom<h?rect->bottom:h;
                if(hb__rd_patch_rail_frame(r->rd,&ev,s->data,s->scanline)){
                    region16_clear(&s->invalidRegion);
                    break;
                }
            }
        }
        ev.px=malloc((size_t)w*h*4);
        if(!ev.px){m->initial=true;break;}
        for(size_t y=0;y<h;y++)memcpy(ev.px+y*w*4,s->data+y*s->scanline,w*4);
        if(!hb__rd_push_owned(r->rd,&ev)){m->initial=true;break;}
        region16_clear(&s->invalidRegion);
        m->initial=false;
        break;
    }
    pthread_mutex_unlock(&r->mutex);
    return CHANNEL_RC_OK;
}
void hb__rd_rail_graphics(RdpgfxClientContext *gfx)
{
    hb_rd_rail *r=graphics_rail(gfx);
    if(!r)return;
    pthread_mutex_lock(&r->mutex);
    if(gfx->DeleteSurface!=delete_window_surface)r->delete_surface=gfx->DeleteSurface;
    pthread_mutex_unlock(&r->mutex);
    gfx->MapWindowForSurface=map_window;
    // The GDI unmap callback omits the surface ID. Deletion of an older
    // surface must not revoke a newer mapping for the same window.
    gfx->UnmapWindowForSurface=NULL;
    gfx->DeleteSurface=delete_window_surface;
    gfx->UpdateWindowFromSurface=update_window;
}
static void rail_icons_clear(hb_rd_rail *r)
{
    for(size_t i=0;i<HB_RAIL_ICON_CACHES;i++)for(size_t j=0;j<HB_RAIL_ICON_ENTRIES;j++){
        free(r->icons[i][j].pixels);r->icons[i][j]=(rail_icon){0};
    }
}
static void rail_move_event(hb_rd_rail *r,bool start,int x,int y);
uint32_t hb__rd_rail_client_flags(const hb_rd_opts *options)
{return options&&options->remote_app&&options->remote_app_local_move?
    TS_RAIL_CLIENTSTATUS_ALLOWLOCALMOVESIZE|TS_RAIL_CLIENTSTATUS_WINDOW_RESIZE_MARGIN_SUPPORTED:0;}
static void rail_event(hb_rd_rail *r,int stage,uint32_t id,const char *text,int detail)
{
    hb_rd_event event={.type=HB_RD_EV_RAIL,.code=stage,.id=id,.done=(uint32_t)detail,.text=(char *)text};hb__rd_push(r->rd,&event);
}
static void rail_unavailable(hb_rd_rail *r,const char *reason)
{
    atomic_store(&r->rd->rail_launch_ready,false);
    if(r->failed)return;r->failed=true;r->deadline=0;r->move_epoch=0;rail_event(r,HB_RD_RAIL_UNAVAILABLE,0,reason,0);
}
static bool rail_title(const RAIL_UNICODE_STRING *input,char out[8193])
{
    if(input->length>4096||(input->length&1)||(!input->string&&input->length))return false;
    WCHAR copy[2049]={0};size_t count=input->length/2;
    if(count)memcpy(copy,input->string,input->length);
    for(size_t i=0;i<count;i++){
        WCHAR c=copy[i];if(c<32||c==127)return false;
        if(c>=0xd800&&c<=0xdbff){if(++i>=count||copy[i]<0xdc00||copy[i]>0xdfff)return false;}
        else if(c>=0xdc00&&c<=0xdfff)return false;
    }
    char *text=ConvertWCharToUtf8Alloc(copy,NULL);if(!text)return false;
    size_t size=strlen(text);bool ok=size<=8192;if(ok)memcpy(out,text,size+1);free(text);return ok;
}
static bool rail_rects(RECTANGLE_16 *out,const RECTANGLE_16 *input,uint32_t count)
{
    if(count>RAIL_RECTS||(!input&&count))return false;
    for(uint32_t i=0;i<count;i++)if(input[i].left>input[i].right||input[i].top>input[i].bottom)return false;
    if(count)memcpy(out,input,count*sizeof *out);return true;
}
static bool rail_json_rects(cJSON *json,const char *key,const RECTANGLE_16 *rects,uint32_t count)
{
    cJSON *array=cJSON_CreateArray();if(!array)return false;
    if(!cJSON_AddItemToObject(json,key,array)){cJSON_Delete(array);return false;}
    for(uint32_t i=0;i<count;i++){
        cJSON *rect=cJSON_CreateArray();if(!rect)return false;cJSON_AddItemToArray(array,rect);
        cJSON_AddItemToArray(rect,cJSON_CreateNumber(rects[i].left));cJSON_AddItemToArray(rect,cJSON_CreateNumber(rects[i].top));
        cJSON_AddItemToArray(rect,cJSON_CreateNumber(rects[i].right));cJSON_AddItemToArray(rect,cJSON_CreateNumber(rects[i].bottom));
        if(cJSON_GetArraySize(rect)!=4)return false;
    }
    return true;
}
static void rail_window_event(hb_rd_rail *r,const rail_window *w)
{
    cJSON *json=cJSON_CreateObject();if(!json){rail_unavailable(r,"allocation_failed");return;}
    cJSON_AddNumberToObject(json,"id",w->id);cJSON_AddNumberToObject(json,"owner",w->owner);
    char owner_generation[32];snprintf(owner_generation,sizeof owner_generation,"%llu",(unsigned long long)w->owner_generation);
    cJSON_AddStringToObject(json,"owner_generation",owner_generation);
    cJSON_AddNumberToObject(json,"style",w->style);cJSON_AddNumberToObject(json,"extended_style",w->extended);
    cJSON_AddNumberToObject(json,"show",w->show);cJSON_AddStringToObject(json,"title",w->title);
    cJSON_AddNumberToObject(json,"x",w->x);cJSON_AddNumberToObject(json,"y",w->y);
    cJSON_AddNumberToObject(json,"width",w->width);cJSON_AddNumberToObject(json,"height",w->height);
    cJSON_AddNumberToObject(json,"client_x",w->client_x);cJSON_AddNumberToObject(json,"client_y",w->client_y);
    cJSON_AddNumberToObject(json,"client_width",w->client_width);cJSON_AddNumberToObject(json,"client_height",w->client_height);
    cJSON_AddNumberToObject(json,"client_delta_x",w->delta_x);cJSON_AddNumberToObject(json,"client_delta_y",w->delta_y);
    cJSON_AddNumberToObject(json,"visible_x",w->visible_x);cJSON_AddNumberToObject(json,"visible_y",w->visible_y);
    cJSON_AddBoolToObject(json,"rects_known",w->rects_known);cJSON_AddBoolToObject(json,"visibility_known",w->visibility_known);
    cJSON_AddBoolToObject(json,"client_offset_known",w->client_offset_known);
    cJSON *limits=w->minmax_known?cJSON_CreateObject():cJSON_CreateNull();
    if(!limits||!cJSON_AddItemToObject(json,"minmax",limits)){cJSON_Delete(limits);cJSON_Delete(json);rail_unavailable(r,"allocation_failed");return;}
    if(w->minmax_known){
        cJSON_AddNumberToObject(limits,"max_width",w->minmax.maxWidth);cJSON_AddNumberToObject(limits,"max_height",w->minmax.maxHeight);
        cJSON_AddNumberToObject(limits,"max_x",w->minmax.maxPosX);cJSON_AddNumberToObject(limits,"max_y",w->minmax.maxPosY);
        cJSON_AddNumberToObject(limits,"min_track_width",w->minmax.minTrackWidth);cJSON_AddNumberToObject(limits,"min_track_height",w->minmax.minTrackHeight);
        cJSON_AddNumberToObject(limits,"max_track_width",w->minmax.maxTrackWidth);cJSON_AddNumberToObject(limits,"max_track_height",w->minmax.maxTrackHeight);
        if(cJSON_GetArraySize(limits)!=8){cJSON_Delete(json);rail_unavailable(r,"allocation_failed");return;}
    }
    if(!rail_json_rects(json,"rects",w->rects,w->rect_count)||!rail_json_rects(json,"visibility",w->visibility,w->visible_count)||
       cJSON_GetArraySize(json)!=25){cJSON_Delete(json);rail_unavailable(r,"allocation_failed");return;}
    char *text=cJSON_PrintUnformatted(json);cJSON_Delete(json);if(!text){rail_unavailable(r,"allocation_failed");return;}
    hb_rd_event event={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_WINDOW,.id=w->id,.done=w->generation,.x=w->x,.y=w->y,.w=w->width,.h=w->height,.text=text};
    hb__rd_push_owned(r->rd,&event);
}
static BOOL rail_window_update(rdpContext *context,const WINDOW_ORDER_INFO *info,const WINDOW_STATE_ORDER *state)
{
    hb_rd_rail *r=hb__rd_rdp_rail_context(context);if(!r||!info||!state)return FALSE;
    pthread_mutex_lock(&r->mutex);bool ok=false;
    if(r->failed)goto out;
    if(!r->channel){ok=true;goto out;}
    if(!info->windowId)goto bad;
    size_t index=0;while(index<r->count&&r->windows[index].id!=info->windowId)index++;
    bool fresh=(info->fieldFlags&WINDOW_ORDER_STATE_NEW)!=0;
    if(fresh){if(index<r->count||r->count>=RAIL_WINDOWS)goto bad;}
    else if(index==r->count){ok=true;goto out;} /* late update after deletion */
    rail_window next=fresh?(rail_window){.id=info->windowId}:r->windows[index];
    if(fresh){next.generation=atomic_fetch_add(&r->rd->rail_window_sequence,1)+1;if(!next.generation)goto bad;}
    UINT32 flags=info->fieldFlags;
    if(flags&WINDOW_ORDER_FIELD_OWNER){
        next.owner=state->ownerWindowId;next.owner_generation=0;next.owner_pending=next.owner!=0;
        for(size_t i=0;i<r->count;i++)if(r->windows[i].id==next.owner){next.owner_generation=r->windows[i].generation;next.owner_pending=false;break;}
    }
    if(flags&WINDOW_ORDER_FIELD_STYLE){next.style=state->style;next.extended=state->extendedStyle;}
    if(flags&WINDOW_ORDER_FIELD_SHOW){if(state->showState>11)goto bad;next.show=state->showState;}
    if(flags&WINDOW_ORDER_FIELD_TITLE)if(!rail_title(&state->titleInfo,next.title))goto bad;
    if(flags&WINDOW_ORDER_FIELD_WND_OFFSET){next.x=state->windowOffsetX;next.y=state->windowOffsetY;}
    if(flags&WINDOW_ORDER_FIELD_RESIZE_MARGIN_X){
        next.margins_known=true;
        next.margin_left=state->resizeMarginLeft;next.margin_right=state->resizeMarginRight;
    }
    if(flags&WINDOW_ORDER_FIELD_RESIZE_MARGIN_Y){
        next.margins_known=true;
        next.margin_top=state->resizeMarginTop;next.margin_bottom=state->resizeMarginBottom;
    }
    if(flags&WINDOW_ORDER_FIELD_WND_SIZE){
        if(state->windowWidth>32768||state->windowHeight>32768)goto bad;
        next.width=(int32_t)state->windowWidth;next.height=(int32_t)state->windowHeight;
    }
    if(flags&WINDOW_ORDER_FIELD_CLIENT_AREA_OFFSET){next.client_x=state->clientOffsetX;next.client_y=state->clientOffsetY;next.client_offset_known=true;}
    if(flags&WINDOW_ORDER_FIELD_CLIENT_AREA_SIZE){
        if(state->clientAreaWidth>32768||state->clientAreaHeight>32768)goto bad;
        next.client_width=state->clientAreaWidth;next.client_height=state->clientAreaHeight;
    }
    if(flags&WINDOW_ORDER_FIELD_WND_CLIENT_DELTA){next.delta_x=state->windowClientDeltaX;next.delta_y=state->windowClientDeltaY;}
    if(flags&WINDOW_ORDER_FIELD_VIS_OFFSET){next.visible_x=state->visibleOffsetX;next.visible_y=state->visibleOffsetY;}
    if(flags&WINDOW_ORDER_FIELD_WND_RECTS){if(!rail_rects(next.rects,state->windowRects,state->numWindowRects))goto bad;next.rect_count=state->numWindowRects;next.rects_known=true;}
    if(flags&WINDOW_ORDER_FIELD_VISIBILITY){if(!rail_rects(next.visibility,state->visibilityRects,state->numVisibilityRects))goto bad;next.visible_count=state->numVisibilityRects;next.visibility_known=true;}
    if(next.x < -1000000||next.x>1000000||next.y < -1000000||next.y>1000000||
       next.client_x < -1000000||next.client_x>1000000||next.client_y < -1000000||next.client_y>1000000||
       next.delta_x < -1000000||next.delta_x>1000000||next.delta_y < -1000000||next.delta_y>1000000||
       next.visible_x < -1000000||next.visible_x>1000000||next.visible_y < -1000000||next.visible_y>1000000)goto bad;
    /* Some existing windows omit resize margins on reconnect. Only compensate
       a pure move whose first geometry receipt exactly matches an inset on
       both sides and the bottom. Never repeat the correction. */
    if(next.check_move && (flags&(WINDOW_ORDER_FIELD_WND_OFFSET|WINDOW_ORDER_FIELD_WND_SIZE))){
        const rail_window *old=&r->windows[index];
        next.check_move=false;
        int inset=next.x-next.moved_x;
        if(!next.margins_known && inset>0 && inset<=64 && next.y==next.moved_y &&
           old->width-next.width==2*inset && old->height-next.height==inset &&
           old->show==next.show && !(next.style&WS_DISABLED) &&
           !atomic_load(&r->rd->view_only) && next.moved_policy==atomic_load(&r->rd->rail_control_epoch)){
            next.margin_left=next.margin_right=next.margin_bottom=inset;
            next.margins_known=true;
            rail_send_move(r,&next,next.moved_x,next.moved_y,old->width,old->height);
        }
    }
    r->windows[index]=next;if(fresh)r->count++;
    if((next.style&WS_DISABLED)&&r->move_epoch&&r->move_window==next.id&&r->move_generation==next.generation){
        rail_move_event(r,false,0,0);r->move_epoch=0;
    }
    rail_window_event(r,&next);
    if(fresh)for(size_t i=0;i<r->count&&!r->failed;i++){
        rail_window *child=&r->windows[i];
        if(child->owner_pending&&child->owner==next.id){child->owner_generation=next.generation;child->owner_pending=false;rail_window_event(r,child);}
    }
    ok=!r->failed;goto out;
bad:
    rail_unavailable(r,"invalid_window_order");
out:
    pthread_mutex_unlock(&r->mutex);return ok;
}
static BOOL rail_window_delete(rdpContext *context,const WINDOW_ORDER_INFO *info)
{
    hb_rd_rail *r=hb__rd_rdp_rail_context(context);if(!r||!info)return FALSE;
    pthread_mutex_lock(&r->mutex);
    for(size_t i=0;i<r->count;i++)if(r->windows[i].id==info->windowId){
        uint64_t generation=r->windows[i].generation;
        if(r->move_window==info->windowId)r->move_epoch=0;
        memmove(&r->windows[i],&r->windows[i+1],(r->count-i-1)*sizeof r->windows[0]);r->count--;
        for(size_t j=0;j<RAIL_WINDOWS;j++)if(r->mappings[j].id==info->windowId)r->mappings[j]=(rail_mapping){0};
        for(UINT32 j=0;j<r->z_count;j++)if(r->zorder[j]==info->windowId){memmove(&r->zorder[j],&r->zorder[j+1],(r->z_count-j-1)*sizeof r->zorder[0]);r->z_count--;break;}
        if(r->active==info->windowId)r->active=0;
        hb_rd_event event={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_WINDOW_DELETED,.id=info->windowId,.done=generation};hb__rd_push(r->rd,&event);break;
    }
    pthread_mutex_unlock(&r->mutex);return TRUE;
}
static rail_icon *rail_icon_slot(hb_rd_rail *r,uint32_t cache,uint32_t entry)
{
    if(cache>=HB_RAIL_ICON_CACHES||entry>=HB_RAIL_ICON_ENTRIES||
       cache>=freerdp_settings_get_uint32(r->context->settings,FreeRDP_RemoteAppNumIconCaches)||
       entry>=freerdp_settings_get_uint32(r->context->settings,FreeRDP_RemoteAppNumIconCacheEntries))return NULL;
    return &r->icons[cache][entry];
}
static void rail_icon_event(hb_rd_rail *r,const WINDOW_ORDER_INFO *info,const rail_icon *icon)
{
    if(!icon->pixels||(info->fieldFlags&WINDOW_ORDER_FIELD_ICON_OVERLAY))return;
    const rail_window *window=NULL;for(size_t i=0;i<r->count;i++)if(r->windows[i].id==info->windowId){window=&r->windows[i];break;}
    if(!window)return; /* Cache data may arrive before a corresponding window. */
    size_t bytes=(size_t)icon->width*icon->height*4;uint8_t *copy=malloc(bytes);if(!copy)return;
    memcpy(copy,icon->pixels,bytes);
    hb_rd_event event={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_WINDOW_ICON,.id=window->id,.done=window->generation,
        .x=(info->fieldFlags&WINDOW_ORDER_FIELD_ICON_BIG)?1:0,.w=(int)icon->width,.h=(int)icon->height,.px=copy};
    hb__rd_push_owned(r->rd,&event);
}
static BOOL rail_window_icon(rdpContext *context,const WINDOW_ORDER_INFO *info,const WINDOW_ICON_ORDER *order)
{
    hb_rd_rail *r=hb__rd_rdp_rail_context(context);if(!r||!info||!order||!order->iconInfo)return FALSE;
    pthread_mutex_lock(&r->mutex);rail_icon decoded={0};const ICON_INFO *icon=order->iconInfo;
    if(r->failed||!r->channel)goto out;
    rail_icon *slot=rail_icon_slot(r,icon->cacheId,icon->cacheEntry);
    if(!slot&&icon->cacheId!=0xff)goto out;
    /* Invalidate replaced data even when its replacement is unsupported. A
     * later cache reference must never silently display the previous icon. */
    if(slot){free(slot->pixels);*slot=(rail_icon){0};}
    if(!icon->width||!icon->height||icon->width>256||icon->height>256||
       !icon->bitsColor||icon->cbBitsColor>UINT16_MAX||icon->cbBitsMask>UINT16_MAX||
       (icon->cbBitsMask&&!icon->bitsMask)||(icon->cbColorTable&&!icon->colorTable)||
       icon->cbColorTable>1024||(icon->cbColorTable%4)||
       (icon->bpp!=1&&icon->bpp!=4&&icon->bpp!=8&&icon->bpp!=16&&icon->bpp!=24&&icon->bpp!=32))goto out;
    if(icon->cbBitsColor<(size_t)icon->width*icon->height*(icon->bpp/8))goto out;
    const size_t mask_stride=((icon->width+31)/32)*4;
    if(icon->bpp!=32&&icon->cbBitsMask&&icon->cbBitsMask<mask_stride*(icon->height-1)+(icon->width+7)/8)goto out;
    size_t size=(size_t)icon->width*icon->height*4;decoded.pixels=calloc(1,size);if(!decoded.pixels)goto out;
    decoded.width=icon->width;decoded.height=icon->height;
    if(icon->bpp<8){
        /* Packed DIB rows start with the high bit/nibble and run bottom-up. */
        const size_t row=(icon->width*icon->bpp+7)/8;
        const size_t stride=icon->cbBitsColor==row*icon->height?row:((row+3)/4)*4;
        const unsigned mask=(1u<<icon->bpp)-1;
        if(icon->cbBitsColor!=stride*icon->height||!icon->cbColorTable)goto out;
        for(uint32_t y=0;y<icon->height;y++){
            const BYTE *src=icon->bitsColor+stride*(icon->height-y-1);
            for(uint32_t x=0;x<icon->width;x++){
                unsigned bit=x*icon->bpp;
                unsigned index=(src[bit/8]>>(8-icon->bpp-bit%8))&mask;
                if(index>=icon->cbColorTable/4)goto out;
                BYTE *dst=decoded.pixels+4*((size_t)y*icon->width+x);
                memcpy(dst,icon->colorTable+4*index,3);dst[3]=255;
            }
        }
    }else if(!freerdp_image_copy_from_icon_data(decoded.pixels,PIXEL_FORMAT_BGRA32,icon->width*4,0,0,
        (UINT16)icon->width,(UINT16)icon->height,icon->bitsColor,(UINT16)icon->cbBitsColor,
        icon->bitsMask,(UINT16)icon->cbBitsMask,icon->colorTable,(UINT16)icon->cbColorTable,icon->bpp))goto out;
    /* Palette formats can be treated as alpha-bearing by FreeRDP, skipping
     * their AND mask. Only 32-bit icons supply their own per-pixel alpha. */
    if(icon->bpp!=32&&icon->cbBitsMask)for(uint32_t y=0;y<icon->height;y++)for(uint32_t x=0;x<icon->width;x++)
        decoded.pixels[((size_t)y*icon->width+x)*4+3]=(icon->bitsMask[mask_stride*(icon->height-1-y)+x/8]&(0x80>>(x%8)))?0:255;
    if(slot){*slot=decoded;decoded.pixels=NULL;rail_icon_event(r,info,slot);}
    else rail_icon_event(r,info,&decoded); /* 0xff is the uncached sentinel. */
out:
    free(decoded.pixels);pthread_mutex_unlock(&r->mutex);return TRUE;
}
static BOOL rail_cached_icon(rdpContext *context,const WINDOW_ORDER_INFO *info,const WINDOW_CACHED_ICON_ORDER *order)
{
    hb_rd_rail *r=hb__rd_rdp_rail_context(context);if(!r||!info||!order)return FALSE;
    pthread_mutex_lock(&r->mutex);
    if(!r->failed&&r->channel){
        rail_icon *slot=rail_icon_slot(r,order->cachedIcon.cacheId,order->cachedIcon.cacheEntry);
        if(slot)rail_icon_event(r,info,slot);
    }
    pthread_mutex_unlock(&r->mutex);return TRUE;
}
static void rail_start(hb_rd_rail *r)
{
    if(r->failed||r->exec_sent||!r->arc_ready||!r->channel)return;
    if(atomic_load(&r->rd->view_only)){rail_unavailable(r,"view_only");return;}
    RailClientContext *channel=r->channel;
    if(!channel->ClientInformation||!channel->ClientSystemParam||!channel->ClientExecute){rail_unavailable(r,"channel_incomplete");return;}
    r->ready=true;atomic_store(&r->rd->rail_launch_ready,true);rail_event(r,HB_RD_RAIL_READY,0,NULL,0);
    const RAIL_CLIENT_STATUS_ORDER status={.flags=hb__rd_rail_client_flags(&r->rd->o)};
    UINT result=channel->ClientInformation(channel,&status);
    if(result!=CHANNEL_RC_OK){rail_unavailable(r,"client_status_failed");return;}
    UINT32 width=freerdp_settings_get_uint32(r->context->settings,FreeRDP_DesktopWidth),height=freerdp_settings_get_uint32(r->context->settings,FreeRDP_DesktopHeight);
    if(!width||!height||width>UINT16_MAX||height>UINT16_MAX){rail_unavailable(r,"invalid_work_area");return;}
    RAIL_SYSPARAM_ORDER system={.params=SPI_MASK_SET_HIGH_CONTRAST|SPI_MASK_SET_MOUSE_BUTTON_SWAP|SPI_MASK_SET_KEYBOARD_PREF|
        SPI_MASK_SET_DRAG_FULL_WINDOWS|SPI_MASK_SET_KEYBOARD_CUES|SPI_MASK_SET_WORK_AREA,.highContrast.flags=0x7e,.workArea.right=(UINT16)width,.workArea.bottom=(UINT16)height};
    if(channel->ClientSystemParam(channel,&system)!=CHANNEL_RC_OK){rail_unavailable(r,"system_parameters_failed");return;}
    /* No launch before ARC_COMPLETED, and no automatic replay after an unknown
     * result. A successful ClientExecute write is not an execution receipt. */
    pthread_mutex_lock(&r->rd->in_mu);
    if(atomic_load(&r->rd->view_only)){pthread_mutex_unlock(&r->rd->in_mu);rail_unavailable(r,"view_only");return;}
    r->exec_sent=true;r->deadline=GetTickCount64()+RAIL_TIMEOUT;
    RAIL_EXEC_ORDER exec={.RemoteApplicationProgram=r->rd->o.remote_app,.RemoteApplicationWorkingDir=r->rd->o.remote_app_directory,
                          .RemoteApplicationArguments=r->rd->o.remote_app_arguments};
    result=channel->ClientExecute(channel,&exec);pthread_mutex_unlock(&r->rd->in_mu);
    if(result!=CHANNEL_RC_OK)rail_unavailable(r,"execute_send_failed");
}
static bool rail_launch_matches(const RAIL_UNICODE_STRING *reply,const char *program)
{
    if(!reply->length||(reply->length&1)||reply->length>8192||!reply->string)return false;
    WCHAR copy[4097]={0};size_t count=reply->length/2;memcpy(copy,reply->string,reply->length);
    for(size_t i=0;i<count;i++){
        WCHAR c=copy[i];if(c<32||c==127)return false;
        if(c>=0xd800&&c<=0xdbff){if(++i>=count||copy[i]<0xdc00||copy[i]>0xdfff)return false;}
        else if(c>=0xdc00&&c<=0xdfff)return false;
    }
    char *text=ConvertWCharToUtf8Alloc(copy,NULL);if(!text)return false;
    bool match=strcmp(text,program)==0;free(text);return match;
}
static void rail_launch_error(hb_rd_rail *r,uint64_t id,const char *key)
{
    hb_rd_event event={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_EXEC_FAILED,.id=id,.text=(char *)key};hb__rd_push(r->rd,&event);
}
void hb__rd_rail_launch_input(hb_rd_rail *r,const rd_in *input)
{
    if(!r||!input||input->t!=RD_IN_RAIL_EXEC||!input->id)return;
    pthread_mutex_lock(&r->mutex);
    if(!r->result_received){rail_launch_error(r,input->id,"launch_busy");goto out;}
    const char *error=NULL;
    if(r->failed||!r->ready||!r->arc_ready||!r->channel||!r->channel->ClientExecute||hb__rd_closing(r->rd))error="channel_not_ready";
    cJSON *json=input->text&&strnlen(input->text,33000)<33000?cJSON_Parse(input->text):NULL;
    const cJSON *program=cJSON_GetObjectItemCaseSensitive(json,"program"),*arguments=cJSON_GetObjectItemCaseSensitive(json,"arguments"),
        *directory=cJSON_GetObjectItemCaseSensitive(json,"directory");
    if(!error&&(!cJSON_IsObject(json)||cJSON_GetArraySize(json)!=3||!cJSON_IsString(program)||!program->valuestring[0]||
        !cJSON_IsString(arguments)||!cJSON_IsString(directory)))error="invalid_launch_request";
    char *copy=!error?strdup(program->valuestring):NULL;if(!error&&!copy)error="allocation_failed";
    pthread_mutex_lock(&r->rd->in_mu);
    if(!error&&atomic_load(&r->rd->view_only))error="view_only";
    if(!error&&input->epoch!=atomic_load(&r->rd->rail_control_epoch))error="request_revoked";
    if(error){
        free(copy);atomic_store(&r->rd->rail_launch_pending,false);rail_launch_error(r,input->id,error);
    }else{
        free(r->launch_program);r->launch_program=copy;r->launch_id=input->id;
        r->result_received=false;r->deadline=GetTickCount64()+RAIL_TIMEOUT;
        const RAIL_EXEC_ORDER exec={.RemoteApplicationProgram=program->valuestring,.RemoteApplicationArguments=arguments->valuestring,
            .RemoteApplicationWorkingDir=directory->valuestring};
        if(r->channel->ClientExecute(r->channel,&exec)!=CHANNEL_RC_OK){
            r->deadline=0;rail_launch_error(r,input->id,"execute_send_failed");
        }
    }
    pthread_mutex_unlock(&r->rd->in_mu);cJSON_Delete(json);
out:
    pthread_mutex_unlock(&r->mutex);
}
static UINT rail_execute_result(RailClientContext *context,const RAIL_EXEC_RESULT_ORDER *result)
{
    hb_rd_rail *r=context?context->custom:NULL;if(!r||!result)return CHANNEL_RC_OK;
    pthread_mutex_lock(&r->mutex);
    if(r->exec_sent&&!r->result_received&&!r->failed){
        if(r->launch_id&&(!r->launch_program||!rail_launch_matches(&result->exeOrFile,r->launch_program)))goto out;
        r->result_received=true;r->deadline=0;
        atomic_store(&r->rd->rail_launch_pending,false);free(r->launch_program);r->launch_program=NULL;
        if(result->execResult==RAIL_EXEC_S_OK){
            hb_rd_event event={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_APP_STARTED,.id=r->launch_id};hb__rd_push(r->rd,&event);
        }
        else {
            const char *key=result->execResult==RAIL_EXEC_E_NOT_IN_ALLOWLIST?"not_in_allowlist":
                result->execResult==RAIL_EXEC_E_FILE_NOT_FOUND?"file_not_found":result->execResult==RAIL_EXEC_E_SESSION_LOCKED?"session_locked":"execution_failed";
            hb_rd_event event={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_EXEC_FAILED,.id=r->launch_id,.done=result->execResult,.total=result->rawResult,.text=(char *)key};hb__rd_push(r->rd,&event);
        }
    }
out:
    pthread_mutex_unlock(&r->mutex);return CHANNEL_RC_OK;
}
static UINT rail_server_system(RailClientContext *context,const RAIL_SYSPARAM_ORDER *system)
{(void)context;(void)system;return CHANNEL_RC_OK;}
static UINT rail_minmax_info(RailClientContext *context,const RAIL_MINMAXINFO_ORDER *limits)
{
    hb_rd_rail *r=context?context->custom:NULL;if(!r||!limits)return CHANNEL_RC_OK;
    pthread_mutex_lock(&r->mutex);UINT status=CHANNEL_RC_OK;
    if(r->failed)goto out;
    rail_window *window=NULL;for(size_t i=0;i<r->count;i++)if(r->windows[i].id==limits->windowId){window=&r->windows[i];break;}
    if(!window)goto out; /* late limits must not manufacture a window */
    if(limits->maxWidth<0||limits->maxHeight<0||limits->minTrackWidth<0||limits->minTrackHeight<0||
       limits->maxTrackWidth<0||limits->maxTrackHeight<0||
       (limits->maxTrackWidth&&limits->minTrackWidth>limits->maxTrackWidth)||
       (limits->maxTrackHeight&&limits->minTrackHeight>limits->maxTrackHeight)){
        rail_unavailable(r,"invalid_minmax_info");status=ERROR_INVALID_DATA;goto out;
    }
    window->minmax=*limits;window->minmax_known=true;rail_window_event(r,window);
out:
    pthread_mutex_unlock(&r->mutex);return status;
}
static void rail_move_event(hb_rd_rail *r,bool start,int x,int y)
{
    char text[128];snprintf(text,sizeof text,"{\"start\":%s,\"type\":%u,\"x\":%d,\"y\":%d}",start?"true":"false",r->move_type,x,y);
    hb_rd_event event={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_LOCAL_MOVE,.id=r->move_window,
        .done=r->move_generation,.total=r->move_epoch,.text=text};hb__rd_push(r->rd,&event);
}
static UINT rail_local_move(RailClientContext *context,const RAIL_LOCALMOVESIZE_ORDER *order)
{
    hb_rd_rail *r=context?context->custom:NULL;if(!r||!order)return CHANNEL_RC_OK;
    pthread_mutex_lock(&r->mutex);UINT status=CHANNEL_RC_OK;
    if(r->failed||!r->ready)goto out;
    rail_window *window=NULL;for(size_t i=0;i<r->count;i++)if(r->windows[i].id==order->windowId){window=&r->windows[i];break;}
    if(!window)goto out;
    if(order->isMoveSizeStart){
        if(order->moveSizeType<RAIL_WMSZ_LEFT||order->moveSizeType>RAIL_WMSZ_KEYSIZE){rail_unavailable(r,"invalid_local_move");status=ERROR_INVALID_DATA;goto out;}
        if(window->style&WS_DISABLED)goto out;
        pthread_mutex_lock(&r->rd->in_mu);
        bool readonly=atomic_load(&r->rd->view_only);uint64_t policy=atomic_load(&r->rd->rail_control_epoch);
        pthread_mutex_unlock(&r->rd->in_mu);if(readonly)goto out;
        if(r->move_epoch)rail_move_event(r,false,0,0);
        if(++r->move_sequence==0){rail_unavailable(r,"interaction_exhausted");status=ERROR_INVALID_DATA;goto out;}
        r->move_window=window->id;r->move_generation=window->generation;r->move_epoch=r->move_sequence;r->move_type=order->moveSizeType;
        r->move_policy=policy;
        rail_move_event(r,true,order->posX,order->posY);
    }else if(r->move_epoch&&r->move_window==window->id&&r->move_generation==window->generation){
        rail_move_event(r,false,order->posX,order->posY);r->move_epoch=0;
    }
out:
    pthread_mutex_unlock(&r->mutex);return status;
}
static BOOL rail_desktop(rdpContext *context,const WINDOW_ORDER_INFO *info,const MONITORED_DESKTOP_ORDER *desktop)
{
    hb_rd_rail *r=hb__rd_rdp_rail_context(context);if(!r||!info)return FALSE;
    pthread_mutex_lock(&r->mutex);BOOL ok=TRUE;
    if(r->failed)goto out;
    if(info->fieldFlags&WINDOW_ORDER_FIELD_DESKTOP_ARC_BEGAN){r->count=0;r->active=0;r->z_count=0;r->arc_ready=false;r->move_epoch=0;atomic_fetch_add(&r->rd->rail_control_epoch,1);atomic_store(&r->rd->rail_launch_ready,false);rail_event(r,HB_RD_RAIL_CLEARED,0,NULL,0);}
    if(info->fieldFlags&WINDOW_ORDER_FIELD_DESKTOP_ARC_COMPLETED){r->arc_ready=true;if(r->ready&&!r->failed)atomic_store(&r->rd->rail_launch_ready,true);rail_start(r);}
    if(desktop&&(info->fieldFlags&(WINDOW_ORDER_FIELD_DESKTOP_ACTIVE_WND|WINDOW_ORDER_FIELD_DESKTOP_ZORDER))){
        if(info->fieldFlags&WINDOW_ORDER_FIELD_DESKTOP_ZORDER){
            if(desktop->numWindowIds>RAIL_WINDOWS||(!desktop->windowIds&&desktop->numWindowIds)){rail_unavailable(r,"invalid_desktop_order");ok=FALSE;goto out;}
            for(UINT32 i=0;i<desktop->numWindowIds;i++)for(UINT32 j=0;j<i;j++)if(desktop->windowIds[i]==desktop->windowIds[j]){rail_unavailable(r,"invalid_desktop_order");ok=FALSE;goto out;}
            if(desktop->numWindowIds)memcpy(r->zorder,desktop->windowIds,desktop->numWindowIds*sizeof r->zorder[0]);r->z_count=desktop->numWindowIds;
        }
        if(info->fieldFlags&WINDOW_ORDER_FIELD_DESKTOP_ACTIVE_WND){
            r->active=desktop->activeWindowId;
            if(r->move_epoch&&r->active!=r->move_window){rail_move_event(r,false,0,0);r->move_epoch=0;}
        }
        cJSON *json=cJSON_CreateObject(),*order=cJSON_CreateArray();if(!json||!order){cJSON_Delete(json);cJSON_Delete(order);rail_unavailable(r,"allocation_failed");ok=FALSE;goto out;}
        if(!cJSON_AddNumberToObject(json,"active",r->active)||!cJSON_AddItemToObject(json,"order",order)){
            cJSON_Delete(order);cJSON_Delete(json);rail_unavailable(r,"allocation_failed");ok=FALSE;goto out;
        }
        for(UINT32 i=0;i<r->z_count;i++)cJSON_AddItemToArray(order,cJSON_CreateNumber(r->zorder[i]));
        if(cJSON_GetArraySize(order)!=(int)r->z_count){cJSON_Delete(json);rail_unavailable(r,"allocation_failed");ok=FALSE;goto out;}
        char *text=cJSON_PrintUnformatted(json);cJSON_Delete(json);if(!text){rail_unavailable(r,"allocation_failed");ok=FALSE;goto out;}
        hb_rd_event event={.type=HB_RD_EV_RAIL,.code=HB_RD_RAIL_DESKTOP,.id=r->active,.text=text};hb__rd_push_owned(r->rd,&event);
    }
out:
    pthread_mutex_unlock(&r->mutex);return ok;
}
static BOOL rail_unmonitored(rdpContext *context,const WINDOW_ORDER_INFO *info)
{
    hb_rd_rail *r=hb__rd_rdp_rail_context(context);if(!r||!info)return FALSE;
    pthread_mutex_lock(&r->mutex);
    if(r->ready&&(info->fieldFlags&WINDOW_ORDER_FIELD_DESKTOP_NONE)){
        r->count=0;r->active=0;r->z_count=0;r->move_epoch=0;rail_event(r,HB_RD_RAIL_CLEARED,0,NULL,0);rail_unavailable(r,"desktop_not_monitored");
    }
    pthread_mutex_unlock(&r->mutex);return TRUE;
}
hb_rd_rail *hb__rd_rail_new(hb_rd *rd,rdpContext *context)
{
    if(!rd||!context||!context->update||!context->update->window||!rd->o.remote_app)return NULL;
    hb_rd_rail *r=calloc(1,sizeof *r);if(!r)return NULL;r->rd=rd;r->context=context;
    atomic_store(&rd->rail_launch_ready,false);atomic_store(&rd->rail_launch_pending,true);
    atomic_fetch_add(&rd->rail_control_epoch,1);
    pthread_mutexattr_t attributes;pthread_mutexattr_init(&attributes);pthread_mutexattr_settype(&attributes,PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&r->mutex,&attributes);pthread_mutexattr_destroy(&attributes);
    rdpWindowUpdate *window=context->update->window;
    window->WindowCreate=rail_window_update;window->WindowUpdate=rail_window_update;window->WindowDelete=rail_window_delete;
    window->WindowIcon=rail_window_icon;window->WindowCachedIcon=rail_cached_icon;
    window->MonitoredDesktop=rail_desktop;window->NonMonitoredDesktop=rail_unmonitored;return r;
}
void hb__rd_rail_bind(hb_rd_rail *r,RailClientContext *channel)
{
    if(!r)return;pthread_mutex_lock(&r->mutex);
    if(r->channel==channel&&(channel||r->count==0)){pthread_mutex_unlock(&r->mutex);return;}
    bool was_bound=r->channel!=NULL;
    if(r->channel&&r->channel->custom==r)r->channel->custom=NULL;
    if(r->channel!=channel){memset(r->mappings,0,sizeof r->mappings);rail_icons_clear(r);atomic_store(&r->rd->rail_launch_ready,false);atomic_fetch_add(&r->rd->rail_control_epoch,1);}
    r->channel=channel;
    if(channel){channel->custom=r;channel->ServerExecuteResult=rail_execute_result;channel->ServerSystemParam=rail_server_system;channel->ServerMinMaxInfo=rail_minmax_info;channel->ServerLocalMoveSize=rail_local_move;rail_start(r);}
    else {r->count=0;r->active=0;r->z_count=0;r->move_epoch=0;rail_event(r,HB_RD_RAIL_CLEARED,0,NULL,0);if(was_bound&&!hb__rd_closing(r->rd))rail_unavailable(r,"channel_disconnected");}
    pthread_mutex_unlock(&r->mutex);
}
void hb__rd_rail_connected(hb_rd_rail *r,uint64_t now)
{
    if(!r)return;pthread_mutex_lock(&r->mutex);
    rdpWindowUpdate *window=r->context->update?r->context->update->window:NULL;
    if(!window){rail_unavailable(r,"window_callbacks_unavailable");pthread_mutex_unlock(&r->mutex);return;}
    window->WindowCreate=rail_window_update;window->WindowUpdate=rail_window_update;window->WindowDelete=rail_window_delete;
    window->WindowIcon=rail_window_icon;window->WindowCachedIcon=rail_cached_icon;
    window->MonitoredDesktop=rail_desktop;window->NonMonitoredDesktop=rail_unmonitored;
    cJSON *json=cJSON_CreateObject();
    if(json){
        cJSON_AddBoolToObject(json,"remote_app_mode",freerdp_settings_get_bool(r->context->settings,FreeRDP_RemoteApplicationMode));
        cJSON_AddNumberToObject(json,"rail_support",freerdp_settings_get_uint32(r->context->settings,FreeRDP_RemoteApplicationSupportLevel));
        cJSON_AddNumberToObject(json,"window_support",freerdp_settings_get_uint32(r->context->settings,FreeRDP_RemoteWndSupportLevel));
        char *text=cJSON_PrintUnformatted(json);cJSON_Delete(json);if(text){rail_event(r,HB_RD_RAIL_NEGOTIATED,0,text,0);free(text);}
    }
    if(!r->deadline&&!r->result_received&&!r->failed)r->deadline=now+RAIL_TIMEOUT;pthread_mutex_unlock(&r->mutex);
}
void hb__rd_rail_tick(hb_rd_rail *r,uint64_t now)
{
    if(!r)return;pthread_mutex_lock(&r->mutex);
    if(r->deadline&&now>=r->deadline){
        if(r->launch_id){r->deadline=0;rail_launch_error(r,r->launch_id,"execute_response_timeout");}
        else rail_unavailable(r,r->exec_sent?"execute_response_timeout":r->channel?"desktop_not_ready":"channel_unavailable");
    }
    pthread_mutex_unlock(&r->mutex);
}
static bool rail_move_bounds(int x,int y,int width,int height)
{return width>0&&height>0&&x>=INT16_MIN&&x<=INT16_MAX&&y>=INT16_MIN&&y<=INT16_MAX&&
    (int64_t)x+width<=INT16_MAX&&(int64_t)y+height<=INT16_MAX;}
static UINT rail_send_move(hb_rd_rail *r,const rail_window *w,int x,int y,int width,int height)
{
    /* Window orders describe visible bounds. ClientWindowMove takes the outer frame. */
    int64_t left=(int64_t)x-w->margin_left,top=(int64_t)y-w->margin_top;
    int64_t right=(int64_t)x+width+w->margin_right,bottom=(int64_t)y+height+w->margin_bottom;
    if(left<INT16_MIN||top<INT16_MIN||right>INT16_MAX||bottom>INT16_MAX)return ERROR_INVALID_DATA;
    RAIL_WINDOW_MOVE_ORDER order={.windowId=w->id,.left=(INT16)left,.top=(INT16)top,.right=(INT16)right,.bottom=(INT16)bottom};
    return r->channel->ClientWindowMove?r->channel->ClientWindowMove(r->channel,&order):ERROR_INVALID_FUNCTION;
}
void hb__rd_rail_input(hb_rd_rail *r,const rd_in *input)
{
    if(!r||!input)return;pthread_mutex_lock(&r->mutex);pthread_mutex_lock(&r->rd->in_mu);
    if(r->failed||!r->ready||!r->channel||atomic_load(&r->rd->view_only))goto out;
    rail_window *window=NULL;for(size_t i=0;i<r->count;i++)if(r->windows[i].id==input->id&&r->windows[i].generation==input->related){window=&r->windows[i];break;}
    if(!window)goto out;
    if((window->style&WS_DISABLED)&&!(input->keysym==HB_RD_RAIL_ACTIVATE&&!input->down))goto out;
    if((window->extended&WS_EX_NOACTIVATE)&&input->keysym==HB_RD_RAIL_ACTIVATE&&input->down)goto out;
    UINT status=CHANNEL_RC_OK;
    switch(input->keysym){
    case HB_RD_RAIL_ACTIVATE: {
        RAIL_ACTIVATE_ORDER order={.windowId=window->id,.enabled=input->down};
        if(r->channel->ClientActivate)status=r->channel->ClientActivate(r->channel,&order);break;
    }
    case HB_RD_RAIL_MOVE: {
        if(input->epoch){
            if(input->epoch!=r->move_epoch||window->id!=r->move_window||window->generation!=r->move_generation)break;
            if(r->move_policy!=atomic_load(&r->rd->rail_control_epoch)){r->move_epoch=0;rail_window_event(r,window);break;}
        }
        else if(r->move_epoch&&window->id==r->move_window)break;
        bool valid=rail_move_bounds(input->x,input->y,input->w,input->h);
        if(window->minmax_known&&
           ((input->w!=window->width&&(input->w<window->minmax.minTrackWidth||(window->minmax.maxTrackWidth&&input->w>window->minmax.maxTrackWidth)))||
            (input->h!=window->height&&(input->h<window->minmax.minTrackHeight||(window->minmax.maxTrackHeight&&input->h>window->minmax.maxTrackHeight)))))valid=false;
        if(!valid){
            if(input->epoch){
                /* A newer size limit can revoke an already queued finish.
                 * End the matching interaction without applying that resize. */
                if(r->move_type>=RAIL_WMSZ_KEYMOVE){
                    if(rail_move_bounds(window->x,window->y,window->width,window->height))status=rail_send_move(r,window,window->x,window->y,window->width,window->height);
                    else status=ERROR_INVALID_DATA;
                }else if(!hb__rd_rdp_rail_release(r->rd,input->pointer_x,input->pointer_y))status=ERROR_INTERNAL_ERROR;
                r->move_epoch=0;rail_window_event(r,window);
            }
            break;
        }
        status=rail_send_move(r,window,input->x,input->y,input->w,input->h);
        window->check_move=status==CHANNEL_RC_OK && !window->margins_known &&
            input->w==window->width && input->h==window->height;
        window->moved_x=input->x;window->moved_y=input->y;
        window->moved_policy=atomic_load(&r->rd->rail_control_epoch);
        if(input->epoch&&status==CHANNEL_RC_OK){
            if(r->move_type<RAIL_WMSZ_KEYMOVE&&!hb__rd_rdp_rail_release(r->rd,input->pointer_x,input->pointer_y))status=ERROR_INTERNAL_ERROR;
            r->move_epoch=0;
        }
        break;
    }
    case HB_RD_RAIL_CLOSE: case HB_RD_RAIL_MINIMIZE: case HB_RD_RAIL_MAXIMIZE: case HB_RD_RAIL_RESTORE: {
        UINT16 command=input->keysym==HB_RD_RAIL_CLOSE?SC_CLOSE:input->keysym==HB_RD_RAIL_MINIMIZE?SC_MINIMIZE:
                       input->keysym==HB_RD_RAIL_MAXIMIZE?SC_MAXIMIZE:SC_RESTORE;
        RAIL_SYSCOMMAND_ORDER order={.windowId=window->id,.command=command};
        if(r->channel->ClientSystemCommand)status=r->channel->ClientSystemCommand(r->channel,&order);break;
    }
    default:break;
    }
    if(status!=CHANNEL_RC_OK)rail_unavailable(r,"window_control_failed");
out:
    pthread_mutex_unlock(&r->rd->in_mu);pthread_mutex_unlock(&r->mutex);
}
void hb__rd_rail_free(hb_rd_rail *r)
{if(!r)return;hb__rd_rail_bind(r,NULL);rail_icons_clear(r);free(r->launch_program);pthread_mutex_destroy(&r->mutex);free(r);}
