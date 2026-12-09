#include "test.h"
#include "harbor/serial.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdlib.h>
#include <termios.h>
#include <unistd.h>
#ifdef __APPLE__
#include <util.h>
#else
#include <pty.h>
#endif

typedef struct { pthread_mutex_t mu; char bytes[65536]; size_t len; } capture;
static void tap(hb_session *s, const char *bytes, size_t len, void *ud)
{
    capture *c = ud; (void)s;
    pthread_mutex_lock(&c->mu);
    if (len <= sizeof c->bytes - c->len) { memcpy(c->bytes+c->len,bytes,len); c->len += len; }
    pthread_mutex_unlock(&c->mu);
}
static hb_serial_opts options(const char *path, int baud)
{
    hb_serial_opts o = { .device=path,.baud=baud,.data_bits=8,.stop_bits=1,
        .parity=HB_SERIAL_PARITY_NONE,.flow=HB_SERIAL_FLOW_NONE };
    return o;
}
static bool wait_exit(hb_session *s, int expected)
{
    int64_t until=hb_now_ms()+2000;
    while(hb_now_ms()<until){
        hb_sess_event event;
        while(hb_session_next_event(s,&event)){
            bool ended=event.type==HB_SESS_EV_EXIT;
            if(ended) CHECK_EQ_INT(event.code,expected);
            hb_sess_event_clear(&event);
            if(ended) return true;
        }
        struct pollfd p={.fd=hb_session_event_fd(s),.events=POLLIN};poll(&p,1,10);
    }
    return false;
}
static void roundtrip(int baud)
{
    int master, slave;
    char path[256], expected[65536], received[65536];
    struct termios original, active, restored;
    capture c = { .mu=PTHREAD_MUTEX_INITIALIZER };
    CHECK_EQ_INT(openpty(&master,&slave,path,NULL,NULL),0);
    CHECK_EQ_INT(tcgetattr(slave,&original),0);
    fcntl(master,F_SETFL,fcntl(master,F_GETFL)|O_NONBLOCK);
    hb_serial_opts o = options(path,baud);
    hb_session *session = hb_session_new_serial(&o,24,80,1000,NULL);
    CHECK(session != NULL);
    if (!session) { close(master);close(slave);return; }
    hb_session_set_tap(session,tap,&c);
    hb_session_set_history(session,true); // Global settings cannot opt a serial console into history.
    CHECK_EQ_INT(tcgetattr(slave,&active),0);
    CHECK(!(active.c_lflag & (ECHO|ICANON)));
    CHECK_EQ_INT(cfgetospeed(&active),baud == 9600 ? B9600 : B115200);
    hb_session *duplicate=hb_session_new_serial(&o,24,80,100,NULL);
    CHECK(duplicate==NULL);CHECK(errno==EBUSY||errno==EWOULDBLOCK||errno==EAGAIN);
    if(duplicate) hb_session_free(duplicate);
    for (size_t i=0;i<sizeof expected;i++) expected[i] = i%79 == 78 ? '\n' : 'a'+(int)(i%26);
    size_t sent=0, size=sizeof expected;
    int64_t until = hb_now_ms()+5000;
    while (sent<size && hb_now_ms()<until) {
        ssize_t n=write(master,expected+sent,size-sent);
        if (n>0) sent+=(size_t)n;
        else { struct pollfd p={.fd=master,.events=POLLOUT};poll(&p,1,10); }
    }
    CHECK_EQ_INT(sent,size);
    for (;;) {
        pthread_mutex_lock(&c.mu);size_t count=c.len;pthread_mutex_unlock(&c.mu);
        if (count==size || hb_now_ms()>=until) break;
        usleep(1000);
    }
    pthread_mutex_lock(&c.mu);
    CHECK_EQ_INT(c.len,size); CHECK(memcmp(c.bytes,expected,size)==0);
    pthread_mutex_unlock(&c.mu);
    hb_session_write(session,expected,size);
    size_t got=0;until=hb_now_ms()+5000;
    while (got<size && hb_now_ms()<until) {
        ssize_t n=read(master,received+got,size-got);
        if (n>0) got+=(size_t)n;
        else { struct pollfd p={.fd=master,.events=POLLIN};poll(&p,1,10); }
    }
    CHECK_EQ_INT(got,size);CHECK(memcmp(received,expected,size)==0);
    hb_sess_event event;
    while(hb_session_next_event(session,&event)){
        CHECK(event.type!=HB_SESS_EV_COMMAND);hb_sess_event_clear(&event);
    }
    hb_session_resize(session,37,103);
    int rows=0,cols=0;until=hb_now_ms()+1000;
    do {
        hb_vt_lock(hb_session_vt(session));hb_vt_size(hb_session_vt(session),&rows,&cols);hb_vt_unlock(hb_session_vt(session));
        if(rows==37&&cols==103) break;
        usleep(1000);
    } while(hb_now_ms()<until);
    CHECK_EQ_INT(rows,37);CHECK_EQ_INT(cols,103);
    // A native serial port must release exclusive access on explicit close.
    hb_session_close(session);
    CHECK(wait_exit(session,0));
    CHECK(!hb_session_alive(session));
    CHECK_EQ_INT(tcgetattr(slave,&restored),0);
    // The driver may set PENDIN while switching back to canonical processing.
    CHECK_EQ_INT(restored.c_lflag & ~PENDIN,original.c_lflag & ~PENDIN);
    int reopened=open(path,O_RDWR|O_NOCTTY|O_NONBLOCK);
    CHECK(reopened>=0);if(reopened>=0)close(reopened);
    hb_session_free(session);close(slave);close(master);pthread_mutex_destroy(&c.mu);
}
static void unplug(void)
{
    int master,slave;char path[256];
    CHECK_EQ_INT(openpty(&master,&slave,path,NULL,NULL),0);close(slave);
    hb_serial_opts o=options(path,9600);
    hb_session *s=hb_session_new_serial(&o,24,80,100,NULL);CHECK(s!=NULL);if(!s){close(master);return;}
    close(master);
    CHECK(wait_exit(s,-1));
    CHECK(!hb_session_alive(s));
    hb_session_free(s);
}
int main(void)
{
    hb_serial_opts bad=options("/dev/null",12345);
    CHECK(hb_session_new_serial(&bad,24,80,100,NULL)==NULL);CHECK_EQ_INT(errno,EINVAL);
    bad.baud=9600;CHECK(hb_session_new_serial(&bad,24,80,100,NULL)==NULL);CHECK_EQ_INT(errno,ENOTTY);
    roundtrip(9600);roundtrip(115200);unplug();
    fprintf(stderr,"test_serial: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
