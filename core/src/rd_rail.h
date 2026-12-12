#ifndef HB_RD_RAIL_H
#define HB_RD_RAIL_H
#include "rd_priv.h"
#include <freerdp/freerdp.h>
#include <freerdp/client/rail.h>
#include <freerdp/client/rdpgfx.h>
void hb__rd_rail_graphics(RdpgfxClientContext *gfx);
typedef struct hb_rd_rail hb_rd_rail;
#define HB_RAIL_ICON_CACHES 3
#define HB_RAIL_ICON_ENTRIES 12
uint32_t hb__rd_rail_client_flags(const hb_rd_opts *options);
hb_rd_rail *hb__rd_rail_new(hb_rd *rd,rdpContext *context);
void hb__rd_rail_bind(hb_rd_rail *rail,RailClientContext *channel);
void hb__rd_rail_connected(hb_rd_rail *rail,uint64_t now);
void hb__rd_rail_tick(hb_rd_rail *rail,uint64_t now);
void hb__rd_rail_input(hb_rd_rail *rail,const rd_in *input);
void hb__rd_rail_launch_input(hb_rd_rail *rail,const rd_in *input);
void hb__rd_rail_free(hb_rd_rail *rail);
hb_rd_rail *hb__rd_rdp_rail_context(const rdpContext *context);
bool hb__rd_rdp_rail_release(hb_rd *rd,int x,int y);
#endif
