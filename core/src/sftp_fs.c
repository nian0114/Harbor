#include "sftp_fs.h"
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <time.h>
#include <sodium.h>
#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <aclapi.h>
#include <io.h>
#include <wchar.h>

struct hb_sf_dir { HANDLE handle; WIN32_FIND_DATAW entry; int first; };
static int win_error(void)
{
    DWORD error = GetLastError();
    errno = error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND ? ENOENT :
        error == ERROR_ALREADY_EXISTS || error == ERROR_FILE_EXISTS ? EEXIST :
        error == ERROR_ACCESS_DENIED || error == ERROR_SHARING_VIOLATION ? EACCES : EIO;
    return -1;
}
static wchar_t *wide(const char *path)
{
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    wchar_t *p = n ? malloc((size_t)n * sizeof(*p)) : NULL;
    if (!p) { errno = n ? ENOMEM : EINVAL; return NULL; }
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, p, n)) {
        free(p); errno = EINVAL; return NULL;
    }
    return p;
}
static int namespace_path(const wchar_t *p)
{
    /* Accept either separator spelling, including paths normalized to '/'. */
    return (p[0] == L'/' || p[0] == L'\\') &&
        (p[1] == L'/' || p[1] == L'\\') &&
        (p[2] == L'?' || p[2] == L'.') && (p[3] == L'/' || p[3] == L'\\');
}
/* Refuse existing reparse points in local ancestors. This check does not
 * lock the directory tree against concurrent changes by another process. */
