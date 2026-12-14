/* Static preview of the first classic-format map in a USB-loaded IWAD.
 * Compile as freestanding MIPS32 code. All helpers inline so the text can be
 * placed in the v24 image without any external calls or data relocations.
 */
#define INLINE static inline __attribute__((always_inline))
#define PITCH 720

INLINE unsigned u16(const unsigned char *p)
{
    return p[0] | (unsigned)p[1] << 8;
}

INLINE unsigned u32(const unsigned char *p)
{
    return u16(p) | u16(p + 2) << 16;
}

INLINE int coordinate(const unsigned char *p)
{
    return (short)u16(p);
}

#ifndef WAD_FIRST_PERSON
INLINE int abs_value(int value)
{
    return value < 0 ? -value : value;
}

INLINE void line(unsigned *surface, int x, int y, int end_x, int end_y,
                 unsigned color)
{
    int dx = abs_value(end_x - x);
    int dy = -abs_value(end_y - y);
    int step_x = x < end_x ? 1 : -1;
    int step_y = y < end_y ? 1 : -1;
    int error = dx + dy;

    for (;;) {
        surface[y * PITCH + x] = color;
        if (x == end_x && y == end_y)
            return;
        int twice = 2 * error;
        if (twice >= dy) {
            error += dy;
            x += step_x;
        }
        if (twice <= dx) {
            error += dx;
            y += step_y;
        }
    }
}
#endif

INLINE int lump_fits(const unsigned char *entry, unsigned size)
{
    unsigned offset = u32(entry);
    return offset <= size && u32(entry + 4) <= size - offset;
}

#ifdef WAD_FIRST_PERSON
#include "first_person.h"
#define PAINT_MAP paint_first_person
#define PAINT_RESULT int
#define NO_MAP return 0
#else
#define PAINT_MAP paint_wireframe
#define PAINT_RESULT void
#define NO_MAP return
#endif

#ifdef WAD_WALK_TEST
PAINT_RESULT PAINT_MAP(unsigned *surface, const unsigned char *wad, unsigned size,
                       struct walk_camera *camera)
#elif defined(WAD_TURN_TEST) || defined(WAD_REMOTE_TEST)
PAINT_RESULT PAINT_MAP(unsigned *surface, const unsigned char *wad, unsigned size,
                       unsigned frame)
