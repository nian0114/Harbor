#include "net.h"
#include "session_priv.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <pthread.h>
#ifdef _WIN32
#include <windows.h>
_Static_assert(_Generic((hb_session_handle)0, intptr_t: 1, default: 0), "WinSock handle width");
#else
#include <unistd.h>
_Static_assert(_Generic((hb_session_handle)0, int: 1, default: 0), "POSIX fd ABI");
#endif
#define CHECK(c) do {if (!(c)) {fprintf(stderr, "line %d: %s\n", __LINE__, #c); exit(1);}} while(0)
typedef struct { hb_socket socket; int prompt; size_t buffered, delivered; } fixture;
static void pause_ms(void) {
#ifdef _WIN32
 Sleep(5);
#else
 usleep(5000);
#endif
}
static hb_socket descriptor(void *p) {return ((fixture *)p)->socket;}
static ssize_t receive_data(void *p, char *b, size_t n) {
 intptr_t r=hb_net_recv(descriptor(p),b,n);
 if(r<0) errno=hb_net_would_block(hb_net_error())?EAGAIN:EIO;
 return r;
}
static ssize_t send_data(void *p,const char *b,size_t n) {
 intptr_t r=hb_net_send(descriptor(p),b,n);
 if(r<0) errno=hb_net_would_block(hb_net_error())?EAGAIN:EIO;
 return r;
}
static int resize(void *p,int rows,int cols) {
 (void)p; CHECK(rows==30 && cols==100); return 0;
}
static void disconnect(void *p) {hb_net_shutdown(descriptor(p));}
static void release(void *p) {hb_net_close(descriptor(p)); free(p);}
static int connect_fixture(void *p,hb_session *s) {
 if(((fixture *)p)->prompt) {
  int accepted=0;
  hb__session_reply_reset(s,HB__REPLY_HOSTKEY);
  hb__session_emit(s,HB_SESS_EV_HOSTKEY,0,0,"test host",NULL);
  if(!hb__session_reply_wait(s,&accepted,NULL) || !accepted) return -1;
 }
 hb__session_emit(s,HB_SESS_EV_CONNECTED,0,0,NULL,NULL);
 return 0;
}
static void queued(hb_session *s,void *p) {
 (void)p; hb__session_emit(s,HB_SESS_EV_STAGE,0,123,"thread callback",NULL);
}
static int wait_event(hb_session *s,hb_sess_ev_type type) {
 int64_t end=hb_now_ms()+4000;
 while(hb_now_ms()<end) {
  hb_sess_event ev;
  while(hb_session_next_event(s,&ev)) {
   int match=ev.type==type; hb_sess_event_clear(&ev);
   if(match) return 1;
  }
  pause_ms();
 }
 return 0;
}
static hb_session *create(hb_socket peer[2],int prompt) {
 CHECK(hb_net_pair(peer)==0);
 fixture *f=calloc(1,sizeof(*f)); CHECK(f);
 f->socket=peer[0]; f->prompt=prompt;
 hb_session_transport tr={0};
 tr.ctx=f; tr.fd=descriptor; tr.read=receive_data; tr.write=send_data;
 tr.resize=resize; tr.close=disconnect; tr.destroy=release; tr.connect=connect_fixture;
 hb_session *s=hb_session_new_transport(&tr,24,80,100,NULL); CHECK(s);
 return s;
}
/* Model a fast SSH command whose output and EOF were consumed from the socket
 * during channel startup. The underlying descriptor has no readable bytes. */