static wchar_t *checked(const char *path, int allow_leaf_link)
{
    wchar_t *p = wide(path);
    if (!p) return NULL;
    if (namespace_path(p)) {free(p);errno=EINVAL;return NULL;}
    for (size_t i = 0;; ++i) {
        wchar_t c = p[i];
        if (c == L'/' || c == L'\\' || !c) {
            p[i] = 0;
            DWORD a = i ? GetFileAttributesW(p) : INVALID_FILE_ATTRIBUTES;
            p[i] = c;
            if (a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_REPARSE_POINT)
                && (c || !allow_leaf_link)) { free(p); errno=EACCES; return NULL; }
            if (!c) break;
        }
    }
    return p;
}
char *hb_sf_local_path(const char *path)
{
    wchar_t *p=wide(path);
    if(!p) return NULL;
    if(namespace_path(p)) {free(p);errno=EINVAL;return NULL;}
    DWORD n=GetFullPathNameW(p,0,NULL,NULL);
    wchar_t *full=n?malloc((size_t)n*sizeof(*full)):NULL;
    if(!full) {free(p);errno=ENOMEM;return NULL;}
    DWORD got=GetFullPathNameW(p,n,full,NULL); free(p);
    if(!got || got>=n) {free(full);win_error();return NULL;}
    int bytes=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,full,-1,NULL,0,NULL,NULL);
    char *out=bytes?malloc((size_t)bytes):NULL;
    if(out) WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,full,-1,out,bytes,NULL,NULL);
    free(full);
    if(!out) {errno=ENOMEM;return NULL;}
    for(char *c=out;*c;++c) if(*c=='\\') *c='/';
    return out;
}
int hb_sf_local_name(const char *name)
{
    size_t n=strlen(name);
    if(!n || name[n-1]=='.' || name[n-1]==' ') return 0;
    for(const unsigned char *c=(const unsigned char *)name;*c;++c)
        if(*c<32 || strchr("<>:\"/\\|?*",*c)) return 0;
    size_t base=strcspn(name,".");
    char upper[8];
    if(base>=sizeof(upper)) return 1;
    for(size_t i=0;i<base;++i) upper[i]=(name[i]>='a'&&name[i]<='z')?name[i]-32:name[i];
    upper[base]=0;
    if(!strcmp(upper,"CON") || !strcmp(upper,"PRN") || !strcmp(upper,"AUX") || !strcmp(upper,"NUL")
        || (base==4 && (!memcmp(upper,"COM",3)||!memcmp(upper,"LPT",3)) && upper[3]>='1' && upper[3]<='9')) return 0;
    /* Win32 also treats superscript 1/2/3 as device numbers. */
    if(base==5 && (!memcmp(upper,"COM",3)||!memcmp(upper,"LPT",3))
       && (unsigned char)upper[3]==0xc2 && ((unsigned char)upper[4]==0xb9
       || (unsigned char)upper[4]==0xb2 || (unsigned char)upper[4]==0xb3)) return 0;
    return 1;
}
int hb_sf_lstat(const char *path,hb_sf_stat *out)
{
    wchar_t *p=checked(path,1); if(!p) return -1;
    WIN32_FILE_ATTRIBUTE_DATA a;
    BOOL ok=GetFileAttributesExW(p,GetFileExInfoStandard,&a);free(p);
    if(!ok) return win_error();
    memset(out,0,sizeof(*out));
    out->directory=(a.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0;
    out->link=(a.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)!=0;
    out->mode=out->directory?0040755:0100644;
    out->size=((uint64_t)a.nFileSizeHigh<<32)|a.nFileSizeLow;
    uint64_t ticks=((uint64_t)a.ftLastWriteTime.dwHighDateTime<<32)|a.ftLastWriteTime.dwLowDateTime;
    out->mtime=(int64_t)(ticks/10000000)-11644473600LL;
    return 0;
}
hb_sf_dir *hb_sf_opendir(const char *path)
{
    wchar_t *p=checked(path,0); if(!p) return NULL;
    size_t n=wcslen(p);
    wchar_t *pattern=malloc((n+3)*sizeof(*pattern));
    if(!pattern) {free(p);errno=ENOMEM;return NULL;}
    memcpy(pattern,p,n*sizeof(*p));free(p);
    pattern[n++]=L'/';pattern[n++]=L'*';pattern[n]=0;
    hb_sf_dir *d=calloc(1,sizeof(*d));
    if(!d) {free(pattern);errno=ENOMEM;return NULL;}
    d->handle=FindFirstFileW(pattern,&d->entry);free(pattern);
    if(d->handle==INVALID_HANDLE_VALUE) {free(d);win_error();return NULL;}
    d->first=1;return d;
}
int hb_sf_readdir(hb_sf_dir *d,char **name)
{
    if(!d->first && !FindNextFileW(d->handle,&d->entry))
        return GetLastError()==ERROR_NO_MORE_FILES?0:win_error();
    d->first=0;
    int n=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,d->entry.cFileName,-1,NULL,0,NULL,NULL);
    *name=n?malloc((size_t)n):NULL;
    if(!*name) {errno=n?ENOMEM:EINVAL;return -1;}
    WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,d->entry.cFileName,-1,*name,n,NULL,NULL);return 1;
}
void hb_sf_closedir(hb_sf_dir *d) {FindClose(d->handle);free(d);}
FILE *hb_sf_fopen(const char *path, int resume)
{
    wchar_t *p = checked(path, 0);
    if (!p) return NULL;
    if (!resume) {
        FILE *file = _wfopen(p, L"rb");
        free(p);
        return file;
    }
    HANDLE h = CreateFileW(p, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING,
                           FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    free(p);
    if (h == INVALID_HANDLE_VALUE) { win_error(); return NULL; }
    int fd = _open_osfhandle((intptr_t)h, _O_RDONLY | _O_BINARY);
    if (fd < 0) { CloseHandle(h); return NULL; }
    FILE *file = _fdopen(fd, "rb");
    if (!file) close(fd);
    return file;
}
static int disk_info(HANDLE h, BY_HANDLE_FILE_INFORMATION *info)
{
    return GetFileType(h) == FILE_TYPE_DISK && GetFileInformationByHandle(h, info) &&
        !(info->dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT));
}
int hb_sf_source_info(FILE *file, hb_sf_source *out)
{
    HANDLE h = (HANDLE)_get_osfhandle(_fileno(file));
    BY_HANDLE_FILE_INFORMATION info;
    FILE_BASIC_INFO basic;
    if (!disk_info(h, &info) ||
        !GetFileInformationByHandleEx(h, FileBasicInfo, &basic, sizeof basic)) return 0;
    *out = (hb_sf_source){
        .size = ((uint64_t)info.nFileSizeHigh << 32) | info.nFileSizeLow,
        .device = info.dwVolumeSerialNumber,
        .file_id = ((uint64_t)info.nFileIndexHigh << 32) | info.nFileIndexLow,
        .mtime = basic.LastWriteTime.QuadPart, .ctime = basic.ChangeTime.QuadPart
    };
    return 1;
}
/* Restrict new checkpoints to the current user. Require the same single-user
 * ACL on reopen and hold the file exclusively through prefix check and rename. */
