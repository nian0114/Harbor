/* Exercise the actual production channel callbacks and public input queue.
 * Files are real private fixtures; packet receivers capture bytes as a peer. */
#include "../src/rd_rdp.c"
#include "test.h"
#include <freerdp/utils/cliprdr_utils.h>
#include <fcntl.h>
#include <limits.h>
#include <sys/stat.h>

static struct { UINT32 format,stream,length;UINT16 flags;char name[64];BYTE *bytes;UINT32 caps; } captured;
static UINT formats(CliprdrClientContext *c,const CLIPRDR_FORMAT_LIST *list)
{
    (void)c;captured.format=list->numFormats?list->formats[0].formatId:0;
    snprintf(captured.name,sizeof captured.name,"%s",list->numFormats&&list->formats[0].formatName?list->formats[0].formatName:"");return CHANNEL_RC_OK;
}
static void take(const BYTE *data,UINT32 length,UINT16 flags)
{
    free(captured.bytes);captured.bytes=NULL;captured.length=length;captured.flags=flags;
    if(length){captured.bytes=malloc(length);CHECK(captured.bytes!=NULL);if(captured.bytes)memcpy(captured.bytes,data,length);}
}
static UINT descriptor(CliprdrClientContext *c,const CLIPRDR_FORMAT_DATA_RESPONSE *response)
{
    (void)c;take(response->requestedFormatData,response->common.dataLen,response->common.msgFlags);return CHANNEL_RC_OK;
}
static UINT contents(CliprdrClientContext *c,const CLIPRDR_FILE_CONTENTS_RESPONSE *response)
{
    (void)c;captured.stream=response->streamId;take(response->requestedData,response->cbRequested,response->common.msgFlags);return CHANNEL_RC_OK;
}
static UINT capabilities(CliprdrClientContext *c,const CLIPRDR_CAPABILITIES *caps)
{
    (void)c;captured.caps=((const CLIPRDR_GENERAL_CAPABILITY_SET *)caps->capabilitySets)->generalFlags;return CHANNEL_RC_OK;
}
static void pipe_pair(int *reader,int *writer)
{
    int pair[2];CHECK_EQ_INT(pipe(pair),0);*reader=pair[0];*writer=pair[1];
    fcntl(*reader,F_SETFL,O_NONBLOCK);fcntl(*writer,F_SETFL,O_NONBLOCK);
}
static void pump(hb_rd *rd,rd_rdp *be)
{
    rd_in input[16];size_t count;
    while((count=hb__rd_in_drain(rd,input,16)))for(size_t i=0;i<count;i++)rdp_send_input(rd,be,&input[i]);
    hb__rd_in_drain_fd(rd);
}
static int stages(hb_rd *rd,uint64_t id,int *progress,uint64_t *done)
{
    hb_rd_event ev;int last=0;if(progress)*progress=0;
    while(hb_rd_next_event(rd,&ev)){
        if(ev.type==HB_RD_EV_FILE_CLIPBOARD&&ev.id==id){last=ev.code;if(progress&&ev.code==HB_RD_FILE_PROGRESS)(*progress)++;if(done)*done=ev.done;}
        hb_rd_event_clear(&ev);
    }
    return last;
}
static void request(CliprdrClientContext *clip,UINT32 index,UINT32 flags,uint64_t offset,UINT32 bytes,bool locked,UINT32 lock)
{
    CLIPRDR_FILE_CONTENTS_REQUEST request={.streamId=77,.listIndex=index,.dwFlags=flags,.nPositionLow=(UINT32)offset,.nPositionHigh=(UINT32)(offset>>32),.cbRequested=bytes,.haveClipDataId=locked,.clipDataId=lock};
    CHECK_EQ_INT(clip->ServerFileContentsRequest(clip,&request),CHANNEL_RC_OK);CHECK_EQ_INT(captured.stream,77);
}
int main(void)
{
    CHECK_EQ_INT(hb_core_init(),0);hb_rd rd={0};rd.o.proto=HB_RD_RDP;
    pthread_mutex_init(&rd.ev_mu,NULL);pthread_mutex_init(&rd.in_mu,NULL);
    atomic_init(&rd.view_only,false);atomic_init(&rd.clipboard_policy,HB_RD_CLIP_BOTH);atomic_init(&rd.file_offer_sequence,0);
    pipe_pair(&rd.ev_r,&rd.ev_w);pipe_pair(&rd.cmd_r,&rd.cmd_w);
    rdpInput input={0};rdpContext context={.input=&input};rd_rdp be={.rd=&rd,.ctx=&context};rd.be=&be;
    pthread_mutex_init(&be.clip_mu,NULL);rdp_map_put(&context,&rd);
    CliprdrClientContext clip={.ClientFormatList=formats,.ClientCapabilities=capabilities,.ClientFormatDataResponse=descriptor,.ClientFileContentsResponse=contents};
    ChannelConnectedEventArgs connected={.name=CLIPRDR_SVC_CHANNEL_NAME,.pInterface=&clip};rdp_channel_connected(&context,&connected);
    CLIPRDR_MONITOR_READY ready={0};CHECK_EQ_INT(clip.MonitorReady(&clip,&ready),CHANNEL_RC_OK);
    CHECK((captured.caps&CB_STREAM_FILECLIP_ENABLED)!=0);CHECK((captured.caps&CB_CAN_LOCK_CLIPDATA)!=0);
    CLIPRDR_GENERAL_CAPABILITY_SET general={.capabilitySetType=CB_CAPSTYPE_GENERAL,.capabilitySetLength=CB_CAPSTYPE_GENERAL_LEN,.version=CB_CAPS_VERSION_2,.generalFlags=captured.caps};
    CLIPRDR_CAPABILITIES caps={.cCapabilitiesSets=1,.capabilitySets=(CLIPRDR_CAPABILITY_SET *)&general};CHECK_EQ_INT(clip.ServerCapabilities(&clip,&caps),CHANNEL_RC_OK);
    char root[]="/tmp/hb-rdp-wire-XXXXXX";CHECK(mkdtemp(root)!=NULL);char first[PATH_MAX],empty[PATH_MAX],second[PATH_MAX];
    snprintf(first,sizeof first,"%s/local notes.bin",root);snprintf(empty,sizeof empty,"%s/empty.txt",root);snprintf(second,sizeof second,"%s/second.txt",root);
    size_t size=2*HB_RD_FILE_CHUNK_LIMIT+17;BYTE *data=malloc(size);CHECK(data!=NULL);for(size_t i=0;i<size;i++)data[i]=(BYTE)(i%251);
    int fd=open(first,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0);CHECK_EQ_INT(write(fd,data,size),size);close(fd);
    fd=open(empty,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0);close(fd);
    fd=open(second,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0);CHECK_EQ_INT(write(fd,"second",6),6);close(fd);
    const char *paths[]={first,empty};uint64_t first_id=hb_rd_clipboard_files(&rd,paths,2);CHECK(first_id>0);pump(&rd,&be);
    CHECK_EQ_INT(stages(&rd,first_id,NULL,NULL),HB_RD_FILE_OFFERED);CHECK_EQ_INT(captured.format,RDP_FILE_FORMAT);CHECK_EQ_STR(captured.name,"FileGroupDescriptorW");
    CLIPRDR_FORMAT_DATA_REQUEST meta={.requestedFormatId=RDP_FILE_FORMAT};CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip,&meta),CHANNEL_RC_OK);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);
    FILEDESCRIPTORW *descriptors=NULL;UINT32 count=0;CHECK_EQ_INT(cliprdr_parse_file_list(captured.bytes,captured.length,&descriptors,&count),0);CHECK_EQ_INT(count,2);
    if(descriptors&&count==2){char *name=ConvertWCharToUtf8Alloc(descriptors[0].cFileName,NULL);CHECK_EQ_STR(name,"local notes.bin");free(name);CHECK_EQ_INT(descriptors[0].nFileSizeLow,size);}free(descriptors);
    request(&clip,0,FILECONTENTS_RANGE,HB_RD_FILE_CHUNK_LIMIT,100,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);CHECK(!memcmp(captured.bytes,data+HB_RD_FILE_CHUNK_LIMIT,100));
    /* A far range cannot manufacture full-file progress. */
    uint64_t done=999;CHECK_EQ_INT(stages(&rd,first_id,NULL,&done),HB_RD_FILE_PROGRESS);CHECK_EQ_INT(done,0);
    request(&clip,1,FILECONTENTS_SIZE,0,8,false,0);CHECK_EQ_INT(captured.length,8);for(int i=0;i<8;i++)CHECK_EQ_INT(captured.bytes[i],0);
    request(&clip,0,FILECONTENTS_RANGE,0,HB_RD_FILE_CHUNK_LIMIT,false,0);CHECK_EQ_INT(captured.length,HB_RD_FILE_CHUNK_LIMIT);CHECK(!memcmp(captured.bytes,data,captured.length));
    request(&clip,0,FILECONTENTS_RANGE,HB_RD_FILE_CHUNK_LIMIT,HB_RD_FILE_CHUNK_LIMIT,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);
    request(&clip,0,FILECONTENTS_RANGE,2*HB_RD_FILE_CHUNK_LIMIT,100,false,0);CHECK_EQ_INT(captured.length,17);CHECK(!memcmp(captured.bytes,data+2*HB_RD_FILE_CHUNK_LIMIT,17));
    int progress=0;CHECK_EQ_INT(stages(&rd,first_id,&progress,&done),HB_RD_FILE_SENT);CHECK_EQ_INT(done,size);CHECK(progress<=1);
    CLIPRDR_LOCK_CLIPBOARD_DATA lock={.clipDataId=41};CHECK_EQ_INT(clip.ServerLockClipboardData(&clip,&lock),CHANNEL_RC_OK);
    const char *new_paths[]={second};uint64_t second_id=hb_rd_clipboard_files(&rd,new_paths,1);pump(&rd,&be);CHECK(second_id>first_id);
    request(&clip,0,FILECONTENTS_RANGE,0,6,true,41);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);CHECK(!memcmp(captured.bytes,data,6));
    request(&clip,0,FILECONTENTS_RANGE,0,6,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);CHECK(!memcmp(captured.bytes,"second",6));
    hb_rd_clipboard_files_cancel(&rd,first_id);pump(&rd,&be);request(&clip,0,FILECONTENTS_RANGE,0,6,true,41);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    request(&clip,99,FILECONTENTS_RANGE,0,6,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    request(&clip,0,FILECONTENTS_RANGE,UINT64_MAX,6,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    request(&clip,0,FILECONTENTS_SIZE|FILECONTENTS_RANGE,0,8,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    request(&clip,0,FILECONTENTS_RANGE,0,UINT32_MAX,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    request(&clip,0,FILECONTENTS_RANGE,0,6,true,999);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    const char *invalid_paths[]={"/Harbor-missing-file-fixture"};uint64_t invalid=hb_rd_clipboard_files(&rd,invalid_paths,1);pump(&rd,&be);
    CHECK_EQ_INT(stages(&rd,invalid,NULL,NULL),HB_RD_FILE_FAILED);CHECK(be.file_offer&&be.file_offer->id==second_id);
    request(&clip,0,FILECONTENTS_RANGE,0,6,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);CHECK(!memcmp(captured.bytes,"second",6));
    lock.clipDataId=42;CHECK_EQ_INT(clip.ServerLockClipboardData(&clip,&lock),CHANNEL_RC_OK);
    hb_rd_clipboard(&rd,"latest plain text");pump(&rd,&be);CHECK(be.file_offer==NULL);CHECK_EQ_INT(captured.format,CF_UNICODETEXT);
    CLIPRDR_FORMAT_DATA_REQUEST text_request={.requestedFormatId=CF_UNICODETEXT};CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip,&text_request),CHANNEL_RC_OK);
    char *plain=ConvertWCharToUtf8Alloc((const WCHAR *)captured.bytes,NULL);CHECK_EQ_STR(plain,"latest plain text");free(plain);
    request(&clip,0,FILECONTENTS_RANGE,0,6,true,42);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);CHECK(!memcmp(captured.bytes,"second",6));
    CLIPRDR_UNLOCK_CLIPBOARD_DATA unlock={.clipDataId=42};CHECK_EQ_INT(clip.ServerUnlockClipboardData(&clip,&unlock),CHANNEL_RC_OK);
    request(&clip,0,FILECONTENTS_RANGE,0,6,true,42);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    CHECK(hb_rd_clipboard_files(&rd,paths,2)>0);pump(&rd,&be);
    for(UINT32 i=0;i<RDP_FILE_LOCKS+1;i++){lock.clipDataId=100+i;CHECK_EQ_INT(clip.ServerLockClipboardData(&clip,&lock),CHANNEL_RC_OK);}
    request(&clip,0,FILECONTENTS_RANGE,0,6,true,100+RDP_FILE_LOCKS);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    hb_rd_set_view_only(&rd,true);request(&clip,0,FILECONTENTS_RANGE,0,6,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);pump(&rd,&be);CHECK(be.file_offer==NULL);
    for(size_t i=0;i<RDP_FILE_LOCKS;i++)CHECK(be.file_locks[i].offer==NULL);
    CHECK_EQ_INT(hb_rd_clipboard_files(&rd,new_paths,1),0);hb_rd_set_view_only(&rd,false);
    uint64_t queued=hb_rd_clipboard_files(&rd,new_paths,1);CHECK(queued>0);hb_rd_set_clipboard_policy(&rd,HB_RD_CLIP_NONE);pump(&rd,&be);
    CHECK_EQ_INT(stages(&rd,queued,NULL,NULL),HB_RD_FILE_FAILED);CHECK(be.file_offer==NULL);CHECK_EQ_INT(hb_rd_clipboard_files(&rd,new_paths,1),0);
    hb_rd_set_clipboard_policy(&rd,HB_RD_CLIP_BOTH);
    general.generalFlags=CB_USE_LONG_FORMAT_NAMES;CHECK_EQ_INT(clip.ServerCapabilities(&clip,&caps),CHANNEL_RC_OK);
    uint64_t unsupported=hb_rd_clipboard_files(&rd,new_paths,1);pump(&rd,&be);CHECK_EQ_INT(stages(&rd,unsupported,NULL,NULL),HB_RD_FILE_FAILED);CHECK(be.file_offer==NULL);
    general.generalFlags=captured.caps;CHECK_EQ_INT(clip.ServerCapabilities(&clip,&caps),CHANNEL_RC_OK);
    uint64_t changed=hb_rd_clipboard_files(&rd,new_paths,1);pump(&rd,&be);
    fd=open(second,O_WRONLY|O_TRUNC);CHECK(fd>=0);CHECK_EQ_INT(write(fd,"x",1),1);close(fd);
    request(&clip,0,FILECONTENTS_RANGE,0,6,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);CHECK(be.file_offer==NULL);CHECK_EQ_INT(stages(&rd,changed,NULL,NULL),HB_RD_FILE_FAILED);
    CHECK_EQ_INT(captured.format,CF_UNICODETEXT);
    uint64_t metadata_changed=hb_rd_clipboard_files(&rd,paths,2);CHECK(metadata_changed>0);pump(&rd,&be);
    fd=open(first,O_WRONLY|O_TRUNC);CHECK(fd>=0);close(fd);
    CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip,&meta),CHANNEL_RC_OK);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    CHECK(be.file_offer==NULL);CHECK_EQ_INT(stages(&rd,metadata_changed,NULL,NULL),HB_RD_FILE_FAILED);
    const char *empty_only[]={empty};uint64_t empty_id=hb_rd_clipboard_files(&rd,empty_only,1);CHECK(empty_id>0);pump(&rd,&be);stages(&rd,empty_id,NULL,NULL);
    /* A peer already knows this file has size zero from FileGroupDescriptorW.
     * It need not issue redundant SIZE/RANGE requests to paste an empty file. */
    CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip,&meta),CHANNEL_RC_OK);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);
    CHECK_EQ_INT(stages(&rd,empty_id,NULL,&done),HB_RD_FILE_SENT);CHECK_EQ_INT(done,0);
    /* Huge-file negotiation applies to both descriptor serialization and the
     * historical 2 GiB boundary, rather than only offsets above 4 GiB. */
    const char *large_paths[]={first};
    fd=open(first,O_WRONLY);CHECK(fd>=0);CHECK_EQ_INT(ftruncate(fd,(off_t)((UINT64_C(1)<<32)+17)),0);close(fd);
    uint64_t large_id=hb_rd_clipboard_files(&rd,large_paths,1);CHECK(large_id>0);pump(&rd,&be);
    CHECK_EQ_INT(stages(&rd,large_id,NULL,NULL),HB_RD_FILE_OFFERED);
    CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip,&meta),CHANNEL_RC_OK);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);
    if(captured.flags==CB_RESPONSE_OK){FILEDESCRIPTORW *list=NULL;UINT32 count=0;CHECK_EQ_INT(cliprdr_parse_file_list(captured.bytes,captured.length,&list,&count),0);
        CHECK_EQ_INT(count,1);if(list&&count==1){CHECK_EQ_INT(list[0].nFileSizeHigh,1);CHECK_EQ_INT(list[0].nFileSizeLow,17);}free(list);}
    hb_rd_clipboard_files_cancel(&rd,large_id);pump(&rd,&be);
    general.generalFlags=captured.caps&~CB_HUGE_FILE_SUPPORT_ENABLED;CHECK_EQ_INT(clip.ServerCapabilities(&clip,&caps),CHANNEL_RC_OK);
    fd=open(first,O_WRONLY);CHECK(fd>=0);CHECK_EQ_INT(ftruncate(fd,(off_t)(UINT64_C(1)<<31)),0);close(fd);
    uint64_t legacy=hb_rd_clipboard_files(&rd,large_paths,1);CHECK(legacy>0);pump(&rd,&be);
    CHECK_EQ_INT(stages(&rd,legacy,NULL,NULL),HB_RD_FILE_FAILED);
    fd=open(first,O_WRONLY);CHECK(fd>=0);CHECK_EQ_INT(ftruncate(fd,(off_t)((UINT64_C(1)<<31)-1)),0);close(fd);
    legacy=hb_rd_clipboard_files(&rd,large_paths,1);CHECK(legacy>0);pump(&rd,&be);
    CHECK_EQ_INT(stages(&rd,legacy,NULL,NULL),HB_RD_FILE_OFFERED);
    CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip,&meta),CHANNEL_RC_OK);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);
    char folder[PATH_MAX],folder_empty[PATH_MAX],folder_data[PATH_MAX],folder_big[PATH_MAX];
    snprintf(folder,sizeof folder,"%s/Project",root);snprintf(folder_empty,sizeof folder_empty,"%s/empty",folder);
    snprintf(folder_data,sizeof folder_data,"%s/payload.txt",folder);snprintf(folder_big,sizeof folder_big,"%s/big.bin",folder);
    CHECK_EQ_INT(mkdir(folder,0700),0);CHECK_EQ_INT(mkdir(folder_empty,0700),0);
    fd=open(folder_data,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0);CHECK_EQ_INT(write(fd,"abc",3),3);close(fd);
    fd=open(folder_big,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0);CHECK_EQ_INT(ftruncate(fd,(off_t)(UINT64_C(1)<<31)),0);close(fd);
    /* Nested files, not just the number of top-level drop URLs, participate
     * in capability checks before the previous offer is replaced. */
    const char *tree[]={folder};uint64_t tree_id=hb_rd_clipboard_files(&rd,tree,1);CHECK(tree_id>0);pump(&rd,&be);
    CHECK_EQ_INT(stages(&rd,tree_id,NULL,NULL),HB_RD_FILE_FAILED);CHECK(be.file_offer&&be.file_offer->id==legacy);
    general.generalFlags=captured.caps;CHECK_EQ_INT(clip.ServerCapabilities(&clip,&caps),CHANNEL_RC_OK);
    tree_id=hb_rd_clipboard_files(&rd,tree,1);CHECK(tree_id>0);pump(&rd,&be);
    CHECK_EQ_INT(stages(&rd,tree_id,NULL,NULL),HB_RD_FILE_OFFERED);CHECK(be.file_offer&&be.file_offer->total==(UINT64_C(1)<<31)+3);
    hb_rd_clipboard_files_cancel(&rd,tree_id);pump(&rd,&be);CHECK_EQ_INT(stages(&rd,tree_id,NULL,NULL),HB_RD_FILE_CANCELLED);unlink(folder_big);
    tree_id=hb_rd_clipboard_files(&rd,tree,1);CHECK(tree_id>0);pump(&rd,&be);
    CHECK_EQ_INT(stages(&rd,tree_id,NULL,NULL),HB_RD_FILE_OFFERED);CHECK(be.file_offer&&be.file_offer->total==3);
    CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip,&meta),CHANNEL_RC_OK);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);
    descriptors=NULL;count=0;CHECK_EQ_INT(cliprdr_parse_file_list(captured.bytes,captured.length,&descriptors,&count),0);CHECK_EQ_INT(count,3);
    if(descriptors&&count==3){
        const char *names[]={"Project","Project\\empty","Project\\payload.txt"};
        for(UINT32 i=0;i<count;i++){char *name=ConvertWCharToUtf8Alloc(descriptors[i].cFileName,NULL);CHECK_EQ_STR(name,names[i]);free(name);
            CHECK_EQ_INT((descriptors[i].dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0,i<2);}
    }
    free(descriptors);CHECK_EQ_INT(stages(&rd,tree_id,NULL,NULL),0);CHECK(be.file_offer&&!be.file_offer->sent);
    request(&clip,0,FILECONTENTS_RANGE,0,1,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);CHECK(be.file_offer&&be.file_offer->id==tree_id);
    request(&clip,2,FILECONTENTS_RANGE,0,3,false,0);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);CHECK_EQ_INT(captured.length,3);CHECK(!memcmp(captured.bytes,"abc",3));
    CHECK_EQ_INT(stages(&rd,tree_id,NULL,&done),HB_RD_FILE_SENT);CHECK_EQ_INT(done,3);
    lock.clipDataId=999;CHECK_EQ_INT(clip.ServerLockClipboardData(&clip,&lock),CHANNEL_RC_OK);
    hb_rd_clipboard(&rd,"text after folder");pump(&rd,&be);CHECK(be.file_offer==NULL);
    request(&clip,2,FILECONTENTS_RANGE,0,3,true,999);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);CHECK(!memcmp(captured.bytes,"abc",3));
    hb_rd_clipboard_files_cancel(&rd,tree_id);pump(&rd,&be);CHECK_EQ_INT(stages(&rd,tree_id,NULL,NULL),HB_RD_FILE_CANCELLED);
    request(&clip,2,FILECONTENTS_RANGE,0,3,true,999);CHECK_EQ_INT(captured.flags,CB_RESPONSE_FAIL);
    /* An empty directory needs only its successful descriptor response. */
    const char *empty_tree[]={folder_empty};tree_id=hb_rd_clipboard_files(&rd,empty_tree,1);CHECK(tree_id>0);pump(&rd,&be);stages(&rd,tree_id,NULL,NULL);
    CHECK_EQ_INT(clip.ServerFormatDataRequest(&clip,&meta),CHANNEL_RC_OK);CHECK_EQ_INT(captured.flags,CB_RESPONSE_OK);
    CHECK_EQ_INT(stages(&rd,tree_id,NULL,&done),HB_RD_FILE_SENT);CHECK_EQ_INT(done,0);
    hb_rd_clipboard_files_cancel(&rd,tree_id);pump(&rd,&be);unlink(folder_data);CHECK_EQ_INT(rmdir(folder_empty),0);CHECK_EQ_INT(rmdir(folder),0);
    file_reset_locked(&be);hb__rd_clip_receiver_free(be.receiver);rdp_map_del(&context);free(captured.bytes);free(data);free(rd.in_q);free(be.clip_text);
    close(rd.ev_r);close(rd.ev_w);close(rd.cmd_r);close(rd.cmd_w);pthread_mutex_destroy(&rd.ev_mu);pthread_mutex_destroy(&rd.in_mu);pthread_mutex_destroy(&be.clip_mu);
    unlink(first);unlink(empty);unlink(second);CHECK_EQ_INT(rmdir(root),0);
    printf("rd_rdp_files: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
