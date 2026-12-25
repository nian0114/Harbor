#include "rd_audio_pulse.h"
#include <pulse/pulseaudio.h>
#include <stdlib.h>
#include <sys/time.h>

struct hb_pulse_sink {
    pa_threaded_mainloop *loop;
    pa_context *context;
    pa_stream *stream;
    pa_sample_spec spec;
    pa_time_event *retry;
    pa_usec_t attempt_started;
    bool muted, started;
};

static void release_op(pa_operation *op)
{
    if (op) pa_operation_unref(op);
}

/* Called on the mainloop thread, or before it starts/after it stops. */
static void clear_connection(hb_pulse_sink *s)
{
    if (s->stream) {
        pa_stream_set_state_callback(s->stream, NULL, NULL);
        pa_stream_disconnect(s->stream);
        pa_stream_unref(s->stream);
        s->stream = NULL;
    }
    if (s->context) {
        pa_context_set_state_callback(s->context, NULL, NULL);
        pa_context_disconnect(s->context);
        pa_context_unref(s->context);
        s->context = NULL;
    }
}

static void stream_state(pa_stream *stream, void *opaque)
{
    hb_pulse_sink *s = opaque;
    if (pa_stream_get_state(stream) != PA_STREAM_READY) return;
    release_op(pa_context_set_sink_input_mute(s->context,
        pa_stream_get_index(stream), s->muted, NULL, NULL));
    release_op(pa_stream_cork(stream, s->muted, NULL, NULL));
}

static void context_state(pa_context *context, void *opaque)
{
    hb_pulse_sink *s = opaque;
    if (pa_context_get_state(context) != PA_CONTEXT_READY || s->stream) return;
    s->stream = pa_stream_new(context, "Harbor RDP", &s->spec, NULL);
    if (!s->stream) return;
    pa_stream_set_state_callback(s->stream, stream_state, s);
    pa_buffer_attr attr = {
        .maxlength = 1024 * 1024,
        .tlength = (uint32_t)pa_usec_to_bytes(200000, &s->spec),
        .prebuf = 0, .minreq = (uint32_t)-1, .fragsize = (uint32_t)-1
    };
    pa_stream_flags_t flags = PA_STREAM_ADJUST_LATENCY;
    if (s->muted) flags |= PA_STREAM_START_CORKED;
    if (pa_stream_connect_playback(s->stream, NULL, &attr, flags, NULL, NULL) < 0) {
        pa_stream_set_state_callback(s->stream, NULL, NULL);
        pa_stream_unref(s->stream);
        s->stream = NULL;
    }
}

static void connect_sink(hb_pulse_sink *s)
{
    clear_connection(s);
    s->attempt_started = pa_rtclock_now();
    s->context = pa_context_new(pa_threaded_mainloop_get_api(s->loop), "Harbor");
    if (!s->context) return;
    pa_context_set_state_callback(s->context, context_state, s);
    if (pa_context_connect(s->context, NULL, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0)
        clear_connection(s);
}

static void retry_connection(pa_mainloop_api *api, pa_time_event *event,
                             const struct timeval *scheduled, void *opaque)
{
    hb_pulse_sink *s = opaque;
    (void)scheduled;
    pa_context_state_t state = s->context
        ? pa_context_get_state(s->context) : PA_CONTEXT_FAILED;
    bool ready = state == PA_CONTEXT_READY && s->stream &&
        pa_stream_get_state(s->stream) == PA_STREAM_READY;
    bool failed = !PA_CONTEXT_IS_GOOD(state) ||
        (state == PA_CONTEXT_READY && (!s->stream ||
         !PA_STREAM_IS_GOOD(pa_stream_get_state(s->stream))));
    /* Bound a stalled handshake; never wait on the RDP/UI thread or retain
     * disconnected PCM. A replacement stream inherits the current mute state. */
    if (failed || (!ready && pa_rtclock_now() - s->attempt_started >= 5000000))
        connect_sink(s);
    struct timeval next;
    pa_gettimeofday(&next);
    pa_timeval_add(&next, 1000000);
    api->time_restart(event, &next);
}

hb_pulse_sink *hb_pulse_sink_new(unsigned rate, unsigned channels, unsigned bits)
{
    if (rate < 8000 || rate > 192000 || (channels != 1 && channels != 2) ||
        (bits != 8 && bits != 16)) return NULL;
    hb_pulse_sink *s = calloc(1, sizeof *s);
    if (!s) return NULL;
    s->spec = (pa_sample_spec){bits == 8 ? PA_SAMPLE_U8 : PA_SAMPLE_S16LE, rate, channels};
    s->loop = pa_threaded_mainloop_new();
    if (!s->loop) goto fail;
    connect_sink(s);
    pa_mainloop_api *api = pa_threaded_mainloop_get_api(s->loop);
    struct timeval next;
    pa_gettimeofday(&next);
    pa_timeval_add(&next, 1000000);
    s->retry = api->time_new(api, &next, retry_connection, s);
    if (!s->retry) goto fail;
    if (pa_threaded_mainloop_start(s->loop) < 0) goto fail;
    s->started = true;
    return s;
fail:
    hb_pulse_sink_free(s);
    return NULL;
}

size_t hb_pulse_sink_write(hb_pulse_sink *s, const uint8_t *data, size_t size)
{
    if (!s || !data || !size || size > 1024 * 1024 ||
        size % pa_frame_size(&s->spec)) return 0;
    size_t accepted = 0;
    pa_threaded_mainloop_lock(s->loop);
    if (!s->muted && s->stream && pa_stream_get_state(s->stream) == PA_STREAM_READY) {
        size_t available = pa_stream_writable_size(s->stream);
        if (available != (size_t)-1 && available >= size &&
            pa_stream_write(s->stream, data, size, NULL, 0, PA_SEEK_RELATIVE) == 0)
            accepted = size;
    }
    pa_threaded_mainloop_unlock(s->loop);
    return accepted;
}

void hb_pulse_sink_mute(hb_pulse_sink *s, bool muted)
{
    if (!s) return;
    pa_threaded_mainloop_lock(s->loop);
    s->muted = muted;
    if (s->stream && pa_stream_get_state(s->stream) == PA_STREAM_READY) {
        release_op(pa_context_set_sink_input_mute(s->context,
            pa_stream_get_index(s->stream), muted, NULL, NULL));
        release_op(pa_stream_cork(s->stream, muted, NULL, NULL));
        if (muted) release_op(pa_stream_flush(s->stream, NULL, NULL));
    }
    pa_threaded_mainloop_unlock(s->loop);
}

void hb_pulse_sink_free(hb_pulse_sink *s)
{
    if (!s) return;
    if (s->started) pa_threaded_mainloop_stop(s->loop);
    if (s->retry) pa_threaded_mainloop_get_api(s->loop)->time_free(s->retry);
    clear_connection(s);
    if (s->loop) pa_threaded_mainloop_free(s->loop);
    free(s);
}
