#include "hb-agent-backend.h"
#include <harbor/agent.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <sys/un.h>
#ifdef __linux__
#include <sys/prctl.h>
#endif
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif

struct HbAgentBackend {
    char *directory,*helper,*socket,*broker_path,*sign_token,*import_token;
    GMutex mutex;
    GCond spawned;gboolean spawn_done;GError *spawn_error;
    GSubprocess *agent,*command;
    GSocketListener *listener;
    GThread *thread;
    GCancellable *cancel;
    int lock_fd;
    gboolean stopped;pid_t daemon_pid;
    HbAgentAuthorize authorize;
    gpointer user_data;
};
static void wipe(char *value)
{
    if(!value)return;
    volatile char *cursor=value;size_t length=strlen(value);
    while(length--)*cursor++=0;
    g_free(value);
}
static gboolean same(const char *left,const char *right)
{
    if(!left||!right||strlen(left)!=strlen(right))return FALSE;
    unsigned char result=0;for(size_t i=0;left[i];i++)result|=(unsigned char)(left[i]^right[i]);return result==0;
}
static pid_t parent_pid(pid_t pid)
{
#ifdef __APPLE__
    int mib[]={CTL_KERN,KERN_PROC,KERN_PROC_PID,pid};struct kinfo_proc info;size_t size=sizeof info;
    return !sysctl(mib,4,&info,&size,NULL,0)&&size?info.kp_eproc.e_ppid:-1;
#else
    char path[64],buffer[4096];g_snprintf(path,sizeof path,"/proc/%ld/stat",(long)pid);
    int fd=open(path,O_RDONLY|O_CLOEXEC);if(fd<0)return -1;
    ssize_t size=read(fd,buffer,sizeof buffer-1);close(fd);if(size<=0)return -1;buffer[size]=0;
    char *end=strrchr(buffer,')'),state;long parent;
    return end&&sscanf(end+1," %c %ld",&state,&parent)==2&&parent>0?(pid_t)parent:-1;
#endif
}
static gboolean peer_matches(GSocket *socket,pid_t expected)
{
    int fd=g_socket_get_fd(socket);pid_t pid=-1;
#ifdef __APPLE__
    uid_t uid;gid_t gid;socklen_t length=sizeof pid;
    if(getpeereid(fd,&uid,&gid)||uid!=geteuid()||getsockopt(fd,SOL_LOCAL,LOCAL_PEERPID,&pid,&length))return FALSE;
#else
    struct ucred peer;socklen_t length=sizeof peer;
    if(getsockopt(fd,SOL_SOCKET,SO_PEERCRED,&peer,&length)||peer.uid!=geteuid())return FALSE;
    pid=peer.pid;
#endif
    return expected>0&&parent_pid(pid)==expected;
}
static gboolean read_bytes(GInputStream *input,void *data,gsize size,GCancellable *cancel)
{gsize count=0;return g_input_stream_read_all(input,data,size,&count,cancel,NULL)&&count==size;}
static void broker_connection(HbAgentBackend *backend,GSocketConnection *connection)
{
    GSocket *socket=g_socket_connection_get_socket(connection);g_socket_set_timeout(socket,3);
    GInputStream *input=g_io_stream_get_input_stream(G_IO_STREAM(connection));
    unsigned char header[10];char *token=NULL,*prompt=NULL,*reply=NULL;gboolean signing=FALSE;
    if(!read_bytes(input,header,sizeof header,backend->cancel)||memcmp(header,"HBA1",4))return;
    guint token_length=(guint)header[4]<<8|header[5];
    guint prompt_length=(guint)header[6]<<24|(guint)header[7]<<16|(guint)header[8]<<8|header[9];
    if(!token_length||token_length>HB_AGENT_TOKEN_MAX||prompt_length>HB_AGENT_PROMPT_MAX)return;
    token=g_malloc0(token_length+1);prompt=g_malloc0(prompt_length+1);
    if(!read_bytes(input,token,token_length,backend->cancel)||!read_bytes(input,prompt,prompt_length,backend->cancel)||
       memchr(token,0,token_length)||memchr(prompt,0,prompt_length)||!g_utf8_validate(prompt,prompt_length,NULL))goto done;
    g_mutex_lock(&backend->mutex);
    GSubprocess *process=NULL;
    if(same(token,backend->sign_token)){process=backend->agent;signing=TRUE;}
    else if(same(token,backend->import_token))process=backend->command;
    const char *identifier=process?g_subprocess_get_identifier(process):NULL;
    pid_t expected=signing?backend->daemon_pid:identifier?(pid_t)g_ascii_strtoll(identifier,NULL,10):-1;
    gboolean authorized=!backend->stopped&&peer_matches(socket,expected);
    g_mutex_unlock(&backend->mutex);
    if(authorized)g_socket_set_timeout(socket,90);
    if(authorized&&backend->authorize)reply=backend->authorize(token,prompt,signing,backend->cancel,backend->user_data);
    if(g_cancellable_is_cancelled(backend->cancel)){wipe(reply);reply=NULL;}
    size_t length=reply?strlen(reply):0;
    guint32 wire=reply&&length<=HB_AGENT_REPLY_MAX?(guint32)length:G_MAXUINT32;
    unsigned char response[8]={'H','B','R','1',wire>>24,wire>>16,wire>>8,wire};
    GOutputStream *output=g_io_stream_get_output_stream(G_IO_STREAM(connection));gsize written;
    if(g_output_stream_write_all(output,response,sizeof response,&written,backend->cancel,NULL)&&wire!=G_MAXUINT32)
        g_output_stream_write_all(output,reply,length,&written,backend->cancel,NULL);
done:
    wipe(reply);wipe(token);g_free(prompt);
}
static GSubprocessLauncher *launcher(HbAgentBackend *,const char *,GSubprocessFlags);
static gpointer broker_thread(gpointer data)
{
    HbAgentBackend *backend=data;
    // OpenSSH may be setgid, clearing PDEATHSIG during exec. A headless
    // supervisor instead watches a pipe held only by this process.
    GSubprocessLauncher *spawn=launcher(backend,backend->sign_token,G_SUBPROCESS_FLAGS_STDIN_PIPE|G_SUBPROCESS_FLAGS_STDOUT_PIPE|G_SUBPROCESS_FLAGS_STDERR_SILENCE);
    g_mutex_lock(&backend->mutex);
    if(!backend->stopped)backend->agent=g_subprocess_launcher_spawn(spawn,&backend->spawn_error,backend->helper,"--agent-supervise",backend->socket,NULL);
    else g_set_error_literal(&backend->spawn_error,G_IO_ERROR,G_IO_ERROR_CANCELLED,"Agent start cancelled");
    g_mutex_unlock(&backend->mutex);g_object_unref(spawn);
    pid_t daemon=-1;
    if(backend->agent){
        char line[32]={0};guint index=0;GInputStream *output=g_subprocess_get_stdout_pipe(backend->agent);
        while(index<sizeof line-1&&read_bytes(output,line+index,1,backend->cancel)){
            if(line[index++]=='\n'){daemon=(pid_t)g_ascii_strtoll(line,NULL,10);break;}
        }
    }
    g_mutex_lock(&backend->mutex);backend->daemon_pid=daemon;
    if(daemon<=0&&!backend->spawn_error)g_set_error_literal(&backend->spawn_error,G_IO_ERROR,G_IO_ERROR_FAILED,"Agent supervisor failed");
    backend->spawn_done=TRUE;g_cond_signal(&backend->spawned);g_mutex_unlock(&backend->mutex);
    while(!g_cancellable_is_cancelled(backend->cancel)){
        GSocketConnection *connection=g_socket_listener_accept(backend->listener,NULL,backend->cancel,NULL);
        if(!connection)break;
        broker_connection(backend,connection);
        g_io_stream_close(G_IO_STREAM(connection),NULL,NULL);g_object_unref(connection);
    }
    g_mutex_lock(&backend->mutex);
    if(backend->agent)g_output_stream_close(g_subprocess_get_stdin_pipe(backend->agent),NULL,NULL);
    g_mutex_unlock(&backend->mutex);
    return NULL;
}
#ifdef __linux__
static void child_owner(gpointer data)
{
    // Exec children cannot retain signing keys after an abnormal GUI exit.
    if(prctl(PR_SET_PDEATHSIG,SIGTERM)||getppid()!=(pid_t)GPOINTER_TO_INT(data))_exit(125);
}
#endif
static GSubprocessLauncher *launcher(HbAgentBackend *backend,const char *token,GSubprocessFlags flags)
{
    GSubprocessLauncher *value=g_subprocess_launcher_new(flags);
#ifdef __linux__
    if(!(flags&G_SUBPROCESS_FLAGS_STDOUT_PIPE))g_subprocess_launcher_set_child_setup(value,child_owner,GINT_TO_POINTER(getpid()),NULL);
#endif
    g_subprocess_launcher_setenv(value,"SSH_AUTH_SOCK",backend->socket,TRUE);
    g_subprocess_launcher_setenv(value,"SSH_ASKPASS",backend->helper,TRUE);
    g_subprocess_launcher_setenv(value,"SSH_ASKPASS_REQUIRE","force",TRUE);
    g_subprocess_launcher_setenv(value,"DISPLAY","harbor",TRUE);
    g_subprocess_launcher_setenv(value,"LC_ALL","C",TRUE);
    g_subprocess_launcher_setenv(value,"HARBOR_AGENT_ASKPASS","1",TRUE);
    g_subprocess_launcher_setenv(value,"HARBOR_AGENT_BROKER",backend->broker_path,TRUE);
    g_subprocess_launcher_setenv(value,"HARBOR_AGENT_TOKEN",token,TRUE);
    return value;
}
HbAgentBackend *hb_agent_backend_new(const char *directory,const char *helper,HbAgentAuthorize authorize,gpointer data)
{
    HbAgentBackend *value=g_new0(HbAgentBackend,1);g_mutex_init(&value->mutex);g_cond_init(&value->spawned);value->lock_fd=-1;
    value->directory=g_strdup(directory);value->helper=g_strdup(helper);
    value->socket=g_build_filename(directory,"agent.sock",NULL);value->broker_path=g_build_filename(directory,"askpass.sock",NULL);
    value->cancel=g_cancellable_new();value->authorize=authorize;value->user_data=data;return value;
}
static gboolean fail(GError **error,int value,const char *message)
{g_set_error_literal(error,G_IO_ERROR,g_io_error_from_errno(value),message);return FALSE;}
gboolean hb_agent_backend_start(HbAgentBackend *backend,const char *token,GError **error)
{
    if(!token||!*token||strlen(token)>HB_AGENT_TOKEN_MAX||g_cancellable_is_cancelled(backend->cancel)||backend->agent)
        return fail(error,EINVAL,"Invalid agent start");
    if(mkdir(backend->directory,0700)&&errno!=EEXIST)return fail(error,errno,"Cannot create agent directory");
    struct stat info;
    if(lstat(backend->directory,&info)||!S_ISDIR(info.st_mode)||info.st_uid!=geteuid()||(info.st_mode&0077))
        return fail(error,EACCES,"Unsafe agent directory");
    char *path=g_build_filename(backend->directory,"lock",NULL);
    int descriptor=open(path,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0600);g_free(path);
    if(descriptor<0)return fail(error,errno,"Cannot open agent lock");
    if(fstat(descriptor,&info)||!S_ISREG(info.st_mode)||info.st_uid!=geteuid()||info.st_nlink!=1||(info.st_mode&0077)||flock(descriptor,LOCK_EX|LOCK_NB)){
        close(descriptor);return fail(error,EBUSY,"Agent directory is already owned or unsafe");
    }
    g_mutex_lock(&backend->mutex);
    if(backend->stopped){g_mutex_unlock(&backend->mutex);close(descriptor);return fail(error,ECANCELED,"Agent start cancelled");}
    backend->lock_fd=descriptor;backend->sign_token=g_strdup(token);g_mutex_unlock(&backend->mutex);
    unlink(backend->socket);unlink(backend->broker_path);
    backend->listener=g_socket_listener_new();
    GSocketAddress *address=g_unix_socket_address_new(backend->broker_path);
    gboolean added=g_socket_listener_add_address(backend->listener,address,G_SOCKET_TYPE_STREAM,G_SOCKET_PROTOCOL_DEFAULT,NULL,NULL,error);
    g_object_unref(address);if(!added)goto bad;
    chmod(backend->broker_path,0600);backend->thread=g_thread_new("harbor-agent",broker_thread,backend);
    g_mutex_lock(&backend->mutex);
    while(!backend->spawn_done)g_cond_wait(&backend->spawned,&backend->mutex);
    gboolean running=backend->agent!=NULL&&backend->daemon_pid>0;
    if(backend->spawn_error)g_propagate_error(error,g_steal_pointer(&backend->spawn_error));
    g_mutex_unlock(&backend->mutex);if(!running)goto bad;
    for(int i=0;i<300;i++){
        GSocketClient *client=g_socket_client_new();g_socket_client_set_timeout(client,1);
        GSocketAddress *socket_address=g_unix_socket_address_new(backend->socket);
        GSocketConnection *connection=g_socket_client_connect(client,G_SOCKET_CONNECTABLE(socket_address),backend->cancel,NULL);
        g_object_unref(socket_address);g_object_unref(client);
        if(connection){g_io_stream_close(G_IO_STREAM(connection),NULL,NULL);g_object_unref(connection);chmod(backend->socket,0600);return TRUE;}
        if(g_cancellable_is_cancelled(backend->cancel))break;
        g_usleep(10000);
    }
    fail(error,ECONNREFUSED,"OpenSSH agent did not start");
bad:
    hb_agent_backend_stop(backend);return FALSE;
}
static void secret_free(gpointer data) { wipe(data); }
static gboolean command(HbAgentBackend *backend,const char *key,gboolean confirmation,const char *token,GError **error)
{
    GSubprocessLauncher *spawn=launcher(backend,token,G_SUBPROCESS_FLAGS_STDIN_PIPE|G_SUBPROCESS_FLAGS_STDOUT_SILENCE|G_SUBPROCESS_FLAGS_STDERR_SILENCE);
    const char *argv[]={"/usr/bin/ssh-add",key?(confirmation?"-c":"-"):"-D",key&&confirmation?"-":NULL,NULL};
    g_mutex_lock(&backend->mutex);
    if(backend->stopped||!backend->agent||backend->command){g_mutex_unlock(&backend->mutex);g_object_unref(spawn);return fail(error,ENOTCONN,"Agent unavailable");}
    GSubprocess *process=g_subprocess_launcher_spawnv(spawn,argv,error);backend->command=process;
    backend->import_token=g_strdup(token);g_mutex_unlock(&backend->mutex);g_object_unref(spawn);
    if(!process){g_mutex_lock(&backend->mutex);wipe(backend->import_token);backend->import_token=NULL;g_mutex_unlock(&backend->mutex);return FALSE;}
    char *copy=key?g_strdup(key):NULL;
    GBytes *input=copy?g_bytes_new_with_free_func(copy,strlen(copy),secret_free,copy):g_bytes_new_static("",0);
    gboolean result=g_subprocess_communicate(process,input,backend->cancel,NULL,NULL,error);
    if(input)g_bytes_unref(input);
    if(result)result=g_subprocess_get_successful(process);
    if(!result&&error&&!*error)fail(error,EACCES,"OpenSSH refused the selected key");
    g_mutex_lock(&backend->mutex);backend->command=NULL;wipe(backend->import_token);backend->import_token=NULL;g_mutex_unlock(&backend->mutex);
    g_object_unref(process);return result;
}
gboolean hb_agent_backend_add(HbAgentBackend *backend,const char *key,gboolean confirmation,const char *token,GError **error)
{
    if(!key||!*key||strlen(key)>1024*1024||!token||!*token||strlen(token)>HB_AGENT_TOKEN_MAX)return fail(error,EINVAL,"Invalid agent import");
    return command(backend,key,confirmation,token,error);
}
gboolean hb_agent_backend_remove_all(HbAgentBackend *backend,GError **error) { return command(backend,NULL,FALSE,"",error); }
const char *hb_agent_backend_socket(HbAgentBackend *backend) { return backend->socket; }
void hb_agent_backend_cancel(HbAgentBackend *backend)
{
    g_mutex_lock(&backend->mutex);backend->stopped=TRUE;
    if(backend->command)g_subprocess_force_exit(backend->command);
    if(backend->agent)g_output_stream_close(g_subprocess_get_stdin_pipe(backend->agent),NULL,NULL);
    if(backend->lock_fd>=0){unlink(backend->socket);unlink(backend->broker_path);}
    g_mutex_unlock(&backend->mutex);
    g_cancellable_cancel(backend->cancel);
}
void hb_agent_backend_stop(HbAgentBackend *backend)
{
    hb_agent_backend_cancel(backend);
    if(backend->listener)g_socket_listener_close(backend->listener);
    if(backend->thread){g_thread_join(backend->thread);backend->thread=NULL;}
    if(backend->agent){g_subprocess_wait(backend->agent,NULL,NULL);g_clear_object(&backend->agent);}
    if(backend->lock_fd>=0){unlink(backend->socket);unlink(backend->broker_path);close(backend->lock_fd);backend->lock_fd=-1;}
}
void hb_agent_backend_free(HbAgentBackend *backend)
{
    if(!backend)return;
    hb_agent_backend_stop(backend);g_clear_object(&backend->listener);g_clear_object(&backend->cancel);
    g_free(backend->directory);g_free(backend->helper);g_free(backend->socket);g_free(backend->broker_path);
    wipe(backend->sign_token);wipe(backend->import_token);g_mutex_clear(&backend->mutex);g_cond_clear(&backend->spawned);g_clear_error(&backend->spawn_error);g_free(backend);
}
