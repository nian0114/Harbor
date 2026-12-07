#ifndef HARBOR_FRAME_TEST_SUPPORT_H
#define HARBOR_FRAME_TEST_SUPPORT_H
#include <stdbool.h>
#include <stdint.h>
typedef struct hb_rd hb_rd;
/* Feed decoded test pixels into the real common framebuffer/event pipeline. */
bool hb_test_rd_update(hb_rd *rd, const uint8_t *pixels, int width, int height,
                       int x, int y, int damage_width, int damage_height);
#endif
