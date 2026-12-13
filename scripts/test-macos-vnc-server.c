// Synthetic loopback framebuffer for DesktopFileTransferTests only.
#include <rfb/rfb.h>
#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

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