static ssize_t buffered_read(void *p, char *bytes, size_t size) {
 fixture *f=p;
 if(size>f->buffered) size=f->buffered;
 memset(bytes,'x',size); f->buffered-=size;
 if(size && !f->buffered && size>=4) memcpy(bytes+size-4,"TAIL",4);
 return (ssize_t)size;
}
static bool buffered_exit(void *p,int *code) {(void)p; *code=37; return true;}
static bool buffered_pending(void *p) {(void)p; return true;}
static void buffered_tap(hb_session *s,const char *bytes,size_t size,void *p) {
 (void)s; fixture *f=p;
 for(size_t i=0;i<size;i++) {
  char expected=(f->buffered==0 && i+4>=size) ? "TAIL"[i+4-size] : 'x';
  CHECK(bytes[i]==expected);
 }
 f->delivered+=size;
}
static int buffered_connect(void *p,hb_session *s) {
 hb_session_set_tap(s,buffered_tap,p);
 return connect_fixture(p,s);
}
static void test_buffered_exit(size_t bytes) {
 hb_socket pair[2]; CHECK(hb_net_pair(pair)==0);
 fixture *f=calloc(1,sizeof(*f)); CHECK(f);
 f->socket=pair[0]; f->buffered=bytes;
 hb_session_transport tr={0};
 tr.ctx=f; tr.fd=descriptor; tr.read=buffered_read; tr.write=send_data;
 tr.close=disconnect; tr.destroy=release; tr.connect=buffered_connect;
 tr.buffered=buffered_pending;
 tr.poll_exit=buffered_exit;
 hb_session *s=hb_session_new_transport(&tr,24,80,100,NULL); CHECK(s);
 int exited=0, code=-1; int64_t end=hb_now_ms()+4000;
 while(!exited && hb_now_ms()<end) {
  hb_sess_event ev;
  while(hb_session_next_event(s,&ev)) {
   if(ev.type==HB_SESS_EV_EXIT) {exited=1; code=ev.code;}
   hb_sess_event_clear(&ev);
  }
  if(!exited) pause_ms();
 }
 CHECK(exited); CHECK(code==37); CHECK(f->buffered==0); CHECK(f->delivered==bytes);
 if(bytes) {
  hb_vt_match *matches=NULL; hb_vt *vt=hb_session_vt(s);
  hb_vt_lock(vt);
  CHECK(hb_vt_search(vt,"TAIL",false,&matches)==1);
  free(matches); hb_vt_unlock(vt);
 }
 hb_session_free(s); hb_net_close(pair[1]);
}
/* State must be checked with queue mutation, not only in a UI callback. */
static void test_guarded_input(void) {
 hb_socket pair[2]; hb_session *s=create(pair,0);
 CHECK(wait_event(s,HB_SESS_EV_CONNECTED));
 hb_input_snapshot approval=hb_session_input_state(s);
 CHECK(approval.state==HB_INPUT_UNKNOWN);
 CHECK(!hb_session_write_guarded(NULL,approval,"x",1));
 CHECK(!hb_session_write_guarded(s,approval,NULL,1));
 CHECK(!hb_session_write_guarded(s,approval,"x",0));
 uint64_t generation=hb_session_input_generation(s);
 CHECK(hb_session_write_guarded(s,approval,"approved",8));
 CHECK(hb_session_input_generation(s)!=generation);
 CHECK(!hb_session_write_guarded(s,approval,"duplicate",9));
 hb_net_watch watch={pair[1],HB_NET_READ,0};
 CHECK(hb_net_wait(&watch,1,2000)>0);
 char bytes[64]; CHECK(hb_net_recv(pair[1],bytes,sizeof bytes)==8);
 CHECK(!memcmp(bytes,"approved",8));
 CHECK(hb_net_wait(&watch,1,30)==0);

 approval=hb_session_input_state(s);
 hb_vt *vt=hb_session_vt(s);
 const char *phase="\033]133;A\007";
 hb_vt_feed(vt,phase,strlen(phase));
 CHECK(!hb_session_write_guarded(s,approval,"stale",5));
 approval=hb_session_input_state(s);
 hb_vt_feed(vt,phase,strlen(phase)); /* Same state, changed prompt revision. */
 CHECK(hb_session_input_state(s).state==approval.state);
 CHECK(!hb_session_write_guarded(s,approval,"stale",5));
 approval=hb_session_input_state(s);
 hb_session_write(s,"ordinary",8);
 CHECK(!hb_session_write_guarded(s,approval,"stale",5));
 CHECK(hb_net_wait(&watch,1,2000)>0);
 CHECK(hb_net_recv(pair[1],bytes,sizeof bytes)==8);
 CHECK(!memcmp(bytes,"ordinary",8));

 approval=hb_session_input_state(s);
 CHECK(hb_session_queue_notice(s,hb_session_input_generation(s),"notice",6));
 CHECK(!hb_session_write_guarded(s,approval,"stale",5));
 CHECK(hb_net_wait(&watch,1,2000)>0);
 CHECK(hb_net_recv(pair[1],bytes,sizeof bytes)==6);
 CHECK(!memcmp(bytes,"notice",6));
 approval=hb_session_input_state(s);
 hb__session_reply_reset(s,HB__REPLY_PROMPT);
 CHECK(!hb_session_write_guarded(s,approval,"secret",6));
 approval=hb_session_input_state(s);
 CHECK(approval.state==HB_INPUT_SENSITIVE);
 CHECK(!hb_session_write_guarded(s,approval,"secret",6));
 CHECK(hb_net_wait(&watch,1,30)==0);
 hb_session_close(s);
 approval=hb_session_input_state(s);
 CHECK(!hb_session_write_guarded(s,approval,"ended",5));
 hb_session_free(s); hb_net_close(pair[1]);

 s=create(pair,1);
 CHECK(wait_event(s,HB_SESS_EV_HOSTKEY));
 approval=hb_session_input_state(s);
 CHECK(approval.state==HB_INPUT_CONNECTING);
 CHECK(!hb_session_write_guarded(s,approval,"handshake",9));
 hb_session_free(s); hb_net_close(pair[1]);
}
typedef struct { char bytes[256]; size_t len; } encoding_probe;
static void probe_output(const char *bytes,size_t len,void *ud) {
 encoding_probe *probe=ud;
 CHECK(len<=sizeof(probe->bytes)-probe->len);
 memcpy(probe->bytes+probe->len,bytes,len); probe->len+=len;
}
static void test_typed_batch(void) {
 hb_vt *vt=hb_vt_new(24,80,100); CHECK(vt);
 encoding_probe probe={0}; hb_vt_set_output_fn(vt,probe_output,&probe);
 const char *mode="\033[?1h\033[?2004h";
 hb_vt_feed(vt,mode,strlen(mode));
 hb_input_event events[]={
  {.kind=HB_INPUT_EVENT_KEY,.key=HB_KEY_UP},
  {.kind=HB_INPUT_EVENT_PASTE,.bytes="line\nnext",.len=9},
  {.kind=HB_INPUT_EVENT_UNICHAR,.unichar=' ',.mods=HB_MOD_CTRL},
  {.kind=HB_INPUT_EVENT_KEY,.key=HB_KEY_TAB,.mods=HB_MOD_SHIFT},
  {.kind=HB_INPUT_EVENT_KEY,.key=HB_KEY_F1},
  {.kind=HB_INPUT_EVENT_KEY,.key=HB_KEY_ENTER},
  {.kind=HB_INPUT_EVENT_RAW,.bytes="raw\0tail",.len=8}
 };
 char *encoded=NULL; size_t len=0;
 CHECK(hb_vt_encode_input(vt,events,7,&encoded,&len));
 CHECK(probe.len==0); /* Encoding alone may not call the wire callback. */
 hb_vt_key(vt,HB_KEY_UP,0); hb_vt_paste(vt,"line\nnext");
 hb_vt_unichar(vt,' ',HB_MOD_CTRL); hb_vt_key(vt,HB_KEY_TAB,HB_MOD_SHIFT);
 hb_vt_key(vt,HB_KEY_F1,0); hb_vt_key(vt,HB_KEY_ENTER,0);
 probe_output("raw\0tail",8,&probe);
 CHECK(len==probe.len && !memcmp(encoded,probe.bytes,len)); hb_secret_free(encoded);
 hb_input_event invalid[]={events[0],{.kind=HB_INPUT_EVENT_KEY,.key=HB_KEY_NONE}};
 size_t before=probe.len;
 CHECK(!hb_vt_encode_input(vt,invalid,2,&encoded,&len));
 CHECK(!encoded && !len && probe.len==before);
 invalid[1]=(hb_input_event){.kind=HB_INPUT_EVENT_UNICHAR,.unichar=0xd800};
 CHECK(!hb_vt_encode_input(vt,invalid,2,&encoded,&len));
 invalid[1]=(hb_input_event){.kind=HB_INPUT_EVENT_RAW,.bytes="x",.len=HB_INPUT_ENCODE_LIMIT+1};
 CHECK(!hb_vt_encode_input(vt,invalid,2,&encoded,&len));
 hb_vt_free(vt);

 hb_socket pair[2]; hb_session *s=create(pair,0);
 CHECK(wait_event(s,HB_SESS_EV_CONNECTED)); vt=hb_session_vt(s);
 hb_input_snapshot approval=hb_session_input_state(s);
 CHECK(!hb_session_write_events_guarded(s,approval,invalid,2));
 hb_net_watch watch={pair[1],HB_NET_READ,0};
 CHECK(hb_net_wait(&watch,1,30)==0); /* Valid prefix of invalid batch not sent. */
 hb_vt_feed(vt,mode,strlen(mode));
 CHECK(hb_session_write_events_guarded(s,approval,events,7));
 CHECK(!hb_session_write_events_guarded(s,approval,events,7));
 char received[256]; size_t got=0;
 while(got<before) {
  CHECK(hb_net_wait(&watch,1,2000)>0);
  ssize_t n=hb_net_recv(pair[1],received+got,sizeof(received)-got); CHECK(n>0);
  got+=(size_t)n;
 }
 CHECK(got==before && !memcmp(received,probe.bytes,got));
 hb_session_free(s); hb_net_close(pair[1]);
}

