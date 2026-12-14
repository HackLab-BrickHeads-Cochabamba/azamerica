/* Capture one simple boot keyboard's input reports on S926 v2.35.
 * Invoke from the USB driver task with a live, claimed interface.
 * Capture raw reports in the current protocol and stop before detaching.
 */
#include <stdint.h>

static volatile unsigned enumerations, last_port, storage_events;
static volatile unsigned hid_attaches, reports, raw_event;

static volatile unsigned attach_result = 0xff, interface_id = 0xffffff;
static volatile unsigned endpoint_info = 0xffff, open_result = 0xff;
static volatile unsigned enable_result = 0xff, completions;
static volatile unsigned completion_info = 0xffff;

static volatile unsigned seen_interfaces, last_key;
static volatile unsigned key_downs, key_ups, last_transition;
static volatile unsigned matcher_calls, offered_interfaces, accepted_interfaces;
static volatile unsigned enumeration_result = 0xff;

enum { MATCH_TRACE_LIMIT = 8 };
struct match_sample {
    volatile unsigned flags;
    volatile unsigned descriptor;
    volatile unsigned priority;
    volatile unsigned interface_number;
};
static struct match_sample samples[MATCH_TRACE_LIMIT];
static volatile unsigned sample_count;

static void put_hex(char *field, unsigned value, unsigned digits)
{
    static const char hex[] = "0123456789ABCDEF";
    while (digits) {
        field[--digits] = hex[value & 15];
        value >>= 4;
    }
}

void keyboard_draw_status(void)
{
    typedef void (*fill_fn)(unsigned, unsigned, unsigned, unsigned, unsigned);
    typedef void (*text_fn)(unsigned, unsigned, const char *, unsigned, int,
                            unsigned, unsigned);
    static char lines[][36] = {
        "USB R17 E:0000 H:0000 IF:00",
        "A:00 I:000000 EP:0000",
        "O:00 N:00 C:0000 X:0000 R:0000"
    };
    put_hex(lines[0] + 10, enumerations, 4);
    put_hex(lines[0] + 17, hid_attaches, 4);
    put_hex(lines[0] + 25, seen_interfaces, 2);
    put_hex(lines[1] + 2, attach_result, 2);
    put_hex(lines[1] + 7, interface_id, 6);
    put_hex(lines[1] + 17, endpoint_info, 4);
    put_hex(lines[2] + 2, open_result, 2);
    put_hex(lines[2] + 7, enable_result, 2);
    put_hex(lines[2] + 12, completions, 4);
    put_hex(lines[2] + 19, completion_info, 4);
    put_hex(lines[2] + 26, reports, 4);

    ((fill_fn)(uintptr_t)0x8051f770)(6, 100, 680, 390, 0xff000000);
    for (unsigned i = 0; i < 3; ++i)
        ((text_fn)(uintptr_t)0x8064f0a8)(10, 106 + i * 30, lines[i],
                                       0, -1, 1, 1);
    static char match_line[] = "M:0000 OF:00 OK:00 ER:00";
    put_hex(match_line + 2, matcher_calls, 4);
    put_hex(match_line + 10, offered_interfaces, 2);
    put_hex(match_line + 16, accepted_interfaces, 2);
    put_hex(match_line + 22, enumeration_result, 2);
    ((text_fn)(uintptr_t)0x8064f0a8)(10, 230, match_line, 0, -1, 1, 1);

    static char key_line[] = "KEY:00 DN:0000 UP:0000 EV:000";
    put_hex(key_line + 4, last_key, 2);
    put_hex(key_line + 10, key_downs, 4);
    put_hex(key_line + 18, key_ups, 4);
    put_hex(key_line + 26, last_transition, 3);
    ((text_fn)(uintptr_t)0x8064f0a8)(10, 200, key_line, 0, -1, 1, 1);
    unsigned count = sample_count;
    for (unsigned i = 0; i < count && i < MATCH_TRACE_LIMIT; ++i) {
        static char row[] = "0 IF:0 F:00000000 D:000000 P:00";
        put_hex(row, i + 1, 1);
        put_hex(row + 5, samples[i].interface_number, 1);
        put_hex(row + 9, samples[i].flags, 8);
        put_hex(row + 20, samples[i].descriptor, 6);
        put_hex(row + 29, samples[i].priority, 2);
        ((text_fn)(uintptr_t)0x8064f0a8)(10, 258 + i * 28, row, 0, -1, 1, 1);
    }
}

typedef void (*completion_fn)(void *, void *, unsigned);
typedef int (*open_intr_fn)(void *, unsigned, void *, unsigned,
                            completion_fn, void *, unsigned, unsigned, void **);
typedef int (*enable_fn)(void *);
typedef void (*close_fn)(void *);

#define OPEN_INTR ((open_intr_fn)(uintptr_t)0x804460c4)
#define ENABLE_INTR ((enable_fn)(uintptr_t)0x80445e94)
#define CLOSE_INTR ((close_fn)(uintptr_t)0x80446648)

