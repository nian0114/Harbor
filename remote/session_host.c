/* Harbor persistent PTY host. Protocol: docs/api/persistent-sessions.md.
 * No network listener, external connection, root operation or input recording. */
#include "harbor/persistent.h"
#include "harbor/pty.h"
#include "cJSON.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>

#define CLIENTS 8
#define QUEUE_LIMIT (256U*1024U)
#define CACHE_DEFAULT (512ULL*1024ULL*1024ULL)
#define CACHE_MAX (16ULL*1024ULL*1024ULL*1024ULL)
typedef struct { uint8_t *data; size_t length,capacity; } queue;
typedef struct server server;
typedef struct {
    server *owner; int fd; hb_persist_decoder *decoder;
    queue output; uint64_t cursor; bool attached,synced,closing,stop_requested; int64_t accepted;
} client;
struct server {
    char id[65],controller[65],root[PATH_MAX],socket_path[PATH_MAX],cache_path[PATH_MAX];
    char device[65];
    int listener,cache,lock,active,rows,cols,initial_rows,initial_cols,exit_code;
    uint64_t cache_size,cache_limit,start,last_ack;
    bool finished,reaped,pty_eof,stopping,exit_logged;
    unsigned osc_state; char osc[1024]; size_t osc_length;
    uint64_t command_start,output_offset; bool command_running;
    char *pending_notice;
    hb_pty *pty;
    client clients[CLIENTS];
    queue pending;
};
static volatile sig_atomic_t interrupted;
static void interrupt(int signal) { (void)signal; interrupted=1; }
static uint64_t now_ms(void) { struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (uint64_t)t.tv_sec*1000+t.tv_nsec/1000000; }
static uint32_t read32(const uint8_t *p){return (uint32_t)p[0]<<24|(uint32_t)p[1]<<16|(uint32_t)p[2]<<8|p[3];}
static void write32(uint8_t *p,uint32_t n){p[0]=n>>24;p[1]=n>>16;p[2]=n>>8;p[3]=n;}
static void nonblock(int fd){fcntl(fd,F_SETFL,fcntl(fd,F_GETFL)|O_NONBLOCK);fcntl(fd,F_SETFD,FD_CLOEXEC);}
static bool push(queue *q,const void *bytes,size_t length)
{
    if(length>QUEUE_LIMIT-q->length)return false;
    if(q->length+length>q->capacity){
        size_t size=q->length+length;uint8_t *next=realloc(q->data,size);
        if(!next)return false;q->data=next;q->capacity=size;
    }
    memcpy(q->data+q->length,bytes,length);q->length+=length;return true;
}
static int flush(queue *q,int fd)
{
    if(!q->length)return 0;
    ssize_t n=write(fd,q->data,q->length);
    if(n<0)return errno==EAGAIN||errno==EWOULDBLOCK||errno==EINTR?0:-1;
    if(!n)return -1;
    q->length-=(size_t)n;memmove(q->data,q->data+n,q->length);return 0;
}
static bool private_directory(const char *path)
{
    struct stat st;
    if(mkdir(path,0700)<0&&errno!=EEXIST)return false;
    return lstat(path,&st)==0&&S_ISDIR(st.st_mode)&&st.st_uid==geteuid()&&(st.st_mode&077)==0;
}
static bool runtime_root(char path[PATH_MAX])
{
    const char *override=getenv("HARBOR_PERSIST_DIR"),*home=getenv("HOME");
    if(override){if(strlen(override)>=PATH_MAX)return false;strcpy(path,override);return private_directory(path);}
    if(!home||snprintf(path,PATH_MAX,"%s/.harbor",home)>=PATH_MAX||!private_directory(path))return false;
    size_t n=strlen(path);if(n+10>=PATH_MAX)return false;strcpy(path+n,"/sessions");return private_directory(path);
}
static int address(const char *path,struct sockaddr_un *addr,socklen_t *length)
{
    memset(addr,0,sizeof *addr);addr->sun_family=AF_UNIX;
    size_t n=strlen(path);if(n>=sizeof addr->sun_path){errno=ENAMETOOLONG;return -1;}
    memcpy(addr->sun_path,path,n+1);*length=(socklen_t)(offsetof(struct sockaddr_un,sun_path)+n+1);return 0;
}
static int connect_path(const char *path)
{
    struct sockaddr_un addr;socklen_t length;
    if(address(path,&addr,&length)<0)return -1;
    int fd=socket(AF_UNIX,SOCK_STREAM,0);if(fd<0)return -1;
    if(connect(fd,(struct sockaddr *)&addr,length)<0){int error=errno;close(fd);errno=error;return -1;}
    nonblock(fd);return fd;
}
static bool same_user(int fd)
{
#ifdef __APPLE__
    uid_t uid;gid_t gid;return getpeereid(fd,&uid,&gid)==0&&uid==geteuid();
#else
    struct ucred cred;socklen_t length=sizeof cred;
    return getsockopt(fd,SOL_SOCKET,SO_PEERCRED,&cred,&length)==0&&cred.uid==geteuid();
#endif
}
static const char *text(cJSON *json,const char *key){cJSON *value=cJSON_GetObjectItemCaseSensitive(json,key);return cJSON_IsString(value)?value->valuestring:"";}
static uint64_t number(cJSON *json,const char *key,uint64_t fallback){cJSON *v=cJSON_GetObjectItemCaseSensitive(json,key);return cJSON_IsNumber(v)&&v->valuedouble>=0&&v->valuedouble<=9007199254740991.0&&v->valuedouble==(double)(uint64_t)v->valuedouble?(uint64_t)v->valuedouble:fallback;}
static bool grid(int rows,int cols){return rows>0&&rows<=1000&&cols>0&&cols<=1000;}
static bool send_frame(client *c,char type,uint64_t offset,const void *payload,size_t length)
{
    uint8_t *wire=NULL;size_t size=0;
    if(hb_persist_encode(type,offset,now_ms()-c->owner->start,payload,length,&wire,&size)!=HB_OK)return false;
    bool ok=push(&c->output,wire,size);free(wire);return ok;
}
static bool json_frame(client *c,char type,cJSON *json)
{
    char *bytes=cJSON_PrintUnformatted(json);cJSON_Delete(json);if(!bytes)return false;
    bool ok=send_frame(c,type,c->owner->cache_size,bytes,strlen(bytes));free(bytes);return ok;
}
static void error_frame(client *c,const char *code)
{
    cJSON *json=cJSON_CreateObject();cJSON_AddStringToObject(json,"error",code);
    json_frame(c,'E',json);c->closing=true;
}
static cJSON *status(server *s)
{
    cJSON *json=cJSON_CreateObject();
    cJSON_AddNumberToObject(json,"version",HB_PERSIST_VERSION);cJSON_AddStringToObject(json,"id",s->id);
    cJSON_AddNumberToObject(json,"pid",s->pty?hb_pty_pid(s->pty):0);
    cJSON_AddNumberToObject(json,"rows",s->initial_rows);cJSON_AddNumberToObject(json,"cols",s->initial_cols);
    cJSON_AddNumberToObject(json,"current_rows",s->rows);cJSON_AddNumberToObject(json,"current_cols",s->cols);
    cJSON_AddNumberToObject(json,"cache_bytes",s->cache_size);cJSON_AddNumberToObject(json,"cache_limit",s->cache_limit);
    cJSON_AddBoolToObject(json,"ended",s->finished);cJSON_AddNumberToObject(json,"exit_code",s->finished?s->exit_code:-1);
    cJSON_AddNumberToObject(json,"ack_offset",s->last_ack);
    cJSON_AddBoolToObject(json,"paused",s->cache_limit-s->cache_size<=HB_PERSIST_HEADER);
    if(s->device[0])cJSON_AddStringToObject(json,"device",s->device);
    cJSON_AddBoolToObject(json,"attached",s->active>=0);return json;
}
static void drop_client(client *c)
{
    server *s=c->owner;
    if(s->active >= 0 && &s->clients[s->active] == c)s->active=-1;
    if(c->fd>=0)close(c->fd);
    hb_persist_decoder_free(c->decoder);free(c->output.data);
    *c=(client){.owner=s,.fd=-1};
}
static bool append_record(server *s,char type,const void *payload,size_t length)
{
    uint8_t *wire=NULL;size_t size=HB_PERSIST_HEADER+length;
    if(s->cache_size>s->cache_limit||size>s->cache_limit-s->cache_size)return false;
    if(hb_persist_encode(type,s->cache_size+size,now_ms()-s->start,payload,length,&wire,&size)!=HB_OK)return false;
    off_t initial=(off_t)s->cache_size;size_t done=0;
    while(done<size){
        ssize_t n=pwrite(s->cache,wire+done,size-done,initial+(off_t)done);
        if(n<0&&errno==EINTR)continue;
        if(n<=0){ftruncate(s->cache,initial);free(wire);return false;}
        done+=(size_t)n;
    }
    s->cache_size+=size;free(wire);return true;
}
/* Only recognized shell completion markers become metadata. Arbitrary output
 * and passwords are never inferred as commands. Bounded OSC accumulation works
 * across reads; overflow and malformed markers are discarded. */
