#ifndef HB_RD_CLIP_RECEIVE_H
#define HB_RD_CLIP_RECEIVE_H
#include "rd_priv.h"
#include <freerdp/client/cliprdr.h>
typedef struct hb_rd_clip_receiver hb_rd_clip_receiver;
hb_rd_clip_receiver *hb__rd_clip_receiver_new(hb_rd *rd);
void hb__rd_clip_receiver_free(hb_rd_clip_receiver *receiver);
void hb__rd_clip_receiver_bind(hb_rd_clip_receiver *receiver,CliprdrClientContext *clip);
void hb__rd_clip_receiver_caps(hb_rd_clip_receiver *receiver,UINT32 flags);
UINT hb__rd_clip_receiver_list(hb_rd_clip_receiver *receiver,const CLIPRDR_FORMAT_LIST *list);
UINT hb__rd_clip_receiver_data(hb_rd_clip_receiver *receiver,const CLIPRDR_FORMAT_DATA_RESPONSE *response);
UINT hb__rd_clip_receiver_contents(hb_rd_clip_receiver *receiver,const CLIPRDR_FILE_CONTENTS_RESPONSE *response);
void hb__rd_clip_receiver_input(hb_rd_clip_receiver *receiver,const rd_in *input);
void hb__rd_clip_receiver_local_copy(hb_rd_clip_receiver *receiver);
void hb__rd_clip_receiver_tick(hb_rd_clip_receiver *receiver);
#endif
