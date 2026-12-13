// Synthetic loopback framebuffer for DesktopFileTransferTests only.
#include <rfb/rfb.h>
#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int received;
static int extended;
static void cut_utf8(char *text, int length, rfbClientPtr client)
{
    (void)client;
    const char expected[] = "\xe4\xb8\xad\xf0\x9f\x8c\x8a";
    if (length > 0 && !text[length-1]) --length;
    received += length == (int)sizeof(expected)-1 && !memcmp(text, expected, length) ? 1 : 100;
}
static void cut_text(char *text, int length, rfbClientPtr client)
{
    (void)client;
    received += length == 4 && !memcmp(text, "caf\xe9", 4) ? 1 : 100;
}

static void verify_clipboard(rfbBool down, rfbKeySym key, rfbClientPtr client)
{
    if (!down || key < '1' || key > '4') return;
    rfbScreenInfoPtr screen = client->screen;
    if (extended)
        rfbSendServerCutTextUTF8(screen, "\xe6\x96\x87\xf0\x9f\x8c\x8a", 7, "??", 2);
    else
        rfbSendServerCutText(screen, "ol\xe9", 3);
    // A white block acknowledges a matching ClientCutText count before this key.
    int x = (key - '1') * 32;
    unsigned color = received == (key <= '2') ? 0xffffff : 0x808080;
    received = 0;
    for (int y = 0; y < 32; ++y)
        for (int i = x; i < x+32; ++i)
            ((unsigned *)screen->frameBuffer)[y*640+i] = color;
    rfbMarkRectAsModified(screen, x, 0, x+32, 32);
}

int main(int argc, char **argv)
{
    static unsigned pixels[480][640];
    static char *passwords[] = { "fixture", NULL };
    rfbScreenInfoPtr screen = rfbGetScreen(&argc, argv, 640, 480, 8, 3, 4);
    if (!screen)
        return 1;
    for (int y = 0; y < 480; y++)
        for (int x = 0; x < 640; x++)
            pixels[y][x] = (x << 8) ^ y;
    screen->frameBuffer = (char *)pixels;
    if (getenv("HARBOR_VNC_CLIP_TEST")) {
        extended = !strcmp(getenv("HARBOR_VNC_CLIP_TEST"), "extended");
        if (extended) screen->setXCutTextUTF8 = cut_utf8;
        screen->setXCutText = cut_text;
        screen->kbdAddEvent = verify_clipboard;
    }
    screen->authPasswdData = passwords;
    screen->passwordCheck = rfbCheckPasswordByList;
    screen->listenInterface = htonl(INADDR_LOOPBACK);
    screen->ipv6port = -1;
    screen->port = 49152 + arc4random_uniform(16384);
    rfbInitServer(screen);
    if (screen->listenSock == RFB_INVALID_SOCKET)
        return 2;
    printf("%d\n", screen->port);
    fflush(stdout);
    alarm(60);
    while (rfbIsActive(screen))
        rfbProcessEvents(screen, 10000);
    return 0;
}
