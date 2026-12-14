/* USB ELF32/MIPS loader callback for the S926 v28 payload slot. */
#include <stddef.h>
#include <stdint.h>

#define FW_FN(type, address) ((type)(uintptr_t)(address))
#ifdef FBA_NETWORK_ENTRY
#define MAX_ELF_SIZE (3u * 1024u * 1024u)
#define FBA_HEAP_SIZE (24u * 1024u * 1024u)
#else
#define MAX_ELF_SIZE (2u * 1024u * 1024u)
#define DOOM_HEAP_SIZE (16u * 1024u * 1024u)
#endif

typedef void *(*fopen_fn)(const char *, const char *);
typedef unsigned (*fsize_fn)(const char *);
typedef size_t (*fread_fn)(void *, size_t, size_t, void *);
typedef int (*fclose_fn)(void *);
typedef void *(*malloc_fn)(size_t);
typedef void (*free_fn)(void *);
typedef void (*task_fn)(void *);
typedef void *(*thread_create_fn)(task_fn, void *, unsigned, unsigned,
                                  const char *, unsigned);
typedef uint32_t (*clock_fn)(void);
typedef void (*present_fn)(void);
#ifdef DOOM_MENU_ENTRY
typedef void (*fill_rect_fn)(unsigned, unsigned, unsigned, unsigned, uint32_t);
#endif

struct doom_platform {
    volatile uint32_t *(*surface)(void);
    void (*present)(void);
    uint32_t (*ticks_ms)(void);
    void (*sleep_ms)(uint32_t);
    uint32_t (*ir_word)(void);
};

struct doom_runtime {
    const struct doom_platform *platform;
    const char *iwad_name;
    const void *iwad;
    size_t iwad_length;
    void *heap;
    size_t heap_length;
    void (*log)(const char *, size_t);
    void (*stop)(int);
};

#ifndef FBA_NETWORK_ENTRY
static volatile uint32_t started __attribute__((section(".data")));
#endif
static volatile uint32_t *probe_word __attribute__((section(".data")));
static const void *wad_bytes __attribute__((section(".data")));
static unsigned wad_length __attribute__((section(".data")));
static uint32_t last_count __attribute__((section(".data")));
static uint32_t elapsed_cycles __attribute__((section(".data")));
static uint32_t elapsed_ms __attribute__((section(".data")));
static uint32_t clock_started __attribute__((section(".data")));
#ifndef FBA_NETWORK_ENTRY
static const char elf_name[] = "DOOM.ELF";
static const char task_name[] = "doom-usb";
#endif
static const char wad_name[] = "DOOM.WAD";
static const char file_mode[] = "r";
static const char *doom_argv[] = {"doomgeneric", "-iwad", "DOOM.WAD",
                                  "-warp", "1", "1", "-nosound", "-nomusic",
                                  "-mb", "12", 0};

enum { ET_EXEC = 2, EM_MIPS = 8, PT_LOAD = 1, SHT_REL = 9,
       R_MIPS_32 = 2, R_MIPS_26 = 4, R_MIPS_HI16 = 5,
       R_MIPS_LO16 = 6, R_MIPS_GPREL16 = 7 };

static unsigned u16(const uint8_t *p)
{
    return p[0] | ((unsigned)p[1] << 8);
}

static uint32_t u32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void put32(uint8_t *p, uint32_t value)
{
    p[0] = (uint8_t)value;
    p[1] = (uint8_t)(value >> 8);
    p[2] = (uint8_t)(value >> 16);
    p[3] = (uint8_t)(value >> 24);
}

#ifdef FBA_NETWORK_ENTRY
static uintptr_t network_base __attribute__((section(".data")));
static unsigned network_fd __attribute__((section(".data")));
static uintptr_t network_gp __attribute__((section(".data")));
void fba_send_progress(uintptr_t base, unsigned fd, uintptr_t gp);

