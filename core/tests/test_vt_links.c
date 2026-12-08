#include "test.h"
#include "harbor/vt.h"
#include <stdlib.h>

static void feed(hb_vt *v, const char *text) { hb_vt_feed(v, text, strlen(text)); }
int main(void)
{
    hb_vt *v=hb_vt_new(2,12,8), *copy=hb_vt_new(2,12,8);
    CHECK(v && copy);
    const char *sequence="\x1b]8;id=example;https://example.com/a\x1b\\click\x1b]8;;\x1b\\ plain";
    for (size_t i=0;i<strlen(sequence);i++) hb_vt_feed(v,sequence+i,1);
    CHECK_EQ_STR(hb_vt_hyperlink(v,0,0),"https://example.com/a");
    CHECK_EQ_STR(hb_vt_hyperlink(v,0,4),"https://example.com/a");
    CHECK(hb_vt_hyperlink(v,0,5)==NULL);
    feed(v,"\r\nx\r\ny");
    CHECK_EQ_INT(hb_vt_scrollback_count(v),1);
    CHECK_EQ_STR(hb_vt_hyperlink(v,-1,2),"https://example.com/a");
    feed(v,"\x1b]8;;https://example.com/ongoing\a");
    char *snapshot=NULL;size_t length=0;
    hb_vt_snapshot_ansi(v,8,&snapshot,&length);
    CHECK(snapshot && length);
    hb_vt_feed(copy,snapshot,length);free(snapshot);
    CHECK_EQ_STR(hb_vt_hyperlink(copy,-1,2),"https://example.com/a");
    feed(v,"Z");feed(copy,"Z");
    CHECK_EQ_STR(hb_vt_hyperlink(copy,1,1),"https://example.com/ongoing");
    feed(copy,"\x1b]8;;\a\x1b[2;2H ");
    CHECK(hb_vt_hyperlink(copy,1,1)==NULL);
    hb_vt_resize(v,3,12);
    CHECK_EQ_STR(hb_vt_hyperlink(v,0,0),"https://example.com/a");
    hb_vt_hard_reset(v);
    CHECK(hb_vt_hyperlink(v,0,0)==NULL);
    feed(v,"\x1b]8;;https://example.com/\a\xe4\xb8\xad");
    CHECK_EQ_STR(hb_vt_hyperlink(v,0,1),"https://example.com/");
    feed(v,"\x1b[0mX");
    CHECK_EQ_STR(hb_vt_hyperlink(v,0,2),"https://example.com/");
    feed(v,"\x1b" "cN");
    CHECK(hb_vt_hyperlink(v,0,0)==NULL);
    feed(v,"\x1b]8;;https://bad uri\aX");
    CHECK(hb_vt_hyperlink(v,0,1)==NULL);
    CHECK(hb_vt_hyperlink(v,100,0)==NULL);
    hb_vt_free(v);hb_vt_free(copy);
    fprintf(stderr,"vt-links: %d checks, %d failures\n",hb_t_checks,hb_t_failures);
    TEST_RETURN();
}
