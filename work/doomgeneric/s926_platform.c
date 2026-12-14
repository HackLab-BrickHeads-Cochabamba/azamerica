#include "doomgeneric.h"
#include "doomkeys.h"
#include "s926_platform.h"

#ifndef GFX_RGBA8888
#error Build DoomGeneric and the S926 adapter with GFX_RGBA8888
#endif
#if DOOMGENERIC_RESX != 320 || DOOMGENERIC_RESY != 200 || defined(CMAP256)
#error The S926 adapter expects a 320x200 32-bit DoomGeneric frame
#endif

#ifdef S926_UNSCALED_VIDEO
#define S926_VIDEO_SCALE 1
#else
#define S926_VIDEO_SCALE 2
#endif

static const struct s926_doom_platform *services;
#ifdef S926_USB_KEYBOARD_CAPTURE
static unsigned held_actions;
static unsigned keyboard_actions;
#else
static unsigned char active_key;
#endif
static uint32_t start_ms;

void s926_doom_bind(const struct s926_doom_platform *platform)
{
    services = platform;
}

#ifdef S926_USB_KEYBOARD_CAPTURE
struct usb_key_capture {
    uint32_t sequence, status, length;
    uint8_t report[8];
};
static const volatile struct usb_key_capture *const capture =
    (const volatile struct usb_key_capture *)(uintptr_t)S926_USB_KEYBOARD_CAPTURE;
#endif

#if defined(S926_USB_KEYBOARD_OSD) || defined(S926_FPS_OSD)
static const uint16_t hex_glyphs[] = {
    0x7b6f, 0x2492, 0x73e7, 0x73cf, 0x5bc9, 0x79cf, 0x79ef, 0x7249,
    0x7bef, 0x7bcf, 0x7bed, 0x69ae, 0x7927, 0x6b6e, 0x79e7, 0x79e4
};

static void draw_glyph(volatile uint32_t *surface, unsigned x, uint16_t glyph)
{
    for (unsigned y = 0; y < 10; ++y)
        for (unsigned col = 0; col < 8; ++col) {
            unsigned bit = 14 - (y / 2) * 3 - col / 2;
            surface[(90 + y) * S926_DISPLAY_WIDTH + x + col] =
                col < 6 && (glyph & (1u << bit)) ? 0xffffffff : 0xff000000;
        }
}
#endif

#ifdef S926_FPS_OSD
static uint32_t fps_window_start, fps_frames, fps_tenths;
#ifdef S926_FPS_PROFILE
static uint32_t copy_sum, present_sum;
static unsigned copy_ms, present_ms, other_ms;
#ifdef S926_COMMIT_TIMING
static volatile uint32_t *const commit_cycles =
    (volatile uint32_t *)(uintptr_t)0x80a69310;
static uint32_t last_lock_cycles, last_submit_cycles;
#endif

static void draw_profile_ms(volatile uint32_t *surface, unsigned x,
                            uint16_t label, unsigned value)
{
    if (value > 999)
        value = 999;
    draw_glyph(surface, x, label);
    draw_glyph(surface, x + 8, hex_glyphs[value / 100]);
    draw_glyph(surface, x + 16, hex_glyphs[value / 10 % 10]);
    draw_glyph(surface, x + 24, hex_glyphs[value % 10]);
}
#endif

