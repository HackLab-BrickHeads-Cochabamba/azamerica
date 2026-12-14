#ifndef S926_DOOM_PLATFORM_H
#define S926_DOOM_PLATFORM_H

#include <stddef.h>
#include <stdint.h>

#define S926_DISPLAY_WIDTH 720
#define S926_DISPLAY_HEIGHT 576

struct s926_doom_platform {
    /* Return the current writable 720x576, tightly packed BGRA display surface. */
    volatile uint32_t *(*surface)(void);
    void (*present)(void);
    uint32_t (*ticks_ms)(void);
    void (*sleep_ms)(uint32_t ms);
    uint32_t (*ir_word)(void);
};

/* Bind before doomgeneric_Create. All callbacks must remain valid until exit. */
void s926_doom_bind(const struct s926_doom_platform *platform);

/* The caller keeps the name and USB-loaded IWAD alive for the engine session. */
int s926_doom_bind_iwad(const char *name, const void *bytes, size_t length);
size_t s926_doom_iwad_bytes_read(void);

#endif
