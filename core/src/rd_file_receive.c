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
#ifdef __linux__
#include <sys/syscall.h>
#endif

#define FILE_LIMIT (UINT64_C(1)<<40)
struct hb_rd_remote_files {
    size_t count;
    struct { char *name;uint64_t size;uint32_t parent;bool directory; } items[HB_RD_FILE_OFFER_LIMIT];
};
struct hb_rd_file_sink {
    int parent,fd;
    char *name,temporary[64];
    uint64_t expected,done;
    bool published,failed;
};

static bool relative_name(const char *name)
{
    char *copy=strdup(name);if(!copy)return false;char *part=copy;unsigned depth=0;bool valid=true;
    while(part){
        char *separator=strchr(part,'\\');if(separator)*separator=0;
        if(++depth>HB_RD_FILE_DEPTH_LIMIT||!hb__rd_file_name_valid(part)){valid=false;break;}
        part=separator?separator+1:NULL;
    }
    free(copy);return valid;
}
hb_rd_remote_files *hb__rd_remote_files_parse_tree(const uint8_t *bytes,size_t length,bool huge)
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
        bool directory=(entry->dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0;
        if(!n||n==260||(!directory&&!(entry->dwFlags&FD_FILESIZE))||!(entry->dwFlags&FD_ATTRIBUTES)||
           (entry->dwFileAttributes&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DEVICE)))goto fail;
        uint64_t size=((uint64_t)entry->nFileSizeHigh<<32)|entry->nFileSizeLow;
        if(directory){if((entry->dwFlags&FD_FILESIZE)&&size)goto fail;size=0;}
        if(size>FILE_LIMIT||(!huge&&size>=(UINT64_C(1)<<31)))goto fail;
        char *name=ConvertWCharToUtf8Alloc(entry->cFileName,NULL);if(!name)goto fail;
        files->items[i].name=name;files->items[i].size=size;files->items[i].directory=directory;files->items[i].parent=UINT32_MAX;
        if(!relative_name(name))goto fail;
        for(uint32_t j=0;j<i;j++)if(!hb__rd_file_names_distinct(name,files->items[j].name))goto fail;
    }
    for(uint32_t i=0;i<count;i++){
        const char *name=files->items[i].name,*separator=strrchr(name,'\\');if(!separator)continue;
        size_t prefix=(size_t)(separator-name);
        for(uint32_t j=0;j<count;j++)if(files->items[j].directory&&strlen(files->items[j].name)==prefix&&
            !memcmp(name,files->items[j].name,prefix)){files->items[i].parent=j;break;}
        if(files->items[i].parent==UINT32_MAX)goto fail;
    }
    free(descriptors);return files;