static void draw_fps(volatile uint32_t *surface)
{
    uint32_t now = services->ticks_ms();
    uint32_t elapsed = now - fps_window_start;
    if (elapsed >= 1000) {
        fps_tenths = (fps_frames * 10000 + elapsed / 2) / elapsed;
#ifdef S926_FPS_PROFILE
        if (fps_frames) {
            copy_ms = copy_sum / fps_frames;
            present_ms = present_sum / fps_frames;
            unsigned measured = copy_sum + present_sum;
            other_ms = elapsed > measured ? (elapsed - measured) / fps_frames : 0;
        }
        copy_sum = present_sum = 0;
#endif
        fps_frames = 0;
        fps_window_start = now;
    }
    ++fps_frames;

    unsigned value = fps_tenths > 9999 ? 9999 : fps_tenths;
    draw_glyph(surface, 602, 0x79e4); // F
    draw_glyph(surface, 610, 0x7be4); // P
    draw_glyph(surface, 618, 0x79cf); // S
    draw_glyph(surface, 626, 0);
    draw_glyph(surface, 634, value >= 1000 ? hex_glyphs[value / 1000] : 0);
    draw_glyph(surface, 642, value >= 100 ? hex_glyphs[value / 100 % 10] : 0);
    draw_glyph(surface, 650, hex_glyphs[value / 10 % 10]);
    draw_glyph(surface, 658, 0x0002); // Decimal point
    draw_glyph(surface, 666, hex_glyphs[value % 10]);
#ifdef S926_FPS_PROFILE
    draw_profile_ms(surface, 44, hex_glyphs[12], copy_ms); // C: framebuffer copy
    draw_profile_ms(surface, 86, 0x7be4, present_ms);     // P: display commit
    draw_profile_ms(surface, 128, hex_glyphs[0], other_ms); // O: other
#ifdef S926_COMMIT_TIMING
    draw_profile_ms(surface, 170, 0x4927, last_lock_cycles / 300000); // L
    draw_profile_ms(surface, 212, 0x79cf, last_submit_cycles / 300000); // S
#endif
#endif
}
#endif

#ifdef S926_USB_KEYBOARD_OSD
static void draw_hex(volatile uint32_t *surface, unsigned x, uint32_t value,
                     unsigned digits)
{
    for (unsigned i = 0; i < digits; ++i) {
        unsigned shift = 4 * (digits - i - 1);
        draw_glyph(surface, x + i * 8, hex_glyphs[(value >> shift) & 15]);
    }
}

static void draw_keyboard_status(volatile uint32_t *surface)
{
    static uint8_t last_usage;
    if (capture->report[2])
        last_usage = capture->report[2];
    draw_hex(surface, 44, capture->sequence, 8);
    draw_hex(surface, 120, capture->status, 2);
    draw_hex(surface, 148, capture->length, 2);
    draw_hex(surface, 176, last_usage, 2);
    draw_hex(surface, 204, keyboard_actions, 3);
}
#endif

void DG_Init(void)
{
#ifdef S926_USB_KEYBOARD_CAPTURE
    held_actions = keyboard_actions = 0;
#else
    active_key = 0;
#endif
    start_ms = services->ticks_ms();
#ifdef S926_FPS_OSD
    fps_window_start = start_ms;
    fps_frames = fps_tenths = 0;
#ifdef S926_FPS_PROFILE
    copy_sum = present_sum = 0;
    copy_ms = present_ms = other_ms = 0;
#endif
#endif
}

void DG_DrawFrame(void)
{
    volatile uint32_t *surface = services->surface();
    if (!surface)
        return;

#ifdef S926_FPS_PROFILE
    uint32_t copy_start = services->ticks_ms();
#endif
    const int scale = S926_VIDEO_SCALE;
    const int left = (S926_DISPLAY_WIDTH - scale * DOOMGENERIC_RESX) / 2;
    const int top = (S926_DISPLAY_HEIGHT - scale * DOOMGENERIC_RESY) / 2;
    for (int y = 0; y < DOOMGENERIC_RESY; ++y) {
        volatile uint32_t *row = surface + (top + scale * y) * S926_DISPLAY_WIDTH + left;
        for (int x = 0; x < DOOMGENERIC_RESX; ++x) {
            uint32_t pixel = UINT32_C(0xff000000) | DG_ScreenBuffer[y * DOOMGENERIC_RESX + x];
            row[scale * x] = pixel;
#ifndef S926_UNSCALED_VIDEO
            row[2 * x + 1] = pixel;
            row[S926_DISPLAY_WIDTH + 2 * x] = pixel;
            row[S926_DISPLAY_WIDTH + 2 * x + 1] = pixel;
#endif
        }
    }
#ifdef S926_FPS_PROFILE
    uint32_t copy_time = services->ticks_ms() - copy_start;
#endif
#ifdef S926_USB_KEYBOARD_OSD
    draw_keyboard_status(surface);
#endif
#ifdef S926_FPS_OSD
    draw_fps(surface);
#endif
#ifdef S926_FPS_PROFILE
    uint32_t present_start = services->ticks_ms();
#ifdef S926_COMMIT_TIMING
    commit_cycles[0] = commit_cycles[1] = 0;
#endif
#endif
#ifdef S926_DIRECT_SCANOUT
    __asm__ volatile("sync" ::: "memory");
#else
    services->present();
#endif
#ifdef S926_FPS_PROFILE
    present_sum += services->ticks_ms() - present_start;
#ifdef S926_COMMIT_TIMING
    last_lock_cycles = commit_cycles[0];
    last_submit_cycles = commit_cycles[1];
#endif
    copy_sum += copy_time;
#endif
}

