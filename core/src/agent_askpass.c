#include "harbor/agent.h"
#include "sockutil.h"
#include <arpa/inet.h>
#include <limits.h>
#include <poll.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
static int64_t milliseconds(void)
{
    struct timespec value;if(clock_gettime(CLOCK_MONOTONIC,&value))return 0;
    return (int64_t)value.tv_sec*1000+value.tv_nsec/1000000;
}
static void clear(void *value,size_t length)
{volatile unsigned char *cursor=value;while(length--)*cursor++=0;}
static bool transfer(int fd,void *bytes,size_t length,bool write,int64_t deadline)
{
    size_t offset=0;
    while(offset<length){
        int64_t remaining=deadline-milliseconds();if(remaining<=0)return false;
        struct pollfd item={.fd=fd,.events=write?POLLOUT:POLLIN};
        int ready=poll(&item,1,remaining>1000?1000:(int)remaining);
        if(ready<0&&errno==EINTR)continue;
        if(ready<0)return false;
        if(!ready)continue;
        ssize_t n=write?send(fd,(char *)bytes+offset,length-offset,HB_MSG_NOSIGNAL):recv(fd,(char *)bytes+offset,length-offset,0);
        if(n<0&&(errno==EINTR||errno==EAGAIN||errno==EWOULDBLOCK))continue;
        if(n<=0)return false;
        offset+=(size_t)n;
    }
    return true;
}
int hb_agent_askpass(const char *prompt)
{
    const char *path=getenv("HARBOR_AGENT_BROKER"),*token=getenv("HARBOR_AGENT_TOKEN");
    if(!path||!token||!prompt||!*token||strlen(token)>HB_AGENT_TOKEN_MAX||strlen(prompt)>HB_AGENT_PROMPT_MAX)return 1;
    struct sockaddr_un address={.sun_family=AF_UNIX};
    if(strlen(path)>=sizeof address.sun_path)return 1;
    memcpy(address.sun_path,path,strlen(path)+1);
    int fd=hb__socket(AF_UNIX,SOCK_STREAM|HB_SOCK_CLOEXEC|HB_SOCK_NONBLOCK,0);if(fd<0)return 1;
    int result=1;char *reply=NULL;size_t reply_length=0;
    int64_t deadline=milliseconds()+90000;
    if(connect(fd,(struct sockaddr *)&address,sizeof address)<0){
        if(errno!=EINPROGRESS&&errno!=EAGAIN)goto done;
        struct pollfd item={.fd=fd,.events=POLLOUT};
        if(poll(&item,1,3000)<=0)goto done;
        int error=0;socklen_t size=sizeof error;
        if(getsockopt(fd,SOL_SOCKET,SO_ERROR,&error,&size)||error)goto done;
    }
#ifdef __APPLE__
    uid_t uid;gid_t gid;if(getpeereid(fd,&uid,&gid)||uid!=geteuid())goto done;
#else
    struct ucred peer;socklen_t peer_size=sizeof peer;
    if(getsockopt(fd,SOL_SOCKET,SO_PEERCRED,&peer,&peer_size)||peer.uid!=geteuid())goto done;
#endif
    unsigned char header[10]={'H','B','A','1'};
    uint16_t token_length=htons((uint16_t)strlen(token));uint32_t prompt_length=htonl((uint32_t)strlen(prompt));
    memcpy(header+4,&token_length,2);memcpy(header+6,&prompt_length,4);
    if(!transfer(fd,header,sizeof header,true,deadline)||!transfer(fd,(void *)token,strlen(token),true,deadline)||
       !transfer(fd,(void *)prompt,strlen(prompt),true,deadline))goto done;
    unsigned char response[8];if(!transfer(fd,response,sizeof response,false,deadline)||memcmp(response,"HBR1",4))goto done;
    uint32_t length;memcpy(&length,response+4,4);reply_length=ntohl(length);
    if(reply_length>HB_AGENT_REPLY_MAX)goto done;
    reply=calloc(reply_length+1,1);if(!reply)goto done;
    if(!transfer(fd,reply,reply_length,false,deadline)||memchr(reply,0,reply_length))goto done;
    if(fwrite(reply,1,reply_length,stdout)!=reply_length||fputc('\n',stdout)==EOF||fflush(stdout))goto done;
    result=0;
done:
    if(reply){clear(reply,reply_length);free(reply);}close(fd);return result;
}

/* A separate, single-threaded owner watches a pipe held only by Harbor.
 * OpenSSH is setgid on some distributions, which clears PR_SET_PDEATHSIG on
 * exec. A pipe supervisor also avoids binding lifetime to a short-lived worker
 * thread. Its child stays unreaped until it exits, so no recycled PID is killed. */
#include <signal.h>
#include <sys/wait.h>
#include <fcntl.h>
int hb_agent_supervise(const char *socket_path)
{
    if(!socket_path||!*socket_path||strlen(socket_path)>=sizeof(((struct sockaddr_un *)0)->sun_path))return 1;
    pid_t daemon=fork();if(daemon<0)return 1;
    if(!daemon){
        int null_fd=open("/dev/null",O_RDWR);
        if(null_fd<0)_exit(125);
        for(int i=0;i<3;i++)if(dup2(null_fd,i)<0)_exit(125);
        if(null_fd>2)close(null_fd);
        execl("/usr/bin/ssh-agent","ssh-agent","-D","-a",socket_path,(char *)NULL);_exit(127);
    }
    char identity[32];int length=snprintf(identity,sizeof identity,"%ld\n",(long)daemon);
    bool owned=write(STDOUT_FILENO,identity,(size_t)length)==length;
    int status=0;
    while(owned){
        pid_t ended=waitpid(daemon,&status,WNOHANG);
        if(ended==daemon)return WIFEXITED(status)?WEXITSTATUS(status):1;
        if(ended<0&&errno!=EINTR)return 1;
        struct pollfd input={.fd=STDIN_FILENO,.events=POLLIN};int ready=poll(&input,1,100);
        if(ready<0&&errno==EINTR)continue;
        if(ready<0)break;
        if(ready){char byte;ssize_t count=read(STDIN_FILENO,&byte,1);if(count<=0)break;}
    }
    kill(daemon,SIGTERM);
    for(int i=0;i<20;i++){
        pid_t ended=waitpid(daemon,&status,WNOHANG);if(ended==daemon)return 0;
        if(ended<0&&errno!=EINTR)return 1;
        struct timespec pause={.tv_nsec=10000000};nanosleep(&pause,NULL);
    }
    kill(daemon,SIGKILL);while(waitpid(daemon,&status,0)<0&&errno==EINTR){}
    return 0;
}
