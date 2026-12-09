/* Output recording has its own bounded disk thread, independent of sharing
 * taps. Slow disks stop the recording explicitly rather than stalling input. */
#include "recording_priv.h"
#include "harbor/persistent.h"
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>
#define QUEUE_MAX (8U*1024U*1024U)
typedef struct record { struct record *next; char type; uint64_t time;size_t length;uint8_t bytes[]; } record;
struct hb_record_writer {
    int fd,error;char *path;pthread_t thread;pthread_mutex_t mutex;pthread_cond_t ready;
    bool stopping;int exit_code;uint64_t start,offset,limit;
    size_t queued;record *head,*tail;void (*wake)(void *);void *ud;
};
static uint64_t monotonic(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (uint64_t)t.tv_sec*1000+t.tv_nsec/1000000;}
static void error(hb_record_writer *w,int code)
{
    pthread_mutex_lock(&w->mutex);if(!w->error)w->error=code?code:EIO;pthread_cond_signal(&w->ready);pthread_mutex_unlock(&w->mutex);
    if(w->wake)w->wake(w->ud);
}
static bool append(hb_record_writer *w,char type,uint64_t time,const void *bytes,size_t length)
{
    uint8_t *wire=NULL;size_t size=0;
    if(hb_persist_encode(type,w->offset+HB_PERSIST_HEADER+length,time,bytes,length,&wire,&size)!=HB_OK){error(w,ENOMEM);return false;}
    if(w->offset>w->limit||size>w->limit-w->offset){free(wire);error(w,EFBIG);return false;}
    size_t done=0;
    while(done<size){
        ssize_t n=write(w->fd,wire+done,size-done);
        if(n<0&&errno==EINTR)continue;
        if(n<=0){int code=errno;ftruncate(w->fd,(off_t)w->offset);free(wire);error(w,code);return false;}done+=(size_t)n;
    }
    w->offset+=size;free(wire);return true;
}
static bool enqueue(hb_record_writer *w,char type,const void *bytes,size_t length)
{
    if(!w||length>HB_PERSIST_MAX_OUTPUT||(length&&!bytes))return false;
    record *r=malloc(sizeof *r+length);if(!r){error(w,ENOMEM);return false;}
    *r=(record){.type=type,.time=monotonic()-w->start,.length=length};if(length)memcpy(r->bytes,bytes,length);
    pthread_mutex_lock(&w->mutex);
    if(w->error||w->stopping||sizeof *r+length>QUEUE_MAX-w->queued){
        bool overflow=!w->error&&!w->stopping;pthread_mutex_unlock(&w->mutex);free(r);if(overflow)error(w,ENOBUFS);return false;
    }
    if(w->tail)w->tail->next=r;else w->head=r;w->tail=r;w->queued+=sizeof *r+length;
    pthread_cond_signal(&w->ready);pthread_mutex_unlock(&w->mutex);return true;
}
static void *disk_thread(void *context)
{
    hb_record_writer *w=context;
    for(;;){
        pthread_mutex_lock(&w->mutex);
        while(!w->head&&!w->stopping&&!w->error)pthread_cond_wait(&w->ready,&w->mutex);
        record *r=w->head;bool failed=w->error!=0,stopping=w->stopping;
        if(r){w->head=r->next;if(!w->head)w->tail=NULL;w->queued-=sizeof *r+r->length;}
        pthread_mutex_unlock(&w->mutex);
        if(!r){if(failed||stopping)break;continue;}
        if(!failed){
            bool compressed=false;
            if(r->type=='O'&&r->length){
                uint8_t buffer[HB_PERSIST_MAX_OUTPUT+1024];uLongf size=sizeof buffer-4;
                if(compress2(buffer+4,&size,r->bytes,r->length,1)==Z_OK&&size+4<r->length){
                    uint32_t raw=(uint32_t)r->length;buffer[0]=raw>>24;buffer[1]=raw>>16;buffer[2]=raw>>8;buffer[3]=raw;
                    append(w,'Z',r->time,buffer,size+4);compressed=true;
                }
            }
            if(!compressed)append(w,r->type,r->time,r->bytes,r->length);
        }
        free(r);
    }
    if(!hb__record_error(w)){
        char end[128];int n=snprintf(end,sizeof end,"{\"reason\":\"recording_end\",\"exit_code\":%d}",w->exit_code);
        append(w,'X',monotonic()-w->start,end,(size_t)n);
    }
    if(fsync(w->fd)&&!hb__record_error(w))error(w,errno);
    close(w->fd);w->fd=-1;return NULL;
}
hb_record_writer *hb__record_open(const char *path,uint64_t limit,int rows,int cols,const char *snapshot,size_t length,void (*wake)(void *),void *ud)
{
    hb_record_writer *w=calloc(1,sizeof *w);if(!w)return NULL;
    w->fd=open(path,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);if(w->fd<0){free(w);return NULL;}
    w->path=strdup(path);w->limit=limit;w->start=monotonic();w->wake=wake;w->ud=ud;w->exit_code=-1;
    pthread_mutex_init(&w->mutex,NULL);pthread_cond_init(&w->ready,NULL);
    int thread_error=w->path?pthread_create(&w->thread,NULL,disk_thread,w):ENOMEM;
    if(thread_error){
        int code=thread_error;close(w->fd);unlink(path);free(w->path);pthread_cond_destroy(&w->ready);pthread_mutex_destroy(&w->mutex);free(w);errno=code;return NULL;
    }
    char header[256];int n=snprintf(header,sizeof header,"{\"format\":\"harbor-recording\",\"version\":1,\"rows\":%d,\"cols\":%d,\"snapshot\":true,\"input\":false}",rows,cols);
    enqueue(w,'H',header,(size_t)n);
    for(size_t offset=0;offset<length;){size_t nbytes=length-offset;if(nbytes>HB_PERSIST_MAX_OUTPUT)nbytes=HB_PERSIST_MAX_OUTPUT;enqueue(w,'O',snapshot+offset,nbytes);offset+=nbytes;}
    return w;
}
bool hb__record_output(hb_record_writer *w,const char *bytes,size_t length){return enqueue(w,'O',bytes,length);}
bool hb__record_resize(hb_record_writer *w,int rows,int cols)
{
    uint8_t bytes[8];uint32_t values[]={(uint32_t)rows,(uint32_t)cols};
    for(int i=0;i<2;i++)for(int j=0;j<4;j++)bytes[i*4+j]=(uint8_t)(values[i]>>(24-j*8));
    return enqueue(w,'R',bytes,8);
}
int hb__record_error(hb_record_writer *w){if(!w)return EINVAL;pthread_mutex_lock(&w->mutex);int code=w->error;pthread_mutex_unlock(&w->mutex);return code;}
const char *hb__record_path(hb_record_writer *w){return w?w->path:NULL;}
int hb__record_finish(hb_record_writer *w,int code)
{
    if(!w)return 0;
    pthread_mutex_lock(&w->mutex);w->exit_code=code;w->stopping=true;pthread_cond_signal(&w->ready);pthread_mutex_unlock(&w->mutex);
    pthread_join(w->thread,NULL);int result=hb__record_error(w);
    while(w->head){record *r=w->head;w->head=r->next;free(r);}
    pthread_cond_destroy(&w->ready);pthread_mutex_destroy(&w->mutex);free(w->path);free(w);return result;
}
