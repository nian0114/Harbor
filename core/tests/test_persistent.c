#include "test.h"
#include "harbor/persistent.h"
#include <stdlib.h>
#include <zlib.h>

typedef struct { int count; char type; uint64_t offset,time; size_t length; uint8_t data[1024]; } received;
static int frame(const hb_persist_frame *f,void *ud)
{
    received *r=ud;r->count++;r->type=f->type;r->offset=f->offset;r->time=f->time_ms;r->length=f->length;
    if(f->length<=sizeof r->data&&f->length)memcpy(r->data,f->payload,f->length);
    return 0;
}
static void fragmented(void)
{
    const char payload[]="\033[31mUTF-8 \xe4\xb8\xad\xe6\x96\x87\033[0m\r\n";
    uint8_t *wire=NULL;size_t size=0;
    CHECK_EQ_INT(hb_persist_encode('O',UINT64_C(0x123456789abc),54321,payload,sizeof payload-1,&wire,&size),HB_OK);
    CHECK_EQ_INT(size,HB_PERSIST_HEADER+sizeof payload-1);
    CHECK(!memcmp(wire,"HBPT\1O\0\0",8));
    for(size_t split=0;split<=size;split++){
        received r={0};hb_persist_decoder *d=hb_persist_decoder_new(frame,&r);
        CHECK_EQ_INT(hb_persist_decoder_feed(d,wire,split),HB_OK);
        CHECK_EQ_INT(hb_persist_decoder_feed(d,wire+split,size-split),HB_OK);
        CHECK_EQ_INT(r.count,1);CHECK_EQ_INT(r.offset,UINT64_C(0x123456789abc));CHECK_EQ_INT(r.time,54321);
        CHECK_EQ_INT(r.length,sizeof payload-1);CHECK(!memcmp(r.data,payload,sizeof payload-1));hb_persist_decoder_free(d);
    }
    free(wire);
    received r={0};hb_persist_decoder *d=hb_persist_decoder_new(frame,&r);
    CHECK_EQ_INT(hb_persist_encode('A',42,0,NULL,0,&wire,&size),HB_OK);
    for(size_t i=0;i<size;i++)CHECK_EQ_INT(hb_persist_decoder_feed(d,wire+i,1),HB_OK);
    CHECK_EQ_INT(r.count,1);CHECK_EQ_INT(r.type,'A');CHECK_EQ_INT(r.length,0);free(wire);hb_persist_decoder_free(d);
}
static void reject_headers(void)
{
    for(int mutation=0;mutation<5;mutation++){
        uint8_t *wire=NULL;size_t size=0;received r={0};
        CHECK_EQ_INT(hb_persist_encode('Q',0,0,NULL,0,&wire,&size),HB_OK);
        if(mutation==0)wire[0]='X';
        if(mutation==1)wire[4]=2;
        if(mutation==2)wire[6]=1;
        if(mutation==3)wire[5]='?';
        if(mutation==4)wire[8]=0x7f;
        hb_persist_decoder *d=hb_persist_decoder_new(frame,&r);
        CHECK_EQ_INT(hb_persist_decoder_feed(d,wire,size),HB_ERR_INVALID);CHECK_EQ_INT(r.count,0);
        CHECK_EQ_INT(hb_persist_decoder_feed(d,wire,size),HB_ERR_INVALID);free(wire);hb_persist_decoder_free(d);
    }
    CHECK(hb_persist_valid_id("f8e3914a-2c40-43ff-b527-ce9e657e8f54"));
    CHECK(!hb_persist_valid_id("../other"));CHECK(!hb_persist_valid_id("id;command"));CHECK(!hb_persist_valid_id(""));
}
static void compressed(void)
{
    uint8_t raw[65536],payload[70000];memset(raw,'x',sizeof raw);
    payload[0]=0;payload[1]=1;payload[2]=0;payload[3]=0;
    uLongf compressed=sizeof payload-4;
    CHECK_EQ_INT(compress2(payload+4,&compressed,raw,sizeof raw,1),Z_OK);
    hb_persist_frame f={.type='Z',.length=(uint32_t)compressed+4,.payload=payload};uint8_t *out=NULL;size_t length=0;
    CHECK_EQ_INT(hb_persist_output(&f,&out,&length),HB_OK);CHECK_EQ_INT(length,sizeof raw);CHECK(!memcmp(raw,out,length));free(out);
    payload[f.length++]=0;CHECK_EQ_INT(hb_persist_output(&f,&out,&length),HB_ERR_INVALID);f.length--;
    payload[0]=1;CHECK_EQ_INT(hb_persist_output(&f,&out,&length),HB_ERR_INVALID);
    payload[0]=0;payload[4]^=0xff;CHECK_EQ_INT(hb_persist_output(&f,&out,&length),HB_ERR_INVALID);
    f=(hb_persist_frame){.type='O',.length=1,.payload=NULL};CHECK_EQ_INT(hb_persist_output(&f,&out,&length),HB_ERR_INVALID);
}
int main(void)
{
    fragmented();reject_headers();compressed();
    fprintf(stderr,"test_persistent: %d checks, %d failures\n",hb_t_checks,hb_t_failures);TEST_RETURN();
}
