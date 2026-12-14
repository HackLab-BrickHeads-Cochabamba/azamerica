/* Small v28 callback that reads and validates DOOM.ELF from USB in a task.
 * This is the first USB executable-loader stage; it does not execute the ELF.
 */
#include <stddef.h>
#include <stdint.h>

#define FW_FN(type, address) ((type)(uintptr_t)(address))

typedef void *(*fopen_fn)(const char *, const char *);
typedef unsigned (*fsize_fn)(const char *);
typedef size_t (*fread_fn)(void *, size_t, size_t, void *);
typedef int (*fclose_fn)(void *);
typedef void *(*malloc_fn)(size_t);
typedef void (*free_fn)(void *);
typedef void (*task_fn)(void *);
typedef void *(*thread_create_fn)(task_fn, void *, unsigned, unsigned,
                                  const char *, unsigned);

static volatile uint32_t started __attribute__((section(".data")));
static volatile uint32_t *probe_word __attribute__((section(".data")));
static const char image_name[] = "DOOM.ELF";
static const char open_mode[] = "r";
static const char task_name[] = "doom-usb-probe";

static unsigned read_u16(const uint8_t *p)
{
    return p[0] | ((unsigned)p[1] << 8);
}

static uint32_t read_u32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void report(unsigned stage, unsigned detail)
{
    volatile uint32_t *p = probe_word;
    if (p)
        *p = 0xA9000000u | ((stage & 0xffu) << 16) | (detail & 0xffffu);
}

static void usb_task(void *unused)
{
    (void)unused;
    report(1, 0);
    unsigned size = FW_FN(fsize_fn, 0x8066b438u)(image_name);
    if (size < 52 || size > 2u * 1024u * 1024u) {
        report(2, size);
        return;
    }

    void *file = FW_FN(fopen_fn, 0x8066adf0u)(image_name, open_mode);
    if (!file) {
        report(3, size);
        return;
    }
    uint8_t *image = FW_FN(malloc_fn, 0x8051f0a8u)(size);
    if (!image) {
        FW_FN(fclose_fn, 0x8066af18u)(file);
        report(4, size);
        return;
    }

    unsigned done = 0;
    while (done < size) {
        unsigned count = size - done;
        if (count > 1024)
            count = 1024;
        size_t got = FW_FN(fread_fn, 0x8066b2a8u)(image + done, 1, count, file);
        if (!got || got > count)
            break;
        done += (unsigned)got;
    }
    FW_FN(fclose_fn, 0x8066af18u)(file);
    if (done != size) {
        report(5, done);
        FW_FN(free_fn, 0x8051f0e8u)(image);
        return;
    }

    if (image[0] != 0x7f || image[1] != 'E' || image[2] != 'L' ||
        image[3] != 'F' || image[4] != 1 || image[5] != 1 ||
        read_u16(image + 16) != 2 || read_u16(image + 18) != 8 ||
        read_u32(image + 20) != 1) {
        report(6, read_u32(image));
        FW_FN(free_fn, 0x8051f0e8u)(image);
        return;
    }

    /* Stage 7 says the complete ELF was read and its MIPS32 LE header passed. */
    report(7, size);
    FW_FN(free_fn, 0x8051f0e8u)(image);
}

void _start(unsigned frame, const void *wad, unsigned wad_size,
            volatile uint32_t *probe)
{
    (void)frame;
    (void)wad;
    (void)wad_size;
    probe_word = probe;
    if (started)
        return;
    started = 1;
    void *thread = FW_FN(thread_create_fn, 0x8046ba38u)(
        usb_task, 0, 0x4000, 0x1c, task_name, 1);
    if (!thread)
        report(8, 0);
    else
        report(9, 0);
}