struct keyboard_capture {
    volatile uint32_t sequence;
    volatile uint32_t status;
    volatile uint32_t length;
    volatile uint8_t report[8];
};

struct keyboard_capture s926_keyboard_capture __attribute__((section(".data")));
static uint8_t transfer_buffer[64] __attribute__((aligned(32)));
static struct {
    uint8_t *linear;
    void *alternate;
    void *segments;
    uint32_t reserved;
} transfer_data = { .linear = transfer_buffer };
static void *pipe __attribute__((section(".data")));

static uint8_t previous_report[8];

static void record_key(unsigned usage, unsigned down)
{
    if (down)
        ++key_downs;
    else
        ++key_ups;
    last_transition = (down << 8) | usage;
}

static int has_usage(const uint8_t *report, unsigned limit, uint8_t usage)
{
    for (unsigned i = 2; i < limit; ++i)
        if (report[i] == usage)
            return 1;
    return 0;
}

static void decode_report(const uint8_t *report)
{
    // A rollover or error report describes no valid change in key state.
    for (unsigned i = 2; i < 8; ++i)
        if (report[i] >= 1 && report[i] <= 3)
            return;
    for (unsigned i = 2; i < 8; ++i) {
        uint8_t usage = previous_report[i];
        if (usage && !has_usage(previous_report, i, usage) &&
            !has_usage(report, 8, usage))
            record_key(usage, 0);
    }
    unsigned changed_modifiers = previous_report[0] ^ report[0];
    for (unsigned i = 0; i < 8; ++i)
        if (changed_modifiers & (1u << i))
            record_key(0xe0 + i, (report[0] >> i) & 1);
    for (unsigned i = 2; i < 8; ++i) {
        uint8_t usage = report[i];
        if (usage && !has_usage(report, i, usage) &&
            !has_usage(previous_report, 8, usage))
            record_key(usage, 1);
    }
    for (unsigned i = 0; i < 8; ++i)
        previous_report[i] = report[i];
}

static void keyboard_complete(void *transfer, void *context, unsigned status)
{
    (void)context;
    unsigned length = *(const uint32_t *)((const uint8_t *)transfer + 0x14);

    ++completions;
    completion_info = ((status & 255) << 8) | (length & 255);
    ++s926_keyboard_capture.sequence;
    __asm__ volatile("sync" ::: "memory");
    s926_keyboard_capture.status = status;
    s926_keyboard_capture.length = length;
    for (unsigned i = 0; i < sizeof(s926_keyboard_capture.report); ++i)
        s926_keyboard_capture.report[i] =
            status == 0 && i < length ? transfer_buffer[i] : 0;
    __asm__ volatile("sync" ::: "memory");
    ++s926_keyboard_capture.sequence;
    if (status == 0 && length == 8) {
        ++reports;
        decode_report(transfer_buffer);
        if (transfer_buffer[2])
            last_key = transfer_buffer[2];
    }
}

void s926_keyboard_probe_stop(void)
{
    if (pipe) {
        CLOSE_INTR(pipe);
        pipe = 0;
    }
}

int s926_keyboard_probe_start(void *interface, unsigned endpoint,
                              unsigned interval, unsigned interface_class,
                              unsigned subclass, unsigned protocol)
{
    if (!interface || pipe || interface_class != 3 || subclass != 1 ||
        protocol != 1 || endpoint < 0x81 || endpoint > 0x8f ||
        interval == 0 || interval > 255)
        return -1;

    int result = OPEN_INTR(interface, endpoint, &transfer_data,
                           sizeof(transfer_buffer), keyboard_complete,
                           0, interval, 4, &pipe);
    open_result = result;
    if (result == 0) {
        result = ENABLE_INTR(pipe);
        enable_result = result;
        if (result != 0)
            s926_keyboard_probe_stop();
    }
    return result;
}

typedef int (*device_hook_fn)(void *);
typedef void *(*device_data_fn)(void *);
typedef const uint8_t *(*endpoint_fn)(void *, unsigned);
#define HID_ATTACH ((device_hook_fn)(uintptr_t)0x80452ca8)
#define HID_DETACH ((device_hook_fn)(uintptr_t)0x8045316c)
#define DEVICE_DATA ((device_data_fn)(uintptr_t)0x80443f48)
#define INTERFACE_DESC ((device_data_fn)(uintptr_t)0x80446260)
#define ENDPOINT_DESC ((endpoint_fn)(uintptr_t)0x80446270)
static void *keyboard_device __attribute__((section(".data")));

