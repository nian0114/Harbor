/* Persistent terminal adapter. Authentication, transport encryption and jump
 * hosts remain in ssh.c; only the target's stdio is framed. */
#include "ssh_priv.h"
#include "cJSON.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <sodium.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define CACHE_DEFAULT (512ULL*1024ULL*1024ULL)
#define TX_LIMIT (512U*1024U)
typedef struct packet { struct packet *next; uint8_t *data; size_t length,sent; } packet;
typedef struct notice { struct notice *next; int code; int64_t elapsed; } notice;
typedef struct {
    char *id,*controller,*bundle,*expected_endpoint;
    char device[65];
    bool discover;
    hb_persist_operation operation;
    bool create,takeover,hello,synced,ended,failed,stopping;
    int exit_code;
    uint64_t limit,offset,ack,remote_ack,time;
    hb_persist_decoder *decoder;
    hb_ssh *ssh;
    packet *head,*tail;size_t queued;
    notice *notices,*last_notice;size_t notice_count;
} persistent;
static uint32_t read32(const uint8_t *p){return (uint32_t)p[0]<<24|(uint32_t)p[1]<<16|(uint32_t)p[2]<<8|p[3];}
static void write32(uint8_t *p,uint32_t n){p[0]=n>>24;p[1]=n>>16;p[2]=n>>8;p[3]=n;}
static const char *string(cJSON *j,const char *key){cJSON *v=cJSON_GetObjectItemCaseSensitive(j,key);return cJSON_IsString(v)?v->valuestring:"";}
static bool integer(cJSON *j,const char *key,uint64_t max,uint64_t *out)
{
    cJSON *v=cJSON_GetObjectItemCaseSensitive(j,key);
    if(!cJSON_IsNumber(v)||v->valuedouble<0||v->valuedouble>(double)max||v->valuedouble!=(double)(uint64_t)v->valuedouble)return false;
    *out=(uint64_t)v->valuedouble;return true;
}
static int failure(persistent *p,const char *detail)
{
    if(!p->failed){hb__ssh_set_err(p->ssh,"%s",detail);hb__ssh_emit_error(p->ssh,HB_SSH_ERR_PERSISTENT,HB_TR("持久会话不可用；可选择以标准 SSH 新建连接"));}
    p->failed=true;return -1;
}
static bool enqueue(persistent *p,char type,uint64_t offset,const void *bytes,size_t length)
{
    if(length+HB_PERSIST_HEADER>TX_LIMIT-p->queued)return false;
    packet *q=calloc(1,sizeof *q);if(!q)return false;
    if(hb_persist_encode(type,offset,0,bytes,length,&q->data,&q->length)!=HB_OK){free(q);return false;}
    if(p->tail)p->tail->next=q;else p->head=q;p->tail=q;p->queued+=q->length;return true;
}
static int transmit(persistent *p)
{
    while(p->head){
        packet *q=p->head;
        ssize_t n=hb__ssh_stream_write(p->ssh,(const char *)q->data+q->sent,q->length-q->sent);
        if(n<0)return errno==EAGAIN||errno==EINTR?0:-1;
        if(!n)return -1;q->sent+=(size_t)n;
        if(q->sent<q->length)continue;
        p->head=q->next;if(!p->head)p->tail=NULL;p->queued-=q->length;free(q->data);free(q);
    }
    return 0;
}
static int receive(const hb_persist_frame *f,void *ud)
{
    persistent *p=ud;hb_session *s=p->ssh->s;
    if(p->operation!=HB_PERSIST_ATTACH){
        cJSON *j=cJSON_ParseWithLength((const char *)f->payload,f->length);
        bool ok=j&&((p->operation==HB_PERSIST_STOP&&f->type=='X'&&!strcmp(string(j,"reason"),"stopped"))||
            (p->operation==HB_PERSIST_UNINSTALL&&f->type=='U'&&cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(j,"ok"))));
        uint64_t exit=0;
        if(ok&&p->operation==HB_PERSIST_STOP)ok=integer(j,"exit_code",255,&exit);
        cJSON_Delete(j);if(!ok)return failure(p,"ADMIN_OPERATION_FAILED");
        p->synced=true;p->ended=true;p->exit_code=(int)exit;
        hb__session_emit(s,HB_SESS_EV_PERSISTENT,0,p->operation==HB_PERSIST_STOP?3:4,p->id,NULL);return 0;
    }
    if(f->type=='E'){
        cJSON *j=cJSON_ParseWithLength((const char *)f->payload,f->length);
        const char *code=j?string(j,"error"):"INVALID_ERROR";
        failure(p,code);cJSON_Delete(j);return -1;
    }
    if(f->type=='H'){
        cJSON *j=cJSON_ParseWithLength((const char *)f->payload,f->length);uint64_t rows=0,cols=0,version=0,ack=0;
        bool valid=!p->hello&&j&&!strcmp(string(j,"id"),p->id)&&integer(j,"version",1,&version)&&version==1&&
            integer(j,"rows",1000,&rows)&&rows&&integer(j,"cols",1000,&cols)&&cols&&integer(j,"ack_offset",UINT64_C(1)<<53,&ack);
        cJSON_Delete(j);if(!valid)return failure(p,"INVALID_HELLO");
        p->hello=true;p->remote_ack=ack;
        if(p->synced)hb__session_record_resize(s,(int)rows,(int)cols);
        hb_vt_resize(hb_session_vt(s),(int)rows,(int)cols);
        hb__session_emit(s,HB_SESS_EV_PERSISTENT,0,1,p->id,NULL);return 0;
    }
    if(!p->hello)return failure(p,"MISSING_HELLO");
    if(f->type=='S'){
        if(f->offset!=p->offset||p->synced)return failure(p,"INVALID_BARRIER");
        p->synced=true;hb__session_ready(s);
        hb__session_emit(s,HB_SESS_EV_CONNECTED,'T',0,NULL,NULL);
        hb__session_emit(s,HB_SESS_EV_PERSISTENT,0,2,p->id,NULL);
        while(p->notices){notice *n=p->notices;p->notices=n->next;hb__session_persistent_completion(s,n->code,n->elapsed,true);free(n);}
        p->last_notice=NULL;p->notice_count=0;return 0;
    }
    if(f->type=='X'){
        cJSON *j=cJSON_ParseWithLength((const char *)f->payload,f->length);
        if(j&&(!strcmp(string(j,"reason"),"taken_over")||!strcmp(string(j,"reason"),"stopped"))){
            uint64_t exit=0;
            bool stopped=!strcmp(string(j,"reason"),"stopped")&&p->stopping&&integer(j,"exit_code",255,&exit);cJSON_Delete(j);
            if(!stopped)return failure(p,"SESSION_TAKEN_OVER");p->ended=true;p->exit_code=(int)exit;
            hb__session_emit(s,HB_SESS_EV_PERSISTENT,0,3,p->id,NULL);return 0;
        }
        uint64_t code;bool valid=j&&integer(j,"exit_code",255,&code)&&!strcmp(string(j,"reason"),"exited");cJSON_Delete(j);
        if(!valid)return failure(p,"INVALID_EXIT");p->ended=true;p->exit_code=(int)code;
    }
    if(!strchr("OZRNX",f->type)||f->offset!=p->offset+HB_PERSIST_HEADER+f->length||f->time_ms<p->time)return failure(p,"INVALID_RECORD_ORDER");
    p->offset=f->offset;p->time=f->time_ms;
    if(f->type=='O'||f->type=='Z'){
        uint8_t *bytes=NULL;size_t length=0;
        if(hb_persist_output(f,&bytes,&length)!=HB_OK)return failure(p,"INVALID_OUTPUT");
        hb__session_output(s,(const char *)bytes,length,!p->synced);free(bytes);
    }else if(f->type=='R'){
        if(f->length!=8)return failure(p,"INVALID_RESIZE");uint32_t rows=read32(f->payload),cols=read32(f->payload+4);
        if(!rows||rows>1000||!cols||cols>1000)return failure(p,"INVALID_RESIZE");
        hb_vt_resize(hb_session_vt(s),(int)rows,(int)cols);
        hb__session_emit(s,HB_SESS_EV_OUTPUT,0,0,NULL,NULL);
    }else if(f->type=='N'){
        cJSON *j=cJSON_ParseWithLength((const char *)f->payload,f->length);uint64_t code=0,elapsed=0,source=0;
        bool valid=j&&!strcmp(string(j,"kind"),"command_exit")&&integer(j,"exit_code",255,&code)&&integer(j,"elapsed_ms",UINT64_C(1)<<53,&elapsed)&&integer(j,"output_offset",f->offset,&source)&&source>0;
        cJSON_Delete(j);if(!valid)return failure(p,"INVALID_NOTICE");
        // Host metadata covers commands begun before reattachment too.
        // Offline delivery waits for catch-up and excludes acknowledged OSC output.
        if(p->synced)hb__session_persistent_completion(s,(int)code,(int64_t)elapsed,false);
        else if(source>p->remote_ack){
            if(p->notice_count>=4096)return failure(p,"TOO_MANY_OFFLINE_NOTICES");
            notice *n=calloc(1,sizeof *n);if(!n)return failure(p,"OUT_OF_MEMORY");
            n->code=(int)code;n->elapsed=(int64_t)elapsed;
            if(p->last_notice)p->last_notice->next=n;else p->notices=n;p->last_notice=n;p->notice_count++;
        }
    }
    return 0;
}
void *hb__persist_new(const hb_persist_opts *o)
{
    if(!o||o->operation<HB_PERSIST_ATTACH||o->operation>HB_PERSIST_UNINSTALL||!hb_persist_valid_id(o->id)||!hb_persist_valid_id(o->controller)||o->cache_limit>16ULL*1024*1024*1024)return NULL;
    if(o->expected_endpoint){
        if(strlen(o->expected_endpoint)!=64||strspn(o->expected_endpoint,"0123456789abcdef")!=64)return NULL;
    }
    persistent *p=calloc(1,sizeof *p);if(!p)return NULL;
    p->id=strdup(o->id);p->controller=strdup(o->controller);p->bundle=o->bundle_directory?strdup(o->bundle_directory):NULL;
    p->operation=o->operation;
    p->discover=o->discover;
    if(o->device&&hb_persist_valid_id(o->device))strcpy(p->device,o->device);
    p->expected_endpoint=o->expected_endpoint?strdup(o->expected_endpoint):NULL;
    p->create=o->create;p->takeover=o->takeover;p->limit=o->cache_limit?o->cache_limit:CACHE_DEFAULT;p->exit_code=-1;
    p->decoder=hb_persist_decoder_new(receive,p);
    if(!p->id||!p->controller||(o->bundle_directory&&!p->bundle)||(o->expected_endpoint&&!p->expected_endpoint)||!p->decoder){hb__persist_free(p);return NULL;}
    return p;
}
void hb__persist_free(void *context)
{
    persistent *p=context;if(!p)return;
    while(p->head){packet *q=p->head;p->head=q->next;free(q->data);free(q);}
    while(p->notices){notice *n=p->notices;p->notices=n->next;free(n);}
    hb_persist_decoder_free(p->decoder);free(p->id);free(p->controller);free(p->bundle);free(p->expected_endpoint);free(p);
}
int hb__persist_verify_endpoint(hb_ssh *h,const char *endpoint)
{
    persistent *p=h->persistent;if(!p)return 0;
    p->ssh=h;
    return p->expected_endpoint&&strcmp(p->expected_endpoint,endpoint)?failure(p,"RESTORE_ENDPOINT_CHANGED"):0;
}
ssize_t hb__persist_write(void *context,const char *bytes,size_t length)
{
    hb_ssh *h=context;persistent *p=h->persistent;
    if(!p->synced||p->ended||p->failed){errno=EAGAIN;return -1;}
    if(length>HB_PERSIST_MAX_OUTPUT)length=HB_PERSIST_MAX_OUTPUT;
    if(!enqueue(p,'I',0,bytes,length)){errno=EAGAIN;return -1;}return (ssize_t)length;
}
int hb__persist_resize(void *context,int rows,int cols)
{
    hb_ssh *h=context;h->rsz_rows=rows;h->rsz_cols=cols;return 0;
}
void hb__persist_stop(void *context)
{
    hb_ssh *h=context;persistent *p=h->persistent;
    if(p->synced&&!p->failed){p->stopping=true;enqueue(p,'K',0,NULL,0);}
}

