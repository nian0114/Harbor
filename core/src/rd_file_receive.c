#include "rd_file_receive.h"
#include <freerdp/utils/cliprdr_utils.h>
#include <winpr/string.h>
#include <winpr/file.h>
#include <sodium.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>

#define FILE_LIMIT (UINT64_C(1)<<40)
struct hb_rd_remote_files {
    size_t count;
    struct { char *name;uint64_t size; } items[HB_RD_FILE_OFFER_LIMIT];
};
struct hb_rd_file_sink {
    int parent,fd;
    char *name,temporary[64];
    uint64_t expected,done;
    bool published,failed;
};

hb_rd_remote_files *hb__rd_remote_files_parse(const uint8_t *bytes,size_t length,bool huge)
{
    if(!bytes||length<4||length>4+592*HB_RD_FILE_OFFER_LIMIT)return NULL;
    uint32_t count=0;for(int i=0;i<4;i++)count|=(uint32_t)bytes[i]<<(8*i);
    if(!count||count>HB_RD_FILE_OFFER_LIMIT||length!=4+592*(size_t)count)return NULL;
    FILEDESCRIPTORW *descriptors=NULL;UINT32 parsed=0;
    if(cliprdr_parse_file_list(bytes,(UINT32)length,&descriptors,&parsed)!=0||!descriptors||parsed!=count){free(descriptors);return NULL;}
    hb_rd_remote_files *files=calloc(1,sizeof *files);if(!files){free(descriptors);return NULL;}
    files->count=count;
    for(uint32_t i=0;i<count;i++){
        FILEDESCRIPTORW *entry=&descriptors[i];size_t n=0;
        while(n<260&&entry->cFileName[n]){
            WCHAR c=entry->cFileName[n++];
            if(c>=0xd800&&c<=0xdbff){if(n>=260||entry->cFileName[n]<0xdc00||entry->cFileName[n]>0xdfff)goto fail;n++;}
            else if(c>=0xdc00&&c<=0xdfff)goto fail;
        }
        if(!n||n==260||!(entry->dwFlags&FD_FILESIZE)||!(entry->dwFlags&FD_ATTRIBUTES)||
           (entry->dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DEVICE)))goto fail;
        uint64_t size=((uint64_t)entry->nFileSizeHigh<<32)|entry->nFileSizeLow;
        if(size>FILE_LIMIT||(!huge&&size>=(UINT64_C(1)<<31)))goto fail;
        char *name=ConvertWCharToUtf8Alloc(entry->cFileName,NULL);if(!name)goto fail;
        files->items[i].name=name;files->items[i].size=size;
        if(!hb__rd_file_name_valid(name))goto fail;
        for(uint32_t j=0;j<i;j++)if(!hb__rd_file_names_distinct(name,files->items[j].name))goto fail;
    }
    free(descriptors);return files;
fail:
    free(descriptors);hb__rd_remote_files_free(files);return NULL;
}
void hb__rd_remote_files_free(hb_rd_remote_files *files)
{
    if(!files)return;for(size_t i=0;i<files->count;i++)free(files->items[i].name);free(files);
}
size_t hb__rd_remote_files_count(const hb_rd_remote_files *files){return files?files->count:0;}
const char *hb__rd_remote_file_name(const hb_rd_remote_files *files,uint32_t index)
{return files&&index<files->count?files->items[index].name:NULL;}
bool hb__rd_remote_file_size(const hb_rd_remote_files *files,uint32_t index,uint64_t *size)
{
    if(size)*size=0;if(!files||!size||index>=files->count)return false;*size=files->items[index].size;return true;
}

hb_rd_file_sink *hb__rd_file_sink_new(const char *destination,uint64_t expected)
{
    if(!destination||destination[0]!='/'||strlen(destination)>16384||expected>FILE_LIMIT)return NULL;
    const char *base=strrchr(destination,'/')+1;
    if(!*base||!strcmp(base,".")||!strcmp(base,".."))return NULL;
    for(const unsigned char *p=(const unsigned char *)destination;*p;p++)if(*p<32||*p==127)return NULL;
    char *directory=base==destination+1?strdup("/"):strndup(destination,(size_t)(base-destination-1));
    if(!directory)return NULL;
    hb_rd_file_sink *sink=calloc(1,sizeof *sink);if(!sink){free(directory);return NULL;}
    sink->parent=-1;sink->fd=-1;sink->expected=expected;sink->name=strdup(base);
    sink->parent=open(directory,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);free(directory);
    if(sink->parent<0||!sink->name)goto fail;
    struct stat existing;
    if(fstatat(sink->parent,sink->name,&existing,AT_SYMLINK_NOFOLLOW)==0||errno!=ENOENT)goto fail;
    uint8_t random[16];char token[33];randombytes_buf(random,sizeof random);sodium_bin2hex(token,sizeof token,random,sizeof random);
    snprintf(sink->temporary,sizeof sink->temporary,".harbor-rdp-%s.partial",token);
    sink->fd=openat(sink->parent,sink->temporary,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
    if(sink->fd<0){sink->temporary[0]=0;goto fail;}
    return sink;
fail:
    hb__rd_file_sink_free(sink);return NULL;
}
bool hb__rd_file_sink_write(hb_rd_file_sink *sink,const uint8_t *bytes,size_t length)
{
    if(!sink||sink->failed||sink->published)return false;
    if((!bytes&&length)||length>HB_RD_FILE_CHUNK_LIMIT||length>sink->expected-sink->done){sink->failed=true;return false;}
    size_t used=0;
    while(used<length){
        ssize_t n=write(sink->fd,bytes+used,length-used);if(n<0&&errno==EINTR)continue;
        if(n<=0){sink->failed=true;return false;}used+=(size_t)n;
    }
    sink->done+=length;return true;
}
bool hb__rd_file_sink_finish(hb_rd_file_sink *sink)
{
    if(!sink||sink->failed||sink->published||sink->done!=sink->expected)return false;
    struct stat held,named;
    if(fsync(sink->fd)||fstat(sink->fd,&held)||fstatat(sink->parent,sink->temporary,&named,AT_SYMLINK_NOFOLLOW)||
       !S_ISREG(named.st_mode)||held.st_dev!=named.st_dev||held.st_ino!=named.st_ino||held.st_size!=(off_t)sink->expected||
       linkat(sink->parent,sink->temporary,sink->parent,sink->name,0)){
        sink->failed=true;return false;
    }
    sink->published=true;
    unlinkat(sink->parent,sink->temporary,0);sink->temporary[0]=0;
    /* Atomic publication and file fsync are required. Directory fsync is best
     * effort: unsupported directory sync cannot undo an already published file. */
    (void)fsync(sink->parent);return true;
}
uint64_t hb__rd_file_sink_done(const hb_rd_file_sink *sink){return sink?sink->done:0;}
void hb__rd_file_sink_free(hb_rd_file_sink *sink)
{
    if(!sink)return;
    if(sink->fd>=0)close(sink->fd);
    if(sink->parent>=0){if(sink->temporary[0])unlinkat(sink->parent,sink->temporary,0);close(sink->parent);}
    free(sink->name);free(sink);
}
