/* Actual encrypted SSH + SFTP installer, confined to a fixture-only HOME. */
#include "test.h"
#include "sshd_fixture.h"
#include <harbor/ssh.h>
#include <harbor/persistent.h>
#include <harbor/sftp.h>
#include <poll.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>
typedef struct {bool connected,ended,failed,home_seen;int code,attached,synced,stopped,uninstalled;char home[4096],endpoint[65],error[256];} Driver;
static void pump(hb_session *session,Driver *state,int wait)
{
    struct pollfd fd={.fd=hb_session_event_fd(session),.events=POLLIN};poll(&fd,1,wait);
    hb_sess_event event;
    while(hb_session_next_event(session,&event)){
        if(event.type==HB_SESS_EV_CONNECTED)state->connected=true;
        if(event.type==HB_SESS_EV_EXIT){state->ended=true;state->code=event.code;}
        if(event.type==HB_SESS_EV_ERROR){state->failed=true;snprintf(state->error,sizeof state->error,"%s",event.text2?event.text2:"");fprintf(stderr,"persistent fixture error: %s / %s\n",event.text?event.text:"",event.text2?event.text2:"");}
        if(event.type==HB_SESS_EV_ENDPOINT)snprintf(state->endpoint,sizeof state->endpoint,"%s",event.text?event.text:"");
        if(event.type==HB_SESS_EV_HOSTKEY)hb_session_hostkey_reply(session,false);
        if(event.type==HB_SESS_EV_PERSISTENT){
            if(event.code==1)state->attached++;
            if(event.code==2)state->synced++;
            if(event.code==3)state->stopped++;
            if(event.code==4)state->uninstalled++;
        }
        if(event.sftp&&event.sftp->kind==HB_SFTP_R_CONTROL){snprintf(state->home,sizeof state->home,"%s",event.sftp->message?event.sftp->message:"");state->home_seen=true;}
        hb_sess_event_clear(&event);
    }
}
static bool connected(hb_session *session,Driver *state)
{
    int64_t deadline=hb_now_ms()+20000;
    while(!state->connected&&!state->ended&&!state->failed&&hb_now_ms()<deadline)pump(session,state,10);
    return state->connected;
}
static bool contains(hb_session *session,Driver *state,const char *text,int timeout)
{
    int64_t deadline=hb_now_ms()+timeout;
    do{
        pump(session,state,10);
        hb_vt *vt=hb_session_vt(session);char *screen=vt?hb_vt_get_text(vt,0,0,30,98,false):NULL;
        bool found=screen&&strstr(screen,text);free(screen);if(found)return true;
    }while(!state->ended&&!state->failed&&hb_now_ms()<deadline);
    return false;
}
static void until_end(hb_session *session,Driver *state)
{
    int64_t deadline=hb_now_ms()+15000;
    while(!state->ended&&hb_now_ms()<deadline)pump(session,state,10);
    CHECK(state->ended);
}
int main(int argc,char **argv)
{
    if(argc<2||argc>3||(argc==3&&strcmp(argv[2],"--jump"))){fprintf(stderr,"usage: test_persistent_ssh VERIFIED_BUNDLE [--jump]\n");return 2;}
    hb_core_init();char home[]="/tmp/hbpt-ssh-home-XXXXXX";CHECK(mkdtemp(home)!=NULL);chmod(home,0700);
    hb_sshd fixture={0};snprintf(fixture.extra_cfg,sizeof fixture.extra_cfg,"SetEnv HOME=%s\n",home);
    int status=hb_sshd_start(&fixture);if(status){rmdir(home);return status;}
    hb_sshd jump={0};
    if(argc==3){status=hb_sshd_start(&jump);if(status){hb_sshd_stop(&fixture);rmdir(home);return status;}}
    const char *known[]={fixture.khline,jump.khline};hb_ssh_opts options={0};options.target.host="127.0.0.1";
    options.target.port=fixture.port;options.target.user=fixture.user;options.target.auth=HB_SSH_AUTH_KEY;options.target.privkey=fixture.key;
    options.known_lines=known;options.nknown=argc==3?2:1;options.connect_timeout_s=5;options.keepalive_s=1;
    hb_ssh_hop hop=options.target;
    if(argc==3){hop.port=jump.port;hop.user=jump.user;hop.privkey=jump.key;options.jumps=&hop;options.njumps=1;}
    // Prove confinement before invoking the installer. A server which ignores
    // SetEnv must never make this test install into the real user's HOME.
    hb_session *probe=hb_session_new_sftp(&options);Driver proof={0};CHECK(probe);bool safe=false;
    if(probe&&connected(probe,&proof)){
        CHECK(hb_sftp_control(probe,"printf '%s\\n' \"$HOME\"","{}\n",3000));
        int64_t deadline=hb_now_ms()+5000;
        while(!proof.home_seen&&!proof.ended&&hb_now_ms()<deadline)pump(probe,&proof,10);
        safe=proof.home_seen&&!strcmp(proof.home,home);CHECK(safe);
    }
    if(probe)hb_session_free(probe);
    if(safe){
        hb_persist_opts persistent={.id="fixture-session",.controller="fixture-controller",.create=true,.cache_limit=64*1024*1024,.bundle_directory=argv[1]};
        options.persistent=&persistent;
        // A mismatched restored host must fail before probes, installation or
        // attachment, even if the new SSH host key itself is trusted.
        persistent.expected_endpoint="0000000000000000000000000000000000000000000000000000000000000000";
        hb_session *mismatch=hb_session_new_ssh(&options,31,99,0);Driver denied={0};CHECK(mismatch);
        if(mismatch){CHECK(!connected(mismatch,&denied));CHECK(denied.failed);CHECK(!strcmp(denied.error,"RESTORE_ENDPOINT_CHANGED"));CHECK(!denied.endpoint[0]);CHECK_EQ_INT(denied.attached,0);hb_session_free(mismatch);}
        char untouched[4096];snprintf(untouched,sizeof untouched,"%s/.harbor",home);CHECK(access(untouched,F_OK)!=0);
        persistent.expected_endpoint=proof.endpoint;
        CHECK(strlen(proof.endpoint)==64);
        options.noninteractive=true;
        hb_session *unattended=hb_session_new_ssh(&options,31,99,0);Driver batch={0};CHECK(unattended);
        if(unattended){CHECK(!connected(unattended,&batch));CHECK(batch.failed);CHECK(!strcmp(batch.error,"RESTORE_REQUIRES_EXPLICIT_ACTION"));CHECK_EQ_INT(batch.attached,0);hb_session_free(unattended);}
        CHECK(access(untouched,F_OK)!=0); // unattended restoration never installs
        options.noninteractive=false;
        hb_session *first=hb_session_new_ssh(&options,31,99,1000);Driver a={0};CHECK(first);CHECK(first&&connected(first,&a));
        if(first&&a.connected){
            const char *command="printf 'BEFORE-'; printf 'DETACH\\n'; sleep 1; printf 'AFTER-'; printf 'DETACH\\n'\n";
            hb_session_write(first,command,strlen(command));CHECK(contains(first,&a,"BEFORE-DETACH",5000));
            CHECK_EQ_INT(a.attached,1);CHECK_EQ_INT(a.synced,1);
        }
        if(first)hb_session_free(first); // detach; the hosted process must survive
        persistent.create=false;
        options.noninteractive=true;
        persistent.takeover=true;
        unattended=hb_session_new_ssh(&options,31,99,0);Driver takeover={0};CHECK(unattended);
        if(unattended){CHECK(!connected(unattended,&takeover));CHECK(!strcmp(takeover.error,"RESTORE_REQUIRES_EXPLICIT_ACTION"));CHECK_EQ_INT(takeover.attached,0);hb_session_free(unattended);}
        persistent.takeover=false;
        hb_session *second=hb_session_new_ssh(&options,31,99,1000);Driver b={0};CHECK(second);CHECK(second&&connected(second,&b));
        if(second&&b.connected){
            CHECK(contains(second,&b,"BEFORE-DETACH",5000));CHECK(contains(second,&b,"AFTER-DETACH",5000));
            const char *stress="head -c 16777216 /dev/zero | tr '\\000' x; printf '\\nSTRESS-'; printf 'END\\n'\n";
            hb_session_write(second,stress,strlen(stress));CHECK(contains(second,&b,"STRESS-END",30000));
            // The marker is split in shell input so an echoed command cannot
            // satisfy the assertion before the full 16MiB payload is drained.
            const char *finish="printf '\\nACTUAL-'; printf 'COMPLETE\\n'; exit 7\n";
            hb_session_write(second,finish,strlen(finish));CHECK(contains(second,&b,"ACTUAL-COMPLETE",5000));
            until_end(second,&b);CHECK_EQ_INT(b.code,7);CHECK(!b.failed);
        }
        if(second)hb_session_free(second);
        options.noninteractive=false;
        persistent.operation=HB_PERSIST_STOP;options.persistent=&persistent;
        hb_session *admin=hb_session_new_ssh(&options,31,99,0);Driver stopped={0};CHECK(admin);
        if(admin){until_end(admin,&stopped);CHECK_EQ_INT(stopped.stopped,1);CHECK(!stopped.failed);hb_session_free(admin);}
        char path[4096];snprintf(path,sizeof path,"%s/.harbor/sessions/fixture-session.cache",home);CHECK(access(path,F_OK)!=0);
        persistent.operation=HB_PERSIST_UNINSTALL;
        admin=hb_session_new_ssh(&options,31,99,0);Driver removed={0};CHECK(admin);
        if(admin){until_end(admin,&removed);CHECK_EQ_INT(removed.uninstalled,1);CHECK(!removed.failed);hb_session_free(admin);}
        snprintf(path,sizeof path,"%s/.harbor/bin/harbor-session",home);CHECK(access(path,F_OK)!=0);
    }
    if(argc==3)hb_sshd_stop(&jump);
    hb_sshd_stop(&fixture);
    char cleanup[4096];snprintf(cleanup,sizeof cleanup,"rm -rf %s",home);system(cleanup); // mkdtemp-only path
    printf("persistent-ssh: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
