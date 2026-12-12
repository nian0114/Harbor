#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

enum { HB_MARKER_WIDTH = 128, HB_MARKER_HEIGHT = 32 };

static inline uint8_t hb_marker_crc(uint32_t id) {
    uint8_t crc = 0;
    for (unsigned i = 0; i < 4; i++, id >>= 8) {
        crc ^= (uint8_t)id;
        for (unsigned j = 0; j < 8; j++)
            crc = (uint8_t)((crc << 1) ^ ((crc & 128) ? 7 : 0));
    }
    return crc;
}

static inline bool hb_marker_fits(size_t bytes, size_t stride) {
    return stride >= HB_MARKER_WIDTH * 4 && bytes >= stride &&
           bytes / stride >= HB_MARKER_HEIGHT;
}

static inline bool hb_marker_write(uint8_t *bgra, size_t bytes, size_t stride, uint32_t id) {
    if (!bgra || !hb_marker_fits(bytes, stride)) return false;
    const uint64_t bits = UINT64_C(0x96) | ((uint64_t)id << 8) |
        ((uint64_t)hb_marker_crc(id) << 40) | UINT64_C(0x3a5c000000000000);
    for (unsigned y = 0; y < HB_MARKER_HEIGHT; y++) {
        for (unsigned x = 0; x < HB_MARKER_WIDTH; x++) {
            uint8_t *p = bgra + y * stride + x * 4;
            p[0] = p[1] = p[2] = (bits >> (16*(y/8)+x/8)) & 1 ? 235 : 16;
            p[3] = 255;
        }
    }
    return true;
}

static inline bool hb_marker_read(const uint8_t *bgra, size_t bytes, size_t stride, uint32_t *out) {
    if (!bgra || !out || !hb_marker_fits(bytes, stride)) return false;
    uint64_t bits = 0;
    for (unsigned bit = 0; bit < 64; bit++) {
        unsigned sum = 0;
        for (unsigned y = 2; y < 6; y++)
            for (unsigned x = 2; x < 6; x++)
                sum += bgra[(bit/16*8+y)*stride+(bit%16*8+x)*4+1];
        if (sum > 80*16 && sum < 170*16) return false;
        if (sum >= 170*16) bits |= UINT64_C(1) << bit;
    }
    const uint32_t id = (uint32_t)(bits >> 8);
    if ((uint8_t)bits != 0x96 || (bits >> 48) != 0x3a5c ||
        (uint8_t)(bits >> 40) != hb_marker_crc(id)) return false;
    *out = id;
    return true;
}
