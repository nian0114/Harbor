/* RDP sound output: bounded PCM-only RDPSND channel, no microphone/capture.
 * MS-RDPEA static channel. Negotiate only formats the native sink can play.
 * Unsupported encodings are never advertised. All protocol sizes are untrusted.
 */
#if defined(__APPLE__) || defined(HAVE_PULSE)
#include "rd_priv.h"
#include <freerdp/freerdp.h>
#include <freerdp/channels/channels.h>
#include <freerdp/svc.h>
#include <freerdp/channels/rdpsnd.h>
#ifdef __APPLE__
#include <AudioToolbox/AudioToolbox.h>
#else
#include "rd_audio_pulse.h"
#endif
#include <stdlib.h>
#include <string.h>

extern hb_rd *hb__rd_rdp_context(const rdpContext *context);
typedef struct { uint16_t channels, bits; uint32_t rate; } pcm_format;
typedef struct {
    CHANNEL_ENTRY_POINTS_FREERDP_EX ep;
    CHANNEL_DEF def;
    void *init;
    DWORD open;
    hb_rd *rd;
    uint8_t *packet;
    size_t size, expected;
    pcm_format formats[128], current;
    size_t nformats;
    bool wave;
    uint8_t first[4], block;
    uint16_t stamp, format;
    size_t wave_size;
#ifdef __APPLE__
    AudioQueueRef queue;
#else
    hb_pulse_sink *queue;
#endif
    atomic_int pending;
} sound_channel;
static uint16_t u16(const uint8_t *p) { return p[0] | ((uint16_t)p[1]<<8); }
static uint32_t u32(const uint8_t *p) { return u16(p) | ((uint32_t)u16(p+2)<<16); }
static void w16(uint8_t *p, unsigned v) { p[0]=v; p[1]=v>>8; }
static void w32(uint8_t *p, unsigned v) { w16(p,v);w16(p+2,v>>16); }
#ifdef __APPLE__
void hb__rd_audio_volume(hb_rd *rd) {
    if (rd->audio_queue) AudioQueueSetParameter(rd->audio_queue,kAudioQueueParam_Volume,atomic_load(&rd->audio_enabled)?1:0);
}
static void played(void *opaque,AudioQueueRef q,AudioQueueBufferRef b) {
    sound_channel *s=opaque;
    AudioQueueFreeBuffer(q,b); atomic_fetch_sub(&s->pending,1);
}
static void stop_audio(sound_channel *s) {
    pthread_mutex_lock(&s->rd->in_mu);
    s->rd->audio_queue=NULL;
    if (s->queue) { AudioQueueDispose(s->queue,true);s->queue=NULL; }
    atomic_store(&s->pending,0);
    pthread_mutex_unlock(&s->rd->in_mu);
}
static void play(sound_channel *s,const uint8_t *p,size_t n,unsigned format) {
    if (format>=s->nformats || !atomic_load(&s->rd->audio_enabled)) return;
    pcm_format f=s->formats[format];
    unsigned align=f.channels*f.bits/8;
    if (!align || n%align || n>1024*1024) return;
    if (s->queue && memcmp(&s->current,&f,sizeof f)!=0) stop_audio(s);
    pthread_mutex_lock(&s->rd->in_mu);
    if (!s->queue) {
        AudioStreamBasicDescription d={0};
        d.mSampleRate=f.rate;d.mFormatID=kAudioFormatLinearPCM;
        d.mFormatFlags=kAudioFormatFlagIsPacked|(f.bits==16?kAudioFormatFlagIsSignedInteger:0);
        d.mBytesPerPacket=align;d.mFramesPerPacket=1;d.mBytesPerFrame=align;
        d.mChannelsPerFrame=f.channels;d.mBitsPerChannel=f.bits;
        if (AudioQueueNewOutput(&d,played,s,NULL,NULL,0,&s->queue)!=noErr) { s->queue=NULL;pthread_mutex_unlock(&s->rd->in_mu);return; }
        s->current=f;s->rd->audio_queue=s->queue;hb__rd_audio_volume(s->rd);
    }
    if (atomic_load(&s->pending)<24) {
        AudioQueueBufferRef b=NULL;
        if (AudioQueueAllocateBuffer(s->queue,(UInt32)n,&b)==noErr) {
            memcpy(b->mAudioData,p,n);b->mAudioDataByteSize=(UInt32)n;
            atomic_fetch_add(&s->pending,1);
            if (AudioQueueEnqueueBuffer(s->queue,b,0,NULL)!=noErr) { atomic_fetch_sub(&s->pending,1);AudioQueueFreeBuffer(s->queue,b); }
            else { atomic_fetch_add(&s->rd->audio_bytes,n); AudioQueueStart(s->queue,NULL); }
        }
    }
    pthread_mutex_unlock(&s->rd->in_mu);
}
#else
void hb__rd_audio_volume(hb_rd *rd)
{
    hb_pulse_sink_mute(rd->audio_queue, !atomic_load(&rd->audio_enabled));
}
static void stop_audio(sound_channel *s)
{
    pthread_mutex_lock(&s->rd->in_mu);
    hb_pulse_sink *old = s->queue;
    s->rd->audio_queue = s->queue = NULL;
    pthread_mutex_unlock(&s->rd->in_mu);
    hb_pulse_sink_free(old);
}
static void play(sound_channel *s,const uint8_t *p,size_t n,unsigned format)
{
    if (format >= s->nformats || !atomic_load(&s->rd->audio_enabled)) return;
    pcm_format f = s->formats[format];
    unsigned align = f.channels*f.bits/8;
    if (!align || !n || n%align || n>1024*1024) return;
    if (s->queue && memcmp(&s->current,&f,sizeof f)) stop_audio(s);
    pthread_mutex_lock(&s->rd->in_mu);
    if (atomic_load(&s->rd->audio_enabled)) {
        if (!s->queue) {
            s->queue = hb_pulse_sink_new(f.rate,f.channels,f.bits);
            s->rd->audio_queue = s->queue;
            s->current = f;
        }
        atomic_fetch_add(&s->rd->audio_bytes,hb_pulse_sink_write(s->queue,p,n));
    }
    pthread_mutex_unlock(&s->rd->in_mu);
}
#endif
static void send_packet(sound_channel *s,const uint8_t *p,size_t n) {
    uint8_t *copy=malloc(n);if (!copy) return;memcpy(copy,p,n);
    if (s->ep.pVirtualChannelWriteEx(s->init,s->open,copy,(UINT32)n,copy)!=CHANNEL_RC_OK) free(copy);
}
static void confirm(sound_channel *s) {
    uint8_t p[8]={SNDC_WAVECONFIRM,0,4,0,0,0,0,0};w16(p+4,s->stamp);p[6]=s->block;send_packet(s,p,sizeof p);
}
static bool parse(sound_channel *s,uint8_t *p,size_t n) {
    if (s->wave) {
        s->wave=false;
        if (n<s->wave_size || n<4) return false;
        memcpy(p,s->first,4);play(s,p,s->wave_size,s->format);confirm(s);return true;
    }
    if (n && p[0]==SNDC_FORMATS) s->nformats=0;
    if (n<4) return false;
    unsigned body=u16(p+2),type=p[0];p+=4;n-=4;
    if (type!=SNDC_WAVE && n<body) return false;
    if (type==SNDC_FORMATS) {
        if (body<20) return false;
        unsigned count=u16(p+14);size_t pos=20,accepted=0;
        uint8_t reply[24+128*18]={SNDC_FORMATS,0};size_t used=24;
        unsigned version=u16(p+17);
        if (version>6) version=6;
        w32(reply+4,TSSNDCAPS_ALIVE);w32(reply+8,0xffffffff);w16(reply+21,version);
        for (unsigned i=0;i<count;i++) {
            if (pos+18>body) return false;
            const uint8_t *f=p+pos;size_t extra=u16(f+16);
            if (pos+18+extra>body) return false;
            unsigned ch=u16(f+2),rate=u32(f+4),bits=u16(f+14);
            if (accepted<128 && u16(f)==1 && (ch==1||ch==2) && (bits==8||bits==16) && rate>=8000 && rate<=192000 && u16(f+12)==ch*bits/8 && u32(f+8)==rate*ch*bits/8) {
                s->formats[accepted++]=(pcm_format){ch,bits,rate};
                memcpy(reply+used,f,16);w16(reply+used+16,0);used+=18;
            }
            pos+=18+extra;
        }
        s->nformats=accepted;
        w16(reply+2,used-4);w16(reply+18,s->nformats);send_packet(s,reply,used);
        // MS-RDPEA requires the quality PDU after the client formats from v6.
        if (version>=6) {
            uint8_t quality[8]={SNDC_QUALITYMODE,0,4,0};
            w16(quality+4,HIGH_QUALITY);
            send_packet(s,quality,sizeof quality);
        }
        return true;
    }
    if (type==SNDC_TRAINING) {
        if (body<4) return false;
        uint8_t r[8]={SNDC_TRAINING,0,4,0};memcpy(r+4,p,4);send_packet(s,r,8);return true;
    }
    if (type==SNDC_WAVE) {
        if (body<12 || n<12 || u16(p+2)>=s->nformats) return false;
        s->stamp=u16(p);s->format=u16(p+2);s->block=p[4];memcpy(s->first,p+8,4);
        s->wave_size=body-8;s->wave=true;return true;
    }
    if (type==SNDC_WAVE2) {
        if (body<12 || u16(p+2)>=s->nformats) return false;
        s->stamp=u16(p);s->block=p[4];play(s,p+12,body-12,u16(p+2));confirm(s);return true;
    }
    if (type==SNDC_CLOSE) stop_audio(s);
    return true;
}
static VOID VCAPITYPE channel_event(LPVOID opaque,DWORD handle,UINT event,LPVOID data,UINT32 length,UINT32 total,UINT32 flags) {
    sound_channel *s=opaque;
    if (event==CHANNEL_EVENT_WRITE_COMPLETE || event==CHANNEL_EVENT_WRITE_CANCELLED) { free(data);return; }
    if (event!=CHANNEL_EVENT_DATA_RECEIVED || handle!=s->open || (flags&(CHANNEL_FLAG_SUSPEND|CHANNEL_FLAG_RESUME))) return;
    if (flags&CHANNEL_FLAG_FIRST) {
        free(s->packet);s->packet=NULL;s->size=0;s->expected=total;
        if (!total || total>2*1024*1024) return;
        s->packet=malloc(total);
    }
    if (!s->packet || total!=s->expected || length>s->expected-s->size) return;
    memcpy(s->packet+s->size,data,length);s->size+=length;
    if (flags&CHANNEL_FLAG_LAST) {
        if (s->size!=s->expected || !parse(s,s->packet,s->size)) s->wave=false;
        free(s->packet);s->packet=NULL;s->size=s->expected=0;
    }
}
static VOID VCAPITYPE init_event(LPVOID opaque,LPVOID init,UINT event,LPVOID data,UINT length) {
    sound_channel *s=opaque;(void)data;(void)length;(void)init;
    if (event==CHANNEL_EVENT_CONNECTED) {
        if (s->ep.pVirtualChannelOpenEx(s->init,&s->open,s->def.name,channel_event)!=CHANNEL_RC_OK) s->open=0;
    } else if (event==CHANNEL_EVENT_DISCONNECTED) {
        stop_audio(s);
        if (s->open) { UINT rc=s->ep.pVirtualChannelCloseEx(s->init,s->open);(void)rc;s->open=0; }
    } else if (event==CHANNEL_EVENT_TERMINATED) { stop_audio(s);free(s->packet);free(s); }
}
BOOL VCAPITYPE hb_rdpsnd_entry(PCHANNEL_ENTRY_POINTS_EX ep,PVOID init) {
    CHANNEL_ENTRY_POINTS_FREERDP_EX *e=(void *)ep;
    if (e->cbSize<sizeof *e || e->MagicNumber!=FREERDP_CHANNEL_MAGIC_NUMBER) return FALSE;
    sound_channel *s=calloc(1,sizeof *s);if (!s) return FALSE;
    s->ep=*e;s->init=init;s->rd=hb__rd_rdp_context(e->context);atomic_init(&s->pending,0);
    memcpy(s->def.name,"rdpsnd",7);s->def.options=CHANNEL_OPTION_INITIALIZED|CHANNEL_OPTION_ENCRYPT_RDP;
    if (!s->rd || s->ep.pVirtualChannelInitEx(s,NULL,init,&s->def,1,VIRTUAL_CHANNEL_VERSION_WIN2000,init_event)!=CHANNEL_RC_OK) { free(s);return FALSE; }
    return TRUE;
}
#endif
