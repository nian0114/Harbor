#ifndef HB_WIN_FILE_H
#define HB_WIN_FILE_H
#include <windows.h>
#include <harbor/sftp.h>
typedef enum { HB_FILE_LIST, HB_FILE_MKDIR, HB_FILE_RENAME, HB_FILE_REMOVE, HB_FILE_COPY } hb_win_file_op;
typedef struct hb_win_file_job hb_win_file_job;
/* All filesystem work runs off the UI thread. Result is owned by the job. */
hb_win_file_job *hb_win_file_start(hb_win_file_op op, const char *from, const char *to, hb_sftp_conflict conflict);
BOOL hb_win_file_poll(hb_win_file_job *job, hb_sftp_result **result, uint64_t *done);
void hb_win_file_cancel(hb_win_file_job *job);
/* Waits for completion; cancel explicitly when abandoning work. Cleanup jobs
 * must finish even when their owning tab is destroyed. */
void hb_win_file_free(hb_win_file_job *job);
char *hb_win_file_join(const char *directory, const char *name);
char *hb_win_file_temp(void);
/* Identity and high-resolution modification time survive editor replacement.
 * A snapshot lock refuses writers/deletion until the background copy ends. */
typedef struct {
    DWORD volume, index_high, index_low, size_high, size_low;
    FILETIME modified;
} hb_win_file_stamp;
BOOL hb_win_file_inspect(const char *path, hb_win_file_stamp *stamp);
HANDLE hb_win_file_snapshot_lock(const char *path, hb_win_file_stamp *stamp);
BOOL hb_win_file_stamp_equal(const hb_win_file_stamp *a, const hb_win_file_stamp *b);
#endif
