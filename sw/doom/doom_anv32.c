/*
 * doomgeneric port for the anv32 simulation platform or PS-controlled SoC.
 * Draws into an indexed 320x200 buffer (CMAP256). The host variant waits for
 * a frame/palette ACK and accepts Doom key events from the PS mailbox.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "doomgeneric.h"
#include "i_video.h"
#include "platform.h"

static uint64_t read_cycles(void)
{
    uint32_t hi, lo, hi2;

    do {
        __asm__ volatile ("rdcycleh %0" : "=r"(hi));
        __asm__ volatile ("rdcycle %0" : "=r"(lo));
        __asm__ volatile ("rdcycleh %0" : "=r"(hi2));
    } while (hi != hi2);
    return ((uint64_t)hi << 32) | lo;
}

__attribute__((interrupt("machine"), aligned(4)))
static void trap_handler(void)
{
    uint32_t mcause, mepc, mtval;

    __asm__ volatile ("csrr %0, mcause" : "=r"(mcause));
    __asm__ volatile ("csrr %0, mepc" : "=r"(mepc));
    __asm__ volatile ("csrr %0, mtval" : "=r"(mtval));
    printf("\ntrap: mcause=%lu mepc=%08lx mtval=%08lx\n",
           (unsigned long)mcause, (unsigned long)mepc, (unsigned long)mtval);
    _exit(-2);
}

void DG_Init(void)
{
}

void DG_DrawFrame(void)
{
    __asm__ volatile ("" ::: "memory");
    PLATFORM_PALETTE = (uint32_t)(uintptr_t)colors;
    PLATFORM_FRAME = (uint32_t)(uintptr_t)DG_ScreenBuffer;
#ifdef PLATFORM_HOST
    // The host copies the frame and palette before acknowledging it. Keep
    // the game's buffers unchanged until that snapshot has completed.
    while (PLATFORM_STATUS & 1u) { }
#endif
    __asm__ volatile ("" ::: "memory");
}

uint32_t DG_GetTicksMs(void)
{
    return (uint32_t)(read_cycles() / (PLATFORM_CPU_HZ / 1000u));
}

void DG_SleepMs(uint32_t ms)
{
    uint32_t start = DG_GetTicksMs();

    while (DG_GetTicksMs() - start < ms) {
    }
}

int DG_GetKey(int *pressed, unsigned char *key)
{
#ifdef PLATFORM_HOST
    uint32_t event = PLATFORM_KEY;
    if (!(event & 0x80000000u)) return 0;
    *pressed = (event >> 8) & 1u;
    *key = (unsigned char)event;
    return 1;
#else
    (void)pressed;
    (void)key;
    return 0;
#endif
}

void DG_SetWindowTitle(const char *title)
{
    (void)title;
}

int main(void)
{
    static char *argv[] = { "doom", "-iwad", "doom1.wad", NULL };

    __asm__ volatile ("csrw mtvec, %0" : : "r"(trap_handler));

    doomgeneric_Create(3, argv);
    for (;;) {
        doomgeneric_Tick();
    }
}
