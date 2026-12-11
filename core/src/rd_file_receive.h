#ifndef HB_RD_FILE_RECEIVE_H
#define HB_RD_FILE_RECEIVE_H
#include "rd_file_offer.h"

/* Validated, immutable remote clipboard metadata. No paths, file contents or
 * filesystem side effects are obtained merely by parsing a remote selection. */
typedef struct hb_rd_remote_files hb_rd_remote_files;
hb_rd_remote_files *hb__rd_remote_files_parse(const uint8_t *bytes,size_t length,bool huge);
void hb__rd_remote_files_free(hb_rd_remote_files *files);
size_t hb__rd_remote_files_count(const hb_rd_remote_files *files);
const char *hb__rd_remote_file_name(const hb_rd_remote_files *files,uint32_t index);
bool hb__rd_remote_file_size(const hb_rd_remote_files *files,uint32_t index,uint64_t *size);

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
#endif
