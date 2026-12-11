#include "rd_file_offer.h"

#include <freerdp/utils/cliprdr_utils.h>
#include <freerdp/channels/cliprdr.h>
#include <winpr/string.h>
#include <winpr/file.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define FILE_LIMIT (UINT64_C(1) << 40)
typedef struct { int fd;struct stat stamp;char *name;FILEDESCRIPTORW descriptor; } offered_file;
struct hb_rd_file_offer { size_t count;offered_file files[HB_RD_FILE_OFFER_LIMIT]; };

static bool same_file(const struct stat *a,const struct stat *b)
{
    if(a->st_dev!=b->st_dev||a->st_ino!=b->st_ino||a->st_size!=b->st_size||!S_ISREG(b->st_mode))return false;
#ifdef __APPLE__
    return a->st_mtimespec.tv_sec==b->st_mtimespec.tv_sec&&a->st_mtimespec.tv_nsec==b->st_mtimespec.tv_nsec&&
        a->st_ctimespec.tv_sec==b->st_ctimespec.tv_sec&&a->st_ctimespec.tv_nsec==b->st_ctimespec.tv_nsec;
#else
    return a->st_mtim.tv_sec==b->st_mtim.tv_sec&&a->st_mtim.tv_nsec==b->st_mtim.tv_nsec&&
        a->st_ctim.tv_sec==b->st_ctim.tv_sec&&a->st_ctim.tv_nsec==b->st_ctim.tv_nsec;
#endif
}
static bool current(const offered_file *file)
{
    struct stat now;return fstat(file->fd,&now)==0&&same_file(&file->stamp,&now);
}
static bool windows_name(const char *name,WCHAR **wide,size_t *length)
{
    size_t bytes=strlen(name);if(!bytes||bytes>4096||name[bytes-1]=='.'||name[bytes-1]==' ')return false;
    for(const unsigned char *p=(const unsigned char *)name;*p;p++)if(*p<32||*p==127||strchr("<>:\"/\\|?*",*p))return false;
    *wide=ConvertUtf8ToWCharAlloc(name,length);if(!*wide||!*length||*length>=260){free(*wide);*wide=NULL;return false;}
    size_t base=0;while(base<*length&&(*wide)[base]!='.')base++;
    while(base>0&&(*wide)[base-1]==' ')base--;
    WCHAR upper[8]={0};for(size_t i=0;i<base&&i<7;i++){WCHAR c=(*wide)[i];upper[i]=c>='a'&&c<='z'?c-32:c;}
    bool reserved=(base==3&&((upper[0]=='C'&&upper[1]=='O'&&upper[2]=='N')||(upper[0]=='P'&&upper[1]=='R'&&upper[2]=='N')||
        (upper[0]=='A'&&upper[1]=='U'&&upper[2]=='X')||(upper[0]=='N'&&upper[1]=='U'&&upper[2]=='L')));
    if(base==4&&((upper[0]=='C'&&upper[1]=='O'&&upper[2]=='M')||(upper[0]=='L'&&upper[1]=='P'&&upper[2]=='T')))
        reserved=reserved||(upper[3]>='1'&&upper[3]<='9')||upper[3]==0xb9||upper[3]==0xb2||upper[3]==0xb3;
    for(size_t i=0;i<3;i++){
        const char *device=(const char *[]){"CLOCK$","CONIN$","CONOUT$"}[i];size_t n=strlen(device);
        if(!strncasecmp(name,device,n)){
            const char *suffix=name+n;while(*suffix==' ')suffix++;
            if(*suffix==0||*suffix=='.')reserved=true;
        }
    }
    if(reserved){free(*wide);*wide=NULL;return false;}return true;
}
bool hb__rd_file_name_valid(const char *name)
{
    WCHAR *wide=NULL;size_t length=0;
    bool valid=name&&windows_name(name,&wide,&length);free(wide);return valid;
}
bool hb__rd_file_names_distinct(const char *a,const char *b)
{
    if(!a||!b)return false;
    size_t an=0,bn=0;WCHAR *aw=ConvertUtf8ToWCharAlloc(a,&an),*bw=ConvertUtf8ToWCharAlloc(b,&bn);
    bool distinct=false;
    if(aw&&bw&&an&&bn&&an<260&&bn<260){
        CharUpperBuffW(aw,(DWORD)an);CharUpperBuffW(bw,(DWORD)bn);
        distinct=an!=bn||memcmp(aw,bw,an*sizeof *aw)!=0;
    }
    free(aw);free(bw);return distinct;
}
hb_rd_file_offer *hb__rd_file_offer_new(const char *const *paths,size_t count)
{
    if(!paths||!count||count>HB_RD_FILE_OFFER_LIMIT)return NULL;
    hb_rd_file_offer *offer=calloc(1,sizeof *offer);if(!offer)return NULL;
    for(size_t i=0;i<count;i++)offer->files[i].fd=-1;
    offer->count=count;
    for(size_t i=0;i<count;i++){
        offered_file *file=&offer->files[i];const char *path=paths[i];
        if(!path||path[0]!='/'||strlen(path)>16384)goto fail;
        const char *name=strrchr(path,'/');name=name?name+1:path;
        WCHAR *wide=NULL;size_t length=0;if(!windows_name(name,&wide,&length))goto fail;
        memcpy(file->descriptor.cFileName,wide,length*sizeof(WCHAR));free(wide);
        for(size_t j=0;j<i;j++)if(!hb__rd_file_names_distinct(name,offer->files[j].name))goto fail;
        file->name=strdup(name);if(!file->name)goto fail;
        file->fd=open(path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
        if(file->fd<0||fstat(file->fd,&file->stamp)||!S_ISREG(file->stamp.st_mode)||file->stamp.st_size<0||(uint64_t)file->stamp.st_size>FILE_LIMIT)goto fail;
        uint64_t size=(uint64_t)file->stamp.st_size;
        file->descriptor.dwFlags=FD_ATTRIBUTES|FD_FILESIZE|FD_UNICODE;
        file->descriptor.dwFileAttributes=FILE_ATTRIBUTE_NORMAL;
        file->descriptor.nFileSizeLow=(UINT32)size;file->descriptor.nFileSizeHigh=(UINT32)(size>>32);
    }
    return offer;
fail:
    hb__rd_file_offer_free(offer);return NULL;
}
void hb__rd_file_offer_free(hb_rd_file_offer *offer)
{
    if(!offer)return;
    for(size_t i=0;i<offer->count;i++){if(offer->files[i].fd>=0)close(offer->files[i].fd);free(offer->files[i].name);}
    free(offer);
}
size_t hb__rd_file_offer_count(const hb_rd_file_offer *offer) { return offer?offer->count:0; }
bool hb__rd_file_offer_descriptor(hb_rd_file_offer *offer,uint8_t **bytes,size_t *length)
{
    if(bytes)*bytes=NULL;if(length)*length=0;if(!offer||!bytes||!length)return false;
    FILEDESCRIPTORW descriptors[HB_RD_FILE_OFFER_LIMIT];
    for(size_t i=0;i<offer->count;i++){if(!current(&offer->files[i]))return false;descriptors[i]=offer->files[i].descriptor;}
    BYTE *data=NULL;UINT32 size=0;
    /* Peer capability gates belong to the channel owner. The default utility
     * silently imposes the old 2 GiB limit even when huge files negotiated. */
    if(cliprdr_serialize_file_list_ex(CB_STREAM_FILECLIP_ENABLED|CB_HUGE_FILE_SUPPORT_ENABLED,
                                   descriptors,(UINT32)offer->count,&data,&size)!=0){free(data);return false;}
    *bytes=data;*length=size;return true;
}
bool hb__rd_file_offer_size(hb_rd_file_offer *offer,uint32_t index,uint64_t *size)
{
    if(size)*size=0;if(!offer||!size||index>=offer->count||!current(&offer->files[index]))return false;
    *size=(uint64_t)offer->files[index].stamp.st_size;return true;
}
bool hb__rd_file_offer_read(hb_rd_file_offer *offer,uint32_t index,uint64_t offset,size_t requested,uint8_t **bytes,size_t *length)
{
    if(bytes)*bytes=NULL;if(length)*length=0;
    uint64_t size=0;
    if(!bytes||!length||requested>HB_RD_FILE_CHUNK_LIMIT||!hb__rd_file_offer_size(offer,index,&size)||offset>size)return false;
    size_t wanted=(size_t)((uint64_t)requested>size-offset?size-offset:requested);if(!wanted)return true;
    uint8_t *data=malloc(wanted);if(!data)return false;size_t used=0;
    while(used<wanted){
        ssize_t n=pread(offer->files[index].fd,data+used,wanted-used,(off_t)(offset+used));
        if(n<0&&errno==EINTR)continue;
        if(n<=0){free(data);return false;}used+=(size_t)n;
    }
    if(!current(&offer->files[index])){free(data);return false;}
    *bytes=data;*length=used;return true;
}