__asm__(
    ".set push\n.set noreorder\n"
    ".section .text._start,\"ax\",@progbits\n"
    ".globl _start\n_start:\n"
    "move $4,$7\nmove $5,$16\nmove $6,$17\nj fba_network_start\nmove $7,$gp\n"
    ".section .text.fba_send_progress,\"ax\",@progbits\n"
    ".globl fba_send_progress\nfba_send_progress:\n"
    "addiu $sp,$sp,-32\nsw $16,16($sp)\nsw $17,20($sp)\nsw $gp,24($sp)\nsw $ra,28($sp)\n"
    "move $16,$4\nmove $17,$5\njal 0x80a68090\nmove $gp,$6\n"
    "lw $16,16($sp)\nlw $17,20($sp)\nlw $gp,24($sp)\nlw $ra,28($sp)\n"
    "jr $ra\naddiu $sp,$sp,32\n"
    ".previous\n.set pop\n");

static void network_progress(void)
{
    /* This offset belongs to the verified NETLOADER28_fba firmware image. */
    const volatile uint32_t *sender = (const volatile uint32_t *)0x80a68090u;
    if (network_base == 0x80a67760u &&
        sender[0] == 0x27bdffc0u && sender[3] == 0x26080df0u)
        fba_send_progress(network_base, network_fd, network_gp);
}
#endif

static void report(unsigned stage, unsigned detail)
{
    if (probe_word)
        *probe_word = 0xAA000000u | ((stage & 0xffu) << 16) | (detail & 0xffffu);
#ifdef FBA_NETWORK_ENTRY
    network_progress();
#endif
}

static void zero_bytes(void *pointer, size_t size)
{
    uint8_t *p = pointer;
    while (size--)
        *p++ = 0;
}

static int file_bounds(uint32_t offset, uint32_t length, uint32_t size)
{
    return offset <= size && length <= size - offset;
}

static uint8_t *address_in_image(uint8_t *image, uint32_t base,
                                 uint32_t span, uint32_t address)
{
    if (address < base || address - base >= span)
        return 0;
    return image + (address - base);
}

static int relocate(uint8_t *file, uint32_t file_size, uint8_t *image,
                    uint32_t old_base, uint32_t image_span, uint32_t delta,
                    uint32_t section_offset, uint16_t section_count,
                    uint16_t section_size)
{
    if (section_size < 40 || !file_bounds(section_offset,
                                          (uint32_t)section_count * section_size,
                                          file_size))
        return 0;
    for (unsigned i = 0; i < section_count; ++i) {
        uint8_t *section = file + section_offset + i * section_size;
        if (u32(section + 4) != SHT_REL)
            continue;
        uint32_t rel_off = u32(section + 16);
        uint32_t rel_size = u32(section + 20);
        uint32_t sym_index = u32(section + 24);
        uint32_t sym_offset = 0, sym_size = 0;
        if (!file_bounds(rel_off, rel_size, file_size) || rel_size % 8 ||
            sym_index >= section_count)
            return 0;
        uint8_t *symsec = file + section_offset + sym_index * section_size;
        sym_offset = u32(symsec + 16);
        sym_size = u32(symsec + 20);
        uint32_t sym_entsize = u32(symsec + 36);
        if (!sym_entsize)
            sym_entsize = 16;
        if (sym_entsize < 16 || !file_bounds(sym_offset, sym_size, file_size))
            return 0;

        for (uint32_t r = 0; r < rel_size; r += 8) {
            uint8_t *rel = file + rel_off + r;
            uint32_t place = u32(rel);
            uint32_t info = u32(rel + 4);
            unsigned type = info & 0xff;
            unsigned symbol_index = info >> 8;
            uint8_t *target = address_in_image(image, old_base, image_span, place);
            if (!target)
                return 0;
            if (type == R_MIPS_GPREL16 || type == R_MIPS_LO16)
                continue;
            if (type == R_MIPS_32) {
                if ((uint64_t)symbol_index * sym_entsize + 16 > sym_size)
                    return 0;
                uint8_t *sym = file + sym_offset + symbol_index * sym_entsize;
                uint32_t symbol_value = u32(sym + 4);
                uint32_t value = u32(target);
                if (address_in_image(image, old_base, image_span, value) ||
                    address_in_image(image, old_base, image_span, symbol_value))
                    put32(target, value + delta);
                else
                    return 0;
            } else if (type == R_MIPS_26) {
                uint32_t word = u32(target);
                uint32_t old_target = ((place + 4) & 0xf0000000u) |
                                      ((word & 0x03ffffffu) << 2);
                uint32_t moved = old_target + delta;
                uint32_t new_place = place + delta;
                if ((moved & 0xf0000000u) != ((new_place + 4) & 0xf0000000u))
                    return 0;
                put32(target, (word & 0xfc000000u) |
                              ((moved >> 2) & 0x03ffffffu));
            } else if (type == R_MIPS_HI16) {
                uint32_t word = u32(target);
                put32(target, (word & 0xffff0000u) |
                              (((word & 0xffffu) + (delta >> 16)) & 0xffffu));
            } else {
                return 0;
            }
        }
    }
    return 1;
}

