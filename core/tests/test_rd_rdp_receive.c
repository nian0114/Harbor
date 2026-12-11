/* Actual channel bindings, public queue and private receiver timeout handling.
 * An in-process peer supplies descriptor/contents packets; sinks are real. */
#include "../src/rd_rdp.c"
#include "../src/rd_clip_receive.c"
#include "test.h"
#include <freerdp/utils/cliprdr_utils.h>
#include <winpr/file.h>
#include <fcntl.h>
#include <limits.h>

static struct {unsigned data_requests,chunks,locks,unlocks;UINT32 format,lock;CLIPRDR_FILE_CONTENTS_REQUEST chunk;} wire;
static UINT formats(CliprdrClientContext *c,const CLIPRDR_FORMAT_LIST *list){(void)c;(void)list;return CHANNEL_RC_OK;}
static UINT acknowledge(CliprdrClientContext *c,const CLIPRDR_FORMAT_LIST_RESPONSE *response){(void)c;CHECK_EQ_INT(response->common.msgFlags,CB_RESPONSE_OK);return CHANNEL_RC_OK;}
static UINT data_request(CliprdrClientContext *c,const CLIPRDR_FORMAT_DATA_REQUEST *request){(void)c;wire.data_requests++;wire.format=request->requestedFormatId;return CHANNEL_RC_OK;}
static UINT contents_request(CliprdrClientContext *c,const CLIPRDR_FILE_CONTENTS_REQUEST *request)
{(void)c;wire.chunk=*request;wire.chunks++;CHECK_EQ_INT(request->dwFlags,FILECONTENTS_RANGE);CHECK(request->cbRequested<=HB_RD_FILE_CHUNK_LIMIT);return CHANNEL_RC_OK;}
static UINT lock_data(CliprdrClientContext *c,const CLIPRDR_LOCK_CLIPBOARD_DATA *request){(void)c;wire.locks++;wire.lock=request->clipDataId;return CHANNEL_RC_OK;}
static UINT unlock_data(CliprdrClientContext *c,const CLIPRDR_UNLOCK_CLIPBOARD_DATA *request){(void)c;CHECK(request->clipDataId>0);wire.unlocks++;return CHANNEL_RC_OK;}
static void pipes(int *reader,int *writer)
{int pair[2];CHECK_EQ_INT(pipe(pair),0);*reader=pair[0];*writer=pair[1];fcntl(*reader,F_SETFL,O_NONBLOCK);fcntl(*writer,F_SETFL,O_NONBLOCK);}
static void pump(hb_rd *rd,rd_rdp *be)
{rd_in inputs[16];size_t n;while((n=hb__rd_in_drain(rd,inputs,16)))for(size_t i=0;i<n;i++)rdp_send_input(rd,be,&inputs[i]);hb__rd_in_drain_fd(rd);}
static void announce(CliprdrClientContext *clip)
{
    CLIPRDR_FORMAT formats[]={{.formatId=CF_UNICODETEXT},{.formatId=0xd234,.formatName="FileGroupDescriptorW"}};
    CLIPRDR_FORMAT_LIST list={.numFormats=2,.formats=formats};CHECK_EQ_INT(clip->ServerFormatList(clip,&list),CHANNEL_RC_OK);
}
static void metadata(CliprdrClientContext *clip,size_t size)
{
    FILEDESCRIPTORW descriptors[2]={{.dwFlags=FD_ATTRIBUTES|FD_FILESIZE|FD_UNICODE,.dwFileAttributes=FILE_ATTRIBUTE_NORMAL,.nFileSizeLow=(UINT32)size},
                                  {.dwFlags=FD_ATTRIBUTES|FD_FILESIZE|FD_UNICODE,.dwFileAttributes=FILE_ATTRIBUTE_NORMAL}};
    const char *names[]={"payload file.bin","empty.txt"};
    for(size_t i=0;i<2;i++){size_t n=0;WCHAR *name=ConvertUtf8ToWCharAlloc(names[i],&n);CHECK(name!=NULL);if(name)memcpy(descriptors[i].cFileName,name,n*sizeof *name);free(name);}
    BYTE *data=NULL;UINT32 length=0;CHECK_EQ_INT(cliprdr_serialize_file_list(descriptors,2,&data,&length),0);
    CLIPRDR_FORMAT_DATA_RESPONSE response={.common={.msgFlags=CB_RESPONSE_OK,.dataLen=length},.requestedFormatData=data};
    CHECK_EQ_INT(clip->ServerFormatDataResponse(clip,&response),CHANNEL_RC_OK);free(data);
}
static uint64_t selection(hb_rd *rd)
{
    uint64_t id=0;hb_rd_event event;
    while(hb_rd_next_event(rd,&event)){
        if(event.type==HB_RD_EV_REMOTE_FILES&&event.code==HB_RD_REMOTE_FILES_AVAILABLE){
            id=event.id;cJSON *root=cJSON_Parse(event.text);CHECK(root!=NULL);cJSON *files=cJSON_GetObjectItem(root,"files");CHECK_EQ_INT(cJSON_GetArraySize(files),2);
            CHECK_EQ_STR(cJSON_GetObjectItem(cJSON_GetArrayItem(files,0),"name")->valuestring,"payload file.bin");cJSON_Delete(root);
        }hb_rd_event_clear(&event);
    }return id;
}
static int stage(hb_rd *rd,uint64_t id,uint64_t *done)
{
    int last=0;hb_rd_event event;while(hb_rd_next_event(rd,&event)){
        if(event.type==HB_RD_EV_FILE_RECEIVE&&event.id==id){last=event.code;if(done)*done=event.done;
            if(last==HB_RD_RECEIVE_COMPLETE){CHECK(event.text2!=NULL);CHECK(access(event.text2,F_OK)==0);}}
        hb_rd_event_clear(&event);
    }return last;
}
static void respond(CliprdrClientContext *clip,UINT32 stream,const BYTE *data,UINT32 length)
{CLIPRDR_FILE_CONTENTS_RESPONSE response={.common={.msgFlags=CB_RESPONSE_OK,.dataLen=length+4},.streamId=stream,.cbRequested=length,.requestedData=data};CHECK_EQ_INT(clip->ServerFileContentsResponse(clip,&response),CHANNEL_RC_OK);}
static void drain(hb_rd *rd){hb_rd_event event;while(hb_rd_next_event(rd,&event))hb_rd_event_clear(&event);}
int main(void)
{
    CHECK_EQ_INT(hb_core_init(),0);hb_rd rd={0};rd.o.proto=HB_RD_RDP;rd_rdp be={.rd=&rd};rd.be=&be;
    pthread_mutex_init(&rd.ev_mu,NULL);pthread_mutex_init(&rd.in_mu,NULL);pthread_mutex_init(&be.clip_mu,NULL);
    atomic_init(&rd.view_only,false);atomic_init(&rd.clipboard_policy,HB_RD_CLIP_BOTH);atomic_init(&rd.file_offer_sequence,0);atomic_init(&rd.receive_epoch,0);
    pipes(&rd.ev_r,&rd.ev_w);pipes(&rd.cmd_r,&rd.cmd_w);rdpInput input={0};rdpContext context={.input=&input};be.ctx=&context;rdp_map_put(&context,&rd);
    CliprdrClientContext clip={.ClientFormatList=formats,.ClientFormatListResponse=acknowledge,.ClientFormatDataRequest=data_request,
        .ClientFileContentsRequest=contents_request,.ClientLockClipboardData=lock_data,.ClientUnlockClipboardData=unlock_data};
    ChannelConnectedEventArgs connected={.name=CLIPRDR_SVC_CHANNEL_NAME,.pInterface=&clip};rdp_channel_connected(&context,&connected);
    CHECK(clip.ServerFileContentsResponse!=NULL);
    UINT32 flags=CB_STREAM_FILECLIP_ENABLED|CB_CAN_LOCK_CLIPDATA|CB_HUGE_FILE_SUPPORT_ENABLED;
    CLIPRDR_GENERAL_CAPABILITY_SET general={.capabilitySetType=CB_CAPSTYPE_GENERAL,.capabilitySetLength=CB_CAPSTYPE_GENERAL_LEN,.generalFlags=flags};
    CLIPRDR_CAPABILITIES caps={.cCapabilitiesSets=1,.capabilitySets=(CLIPRDR_CAPABILITY_SET *)&general};CHECK_EQ_INT(clip.ServerCapabilities(&clip,&caps),CHANNEL_RC_OK);
    size_t size=2*HB_RD_FILE_CHUNK_LIMIT+17;BYTE *payload=malloc(size);CHECK(payload!=NULL);for(size_t i=0;i<size;i++)payload[i]=(BYTE)(i%251);
    char root[]="/tmp/hb-rdp-inbound-XXXXXX";CHECK(mkdtemp(root)!=NULL);char target[PATH_MAX],empty[PATH_MAX];
    snprintf(target,sizeof target,"%s/payload file.bin",root);snprintf(empty,sizeof empty,"%s/empty.txt",root);
    announce(&clip);CHECK_EQ_INT(wire.format,0xd234);CHECK_EQ_INT(wire.data_requests,1);CHECK_EQ_INT(wire.chunks,0);CHECK_EQ_INT(wire.locks,1);
    metadata(&clip,size);uint64_t original=selection(&rd);CHECK(original>0);CHECK_EQ_INT(wire.chunks,0);CHECK(access(target,F_OK)!=0);
    uint64_t job=hb_rd_receive_file(&rd,original,0,target);CHECK(job>0);pump(&rd,&be);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_STARTED);
    CHECK(wire.chunk.haveClipDataId);CHECK_EQ_INT(wire.chunk.clipDataId,wire.lock);CHECK_EQ_INT(wire.chunk.listIndex,0);
    UINT32 first_stream=wire.chunk.streamId;
    while(be.receiver->job.id){uint64_t offset=((uint64_t)wire.chunk.nPositionHigh<<32)|wire.chunk.nPositionLow;CHECK(offset<size);respond(&clip,wire.chunk.streamId,payload+offset,wire.chunk.cbRequested);}
    uint64_t done=0;CHECK_EQ_INT(stage(&rd,job,&done),HB_RD_RECEIVE_COMPLETE);CHECK_EQ_INT(done,size);
    int fd=open(target,O_RDONLY);CHECK(fd>=0);BYTE *got=malloc(size);CHECK(got!=NULL);CHECK_EQ_INT(read(fd,got,size),size);CHECK(!memcmp(got,payload,size));close(fd);free(got);unlink(target);
    unsigned chunks=wire.chunks;job=hb_rd_receive_file(&rd,original,1,empty);pump(&rd,&be);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_COMPLETE);CHECK_EQ_INT(wire.chunks,chunks);unlink(empty);
    /* Locked old content remains the active job when a new selection arrives. */
    job=hb_rd_receive_file(&rd,original,0,target);pump(&rd,&be);drain(&rd);UINT32 old_lock=wire.chunk.clipDataId;unsigned unlocks=wire.unlocks;
    uint64_t busy=hb_rd_receive_file(&rd,original,1,empty);pump(&rd,&be);CHECK_EQ_INT(stage(&rd,busy,NULL),HB_RD_RECEIVE_FAILED);CHECK_EQ_INT(be.receiver->job.id,job);
    announce(&clip);metadata(&clip,4);uint64_t current=selection(&rd);CHECK(current>original);CHECK_EQ_INT(wire.unlocks,unlocks);
    while(be.receiver->job.id){uint64_t offset=((uint64_t)wire.chunk.nPositionHigh<<32)|wire.chunk.nPositionLow;CHECK_EQ_INT(wire.chunk.clipDataId,old_lock);respond(&clip,wire.chunk.streamId,payload+offset,wire.chunk.cbRequested);}
    CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_COMPLETE);CHECK_EQ_INT(wire.unlocks,unlocks+1);unlink(target);
    /* Cancellation frees partial storage. Old stream replies cannot feed a new
     * job, even when its index, path and expected size match. */
    job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);UINT32 cancelled_stream=wire.chunk.streamId;
    hb_rd_receive_file_cancel(&rd,job);pump(&rd,&be);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_CANCELLED);CHECK(access(target,F_OK)!=0);
    job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);CHECK(wire.chunk.streamId>cancelled_stream);
    respond(&clip,cancelled_stream,(const BYTE *)"bad!",4);CHECK_EQ_INT(hb__rd_file_sink_done(be.receiver->job.sink),0);
    respond(&clip,first_stream,(const BYTE *)"old!",4);CHECK_EQ_INT(hb__rd_file_sink_done(be.receiver->job.sink),0);
    respond(&clip,wire.chunk.streamId,(const BYTE *)"good",4);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_COMPLETE);unlink(target);
    job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);
    respond(&clip,wire.chunk.streamId,(const BYTE *)"g",1);CHECK_EQ_INT(wire.chunk.nPositionLow,1);CHECK_EQ_INT(wire.chunk.cbRequested,3);CHECK(access(target,F_OK)!=0);
    respond(&clip,wire.chunk.streamId,(const BYTE *)"ood",3);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_COMPLETE);unlink(target);
    /* Revocation is remembered across immediate re-enable, including queued
     * requests and late network callbacks before the worker consumes policy. */
    job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);UINT32 revoked=wire.chunk.streamId;
    respond(&clip,revoked,(const BYTE *)"pa",2);revoked=wire.chunk.streamId;drain(&rd);CHECK(access(target,F_OK)!=0);
    uint64_t queued=hb_rd_receive_file(&rd,current,1,empty);
    hb_rd_set_clipboard_policy(&rd,HB_RD_CLIP_SEND);CHECK_EQ_INT(hb_rd_receive_file(&rd,current,0,target),0);hb_rd_set_clipboard_policy(&rd,HB_RD_CLIP_BOTH);
    respond(&clip,revoked,(const BYTE *)"bad!",4);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_CANCELLED);pump(&rd,&be);CHECK_EQ_INT(stage(&rd,queued,NULL),HB_RD_RECEIVE_FAILED);CHECK(access(target,F_OK)!=0);CHECK(access(empty,F_OK)!=0);
    announce(&clip);metadata(&clip,4);current=selection(&rd);CHECK(current>0);
    hb_rd_set_view_only(&rd,true);pump(&rd,&be);hb_rd_set_clipboard_policy(&rd,HB_RD_CLIP_RECEIVE);
    job=hb_rd_receive_file(&rd,current,0,target);CHECK(job>0);pump(&rd,&be);drain(&rd);respond(&clip,wire.chunk.streamId,(const BYTE *)"read",4);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_COMPLETE);unlink(target);
    hb_rd_set_view_only(&rd,false);hb_rd_set_clipboard_policy(&rd,HB_RD_CLIP_BOTH);pump(&rd,&be);
    /* Bounded bad/empty content responses terminate and remove unfinished data. */
    for(int invalid=0;invalid<2;invalid++){
        job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);
        respond(&clip,wire.chunk.streamId,payload,invalid?5:0);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_FAILED);CHECK(access(target,F_OK)!=0);
    }
    job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);
    CLIPRDR_FILE_CONTENTS_RESPONSE failure={.common={.msgFlags=CB_RESPONSE_FAIL,.dataLen=4},.streamId=wire.chunk.streamId};
    CHECK_EQ_INT(clip.ServerFileContentsResponse(&clip,&failure),CHANNEL_RC_OK);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_FAILED);CHECK(access(target,F_OK)!=0);
    uint64_t bad_index=hb_rd_receive_file(&rd,current,2,target);pump(&rd,&be);CHECK_EQ_INT(stage(&rd,bad_index,NULL),HB_RD_RECEIVE_FAILED);CHECK(access(target,F_OK)!=0);
    job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);be.receiver->job.deadline=0;hb__rd_clip_receiver_tick(be.receiver);
    CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_FAILED);CHECK(access(target,F_OK)!=0);
    /* An unlabelled metadata response must drain before the next request. */
    announce(&clip);unsigned requests=wire.data_requests;be.receiver->pending.deadline=0;hb__rd_clip_receiver_tick(be.receiver);drain(&rd);
    announce(&clip);CHECK_EQ_INT(wire.data_requests,requests);metadata(&clip,99);CHECK_EQ_INT(selection(&rd),0);CHECK_EQ_INT(wire.data_requests,requests+1);
    metadata(&clip,4);current=selection(&rd);CHECK(current>0);
    /* A peer without clipboard locking loses the old transfer on a new copy. */
    general.generalFlags=flags&~CB_CAN_LOCK_CLIPDATA;CHECK_EQ_INT(clip.ServerCapabilities(&clip,&caps),CHANNEL_RC_OK);
    announce(&clip);metadata(&clip,4);current=selection(&rd);job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);CHECK(!wire.chunk.haveClipDataId);
    announce(&clip);CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_FAILED);CHECK(access(target,F_OK)!=0);metadata(&clip,4);current=selection(&rd);
    job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);hb_rd_clipboard(&rd,"new local text");pump(&rd,&be);
    CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_FAILED);CHECK(access(target,F_OK)!=0);
    announce(&clip);metadata(&clip,4);current=selection(&rd);
    job=hb_rd_receive_file(&rd,current,0,target);pump(&rd,&be);drain(&rd);
    ChannelDisconnectedEventArgs disconnected={.name=CLIPRDR_SVC_CHANNEL_NAME,.pInterface=&clip};rdp_channel_disconnected(&context,&disconnected);
    CHECK_EQ_INT(stage(&rd,job,NULL),HB_RD_RECEIVE_FAILED);CHECK(access(target,F_OK)!=0);CHECK_EQ_INT(rmdir(root),0);
    CHECK_EQ_INT(hb_rd_receive_file(NULL,current,0,target),0);rd.o.proto=HB_RD_VNC;CHECK_EQ_INT(hb_rd_receive_file(&rd,current,0,target),0);rd.o.proto=HB_RD_RDP;
    hb__rd_clip_receiver_free(be.receiver);rdp_map_del(&context);free(payload);free(rd.in_q);drain(&rd);
    close(rd.ev_r);close(rd.ev_w);close(rd.cmd_r);close(rd.cmd_w);pthread_mutex_destroy(&rd.ev_mu);pthread_mutex_destroy(&rd.in_mu);pthread_mutex_destroy(&be.clip_mu);
    printf("rd_rdp_receive: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
