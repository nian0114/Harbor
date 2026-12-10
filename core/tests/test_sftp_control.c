#include "test.h"
#include "sshd_fixture.h"
#include "harbor/sftp.h"
#include "harbor/ssh.h"
#include <poll.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    int connected,exited,lines;
    char last_line[1024];
    hb_sftp_result *done[64];
    int count;
} driver;
static int64_t milliseconds(void)
{struct timespec value;clock_gettime(CLOCK_MONOTONIC,&value);return (int64_t)value.tv_sec*1000+value.tv_nsec/1000000;}
static void pump(hb_session *session,driver *state,int wait)
{
    struct pollfd descriptor={.fd=hb_session_event_fd(session),.events=POLLIN};
    poll(&descriptor,1,wait);
    hb_sess_event event;
    while(hb_session_next_event(session,&event)){
        if(event.type==HB_SESS_EV_CONNECTED)state->connected=1;
        if(event.type==HB_SESS_EV_EXIT)state->exited=1;
        if(event.type==HB_SESS_EV_HOSTKEY)hb_session_hostkey_reply(session,false);
        if(event.sftp){
            if(event.sftp->kind==HB_SFTP_R_CONTROL){
                state->lines++;snprintf(state->last_line,sizeof state->last_line,"%s",event.sftp->message?event.sftp->message:"");
            }else if(event.sftp->kind==HB_SFTP_R_DONE&&state->count<64){state->done[state->count++]=event.sftp;event.sftp=NULL;}
        }
        hb_sess_event_clear(&event);
    }
}
static hb_sftp_result *wait_result(hb_session *session,driver *state,uint32_t request)
{
    int64_t deadline=milliseconds()+15000;
    while(milliseconds()<deadline&&!state->exited){
        for(int i=0;i<state->count;i++)if(state->done[i]->req==request)return state->done[i];
        pump(session,state,20);
    }
    CHECK(!"request completion timeout");return NULL;
}
int main(void)
{
    hb_sshd fixture={0};int code=hb_sshd_start(&fixture);if(code)return code;
    const char *known[]={fixture.khline};
    hb_ssh_opts options={0};options.target.host="127.0.0.1";options.target.port=fixture.port;
    options.target.user=fixture.user;options.target.auth=HB_SSH_AUTH_KEY;options.target.privkey=fixture.key;
    options.known_lines=known;options.nknown=1;options.connect_timeout_s=5;options.keepalive_s=1;
    hb_session *session=hb_session_new_sftp(&options);driver state={0};CHECK(session);
    int64_t deadline=milliseconds()+15000;
    while(session&&!state.connected&&!state.exited&&milliseconds()<deadline)pump(session,&state,50);
    CHECK(state.connected);
    if(state.connected){
        CHECK_EQ_INT(hb_sftp_control(session,"true","missing-newline",1000),0);
        CHECK_EQ_INT(hb_sftp_control(session,"true","{}\n",999),0);
        uint32_t request=hb_sftp_control(session,"IFS= read -r input; printf '%s\\n' \"$input\"","{\"ping\":true}\n",5000);
        CHECK(request);hb_sftp_result *result=wait_result(session,&state,request);
        CHECK(result&&result->status==HB_SFTP_OK);CHECK(result&&result->control_started&&result->control_drained);CHECK_EQ_STR(state.last_line,"{\"ping\":true}");
        request=hb_sftp_control(session,"IFS= read -r input; printf 'ready\\n'; IFS= read -r cancel; printf 'stopped\\n'","{}\n",20000);
        int previous=state.lines;deadline=milliseconds()+5000;
        while(state.lines==previous&&milliseconds()<deadline)pump(session,&state,20);
        CHECK(state.lines>previous);CHECK_EQ_STR(state.last_line,"ready");
        /* An idle auxiliary process must not block ordinary metadata. */
        uint32_t listing=hb_sftp_list(session,fixture.dir);result=wait_result(session,&state,listing);
        CHECK(result&&result->status==HB_SFTP_OK);
        hb_sftp_cancel(session,request);result=wait_result(session,&state,request);
        CHECK(result&&result->status==HB_SFTP_ERR_CANCELLED);CHECK(result&&result->control_drained);
        request=hb_sftp_control(session,"IFS= read -r input; printf 'diagnostic' >&2; exit 7","{}\n",5000);
        result=wait_result(session,&state,request);CHECK(result&&result->status==HB_SFTP_ERR_OTHER);
        CHECK(result&&result->message&&strstr(result->message,"diagnostic"));
        previous=state.lines;
        request=hb_sftp_control(session,"IFS= read -r input; i=0; while [ \"$i\" -lt 100 ]; do printf '%01000d\\n' \"$i\"; i=$((i+1)); done","{}\n",5000);
        result=wait_result(session,&state,request);
        CHECK(result&&result->status==HB_SFTP_OK);CHECK_EQ_INT(state.lines-previous,100);
        CHECK(result&&result->control_drained);
        request=hb_sftp_control(session,"IFS= read -r input; printf '%070000d\\n' 1","{}\n",5000);
        result=wait_result(session,&state,request);CHECK(result&&result->status==HB_SFTP_ERR_OTHER);
        request=hb_sftp_control(session,"IFS= read -r input; sleep 5","{}\n",1000);
        result=wait_result(session,&state,request);CHECK(result&&result->status!=HB_SFTP_OK);
        listing=hb_sftp_stat(session,fixture.dir);result=wait_result(session,&state,listing);
        CHECK(result&&result->status==HB_SFTP_OK);CHECK(!state.exited);
    }
    if(session)hb_session_free(session);
    for(int i=0;i<state.count;i++)hb_sftp_result_free(state.done[i]);
    hb_sshd_stop(&fixture);
    printf("sftp-control: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