static void expect_wire(hb_socket peer, const char *expected)
{
    char received[256];
    size_t got = 0, len = strlen(expected);
    CHECK(len <= sizeof received);
    hb_net_watch watch = {peer, HB_NET_READ, 0};
    while (got < len) {
        CHECK(hb_net_wait(&watch, 1, 2000) > 0);
        ssize_t n = hb_net_recv(peer, received + got, sizeof received - got);
        CHECK(n > 0);
        got += (size_t)n;
    }
    CHECK(got == len && !memcmp(received, expected, len));
    CHECK(hb_net_wait(&watch, 1, 20) == 0);
}

typedef struct {
    hb_session *session;
    hb_input_snapshot approval;
    const char *payload;
    bool accepted;
} contender;

static void *submit_once(void *arg)
{
    contender *c = arg;
    c->accepted = hb_session_write_guarded(c->session, c->approval,
                                            c->payload, strlen(c->payload));
    return NULL;
}

static void test_shared_approval(void)
{
    hb_socket pair[2];
    hb_session *s = create(pair, 0);
    CHECK(wait_event(s, HB_SESS_EV_CONNECTED));
    hb_input_snapshot approval = hb_session_input_state(s);
    contender attempts[] = {{s, approval, "first", false}, {s, approval, "second", false}};
    pthread_t threads[2];
    for (int i = 0; i < 2; i++)
        CHECK(pthread_create(&threads[i], NULL, submit_once, &attempts[i]) == 0);
    for (int i = 0; i < 2; i++) CHECK(pthread_join(threads[i], NULL) == 0);
    CHECK(attempts[0].accepted != attempts[1].accepted);
    expect_wire(pair[1], attempts[0].accepted ? "first" : "second");
    hb_session_free(s);
    hb_net_close(pair[1]);
}

