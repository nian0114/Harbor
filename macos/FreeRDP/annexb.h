#ifndef HARBOR_VT_ANNEXB_H
#define HARBOR_VT_ANNEXB_H
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* RDP AVC payloads contain one Annex B access unit. VideoToolbox expects
 * four-byte, big-endian NAL lengths. Validate the complete packet before
 * changing decoder parameter sets or submitting anything to the service. */
typedef struct {
    uint8_t *data;
    size_t size;
    const uint8_t *sps, *pps;
    size_t sps_size, pps_size;
    bool picture, idr;
} hb_vt_packet;

static size_t hb_vt_start_code(const uint8_t *data, size_t size, size_t offset)
{
    if (offset + 3 > size || data[offset] || data[offset+1]) return 0;
    if (data[offset+2] == 1) return 3;
    if (offset + 4 <= size && data[offset+2] == 0 && data[offset+3] == 1) return 4;
    return 0;
}

static bool hb_vt_parse_annexb(const uint8_t *src, size_t size, hb_vt_packet *packet)
{
    memset(packet, 0, sizeof(*packet));
    if (!src || size < 4 || size > 32*1024*1024) return false;
    size_t begin = 0;
    while (begin < size && !hb_vt_start_code(src,size,begin)) {
        if (src[begin++]) return false; /* only leading zero bytes allowed */
    }
    if (begin == size) return false;
    /* A three-byte start code can grow by one byte per NAL. */
    uint8_t *out = malloc(size + size/3 + 4);
    if (!out) return false;
    packet->data = out;
    while (begin < size) {
        size_t prefix = hb_vt_start_code(src,size,begin);
        if (!prefix) goto invalid;
        size_t nal = begin + prefix, end = nal;
        while (end < size && !hb_vt_start_code(src,size,end)) end++;
        begin = end;
        /* Annex B trailing_zero_8bits are not part of the NAL unit. */
        while (end > nal && src[end-1] == 0) end--;
        if (end == nal || (src[nal] & 0x80)) goto invalid;
        unsigned type = src[nal] & 31;
        size_t length = end - nal;
        if (type == 0 || type >= 24) goto invalid;
        if (type == 7 || type == 8) {
            if (length < 2 || length > 65536) goto invalid;
            if (type == 7) { packet->sps=src+nal; packet->sps_size=length; }
            else { packet->pps=src+nal; packet->pps_size=length; }
        } else {
            uint8_t *dst = out + packet->size;
            dst[0]=(uint8_t)(length>>24); dst[1]=(uint8_t)(length>>16);
            dst[2]=(uint8_t)(length>>8); dst[3]=(uint8_t)length;
            memcpy(dst+4,src+nal,length);
            packet->size += length+4;
            if (type >= 1 && type <= 5) packet->picture=true;
            if (type == 5) packet->idr=true;
        }
    }
    return true;
invalid:
    free(out); memset(packet,0,sizeof(*packet)); return false;
}
#endif
