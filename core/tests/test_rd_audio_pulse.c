#include "../src/rd_audio.c"
#include "test.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <time.h>

hb_rd *hb__rd_rdp_context(const rdpContext *context) { (void)context; return NULL; }

static unsigned format_replies;
static UINT VCAPITYPE capture_reply(LPVOID init, DWORD handle, LPVOID data,
                                    ULONG size, LPVOID opaque) {
    (void)init; (void)handle; (void)opaque;
    CHECK(size >= 24);
    if (size >= 24) CHECK_EQ_INT(u16((uint8_t *)data + 18), 1);
    format_replies++;
    free(data);
    return CHANNEL_RC_OK;
}
static void formats_atomic(void) {
    sound_channel s = {0};
    s.ep.pVirtualChannelWriteEx = capture_reply;
    uint8_t packet[60] = {SNDC_FORMATS, 0};
    w16(packet+2, 38); w16(packet+18, 1);
    uint8_t *f = packet+24;
    w16(f, 1); w16(f+2, 2); w32(f+4, 48000);
    w32(f+8, 192000); w16(f+12, 4); w16(f+14, 16);
    CHECK(parse(&s, packet, 42));
    CHECK_EQ_INT(s.nformats, 1);
    CHECK_EQ_INT(s.formats[0].rate, 48000);
    CHECK_EQ_INT(format_replies, 1);
    /* First entry is valid but the declared second entry is truncated. */
    w16(packet+18, 2);
    CHECK(!parse(&s, packet, 42));
    CHECK_EQ_INT(s.nformats, 0);
    CHECK_EQ_INT(format_replies, 1);
    /* An overlong extension must not publish the first valid entry either. */
    w16(packet+2, 56); w16(packet+58, 1);
    CHECK(!parse(&s, packet, sizeof packet));
    CHECK_EQ_INT(s.nformats, 0);
    CHECK_EQ_INT(format_replies, 1);
    s.nformats = 1;
    CHECK(!parse(&s, packet, 41));
    CHECK_EQ_INT(s.nformats, 0);
    w16(packet+2, 38); w16(packet+18, 1);
    CHECK(parse(&s, packet, 42));
    CHECK_EQ_INT(s.nformats, 1);
    CHECK_EQ_INT(format_replies, 2);
}