/* The queue owns immutable packet buffers across libssh2 EAGAIN retries. No
 * second producer may complete/rebuild a pending channel_write packet. */
int hb__persist_run(void *context,hb_session *session)
{
    hb_ssh *h=context;persistent *p=h->persistent;p->ssh=h;
    if(p->operation==HB_PERSIST_ATTACH){
    cJSON *hello=cJSON_CreateObject();
    cJSON_AddStringToObject(hello,"id",p->id);cJSON_AddStringToObject(hello,"controller",p->controller);
    if(p->device[0])cJSON_AddStringToObject(hello,"device",p->device);
    cJSON_AddNumberToObject(hello,"rows",h->rows);cJSON_AddNumberToObject(hello,"cols",h->cols);
    cJSON_AddNumberToObject(hello,"cache_limit",p->limit);cJSON_AddBoolToObject(hello,"takeover",p->takeover);
    char *json=cJSON_PrintUnformatted(hello);cJSON_Delete(hello);
    if(!json)return failure(p,"OUT_OF_MEMORY");
    bool queued=enqueue(p,'H',0,json,strlen(json));free(json);if(!queued)return failure(p,"OUT_OF_MEMORY");
    }else if(p->operation==HB_PERSIST_STOP&&!enqueue(p,'K',0,NULL,0))return failure(p,"OUT_OF_MEMORY");
    int64_t last_progress=hb_now_ms();
    while(!hb__session_cancelled(session)&&!p->failed&&!(p->ended&&p->synced)){
        if(p->synced&&!hb__session_process(session))break;
        if(p->synced&&h->rsz_rows>0){
            uint8_t size[8];write32(size,(uint32_t)h->rsz_rows);write32(size+4,(uint32_t)h->rsz_cols);
            if(enqueue(p,'R',0,size,8))h->rsz_rows=h->rsz_cols=0;
        }
        if(p->synced&&p->offset>p->ack&&enqueue(p,'A',p->offset,NULL,0))p->ack=p->offset;
        if(transmit(p)<0)break;
        bool received=false,eof=false;
        for(int i=0;i<16;i++){
            char buffer[65536];ssize_t n=hb__ssh_stream_read(h,buffer,sizeof buffer);
            if(n>0){received=true;last_progress=hb_now_ms();if(hb_persist_decoder_feed(p->decoder,(uint8_t *)buffer,(size_t)n)!=HB_OK){if(!p->failed)failure(p,"INVALID_FRAMING");break;}}
            else if(n==0){eof=true;break;}
            else if(errno==EAGAIN||errno==EINTR)break;
            else {eof=true;break;}
        }
        if(p->failed||eof||(p->ended&&p->synced))break;
        int tick=hb__ssh_stream_tick(h);if(h->disconnected)break;
        if(!p->synced&&hb_now_ms()-last_progress>30000){failure(p,"REPLAY_TIMEOUT");break;}
        if(received)continue;
        struct pollfd fds[2]={{.fd=hb__session_cmd_fd(session),.events=POLLIN},
            {.fd=hb__ssh_target(h)->sock,.events=(short)(POLLIN|((p->head&&(libssh2_session_block_directions(hb__ssh_target(h)->sess)&LIBSSH2_SESSION_BLOCK_OUTBOUND))?POLLOUT:0))}};
        int timeout=tick<0||tick>100?100:tick;
        if(poll(fds,2,timeout)<0&&errno!=EINTR)break;
    }
    if(p->failed)return -1;
    if(p->ended&&p->synced){
        if(p->offset>p->ack)enqueue(p,'A',p->offset,NULL,0);
        // A bounded final flush; failure means metadata may be redelivered,
        // never that acknowledged output is silently discarded.
        int64_t deadline=hb_now_ms()+500;
        while(p->head&&hb_now_ms()<deadline&&!hb__session_cancelled(session)){
            if(transmit(p)<0)break;
            if(p->head){struct pollfd fd={.fd=hb__ssh_target(h)->sock,.events=POLLOUT};poll(&fd,1,20);}
        }
        return p->exit_code;
    }
    if(!hb__session_cancelled(session)){
        hb__ssh_set_err(h,"persistent SSH bridge disconnected; hosted PTY is retained");
        hb__ssh_emit_error(h,HB_SSH_ERR_DISCONNECTED,HB_TR("连接已断开"));
    }
    return -1;
}

