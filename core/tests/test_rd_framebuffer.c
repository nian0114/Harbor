#include "rd_priv.h"
#include "test.h"
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>

static void partial_frame(hb_rd *rd, int width, int height)
{
    size_t size = (size_t)width * height * 4;
    uint8_t *source = malloc(size);
    memset(source, 255, size);
    CHECK(hb__rd_fb_update(rd, source, width*4, width, height, 1, 1, 1, 1));
    const uint8_t *pixels = NULL;
    int w = 0, h = 0, stride = 0;
    CHECK(hb_rd_fb_lock(rd, &pixels, &w, &h, &stride));
    CHECK_EQ_INT(w, width); CHECK_EQ_INT(h, height); CHECK_EQ_INT(stride, width*4);
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            for (int c = 0; c < 4; c++)
                CHECK_EQ_INT(pixels[y*stride+x*4+c], x == 1 && y == 1 ? 255 : 0);
        }
    }
    hb_rd_fb_unlock(rd);
    /* Poison the entire old frame before resizing, including a reshape with
     * the same byte count. Reallocated storage must not retain these pixels. */
    CHECK(hb__rd_fb_update(rd, source, width*4, width, height, 0, 0, width, height));
    free(source);
}

int main(void)
{
    hb_rd rd = {0};
    pthread_mutex_init(&rd.fb_mu, NULL); pthread_mutex_init(&rd.ev_mu, NULL);
    int events[2]; CHECK(pipe(events) == 0);
    rd.ev_r = events[0]; rd.ev_w = events[1];
    fcntl(rd.ev_r, F_SETFL, O_NONBLOCK); fcntl(rd.ev_w, F_SETFL, O_NONBLOCK);
    partial_frame(&rd, 16, 8);
    partial_frame(&rd, 8, 16);
    partial_frame(&rd, 8, 4);
    hb_rd_event event;
    while (hb_rd_next_event(&rd, &event)) hb_rd_event_clear(&event);
    free(rd.fb); close(rd.ev_r); close(rd.ev_w);
    pthread_mutex_destroy(&rd.fb_mu); pthread_mutex_destroy(&rd.ev_mu);
    printf("rd_framebuffer: %d checks, %d failures\n", hb_t_checks, hb_t_failures);
    TEST_RETURN();
}