static double now(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}
static uint8_t samples[4096];
static size_t wait_write(hb_pulse_sink *sink) {
    double deadline = now() + 4;
    size_t n;
    do {
        n = hb_pulse_sink_write(sink, samples, sizeof samples);
        if (n) return n;
        usleep(10000);
    } while (now() < deadline);
    return 0;
}
static void unavailable(void) {
    char dir[] = "/tmp/harbor-audio-XXXXXX";
    CHECK(mkdtemp(dir) != NULL);
    char address[128]; snprintf(address, sizeof address, "unix:%s/socket", dir);
    setenv("PULSE_SERVER", address, 1);
    double start = now();
    for (int i = 0; i < 12; i++) {
        hb_pulse_sink *s = hb_pulse_sink_new(48000, 2, 16);
        CHECK_EQ_INT(hb_pulse_sink_write(s, samples, sizeof samples), 0);
        hb_pulse_sink_mute(s, true); hb_pulse_sink_mute(s, false);
        hb_pulse_sink_free(s);
    }
    CHECK(now() - start < 3);
    /* A listening endpoint which never completes the Pulse handshake. */
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    snprintf(a.sun_path, sizeof a.sun_path, "%s/socket", dir);
    CHECK(bind(fd, (struct sockaddr *)&a, sizeof a) == 0);
    CHECK(listen(fd, 16) == 0);
    start = now();
    for (int i = 0; i < 4; i++) {
        hb_pulse_sink *s = hb_pulse_sink_new(48000, 2, 16);
        CHECK(s != NULL);
        usleep(20000);
        CHECK_EQ_INT(hb_pulse_sink_write(s, samples, sizeof samples), 0);
        hb_pulse_sink_mute(s, true);
        hb_pulse_sink_free(s);
    }
    CHECK(now() - start < 3);
    close(fd); unlink(a.sun_path); rmdir(dir);
}
static void playback(void) {
    for (unsigned bits = 8; bits <= 16; bits += 8)
        for (unsigned ch = 1; ch <= 2; ch++) {
            hb_pulse_sink *s = hb_pulse_sink_new(48000, ch, bits);
            CHECK(s != NULL);
            CHECK_EQ_INT(wait_write(s), sizeof samples);
            hb_pulse_sink_mute(s, true);
            CHECK_EQ_INT(hb_pulse_sink_write(s, samples, sizeof samples), 0);
            hb_pulse_sink_mute(s, false);
            CHECK_EQ_INT(wait_write(s), sizeof samples);
            CHECK_EQ_INT(hb_pulse_sink_write(s, samples, 1024*1024+1), 0);
            if (ch * bits / 8 > 1)
                CHECK_EQ_INT(hb_pulse_sink_write(s, samples, 1), 0);
            hb_pulse_sink_free(s);
        }
    hb_rd rd = {0};
    pthread_mutex_init(&rd.in_mu, NULL);
    atomic_init(&rd.audio_enabled, true);
    atomic_init(&rd.audio_bytes, 0);
    sound_channel s = {.rd = &rd, .nformats = 2,
        .formats = {{2,16,48000}, {1,8,8000}}};
    for (unsigned format = 0; format < 2; format++) {
        uint64_t before = atomic_load(&rd.audio_bytes);
        double deadline = now() + 4;
        do { play(&s, samples, sizeof samples, format); usleep(10000); }
        while (atomic_load(&rd.audio_bytes) == before && now() < deadline);
        CHECK(atomic_load(&rd.audio_bytes) > before);
        CHECK_EQ_INT(s.current.rate, s.formats[format].rate);
        CHECK(rd.audio_queue == s.queue);
        atomic_store(&rd.audio_enabled, false);
        pthread_mutex_lock(&rd.in_mu); hb__rd_audio_volume(&rd); pthread_mutex_unlock(&rd.in_mu);
        before = atomic_load(&rd.audio_bytes);
        play(&s, samples, sizeof samples, format);
        CHECK_EQ_INT(atomic_load(&rd.audio_bytes), before);
        atomic_store(&rd.audio_enabled, true);
        pthread_mutex_lock(&rd.in_mu); hb__rd_audio_volume(&rd); pthread_mutex_unlock(&rd.in_mu);
    }
    stop_audio(&s); stop_audio(&s);
    CHECK(rd.audio_queue == NULL && s.queue == NULL);
    pthread_mutex_destroy(&rd.in_mu);
}
/* Sustained PCM for the external null-sink monitor, beyond queue acceptance. */
static void emit_samples(void) {
    hb_pulse_sink *s = hb_pulse_sink_new(48000, 2, 16);
    CHECK(s != NULL);
    /* Allow the private server to start consuming before timing playback.
     * A distinct marker keeps startup data out of the measured phases. */
    memset(samples, 0x10, sizeof samples);
    size_t warm = 0;
    double ready_deadline = now() + 5;
    while (warm < 48000 * 4 && now() < ready_deadline) {
        warm += hb_pulse_sink_write(s, samples, sizeof samples);
        usleep(20000);
    }
    CHECK(warm >= 48000 * 4);
    for (int phase = 0; phase < 3; phase++) {
        bool muted = phase == 1;
        hb_pulse_sink_mute(s, muted);
        memset(samples, phase == 2 ? 0x40 : 0x20, sizeof samples);
        size_t total = 0;
        double deadline = now() + (muted ? 1.2 : 1.5);
        while (now() < deadline) {
            total += hb_pulse_sink_write(s, samples, sizeof samples);
            usleep(20000);
        }
        fprintf(stderr, "PCM phase %d: %zu bytes accepted\n", phase, total);
        if (muted) CHECK_EQ_INT(total, 0);
        else CHECK(total >= 48000 * 4);
    }
    usleep(300000);
    hb_pulse_sink_free(s);
}
/* The controller restarts the private daemon while this same sink survives. */
static void restart_playback(void) {
    hb_pulse_sink *s = hb_pulse_sink_new(48000, 2, 16);
    CHECK(s != NULL);
    CHECK_EQ_INT(wait_write(s), sizeof samples);
    hb_pulse_sink_mute(s, true);
    puts("restart-ready"); fflush(stdout);
    char command[32];
    CHECK(fgets(command, sizeof command, stdin) != NULL);
    CHECK(!strcmp(command, "restarted\n"));
    double deadline = now() + 1.5;
    while (now() < deadline) {
        CHECK_EQ_INT(hb_pulse_sink_write(s, samples, sizeof samples), 0);
        usleep(20000);
    }
    hb_pulse_sink_mute(s, false);
    memset(samples, 0x60, sizeof samples);
    CHECK_EQ_INT(wait_write(s), sizeof samples);
    deadline = now() + 1.5;
    while (now() < deadline) {
        hb_pulse_sink_write(s, samples, sizeof samples);
        usleep(20000);
    }
    usleep(300000);
    hb_pulse_sink_free(s);
}
int main(int argc, char **argv) {
    formats_atomic();
    memset(samples, 0x20, sizeof samples);
    CHECK(hb_pulse_sink_new(7999, 2, 16) == NULL);
    CHECK(hb_pulse_sink_new(192001, 2, 16) == NULL);
    CHECK(hb_pulse_sink_new(48000, 3, 16) == NULL);
    CHECK(hb_pulse_sink_new(48000, 2, 24) == NULL);
    hb_pulse_sink_free(NULL); hb_pulse_sink_mute(NULL, true);
    if (argc == 2 && !strcmp(argv[1], "--server")) playback();
    else if (argc == 2 && !strcmp(argv[1], "--emit")) emit_samples();
    else if (argc == 2 && !strcmp(argv[1], "--restart")) restart_playback();
    else unavailable();
    fprintf(stderr, "rd-audio-pulse: %d checks, %d failures\n", hb_t_checks, hb_t_failures);
    TEST_RETURN();
}