static bool finish_osc(server *s)
{
    s->osc[s->osc_length]=0;
    if(!strcmp(s->osc,"133;C")){
        s->command_running=true;s->command_start=now_ms();return true;
    }
    if(strncmp(s->osc,"133;D;",6)||!s->command_running)return true;
    char *end;errno=0;long code=strtol(s->osc+6,&end,10);
    if(errno||*end||end==s->osc+6||code<0||code>255)return true;
    cJSON *notice=cJSON_CreateObject();
    cJSON_AddStringToObject(notice,"kind","command_exit");
    cJSON_AddNumberToObject(notice,"output_offset",s->output_offset);
    cJSON_AddNumberToObject(notice,"exit_code",code);
    cJSON_AddNumberToObject(notice,"elapsed_ms",now_ms()-s->command_start);
    s->command_running=false;
    char *payload=cJSON_PrintUnformatted(notice);cJSON_Delete(notice);
    if(!payload)return false;
    if(!append_record(s,'N',payload,strlen(payload))){s->pending_notice=payload;return false;}
    free(payload);return true;
}
static bool scan_notices(server *s,const uint8_t *bytes,size_t length,size_t *cursor)
{
    if(s->pending_notice){
        if(!append_record(s,'N',s->pending_notice,strlen(s->pending_notice)))return false;
        free(s->pending_notice);s->pending_notice=NULL;
    }
    while(*cursor<length){
        unsigned char byte=bytes[(*cursor)++];
        switch(s->osc_state){
        case 0: if(byte==27)s->osc_state=1;break;
        case 1: s->osc_state=byte==']'?2:byte==27?1:0;s->osc_length=0;break;
        case 2:
            if(byte==7){s->osc_state=0;if(!finish_osc(s))return false;}
            else if(byte==27)s->osc_state=3;
            else if(byte==0||s->osc_length>=sizeof s->osc-1)s->osc_state=4;
            else s->osc[s->osc_length++]=(char)byte;
            break;
        case 3:
            if(byte=='\\'){s->osc_state=0;if(!finish_osc(s))return false;}
            else s->osc_state=4;
            break;
        case 4: if(byte==7)s->osc_state=0;else if(byte==27)s->osc_state=5;break;
        case 5: s->osc_state=byte=='\\'?0:4;break;
        }
    }
    return true;
}
static int request(const hb_persist_frame *frame,void *ud)
{
    client *c=ud;server *s=c->owner;
    if(frame->type=='Q'&&!frame->length&&!c->attached){json_frame(c,'H',status(s));c->closing=true;return 0;}
    if(frame->type=='K'&&!frame->length){
        s->stopping=true;if(s->pty)hb_pty_hangup(s->pty);
        c->stop_requested=true;return 0;
    }
    if(frame->type=='H'&&!c->attached){
        if(s->stopping){error_frame(c,"SESSION_STOPPING");return 0;}
        cJSON *json=cJSON_ParseWithLength((const char *)frame->payload,frame->length);
        if(!json){error_frame(c,"INVALID_HELLO");return 0;}
        const char *controller=text(json,"controller");
        uint64_t row_value=number(json,"rows",0),col_value=number(json,"cols",0);
        int rows=row_value<=1000?(int)row_value:0,cols=col_value<=1000?(int)col_value:0;
        uint64_t limit=number(json,"cache_limit",s->cache_limit);
        bool takeover=cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(json,"takeover"));
        if(!hb_persist_valid_id(controller)||strcmp(text(json,"id"),s->id)||!grid(rows,cols)||limit> CACHE_MAX){cJSON_Delete(json);error_frame(c,"INVALID_HELLO");return 0;}
        if(s->controller[0]&&strcmp(controller,s->controller)&&!takeover){
            cJSON_Delete(json);error_frame(c,s->active>=0?"SESSION_IN_USE":"SESSION_OWNED");return 0;
        }
        if(s->active>=0){
            client *old=&s->clients[s->active];
            cJSON *ended=cJSON_CreateObject();cJSON_AddStringToObject(ended,"reason","taken_over");
            json_frame(old,'X',ended);flush(&old->output,old->fd);drop_client(old);
        }
        if(limit>s->cache_limit)s->cache_limit=limit;
        if(!s->finished&&s->cache_limit-s->cache_size<HB_PERSIST_HEADER+8){cJSON_Delete(json);error_frame(c,"CACHE_FULL");return 0;}
        const char *device=text(json,"device");
        strcpy(s->device,hb_persist_valid_id(device)?device:"");
        strcpy(s->controller,controller);s->active=(int)(c-s->clients);c->attached=true;c->cursor=0;c->synced=false;
        json_frame(c,'H',status(s));
        uint8_t dimensions[8];write32(dimensions,(uint32_t)rows);write32(dimensions+4,(uint32_t)cols);
        if(!s->finished){
            if(!append_record(s,'R',dimensions,sizeof dimensions)){cJSON_Delete(json);error_frame(c,"CACHE_UNAVAILABLE");return 0;}
            s->rows=rows;s->cols=cols;hb_pty_resize(s->pty,rows,cols);
        }
        cJSON_Delete(json);return 0;
    }
    if(!c->attached||s->active!=(int)(c-s->clients)){error_frame(c,"NOT_ATTACHED");return 0;}
    if(frame->type=='A'&&!frame->length){if(frame->offset<=s->cache_size&&frame->offset>s->last_ack)s->last_ack=frame->offset;return 0;}
    if(!c->synced){error_frame(c,"REPLAY_IN_PROGRESS");return 0;}
    if(frame->type=='R'&&frame->length==8){
        int rows=(int)read32(frame->payload),cols=(int)read32(frame->payload+4);
        if(!grid(rows,cols)){error_frame(c,"INVALID_GRID");return 0;}
        if(!append_record(s,'R',frame->payload,8)){error_frame(c,"CACHE_UNAVAILABLE");return 0;}
        s->rows=rows;s->cols=cols;if(s->pty)hb_pty_resize(s->pty,rows,cols);return 0;
    }
    if(frame->type=='I'&&frame->length<=HB_PERSIST_MAX_OUTPUT&&!s->finished){
        // Input never enters the output cache. A bounded write queue handles
        // short writes without blocking the daemon's control socket.
        if(!push(&s->pending,frame->payload,frame->length))error_frame(c,"INPUT_BACKPRESSURE");return 0;
    }
    error_frame(c,"INVALID_MESSAGE");return 0;
}
static bool output_record(server *s,const uint8_t *raw,size_t length)
{
    uint8_t compressed[HB_PERSIST_MAX_OUTPUT+1024];uLongf size=sizeof compressed-4;
    if(compress2(compressed+4,&size,raw,length,1)==Z_OK&&size+4<length){
        write32(compressed,(uint32_t)length);return append_record(s,'Z',compressed,size+4);
    }
    return append_record(s,'O',raw,length);
}
static int listen_path(const char *path)
{
    struct sockaddr_un addr;socklen_t length;if(address(path,&addr,&length)<0)return -1;
    int fd=socket(AF_UNIX,SOCK_STREAM,0);if(fd<0)return -1;
    if(bind(fd,(struct sockaddr *)&addr,length)<0||chmod(path,0600)<0||listen(fd,CLIENTS)<0){close(fd);return -1;}
    nonblock(fd);return fd;
}
static int run_server(const char *root,const char *id,int rows,int cols,uint64_t limit)
{
    server s={.listener=-1,.cache=-1,.lock=-1,.active=-1,.rows=rows,.cols=cols,
        .initial_rows=rows,.initial_cols=cols,.cache_limit=limit,.start=now_ms()};
    strcpy(s.root,root);strcpy(s.id,id);
    if(snprintf(s.socket_path,sizeof s.socket_path,"%s/%s.sock",root,id)>=(int)sizeof s.socket_path||
       snprintf(s.cache_path,sizeof s.cache_path,"%s/%s.cache",root,id)>=(int)sizeof s.cache_path)return 1;
    char lock_path[PATH_MAX];if(snprintf(lock_path,sizeof lock_path,"%s/%s.lock",root,id)>=(int)sizeof lock_path)return 1;
    s.lock=open(lock_path,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0600);
    if(s.lock<0||flock(s.lock,LOCK_EX|LOCK_NB)<0){if(s.lock>=0)close(s.lock);return 1;}
    s.cache=open(s.cache_path,O_CREAT|O_EXCL|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0600);
    if(s.cache<0){close(s.lock);return 1;}
    s.listener=listen_path(s.socket_path);
    if(s.listener<0){close(s.cache);unlink(s.cache_path);close(s.lock);return 1;}
    hb_pty_opts options={.shell=getenv("SHELL"),.cwd=getenv("HOME"),.rows=rows,.cols=cols};
    if(!options.shell||!*options.shell)options.shell="/bin/sh";
    if(hb_pty_spawn(&options,&s.pty)!=HB_OK){close(s.listener);close(s.cache);unlink(s.cache_path);unlink(s.socket_path);close(s.lock);return 1;}
    uint8_t initial[8];write32(initial,(uint32_t)rows);write32(initial+4,(uint32_t)cols);append_record(&s,'R',initial,8);
    for(int i=0;i<CLIENTS;i++)s.clients[i]=(client){.owner=&s,.fd=-1};
    uint8_t held[HB_PERSIST_MAX_OUTPUT];size_t held_length=0,scan_cursor=0;bool held_stored=false;
    uint64_t finished_at=0,stop_at=0;
    while(!interrupted){
        if(s.stopping){s.pending.length=0;held_length=scan_cursor=0;held_stored=false;free(s.pending_notice);s.pending_notice=NULL;}
        if(held_length){
            if(!held_stored){held_stored=output_record(&s,held,held_length);if(held_stored)s.output_offset=s.cache_size;}
            if(held_stored&&scan_notices(&s,held,held_length,&scan_cursor)){held_length=scan_cursor=0;held_stored=false;}
        }
        if(s.pty&&!s.reaped&&hb_pty_reap(s.pty,&s.exit_code))s.reaped=true;
        if(s.reaped&&(s.pty_eof||(s.stopping&&stop_at&&now_ms()-stop_at>2000))&&!held_length&&!s.finished){s.finished=true;finished_at=now_ms();}
        if(s.stopping&&!stop_at)stop_at=now_ms();
        if(s.stopping&&s.pty&&!s.finished&&now_ms()-stop_at>2000)kill(-hb_pty_pid(s.pty),SIGKILL);
        if(s.finished&&!s.stopping&&!s.exit_logged&&!held_length){
            cJSON *ended=cJSON_CreateObject();cJSON_AddNumberToObject(ended,"exit_code",s.exit_code);cJSON_AddStringToObject(ended,"reason","exited");
            char *payload=cJSON_PrintUnformatted(ended);cJSON_Delete(ended);
            if(payload){s.exit_logged=append_record(&s,'X',payload,strlen(payload));free(payload);}
        }
        struct pollfd fds[CLIENTS+2];fds[0]=(struct pollfd){.fd=s.listener,.events=POLLIN};
        bool readable=s.pty&&!s.pty_eof&&!held_length&&(s.stopping||s.cache_limit-s.cache_size>HB_PERSIST_HEADER)&&!s.exit_logged;
        fds[1]=(struct pollfd){.fd=readable||s.pending.length?hb_pty_fd(s.pty):-1,
            .events=(short)((readable?POLLIN:0)|(s.pending.length?POLLOUT:0))};
        for(int i=0;i<CLIENTS;i++){
            client *c=&s.clients[i];
            if(c->fd>=0&&c->attached&&!c->closing&&!c->stop_requested&&c->output.length<65536){
                if(c->cursor<s.cache_size){
                    uint8_t bytes[65536];size_t n=s.cache_size-c->cursor;if(n>sizeof bytes)n=sizeof bytes;
                    ssize_t got=pread(s.cache,bytes,n,(off_t)c->cursor);
                    if(got>0&&push(&c->output,bytes,(size_t)got))c->cursor+=(size_t)got;
                    else error_frame(c,"CACHE_READ_FAILED");
                }else if(!c->synced){json_frame(c,'S',status(&s));c->synced=true;}
            }
            fds[i+2]=(struct pollfd){.fd=c->fd,.events=(short)(POLLIN|(c->output.length?POLLOUT:0))};
        }
        int ready=poll(fds,CLIENTS+2,200);if(ready<0&&errno!=EINTR)break;
        if(fds[0].revents&POLLIN){
            int fd;while((fd=accept(s.listener,NULL,NULL))>=0){
                nonblock(fd);int i;for(i=0;i<CLIENTS&&s.clients[i].fd>=0;i++);
                if(i==CLIENTS||!same_user(fd)){close(fd);continue;}
                client *c=&s.clients[i];c->fd=fd;c->accepted=now_ms();c->decoder=hb_persist_decoder_new(request,c);
                if(!c->decoder)drop_client(c);
            }
        }
        if(s.pty&&s.pending.length&&(fds[1].revents&POLLOUT))flush(&s.pending,hb_pty_fd(s.pty));
        if(readable&&(fds[1].revents&(POLLIN|POLLHUP))){
            size_t capacity=s.stopping?sizeof held:s.cache_limit-s.cache_size-HB_PERSIST_HEADER;if(capacity>sizeof held)capacity=sizeof held;
            ssize_t n=read(hb_pty_fd(s.pty),held,capacity);
            if(n>0&&!s.stopping){held_length=(size_t)n;scan_cursor=0;held_stored=false;}
            else if(n==0||(n<0&&errno==EIO))s.pty_eof=true;
        }
        for(int i=0;i<CLIENTS;i++){
            client *c=&s.clients[i];if(c->fd<0)continue;
            if(fds[i+2].revents&POLLIN){
                uint8_t bytes[65536];ssize_t n=read(c->fd,bytes,sizeof bytes);
                if(n==0||(n<0&&errno!=EAGAIN&&errno!=EWOULDBLOCK&&errno!=EINTR)||
                   (n>0&&hb_persist_decoder_feed(c->decoder,bytes,(size_t)n)!=HB_OK)){drop_client(c);continue;}
            }
            if((fds[i+2].revents&POLLOUT)&&flush(&c->output,c->fd)<0){drop_client(c);continue;}
            if((c->closing||(!c->attached&&!c->stop_requested&&now_ms()-(uint64_t)c->accepted>5000))&&!c->output.length)drop_client(c);
            else if(fds[i+2].revents&(POLLERR|POLLHUP|POLLNVAL))drop_client(c);
        }
        if(s.finished&&s.stopping){
            bool queued=false;for(int i=0;i<CLIENTS;i++)if(s.clients[i].output.length)queued=true;
            if(!queued||now_ms()-stop_at>3000)break;
        }
        if(s.finished&&finished_at&&now_ms()-finished_at>24ULL*60*60*1000)break;
    }
    hb_pty_free(s.pty);s.pty=NULL;free(s.pending.data);free(s.pending_notice);
    close(s.listener);close(s.cache);unlink(s.socket_path);
    if(s.stopping){
        bool cleaned=(!unlink(s.cache_path)||errno==ENOENT)&&(!unlink(lock_path)||errno==ENOENT);
        for(int i=0;i<CLIENTS;i++){
            client *c=&s.clients[i];if(c->fd<0||!c->stop_requested)continue;
            cJSON *json=cJSON_CreateObject();cJSON_AddStringToObject(json,"reason",cleaned?"stopped":"cleanup_failed");
            cJSON_AddNumberToObject(json,"exit_code",s.exit_code);json_frame(c,'X',json);
            uint64_t deadline=now_ms()+1000;
            while(c->output.length&&now_ms()<deadline){
                if(flush(&c->output,c->fd)<0)break;
                if(c->output.length){struct pollfd fd={.fd=c->fd,.events=POLLOUT};poll(&fd,1,20);}
            }
        }
    }
    for(int i=0;i<CLIENTS;i++)drop_client(&s.clients[i]);
    close(s.lock);return 0;
}
/* SSH bridge has no PTY of its own. Keep both bounded queues alive until
 * flushed, including stdin/socket half-close and a final X frame followed by EOF. */
