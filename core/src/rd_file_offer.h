#ifndef HB_RD_FILE_OFFER_H
#define HB_RD_FILE_OFFER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Local file/directory snapshot for MS-RDPECLIP. No network or clipboard access.
 * The owner serializes calls, retains this object for the offer's lifetime and
 * independently enforces connection, read-only and clipboard-direction gates. */
typedef struct hb_rd_file_offer hb_rd_file_offer;
#define HB_RD_FILE_OFFER_LIMIT 64
#define HB_RD_FILE_DEPTH_LIMIT 16
#define HB_RD_FILE_CHUNK_LIMIT (1024u * 1024u)
bool hb__rd_file_name_valid(const char *name);
/* Windows/WinPR UTF-16 case mapping, independent of the host C locale.
 * Invalid conversion or allocation failure is conservatively not distinct. */
bool hb__rd_file_names_distinct(const char *a,const char *b);
hb_rd_file_offer *hb__rd_file_offer_new(const char *const *paths,size_t count);
void hb__rd_file_offer_free(hb_rd_file_offer *offer);
size_t hb__rd_file_offer_count(const hb_rd_file_offer *offer);
/* malloc'd FileGroupDescriptorW wire data, never host paths/file contents. */
bool hb__rd_file_offer_descriptor(hb_rd_file_offer *offer,uint8_t **bytes,size_t *length);
bool hb__rd_file_offer_size(hb_rd_file_offer *offer,uint32_t index,uint64_t *size);
/* Bounded malloc'd chunk; an empty read is valid only at EOF or for length 0.
 * Source mutation rejects the request; paths are never reopened during reads. */
bool hb__rd_file_offer_read(hb_rd_file_offer *offer,uint32_t index,uint64_t offset,size_t requested,uint8_t **bytes,size_t *length);

#endif
