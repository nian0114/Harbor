#ifndef HB_RD_AUDIO_PULSE_H
#define HB_RD_AUDIO_PULSE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef struct hb_pulse_sink hb_pulse_sink;
/* Asynchronous output only. Never waits for a server or for buffer space. */
hb_pulse_sink *hb_pulse_sink_new(unsigned rate, unsigned channels, unsigned bits);
size_t hb_pulse_sink_write(hb_pulse_sink *sink, const uint8_t *data, size_t size);
void hb_pulse_sink_mute(hb_pulse_sink *sink, bool muted);
void hb_pulse_sink_free(hb_pulse_sink *sink);
#endif