static int bridge(int fd)
{
    queue input={0},output={0};int result=0;
    bool stdin_done=false,socket_done=false,sent_eof=false;
    nonblock(STDIN_FILENO);nonblock(STDOUT_FILENO);
    while(!interrupted){
        if(stdin_done&&!input.length&&!sent_eof){shutdown(fd,SHUT_WR);sent_eof=true;}
        if(socket_done&&!output.length)break;
        struct pollfd fds[3]={
            {.fd=stdin_done?-1:STDIN_FILENO,.events=input.length<65536?POLLIN:0},
            {.fd=socket_done?-1:fd,.events=(short)((output.length<65536?POLLIN:0)|(input.length?POLLOUT:0))},
            {.fd=STDOUT_FILENO,.events=output.length?POLLOUT:0}};
        if(poll(fds,3,-1)<0){if(errno==EINTR)continue;result=1;break;}
        if(fds[0].revents&(POLLIN|POLLHUP)){
            uint8_t bytes[65536];ssize_t n=read(0,bytes,sizeof bytes);
            if(n==0)stdin_done=true;
            else if(n>0){if(!push(&input,bytes,(size_t)n)){result=1;break;}}
            else if(errno!=EAGAIN&&errno!=EWOULDBLOCK&&errno!=EINTR){result=1;break;}
        }
        if(fds[1].revents&(POLLIN|POLLHUP)){
            uint8_t bytes[65536];ssize_t n=read(fd,bytes,sizeof bytes);
            if(n==0)socket_done=true;
            else if(n>0){if(!push(&output,bytes,(size_t)n)){result=1;break;}}
            else if(errno!=EAGAIN&&errno!=EWOULDBLOCK&&errno!=EINTR){result=1;break;}
        }
        if((fds[1].revents&POLLOUT)&&flush(&input,fd)<0){result=1;break;}
        if((fds[2].revents&POLLOUT)&&flush(&output,1)<0){result=1;break;}
        if(fds[1].revents&(POLLERR|POLLNVAL)){result=1;break;}
        if(fds[2].revents&(POLLERR|POLLHUP|POLLNVAL)){result=1;break;}
    }
    free(input.data);free(output.data);close(fd);return result;
}
typedef struct { bool done,silent; int result; } query_result;
static int query_reply(const hb_persist_frame *frame,void *ud)
{
    query_result *result=ud;
    if(frame->type!='H'&&frame->type!='X'&&frame->type!='E')return -1;
    cJSON *json=cJSON_ParseWithLength((const char *)frame->payload,frame->length);
    if(!json)return -1;
    char *plain=cJSON_PrintUnformatted(json);cJSON_Delete(json);
    if(!plain)return -1;
    if(!result->silent)puts(plain);free(plain);result->done=true;result->result=frame->type=='E'?1:0;return 0;
}
static int query(int fd,char type,bool silent)
{
    uint8_t *wire=NULL;size_t length=0,sent=0;query_result result={.silent=silent,.result=1};
    if(hb_persist_encode(type,0,0,NULL,0,&wire,&length)!=HB_OK){close(fd);return 1;}
    hb_persist_decoder *decoder=hb_persist_decoder_new(query_reply,&result);
    uint64_t deadline=now_ms()+5000;
    while(decoder&&!interrupted&&!result.done&&now_ms()<deadline){
        struct pollfd p={.fd=fd,.events=(short)(POLLIN|(sent<length?POLLOUT:0))};
        if(poll(&p,1,100)<0&&errno!=EINTR)break;
        if(p.revents&POLLOUT){ssize_t n=write(fd,wire+sent,length-sent);if(n>0)sent+=(size_t)n;else if(n<0&&errno!=EAGAIN&&errno!=EINTR)break;}
        if(p.revents&(POLLIN|POLLHUP)){
            uint8_t bytes[4096];ssize_t n=read(fd,bytes,sizeof bytes);
            if(n==0)break;
            if(n>0&&hb_persist_decoder_feed(decoder,bytes,(size_t)n)!=HB_OK)break;
            if(n<0&&errno!=EAGAIN&&errno!=EINTR)break;
        }
        if(p.revents&(POLLERR|POLLNVAL))break;
    }
    free(wire);hb_persist_decoder_free(decoder);close(fd);return result.done?result.result:1;
}
static int list_sessions(const char *root)
{
    DIR *dir=opendir(root);if(!dir)return 73;
    struct dirent *entry;int result=0;
    while((entry=readdir(dir))){
        size_t n=strlen(entry->d_name);
        if(n<6||n>69||strcmp(entry->d_name+n-5,".sock"))continue;
        char id[65];memcpy(id,entry->d_name,n-5);id[n-5]=0;
        if(!hb_persist_valid_id(id))continue;
        char path[PATH_MAX];if(snprintf(path,sizeof path,"%s/%s",root,entry->d_name)>=(int)sizeof path)continue;
        int fd=connect_path(path);if(fd>=0&&query(fd,'Q',false))result=1;
    }
    closedir(dir);return result;
}
/* Cleanup is explicit and refuses any daemon still holding the lock. It never
 * guesses that a temporarily unreachable socket means an abandoned session. */