void DG_SleepMs(uint32_t ms)
{
    services->sleep_ms(ms);
}

uint32_t DG_GetTicksMs(void)
{
    return services->ticks_ms() - start_ms;
}

static unsigned char remote_key(uint32_t word)
{
    switch (word & 0xffffff) {
        case 0x408877: return KEY_LEFTARROW;
        case 0x4008f7: return KEY_RIGHTARROW;
        case 0x40d02f: return KEY_UPARROW;
        case 0x40708f: return KEY_DOWNARROW;
        default: return 0;
    }
}

#ifdef S926_USB_KEYBOARD_CAPTURE
static const struct {
    uint8_t usage, key;
} keymap[] = {
    {0x50, KEY_LEFTARROW}, {0x4f, KEY_RIGHTARROW},
    {0x52, KEY_UPARROW}, {0x51, KEY_DOWNARROW},
    {0x28, KEY_ENTER}, {0x29, KEY_ESCAPE},
    {0x2c, KEY_USE}, {0xe0, KEY_FIRE},
    {0xe1, KEY_RSHIFT}, {0xe2, KEY_LALT},
};

static unsigned read_keyboard_actions(void)
{
    uint32_t sequence = capture->sequence;
    if (sequence & 1)
        return keyboard_actions;
    __asm__ volatile("sync" ::: "memory");
    uint32_t status = capture->status, length = capture->length;
    uint8_t report[8];
    for (unsigned i = 0; i < sizeof(report); ++i)
        report[i] = capture->report[i];
    __asm__ volatile("sync" ::: "memory");
    if (sequence != capture->sequence || status || length != sizeof(report))
        return keyboard_actions;
    for (unsigned i = 2; i < sizeof(report); ++i)
        if (report[i] >= 1 && report[i] <= 3)
            return keyboard_actions;

    unsigned actions = 0;
    for (unsigned i = 0; i < sizeof(keymap) / sizeof(keymap[0]); ++i) {
        unsigned usage = keymap[i].usage;
        if (usage >= 0xe0) {
            if (report[0] & (1u << (usage - 0xe0)))
                actions |= 1u << i;
        } else {
            for (unsigned j = 2; j < sizeof(report); ++j)
                if (report[j] == usage)
                    actions |= 1u << i;
        }
    }
    return actions;
}
#endif

int DG_GetKey(int *pressed, unsigned char *key)
{
    unsigned char next = remote_key(services->ir_word());
#ifdef S926_USB_KEYBOARD_CAPTURE
    keyboard_actions = read_keyboard_actions();
    unsigned wanted = keyboard_actions;
    for (unsigned i = 0; i < sizeof(keymap) / sizeof(keymap[0]); ++i)
        if (next == keymap[i].key)
            wanted |= 1u << i;

    unsigned releases = held_actions & ~wanted;
    unsigned presses = wanted & ~held_actions;
    unsigned changes = releases ? releases : presses;
    for (unsigned i = 0; i < sizeof(keymap) / sizeof(keymap[0]); ++i) {
        unsigned bit = 1u << i;
        if (changes & bit) {
            held_actions ^= bit;
            *pressed = !releases;
            *key = keymap[i].key;
            return 1;
        }
    }
    return 0;
#else
    if (next == active_key)
        return 0;
    if (active_key) {
        *pressed = 0;
        *key = active_key;
        active_key = 0;
    } else {
        *pressed = 1;
        *key = next;
        active_key = next;
    }
    return 1;
#endif
}

void DG_SetWindowTitle(const char *title)
{
    (void)title;
}