static int load_elf(uint8_t *file, unsigned size, uint8_t **entry_out,
                    uint8_t **allocation_out)
{
    if (size < 52 || file[0] != 0x7f || file[1] != 'E' || file[2] != 'L' ||
        file[3] != 'F' || file[4] != 1 || file[5] != 1 ||
        u16(file + 16) != ET_EXEC || u16(file + 18) != EM_MIPS ||
        u32(file + 20) != 1)
        return 0;
    uint32_t entry = u32(file + 24);
    uint32_t phoff = u32(file + 28);
    uint32_t shoff = u32(file + 32);
    uint16_t phentsize = u16(file + 42), phnum = u16(file + 44);
    uint16_t shentsize = u16(file + 46), shnum = u16(file + 48);
    if (phentsize < 32 || !file_bounds(phoff, (uint32_t)phentsize * phnum, size) ||
        shentsize < 40 || !file_bounds(shoff, (uint32_t)shentsize * shnum, size))
        return 0;

    uint32_t old_base = 0xffffffffu, old_end = 0;
    for (unsigned i = 0; i < phnum; ++i) {
        uint8_t *ph = file + phoff + i * phentsize;
        if (u32(ph) != PT_LOAD)
            continue;
        uint32_t offset = u32(ph + 4), vaddr = u32(ph + 8);
        uint32_t filesz = u32(ph + 16), memsz = u32(ph + 20);
        if (filesz > memsz || !file_bounds(offset, filesz, size) ||
            vaddr + memsz < vaddr)
            return 0;
        if (vaddr < old_base)
            old_base = vaddr;
        if (vaddr + memsz > old_end)
            old_end = vaddr + memsz;
    }
    if (old_base == 0xffffffffu || old_end <= old_base)
        return 0;
    uint32_t span = old_end - old_base;
    uint8_t *allocation = FW_FN(malloc_fn, 0x8051f0a8u)(span + 0x10000u);
    if (!allocation)
        return 0;
    uint32_t base = ((uint32_t)(uintptr_t)allocation + 0xffffu) & 0xffff0000u;
    uint32_t delta = base - old_base;
    if (delta & 0xffffu) {
        FW_FN(free_fn, 0x8051f0e8u)(allocation);
        return 0;
    }
    uint8_t *image = (uint8_t *)(uintptr_t)base;
    zero_bytes(image, span);
    for (unsigned i = 0; i < phnum; ++i) {
        uint8_t *ph = file + phoff + i * phentsize;
        if (u32(ph) != PT_LOAD)
            continue;
        uint32_t offset = u32(ph + 4), vaddr = u32(ph + 8);
        uint32_t filesz = u32(ph + 16);
        uint8_t *destination = address_in_image(image, base, span,
                                                vaddr + delta);
        if (!destination) {
            FW_FN(free_fn, 0x8051f0e8u)(allocation);
            return 0;
        }
        for (uint32_t j = 0; j < filesz; ++j)
            destination[j] = file[offset + j];
    }
    if (!relocate(file, size, image, old_base, span, delta,
                  shoff, shnum, shentsize)) {
        FW_FN(free_fn, 0x8051f0e8u)(allocation);
        return 0;
    }
    uint8_t *entry_address = address_in_image(image, old_base, span, entry);
    if (!entry_address) {
        FW_FN(free_fn, 0x8051f0e8u)(allocation);
        return 0;
    }
    *entry_out = image + (entry - old_base);
    *allocation_out = allocation;

    uint32_t start = base & ~31u;
    uint32_t end = (base + span + 31u) & ~31u;
    for (uint32_t p = start; p < end; p += 32)
        __asm__ volatile("cache 0x1, 0(%0)" : : "r"(p) : "memory");
    for (uint32_t p = start; p < end; p += 32)
        __asm__ volatile("cache 0x0, 0(%0)" : : "r"(p) : "memory");
    __asm__ volatile("sync" : : : "memory");
    return 1;
}

