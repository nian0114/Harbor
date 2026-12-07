#include "HarborFrameTestSupport.h"
/* Internal worker entry point; keep the production API free of test injection. */
extern bool hb__rd_fb_update(hb_rd *,const uint8_t *,int,int,int,int,int,int,int);
bool hb_test_rd_update(hb_rd *rd, const uint8_t *pixels, int width, int height,
                       int x, int y, int damage_width, int damage_height)
{
    return hb__rd_fb_update(rd,pixels,width*4,width,height,x,y,damage_width,damage_height);
}
