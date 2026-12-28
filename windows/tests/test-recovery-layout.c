#include "hb_win_recovery.h"
#include <assert.h>
#include <stdio.h>

static void geometry(HWND window,hb_win_recovery *r,int width,int actions)
{
    MoveWindow(window,0,0,width,180,FALSE);
    int used=hb_win_recovery_layout(r,width,180);
    RECT label; GetWindowRect(GetDlgItem(window,620),&label);
    MapWindowPoints(NULL,window,(POINT *)&label,2);
    assert(label.left>=0 && label.right<=width && label.bottom<=180);
    if(!actions) assert(label.right-label.left==width-12 && used==36);
    for(int i=0;i<3;++i) {
        HWND button=GetDlgItem(window,621+i);
        assert(!!IsWindowVisible(button)==!!(actions&(1<<i)));
        if(!IsWindowVisible(button)) continue;
        RECT box; GetWindowRect(button,&box);
        MapWindowPoints(NULL,window,(POINT *)&box,2);
        assert(box.left>=0 && box.right<=width && box.right>box.left);
        assert(box.top>=180-used && box.bottom<=180);
        assert(box.left>=label.right || box.top>=label.bottom);
        for(int j=i+1;j<3;++j) if(actions&(1<<j)) {
            RECT other; GetWindowRect(GetDlgItem(window,621+j),&other);
            MapWindowPoints(NULL,window,(POINT *)&other,2);
            assert(box.right<=other.left);
        }
    }
}
static void widths(HWND w,hb_win_recovery *r,int actions)
{
    const int sizes[]={900,380,240,120};
    for(unsigned i=0;i<sizeof(sizes)/sizeof(*sizes);++i) geometry(w,r,sizes[i],actions);
}
int main(void)
{
    assert(hb_core_init()==0);
    HWND window=CreateWindowExW(WS_EX_NOACTIVATE,L"STATIC",L"Recovery fixture",
        WS_POPUP|WS_VISIBLE,0,0,900,180,NULL,NULL,GetModuleHandleW(NULL),NULL);
    assert(window);
    hb_win_recovery *r=hb_win_recovery_new(window, (HFONT)GetStockObject(DEFAULT_GUI_FONT)); assert(r);
    assert((HFONT)SendMessageW(GetDlgItem(window,620),WM_GETFONT,0,0)==
        (HFONT)GetStockObject(DEFAULT_GUI_FONT));
    hb_ssh_opts options={0};
    options.target.host="fixture.invalid"; options.target.user="fixture"; options.target.port=22;
    hb_win_recovery_bind(r,&options);
    hb_win_recovery_update(r,NULL);
    widths(window,r,0);
    hb_win_recovery_connected(r); hb_win_recovery_update(r,NULL);
    widths(window,r,0);
    hb_win_recovery_error(r,HB_SSH_ERR_DISCONNECTED); hb_win_recovery_update(r,NULL);
    widths(window,r,4);
    hb_input_event input={.kind=HB_INPUT_EVENT_UNICHAR,.unichar='x'};
    assert(hb_win_recovery_input(r,&input));
    hb_win_recovery_update(r,NULL);
    widths(window,r,7);
    hb_win_recovery_pause(r); hb_win_recovery_update(r,NULL);
    widths(window,r,3);
    hb_win_recovery_connected(r); hb_win_recovery_update(r,NULL);
    widths(window,r,3);
    /* Discard still operates on the original buffer; layout cannot send it. */
    assert(hb_win_recovery_command(r,622,NULL));
    widths(window,r,0);
    hb_win_recovery_free(r); DestroyWindow(window);
    puts("Recovery status/actions fit wide and narrow panes across connection, retry and buffering states: OK");
    return 0;
}
