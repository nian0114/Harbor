/* Verified, per-host opt-in installer. Artifacts are shipped with the app;
 * neither the host nor this installer downloads or runs third-party code. */
#include "ssh_priv.h"
#include "cJSON.h"
#include <errno.h>
#include <fcntl.h>
#include <sodium.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#define ARTIFACT_MAX (8U*1024U*1024U)
#define INSTALL_MS 60000

static const char *string(cJSON *j,const char *key)
{
    cJSON *v=cJSON_GetObjectItemCaseSensitive(j,key);return cJSON_IsString(v)?v->valuestring:"";
}
static uint8_t *read_file(const char *path,size_t max,size_t *length)
{
    *length=0;int fd=open(path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);if(fd<0)return NULL;
    struct stat st;if(fstat(fd,&st)||!S_ISREG(st.st_mode)||st.st_size<=0||(uint64_t)st.st_size>max){close(fd);return NULL;}
    uint8_t *bytes=malloc((size_t)st.st_size+1);if(!bytes){close(fd);return NULL;}
    size_t done=0;
    while(done<(size_t)st.st_size){ssize_t n=read(fd,bytes+done,(size_t)st.st_size-done);if(n<0&&errno==EINTR)continue;if(n<=0){free(bytes);close(fd);return NULL;}done+=(size_t)n;}
    close(fd);bytes[done]=0;*length=done;return bytes;
}
static bool safe_filename(const char *s)
{
    size_t n=strlen(s);if(!n||n>100)return false;
    for(size_t i=0;i<n;i++)if(!((s[i]>='a'&&s[i]<='z')||(s[i]>='A'&&s[i]<='Z')||(s[i]>='0'&&s[i]<='9')||s[i]=='-'||s[i]=='_'))return false;
    return true;
}
static uint8_t *artifact(const char *bundle,const char *os,const char *arch,size_t *size,unsigned char hash[32])
{
    char path[4096];if(snprintf(path,sizeof path,"%s/manifest.json",bundle)>=(int)sizeof path)return NULL;
    size_t n;uint8_t *bytes=read_file(path,65536,&n);if(!bytes)return NULL;
    cJSON *json=cJSON_ParseWithLength((char *)bytes,n);free(bytes);if(!json)return NULL;
    cJSON *protocol=cJSON_GetObjectItemCaseSensitive(json,"protocol");
    if(!cJSON_IsNumber(protocol)||protocol->valuedouble!=1||strcmp(string(json,"version"),"0.1.0")){cJSON_Delete(json);return NULL;}
    cJSON *entries=cJSON_GetObjectItemCaseSensitive(json,"artifacts"),*entry;uint8_t *result=NULL;
    cJSON_ArrayForEach(entry,entries){
        if(strcmp(string(entry,"os"),os)||strcmp(string(entry,"arch"),arch))continue;
        const char *filename=string(entry,"file"),*expected=string(entry,"sha256");
        if(!safe_filename(filename)||strlen(expected)!=64||snprintf(path,sizeof path,"%s/%s",bundle,filename)>=(int)sizeof path)break;
        size_t hash_size=0;
        if(sodium_hex2bin(hash,32,expected,64,NULL,&hash_size,NULL)||hash_size!=32)break;
        result=read_file(path,ARTIFACT_MAX,size);if(!result)break;
        unsigned char actual[32];crypto_hash_sha256(actual,result,*size);
        if(sodium_memcmp(actual,hash,32)){free(result);result=NULL;}break;
    }
    cJSON_Delete(json);return result;
}
/* Every libssh2 operation completes before another operation uses the session's
 * pending packet. This installer runs before the terminal channel exists. */