static void expect_history(hb_session *s, const char *expected)
{
    int count = 0;
    hb_sess_event ev;
    while (hb_session_next_event(s, &ev)) {
        if (ev.type == HB_SESS_EV_COMMAND) {
            CHECK(expected && ev.text && !strcmp(ev.text, expected));
            count++;
        }
        hb_sess_event_clear(&ev);
    }
    CHECK(count == (expected ? 1 : 0));
}

static void test_guarded_paste_history(void)
{
    hb_socket pair[2];
    hb_session *s = create(pair, 0);
    CHECK(wait_event(s, HB_SESS_EV_CONNECTED));
    hb_vt *vt = hb_session_vt(s);
    hb_session_set_history(s, true);
    /* Guarded paste extends the existing edit line, and only the user's later
     * Enter records it. A stale second submission must not append any text. */
    hb_session_paste(s, "echo ");
    expect_wire(pair[1], "echo ");
    hb_vt_feed(vt, "echo ", 5);
    hb_input_snapshot approval = hb_session_input_state(s);
    CHECK(hb_session_paste_guarded(s, approval, "safe", false));
    CHECK(!hb_session_paste_guarded(s, approval, "duplicate", false));
    expect_wire(pair[1], "safe");
    hb_vt_feed(vt, "safe", 4);
    expect_history(s, NULL);
    hb_session_key(s, HB_KEY_ENTER, 0);
    expect_wire(pair[1], "\r");
    expect_history(s, "echo safe");

    /* No echo yet: automatic Return must not claim queued input was executed. */
    hb_vt_feed(vt, "\r\n$ ", 4);
    approval = hb_session_input_state(s);
    CHECK(hb_session_paste_guarded(s, approval, "unobserved", true));
    expect_wire(pair[1], "unobserved\r");
    expect_history(s, NULL);
    /* Leading-space privacy and the history setting are unchanged. */
    for (int disabled = 0; disabled < 2; disabled++) {
        hb_vt_feed(vt, "\r\n$ ", 4);
        hb_session_set_history(s, !disabled);
        const char *text = disabled ? "disabled" : " private";
        CHECK(hb_session_paste_guarded(s, hb_session_input_state(s), text, false));
        expect_wire(pair[1], text);
        hb_vt_feed(vt, text, strlen(text));
        hb_session_key(s, HB_KEY_ENTER, 0);
        expect_wire(pair[1], "\r");
        expect_history(s, NULL);
    }
    hb_session_set_history(s, true);
    hb_vt_feed(vt, "\r\nPassword: ", 12);
    approval = hb_session_input_state(s);
    CHECK(approval.state == HB_INPUT_SENSITIVE);
    CHECK(!hb_session_paste_guarded(s, approval, "secret", true));
    expect_wire(pair[1], "");
    expect_history(s, NULL);

    /* Generic recovery batches still bypass heuristic history. */
    hb_vt_feed(vt, "\r\n$ ", 4);
    hb_input_event recovery = {.kind=HB_INPUT_EVENT_PASTE, .bytes="recovery", .len=8};
    CHECK(hb_session_write_events_guarded(s, hb_session_input_state(s), &recovery, 1));
    expect_wire(pair[1], "recovery");
    hb_vt_feed(vt, "recovery", 8);
    hb_session_key(s, HB_KEY_ENTER, 0);
    expect_wire(pair[1], "\r");
    expect_history(s, NULL);

    /* Real transport output, not queue acceptance, drives OSC history. */
    const char *prompt = "\r\n\033]133;B\007";
    CHECK(hb_net_send(pair[1], prompt, strlen(prompt)) == (ssize_t)strlen(prompt));
    CHECK(wait_event(s, HB_SESS_EV_OSC133));
    approval = hb_session_input_state(s);
    CHECK(approval.state == HB_INPUT_IDLE);
    CHECK(hb_session_paste_guarded(s, approval, "echo observed", true));
    expect_wire(pair[1], "echo observed\r");
    expect_history(s, NULL);
    const char *output = "echo observed\033]133;C\007";
    CHECK(hb_net_send(pair[1], output, strlen(output)) == (ssize_t)strlen(output));
    int count = 0;
    int64_t until = hb_now_ms() + 2000;
    while (!count && hb_now_ms() < until) {
        hb_sess_event ev;
        while (hb_session_next_event(s, &ev)) {
            if (ev.type == HB_SESS_EV_COMMAND) {
                CHECK(ev.text && !strcmp(ev.text, "echo observed"));
                count++;
            }
            hb_sess_event_clear(&ev);
        }
        if (!count) pause_ms();
    }
    CHECK(count == 1);
    hb_session_free(s);
    hb_net_close(pair[1]);
}

