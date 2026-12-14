/* Run DoomGeneric against a simulated S926 surface and IR service. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#include "doomgeneric.h"
#include "doomkeys.h"
#include "s926_platform.h"

static uint32_t framebuffer[S926_DISPLAY_WIDTH * S926_DISPLAY_HEIGHT];
static uint32_t current_ir;
static unsigned frames;

static uint32_t host_ticks(void)
{
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (uint32_t)((uint64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000);
}

static void host_sleep(uint32_t ms)
{
    struct timespec delay = {ms / 1000, (ms % 1000) * 1000000L};
    nanosleep(&delay, NULL);
}

static volatile uint32_t *host_surface(void)
{
    return framebuffer;
}

static void host_present(void)
{
    ++frames;
}

static uint32_t host_ir(void)
{
    return current_ir;
}

static int load_iwad(int argc, char **argv)
{
    const char *path = NULL;
    for (int i = 1; i + 1 < argc; ++i)
        if (strcmp(argv[i], "-iwad") == 0)
            path = argv[i + 1];
    if (!path)
        return 0;
    FILE *file = fopen(path, "rb");
    if (!file)
        return 0;
    long length = fseek(file, 0, SEEK_END) == 0 ? ftell(file) : -1;
    unsigned char *bytes = length > 0 ? malloc((size_t)length) : NULL;
    int bound = bytes && fseek(file, 0, SEEK_SET) == 0 &&
                fread(bytes, 1, (size_t)length, file) == (size_t)length &&
                s926_doom_bind_iwad(path, bytes, (size_t)length);
    fclose(file);
    if (!bound)
        free(bytes);
    return bound;
}

int main(int argc, char **argv)
{
    static const struct s926_doom_platform platform = {
        host_surface, host_present, host_ticks, host_sleep, host_ir
    };
    if (!load_iwad(argc, argv)) {
        fprintf(stderr, "Supply a readable IWAD with -iwad PATH\n");
        return 2;
    }
    s926_doom_bind(&platform);
    doomgeneric_Create(argc, argv);

    int pressed;
    unsigned char key;
    current_ir = 0x408877;
    assert(DG_GetKey(&pressed, &key) && pressed && key == KEY_LEFTARROW);
    assert(!DG_GetKey(&pressed, &key));
    current_ir = 0x4008f7;
    assert(DG_GetKey(&pressed, &key) && !pressed && key == KEY_LEFTARROW);
    assert(DG_GetKey(&pressed, &key) && pressed && key == KEY_RIGHTARROW);
    current_ir = 0;
    assert(DG_GetKey(&pressed, &key) && !pressed && key == KEY_RIGHTARROW);

    frames = 0;
    uint32_t started = host_ticks();
    while (frames < 12 && host_ticks() - started < 2000)
        doomgeneric_Tick();

    uint32_t checksum = 2166136261u;
    unsigned colored = 0;
    for (unsigned i = 0; i < S926_DISPLAY_WIDTH * S926_DISPLAY_HEIGHT; ++i) {
        checksum = (checksum ^ framebuffer[i]) * 16777619u;
        if (framebuffer[i] & 0xffffff)
            ++colored;
    }
    size_t wad_bytes = s926_doom_iwad_bytes_read();
    printf("S926 host smoke: frames=%u colored_pixels=%u framebuffer=%08x ram_wad_bytes=%zu\n",
           frames, colored, checksum, wad_bytes);
    return frames >= 12 && colored > 10000 && wad_bytes > 0 ? 0 : 1;
}
