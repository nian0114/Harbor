#include "HarborFrameTestSupport.h"
#include "../../../core/src/rd_priv.h"
#include <stdlib.h>
extern void hb__session_emit_sftp(hb_session *,hb_sftp_result *);
void hb_test_session_emit_sftp(hb_session *session,hb_sftp_result *result) { hb__session_emit_sftp(session,result); }
/* Internal worker entry point; keep the production API free of test injection. */
extern bool hb__rd_fb_update(hb_rd *,const uint8_t *,int,int,int,int,int,int,int);
bool hb_test_rd_update(hb_rd *rd, const uint8_t *pixels, int width, int height,
                       int x, int y, int damage_width, int damage_height)
{
    return hb__rd_fb_update(rd,pixels,width*4,width,height,x,y,damage_width,damage_height);
}
/* Call only after the fixture's worker has exited: no competing consumer. */
bool hb_test_rd_take_pointer(hb_rd *rd,int *x,int *y,uint32_t *buttons)
{
    rd_in input;
    while(hb__rd_in_drain(rd,&input,1)){
        free(input.text);
        if(input.t==RD_IN_POINTER){*x=input.x;*y=input.y;*buttons=input.buttons;return true;}
    }
    return false;
}