int keyboard_match(void *device)
{
    // The stock matcher obtains its attach arguments from this accessor.
    const uintptr_t *args =
        ((device_data_fn)(uintptr_t)0x80443e70)(device);
    unsigned bit = 0;
    unsigned index = 8;
    unsigned descriptor = 0;
    unsigned flags = 0;
    ++matcher_calls;
    if (args && args[7]) {
        const uint8_t *desc = INTERFACE_DESC((void *)args[7]);
        if (desc && desc[0] >= 9 && desc[1] == 4 && desc[2] < 8) {
            index = desc[2];
            bit = 1u << index;
            flags = args[12];
            descriptor = ((unsigned)desc[5] << 16) |
                         ((unsigned)desc[6] << 8) | desc[7];
        }
    }
    offered_interfaces |= bit;
    int priority = ((device_hook_fn)(uintptr_t)0x80452c2c)(device);
    if (priority > 0)
        accepted_interfaces |= bit;
    unsigned slot = sample_count;
    if (index < 8 && slot < MATCH_TRACE_LIMIT) {
        samples[slot].flags = flags;
        samples[slot].descriptor = descriptor;
        samples[slot].priority = (unsigned)priority;
        samples[slot].interface_number = index;
        sample_count = slot + 1;
    }
    return priority;
}

int keyboard_attach(void *device)
{
    ++hid_attaches;
    volatile uintptr_t *args =
        ((device_data_fn)(uintptr_t)0x80443e70)(device);
    uintptr_t child_context = args ? args[12] : 0;
    int result = HID_ATTACH(device);
    // Stock attach may leave its stack-local child context in the shared
    // arguments after the last report ID fails to find a child driver.
    if (args)
        args[12] = child_context;
    attach_result = result;
    if (result != 0 || keyboard_device)
        return result;

    const uintptr_t *state = DEVICE_DATA(device);
    if (!state || !state[2])
        return result;
    void *interface = (void *)state[2];
    const uint8_t *desc = INTERFACE_DESC(interface);
    if (desc && desc[0] >= 9) {
        interface_id = ((unsigned)desc[5] << 16) | ((unsigned)desc[6] << 8) | desc[7];
        if (desc[2] < 8)
            seen_interfaces |= 1u << desc[2];
    }
    if (!desc || desc[0] < 9 || desc[2] != 2 ||
        desc[5] != 3 || desc[6] != 1 || desc[7] != 1)
        return result;

    unsigned address = state[4];
    if (address != 0x81)
        return result;
    for (unsigned i = 0; i < desc[4]; ++i) {
        const uint8_t *ep = ENDPOINT_DESC(interface, i);
        if (!ep || ep[0] < 7 || ep[2] != address || (ep[3] & 3) != 3)
            continue;
        unsigned size = ep[4] | (unsigned)ep[5] << 8;
        endpoint_info = (address << 8) | (size & 255);
        if (size != sizeof(transfer_buffer))
            break;

        int status = s926_keyboard_probe_start(interface, address, ep[6],
                                               desc[5], desc[6], desc[7]);
        if (status == 0)
            keyboard_device = device;
        break;
    }
    return result;
}

int keyboard_detach(void *device)
{
    if (device == keyboard_device) {
        static const uint8_t released[8];
        s926_keyboard_probe_stop();
        decode_report(released);
        ++s926_keyboard_capture.sequence;
        __asm__ volatile("sync" ::: "memory");
        s926_keyboard_capture.status = 0;
        s926_keyboard_capture.length = sizeof(released);
        for (unsigned i = 0; i < sizeof(released); ++i)
            s926_keyboard_capture.report[i] = 0;
        __asm__ volatile("sync" ::: "memory");
        ++s926_keyboard_capture.sequence;
        keyboard_device = 0;
    }
    return HID_DETACH(device);
}

int keyboard_hid_init(void)
{
    typedef int (*init_fn)(void);
    return ((init_fn)(uintptr_t)0x804532f0)();
}

int keyboard_trace_usb_init(void)
{
    typedef int (*init_fn)(void);
    int status = ((init_fn)(uintptr_t)0x80443840)();
    return status;
}

int keyboard_trace_driver(int (*driver)(void))
{
    int status = driver();
    return status;
}

int keyboard_trace_enumerate(void *hub, void *bus, unsigned depth,
                             unsigned speed, unsigned port, void *port_state)
{
    typedef int (*enumerate_fn)(void *, void *, unsigned, unsigned,
                                unsigned, void *);
    last_port = port;
    ++enumerations;
    int status = ((enumerate_fn)(uintptr_t)0x80447f04)(
        hub, bus, depth, speed, port, port_state);
    enumeration_result = status;
    return status;
}

void keyboard_trace_notification(unsigned event)
{
    typedef void (*notification_fn)(unsigned);
    if (event == 0x102 || event == 0x101)
        ++storage_events;
    ((notification_fn)(uintptr_t)0x805b9600)(event);
}

int keyboard_trace_queue(unsigned *event, unsigned *arg1, unsigned *arg2,
                         unsigned *arg3, int timeout)
{
    typedef int (*receive_fn)(unsigned *, unsigned *, unsigned *, unsigned *, int);
    int result = ((receive_fn)(uintptr_t)0x8051cbd0)(
        event, arg1, arg2, arg3, timeout);
    if (result == 0 && *event >= 0x100)
        raw_event = *event;
    return result;
}
