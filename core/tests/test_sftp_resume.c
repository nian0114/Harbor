/* Production SFTP engine with a deterministic filesystem-backed SFTP peer.
 * Only the libssh2 SFTP boundary is replaced. This exercises EAGAIN state,
 * control ownership, actual file bytes, pause/abort cleanup and atomic commit
 * without relying on a system account/sshd in the tool host. */
#include "test.h"
#define hb__sftp_eng_bind fixture_hb__sftp_eng_bind
#define hb__sftp_eng_free fixture_hb__sftp_eng_free
#define hb__sftp_eng_new fixture_hb__sftp_eng_new
#define hb__sftp_name_ok fixture_hb__sftp_name_ok
#define hb__sftp_normpath fixture_hb__sftp_normpath
#define hb__sftp_path_under fixture_hb__sftp_path_under
#define hb__sftp_run fixture_hb__sftp_run
#define hb_sftp_cancel fixture_hb_sftp_cancel
#define hb_sftp_control fixture_hb_sftp_control
#define hb_sftp_chmod fixture_hb_sftp_chmod
#define hb_sftp_download fixture_hb_sftp_download
#define hb_sftp_download_resumable fixture_hb_sftp_download_resumable
#define hb_sftp_list fixture_hb_sftp_list
#define hb_sftp_mkdir fixture_hb_sftp_mkdir
#define hb_sftp_pause fixture_hb_sftp_pause
#define hb_sftp_realpath fixture_hb_sftp_realpath
#define hb_sftp_read fixture_hb_sftp_read
#define hb_sftp_remove fixture_hb_sftp_remove
#define hb_sftp_rename fixture_hb_sftp_rename
#define hb_sftp_result_free fixture_hb_sftp_result_free
#define hb_sftp_set_concurrency fixture_hb_sftp_set_concurrency
#define hb_sftp_stat fixture_hb_sftp_stat
#define hb_sftp_upload fixture_hb_sftp_upload
#define hb_sftp_upload_resumable fixture_hb_sftp_upload_resumable
#define libssh2_sftp_close_handle fixture_libssh2_sftp_close_handle
#define libssh2_sftp_fstat_ex fixture_libssh2_sftp_fstat_ex
#define libssh2_sftp_get_channel fixture_libssh2_sftp_get_channel
#define libssh2_sftp_init fixture_libssh2_sftp_init
#define libssh2_sftp_last_error fixture_libssh2_sftp_last_error
#define libssh2_sftp_mkdir_ex fixture_libssh2_sftp_mkdir_ex
#define libssh2_sftp_open_ex fixture_libssh2_sftp_open_ex
#define libssh2_sftp_read fixture_libssh2_sftp_read
#define libssh2_sftp_readdir_ex fixture_libssh2_sftp_readdir_ex
#define libssh2_sftp_rename_ex fixture_libssh2_sftp_rename_ex
#define libssh2_sftp_rmdir_ex fixture_libssh2_sftp_rmdir_ex
#define libssh2_sftp_seek64 fixture_libssh2_sftp_seek64
#define libssh2_sftp_shutdown fixture_libssh2_sftp_shutdown
#define libssh2_sftp_stat_ex fixture_libssh2_sftp_stat_ex
#define libssh2_sftp_symlink_ex fixture_libssh2_sftp_symlink_ex
#define libssh2_sftp_unlink_ex fixture_libssh2_sftp_unlink_ex
#define libssh2_sftp_write fixture_libssh2_sftp_write
#define libssh2_sftp_posix_rename_ex fixture_libssh2_sftp_posix_rename_ex
#define libssh2_session_last_errno fixture_libssh2_session_last_errno
#include "../src/sftp.c"
#include <assert.h>
typedef struct fake_handle fake_handle;
typedef struct { unsigned long error;fake_handle *handles;int id; } fake_sf;
struct fake_handle { fake_handle *next;fake_sf *sf;int fd;DIR *directory; };
static int wire_error,next_channel;
static _Atomic int delay_io,fail_io,open_again;
static _Atomic unsigned long long wire_read,wire_write;
static int protocol_error(fake_sf *sf,int error)
{
    wire_error=LIBSSH2_ERROR_SFTP_PROTOCOL;
    sf->error=error==ENOENT?LIBSSH2_FX_NO_SUCH_FILE:error==EACCES?LIBSSH2_FX_PERMISSION_DENIED:error==EEXIST?LIBSSH2_FX_FILE_ALREADY_EXISTS:LIBSSH2_FX_FAILURE;return -1;
}
int fixture_libssh2_session_last_errno(LIBSSH2_SESSION *s){(void)s;return wire_error;}
static void attrs(LIBSSH2_SFTP_ATTRIBUTES *a,const struct stat *st)
{
    *a=(LIBSSH2_SFTP_ATTRIBUTES){.flags=LIBSSH2_SFTP_ATTR_SIZE|LIBSSH2_SFTP_ATTR_PERMISSIONS|LIBSSH2_SFTP_ATTR_ACMODTIME|LIBSSH2_SFTP_ATTR_UIDGID,
        .filesize=(libssh2_uint64_t)st->st_size,.permissions=(unsigned long)st->st_mode,.mtime=(unsigned long)st->st_mtime,.atime=(unsigned long)st->st_atime,.uid=st->st_uid,.gid=st->st_gid};
}
LIBSSH2_SFTP *fixture_libssh2_sftp_init(LIBSSH2_SESSION *s){(void)s;fake_sf *sf=calloc(1,sizeof *sf);sf->id=++next_channel;return (LIBSSH2_SFTP *)sf;}
int fixture_libssh2_sftp_shutdown(LIBSSH2_SFTP *context)
{
    fake_sf *sf=(fake_sf *)context;
    while(sf->handles){fake_handle *h=sf->handles;sf->handles=h->next;if(h->fd>=0)close(h->fd);if(h->directory)closedir(h->directory);free(h);}free(sf);return 0;
}
LIBSSH2_CHANNEL *fixture_libssh2_sftp_get_channel(LIBSSH2_SFTP *sf){(void)sf;return NULL;}
unsigned long fixture_libssh2_sftp_last_error(LIBSSH2_SFTP *sf){return ((fake_sf *)sf)->error;}
LIBSSH2_SFTP_HANDLE *fixture_libssh2_sftp_open_ex(LIBSSH2_SFTP *context,const char *path,unsigned int length,unsigned long flags,long mode,int type)
{
    (void)length;fake_sf *sf=(fake_sf *)context;
    if(atomic_exchange(&open_again,0)){wire_error=LIBSSH2_ERROR_EAGAIN;return NULL;}
    fake_handle *h=calloc(1,sizeof *h);h->fd=-1;h->sf=sf;
    if(type==LIBSSH2_SFTP_OPENDIR){h->directory=opendir(path);if(!h->directory){protocol_error(sf,errno);free(h);return NULL;}}
    else {
        int local=(flags&LIBSSH2_FXF_WRITE)?((flags&LIBSSH2_FXF_READ)?O_RDWR:O_WRONLY):O_RDONLY;
        if(flags&LIBSSH2_FXF_CREAT)local|=O_CREAT;if(flags&LIBSSH2_FXF_TRUNC)local|=O_TRUNC;if(flags&LIBSSH2_FXF_EXCL)local|=O_EXCL;
        h->fd=open(path,local,(mode_t)mode);if(h->fd<0){protocol_error(sf,errno);free(h);return NULL;}
    }
    h->next=sf->handles;sf->handles=h;wire_error=0;return (LIBSSH2_SFTP_HANDLE *)h;
}
int fixture_libssh2_sftp_close_handle(LIBSSH2_SFTP_HANDLE *context)
{
    fake_handle *h=(fake_handle *)context;fake_handle **p=&h->sf->handles;while(*p&&*p!=h)p=&(*p)->next;if(*p)*p=h->next;
    if(h->fd>=0)close(h->fd);if(h->directory)closedir(h->directory);free(h);return 0;
}
void fixture_libssh2_sftp_seek64(LIBSSH2_SFTP_HANDLE *context,libssh2_uint64_t offset){fake_handle *h=(fake_handle *)context;lseek(h->fd,(off_t)offset,SEEK_SET);}
ssize_t fixture_libssh2_sftp_read(LIBSSH2_SFTP_HANDLE *context,char *buffer,size_t size)
{
    if(atomic_load(&fail_io)){wire_error=LIBSSH2_ERROR_SOCKET_RECV;return wire_error;}
    if(atomic_load(&delay_io))usleep(1000);if(size>65536)size=65536;
    fake_handle *h=(fake_handle *)context;ssize_t n=read(h->fd,buffer,size);if(n<0)return protocol_error(h->sf,errno);atomic_fetch_add(&wire_read,n);return n;
}
ssize_t fixture_libssh2_sftp_write(LIBSSH2_SFTP_HANDLE *context,const char *buffer,size_t size)
{
    if(atomic_load(&fail_io)){wire_error=LIBSSH2_ERROR_SOCKET_SEND;return wire_error;}
    if(atomic_load(&delay_io))usleep(1000);if(size>65536)size=65536;
    fake_handle *h=(fake_handle *)context;ssize_t n=write(h->fd,buffer,size);if(n<0)return protocol_error(h->sf,errno);atomic_fetch_add(&wire_write,n);return n;
}
int fixture_libssh2_sftp_fstat_ex(LIBSSH2_SFTP_HANDLE *context,LIBSSH2_SFTP_ATTRIBUTES *a,int set)
{
    fake_handle *h=(fake_handle *)context;struct stat st;if(set){if(a->flags&LIBSSH2_SFTP_ATTR_PERMISSIONS)return fchmod(h->fd,(mode_t)a->permissions);return 0;}
    if(fstat(h->fd,&st))return protocol_error(h->sf,errno);attrs(a,&st);return 0;
}
int fixture_libssh2_sftp_stat_ex(LIBSSH2_SFTP *context,const char *path,unsigned int length,int type,LIBSSH2_SFTP_ATTRIBUTES *a)
{
    (void)length;fake_sf *sf=(fake_sf *)context;struct stat st;
    if(type==LIBSSH2_SFTP_SETSTAT){if(a->flags&LIBSSH2_SFTP_ATTR_PERMISSIONS)if(chmod(path,(mode_t)a->permissions))return protocol_error(sf,errno);return 0;}
    int result=type==LIBSSH2_SFTP_LSTAT?lstat(path,&st):stat(path,&st);if(result)return protocol_error(sf,errno);attrs(a,&st);return 0;
}
int fixture_libssh2_sftp_rename_ex(LIBSSH2_SFTP *sf,const char *from,unsigned int flen,const char *to,unsigned int tlen,long flags)
{
    (void)flen;(void)tlen;(void)flags;if(rename(from,to))return protocol_error((fake_sf *)sf,errno);return 0;
}
int fixture_libssh2_sftp_posix_rename_ex(LIBSSH2_SFTP *sf,const char *from,size_t flen,const char *to,size_t tlen){return fixture_libssh2_sftp_rename_ex(sf,from,(unsigned)flen,to,(unsigned)tlen,0);}
int fixture_libssh2_sftp_unlink_ex(LIBSSH2_SFTP *sf,const char *path,unsigned int length){(void)length;return unlink(path)?protocol_error((fake_sf *)sf,errno):0;}
int fixture_libssh2_sftp_mkdir_ex(LIBSSH2_SFTP *sf,const char *path,unsigned int length,long mode){(void)length;return mkdir(path,(mode_t)mode)?protocol_error((fake_sf *)sf,errno):0;}
int fixture_libssh2_sftp_rmdir_ex(LIBSSH2_SFTP *sf,const char *path,unsigned int length){(void)length;return rmdir(path)?protocol_error((fake_sf *)sf,errno):0;}
int fixture_libssh2_sftp_readdir_ex(LIBSSH2_SFTP_HANDLE *context,char *buffer,size_t length,char *longentry,size_t longlength,LIBSSH2_SFTP_ATTRIBUTES *a)
{
    (void)longentry;(void)longlength;(void)a;fake_handle *h=(fake_handle *)context;struct dirent *entry=readdir(h->directory);if(!entry)return 0;
    size_t n=strlen(entry->d_name);if(n>=length)return -1;memcpy(buffer,entry->d_name,n);return (int)n;
}
int fixture_libssh2_sftp_symlink_ex(LIBSSH2_SFTP *sf,const char *path,unsigned int plen,char *target,unsigned int length,int type)
{
    (void)plen;
    if(type==LIBSSH2_SFTP_REALPATH){char *resolved=realpath(path,NULL);if(!resolved)return protocol_error((fake_sf *)sf,errno);size_t n=strlen(resolved);if(n>=length){free(resolved);return -1;}memcpy(target,resolved,n);free(resolved);return (int)n;}
    ssize_t n=readlink(path,target,length);return n<0?protocol_error((fake_sf *)sf,errno):(int)n;
}
static int bind_fixture(void *context,hb_session *session)
{
    hb_ssh *h=context;h->s=session;return hb__sftp_eng_bind(h->sftp_eng,session,libssh2_sftp_init(h->hops->sess));
}
static void free_fixture(void *context)
{
    hb_ssh *h=context;hb__sftp_eng_free(h->sftp_eng);libssh2_session_free(h->hops->sess);free(h->hops);free(h);
}
static hb_session *connection(void)
{
    hb_ssh *h=calloc(1,sizeof *h);h->nhops=1;h->hops=calloc(1,sizeof *h->hops);h->hops->sock=-1;h->hops->sess=libssh2_session_init();h->sftp_eng=hb__sftp_eng_new();
    hb_session_transport transport={.ctx=h,.connect=bind_fixture,.run=hb__sftp_run,.destroy=free_fixture};
    hb_session *s=hb_session_new_transport(&transport,24,80,10,NULL);
    while(!hb__session_udata(s))usleep(1000);return s;
}
static hb_sftp_result *wait_result(hb_session *s,uint32_t id,bool progress)
{
    int64_t deadline=hb_now_ms()+8000;
    while(hb_now_ms()<deadline){
        hb_sess_event event;
        while(hb_session_next_event(s,&event)){
            if(event.type==HB_SESS_EV_SFTP&&event.sftp->req==id&&event.sftp->kind==(progress?HB_SFTP_R_PROGRESS:HB_SFTP_R_DONE)&&(!progress||event.sftp->done>0)){
                hb_sftp_result *result=event.sftp;event.sftp=NULL;hb_sess_event_clear(&event);return result;
            }
            hb_sess_event_clear(&event);
        }
        struct pollfd fd={.fd=hb_session_event_fd(s),.events=POLLIN};poll(&fd,1,10);
    }
    fprintf(stderr,"timed out request %u progress=%d\n",id,progress);return NULL;
}
static void contents(const char *path,const uint8_t *bytes,size_t size)
{
    int fd=open(path,O_WRONLY|O_CREAT|O_TRUNC,0600);CHECK(fd>=0);size_t done=0;while(done<size){ssize_t n=write(fd,bytes+done,size-done);CHECK(n>0);if(n<=0)break;done+=(size_t)n;}close(fd);
}
static void identical(const char *path,const uint8_t *bytes,size_t size)
{
    FILE *file=fopen(path,"rb");CHECK(file);uint8_t buffer[65536];size_t offset=0,n;
    while((n=fread(buffer,1,sizeof buffer,file))){CHECK(offset+n<=size);if(offset+n<=size)CHECK(!memcmp(buffer,bytes+offset,n));offset+=n;}
    CHECK_EQ_INT(offset,size);fclose(file);
}
static void resume_test(const char *root,bool upload)
{
    size_t size=8*1024*1024;uint8_t *bytes=malloc(size);randombytes_buf(bytes,size);
    char from[512],to[512];snprintf(from,sizeof from,"%s/source-%s",root,upload?"up":"down");snprintf(to,sizeof to,"%s/dest-%s",root,upload?"up":"down");contents(from,bytes,size);
    const char *token=upload?"7ab318c0-fb47-421c-a83e-f57f5c770b14":"1919ee61-f285-4cff-997b-9cbbe991810d";
    hb_session *session=connection();atomic_store(&delay_io,1);
    uint32_t id=upload?hb_sftp_upload_resumable(session,from,to,HB_SFTP_OVERWRITE,token):hb_sftp_download_resumable(session,from,to,HB_SFTP_OVERWRITE,token);CHECK(id);
    hb_sftp_result *progress=wait_result(session,id,true);CHECK(progress);hb_sftp_result_free(progress);
    hb_sftp_pause(session,id);hb_sftp_result *paused=wait_result(session,id,false);CHECK(paused);CHECK_EQ_INT(paused->status,HB_SFTP_ERR_PAUSED);CHECK(paused->partial_preserved);CHECK(paused->partial_path);char *partial=strdup(paused->partial_path);hb_sftp_result_free(paused);
    CHECK(access(to,F_OK)!=0);struct stat st;CHECK_EQ_INT(stat(partial,&st),0);uint64_t prefix=(uint64_t)st.st_size;CHECK(prefix>0&&prefix<size);CHECK_EQ_INT(st.st_mode&0777,0600);
    hb_session_free(session);session=connection();atomic_store(&delay_io,0);atomic_store(&open_again,1);
    id=upload?hb_sftp_upload_resumable(session,from,to,HB_SFTP_OVERWRITE,token):hb_sftp_download_resumable(session,from,to,HB_SFTP_OVERWRITE,token);
    hb_sftp_result *done=wait_result(session,id,false);CHECK(done);CHECK_EQ_INT(done->status,HB_SFTP_OK);CHECK_EQ_INT(done->resumed,prefix);CHECK_EQ_INT(done->done,size);hb_sftp_result_free(done);
    identical(to,bytes,size);CHECK(access(partial,F_OK)!=0);hb_session_free(session);unlink(from);unlink(to);free(partial);free(bytes);
}
static void ownership_test(void)
{
    eng *e=hb__sftp_eng_new();hb_ssh ssh={0};hop hp={0};ssh.hops=&hp;ssh.nhops=1;hp.sess=libssh2_session_init();e->hp=&hp;e->h=&ssh;e->sf=libssh2_sftp_init(hp.sess);
    sfreq r={.is_xfer=true};xfr x={0};r.x=&x;x.sf=libssh2_sftp_init(hp.sess);
    // A failed open is enough to observe its actual channel selection.
    ctl_do(e,&r,CTL_OPEN_R,"/not-a-real-fixture-file",NULL,0,NULL,NULL);CHECK(e->ctl.sf==x.sf);
    libssh2_sftp_shutdown(x.sf);libssh2_sftp_shutdown(e->sf);e->sf=NULL;libssh2_session_free(hp.sess);hb__sftp_eng_free(e);
}
static hb_sftp_result *wait_verifying(hb_session *s,uint32_t id)
{
    int64_t deadline=hb_now_ms()+8000;
    while(hb_now_ms()<deadline){
        hb_sess_event event;
        while(hb_session_next_event(s,&event)){
            if(event.type==HB_SESS_EV_SFTP&&event.sftp->req==id&&event.sftp->verifying){
                hb_sftp_result *r=event.sftp;event.sftp=NULL;hb_sess_event_clear(&event);return r;
            }
            hb_sess_event_clear(&event);
        }
        usleep(1000);
    }
    return NULL;
}
static void failure_test(const char *root,bool upload,int scenario)
{
    const size_t size=4*1024*1024,prefix=size/2;uint8_t *bytes=malloc(size);randombytes_buf(bytes,size);
    char from[512],to[512];snprintf(from,sizeof from,"%s/fail-source",root);snprintf(to,sizeof to,"%s/fail-dest",root);
    contents(from,bytes,size);const uint8_t old[]="existing complete file";contents(to,old,sizeof old);
    const char *token="cab318c0-fb47-421c-a83e-f57f5c770b14";
    sfreq req={.a=from,.b=to,.op=upload?RQ_UPLOAD:RQ_DOWNLOAD,.resume_token=(char *)token};xfr tx={.base=to};
    char *partial=resume_part(&req,&tx);CHECK(partial);
    contents(partial,bytes,prefix);
    if(scenario==0){int fd=open(partial,O_WRONLY);uint8_t changed=bytes[0]^255;CHECK_EQ_INT(write(fd,&changed,1),1);close(fd);}
    if(scenario==4)chmod(partial,0644);
    if(scenario==5){unlink(partial);CHECK_EQ_INT(symlink(to,partial),0);}
    if(scenario==6){int fd=open(partial,O_WRONLY);CHECK_EQ_INT(ftruncate(fd,size+1),0);close(fd);}
    hb_session *s=connection();atomic_store(&delay_io,1);
    uint32_t id=upload?hb_sftp_upload_resumable(s,from,to,HB_SFTP_OVERWRITE,token):hb_sftp_download_resumable(s,from,to,HB_SFTP_OVERWRITE,token);CHECK(id);
    if(scenario==7||scenario==8){
        hb_sftp_result *progress=wait_verifying(s,id);CHECK(progress);hb_sftp_result_free(progress);
        if(scenario==7)hb_sftp_pause(s,id);else hb_sftp_cancel(s,id);
    }
    if(scenario==1||scenario==2||scenario==3){
        hb_sftp_result *progress=wait_result(s,id,true);CHECK(progress);hb_sftp_result_free(progress);
        if(scenario==1)hb_sftp_cancel(s,id);
        if(scenario==2)atomic_store(&fail_io,1);
        if(scenario==3){int fd=open(from,O_WRONLY|O_APPEND);CHECK_EQ_INT(write(fd,"x",1),1);close(fd);}
    }
    hb_sftp_result *done=wait_result(s,id,false);CHECK(done);
    hb_sftp_status expected=(scenario==1||scenario==8)?HB_SFTP_ERR_CANCELLED:scenario==7?HB_SFTP_ERR_PAUSED:scenario==2?HB_SFTP_ERR_CONN:scenario==3?HB_SFTP_ERR_CHANGED:HB_SFTP_ERR_RESUME_MISMATCH;
    if(done){CHECK_EQ_INT(done->status,expected);if(scenario!=1)CHECK(done->partial_preserved);hb_sftp_result_free(done);}
    identical(to,old,sizeof old);
    CHECK((access(partial,F_OK)==0)==(scenario!=1));
    atomic_store(&fail_io,0);hb_session_free(s);
    if(scenario==2){
        atomic_store(&delay_io,0);s=connection();id=upload?hb_sftp_upload_resumable(s,from,to,HB_SFTP_OVERWRITE,token):hb_sftp_download_resumable(s,from,to,HB_SFTP_OVERWRITE,token);
        done=wait_result(s,id,false);CHECK(done);if(done){CHECK_EQ_INT(done->status,HB_SFTP_OK);CHECK(done->resumed>=prefix);hb_sftp_result_free(done);}
        identical(to,bytes,size);hb_session_free(s);
    }
    unlink(from);unlink(to);unlink(partial);free(partial);free(bytes);
}

int main(void)
{
    hb_core_init();libssh2_init(0);char root[]="/tmp/hb-sftp-resume-XXXXXX";CHECK(mkdtemp(root));
    ownership_test();resume_test(root,true);resume_test(root,false);
    for(int i=0;i<9;i++){failure_test(root,true,i);failure_test(root,false,i);}
    CHECK_EQ_INT(rmdir(root),0);
    fprintf(stderr,"test_sftp_resume: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