static int cleanup(const char *root,const char *id)
{
    char path[PATH_MAX];snprintf(path,sizeof path,"%s/%s.lock",root,id);
    int fd=open(path,O_RDWR|O_CLOEXEC|O_NOFOLLOW);
    if(fd<0)return errno==ENOENT?0:73;
    struct stat st;
    if(fstat(fd,&st)||!S_ISREG(st.st_mode)||st.st_uid!=geteuid()||flock(fd,LOCK_EX|LOCK_NB)){close(fd);return 75;}
    const char *suffixes[]={"cache","sock","lock"};
    int result=0;
    for(size_t i=0;i<3;i++){
        snprintf(path,sizeof path,"%s/%s.%s",root,id,suffixes[i]);
        if(unlink(path)&&errno!=ENOENT)result=73;
    }
    close(fd);return result;
}
static int uninstall_all(const char *root)
{
    char ids[1024][65];size_t count=0;
    DIR *dir=opendir(root);if(!dir)return 73;
    struct dirent *entry;
    while((entry=readdir(dir))){
        size_t length=strlen(entry->d_name);
        if(length<6||length>69||strcmp(entry->d_name+length-5,".lock"))continue;
        if(count==1024){closedir(dir);return 75;}
        memcpy(ids[count],entry->d_name,length-5);ids[count][length-5]=0;
        if(hb_persist_valid_id(ids[count]))count++;
    }
    closedir(dir);
    for(size_t i=0;i<count;i++){
        char path[PATH_MAX];snprintf(path,sizeof path,"%s/%s.sock",root,ids[i]);
        int fd=connect_path(path);if(fd>=0&&query(fd,'K',true))return 75;
    }
    uint64_t deadline=now_ms()+8000;
    for(size_t i=0;i<count;i++){
        int rc;
        while((rc=cleanup(root,ids[i]))==75&&now_ms()<deadline)usleep(20000);
        if(rc)return rc;
    }
    // Never recursively remove a directory: unexpected files are retained and
    // reported as an incomplete uninstall. Only the known helper is removed.
    if(rmdir(root)<0&&errno!=ENOENT)return 73;
    const char *home=getenv("HOME");char path[PATH_MAX],parent[PATH_MAX];
    if(!home||snprintf(parent,sizeof parent,"%s/.harbor/bin",home)>=(int)sizeof parent)return 73;
    struct stat st;
    if(lstat(parent,&st)<0)return errno==ENOENT?0:73;
    if(!S_ISDIR(st.st_mode)||st.st_uid!=geteuid()||(st.st_mode&077))return 73;
    if(snprintf(path,sizeof path,"%s/harbor-session",parent)>=(int)sizeof path)return 73;
    if(unlink(path)<0&&errno!=ENOENT)return 73;
    (void)rmdir(parent);snprintf(path,sizeof path,"%s/.harbor",home);(void)rmdir(path);return 0;
}
static int uninstall_result(int result,bool framed)
{
    const char *json=result?"{\"ok\":false,\"error\":\"UNINSTALL_INCOMPLETE\"}":"{\"ok\":true}";
    if(!framed){puts(json);return result;}
    uint8_t *wire=NULL;size_t size=0;
    if(hb_persist_encode('U',0,0,json,strlen(json),&wire,&size)!=HB_OK)return 71;
    size_t done=0;while(done<size){ssize_t n=write(1,wire+done,size-done);if(n<0&&errno==EINTR)continue;if(n<=0){free(wire);return 74;}done+=(size_t)n;}
    free(wire);return result;
}
static bool integer(const char *arg,uint64_t min,uint64_t max,uint64_t *value)
{
    if(!arg||!*arg||*arg=='-'||*arg=='+')return false;
    char *end;errno=0;unsigned long long n=strtoull(arg,&end,10);
    if(errno||*end||n<min||n>max)return false;*value=n;return true;
}
int main(int argc,char **argv)
{
    signal(SIGPIPE,SIG_IGN);signal(SIGTERM,interrupt);signal(SIGINT,interrupt);
    if(argc==2&&!strcmp(argv[1],"--version")){puts("Harbor persistent host 0.1.0 protocol 1");return 0;}
    char root[PATH_MAX],path[PATH_MAX];if(!runtime_root(root))return 73;
    if(argc==2&&!strcmp(argv[1],"list"))return list_sessions(root);
    if((argc==3||argc==4)&&!strcmp(argv[1],"uninstall")&&!strcmp(argv[2],"--stop-all")){
        if(argc==4&&strcmp(argv[3],"--framed"))return 64;
        return uninstall_result(uninstall_all(root),argc==4);
    }
    if(argc<3||!hb_persist_valid_id(argv[2]))return 64;
    if(!strcmp(argv[1],"cleanup")&&argc==3)return cleanup(root,argv[2]);
    if(snprintf(path,sizeof path,"%s/%s.sock",root,argv[2])>=(int)sizeof path)return 73;
    if(!strcmp(argv[1],"attach")){
        bool create=false;uint64_t rows=24,cols=80,limit=CACHE_DEFAULT;
        for(int i=3;i<argc;i++){
            if(!strcmp(argv[i],"--create"))create=true;
            else if(!strcmp(argv[i],"--rows")&&i+1<argc){if(!integer(argv[++i],1,1000,&rows))return 64;}
            else if(!strcmp(argv[i],"--cols")&&i+1<argc){if(!integer(argv[++i],1,1000,&cols))return 64;}
            else if(!strcmp(argv[i],"--cache-limit")&&i+1<argc){if(!integer(argv[++i],65536,CACHE_MAX,&limit))return 64;}
            else return 64;
        }
        int fd=connect_path(path);
        if(fd<0&&create){
            pid_t child=fork();if(child<0)return 71;
            if(child==0){
                if(setsid()<0)_exit(71);
                pid_t daemon=fork();if(daemon<0)_exit(71);
                if(daemon>0)_exit(0);
                int null=open("/dev/null",O_RDWR);
                if(null<0)_exit(71);
                dup2(null,0);dup2(null,1);dup2(null,2);
                // Close inherited SSH/stdin descriptors before creating the PTY.
                long maxfd=sysconf(_SC_OPEN_MAX);if(maxfd<0||maxfd>1048576)maxfd=65536;
                for(int i=3;i<maxfd;i++)close(i);
                signal(SIGHUP,SIG_IGN);
                _exit(run_server(root,argv[2],(int)rows,(int)cols,limit));
            }
            while(waitpid(child,NULL,0)<0&&errno==EINTR){}
            for(int i=0;i<300&&fd<0;i++){usleep(10000);fd=connect_path(path);}
        }
        if(fd<0){fputs("Harbor persistent session unavailable; no replacement shell created.\n",stderr);return 69;}
        return bridge(fd);
    }
    if(argc!=3|| (strcmp(argv[1],"info")&&strcmp(argv[1],"stop")))return 64;
    int fd=connect_path(path);if(fd<0)return 69;
    return query(fd,!strcmp(argv[1],"info")?'Q':'K',false);
}
