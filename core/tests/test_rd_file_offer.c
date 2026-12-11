#include "../src/rd_file_offer.h"
#include "test.h"
#include <freerdp/utils/cliprdr_utils.h>
#include <winpr/string.h>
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
    const char *invalid[]={"CON.txt","CON .txt","aux","COM1.log","LPT\xc2\xb9.txt","bad:name.txt","trailing.","trailing ","CONIN$","CONOUT$ .txt","bad\\name.txt"};
    for(size_t i=0;i<sizeof invalid/sizeof *invalid;i++){
        char path[PATH_MAX];snprintf(path,sizeof path,"%s/%s",root,invalid[i]);file_at(path,"");const char *one[]={path};
        CHECK(hb__rd_file_offer_new(one,1)==NULL);unlink(path);
    }
    char link[PATH_MAX],fifo[PATH_MAX],duplicate[PATH_MAX];snprintf(link,sizeof link,"%s/link.txt",root);snprintf(fifo,sizeof fifo,"%s/fifo.txt",root);snprintf(duplicate,sizeof duplicate,"%s/EMPTY.TXT",root);
    CHECK_EQ_INT(symlink(second,link),0);CHECK_EQ_INT(mkfifo(fifo,0600),0);if(access(duplicate,F_OK))file_at(duplicate,"");
    for(size_t i=0;i<3;i++){const char *one[]={ (const char *[]){link,fifo,root}[i] };CHECK(hb__rd_file_offer_new(one,1)==NULL);}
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
    printf("rd_file_offer: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