static int private_checkpoint(HANDLE h, PSID user)
{
    PSID owner = NULL;
    PACL acl = NULL;
    PSECURITY_DESCRIPTOR sd = NULL;
    if (GetSecurityInfo(h, SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
                        &owner, NULL, &acl, NULL, &sd) != ERROR_SUCCESS) return 0;
    ACCESS_ALLOWED_ACE *ace = NULL;
    int ok = owner && EqualSid(owner, user) && acl && acl->AceCount == 1 &&
        GetAce(acl, 0, (void **)&ace) && ace->Header.AceType == ACCESS_ALLOWED_ACE_TYPE &&
        EqualSid(&ace->SidStart, user);
    LocalFree(sd);
    return ok;
}
int hb_sf_checkpoint(const char *path, uint64_t limit, uint64_t *offset)
{
    HANDLE token;
    DWORD length;
    union { TOKEN_USER user; BYTE bytes[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE]; } account;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return -1;
    BOOL ok = GetTokenInformation(token, TokenUser, &account, sizeof account, &length);
    CloseHandle(token);
    if (!ok) return -1;
    PSID user = account.user.User.Sid;
    union { ACL acl; BYTE bytes[sizeof(ACL) + sizeof(ACCESS_ALLOWED_ACE) + SECURITY_MAX_SID_SIZE]; } permissions;
    SECURITY_DESCRIPTOR sd;
    if (!InitializeAcl(&permissions.acl, sizeof permissions, ACL_REVISION) ||
        !AddAccessAllowedAce(&permissions.acl, ACL_REVISION, FILE_ALL_ACCESS, user) ||
        !InitializeSecurityDescriptor(&sd, SECURITY_DESCRIPTOR_REVISION) ||
        !SetSecurityDescriptorOwner(&sd, user, FALSE) ||
        !SetSecurityDescriptorDacl(&sd, TRUE, &permissions.acl, FALSE) ||
        !SetSecurityDescriptorControl(&sd, SE_DACL_PROTECTED, SE_DACL_PROTECTED)) return -1;
    SECURITY_ATTRIBUTES sa = { sizeof sa, &sd, FALSE };
    wchar_t *p = checked(path, 0);
    if (!p) return -1;
    HANDLE h = CreateFileW(p, GENERIC_READ | GENERIC_WRITE | DELETE, 0, &sa,
                           OPEN_ALWAYS, FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    free(p);
    if (h == INVALID_HANDLE_VALUE) return win_error();
    BY_HANDLE_FILE_INFORMATION info;
    if (!disk_info(h, &info) || info.nNumberOfLinks != 1 || !private_checkpoint(h, user)) {
        CloseHandle(h);
        return -1;
    }
    uint64_t size = ((uint64_t)info.nFileSizeHigh << 32) | info.nFileSizeLow;
    if (size > limit) { CloseHandle(h); return -1; }
    int fd = _open_osfhandle((intptr_t)h, _O_RDWR | _O_BINARY);
    if (fd < 0) { CloseHandle(h); return -1; }
    *offset = size;
    return fd;
}
int hb_sf_sync(int fd) { return _commit(fd); }
void hb_sf_final_mode(int fd, uint32_t mode) { (void)fd; (void)mode; }
int hb_sf_mkdir(const char *path,uint32_t mode)
{
    (void)mode;wchar_t *p=checked(path,0);if(!p)return -1;
    BOOL ok=CreateDirectoryW(p,NULL);free(p);return ok?0:win_error();
}
int hb_sf_chmod(const char *path,uint32_t mode) {(void)path;(void)mode;return 0;}
int hb_sf_part(const char *final,char **path,uint32_t mode)
{
    (void)mode;size_t n=strlen(final)+48;char *p=malloc(n);
    if(!p){errno=ENOMEM;return -1;}
    for(int i=0;i<32;++i) {
        char random[17];uint8_t bytes[8];randombytes_buf(bytes,sizeof(bytes));
        sodium_bin2hex(random,sizeof(random),bytes,sizeof(bytes));
        snprintf(p,n,"%s.harbor-part-%s",final,random);
        wchar_t *w=checked(p,0);if(!w){free(p);return -1;}
        HANDLE h=CreateFileW(w,GENERIC_WRITE,0,NULL,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,NULL);free(w);
        if(h==INVALID_HANDLE_VALUE) {if(GetLastError()==ERROR_FILE_EXISTS) continue;free(p);return win_error();}
        int fd=_open_osfhandle((intptr_t)h,_O_WRONLY|_O_BINARY);
        if(fd<0){CloseHandle(h);hb_sf_unlink(p);free(p);return -1;}
        *path=p;return fd;
    }
    free(p);errno=EEXIST;return -1;
}
int hb_sf_flush(int fd,int64_t atime,int64_t mtime)
{
    if(_commit(fd)<0)return -1;
    uint64_t a=(uint64_t)(atime+11644473600LL)*10000000;
    uint64_t m=(uint64_t)(mtime+11644473600LL)*10000000;
    FILETIME access={(DWORD)a,(DWORD)(a>>32)},modified={(DWORD)m,(DWORD)(m>>32)};
    SetFileTime((HANDLE)_get_osfhandle(fd),NULL,&access,&modified);return 0;
}
int hb_sf_rename(const char *from, const char *to, int checkpoint_fd)
{
    if (checkpoint_fd >= 0) {
        wchar_t *path = checked(to, 0);
        if (!path) return -1;
        size_t bytes = wcslen(path) * sizeof *path;
        size_t size = sizeof(FILE_RENAME_INFO) + bytes;
        FILE_RENAME_INFO *rename_info = calloc(1, size);
        if (!rename_info) { free(path); return -1; }
        rename_info->ReplaceIfExists = TRUE;
        rename_info->FileNameLength = (DWORD)bytes;
        for (size_t i = 0; path[i]; i++)
            rename_info->FileName[i] = path[i] == L'/' ? L'\\' : path[i];
        free(path);
        BOOL ok = SetFileInformationByHandle((HANDLE)_get_osfhandle(checkpoint_fd),
                                            FileRenameInfo, rename_info, (DWORD)size);
        free(rename_info);
        return ok ? 0 : win_error();
    }
    wchar_t *a=checked(from,0),*b=checked(to,0);
    if(!a||!b){free(a);free(b);return -1;}
    BOOL ok=MoveFileExW(a,b,MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH);
    free(a);free(b);return ok?0:win_error();
}
int hb_sf_unlink(const char *path)
{
    wchar_t *p=checked(path,0);if(!p)return -1;
    BOOL ok=DeleteFileW(p);free(p);return ok?0:win_error();
}
#else
#include <dirent.h>
#include <sys/file.h>
struct hb_sf_dir {DIR *directory;};
char *hb_sf_local_path(const char *path) {return strdup(path);}
int hb_sf_local_name(const char *name) {(void)name;return 1;}
int hb_sf_lstat(const char *path,hb_sf_stat *out)
{
    struct stat s;if(lstat(path,&s)<0)return -1;
    *out=(hb_sf_stat){.size=(uint64_t)s.st_size,.mtime=s.st_mtime,.mode=s.st_mode,
        .directory=S_ISDIR(s.st_mode),.link=S_ISLNK(s.st_mode)};return 0;
}
hb_sf_dir *hb_sf_opendir(const char *path)
{
    hb_sf_dir *d=malloc(sizeof(*d));if(!d){errno=ENOMEM;return NULL;}
    d->directory=opendir(path);if(!d->directory){free(d);return NULL;}return d;
}
int hb_sf_readdir(hb_sf_dir *d,char **name)
{
    errno=0;struct dirent *entry=readdir(d->directory);
    if(!entry)return errno?-1:0;
    *name=strdup(entry->d_name);if(!*name){errno=ENOMEM;return -1;}return 1;
}
void hb_sf_closedir(hb_sf_dir *d) {closedir(d->directory);free(d);}
FILE *hb_sf_fopen(const char *path, int resume)
{
    if (!resume) return fopen(path, "rb");
    int fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) return NULL;
    FILE *file = fdopen(fd, "rb");
    if (!file) close(fd);
    return file;
}
int hb_sf_source_info(FILE *file, hb_sf_source *out)
{
    struct stat s;
    if (fstat(fileno(file), &s) || !S_ISREG(s.st_mode)) return 0;
#ifdef __APPLE__
    struct timespec mt = s.st_mtimespec, ct = s.st_ctimespec;
#else
    struct timespec mt = s.st_mtim, ct = s.st_ctim;
#endif
    *out = (hb_sf_source){ s.st_size, s.st_dev, s.st_ino,
                           mt.tv_sec, ct.tv_sec, mt.tv_nsec, ct.tv_nsec };
    return 1;
}
int hb_sf_checkpoint(const char *path, uint64_t limit, uint64_t *offset)
{
    int flags = O_RDWR | O_CLOEXEC | O_NOFOLLOW;
    int fd = open(path, flags | O_CREAT | O_EXCL, 0600);
    if (fd < 0 && errno == EEXIST) fd = open(path, flags);
    if (fd < 0) return -1;
    struct stat part;
    if (flock(fd, LOCK_EX | LOCK_NB) || fstat(fd, &part) || !S_ISREG(part.st_mode) ||
        part.st_uid != geteuid() || part.st_nlink != 1 || (part.st_mode & 077) ||
        (uint64_t)part.st_size > limit) {
        close(fd);
        return -1;
    }
    *offset = (uint64_t)part.st_size;
    return fd;
}
int hb_sf_sync(int fd) { return fsync(fd); }
void hb_sf_final_mode(int fd, uint32_t mode) { fchmod(fd, (mode_t)(mode & 0777)); }
int hb_sf_mkdir(const char *path,uint32_t mode) {return mkdir(path,(mode_t)mode);}
int hb_sf_chmod(const char *path,uint32_t mode) {return chmod(path,(mode_t)mode);}
int hb_sf_part(const char *final,char **path,uint32_t mode)
{
    const char *base=strrchr(final,'/');
    size_t directory=base?(size_t)(base-final)+1:0;base=base?base+1:final;
    size_t n=strlen(final)+32;char *p=malloc(n);if(!p){errno=ENOMEM;return -1;}
    snprintf(p,n,"%.*s.%s.harbor-part-XXXXXX",(int)directory,final,base);
    int fd=mkstemp(p);
    if(fd<0){free(p);return -1;}
    fchmod(fd,(mode_t)(mode&0777));*path=p;return fd;
}
int hb_sf_flush(int fd,int64_t atime,int64_t mtime)
{
    if(fsync(fd)<0)return -1;
    struct timespec ts[2]={{.tv_sec=atime},{.tv_sec=mtime}};
    futimens(fd,ts);return 0;
}
int hb_sf_rename(const char *from, const char *to, int checkpoint_fd)
{
    (void)checkpoint_fd;
    return rename(from, to);
}
int hb_sf_unlink(const char *path) {return unlink(path);}
#endif

int hb_sf_source_unchanged(FILE *file, const hb_sf_source *original)
{
    hb_sf_source now;
    return file && hb_sf_source_info(file, &now) && now.size == original->size &&
        now.file_id == original->file_id && now.device == original->device &&
        now.mtime == original->mtime && now.mtime_ns == original->mtime_ns &&
        now.ctime == original->ctime && now.ctime_ns == original->ctime_ns;
}
