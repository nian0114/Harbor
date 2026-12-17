/* Feed real wire PDUs through the PCM-only channel parser, without a speaker. */
#ifdef __APPLE__
#include "../src/rd_audio.c"
#include "test.h"
static uint8_t reply[4096];
static size_t reply_len;
static unsigned writes;
static uint8_t formats_reply[42];
static UINT VCAPITYPE capture_write(LPVOID init,DWORD handle,LPVOID data,ULONG len,LPVOID user)
{
    (void)init;(void)handle;
    reply_len=len;
    if (++writes==1 && len==sizeof formats_reply) memcpy(formats_reply,data,len);
    if(len<=sizeof reply)memcpy(reply,data,len);
    free(user);return CHANNEL_RC_OK;
}
int main(void)
{
    hb_rd rd={0};pthread_mutex_init(&rd.in_mu,NULL);
    atomic_init(&rd.audio_enabled,false);atomic_init(&rd.audio_bytes,0);
    sound_channel s={0};s.rd=&rd;s.ep.pVirtualChannelWriteEx=capture_write;
    atomic_init(&s.pending,0);
    uint8_t formats[60]={SNDC_FORMATS,0,56,0};
    w16(formats+18,2);w16(formats+21,8);
    w16(formats+24,1);w16(formats+26,2);w32(formats+28,44100);
    w32(formats+32,176400);w16(formats+36,4);w16(formats+38,16);
    memcpy(formats+42,formats+24,18);w16(formats+42,0x55); /* unsupported codec */
    CHECK(parse(&s,formats,sizeof formats));CHECK(s.nformats==1);
    CHECK(writes==2);CHECK(formats_reply[0]==SNDC_FORMATS);CHECK(u16(formats_reply+21)==6);
    CHECK(u16(formats_reply+18)==1);CHECK(u16(formats_reply+24)==1);CHECK(u16(formats_reply+38)==16);
    CHECK(reply_len==8);CHECK(reply[0]==SNDC_QUALITYMODE);CHECK(u16(reply+2)==4);
    CHECK(u16(reply+4)==HIGH_QUALITY);CHECK(u16(reply+6)==0);
    writes=0;w16(formats+21,5);
    CHECK(parse(&s,formats,sizeof formats));CHECK(writes==1);CHECK(u16(reply+21)==5);
    CHECK(reply_len==42);CHECK(reply[0]==SNDC_FORMATS);CHECK(u16(reply+18)==1);
    CHECK(u16(reply+24)==1);CHECK(u16(reply+38)==16);
    uint8_t wave[24]={SNDC_WAVE2,0,20,0};w16(wave+6,0);wave[8]=7;
    CHECK(parse(&s,wave,sizeof wave));CHECK(reply[0]==SNDC_WAVECONFIRM);CHECK(reply[6]==7);
    CHECK(s.queue==NULL);CHECK(hb_rd_audio_bytes(&rd)==0); /* mute gates actual output */
    w16(wave+6,1);CHECK(!parse(&s,wave,sizeof wave)); /* unadvertised format */
    uint8_t old[16]={SNDC_WAVE,0,16,0};w16(old+6,0);old[8]=9;
    CHECK(parse(&s,old,sizeof old));CHECK(s.wave);CHECK(s.wave_size==8);
    uint8_t data[8]={0};CHECK(parse(&s,data,sizeof data));CHECK(!s.wave);CHECK(reply[6]==9);
    for(size_t n=0;n<sizeof formats;n++) {
        s.wave=false;CHECK(!parse(&s,formats,n));
    }
    /* A split channel message must be exactly reassembled before parsing. */
    s.nformats=0;s.open=42;
    channel_event(&s,42,CHANNEL_EVENT_DATA_RECEIVED,formats,17,60,CHANNEL_FLAG_FIRST);
    CHECK(s.nformats==0);
    channel_event(&s,42,CHANNEL_EVENT_DATA_RECEIVED,formats+17,43,60,CHANNEL_FLAG_LAST);
    CHECK(s.nformats==1);CHECK(s.packet==NULL);
    channel_event(&s,42,CHANNEL_EVENT_DATA_RECEIVED,formats,4,0xffffffff,CHANNEL_FLAG_FIRST);
    CHECK(s.packet==NULL);
    stop_audio(&s);pthread_mutex_destroy(&rd.in_mu);
    printf("rd_audio: %d checks, %d failures\n",hb_t_checks,hb_t_failures);
    TEST_RETURN();
}
#else
int main(void) { return 0; }
#endif
