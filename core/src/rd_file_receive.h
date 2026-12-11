#ifndef HB_RD_FILE_RECEIVE_H
#define HB_RD_FILE_RECEIVE_H
#include "rd_file_offer.h"

/* Validated, immutable remote clipboard metadata. No paths, file contents or
 * filesystem side effects are obtained merely by parsing a remote selection. */
typedef struct hb_rd_remote_files hb_rd_remote_files;
hb_rd_remote_files *hb__rd_remote_files_parse(const uint8_t *bytes,size_t length,bool huge);
/* Directory-aware parser preserves wire indexes and requires an explicit,
 * unambiguous parent directory for every non-root entry. No filesystem I/O. */
hb_rd_remote_files *hb__rd_remote_files_parse_tree(const uint8_t *bytes,size_t length,bool huge);
void hb__rd_remote_files_free(hb_rd_remote_files *files);
size_t hb__rd_remote_files_count(const hb_rd_remote_files *files);
const char *hb__rd_remote_file_name(const hb_rd_remote_files *files,uint32_t index);
bool hb__rd_remote_file_size(const hb_rd_remote_files *files,uint32_t index,uint64_t *size);
bool hb__rd_remote_file_directory(const hb_rd_remote_files *files,uint32_t index);
uint32_t hb__rd_remote_file_parent(const hb_rd_remote_files *files,uint32_t index);
bool hb__rd_remote_file_total(const hb_rd_remote_files *files,uint32_t index,uint64_t *size);

/* One explicit local destination, pinned parent directory and private temporary
 * file. Sequential bounded writes; finish publishes only the exact advertised
 * size and never replaces an existing destination. Free removes unfinished
 * temporary data. The caller serializes access and owns protocol/policy gates. */
typedef struct hb_rd_file_sink hb_rd_file_sink;
hb_rd_file_sink *hb__rd_file_sink_new(const char *destination,uint64_t expected);
bool hb__rd_file_sink_write(hb_rd_file_sink *sink,const uint8_t *bytes,size_t length);
bool hb__rd_file_sink_finish(hb_rd_file_sink *sink);
uint64_t hb__rd_file_sink_done(const hb_rd_file_sink *sink);
void hb__rd_file_sink_free(hb_rd_file_sink *sink);

/* One directory root, private staging and exclusive atomic publication. The
 * caller retains immutable files metadata until free and serializes all calls.
 * next returns 1 for a nonempty file's wire index/offset/size, 0 after the
 * complete tree is published, -1 on failure. It handles empty files/directories
 * locally. No file appears under the requested destination before publication. */
typedef struct hb_rd_tree_sink hb_rd_tree_sink;
hb_rd_tree_sink *hb__rd_tree_sink_new(const char *destination,const hb_rd_remote_files *files,uint32_t root);
int hb__rd_tree_sink_next(hb_rd_tree_sink *sink,uint32_t *index,uint64_t *offset,uint64_t *size);
bool hb__rd_tree_sink_write(hb_rd_tree_sink *sink,const uint8_t *bytes,size_t length);
uint64_t hb__rd_tree_sink_done(const hb_rd_tree_sink *sink);
void hb__rd_tree_sink_free(hb_rd_tree_sink *sink);
#endif
