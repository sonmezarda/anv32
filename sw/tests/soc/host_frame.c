// End-to-end PS/CPU smoke test: input, console, DDR frame, ACK and exit.
#include "../../doom/platform.h"

int main(void)
{
    volatile unsigned char *frame = (volatile unsigned char *)0x80010000u;
    volatile unsigned int *palette = (volatile unsigned int *)0x80020000u;
    unsigned int event;
    do { event = PLATFORM_KEY; } while (!(event & 0x80000000u));
    if (event != 0x8000011bu) { PLATFORM_EXIT = 1; for (;;) { } }
    PLATFORM_PUTC = 'O'; PLATFORM_PUTC = 'K'; PLATFORM_PUTC = '\n';
    for (unsigned int i = 0; i < 256; i++) palette[i] = (i << 16) | ((255u-i) << 8) | i;
    for (unsigned int i = 0; i < 64000; i++) frame[i] = (unsigned char)i;
    PLATFORM_PALETTE = (unsigned int)palette;
    PLATFORM_FRAME = (unsigned int)frame;
    while (PLATFORM_STATUS & 1u) { }
    PLATFORM_EXIT = 0;
    for (;;) { }
}
