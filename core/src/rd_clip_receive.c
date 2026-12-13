#include "rd_clip_receive.h"
#include "rd_file_receive.h"
#include "cJSON.h"
#include <winpr/string.h>
#include <winpr/sysinfo.h>
#include <stdlib.h>
#include <string.h>

#define RESPONSE_TIMEOUT 15000
typedef struct {
    hb_rd_remote_files *files;
    uint64_t id,epoch;
    UINT32 lock;
    unsigned refs;
} remote_offer;
struct hb_rd_clip_receiver {
    hb_rd *rd;
    pthread_mutex_t mutex;
    CliprdrClientContext *clip;
    UINT32 flags,lock_sequence,stream_sequence;
    uint64_t generation;
    remote_offer *offer;
    struct { UINT32 format;bool files;uint64_t generation,epoch; } next;
    struct { bool active,expired,files;UINT32 lock;uint64_t generation,epoch,deadline; } pending;
    struct {
        uint64_t id,size,epoch,deadline;
        uint32_t index,stream,wanted;
        char *destination;
        hb_rd_file_sink *sink;
        hb_rd_tree_sink *tree;
        remote_offer *offer;
    } job;
};
static void selection_event(hb_rd_clip_receiver *r,int code,const char *text,uint64_t total)
{
    hb_rd_event event={.type=HB_RD_EV_REMOTE_FILES,.id=r->generation,.code=code,.text=(char *)text,.total=total};hb__rd_push(r->rd,&event);
}
static void job_event(hb_rd_clip_receiver *r,uint64_t id,int code,uint64_t done,uint64_t total,const char *reason,const char *path)
{
    hb_rd_event event={.type=HB_RD_EV_FILE_RECEIVE,.id=id,.code=code,.done=done,.total=total,.text=(char *)reason,.text2=(char *)path};hb__rd_push(r->rd,&event);
}
static void unlock(hb_rd_clip_receiver *r,UINT32 id)
{
    if(id&&r->clip&&r->clip->ClientUnlockClipboardData){CLIPRDR_UNLOCK_CLIPBOARD_DATA request={.clipDataId=id};r->clip->ClientUnlockClipboardData(r->clip,&request);}
}
static void release(hb_rd_clip_receiver *r,remote_offer *offer)
{
    if(offer&&!--offer->refs){unlock(r,offer->lock);hb__rd_remote_files_free(offer->files);free(offer);}
}
static uint64_t job_done(hb_rd_clip_receiver *r)
{return r->job.tree?hb__rd_tree_sink_done(r->job.tree):hb__rd_file_sink_done(r->job.sink);}
static void stop_job(hb_rd_clip_receiver *r,int stage,const char *reason)
{
    if(!r->job.id)return;
    /* The consumer may inspect the destination as soon as the event is queued. */
    uint64_t done=job_done(r);
    hb__rd_file_sink_free(r->job.sink);
    hb__rd_tree_sink_free(r->job.tree);
    job_event(r,r->job.id,stage,done,r->job.size,reason,
              stage==HB_RD_RECEIVE_COMPLETE?r->job.destination:NULL);
    free(r->job.destination);release(r,r->job.offer);memset(&r->job,0,sizeof r->job);
}
static bool permitted(hb_rd_clip_receiver *r,uint64_t epoch)
{return hb__rd_clip_receive(r->rd)&&epoch==atomic_load(&r->rd->receive_epoch)&&!hb__rd_closing(r->rd);}
static void clear_selection(hb_rd_clip_receiver *r)
{
    bool had_files=r->offer||(r->pending.active&&r->pending.files)||(r->next.format&&r->next.files);
    release(r,r->offer);r->offer=NULL;r->next.format=0;r->generation++;
    if(had_files)selection_event(r,HB_RD_REMOTE_FILES_CLEARED,NULL,0);
}
static void policy_locked(hb_rd_clip_receiver *r)
{
    if(r->job.id&&!permitted(r,r->job.epoch))stop_job(r,HB_RD_RECEIVE_CANCELLED,"policy");
    if((r->offer&&!permitted(r,r->offer->epoch))||(r->next.format&&!permitted(r,r->next.epoch)))clear_selection(r);
}
static void request_format(hb_rd_clip_receiver *r)
{
    if(r->pending.active||!r->next.format||!r->clip||!r->clip->ClientFormatDataRequest||!permitted(r,r->next.epoch))return;
    r->pending.active=true;r->pending.files=r->next.files;r->pending.generation=r->next.generation;
    r->pending.epoch=r->next.epoch;r->pending.deadline=GetTickCount64()+RESPONSE_TIMEOUT;
    if(r->next.files&&(r->flags&CB_CAN_LOCK_CLIPDATA)&&r->clip->ClientLockClipboardData&&r->clip->ClientUnlockClipboardData){
        if(++r->lock_sequence==0)++r->lock_sequence;
        CLIPRDR_LOCK_CLIPBOARD_DATA lock={.clipDataId=r->lock_sequence};
        if(r->clip->ClientLockClipboardData(r->clip,&lock)==CHANNEL_RC_OK)r->pending.lock=lock.clipDataId;
    }
    CLIPRDR_FORMAT_DATA_REQUEST request={.common={.msgType=CB_FORMAT_DATA_REQUEST},.requestedFormatId=r->next.format};
    r->next.format=0;
    if(r->clip->ClientFormatDataRequest(r->clip,&request)!=CHANNEL_RC_OK){
        unlock(r,r->pending.lock);bool files=r->pending.files;memset(&r->pending,0,sizeof r->pending);
        if(files)selection_event(r,HB_RD_REMOTE_FILES_FAILED,"transport",0);
    }
}
static void request_chunk(hb_rd_clip_receiver *r)
{
    if(!r->job.id)return;
    if(!permitted(r,r->job.epoch)){stop_job(r,HB_RD_RECEIVE_CANCELLED,"policy");return;}
    uint64_t done=0,size=r->job.size;
    if(r->job.tree){
        int next=hb__rd_tree_sink_next(r->job.tree,&r->job.index,&done,&size);
        if(next<=0){stop_job(r,next==0?HB_RD_RECEIVE_COMPLETE:HB_RD_RECEIVE_FAILED,next==0?NULL:"storage");return;}
    }else done=hb__rd_file_sink_done(r->job.sink);
    if(!r->job.tree&&done==r->job.size){
        bool success=hb__rd_file_sink_finish(r->job.sink);stop_job(r,success?HB_RD_RECEIVE_COMPLETE:HB_RD_RECEIVE_FAILED,success?NULL:"storage");return;
    }
    if(!r->clip||!r->clip->ClientFileContentsRequest){stop_job(r,HB_RD_RECEIVE_FAILED,"disconnected");return;}
    /* Stream IDs are never reused: a cancelled job's late packets cannot be
     * mistaken for a subsequent receive at the same index and offset. */
    if(r->stream_sequence==UINT32_MAX){stop_job(r,HB_RD_RECEIVE_FAILED,"stream_limit");return;}
    uint64_t remaining=size-done;r->job.wanted=(uint32_t)(remaining>HB_RD_FILE_CHUNK_LIMIT?HB_RD_FILE_CHUNK_LIMIT:remaining);
    r->job.stream=++r->stream_sequence;r->job.deadline=GetTickCount64()+RESPONSE_TIMEOUT;
    CLIPRDR_FILE_CONTENTS_REQUEST request={.streamId=r->job.stream,.listIndex=r->job.index,.dwFlags=FILECONTENTS_RANGE,
        .nPositionLow=(UINT32)done,.nPositionHigh=(UINT32)(done>>32),.cbRequested=r->job.wanted,
        .haveClipDataId=r->job.offer->lock!=0,.clipDataId=r->job.offer->lock};
    if(r->clip->ClientFileContentsRequest(r->clip,&request)!=CHANNEL_RC_OK)stop_job(r,HB_RD_RECEIVE_FAILED,"transport");
}
hb_rd_clip_receiver *hb__rd_clip_receiver_new(hb_rd *rd)
{
    hb_rd_clip_receiver *r=calloc(1,sizeof *r);if(!r)return NULL;r->rd=rd;pthread_mutex_init(&r->mutex,NULL);return r;
}
void hb__rd_clip_receiver_bind(hb_rd_clip_receiver *r,CliprdrClientContext *clip)
{
    if(!r)return;pthread_mutex_lock(&r->mutex);
    if(r->clip){stop_job(r,HB_RD_RECEIVE_FAILED,"disconnected");clear_selection(r);unlock(r,r->pending.lock);}
    memset(&r->pending,0,sizeof r->pending);r->next.format=0;r->flags=0;r->clip=clip;
    pthread_mutex_unlock(&r->mutex);
}
void hb__rd_clip_receiver_free(hb_rd_clip_receiver *r)
{
    if(!r)return;
    /* The session destructor may already have closed its event pipe. Channel
     * unbind reports termination; final disposal only releases local state. */
    hb__rd_file_sink_free(r->job.sink);hb__rd_tree_sink_free(r->job.tree);free(r->job.destination);release(r,r->job.offer);
    release(r,r->offer);unlock(r,r->pending.lock);pthread_mutex_destroy(&r->mutex);free(r);
}
void hb__rd_clip_receiver_caps(hb_rd_clip_receiver *r,UINT32 flags)
{
    if(!r)return;pthread_mutex_lock(&r->mutex);r->flags=flags;
    if(!(flags&CB_STREAM_FILECLIP_ENABLED)){stop_job(r,HB_RD_RECEIVE_FAILED,"unsupported");if(r->offer)clear_selection(r);}
    pthread_mutex_unlock(&r->mutex);
}
UINT hb__rd_clip_receiver_list(hb_rd_clip_receiver *r,const CLIPRDR_FORMAT_LIST *list)
{
    if(!r)return CHANNEL_RC_OK;pthread_mutex_lock(&r->mutex);policy_locked(r);
    if(r->job.id&&!r->job.offer->lock)stop_job(r,HB_RD_RECEIVE_FAILED,"selection_changed");
    clear_selection(r);
    UINT32 text=0,files=0;
    if(list&&list->formats&&list->numFormats<=4096)for(UINT32 i=0;i<list->numFormats;i++){
        if(list->formats[i].formatId==CF_UNICODETEXT)text=CF_UNICODETEXT;
        const char *name=list->formats[i].formatName;
        if(name&&!strcmp(name,"FileGroupDescriptorW"))files=list->formats[i].formatId;
    }
    if(hb__rd_clip_receive(r->rd)){
        bool supported=(r->flags&CB_STREAM_FILECLIP_ENABLED)!=0;
        r->next.format=files&&supported?files:text;r->next.files=files&&supported;
        r->next.generation=r->generation;r->next.epoch=atomic_load(&r->rd->receive_epoch);
        if(files&&!supported)selection_event(r,HB_RD_REMOTE_FILES_FAILED,"unsupported",0);
        request_format(r);
    }
    pthread_mutex_unlock(&r->mutex);return CHANNEL_RC_OK;
}
UINT hb__rd_clip_receiver_data(hb_rd_clip_receiver *r,const CLIPRDR_FORMAT_DATA_RESPONSE *response)
{
    if(!r)return CHANNEL_RC_OK;pthread_mutex_lock(&r->mutex);policy_locked(r);
    if(!r->pending.active){pthread_mutex_unlock(&r->mutex);return CHANNEL_RC_OK;}
    bool current=r->pending.generation==r->generation&&!r->pending.expired&&permitted(r,r->pending.epoch);
    bool success=current&&response&&response->common.msgFlags==CB_RESPONSE_OK&&response->requestedFormatData;
    UINT32 lock=r->pending.lock;
    if(current&&r->pending.files){
        hb_rd_remote_files *files=success&&(r->flags&CB_STREAM_FILECLIP_ENABLED)?hb__rd_remote_files_parse_tree(response->requestedFormatData,response->common.dataLen,(r->flags&CB_HUGE_FILE_SUPPORT_ENABLED)!=0):NULL;
        remote_offer *offer=files?calloc(1,sizeof *offer):NULL;
        if(offer){
            offer->files=files;offer->id=r->generation;offer->epoch=r->pending.epoch;offer->lock=lock;offer->refs=1;lock=0;r->offer=offer;
            cJSON *root=cJSON_CreateObject(),*items=cJSON_AddArrayToObject(root,"files");uint64_t total=0;bool valid=root&&items;
            for(uint32_t i=0;valid&&i<hb__rd_remote_files_count(files);i++){
                if(hb__rd_remote_file_parent(files,i)!=UINT32_MAX)continue;
                uint64_t size=0;hb__rd_remote_file_total(files,i,&size);total+=size;cJSON *entry=cJSON_CreateObject();
                valid=entry&&cJSON_AddStringToObject(entry,"name",hb__rd_remote_file_name(files,i))&&cJSON_AddNumberToObject(entry,"size",(double)size)&&
                    cJSON_AddNumberToObject(entry,"index",i)&&cJSON_AddBoolToObject(entry,"directory",hb__rd_remote_file_directory(files,i))&&cJSON_AddItemToArray(items,entry);
                if(!valid)cJSON_Delete(entry);
            }
            char *json=valid?cJSON_PrintUnformatted(root):NULL;cJSON_Delete(root);
            if(json){selection_event(r,HB_RD_REMOTE_FILES_AVAILABLE,json,total);free(json);}
            else {release(r,r->offer);r->offer=NULL;selection_event(r,HB_RD_REMOTE_FILES_FAILED,"storage",0);}
        }else{hb__rd_remote_files_free(files);selection_event(r,HB_RD_REMOTE_FILES_FAILED,success?"invalid_files":"remote_failed",0);}
    }else if(success&&response->common.dataLen<=2*1024*1024&&response->common.dataLen%2==0){
        size_t n=response->common.dataLen/sizeof(WCHAR);WCHAR *wide=calloc(n+1,sizeof *wide);
        if(wide){memcpy(wide,response->requestedFormatData,n*sizeof *wide);char *text=ConvertWCharToUtf8Alloc(wide,NULL);if(text){hb__rd_clipboard(r->rd,text);free(text);}free(wide);}
    }
    unlock(r,lock);memset(&r->pending,0,sizeof r->pending);request_format(r);
    pthread_mutex_unlock(&r->mutex);return CHANNEL_RC_OK;
}
UINT hb__rd_clip_receiver_contents(hb_rd_clip_receiver *r,const CLIPRDR_FILE_CONTENTS_RESPONSE *response)
{
    if(!r)return CHANNEL_RC_OK;pthread_mutex_lock(&r->mutex);policy_locked(r);
    if(r->job.id&&response&&response->streamId==r->job.stream){
        bool valid=response->common.msgFlags==CB_RESPONSE_OK&&response->cbRequested>0&&response->cbRequested<=r->job.wanted&&
            response->common.dataLen==response->cbRequested+4&&response->requestedData;
        if(!valid)stop_job(r,HB_RD_RECEIVE_FAILED,"invalid_contents");
        else if(!(r->job.tree?hb__rd_tree_sink_write(r->job.tree,response->requestedData,response->cbRequested):
            hb__rd_file_sink_write(r->job.sink,response->requestedData,response->cbRequested)))stop_job(r,HB_RD_RECEIVE_FAILED,"storage");
        else {job_event(r,r->job.id,HB_RD_RECEIVE_PROGRESS,job_done(r),r->job.size,NULL,NULL);request_chunk(r);}
    }
    pthread_mutex_unlock(&r->mutex);return CHANNEL_RC_OK;
}
void hb__rd_clip_receiver_input(hb_rd_clip_receiver *r,const rd_in *input)
{
    if(!r)return;pthread_mutex_lock(&r->mutex);policy_locked(r);
    if(input->t==RD_IN_FILE_RECEIVE_CANCEL){if(r->job.id==input->id)stop_job(r,HB_RD_RECEIVE_CANCELLED,NULL);}
    else if(input->t==RD_IN_FILE_RECEIVE){
        const char *failure=!permitted(r,input->epoch)?"policy":!r->clip?"disconnected":r->job.id?"busy":
            !r->offer||r->offer->id!=input->related||r->offer->epoch!=input->epoch?"selection_changed":NULL;
        uint64_t size=0;if(!failure&&!hb__rd_remote_file_total(r->offer->files,(uint32_t)input->x,&size))failure="invalid_index";
        hb_rd_file_sink *sink=NULL;hb_rd_tree_sink *tree=NULL;
        if(!failure){
            if(hb__rd_remote_file_directory(r->offer->files,(uint32_t)input->x))tree=hb__rd_tree_sink_new(input->text,r->offer->files,(uint32_t)input->x);
            else sink=hb__rd_file_sink_new(input->text,size);
            if(!sink&&!tree)failure="storage";
        }
        char *path=failure?NULL:strdup(input->text);if(!failure&&!path)failure="storage";
        if(failure){hb__rd_file_sink_free(sink);hb__rd_tree_sink_free(tree);job_event(r,input->id,HB_RD_RECEIVE_FAILED,0,size,failure,NULL);}
        else {
            r->job.id=input->id;r->job.index=(uint32_t)input->x;r->job.size=size;r->job.epoch=input->epoch;
            r->job.sink=sink;r->job.tree=tree;r->job.offer=r->offer;r->offer->refs++;r->job.destination=path;
            job_event(r,input->id,HB_RD_RECEIVE_STARTED,0,size,NULL,NULL);request_chunk(r);
        }
    }
    pthread_mutex_unlock(&r->mutex);
}
void hb__rd_clip_receiver_local_copy(hb_rd_clip_receiver *r)
{
    if(!r)return;pthread_mutex_lock(&r->mutex);
    if(r->job.id&&!r->job.offer->lock)stop_job(r,HB_RD_RECEIVE_FAILED,"selection_changed");clear_selection(r);
    pthread_mutex_unlock(&r->mutex);
}
void hb__rd_clip_receiver_tick(hb_rd_clip_receiver *r)
{
    if(!r)return;pthread_mutex_lock(&r->mutex);policy_locked(r);uint64_t now=GetTickCount64();
    if(r->job.id&&now>=r->job.deadline)stop_job(r,HB_RD_RECEIVE_FAILED,"timeout");
    if(r->pending.active&&!r->pending.expired&&now>=r->pending.deadline){
        /* FormatDataResponse carries no request ID. Keep the expired slot
         * until its response drains; issuing another request could mislabel
         * old descriptor/text bytes as a new selection. */
        r->pending.expired=true;if(r->pending.files&&r->pending.generation==r->generation)selection_event(r,HB_RD_REMOTE_FILES_FAILED,"metadata_timeout",0);
        unlock(r,r->pending.lock);r->pending.lock=0;
    }
    pthread_mutex_unlock(&r->mutex);
}
