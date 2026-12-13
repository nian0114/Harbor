#ifndef HARBOR_FRAME_TEST_SUPPORT_H
#define HARBOR_FRAME_TEST_SUPPORT_H
#include <stdbool.h>
#include <stdint.h>
typedef struct hb_rd hb_rd;
typedef struct hb_session hb_session;
typedef struct hb_sftp_result hb_sftp_result;
#include "../../../../core/include/harbor/ssh.h"
void *hb_test_sshd_start(int *status);
void *hb_test_sshd_start_home(int *status,const char *home);
void hb_test_sshd_options(void *fixture,hb_ssh_opts *options);
void hb_test_sshd_stop(void *fixture);
void hb_test_session_emit_sftp(hb_session *session,hb_sftp_result *result);
/* Feed decoded test pixels into the real common framebuffer/event pipeline. */
bool hb_test_rd_update(hb_rd *rd, const uint8_t *pixels, int width, int height,
                       int x, int y, int damage_width, int damage_height);
bool hb_test_rd_take_pointer(hb_rd *rd,int *x,int *y,uint32_t *buttons);
#endif