fail:
    free(descriptors);hb__rd_remote_files_free(files);return NULL;
}
hb_rd_remote_files *hb__rd_remote_files_parse(const uint8_t *bytes,size_t length,bool huge)
{
    hb_rd_remote_files *files=hb__rd_remote_files_parse_tree(bytes,length,huge);if(!files)return NULL;
    for(size_t i=0;i<files->count;i++)if(files->items[i].directory||files->items[i].parent!=UINT32_MAX){hb__rd_remote_files_free(files);return NULL;}
    return files;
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
bool hb__rd_remote_file_directory(const hb_rd_remote_files *files,uint32_t index)
{return files&&index<files->count&&files->items[index].directory;}
uint32_t hb__rd_remote_file_parent(const hb_rd_remote_files *files,uint32_t index)
{return files&&index<files->count?files->items[index].parent:UINT32_MAX;}
static bool contains(const hb_rd_remote_files *files,uint32_t root,uint32_t index)
{
    if(!files||root>=files->count||index>=files->count)return false;
    for(size_t depth=0;index!=UINT32_MAX&&depth<HB_RD_FILE_DEPTH_LIMIT;depth++){
        if(index==root)return true;index=files->items[index].parent;
    }
    return false;
}
bool hb__rd_remote_file_total(const hb_rd_remote_files *files,uint32_t index,uint64_t *size)
{
    if(size)*size=0;if(!size||!files||index>=files->count)return false;
    for(uint32_t i=0;i<files->count;i++)if(contains(files,index,i))*size+=files->items[i].size;
    return true;
}

static int destination_parent(const char *destination,const char **name)
{
    if(!destination||destination[0]!='/'||strlen(destination)>16384)return -1;
    const char *base=strrchr(destination,'/')+1;
    if(!*base||!strcmp(base,".")||!strcmp(base,".."))return -1;
    for(const unsigned char *p=(const unsigned char *)destination;*p;p++)if(*p<32||*p==127)return -1;
    char *directory=base==destination+1?strdup("/"):strndup(destination,(size_t)(base-destination-1));
    if(!directory)return -1;
    int parent=open(directory,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);free(directory);*name=base;return parent;
}
static hb_rd_file_sink *file_sink_at(int parent,const char *name,uint64_t expected)
{
    if(parent<0||!name||expected>FILE_LIMIT)return NULL;
    hb_rd_file_sink *sink=calloc(1,sizeof *sink);if(!sink)return NULL;
    sink->parent=-1;sink->fd=-1;sink->expected=expected;sink->name=strdup(name);
    sink->parent=fcntl(parent,F_DUPFD_CLOEXEC,0);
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
hb_rd_file_sink *hb__rd_file_sink_new(const char *destination,uint64_t expected)
{
    if(expected>FILE_LIMIT)return NULL;
    const char *name=NULL;int parent=destination_parent(destination,&name);if(parent<0)return NULL;
    hb_rd_file_sink *sink=file_sink_at(parent,name,expected);close(parent);return sink;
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
static bool owns_partial(const hb_rd_file_sink *sink,struct stat *held)
{
    struct stat named;
    return sink->fd>=0&&sink->temporary[0]&&!fstat(sink->fd,held)&&
        !fstatat(sink->parent,sink->temporary,&named,AT_SYMLINK_NOFOLLOW)&&
        S_ISREG(named.st_mode)&&held->st_dev==named.st_dev&&held->st_ino==named.st_ino;
}
static void remove_partial(hb_rd_file_sink *sink)
{
    struct stat held;
    if(owns_partial(sink,&held)&&!unlinkat(sink->parent,sink->temporary,0))sink->temporary[0]=0;
}
bool hb__rd_file_sink_finish(hb_rd_file_sink *sink)
{
    if(!sink||sink->failed||sink->published||sink->done!=sink->expected)return false;
    struct stat held;
    if(fsync(sink->fd)||!owns_partial(sink,&held)||held.st_size!=(off_t)sink->expected||
       linkat(sink->parent,sink->temporary,sink->parent,sink->name,0)){
        sink->failed=true;return false;
    }
    sink->published=true;
    remove_partial(sink);
    /* Atomic publication and file fsync are required. Directory fsync is best
     * effort: unsupported directory sync cannot undo an already published file. */
    (void)fsync(sink->parent);return true;
}
uint64_t hb__rd_file_sink_done(const hb_rd_file_sink *sink){return sink?sink->done:0;}
void hb__rd_file_sink_free(hb_rd_file_sink *sink)
{
    if(!sink)return;
    remove_partial(sink);
    if(sink->fd>=0)close(sink->fd);
    if(sink->parent>=0)close(sink->parent);
    free(sink->name);free(sink);
}

struct hb_rd_tree_sink {
    const hb_rd_remote_files *files; /* borrowed from the retained remote offer */
    uint32_t root,active_index;
    int parent,directories[HB_RD_FILE_OFFER_LIMIT];
    char *name,temporary[64];
    struct stat stamps[HB_RD_FILE_OFFER_LIMIT];
    bool created[HB_RD_FILE_OFFER_LIMIT],complete[HB_RD_FILE_OFFER_LIMIT],failed,published;
    hb_rd_file_sink *active;
    uint64_t done;
};
static const char *leaf(const hb_rd_remote_files *files,uint32_t index)
{
    const char *name=files->items[index].name,*separator=strrchr(name,'\\');return separator?separator+1:name;
}
static int tree_parent(const hb_rd_tree_sink *tree,uint32_t index)
{return index==tree->root?tree->parent:tree->directories[tree->files->items[index].parent];}
static const char *tree_name(const hb_rd_tree_sink *tree,uint32_t index)
{return index==tree->root?tree->temporary:leaf(tree->files,index);}
static bool owned_node(const hb_rd_tree_sink *tree,uint32_t index,struct stat *now)
{
    const struct stat *stamp=&tree->stamps[index];
    return tree->created[index]&&fstatat(tree_parent(tree,index),tree_name(tree,index),now,AT_SYMLINK_NOFOLLOW)==0&&
        now->st_dev==stamp->st_dev&&now->st_ino==stamp->st_ino&&(now->st_mode&S_IFMT)==(stamp->st_mode&S_IFMT);
}
static bool tree_directory(hb_rd_tree_sink *tree,uint32_t index)
{
    if(tree->directories[index]>=0)return true;
    uint32_t parent=tree->files->items[index].parent;
    if(parent==UINT32_MAX||!contains(tree->files,tree->root,parent)||!tree_directory(tree,parent))return false;
    int fd=tree->directories[parent];const char *name=leaf(tree->files,index);
    if(mkdirat(fd,name,0700))return false;
    if(fstatat(fd,name,&tree->stamps[index],AT_SYMLINK_NOFOLLOW))return false;
    tree->created[index]=true;
    tree->directories[index]=openat(fd,name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    struct stat held;
    return tree->directories[index]>=0&&fstat(tree->directories[index],&held)==0&&
        held.st_dev==tree->stamps[index].st_dev&&held.st_ino==tree->stamps[index].st_ino;
}
hb_rd_tree_sink *hb__rd_tree_sink_new(const char *destination,const hb_rd_remote_files *files,uint32_t root)
{
    if(!hb__rd_remote_file_directory(files,root))return NULL;
    hb_rd_tree_sink *tree=calloc(1,sizeof *tree);if(!tree)return NULL;
    tree->files=files;tree->root=root;tree->parent=-1;tree->active_index=UINT32_MAX;
    for(size_t i=0;i<HB_RD_FILE_OFFER_LIMIT;i++)tree->directories[i]=-1;
    const char *name=NULL;tree->parent=destination_parent(destination,&name);if(tree->parent<0)goto fail;
    tree->name=strdup(name);if(!tree->name)goto fail;
    struct stat existing;if(fstatat(tree->parent,tree->name,&existing,AT_SYMLINK_NOFOLLOW)==0||errno!=ENOENT)goto fail;
    uint8_t random[16];char token[33];randombytes_buf(random,sizeof random);sodium_bin2hex(token,sizeof token,random,sizeof random);
    snprintf(tree->temporary,sizeof tree->temporary,".harbor-rdp-%s.partial",token);
    if(mkdirat(tree->parent,tree->temporary,0700)){tree->temporary[0]=0;goto fail;}
    if(fstatat(tree->parent,tree->temporary,&tree->stamps[root],AT_SYMLINK_NOFOLLOW))goto fail;
    tree->created[root]=true;tree->directories[root]=openat(tree->parent,tree->temporary,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if(tree->directories[root]<0)goto fail;
    struct stat held;if(fstat(tree->directories[root],&held)||held.st_dev!=tree->stamps[root].st_dev||held.st_ino!=tree->stamps[root].st_ino)goto fail;
    for(uint32_t i=0;i<files->count;i++)if(contains(files,root,i)&&files->items[i].directory&&!tree_directory(tree,i))goto fail;
    return tree;
fail:
    hb__rd_tree_sink_free(tree);return NULL;
}
static bool publish_tree(hb_rd_tree_sink *tree)
{
    for(uint32_t i=0;i<tree->files->count;i++)if(contains(tree->files,tree->root,i)){
        struct stat now;if(!owned_node(tree,i,&now))return false;
        if(!tree->files->items[i].directory&&(!tree->complete[i]||now.st_size!=(off_t)tree->files->items[i].size))return false;
        if(tree->directories[i]>=0)(void)fsync(tree->directories[i]);
    }
#if defined(__APPLE__)
    int result=renameatx_np(tree->parent,tree->temporary,tree->parent,tree->name,RENAME_EXCL);
#elif defined(__linux__) && defined(SYS_renameat2)
    int result=(int)syscall(SYS_renameat2,tree->parent,tree->temporary,tree->parent,tree->name,1 /* RENAME_NOREPLACE */);
#else
    int result=-1; /* Never substitute a racy exists-check + overwriting rename. */
#endif
    if(result)return false;tree->published=true;tree->temporary[0]=0;(void)fsync(tree->parent);return true;
}
int hb__rd_tree_sink_next(hb_rd_tree_sink *tree,uint32_t *index,uint64_t *offset,uint64_t *size)
{
    if(!tree||!index||!offset||!size||tree->failed)return -1;
    if(tree->published)return 0;
    while(true){
        if(tree->active){
            uint32_t i=tree->active_index;uint64_t done=hb__rd_file_sink_done(tree->active);
            if(done<tree->files->items[i].size){*index=i;*offset=done;*size=tree->files->items[i].size;return 1;}
            if(fstat(tree->active->fd,&tree->stamps[i])||!hb__rd_file_sink_finish(tree->active))goto fail;
            tree->created[i]=true;tree->complete[i]=true;tree->done+=done;
            hb__rd_file_sink_free(tree->active);tree->active=NULL;
        }
        uint32_t next=UINT32_MAX;
        for(uint32_t i=0;i<tree->files->count;i++)if(contains(tree->files,tree->root,i)&&!tree->files->items[i].directory&&!tree->complete[i]){next=i;break;}
        if(next==UINT32_MAX){if(publish_tree(tree))return 0;goto fail;}
        tree->active_index=next;
        tree->active=file_sink_at(tree_parent(tree,next),leaf(tree->files,next),tree->files->items[next].size);
        if(!tree->active)goto fail;
    }
fail:
    tree->failed=true;return -1;
}
bool hb__rd_tree_sink_write(hb_rd_tree_sink *tree,const uint8_t *bytes,size_t length)
{
    if(!tree||tree->failed||tree->published||!tree->active)return false;
    if(hb__rd_file_sink_write(tree->active,bytes,length))return true;
    tree->failed=true;return false;
}
uint64_t hb__rd_tree_sink_done(const hb_rd_tree_sink *tree)
{return tree?tree->done+hb__rd_file_sink_done(tree->active):0;}
void hb__rd_tree_sink_free(hb_rd_tree_sink *tree)
{
    if(!tree)return;hb__rd_file_sink_free(tree->active);
    if(!tree->published){
        for(int depth=HB_RD_FILE_DEPTH_LIMIT;depth>=1;depth--)for(uint32_t i=0;i<tree->files->count;i++)if(i!=tree->root&&tree->created[i]){
            unsigned levels=1;for(const char *p=tree->files->items[i].name;*p;p++)if(*p=='\\')levels++;
            struct stat now;if(levels==(unsigned)depth&&owned_node(tree,i,&now))
                (void)unlinkat(tree_parent(tree,i),tree_name(tree,i),tree->files->items[i].directory?AT_REMOVEDIR:0);
        }
        struct stat now;if(tree->temporary[0]&&owned_node(tree,tree->root,&now))(void)unlinkat(tree->parent,tree->temporary,AT_REMOVEDIR);
    }
    for(size_t i=0;i<HB_RD_FILE_OFFER_LIMIT;i++)if(tree->directories[i]>=0)close(tree->directories[i]);
    if(tree->parent>=0)close(tree->parent);free(tree->name);free(tree);
}
