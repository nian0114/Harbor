#ifndef HB_SERIAL_H
#define HB_SERIAL_H
#include "session.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef enum { HB_SERIAL_PARITY_NONE, HB_SERIAL_PARITY_EVEN, HB_SERIAL_PARITY_ODD } hb_serial_parity;
typedef enum { HB_SERIAL_FLOW_NONE, HB_SERIAL_FLOW_HARDWARE, HB_SERIAL_FLOW_SOFTWARE } hb_serial_flow;
typedef struct {
    const char *device;
    int baud, data_bits, stop_bits;
    hb_serial_parity parity;
    hb_serial_flow flow;
} hb_serial_opts;
/* Opens a character terminal exclusively and configures raw serial I/O.
 * Failure returns NULL and sets errno. reuse remains caller-owned on failure.
 * No shell, shell history or device discovery commands are executed. */
hb_session *hb_session_new_serial(const hb_serial_opts *opts, int rows, int cols,
                                  int scrollback_lines, hb_vt *reuse);
#ifdef __cplusplus
}
#endif
#endif
