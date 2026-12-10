#ifndef HARBOR_FRAME_TEST_SUPPORT_H
#define HARBOR_FRAME_TEST_SUPPORT_H
#include <stdbool.h>
#include <stdint.h>
typedef struct hb_rd hb_rd;
typedef struct hb_session hb_session;
typedef struct hb_sftp_result hb_sftp_result;
void hb_test_session_emit_sftp(hb_session *session,hb_sftp_result *result);
/* Feed decoded test pixels into the real common framebuffer/event pipeline. */
bool hb_test_rd_update(hb_rd *rd, const uint8_t *pixels, int width, int height,
                       int x, int y, int damage_width, int damage_height);
#endif
