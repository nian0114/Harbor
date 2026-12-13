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
#include <dirent.h>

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
static FILEDESCRIPTORW directory(const char *name)
{FILEDESCRIPTORW d=entry(name,0);d.dwFlags&=~FD_FILESIZE;d.dwFileAttributes=FILE_ATTRIBUTE_DIRECTORY;return d;}
static hb_rd_remote_files *parse_tree(FILEDESCRIPTORW *entries,uint32_t count,bool huge)
{
    BYTE *bytes=NULL;UINT32 length=0;
    CHECK_EQ_INT(cliprdr_serialize_file_list_ex(CB_STREAM_FILECLIP_ENABLED|CB_HUGE_FILE_SUPPORT_ENABLED,entries,count,&bytes,&length),0);
    hb_rd_remote_files *files=hb__rd_remote_files_parse_tree(bytes,length,huge);free(bytes);return files;
}
static int child_count(const char *path)
{
    DIR *dir=opendir(path);CHECK(dir!=NULL);if(!dir)return -1;int count=0;struct dirent *entry;
    while((entry=readdir(dir)))if(strcmp(entry->d_name,".")&&strcmp(entry->d_name,".."))count++;
    closedir(dir);return count;
}
static int open_count(void)
{int count=0;for(int fd=0;fd<1024;fd++)if(fcntl(fd,F_GETFD)>=0)count++;return count;}
static void directory_receives(void)
{
    int before=open_count();char root[]="/tmp/hb-rdp-tree-receive-XXXXXX";CHECK(mkdtemp(root)!=NULL);
    FILEDESCRIPTORW list[]={entry("Project\\sub\\data.txt",4),directory("Project"),directory("Project\\empty"),
        directory("Project\\sub"),entry("Project\\zero.txt",0),entry("other.txt",1)};
    hb_rd_remote_files *files=parse_tree(list,6,true);CHECK(files!=NULL);if(!files){rmdir(root);return;}
    CHECK_EQ_INT(child_count(root),0);CHECK_EQ_INT(hb__rd_remote_file_parent(files,0),3);CHECK_EQ_INT(hb__rd_remote_file_parent(files,3),1);
    CHECK_EQ_INT(hb__rd_remote_file_parent(files,1),UINT32_MAX);CHECK(hb__rd_remote_file_directory(files,1));CHECK(!hb__rd_remote_file_directory(files,0));
    uint64_t size=0;CHECK(hb__rd_remote_file_total(files,1,&size));CHECK_EQ_INT(size,4);CHECK(hb__rd_remote_file_size(files,1,&size));CHECK_EQ_INT(size,0);
    CHECK(!hb__rd_remote_file_total(files,6,&size));CHECK_EQ_INT(size,0);
    char target[PATH_MAX],payload[PATH_MAX],empty[PATH_MAX],zero[PATH_MAX],sub[PATH_MAX];
    snprintf(target,sizeof target,"%s/Received",root);snprintf(sub,sizeof sub,"%s/sub",target);
    snprintf(payload,sizeof payload,"%s/data.txt",sub);snprintf(empty,sizeof empty,"%s/empty",target);snprintf(zero,sizeof zero,"%s/zero.txt",target);
    hb_rd_tree_sink *tree=hb__rd_tree_sink_new(target,files,1);CHECK(tree!=NULL);CHECK(access(target,F_OK)!=0);
    if(tree){
        uint32_t index=99;uint64_t offset=99;
        CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),1);CHECK_EQ_INT(index,0);CHECK_EQ_INT(offset,0);CHECK_EQ_INT(size,4);
        CHECK(hb__rd_tree_sink_write(tree,(const BYTE *)"ab",2));CHECK_EQ_INT(hb__rd_tree_sink_done(tree),2);CHECK(access(target,F_OK)!=0);
        CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),1);CHECK_EQ_INT(index,0);CHECK_EQ_INT(offset,2);
        CHECK(hb__rd_tree_sink_write(tree,(const BYTE *)"cd",2));CHECK(access(target,F_OK)!=0);
        CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),0);CHECK_EQ_INT(hb__rd_tree_sink_done(tree),4);
        CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),0);CHECK(!hb__rd_tree_sink_write(tree,(const BYTE *)"x",1));hb__rd_tree_sink_free(tree);
        struct stat stamp;CHECK_EQ_INT(lstat(target,&stamp),0);CHECK(S_ISDIR(stamp.st_mode));CHECK_EQ_INT(stamp.st_mode&0777,0700);
        CHECK_EQ_INT(lstat(empty,&stamp),0);CHECK(S_ISDIR(stamp.st_mode));CHECK_EQ_INT(lstat(zero,&stamp),0);CHECK_EQ_INT(stamp.st_size,0);
        int fd=open(payload,O_RDONLY);CHECK(fd>=0);char bytes[5]={0};if(fd>=0){CHECK_EQ_INT(read(fd,bytes,5),4);CHECK_EQ_STR(bytes,"abcd");close(fd);}
        CHECK_EQ_INT(lstat(payload,&stamp),0);CHECK_EQ_INT(stamp.st_mode&0777,0600);
        CHECK_EQ_INT(child_count(target),3);CHECK_EQ_INT(child_count(root),1);
    }
    CHECK(hb__rd_tree_sink_new(target,files,1)==NULL);
    char cancelled[PATH_MAX];snprintf(cancelled,sizeof cancelled,"%s/cancelled",root);
    tree=hb__rd_tree_sink_new(cancelled,files,1);CHECK(tree!=NULL);
    if(tree){uint32_t index;uint64_t offset;CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),1);CHECK(hb__rd_tree_sink_write(tree,(const BYTE *)"ab",2));hb__rd_tree_sink_free(tree);}
    CHECK(access(cancelled,F_OK)!=0);CHECK_EQ_INT(child_count(root),1);
    tree=hb__rd_tree_sink_new(cancelled,files,1);CHECK(tree!=NULL);
    if(tree){uint32_t index;uint64_t offset;CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),1);
        CHECK(!hb__rd_tree_sink_write(tree,(const BYTE *)"extra",5));CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),-1);hb__rd_tree_sink_free(tree);}
    CHECK(access(cancelled,F_OK)!=0);CHECK_EQ_INT(child_count(root),1);
    /* An existing destination, including one created after preparation, is
     * never replaced or removed during cleanup. */
    tree=hb__rd_tree_sink_new(cancelled,files,1);CHECK(tree!=NULL);CHECK_EQ_INT(mkdir(cancelled,0700),0);
    if(tree){uint32_t index;uint64_t offset;CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),1);
        CHECK(hb__rd_tree_sink_write(tree,(const BYTE *)"abcd",4));CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),-1);hb__rd_tree_sink_free(tree);}
    CHECK_EQ_INT(child_count(cancelled),0);CHECK_EQ_INT(rmdir(cancelled),0);CHECK_EQ_INT(child_count(root),1);
    CHECK_EQ_INT(symlink(target,cancelled),0);CHECK(hb__rd_tree_sink_new(cancelled,files,1)==NULL);CHECK_EQ_INT(unlink(cancelled),0);
    char parent_alias[PATH_MAX],linked[PATH_MAX];snprintf(parent_alias,sizeof parent_alias,"%s/alias",root);CHECK_EQ_INT(symlink(target,parent_alias),0);
    snprintf(linked,sizeof linked,"%s/no",parent_alias);CHECK(hb__rd_tree_sink_new(linked,files,1)==NULL);unlink(parent_alias);
    /* Empty directories and selected nested subtrees use the same publication. */
    tree=hb__rd_tree_sink_new(cancelled,files,2);CHECK(tree!=NULL);
    if(tree){uint32_t index;uint64_t offset;CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),0);CHECK_EQ_INT(hb__rd_tree_sink_done(tree),0);hb__rd_tree_sink_free(tree);}
    CHECK_EQ_INT(child_count(cancelled),0);CHECK_EQ_INT(rmdir(cancelled),0);
    tree=hb__rd_tree_sink_new(cancelled,files,3);CHECK(tree!=NULL);
    if(tree){uint32_t index;uint64_t offset;CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),1);CHECK_EQ_INT(index,0);
        CHECK(hb__rd_tree_sink_write(tree,(const BYTE *)"abcd",4));CHECK_EQ_INT(hb__rd_tree_sink_next(tree,&index,&offset,&size),0);hb__rd_tree_sink_free(tree);}
    snprintf(linked,sizeof linked,"%s/data.txt",cancelled);CHECK(access(linked,F_OK)==0);CHECK_EQ_INT(child_count(cancelled),1);unlink(linked);rmdir(cancelled);
    unlink(payload);unlink(zero);rmdir(sub);rmdir(empty);rmdir(target);hb__rd_remote_files_free(files);
    /* Every component is validated and must have an exact directory parent. */
    const char *bad[]={"..\\escape","Project\\..\\escape","Project\\\\file","\\absolute","Project/escape","Project\\CON","C:\\file"};
    for(size_t i=0;i<sizeof bad/sizeof bad[0];i++){
        FILEDESCRIPTORW invalid[]={directory("Project"),entry(bad[i],0)};files=parse_tree(invalid,2,true);CHECK(files==NULL);hb__rd_remote_files_free(files);
    }
    FILEDESCRIPTORW orphan[]={entry("missing\\file",0)};files=parse_tree(orphan,1,true);CHECK(files==NULL);hb__rd_remote_files_free(files);
    FILEDESCRIPTORW mismatch[]={directory("Project"),entry("project\\file",0)};files=parse_tree(mismatch,2,true);CHECK(files==NULL);hb__rd_remote_files_free(files);
    FILEDESCRIPTORW not_parent[]={entry("Project",0),entry("Project\\file",0)};files=parse_tree(not_parent,2,true);CHECK(files==NULL);hb__rd_remote_files_free(files);
    FILEDESCRIPTORW duplicate[]={directory("Project"),entry("Project\\file",0),entry("Project\\FILE",0)};files=parse_tree(duplicate,3,true);CHECK(files==NULL);hb__rd_remote_files_free(files);
    FILEDESCRIPTORW sized_dir=directory("Project");sized_dir.dwFlags|=FD_FILESIZE;sized_dir.nFileSizeLow=1;
    files=parse_tree(&sized_dir,1,true);CHECK(files==NULL);hb__rd_remote_files_free(files);
    FILEDESCRIPTORW huge[]={directory("Project"),entry("Project\\large",UINT64_C(1)<<31)};files=parse_tree(huge,2,false);CHECK(files==NULL);hb__rd_remote_files_free(files);
    huge[1]=entry("Project\\large",UINT64_C(1)<<40);FILEDESCRIPTORW totals[]={huge[0],huge[1],entry("Project\\other",UINT64_C(1)<<40)};
    files=parse_tree(totals,3,true);CHECK(files!=NULL);CHECK(hb__rd_remote_file_total(files,0,&size));CHECK(size==(UINT64_C(2)<<40));hb__rd_remote_files_free(files);
    CHECK_EQ_INT(child_count(root),0);CHECK_EQ_INT(rmdir(root),0);CHECK_EQ_INT(open_count(),before);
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
    /* A moved partial can be replaced before cancellation or publication. */
    for(int finish=0;finish<2;finish++){
        sink=hb__rd_file_sink_new(empty,4);CHECK(sink!=NULL);
        CHECK(hb__rd_file_sink_write(sink,(const BYTE *)"data",4));
        DIR *dir=opendir(root);CHECK(dir!=NULL);
        char partial[PATH_MAX]={0};struct dirent *entry;
        while(dir&&(entry=readdir(dir)))if(strstr(entry->d_name,".partial"))
            snprintf(partial,sizeof partial,"%s/%s",root,entry->d_name);
        if(dir)closedir(dir);
        snprintf(moved,sizeof moved,"%s/moved",root);
        CHECK_EQ_INT(rename(partial,moved),0);
        fd=open(partial,O_CREAT|O_EXCL|O_WRONLY,0600);CHECK(fd>=0);
        CHECK_EQ_INT(write(fd,"keep",4),4);close(fd);
        if(finish)CHECK(!hb__rd_file_sink_finish(sink));
        hb__rd_file_sink_free(sink);
        fd=open(partial,O_RDONLY);CHECK(fd>=0);
        if(fd>=0){CHECK_EQ_INT(read(fd,data,4),4);CHECK(!memcmp(data,"keep",4));close(fd);}
        CHECK(access(empty,F_OK)!=0);unlink(partial);unlink(moved);
    }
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
    directory_receives();printf("rd_file_receive: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