static volatile uint32_t *screen_surface(void)
{
    uint32_t handle = *(volatile uint32_t *)(uintptr_t)0x80a05034u;
    if (!handle)
        return 0;
    uint32_t object = (handle & 0x0fffffffu) | 0x80000000u;
    uint32_t surface = *(volatile uint32_t *)(uintptr_t)(object + 0x5cu);
    if ((surface & 0xe0000003u) != 0xa0000000u)
        return 0;
    return (volatile uint32_t *)(uintptr_t)surface;
}

static void screen_present(void)
{
    /* Publish the CPU's framebuffer writes before the stock OSD commit. */
    __asm__ volatile("sync" ::: "memory");
    FW_FN(present_fn, 0x80520040u)();
}

static uint32_t screen_ticks(void)
{
    uint32_t count;
    __asm__ volatile("mfc0 %0, $9" : "=r"(count));
    if (!clock_started) {
        last_count = count;
        clock_started = 1;
        return elapsed_ms;
    }
    elapsed_cycles += count - last_count;
    last_count = count;
    elapsed_ms += elapsed_cycles / 300000u;
    elapsed_cycles %= 300000u;
    return elapsed_ms;
}

static void screen_sleep(uint32_t ms)
{
    uint32_t start = screen_ticks();
    while ((uint32_t)(screen_ticks() - start) < ms)
        __asm__ volatile("nop");
}

static uint32_t remote_word(void)
{
#ifdef DOOM_MENU_ENTRY
    uint32_t last_event = *(volatile uint32_t *)(uintptr_t)0x80a68a04u;
    uint32_t now;
    __asm__ volatile("mfc0 %0, $9" : "=r"(now));
    if ((uint32_t)(now - last_event) >= 300000u * 220u)
        return 0;
#endif
    return *(volatile uint32_t *)(uintptr_t)0x809f9dacu;
}

static void discard_log(const char *bytes, size_t length)
{
#ifdef FBA_NETWORK_ENTRY
    if (length == 4 && (uint8_t)bytes[3] == 0xac && probe_word) {
        *probe_word = u32((const uint8_t *)bytes);
        network_progress();
    }
#endif
    (void)bytes;
    (void)length;
}

static void set_game_active(unsigned active)
{
#ifdef DOOM_MENU_ENTRY
    *(volatile uint32_t *)(uintptr_t)0x80a68a08u = active;
#else
    (void)active;
#endif
}

static void stop_task(int status)
{
    (void)status;
    set_game_active(0);
    for (;;)
        __asm__ volatile("nop");
}

static const struct doom_platform platform __attribute__((section(".rodata"))) = {
    screen_surface, screen_present, screen_ticks, screen_sleep, remote_word
};

static struct doom_runtime runtime __attribute__((section(".data")));

