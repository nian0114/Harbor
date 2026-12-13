#include "../src/rd_file_offer.h"
#include "test.h"
#include <freerdp/utils/cliprdr_utils.h>
#include <winpr/string.h>
#include <winpr/file.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <limits.h>
#include <stdlib.h>
#include <stdint.h>

static int file_at(const char *path,const char *text)
{
    int fd=open(path,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0);
    if(fd>=0){CHECK_EQ_INT(write(fd,text,strlen(text)),strlen(text));CHECK_EQ_INT(close(fd),0);}return fd;
}
static int open_count(void)
{
    int count=0;for(int fd=0;fd<1024;fd++)if(fcntl(fd,F_GETFD)>=0)count++;return count;
}
static void directories(void)
{
    char root[]="/tmp/hb-rdp-tree-XXXXXX";CHECK(mkdtemp(root)!=NULL);int before=open_count();
    char project[PATH_MAX],empty[PATH_MAX],sub[PATH_MAX],payload[PATH_MAX],top[PATH_MAX],changed[PATH_MAX];
    snprintf(project,sizeof project,"%s/Project",root);snprintf(empty,sizeof empty,"%s/empty",project);
    snprintf(sub,sizeof sub,"%s/sub",project);snprintf(payload,sizeof payload,"%s/hello \xe4\xb8\xad.txt",sub);
    snprintf(top,sizeof top,"%s/top.txt",project);snprintf(changed,sizeof changed,"%s/added.txt",project);
    CHECK_EQ_INT(mkdir(project,0700),0);CHECK_EQ_INT(mkdir(empty,0700),0);CHECK_EQ_INT(mkdir(sub,0700),0);
    file_at(payload,"inside\n");file_at(top,"top");const char *paths[]={project};
    hb_rd_file_offer *offer=hb__rd_file_offer_new(paths,1);CHECK(offer!=NULL);CHECK_EQ_INT(hb__rd_file_offer_count(offer),5);
    if(offer){
        BYTE *bytes=NULL;size_t length=0;CHECK(hb__rd_file_offer_descriptor(offer,&bytes,&length));
        FILEDESCRIPTORW *list=NULL;UINT32 count=0;CHECK_EQ_INT(cliprdr_parse_file_list(bytes,(UINT32)length,&list,&count),0);CHECK_EQ_INT(count,5);
        const char *names[]={"Project","Project\\empty","Project\\sub","Project\\sub\\hello \xe4\xb8\xad.txt","Project\\top.txt"};
        for(UINT32 i=0;list&&i<count&&i<5;i++){
            char *name=ConvertWCharToUtf8Alloc(list[i].cFileName,NULL);CHECK_EQ_STR(name,names[i]);free(name);
            CHECK_EQ_INT((list[i].dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0,i<3);
            CHECK_EQ_INT((list[i].dwFlags&FD_FILESIZE)!=0,i>=3);
        }
        free(list);free(bytes);bytes=NULL;
        uint64_t size=99;CHECK(hb__rd_file_offer_size(offer,0,&size));CHECK_EQ_INT(size,0);
        CHECK(!hb__rd_file_offer_read(offer,0,0,1,&bytes,&length));CHECK(bytes==NULL);CHECK_EQ_INT(length,0);
        CHECK(hb__rd_file_offer_read(offer,3,0,64,&bytes,&length));CHECK_EQ_INT(length,7);
        if(length==7)CHECK(!memcmp(bytes,"inside\n",7));free(bytes);bytes=NULL;
        /* Directory membership changes revoke descendant reads even if their
         * already-open file handles and contents did not change. */
        file_at(changed,"new");int fd=open(project,O_RDONLY|O_DIRECTORY);CHECK(fd>=0);
        struct timespec times[2]={{.tv_sec=3},{.tv_sec=4}};if(fd>=0){CHECK_EQ_INT(futimens(fd,times),0);close(fd);}
        CHECK(!hb__rd_file_offer_read(offer,3,0,64,&bytes,&length));CHECK(bytes==NULL);
        CHECK(!hb__rd_file_offer_descriptor(offer,&bytes,&length));hb__rd_file_offer_free(offer);
    }
    unlink(changed);CHECK_EQ_INT(open_count(),before);
    /* Open parent descriptors prevent a renamed directory from redirecting
     * reads into a replacement directory at the same pathname. */
    offer=hb__rd_file_offer_new(paths,1);CHECK(offer!=NULL);
    char moved[PATH_MAX];snprintf(moved,sizeof moved,"%s/moved",root);CHECK_EQ_INT(rename(sub,moved),0);
    CHECK_EQ_INT(mkdir(sub,0700),0);file_at(payload,"replacement");
    if(offer){BYTE *bytes=NULL;size_t length=0;CHECK(!hb__rd_file_offer_read(offer,3,0,64,&bytes,&length));CHECK(bytes==NULL);hb__rd_file_offer_free(offer);}
    unlink(payload);CHECK_EQ_INT(rmdir(sub),0);CHECK_EQ_INT(rename(moved,sub),0);CHECK_EQ_INT(open_count(),before);
    char link[PATH_MAX],fifo[PATH_MAX];snprintf(link,sizeof link,"%s/link",sub);snprintf(fifo,sizeof fifo,"%s/pipe",sub);
    CHECK_EQ_INT(symlink(top,link),0);offer=hb__rd_file_offer_new(paths,1);CHECK(offer==NULL);hb__rd_file_offer_free(offer);unlink(link);
    CHECK_EQ_INT(mkfifo(fifo,0600),0);offer=hb__rd_file_offer_new(paths,1);CHECK(offer==NULL);hb__rd_file_offer_free(offer);unlink(fifo);
    snprintf(link,sizeof link,"%s/alias",root);CHECK_EQ_INT(symlink(project,link),0);
    char slash[PATH_MAX];snprintf(slash,sizeof slash,"%s/",link);const char *alias[]={slash};
    offer=hb__rd_file_offer_new(alias,1);CHECK(offer==NULL);hb__rd_file_offer_free(offer);unlink(link);
    snprintf(slash,sizeof slash,"%s/",project);const char *trailing[]={slash};
    offer=hb__rd_file_offer_new(trailing,1);CHECK(offer!=NULL);hb__rd_file_offer_free(offer);
    snprintf(changed,sizeof changed,"%s/CON",project);CHECK_EQ_INT(mkdir(changed,0700),0);
    offer=hb__rd_file_offer_new(paths,1);CHECK(offer==NULL);hb__rd_file_offer_free(offer);CHECK_EQ_INT(rmdir(changed),0);
    CHECK_EQ_INT(open_count(),before);
    /* The entry bound includes directories, and failure closes every handle. */
    char many[PATH_MAX];snprintf(many,sizeof many,"%s/many",root);CHECK_EQ_INT(mkdir(many,0700),0);
    for(int i=0;i<HB_RD_FILE_OFFER_LIMIT-1;i++){snprintf(changed,sizeof changed,"%s/item-%02d",many,i);file_at(changed,"");}
    const char *many_paths[]={many};offer=hb__rd_file_offer_new(many_paths,1);CHECK(offer!=NULL);
    CHECK_EQ_INT(hb__rd_file_offer_count(offer),HB_RD_FILE_OFFER_LIMIT);hb__rd_file_offer_free(offer);
    snprintf(changed,sizeof changed,"%s/overflow",many);file_at(changed,"");
    offer=hb__rd_file_offer_new(many_paths,1);CHECK(offer==NULL);hb__rd_file_offer_free(offer);unlink(changed);
    for(int i=0;i<HB_RD_FILE_OFFER_LIMIT-1;i++){snprintf(changed,sizeof changed,"%s/item-%02d",many,i);unlink(changed);}
    CHECK_EQ_INT(rmdir(many),0);CHECK_EQ_INT(open_count(),before);
    char deep[HB_RD_FILE_DEPTH_LIMIT][PATH_MAX];snprintf(deep[0],sizeof deep[0],"%s/deep",root);CHECK_EQ_INT(mkdir(deep[0],0700),0);
    for(int i=1;i<HB_RD_FILE_DEPTH_LIMIT;i++){snprintf(deep[i],sizeof deep[i],"%s/d",deep[i-1]);CHECK_EQ_INT(mkdir(deep[i],0700),0);}
    const char *deep_paths[]={deep[0]};offer=hb__rd_file_offer_new(deep_paths,1);CHECK(offer!=NULL);hb__rd_file_offer_free(offer);
    snprintf(changed,sizeof changed,"%s/too-deep",deep[HB_RD_FILE_DEPTH_LIMIT-1]);file_at(changed,"");
    offer=hb__rd_file_offer_new(deep_paths,1);CHECK(offer==NULL);hb__rd_file_offer_free(offer);unlink(changed);
    for(int i=HB_RD_FILE_DEPTH_LIMIT-1;i>=0;i--)CHECK_EQ_INT(rmdir(deep[i]),0);
    /* The Windows relative pathname, not just each component, fits MAX_PATH. */
    char long_name[201];memset(long_name,'a',200);long_name[200]=0;snprintf(many,sizeof many,"%s/%s",root,long_name);CHECK_EQ_INT(mkdir(many,0700),0);
    char child[61];memset(child,'b',58);child[58]=0;snprintf(changed,sizeof changed,"%s/%s",many,child);file_at(changed,"");
    offer=hb__rd_file_offer_new(many_paths,1);CHECK(offer!=NULL);hb__rd_file_offer_free(offer);unlink(changed);
    memset(child,'b',60);child[60]=0;snprintf(changed,sizeof changed,"%s/%s",many,child);file_at(changed,"");
    offer=hb__rd_file_offer_new(many_paths,1);CHECK(offer==NULL);hb__rd_file_offer_free(offer);unlink(changed);CHECK_EQ_INT(rmdir(many),0);
    unlink(payload);unlink(top);CHECK_EQ_INT(rmdir(sub),0);CHECK_EQ_INT(rmdir(empty),0);CHECK_EQ_INT(rmdir(project),0);
    CHECK_EQ_INT(open_count(),before);CHECK_EQ_INT(rmdir(root),0);
}
int main(void)
{
    char root[]="/tmp/hb-rdp-files-XXXXXX";CHECK(mkdtemp(root)!=NULL);
    char first[PATH_MAX],second[PATH_MAX],sparse[PATH_MAX],missing[PATH_MAX];
    snprintf(first,sizeof first,"%s/notes \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x98\x80.md",root);
    snprintf(second,sizeof second,"%s/empty.txt",root);snprintf(sparse,sizeof sparse,"%s/large.bin",root);snprintf(missing,sizeof missing,"%s/missing.txt",root);
    file_at(first,"Precise source data\n");file_at(second,"");
    const char *paths[]={first,second};int before=open_count();
    hb_rd_file_offer *offer=hb__rd_file_offer_new(paths,2);CHECK(offer!=NULL);CHECK_EQ_INT(hb__rd_file_offer_count(offer),2);
    if(offer){
        uint8_t *bytes=NULL;size_t length=0;
        CHECK(hb__rd_file_offer_descriptor(offer,&bytes,&length));CHECK_EQ_INT(length,4+592*2);
        FILEDESCRIPTORW *descriptors=NULL;UINT32 count=0;
        CHECK_EQ_INT(cliprdr_parse_file_list(bytes,(UINT32)length,&descriptors,&count),0);CHECK_EQ_INT(count,2);
        if(descriptors&&count==2){
            char *name=ConvertWCharToUtf8Alloc(descriptors[0].cFileName,NULL);CHECK_EQ_STR(name,strrchr(first,'/')+1);free(name);
            CHECK_EQ_INT(descriptors[0].nFileSizeLow,20);CHECK_EQ_INT(descriptors[0].nFileSizeHigh,0);
            CHECK_EQ_INT(descriptors[1].nFileSizeLow,0);
        }
        free(descriptors);free(bytes);bytes=NULL;
        CHECK(hb__rd_file_offer_read(offer,0,8,6,&bytes,&length));CHECK_EQ_INT(length,6);if(length==6)CHECK(!memcmp(bytes,"source",6));free(bytes);
        CHECK(hb__rd_file_offer_read(offer,1,0,100,&bytes,&length));CHECK(bytes==NULL);CHECK_EQ_INT(length,0);
        CHECK(!hb__rd_file_offer_read(offer,0,UINT64_MAX,1,&bytes,&length));CHECK(bytes==NULL);CHECK_EQ_INT(length,0);
        CHECK(!hb__rd_file_offer_read(offer,0,0,HB_RD_FILE_CHUNK_LIMIT+1,&bytes,&length));
        uint64_t size=123;CHECK(!hb__rd_file_offer_size(offer,2,&size));CHECK_EQ_INT(size,0);
        int fd=open(first,O_WRONLY);CHECK(fd>=0);
        if(fd>=0){
            CHECK_EQ_INT(write(fd,"Changed source data\n",20),20);
            struct timespec times[2]={{.tv_sec=1,.tv_nsec=2},{.tv_sec=3,.tv_nsec=4}};CHECK_EQ_INT(futimens(fd,times),0);
            struct stat stamp;CHECK_EQ_INT(fstat(fd,&stamp),0);CHECK_EQ_INT(stamp.st_size,20);close(fd);
        }
        CHECK(!hb__rd_file_offer_read(offer,0,0,7,&bytes,&length));CHECK(bytes==NULL);
        CHECK(!hb__rd_file_offer_descriptor(offer,&bytes,&length));CHECK(bytes==NULL);CHECK_EQ_INT(length,0);
        hb__rd_file_offer_free(offer);
    }
    CHECK_EQ_INT(open_count(),before);
    /* Replacing the selected pathname cannot redirect reads into the new file. */
    const char *one_source[]={first};offer=hb__rd_file_offer_new(one_source,1);CHECK(offer!=NULL);
    char previous[PATH_MAX];snprintf(previous,sizeof previous,"%s/previous.md",root);
    CHECK_EQ_INT(rename(first,previous),0);file_at(first,"Wrong replacement data");
    if(offer){
        uint8_t *bytes=NULL;size_t length=0;
        if(hb__rd_file_offer_read(offer,0,0,64,&bytes,&length)){CHECK_EQ_INT(length,20);if(length==20)CHECK(!memcmp(bytes,"Changed source data\n",20));}
        else {CHECK(bytes==NULL);CHECK_EQ_INT(length,0);}
        free(bytes);hb__rd_file_offer_free(offer);
    }
    unlink(previous);CHECK_EQ_INT(open_count(),before);
    const char *partial[]={second,missing};CHECK(hb__rd_file_offer_new(partial,2)==NULL);CHECK_EQ_INT(open_count(),before);
    CHECK(hb__rd_file_offer_new(paths,HB_RD_FILE_OFFER_LIMIT+1)==NULL);CHECK(hb__rd_file_offer_new(paths,0)==NULL);

    int fd=open(sparse,O_CREAT|O_EXCL|O_RDWR,0600);CHECK(fd>=0);
    uint64_t offset=UINT64_C(1)<<32;
    if(fd>=0){CHECK_EQ_INT(ftruncate(fd,(off_t)(offset+17)),0);CHECK_EQ_INT(pwrite(fd,"hi",2,(off_t)(offset+15)),2);close(fd);}
    const char *large[]={sparse};offer=hb__rd_file_offer_new(large,1);CHECK(offer!=NULL);
    if(offer){
        uint64_t size=0;CHECK(hb__rd_file_offer_size(offer,0,&size));CHECK(size==offset+17);
        uint8_t *descriptor=NULL;size_t descriptor_size=0;
        CHECK(hb__rd_file_offer_descriptor(offer,&descriptor,&descriptor_size));CHECK_EQ_INT(descriptor_size,596);
        FILEDESCRIPTORW *list=NULL;UINT32 count=0;
        if(descriptor){CHECK_EQ_INT(cliprdr_parse_file_list(descriptor,(UINT32)descriptor_size,&list,&count),0);CHECK_EQ_INT(count,1);
            if(list&&count==1){CHECK_EQ_INT(list[0].nFileSizeHigh,1);CHECK_EQ_INT(list[0].nFileSizeLow,17);}}
        free(list);free(descriptor);
        uint8_t *bytes=NULL;size_t length=0;CHECK(hb__rd_file_offer_read(offer,0,offset,32,&bytes,&length));CHECK_EQ_INT(length,17);
        if(length==17){CHECK_EQ_INT(bytes[14],0);CHECK_EQ_INT(bytes[15],'h');CHECK_EQ_INT(bytes[16],'i');}free(bytes);
        CHECK(hb__rd_file_offer_read(offer,0,0,HB_RD_FILE_CHUNK_LIMIT,&bytes,&length));CHECK_EQ_INT(length,HB_RD_FILE_CHUNK_LIMIT);
        if(length==HB_RD_FILE_CHUNK_LIMIT){CHECK_EQ_INT(bytes[0],0);CHECK_EQ_INT(bytes[length-1],0);}free(bytes);
        hb__rd_file_offer_free(offer);
    }
    const char *invalid[]={"CON.txt","CON .txt","aux","COM1.log","LPT\xc2\xb9.txt","bad:name.txt","trailing.","trailing ","CONIN$","CONOUT$ .txt","bad\\name.txt",
                           "COM0.log","lpt0","Clock$ .txt","bad\xc2\x85name"};
    for(size_t i=0;i<sizeof invalid/sizeof *invalid;i++){
        char path[PATH_MAX];snprintf(path,sizeof path,"%s/%s",root,invalid[i]);file_at(path,"");const char *one[]={path};
        CHECK(hb__rd_file_offer_new(one,1)==NULL);unlink(path);
    }
    char link[PATH_MAX],fifo[PATH_MAX],duplicate[PATH_MAX];snprintf(link,sizeof link,"%s/link.txt",root);snprintf(fifo,sizeof fifo,"%s/fifo.txt",root);snprintf(duplicate,sizeof duplicate,"%s/EMPTY.TXT",root);
    CHECK_EQ_INT(symlink(second,link),0);CHECK_EQ_INT(mkfifo(fifo,0600),0);if(access(duplicate,F_OK))file_at(duplicate,"");
    for(size_t i=0;i<2;i++){const char *one[]={ (const char *[]){link,fifo}[i] };CHECK(hb__rd_file_offer_new(one,1)==NULL);}
    const char *collision[]={second,duplicate};CHECK(hb__rd_file_offer_new(collision,2)==NULL);CHECK_EQ_INT(open_count(),before);
    /* Windows case comparison must also cover non-ASCII basenames. Separate
     * source directories keep this test valid on case-insensitive Mac volumes. */
    char left[PATH_MAX],right[PATH_MAX],left_file[PATH_MAX],right_file[PATH_MAX];
    snprintf(left,sizeof left,"%s/source-left",root);snprintf(right,sizeof right,"%s/source-right",root);
    CHECK_EQ_INT(mkdir(left,0700),0);CHECK_EQ_INT(mkdir(right,0700),0);
    const char *pairs[][2]={{"\xc3\x84.txt","\xc3\xa4.TXT"},{"\xce\xa3.txt","\xcf\x83.txt"},{"\xd0\x91.txt","\xd0\xb1.txt"}};
    for(size_t i=0;i<sizeof pairs/sizeof pairs[0];i++){
        snprintf(left_file,sizeof left_file,"%s/%s",left,pairs[i][0]);snprintf(right_file,sizeof right_file,"%s/%s",right,pairs[i][1]);
        file_at(left_file,"");file_at(right_file,"");const char *sources[]={left_file,right_file};
        offer=hb__rd_file_offer_new(sources,2);CHECK(offer==NULL);hb__rd_file_offer_free(offer);
        unlink(left_file);unlink(right_file);CHECK_EQ_INT(open_count(),before);
    }
    CHECK_EQ_INT(rmdir(left),0);CHECK_EQ_INT(rmdir(right),0);
    unlink(first);unlink(second);unlink(sparse);unlink(link);unlink(fifo);unlink(duplicate);CHECK_EQ_INT(rmdir(root),0);
    directories();printf("rd_file_offer: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
