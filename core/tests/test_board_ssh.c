#include "test.h"
#include "sshd_fixture.h"
#include <harbor/ssh.h>
#include <arpa/inet.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

static bool screen(hb_session *s, const char *pattern)
{
    int64_t until = hb_now_ms() + 6000;
    do {
        struct pollfd p = { .fd=hb_session_event_fd(s), .events=POLLIN };
        poll(&p,1,20);
        hb_sess_event e;
        while (hb_session_next_event(s,&e)) {
            if (e.type == HB_SESS_EV_HOSTKEY) hb_session_hostkey_reply(s,false);
            hb_sess_event_clear(&e);
        }
        char *text = hb_vt_get_text(hb_session_vt(s),0,0,23,100,false);
        bool found = text && strstr(text,pattern);
        free(text);
        if (found) return true;
    } while (hb_session_alive(s) && hb_now_ms() < until);
    return false;
}

static bool receive(int fd, void *data, size_t len)
{
    int64_t until = hb_now_ms() + 5000;
    while (len && hb_now_ms() < until) {
        struct pollfd p = { .fd=fd,.events=POLLIN };
        if (poll(&p,1,50) <= 0) continue;
        ssize_t n = read(fd,data,len);
        if (n <= 0) return false;
        data = (char *)data+n;
        len -= n;
    }
    return len == 0;
}

static bool frame(int fd, char *text, size_t cap)
{
    uint32_t len;
    if (!receive(fd,&len,sizeof len)) return false;
    len = ntohl(len);
    if (!len || len >= cap || !receive(fd,text,len)) return false;
    text[len] = 0;
    return true;
}

static bool transmit(int fd, const char *data, size_t len)
{
    int64_t until = hb_now_ms()+5000;
    while (len && hb_now_ms()<until) {
        struct pollfd p = { .fd=fd,.events=POLLOUT };
        if (poll(&p,1,50)<=0) continue;
        ssize_t n=write(fd,data,len);
        if (n<=0) return false;
        data+=n;
        len-=n;
    }
    return !len;
}

static void check_eof(int fd)
{
    struct pollfd p = { .fd=fd,.events=POLLIN };
    char byte;
    CHECK(poll(&p,1,4000)>0);
    CHECK(read(fd,&byte,1)==0);
    close(fd);
}

int main(int argc, char **argv)
{
    if (argc != 2) return 2;
    signal(SIGPIPE,SIG_IGN);
    hb_core_init();
    char home[]="/tmp/hbboard-XXXXXX";
    if (!mkdtemp(home)) return 1;
    hb_sshd fixture={0};
    snprintf(fixture.extra_cfg,sizeof fixture.extra_cfg,"SetEnv HOME=%s\n",home);
    int status=hb_sshd_start(&fixture);
    if (status) { rmdir(home); return status; }
    const char *known[]={fixture.khline};
    hb_ssh_opts opts={0};
    opts.target.host="127.0.0.1";
    opts.target.port=fixture.port;
    opts.target.user=fixture.user;
    opts.target.auth=HB_SSH_AUTH_KEY;
    opts.target.privkey=fixture.key;
    opts.known_lines=known;
    opts.nknown=1;
    opts.keepalive_s=1;
    opts.command="printf '%s\\n' \"$HOME\"; exec /bin/sh";
    hb_session *s=hb_session_new_ssh(&opts,24,100,0);
    char base[256],lib[256],dir[256],script[256],absolute[4096];
    snprintf(base,sizeof base,"%s/.local",home);
    snprintf(lib,sizeof lib,"%s/.local/lib",home);
    snprintf(dir,sizeof dir,"%s/.local/lib/harbor",home);
    snprintf(script,sizeof script,"%s/.local/lib/harbor/harbor_board.py",home);
    bool safe=s && screen(s,home);
    CHECK(safe);
    if (!safe) goto done;
    int missing = hb_ssh_board_open(s);
    CHECK(missing>=0);
    if (missing>=0) check_eof(missing);
    CHECK(mkdir(base,0700)==0);
    CHECK(mkdir(lib,0700)==0);
    CHECK(mkdir(dir,0700)==0);
    CHECK(realpath(argv[1],absolute) && symlink(absolute,script)==0);
    for (int i=0; i<2; i++) {
        int fd=-1;
        for (int retry=0; retry<200 && fd<0; retry++) {
            fd=hb_ssh_board_open(s);
            if (fd<0) usleep(10000);
        }
        CHECK(fd>=0);
        if (fd<0) break;
        CHECK(hb_ssh_board_open(s)<0);
        char hello[1024];
        bool ready=frame(fd,hello,sizeof hello);
        CHECK(ready);
        if (!ready) { close(fd); break; }
        CHECK(strstr(hello,home)!=NULL);
        const char *command="python3 -I \"$HOME/.local/lib/harbor/harbor_board.py\" --socket \"$HOME\"/.hb-*/board hello | tail -c 24\n";
        hb_session_write(s,command,strlen(command));
        CHECK(frame(fd,hello,sizeof hello) && strstr(hello,"\"hello\""));
        size_t padding = i ? 262144 : 0;
        char *reply=malloc(128+padding);
        CHECK(reply!=NULL);
        if (!reply) { close(fd); break; }
        memset(reply+4,' ',padding);
        int size=padding+snprintf(reply+4+padding,124,"{\"ok\":true,\"index\":\"round%d\"}",i);
        uint32_t net=htonl(size);
        memcpy(reply,&net,4);
        CHECK(transmit(fd,reply,size+4));
        free(reply);
        CHECK(screen(s,i ? "round1" : "round0"));
        close(fd);
    }
    hb_session_write(s,"echo PTY-$((6*7))\n",strlen("echo PTY-$((6*7))\n"));
    CHECK(screen(s,"PTY-42"));
    int last = hb_ssh_board_open(s);
    CHECK(last>=0);
    if (last>=0) {
        char hello[1024];
        CHECK(frame(last,hello,sizeof hello));
        hb_session_close(s);
        check_eof(last);
    }
done:
    if (s) hb_session_free(s);
    hb_sshd_stop(&fixture);
    unlink(script);
    rmdir(dir);
    rmdir(lib);
    rmdir(base);
    rmdir(home);
    TEST_RETURN();
}