#else
PAINT_RESULT PAINT_MAP(unsigned *surface, const unsigned char *wad, unsigned size)
#endif
{
    if (size < 12)
        NO_MAP;
#ifndef WAD_REMOTE_TEST
    if (u32(wad) != 0x44415749)
        NO_MAP;
#endif

    unsigned count = u32(wad + 4);
    unsigned offset = u32(wad + 8);
    if (offset > size || count > (size - offset) / 16 || count < 5)
        NO_MAP;

    const unsigned char *directory = wad + offset;
    for (unsigned i = 0; i <= count - 5; ++i, directory += 16) {
        const unsigned char *marker = directory + 8;
#ifdef WAD_NETWORK
        int episode = u32(marker) == 0x314d3145 && u32(marker + 4) == 0;
        int numbered = 0;
#else
        int episode = marker[0] == 'E' && marker[1] >= '1' && marker[1] <= '9'
                      && marker[2] == 'M' && marker[3] >= '1' && marker[3] <= '9'
                      && u32(marker + 4) == 0;
        int numbered = marker[0] == 'M' && marker[1] == 'A' && marker[2] == 'P'
                       && marker[3] >= '0' && marker[3] <= '9'
                       && marker[4] >= '0' && marker[4] <= '9'
                       && (u32(marker + 4) >> 8) == 0;
#endif
        const unsigned char *things = directory + 16;
        const unsigned char *lines = directory + 32;
        const unsigned char *vertices = directory + 64;
        if (!(episode || numbered) ||
            u32(things + 8) != 0x4e494854 || u32(things + 12) != 0x5347 ||
            u32(lines + 8) != 0x454e494c || u32(lines + 12) != 0x53464544 ||
            u32(vertices + 8) != 0x54524556 || u32(vertices + 12) != 0x53455845)
            continue;
        if (!lump_fits(things, size) || !lump_fits(lines, size) ||
            !lump_fits(vertices, size))
            NO_MAP;

        unsigned thing_bytes = u32(things + 4);
        unsigned line_bytes = u32(lines + 4);
        unsigned vertex_bytes = u32(vertices + 4);
        if (thing_bytes % 10 || !line_bytes || line_bytes % 14 ||
            !vertex_bytes || vertex_bytes % 4 || line_bytes / 14 > 65535 ||
            vertex_bytes / 4 > 65536)
            NO_MAP;

        const unsigned char *points = wad + u32(vertices);
        const unsigned char *edges = wad + u32(lines);
        const unsigned char *actors = wad + u32(things);
#ifdef WAD_FIRST_PERSON
        if (count - i >= 9) {
#ifdef WAD_WALK_TEST
            return first_person(surface, wad, size, directory, points, vertex_bytes,
                                edges, line_bytes, actors, thing_bytes,
                                camera->command & 7, camera);
#else
            unsigned turn = 0;
#ifdef WAD_TURN_TEST
            turn = (frame >> 5) & 7;
#elif defined(WAD_REMOTE_TEST)
            turn = frame & 7;
#endif
            return first_person(surface, wad, size, directory, points, vertex_bytes,
                                edges, line_bytes, actors, thing_bytes, turn);
#endif
        }
        return 0;
#else
        int min_x = 32767, min_y = 32767, max_x = -32768, max_y = -32768;
        for (unsigned j = 0; j < vertex_bytes; j += 4) {
            int x = coordinate(points + j);
            int y = coordinate(points + j + 2);
            if (x < min_x) min_x = x;
            if (x > max_x) max_x = x;
            if (y < min_y) min_y = y;
            if (y > max_y) max_y = y;
        }

        /* Fit inside 680x220 and leave room for the v24 status band below. */
        int width = max_x - min_x;
        int height = max_y - min_y;
        int scale = 1 << 16;
        if (width > 680)
            scale = (680 << 16) / width;
        if (height > 220 && (220 << 16) / height < scale)
            scale = (220 << 16) / height;
        int left = (PITCH - ((width * scale) >> 16)) / 2;
        int top = (260 - ((height * scale) >> 16)) / 2;

        for (int y = 0; y < 260; ++y)
            for (int x = 0; x < PITCH; ++x)
                surface[y * PITCH + x] = 0xff101820;

        for (unsigned j = 0; j < line_bytes; j += 14) {
            unsigned a = u16(edges + j) * 4;
            unsigned b = u16(edges + j + 2) * 4;
            if (a >= vertex_bytes || b >= vertex_bytes)
                continue;
            line(surface,
                 left + (((coordinate(points + a) - min_x) * scale) >> 16),
                 top + (((max_y - coordinate(points + a + 2)) * scale) >> 16),
                 left + (((coordinate(points + b) - min_x) * scale) >> 16),
                 top + (((max_y - coordinate(points + b + 2)) * scale) >> 16),
                 0xffd8e1e8);
        }
        for (unsigned j = 0; j < thing_bytes; j += 10) {
            if (u16(actors + j + 6) != 1)
                continue;
            int x = coordinate(actors + j);
            int y = coordinate(actors + j + 2);
            if (x < min_x || x > max_x || y < min_y || y > max_y)
                continue;
            x = left + (((x - min_x) * scale) >> 16);
            y = top + (((max_y - y) * scale) >> 16);
            unsigned direction = ((u16(actors + j + 4) % 360 + 22) / 45) & 7;
            int dx = direction == 2 || direction == 6 ? 0 : direction < 3 || direction == 7 ? 10 : -10;
            int dy = direction == 0 || direction == 4 ? 0 : direction < 4 ? -10 : 10;
            line(surface, x - 2, y, x + 2, y, 0xffffb24a);
            line(surface, x, y - 2, x, y + 2, 0xffffb24a);
            line(surface, x, y, x + dx, y + dy, 0xffffb24a);
            return;
        }
        return;
#endif
    }
#ifdef WAD_FIRST_PERSON
    return 0;
#endif
}
