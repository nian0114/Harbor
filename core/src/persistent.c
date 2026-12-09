#include "harbor/persistent.h"
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

struct hb_persist_decoder {
    uint8_t header[HB_PERSIST_HEADER];
    size_t header_have, have;
    uint8_t *payload;
    hb_persist_frame frame;
    hb_persist_frame_fn callback;
    void *ud;
    bool failed;
};
static uint32_t get32(const uint8_t *p) { return (uint32_t)p[0]<<24|(uint32_t)p[1]<<16|(uint32_t)p[2]<<8|p[3]; }
static uint64_t get64(const uint8_t *p) { return (uint64_t)get32(p)<<32|get32(p+4); }
static void put32(uint8_t *p, uint32_t n) { p[0]=n>>24;p[1]=n>>16;p[2]=n>>8;p[3]=n; }
static void put64(uint8_t *p, uint64_t n) { put32(p,(uint32_t)(n>>32));put32(p+4,(uint32_t)n); }
static bool valid_type(char type) { return type && strchr("HOZRIANSXEQKU",type) != NULL; }
bool hb_persist_valid_id(const char *id)
{
    size_t n=id?strlen(id):0;
    if(!n||n>64)return false;
    for(size_t i=0;i<n;i++)if(!((id[i]>='a'&&id[i]<='z')||(id[i]>='A'&&id[i]<='Z')||
        (id[i]>='0'&&id[i]<='9')||id[i]=='-'||id[i]=='_'))return false;
    return true;
}
hb_err hb_persist_encode(char type,uint64_t offset,uint64_t time_ms,const void *payload,size_t length,uint8_t **out,size_t *out_length)
{
    if(!out||!out_length)return HB_ERR_INVALID;
    *out=NULL;*out_length=0;
    if(!valid_type(type)||length>HB_PERSIST_MAX_PAYLOAD||(length&&!payload))return HB_ERR_INVALID;
    uint8_t *bytes=malloc(HB_PERSIST_HEADER+length);
    if(!bytes)return HB_ERR_NOMEM;
    memcpy(bytes,"HBPT",4);bytes[4]=HB_PERSIST_VERSION;bytes[5]=(uint8_t)type;bytes[6]=bytes[7]=0;
    put32(bytes+8,(uint32_t)length);put64(bytes+12,offset);put64(bytes+20,time_ms);
    if(length)memcpy(bytes+HB_PERSIST_HEADER,payload,length);
    *out=bytes;*out_length=HB_PERSIST_HEADER+length;return HB_OK;
}
hb_persist_decoder *hb_persist_decoder_new(hb_persist_frame_fn callback,void *ud)
{
    if(!callback)return NULL;
    hb_persist_decoder *decoder=calloc(1,sizeof *decoder);
    if(decoder){decoder->callback=callback;decoder->ud=ud;}return decoder;
}
void hb_persist_decoder_free(hb_persist_decoder *decoder) { if(decoder){free(decoder->payload);free(decoder);} }
hb_err hb_persist_decoder_feed(hb_persist_decoder *d,const uint8_t *bytes,size_t length)
{
    if(!d||(!bytes&&length)||d->failed)return HB_ERR_INVALID;
    while(length){
        if(d->header_have<HB_PERSIST_HEADER){
            size_t n=HB_PERSIST_HEADER-d->header_have;if(n>length)n=length;
            memcpy(d->header+d->header_have,bytes,n);d->header_have+=n;bytes+=n;length-=n;
            if(d->header_have<HB_PERSIST_HEADER)continue;
            if(memcmp(d->header,"HBPT",4)||d->header[4]!=HB_PERSIST_VERSION||d->header[6]||d->header[7]||
               !valid_type((char)d->header[5])||get32(d->header+8)>HB_PERSIST_MAX_PAYLOAD){d->failed=true;return HB_ERR_INVALID;}
            d->frame=(hb_persist_frame){.type=(char)d->header[5],.length=get32(d->header+8),
                .offset=get64(d->header+12),.time_ms=get64(d->header+20)};
            if(d->frame.length){d->payload=malloc(d->frame.length);if(!d->payload){d->failed=true;return HB_ERR_NOMEM;}}
        }
        size_t n=d->frame.length-d->have;if(n>length)n=length;
        if(n){memcpy(d->payload+d->have,bytes,n);d->have+=n;bytes+=n;length-=n;}
        if(d->have==d->frame.length){
            d->frame.payload=d->payload;
            int result=d->callback(&d->frame,d->ud);
            free(d->payload);d->payload=NULL;d->have=0;d->header_have=0;
            if(result){d->failed=true;return HB_ERR_INVALID;}
        }
    }
    return HB_OK;
}
hb_err hb_persist_output(const hb_persist_frame *frame,uint8_t **out,size_t *length)
{
    if(!out||!length)return HB_ERR_INVALID;
    *out=NULL;*length=0;
    if(!frame||frame->length>HB_PERSIST_MAX_PAYLOAD||(!frame->payload&&frame->length))return HB_ERR_INVALID;
    size_t n;
    if(frame->type=='O')n=frame->length;
    else if(frame->type=='Z'&&frame->length>=4)n=get32(frame->payload);
    else return HB_ERR_INVALID;
    if(n>HB_PERSIST_MAX_OUTPUT)return HB_ERR_INVALID;
    uint8_t *bytes=malloc(n?n:1);if(!bytes)return HB_ERR_NOMEM;
    if(frame->type=='O'){if(n)memcpy(bytes,frame->payload,n);}
    else {
        z_stream stream={0};
        stream.next_in=(Bytef *)frame->payload+4;stream.avail_in=frame->length-4;
        stream.next_out=bytes;stream.avail_out=(uInt)n;
        if(inflateInit(&stream)!=Z_OK){free(bytes);return HB_ERR_INVALID;}
        int result=inflate(&stream,Z_FINISH);
        bool valid=result==Z_STREAM_END&&stream.total_out==n&&stream.total_in==frame->length-4;
        inflateEnd(&stream);
        if(!valid){free(bytes);return HB_ERR_INVALID;}
    }
    *out=bytes;*length=n;return HB_OK;
}