/* Artifact installation is deliberately separate from attachment. */
int hb__persist_install(hb_ssh *h,const char *bundle);
static int choose_session(persistent *p)
{
    hb_ssh *h=p->ssh;
    char *list=calloc(1,65536);
    if(!list)return failure(p,"OUT_OF_MEMORY");
    int rc=hb__ssh_probe(h,hb__ssh_target(h),
        "\"$HOME/.harbor/bin/harbor-session\" list && printf HBEND",
        list,65536,hb_now_ms()+8000);
    size_t n=strlen(list);
    if(rc||n<5||strcmp(list+n-5,"HBEND")){
        free(list);return failure(p,"SESSION_LIST_UNAVAILABLE");
    }
    list[n-5]=0;
    if(!*list){free(list);return 0;}
    hb__session_reply_reset(h->s,HB__REPLY_PROMPT);
    hb__session_emit(h->s,HB_SESS_EV_PERSISTENT,0,5,list,NULL);
    free(list);
    char *reply=NULL;
    if(hb__session_reply_wait(h->s,NULL,&reply)<=0||!reply)return failure(p,"SESSION_SELECTION_CANCELLED");
    if(!strcmp(reply,"new")){hb_secret_free(reply);return 0;}
    char *id=!strncmp(reply,"take:",5)&&hb_persist_valid_id(reply+5)?strdup(reply+5):NULL;
    hb_secret_free(reply);
    if(!id)return failure(p,"INVALID_SELECTION");
    free(p->id);p->id=id;p->create=false;p->takeover=true;
    return 0;
}
int hb__persist_prepare(hb_ssh *h)
{
    persistent *p=h->persistent;p->ssh=h;
    if(h->noninteractive&&(p->operation!=HB_PERSIST_ATTACH||p->create||p->takeover))return failure(p,"RESTORE_REQUIRES_EXPLICIT_ACTION");
    if(hb__persist_install(h,!h->noninteractive&&p->operation==HB_PERSIST_ATTACH?p->bundle:NULL))return failure(p,"HOST_COMPONENT_UNAVAILABLE_OR_UNVERIFIED");
    char command[512];
    if(p->discover&&p->operation==HB_PERSIST_ATTACH&&p->create&&!h->noninteractive&&choose_session(p))return -1;
    int n;
    if(p->operation==HB_PERSIST_UNINSTALL)n=snprintf(command,sizeof command,"exec \"$HOME/.harbor/bin/harbor-session\" uninstall --stop-all --framed");
    else n=snprintf(command,sizeof command,
        "exec \"$HOME/.harbor/bin/harbor-session\" attach %s %s --rows %d --cols %d --cache-limit %llu",
        p->id,p->operation==HB_PERSIST_ATTACH&&p->create?"--create":"",h->rows,h->cols,(unsigned long long)p->limit);
    if(n<0||n>=(int)sizeof command)return failure(p,"INVALID_COMMAND");
    free(h->command);h->command=strdup(command);return h->command?0:failure(p,"OUT_OF_MEMORY");
}
