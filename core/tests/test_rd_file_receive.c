#include "../src/rd_file_receive.h"
#include "harbor/common.h"
#include "test.h"
#include <freerdp/utils/cliprdr_utils.h>
#include <freerdp/channels/cliprdr.h>
#include <winpr/string.h>
#include <winpr/file.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <limits.h>

static hb_rd_remote_files *parse(FILEDESCRIPTORW *entries,uint32_t count,bool huge)
{
    BYTE *bytes=NULL;UINT32 length=0;
    CHECK_EQ_INT(cliprdr_serialize_file_list_ex(CB_STREAM_FILECLIP_ENABLED|CB_HUGE_FILE_SUPPORT_ENABLED,entries,count,&bytes,&length),0);
    hb_rd_remote_files *files=hb__rd_remote_files_parse(bytes,length,huge);free(bytes);return files;
}
static FILEDESCRIPTORW entry(const char *name,uint64_t size)
{
    FILEDESCRIPTORW d={.dwFlags=FD_ATTRIBUTES|FD_FILESIZE|FD_UNICODE,.dwFileAttributes=FILE_ATTRIBUTE_NORMAL,
                      .nFileSizeLow=(UINT32)size,.nFileSizeHigh=(UINT32)(size>>32)};
    size_t n=0;WCHAR *wide=ConvertUtf8ToWCharAlloc(name,&n);CHECK(wide!=NULL);CHECK(n<260);
    if(wide&&n<260)memcpy(d.cFileName,wide,n*sizeof *wide);free(wide);return d;
}
int main(void)
{
    CHECK_EQ_INT(hb_core_init(),0);
    FILEDESCRIPTORW entries[]={entry("notes \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x98\x80.md",17),entry("empty.txt",0),entry("large.bin",(UINT64_C(1)<<32)+7)};
    hb_rd_remote_files *files=parse(entries,3,true);CHECK(files!=NULL);
    CHECK_EQ_INT(hb__rd_remote_files_count(files),3);CHECK_EQ_STR(hb__rd_remote_file_name(files,0),"notes \xe4\xb8\xad\xe6\x96\x87 \xf0\x9f\x98\x80.md");
    uint64_t size=0;CHECK(hb__rd_remote_file_size(files,2,&size));CHECK(size==(UINT64_C(1)<<32)+7);
    CHECK(hb__rd_remote_file_size(files,1,&size));CHECK_EQ_INT(size,0);
    CHECK(!hb__rd_remote_file_size(files,3,&size));CHECK(hb__rd_remote_file_name(files,3)==NULL);hb__rd_remote_files_free(files);
    CHECK(parse(entries,3,false)==NULL);
    FILEDESCRIPTORW boundary=entry("legacy.bin",UINT64_C(1)<<31);CHECK(parse(&boundary,1,false)==NULL);
    boundary.nFileSizeLow--;files=parse(&boundary,1,false);CHECK(files!=NULL);hb__rd_remote_files_free(files);
    BYTE *wire=NULL;UINT32 length=0;CHECK_EQ_INT(cliprdr_serialize_file_list_ex(CB_STREAM_FILECLIP_ENABLED|CB_HUGE_FILE_SUPPORT_ENABLED,entries,3,&wire,&length),0);
    CHECK(hb__rd_remote_files_parse(wire,length-1,true)==NULL);CHECK(hb__rd_remote_files_parse(wire,3,true)==NULL);
    BYTE *extra=calloc(1,length+1);memcpy(extra,wire,length);CHECK(hb__rd_remote_files_parse(extra,length+1,true)==NULL);free(extra);
    wire[0]=HB_RD_FILE_OFFER_LIMIT+1;CHECK(hb__rd_remote_files_parse(wire,length,true)==NULL);free(wire);
    const char *bad[]={"../notes","dir\\file.txt","/absolute","C:\\notes","CON.txt","trailing.",".","bad:name"};
    for(size_t i=0;i<sizeof bad/sizeof *bad;i++){FILEDESCRIPTORW d=entry(bad[i],1);CHECK(parse(&d,1,true)==NULL);}
    for(size_t i=0;i<3;i++){
        FILEDESCRIPTORW d=entry("ordinary.txt",1);d.dwFileAttributes=(UINT32[]){FILE_ATTRIBUTE_DIRECTORY,FILE_ATTRIBUTE_REPARSE_POINT,FILE_ATTRIBUTE_DEVICE}[i];
        CHECK(parse(&d,1,true)==NULL);
    }
    FILEDESCRIPTORW d=entry("ordinary.txt",1);d.dwFlags&=~FD_FILESIZE;CHECK(parse(&d,1,true)==NULL);
    d=entry("ordinary.txt",1);d.dwFlags&=~FD_ATTRIBUTES;CHECK(parse(&d,1,true)==NULL);
    d=entry("huge.bin",(UINT64_C(1)<<40)+1);CHECK(parse(&d,1,true)==NULL);
    d=entry("broken.txt",1);d.cFileName[0]=0xd800;d.cFileName[1]=0;CHECK(parse(&d,1,true)==NULL);
    d=entry("broken.txt",1);d.cFileName[0]=0xdc00;CHECK(parse(&d,1,true)==NULL);
    d=entry("broken.txt",1);for(int i=0;i<260;i++)d.cFileName[i]='a';CHECK(parse(&d,1,true)==NULL);
    FILEDESCRIPTORW duplicate[]={entry("empty.txt",0),entry("EMPTY.TXT",2)};CHECK(parse(duplicate,2,true)==NULL);
    const char *pairs[][2]={{"\xc3\x84.txt","\xc3\xa4.TXT"},{"\xce\xa3.txt","\xcf\x83.txt"},{"\xd0\x91.txt","\xd0\xb1.txt"}};
    for(size_t i=0;i<sizeof pairs/sizeof pairs[0];i++){
        FILEDESCRIPTORW folded[]={entry(pairs[i][0],0),entry(pairs[i][1],0)};
        files=parse(folded,2,true);CHECK(files==NULL);hb__rd_remote_files_free(files);
    }

    char root[]="/tmp/hb-rdp-receive-XXXXXX";CHECK(mkdtemp(root)!=NULL);
    char target[PATH_MAX],empty[PATH_MAX],alias[PATH_MAX],moved[PATH_MAX];
    snprintf(target,sizeof target,"%s/payload file.bin",root);snprintf(empty,sizeof empty,"%s/empty.txt",root);
    size_t chunk=HB_RD_FILE_CHUNK_LIMIT;BYTE *data=malloc(chunk);CHECK(data!=NULL);
    for(size_t i=0;i<chunk;i++)data[i]=(BYTE)(i%251);
    hb_rd_file_sink *sink=hb__rd_file_sink_new(target,chunk*2+17);CHECK(sink!=NULL);
    CHECK(access(target,F_OK)!=0);CHECK(hb__rd_file_sink_write(sink,data,chunk));CHECK(access(target,F_OK)!=0);
    CHECK(!hb__rd_file_sink_finish(sink));CHECK(hb__rd_file_sink_write(sink,data,chunk));CHECK(hb__rd_file_sink_write(sink,data,17));
    CHECK_EQ_INT(hb__rd_file_sink_done(sink),chunk*2+17);CHECK(hb__rd_file_sink_finish(sink));CHECK(!hb__rd_file_sink_finish(sink));hb__rd_file_sink_free(sink);
    int fd=open(target,O_RDONLY);CHECK(fd>=0);struct stat stat;CHECK_EQ_INT(fstat(fd,&stat),0);CHECK_EQ_INT(stat.st_size,chunk*2+17);CHECK_EQ_INT(stat.st_mode&0777,0600);
    BYTE *got=malloc(chunk);CHECK(got!=NULL);CHECK_EQ_INT(read(fd,got,chunk),chunk);CHECK(!memcmp(data,got,chunk));
    CHECK_EQ_INT(read(fd,got,chunk),chunk);CHECK(!memcmp(data,got,chunk));CHECK_EQ_INT(read(fd,got,chunk),17);CHECK(!memcmp(data,got,17));close(fd);free(got);
    CHECK(hb__rd_file_sink_new(target,0)==NULL);
    sink=hb__rd_file_sink_new(empty,0);CHECK(sink!=NULL);CHECK(hb__rd_file_sink_finish(sink));hb__rd_file_sink_free(sink);CHECK_EQ_INT(lstat(empty,&stat),0);CHECK_EQ_INT(stat.st_size,0);unlink(empty);
    /* Short/oversized/cancelled transfers never publish or leave partials. */
    sink=hb__rd_file_sink_new(empty,10);CHECK(sink!=NULL);CHECK(hb__rd_file_sink_write(sink,data,4));CHECK(!hb__rd_file_sink_finish(sink));hb__rd_file_sink_free(sink);CHECK(access(empty,F_OK)!=0);
    sink=hb__rd_file_sink_new(empty,10);CHECK(sink!=NULL);CHECK(!hb__rd_file_sink_write(sink,data,11));CHECK(!hb__rd_file_sink_write(sink,data,10));CHECK(!hb__rd_file_sink_finish(sink));hb__rd_file_sink_free(sink);
    sink=hb__rd_file_sink_new(empty,chunk+1);CHECK(sink!=NULL);CHECK(!hb__rd_file_sink_write(sink,data,chunk+1));hb__rd_file_sink_free(sink);
    sink=hb__rd_file_sink_new(empty,10);CHECK(sink!=NULL);CHECK(hb__rd_file_sink_write(sink,data,10));
    fd=open(empty,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0);CHECK_EQ_INT(write(fd,"keep",4),4);close(fd);
    CHECK(!hb__rd_file_sink_finish(sink));hb__rd_file_sink_free(sink);fd=open(empty,O_RDONLY);CHECK_EQ_INT(read(fd,data,8),4);CHECK(!memcmp(data,"keep",4));close(fd);unlink(empty);
    CHECK_EQ_INT(symlink(target,empty),0);CHECK(hb__rd_file_sink_new(empty,1)==NULL);unlink(empty);
    snprintf(alias,sizeof alias,"%s-link",root);CHECK_EQ_INT(symlink(root,alias),0);
    char linked[PATH_MAX];snprintf(linked,sizeof linked,"%s/no.txt",alias);CHECK(hb__rd_file_sink_new(linked,1)==NULL);unlink(alias);
    /* A changed parent pathname cannot redirect a live transfer. */
    sink=hb__rd_file_sink_new(empty,4);CHECK(sink!=NULL);snprintf(moved,sizeof moved,"%s-moved",root);
    CHECK_EQ_INT(rename(root,moved),0);CHECK_EQ_INT(mkdir(root,0700),0);CHECK(hb__rd_file_sink_write(sink,(const BYTE *)"data",4));CHECK(hb__rd_file_sink_finish(sink));hb__rd_file_sink_free(sink);CHECK(access(empty,F_OK)!=0);CHECK_EQ_INT(rmdir(root),0);
    snprintf(empty,sizeof empty,"%s/empty.txt",moved);snprintf(target,sizeof target,"%s/payload file.bin",moved);
    unlink(empty);unlink(target);CHECK_EQ_INT(rmdir(moved),0);free(data);
    printf("rd_file_receive: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
