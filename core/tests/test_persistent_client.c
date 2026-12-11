/* The production adapter against the real host over pipes. Only encrypted SSH
 * I/O is replaced; framing, session queues, VT replay and watch code are real. */
#include "test.h"
#define hb__ssh_target test_hb__ssh_target
#define hb__ssh_stream_read test_hb__ssh_stream_read
#define hb__ssh_stream_write test_hb__ssh_stream_write
#define hb__ssh_stream_tick test_hb__ssh_stream_tick
#define hb__ssh_set_err test_hb__ssh_set_err
#define hb__ssh_emit_error test_hb__ssh_emit_error
#define hb__persist_install test_hb__persist_install
#define hb__persist_new test_hb__persist_new
#define hb__persist_free test_hb__persist_free
#define hb__persist_write test_hb__persist_write
#define hb__persist_resize test_hb__persist_resize
#define hb__persist_stop test_hb__persist_stop
#define hb__persist_run test_hb__persist_run
#define hb__persist_prepare test_hb__persist_prepare
#define hb__persist_verify_endpoint test_hb__persist_verify_endpoint
#include "../src/ssh_persistent.c"
#include <sys/wait.h>
#include <signal.h>
static int write_fd=-1,child_pid=-1;
static char runtime[256];
static bool create_session;
static char error_detail[256];
hop *hb__ssh_target(hb_ssh *h){return h->hops;}
ssize_t hb__ssh_stream_read(void *ctx,char *bytes,size_t n){return read(hb__ssh_target(ctx)->sock,bytes,n);}
ssize_t hb__ssh_stream_write(void *ctx,const char *bytes,size_t n){(void)ctx;return write(write_fd,bytes,n);}
int hb__ssh_stream_tick(void *ctx){(void)ctx;return 100;}
void hb__ssh_set_err(hb_ssh *h,const char *format,...){(void)h;va_list a;va_start(a,format);vsnprintf(error_detail,sizeof error_detail,format,a);va_end(a);}
void hb__ssh_emit_error(hb_ssh *h,int code,const char *text){hb__session_emit(h->s,HB_SESS_EV_ERROR,0,code,text,error_detail);}
int hb__persist_install(hb_ssh *h,const char *bundle){(void)h;(void)bundle;return 0;}
static int connect_host(void *ctx,hb_session *s)
{
    hb_ssh *h=ctx;h->s=s;
    int input[2],output[2];if(pipe(input)||pipe(output))return -1;
    child_pid=fork();
    if(!child_pid){
        dup2(input[0],0);dup2(output[1],1);
        close(input[0]);close(input[1]);close(output[0]);close(output[1]);
        setenv("HARBOR_PERSIST_DIR",runtime,1);setenv("SHELL","/bin/sh",1);
        if(create_session)execl(HOST_PATH,HOST_PATH,"attach","client","--create","--rows","29","--cols","97",NULL);
        else execl(HOST_PATH,HOST_PATH,"attach","client",NULL);
        _exit(127);
    }
    close(input[0]);close(output[1]);write_fd=input[1];h->hops->sock=output[0];
    fcntl(write_fd,F_SETFL,O_NONBLOCK);fcntl(output[0],F_SETFL,O_NONBLOCK);return child_pid<0?-1:0;
}
static void destroy(void *ctx)
{
    hb_ssh *h=ctx;close(h->hops->sock);close(write_fd);write_fd=-1;
    if(child_pid>0){kill(child_pid,SIGTERM);waitpid(child_pid,NULL,0);}child_pid=-1;
    libssh2_session_free(h->hops->sess);free(h->hops);hb__persist_free(h->persistent);free(h);
}
static hb_session *new_session(bool create)
{
    create_session=create;hb_ssh *h=calloc(1,sizeof *h);h->hops=calloc(1,sizeof *h->hops);h->nhops=1;
    h->hops->sess=libssh2_session_init();h->rows=29;h->cols=97;
    hb_persist_opts o={.id="client",.controller="owner",.create=create};h->persistent=hb__persist_new(&o);
    hb_session_transport tr={.ctx=h,.connect=connect_host,.run=hb__persist_run,.write=hb__persist_write,
        .resize=hb__persist_resize,.destroy=destroy,.deferred_connected=true,.metadata_completions=true,.stop_persistent=hb__persist_stop};
    return hb_session_new_transport(&tr,29,97,1000,NULL);
}
typedef struct { int connected,exited,code,errors,bells,clipboard,osc,offline; } events;
static void drain(hb_session *s,events *e)
{
    hb_sess_event ev;while(hb_session_next_event(s,&ev)){
        switch(ev.type){
        case HB_SESS_EV_CONNECTED:e->connected++;break;
        case HB_SESS_EV_EXIT:e->exited++;e->code=ev.code;break;
        case HB_SESS_EV_ERROR:e->errors++;fprintf(stderr,"error: %s %s\n",ev.text,ev.text2);break;
        case HB_SESS_EV_BELL:e->bells++;break;
        case HB_SESS_EV_CLIPBOARD:e->clipboard++;break;
        case HB_SESS_EV_OSC133:e->osc++;break;
        case HB_SESS_EV_WATCH:if(ev.watch&&ev.watch->rule&&strstr(ev.watch->rule,"offline"))e->offline++;break;
        default:break;
        }hb_sess_event_clear(&ev);
    }
}
static bool wait_count(hb_session *s,events *e,int *value,int expected)
{
    int64_t end=hb_now_ms()+8000;
    while(*value<expected&&hb_now_ms()<end){drain(s,e);struct pollfd fd={.fd=hb_session_event_fd(s),.events=POLLIN};poll(&fd,1,20);}
    drain(s,e);return *value>=expected;
}
static void send_input(hb_session *s,const char *command){hb_session_write(s,command,strlen(command));}
int main(void)
{
    signal(SIGPIPE,SIG_IGN);hb_core_init();libssh2_init(0);
    strcpy(runtime,"/tmp/hbpt-client-XXXXXX");CHECK(mkdtemp(runtime)!=NULL);
    hb_session *s=new_session(true);CHECK(s!=NULL);events first={0};CHECK(wait_count(s,&first,&first.connected,1));
    CHECK(hb_session_input_state(s).state!=HB_INPUT_CONNECTING);CHECK(hb_session_input_state(s).state!=HB_INPUT_ENDED);
    send_input(s,"printf '\\033[?1049h\\033[2JBEFORE\\033[?1049l\\033[?1003h\\033[?2004h\\033[?1h\\033]52;c;c2VjcmV0\\007\\007'; sleep 0.4; printf '\\033]133;C\\007'; sleep 0.25; printf '\\033]133;D;3\\007OFFLINE-FINAL\\n'; exit 7\n");
    usleep(150000);hb_session_close(s);hb_session_free(s);usleep(1000000);
    s=new_session(false);events second={0};hb_watch_cfg cfg;hb_watch_cfg_defaults(&cfg);cfg.min_duration_ms=0;hb_session_set_watch(s,&cfg);
    hb_vt_set_osc52_allowed(hb_session_vt(s),true);
    CHECK(wait_count(s,&second,&second.exited,1));CHECK_EQ_INT(second.connected,1);CHECK_EQ_INT(second.errors,0);
    CHECK_EQ_INT(second.code,7);CHECK_EQ_INT(second.bells,0);CHECK_EQ_INT(second.clipboard,0);CHECK_EQ_INT(second.osc,0);CHECK_EQ_INT(second.offline,1);
    hb_vt *vt=hb_session_vt(s);int rows,cols;hb_vt_size(vt,&rows,&cols);CHECK_EQ_INT(rows,29);CHECK_EQ_INT(cols,97);
    CHECK_EQ_INT(hb_vt_mouse_mode(vt),3);CHECK(hb_vt_bracketed_paste(vt));CHECK(hb_vt_app_cursor(vt));
    char *screen=hb_vt_get_text(vt,0,0,rows-1,cols-1,false);CHECK(screen&&strstr(screen,"OFFLINE-FINAL"));free(screen);
    hb_session_free(s);
    pid_t cleanup=fork();if(!cleanup){setenv("HARBOR_PERSIST_DIR",runtime,1);execl(HOST_PATH,HOST_PATH,"stop","client",NULL);_exit(127);}waitpid(cleanup,NULL,0);
    usleep(300000);rmdir(runtime);
    // Explicit stop exercises the normal session command queue, without
    // confusing detach with process termination.
    strcpy(runtime,"/tmp/hbpt-stop-XXXXXX");CHECK(mkdtemp(runtime)!=NULL);
    s=new_session(true);events third={0};CHECK(wait_count(s,&third,&third.connected,1));CHECK(hb_session_persistent_stop(s));
    CHECK(wait_count(s,&third,&third.exited,1));CHECK_EQ_INT(third.errors,0);CHECK(third.code==129||third.code==0);hb_session_free(s);
    usleep(300000);rmdir(runtime);
    fprintf(stderr,"test_persistent_client: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