static void run_app(const char *app_name, unsigned heap_size)
{
    report(1, 0);
    unsigned size = FW_FN(fsize_fn, 0x8066b438u)(app_name);
    if (size < 52 || size > MAX_ELF_SIZE) {
        report(2, size);
        return;
    }
    void *file = FW_FN(fopen_fn, 0x8066adf0u)(app_name, file_mode);
    if (!file) {
        report(3, size);
        return;
    }
    uint8_t *bytes = FW_FN(malloc_fn, 0x8051f0a8u)(size);
    if (!bytes) {
        FW_FN(fclose_fn, 0x8066af18u)(file);
        report(4, size);
        return;
    }
    unsigned done = 0;
    while (done < size) {
        unsigned count = size - done;
        if (count > 1024)
            count = 1024;
        size_t got = FW_FN(fread_fn, 0x8066b2a8u)(bytes + done, 1, count, file);
        if (!got || got > count)
            break;
        done += (unsigned)got;
    }
    FW_FN(fclose_fn, 0x8066af18u)(file);
    if (done != size) {
        report(5, done);
        FW_FN(free_fn, 0x8051f0e8u)(bytes);
        return;
    }

#ifdef FBA_NETWORK_ENTRY
    report(14, 0);
#endif
    uint8_t *entry = 0, *image_allocation = 0;
    if (!load_elf(bytes, size, &entry, &image_allocation)) {
        report(6, 0);
        FW_FN(free_fn, 0x8051f0e8u)(bytes);
        return;
    }
    FW_FN(free_fn, 0x8051f0e8u)(bytes);
    void *heap = heap_size ? FW_FN(malloc_fn, 0x8051f0a8u)(heap_size) : 0;
    if (heap_size && !heap) {
        report(7, 0);
        FW_FN(free_fn, 0x8051f0e8u)(image_allocation);
        return;
    }

    runtime.platform = &platform;
    runtime.iwad_name = wad_name;
    runtime.iwad = wad_bytes;
    runtime.iwad_length = wad_length;
    runtime.heap = heap;
    runtime.heap_length = heap_size;
    runtime.log = discard_log;
    runtime.stop = stop_task;
    report(10, (uint32_t)(uintptr_t)entry);
    set_game_active(1);
#ifdef DOOM_MENU_ENTRY
    /* Clear banners already drawn by the receiver before Doom takes over. */
    FW_FN(fill_rect_fn, 0x8062fb80u)(0, 0, 720, 576, 0);
    screen_present();
#endif
    ((int (*)(const struct doom_runtime *, int, char **))(uintptr_t)entry)(
        &runtime, 10, (char **)doom_argv);
    set_game_active(0);
#ifdef FBA_NETWORK_ENTRY
    if (probe_word && (*probe_word >> 24) != 0xac)
        report(11, 0);
#else
    report(11, 0);
#endif
    if (heap)
        FW_FN(free_fn, 0x8051f0e8u)(heap);
    FW_FN(free_fn, 0x8051f0e8u)(image_allocation);
}

#ifdef DOOM_MENU_ENTRY
static void usb_doom_task(void *selection)
{
    if ((uintptr_t)selection == 2) {
        run_app("WIKI.ELF", 0);
        started = 0;
        return;
    }
    unsigned size = FW_FN(fsize_fn, 0x8066b438u)(wad_name);
    if (size >= 12 && size <= 32u * 1024u * 1024u) {
        void *file = FW_FN(fopen_fn, 0x8066adf0u)(wad_name, file_mode);
        if (file) {
            uint8_t *data = FW_FN(malloc_fn, 0x8051f0a8u)(size);
            unsigned done = 0;
            while (data && done < size) {
                unsigned count = size - done;
                if (count > 1024)
                    count = 1024;
                size_t got = FW_FN(fread_fn, 0x8066b2a8u)(
                    data + done, 1, count, file);
                if (!got || got > count)
                    break;
                done += (unsigned)got;
            }
            FW_FN(fclose_fn, 0x8066af18u)(file);
            if (done == size) {
                wad_bytes = data;
                wad_length = size;
                run_app(elf_name, DOOM_HEAP_SIZE);
                wad_bytes = 0;
                wad_length = 0;
            }
            if (data)
                FW_FN(free_fn, 0x8051f0e8u)(data);
        }
    }
    started = 0;
}

void _start(unsigned selection)
{
    if (started)
        return;
    started = 1;
    if (!FW_FN(thread_create_fn, 0x8046ba38u)(
            usb_doom_task, (void *)(uintptr_t)selection, 0x10000, 0x1c, task_name, 1))
        started = 0;
}
#elif defined(FBA_NETWORK_ENTRY)
void fba_network_start(volatile uint32_t *probe, uintptr_t base, unsigned fd, uintptr_t gp)
{
    probe_word = probe;
    network_base = base;
    network_fd = fd;
    network_gp = gp;
    run_app("MSLUGX.ELF", FBA_HEAP_SIZE);
}
#else
static void usb_doom_task(void *unused)
{
    (void)unused;
    run_app(elf_name, DOOM_HEAP_SIZE);
}

void _start(unsigned frame, const void *wad, unsigned size,
            volatile uint32_t *probe)
{
    (void)frame;
    probe_word = probe;
    if (started)
        return;
    if (!wad || size < 12) {
        report(8, size);
        return;
    }
    wad_bytes = wad;
    wad_length = size;
    started = 1;
    void *thread = FW_FN(thread_create_fn, 0x8046ba38u)(
        usb_doom_task, 0, 0x10000, 0x1c, task_name, 1);
    if (!thread)
        report(9, 0);
    else
        report(12, 0);
}
#endif