int main(void) {
 CHECK(hb_core_init()==0);
 test_guarded_input();
 test_shared_approval();
 test_guarded_paste_history();
 test_typed_batch();
 test_buffered_exit(0);
 test_buffered_exit(17);
 test_buffered_exit(64*1024);
 test_buffered_exit(2*64*1024+17);
 for(int i=0;i<5;i++) {
  hb_socket pair[2]; hb_session *s=create(pair,0);
  CHECK(wait_event(s,HB_SESS_EV_CONNECTED));
  CHECK(hb_net_send(pair[1],"remote output",13)==13);
  CHECK(wait_event(s,HB_SESS_EV_OUTPUT));
  char *text=hb_vt_get_text(hb_session_vt(s),0,0,0,13,false);
  CHECK(text && !strcmp(text,"remote output")); free(text);
  hb_session_write(s,"keyboard",8);
  hb_net_watch watch={pair[1],HB_NET_READ,0};
  CHECK(hb_net_wait(&watch,1,2000)>0);
  char buffer[64]; CHECK(hb_net_recv(pair[1],buffer,sizeof(buffer))==8);
  CHECK(!memcmp(buffer,"keyboard",8));
  hb_session_resize(s,30,100);
  hb_session_run_on_thread(s,queued,NULL);
  CHECK(wait_event(s,HB_SESS_EV_STAGE));
  int rows,cols; hb_vt_size(hb_session_vt(s),&rows,&cols);
  CHECK(rows==30 && cols==100);
  hb_session_close(s); CHECK(wait_event(s,HB_SESS_EV_EXIT));
  hb_session_free(s); hb_net_close(pair[1]);
 }
 for(int cancel=0;cancel<2;cancel++) {
  hb_socket pair[2]; hb_session *s=create(pair,1);
  CHECK(wait_event(s,HB_SESS_EV_HOSTKEY));
  if(cancel) hb_session_close(s); else hb_session_hostkey_reply(s,false);
  CHECK(wait_event(s,HB_SESS_EV_EXIT));
  hb_session_free(s); hb_net_close(pair[1]);
 }
 puts("Session socket transport: VT output, queued input, resize, callbacks, hostkey rejection and cancellation: OK");
 return 0;
}
