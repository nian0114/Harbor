#ifndef HB_SFTP_FS_H
#define HB_SFTP_FS_H
/* UTF-8 local side of the SFTP engine. Remote paths remain POSIX paths. */
#include <stdint.h>
#include <stdio.h>
#include <stddef.h>
typedef struct {
    uint64_t size;
    int64_t mtime;
    uint32_t mode;
    int directory, link;
} hb_sf_stat;
typedef struct hb_sf_dir hb_sf_dir;
int hb_sf_lstat(const char *path, hb_sf_stat *out);
hb_sf_dir *hb_sf_opendir(const char *path);
/* 1 entry (owned name), 0 EOF, -1 error. */
int hb_sf_readdir(hb_sf_dir *directory, char **name);
void hb_sf_closedir(hb_sf_dir *directory);
char *hb_sf_local_path(const char *path);
int hb_sf_local_name(const char *name);
typedef struct {
    uint64_t size, device, file_id;
    int64_t mtime, ctime, mtime_ns, ctime_ns;
} hb_sf_source;
FILE *hb_sf_fopen(const char *path, int resume);
int hb_sf_source_info(FILE *file, hb_sf_source *out);
int hb_sf_source_unchanged(FILE *file, const hb_sf_source *original);
/* Exclusively held until commit or cancellation. Never truncate a prefix. */
int hb_sf_checkpoint(const char *path, uint64_t limit, uint64_t *offset);
int hb_sf_sync(int fd);
void hb_sf_final_mode(int fd, uint32_t mode);
int hb_sf_mkdir(const char *path, uint32_t mode);
int hb_sf_chmod(const char *path, uint32_t mode);
int hb_sf_part(const char *final, char **path, uint32_t mode);
int hb_sf_flush(int fd, int64_t atime, int64_t mtime);
int hb_sf_rename(const char *from, const char *to, int checkpoint_fd);
int hb_sf_unlink(const char *path);
#endif
