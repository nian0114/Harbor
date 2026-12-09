#ifndef HB_RECORDING_PRIV_H
#define HB_RECORDING_PRIV_H
#include "harbor/recording.h"
typedef struct hb_record_writer hb_record_writer;
hb_record_writer *hb__record_open(const char *path,uint64_t limit,int rows,int cols,
    const char *snapshot,size_t length,void (*wake)(void *),void *ud);
bool hb__record_output(hb_record_writer *writer,const char *bytes,size_t length);
bool hb__record_resize(hb_record_writer *writer,int rows,int cols);
int hb__record_error(hb_record_writer *writer);
const char *hb__record_path(hb_record_writer *writer);
/* Joins the disk writer; returns errno-style failure, retains a valid prefix. */
int hb__record_finish(hb_record_writer *writer,int code);
#endif