#define SFTP_CALL(value,expression,bad) do { \
    for(;;){value=(expression);if(!(bad))break; \
        if(hb__ssh_wait_dir(h,hp,deadline))goto out; \
    } \
} while(0)
static int install(hb_ssh *h,const char *home,const uint8_t *bytes,size_t length,const unsigned char hash[32])
{
    hop *hp=hb__ssh_target(h);int64_t deadline=hb_now_ms()+INSTALL_MS;
    LIBSSH2_SFTP *sf=NULL;LIBSSH2_SFTP_HANDLE *file=NULL;int rc,result=-1;char target[4096],temporary[4096];bool created=false;
    if(snprintf(target,sizeof target,"%s/.harbor/bin/harbor-session",home)>=(int)sizeof target)return -1;
    unsigned char random[12];char hex[25];randombytes_buf(random,sizeof random);sodium_bin2hex(hex,sizeof hex,random,sizeof random);
    if(snprintf(temporary,sizeof temporary,"%s/.harbor/bin/.install-%s",home,hex)>=(int)sizeof temporary)return -1;
    SFTP_CALL(sf,libssh2_sftp_init(hp->sess),!sf&&libssh2_session_last_errno(hp->sess)==LIBSSH2_ERROR_EAGAIN);
    if(!sf)goto out;
    SFTP_CALL(file,libssh2_sftp_open_ex(sf,temporary,(unsigned)strlen(temporary),LIBSSH2_FXF_WRITE|LIBSSH2_FXF_READ|LIBSSH2_FXF_CREAT|LIBSSH2_FXF_EXCL,0700,LIBSSH2_SFTP_OPENFILE),!file&&libssh2_session_last_errno(hp->sess)==LIBSSH2_ERROR_EAGAIN);
    if(!file)goto out;created=true;
    size_t done=0;
    while(done<length){
        ssize_t n;size_t chunk=length-done;if(chunk>32768)chunk=32768;
        SFTP_CALL(n,libssh2_sftp_write(file,(const char *)bytes+done,chunk),n==LIBSSH2_ERROR_EAGAIN);
        if(n<=0)goto out;done+=(size_t)n;
    }
    libssh2_sftp_seek64(file,0);
    crypto_hash_sha256_state state;crypto_hash_sha256_init(&state);done=0;
    while(done<length){
        char buffer[32768];ssize_t n;size_t chunk=length-done;if(chunk>sizeof buffer)chunk=sizeof buffer;
        SFTP_CALL(n,libssh2_sftp_read(file,buffer,chunk),n==LIBSSH2_ERROR_EAGAIN);
        if(n<=0)goto out;crypto_hash_sha256_update(&state,(unsigned char *)buffer,(unsigned long long)n);done+=(size_t)n;
    }
    unsigned char actual[32];crypto_hash_sha256_final(&state,actual);if(sodium_memcmp(actual,hash,32))goto out;
    LIBSSH2_SFTP_ATTRIBUTES attrs={.flags=LIBSSH2_SFTP_ATTR_PERMISSIONS,.permissions=0700};
    SFTP_CALL(rc,libssh2_sftp_fstat_ex(file,&attrs,1),rc==LIBSSH2_ERROR_EAGAIN);if(rc)goto out;
    SFTP_CALL(rc,libssh2_sftp_close_handle(file),rc==LIBSSH2_ERROR_EAGAIN);file=NULL;if(rc)goto out;
    SFTP_CALL(rc,libssh2_sftp_rename_ex(sf,temporary,(unsigned)strlen(temporary),target,(unsigned)strlen(target),LIBSSH2_SFTP_RENAME_OVERWRITE|LIBSSH2_SFTP_RENAME_ATOMIC),rc==LIBSSH2_ERROR_EAGAIN);
    if(!rc){created=false;result=0;}
out:
    // Cancellation may have expired the main deadline; bounded cleanup only.
    if(file){for(int i=0;i<50;i++){int r=libssh2_sftp_close_handle(file);if(r!=LIBSSH2_ERROR_EAGAIN)break;usleep(10000);}}
    if(sf&&created){for(int i=0;i<50;i++){int r=libssh2_sftp_unlink_ex(sf,temporary,(unsigned)strlen(temporary));if(r!=LIBSSH2_ERROR_EAGAIN)break;usleep(10000);}}
    if(sf){for(int i=0;i<50;i++){int r=libssh2_sftp_shutdown(sf);if(r!=LIBSSH2_ERROR_EAGAIN)break;usleep(10000);}}
    return result;
}
static const char *artifact_architecture(const char *os,const char *machine)
{
    if(!strcmp(machine,"aarch64")||!strcmp(machine,"arm64"))return "arm64";
    if(!strcmp(machine,"x86_64")||!strcmp(machine,"amd64"))return "x86_64";
    if(strcmp(os,"Linux"))return NULL;
    if(!strcmp(machine,"armv7l")||!strcmp(machine,"armv8l"))return "armv7";
    if(!strcmp(machine,"i686"))return "x86";
    if(!strcmp(machine,"riscv64"))return "riscv64";
    return NULL;
}
int hb__persist_install(hb_ssh *h,const char *bundle)
{
    hop *hp=hb__ssh_target(h);char version[512];
    int rc=hb__ssh_probe(h,hp,"\"$HOME/.harbor/bin/harbor-session\" --version 2>/dev/null",version,sizeof version,hb_now_ms()+5000);
    if(rc)return -1;
    bool present=!strcmp(version,"Harbor persistent host 0.1.0 protocol 1\n");
    if(!bundle)return present?0:-1;
    char platform[8192];
    rc=hb__ssh_probe(h,hp,"printf 'HBPTOS\\n'; uname -s; uname -m; printf '%s\\n' \"$HOME\"",platform,sizeof platform,hb_now_ms()+5000);
    if(rc||strncmp(platform,"HBPTOS\n",7))return -1;
    char *save=NULL,*os=strtok_r(platform+7,"\n",&save),*arch=strtok_r(NULL,"\n",&save),*home=strtok_r(NULL,"\n",&save);
    if(!os||!arch||!home||home[0]!='/'||strlen(home)>3000)return -1;
    if(strcmp(os,"Linux")&&strcmp(os,"Darwin"))return -1;
    arch=(char *)artifact_architecture(os,arch);
    if(!arch)return -1;
    size_t size=0;unsigned char hash[32];uint8_t *binary=artifact(bundle,os,arch,&size,hash);if(!binary)return -1;
    if(present){
        char checksum[512],expected[65];sodium_bin2hex(expected,sizeof expected,hash,32);
        const char *check="if command -v sha256sum >/dev/null 2>&1; then sha256sum \"$HOME/.harbor/bin/harbor-session\"; else shasum -a 256 \"$HOME/.harbor/bin/harbor-session\"; fi";
        rc=hb__ssh_probe(h,hp,check,checksum,sizeof checksum,hb_now_ms()+5000);
        if(!rc&&!strncmp(checksum,expected,64)&&(checksum[64]==' '||checksum[64]=='\t')){free(binary);return 0;}
    }
    hb__session_emit(h->s,HB_SESS_EV_STAGE,'T',4,HB_TR("校验并安装开源持久会话组件…"),NULL);
    char result[64];
    const char *mkdir_command="umask 077; for d in \"$HOME/.harbor\" \"$HOME/.harbor/bin\"; do "
        "[ ! -L \"$d\" ] && { [ -d \"$d\" ] || mkdir \"$d\"; } && chmod 700 \"$d\" || exit 1; done; printf HBPTREADY";
    rc=hb__ssh_probe(h,hp,mkdir_command,result,sizeof result,hb_now_ms()+5000);
    if(rc||strcmp(result,"HBPTREADY")){free(binary);return -1;}
    rc=install(h,home,binary,size,hash);free(binary);if(rc)return -1;
    rc=hb__ssh_probe(h,hp,"\"$HOME/.harbor/bin/harbor-session\" --version 2>/dev/null",version,sizeof version,hb_now_ms()+5000);
    return rc||strcmp(version,"Harbor persistent host 0.1.0 protocol 1\n")?-1:0;
}
