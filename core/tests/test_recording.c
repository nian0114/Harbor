#include "test.h"
#include "harbor/session.h"
#include "harbor/recording.h"
#include "harbor/persistent.h"
#include "recording_priv.h"
#include <stdlib.h>
#include <sys/stat.h>
#include <stdatomic.h>
#include <fcntl.h>
#include <poll.h>
#include <time.h>
#include <unistd.h>
static int64_t clock_ms(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (int64_t)t.tv_sec*1000+t.tv_nsec/1000000;}
typedef struct { bool started,closed,exited;int error;_Atomic size_t taps; } events;
static void tap(hb_session *s,const char *bytes,size_t length,void *ud){(void)s;(void)bytes;events *e=ud;atomic_fetch_add(&e->taps,length);}
static void drain(hb_session *s,events *e)
{
    hb_sess_event ev;while(hb_session_next_event(s,&ev)){
        if(ev.type==HB_SESS_EV_RECORDING){if(ev.code==1)e->started=true;else if(ev.code==0)e->closed=true;else e->error++;}
        if(ev.type==HB_SESS_EV_EXIT)e->exited=true;
        hb_sess_event_clear(&ev);
    }
}
static bool wait_state(hb_session *s,events *e,bool *state)
{
    int64_t deadline=clock_ms()+5000;
    while(!*state&&clock_ms()<deadline){drain(s,e);struct pollfd fd={.fd=hb_session_event_fd(s),.events=POLLIN};poll(&fd,1,10);}
    drain(s,e);return *state;
}
typedef struct { uint64_t offset,time;bool header,end,resize;char output[200000];size_t length; } decoded;
static int frame(const hb_persist_frame *f,void *ud)
{
    decoded *d=ud;CHECK_EQ_INT(f->offset,d->offset+28+f->length);CHECK(f->time_ms>=d->time);d->offset=f->offset;d->time=f->time_ms;
    if(f->type=='H')d->header=true;
    if(f->type=='X')d->end=true;
    if(f->type=='R')d->resize=true;
    if(f->type=='O'||f->type=='Z'){
        uint8_t *raw=NULL;size_t length=0;CHECK_EQ_INT(hb_persist_output(f,&raw,&length),HB_OK);
        if(d->length+length<sizeof d->output){memcpy(d->output+d->length,raw,length);d->length+=length;d->output[d->length]=0;}free(raw);
    }
    return 0;
}
static void inspect(const char *path,decoded *d)
{
    int fd=open(path,O_RDONLY);CHECK(fd>=0);hb_persist_decoder *decoder=hb_persist_decoder_new(frame,d);uint8_t bytes[73];ssize_t n;
    while((n=read(fd,bytes,sizeof bytes))>0)CHECK_EQ_INT(hb_persist_decoder_feed(decoder,bytes,(size_t)n),HB_OK);
    close(fd);hb_persist_decoder_free(decoder);
}
static void live_recording(const char *path)
{
    hb_pty_opts opts={.shell="/bin/sh",.rows=24,.cols=80};hb_session *s=hb_session_new_local(&opts,1000);CHECK(s);events e={0};
    hb_session_set_tap(s,tap,&e);CHECK_EQ_INT(hb_session_record_start(s,path,0),HB_OK);CHECK(wait_state(s,&e,&e.started));
    // With ECHO disabled this secret input must not appear in the recording.
    const char *disable="stty -echo; printf 'ECHO-OFF\\n'\n";hb_session_write(s,disable,strlen(disable));
    int64_t deadline=clock_ms()+5000;bool ready=false;
    while(clock_ms()<deadline){char *screen=hb_vt_get_text(hb_session_vt(s),0,0,23,79,false);ready=screen&&strstr(screen,"ECHO-OFF\n");free(screen);if(ready)break;usleep(10000);}
    CHECK(ready);
    const char *input="HARBOR_PRIVATE_INPUT=never_record_this_value; printf 'VISIBLE-OUTPUT\\n'\n";hb_session_write(s,input,strlen(input));
    hb_session_resize(s,29,97);usleep(150000);hb_session_record_stop(s);CHECK(wait_state(s,&e,&e.closed));
    CHECK_EQ_INT(e.error,0);CHECK(atomic_load(&e.taps)>0);CHECK(!hb_session_recording(s));
    const char *end="exit 0\n";hb_session_write(s,end,strlen(end));CHECK(wait_state(s,&e,&e.exited));hb_session_free(s);
    decoded d={0};inspect(path,&d);CHECK(d.header&&d.end&&d.resize);CHECK(strstr(d.output,"VISIBLE-OUTPUT"));CHECK(!strstr(d.output,"never_record_this_value"));
    struct stat st;CHECK_EQ_INT(stat(path,&st),0);CHECK_EQ_INT(st.st_mode&0777,0600);
}
static void disk_failure_and_no_overwrite(const char *root)
{
    char path[512];snprintf(path,sizeof path,"%s/existing",root);FILE *f=fopen(path,"w");fputs("preserve",f);fclose(f);
    CHECK(!hb__record_open(path,1024*1024,24,80,"",0,NULL,NULL));
    f=fopen(path,"r");char original[16]={0};CHECK(fread(original,1,8,f)==8);fclose(f);CHECK(!strcmp(original,"preserve"));unlink(path);
    snprintf(path,sizeof path,"%s/quota.hbr",root);hb_record_writer *writer=hb__record_open(path,1024,24,80,"",0,NULL,NULL);CHECK(writer);
    uint8_t bytes[65536];for(size_t i=0;i<sizeof bytes;i++)bytes[i]=(uint8_t)(i*37+i/17);
    hb__record_output(writer,(char *)bytes,sizeof bytes);int result=hb__record_finish(writer,0);CHECK(result!=0);
    decoded d={0};inspect(path,&d);CHECK(!d.end);unlink(path);
}
int main(void)
{
    hb_core_init();char root[]="/tmp/hb-record-XXXXXX";CHECK(mkdtemp(root));char path[512];snprintf(path,sizeof path,"%s/live.hbr",root);
    live_recording(path);unlink(path);disk_failure_and_no_overwrite(root);rmdir(root);
    fprintf(stderr,"test_recording: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
