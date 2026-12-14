/* Cast one ray for each logical column, keeping the closest wall span
 * at each row so portal openings stay visible.
 */
#define VIEW_ROWS 130
#ifdef WAD_REMOTE_TEST
#define VIEW_COLS 120
#define RAY_FOCAL_LENGTH 80
#define COLUMN_WIDTH 6
#else
#define VIEW_COLS 240
#define RAY_FOCAL_LENGTH 160
#define COLUMN_WIDTH 3
#endif
#define FOCAL_LENGTH 160
#define NO_HIT 65536

#ifdef WAD_WALK_TEST
struct walk_camera {
    int offset_x;
    int offset_y;
    unsigned command;
};
#endif

INLINE int cross(int ax, int ay, int bx, int by)
{
    return ax * by - ay * bx;
}

INLINE unsigned side_sector(const unsigned char *sides, unsigned side_count,
                            unsigned side, unsigned sector_count)
{
    if (side >= side_count)
        return sector_count;
    unsigned sector = u16(sides + 30 * side + 28);
    return sector < sector_count ? sector : sector_count;
}

INLINE int ray_distance(const unsigned char *points, unsigned vertex_bytes,
                        const unsigned char *edge, int px, int py,
                        int rx, int ry, unsigned *near_side)
{
    unsigned a = u16(edge) * 4;
    unsigned b = u16(edge + 2) * 4;
    if (a >= vertex_bytes || b >= vertex_bytes)
        return NO_HIT;
    int ax = (coordinate(points + a) - px) / 4;
    int ay = (coordinate(points + a + 2) - py) / 4;
    int bx = (coordinate(points + b) - px) / 4;
    int by = (coordinate(points + b + 2) - py) / 4;
    int denominator = cross(rx, ry, bx - ax, by - ay);
    int distance = cross(ax, ay, bx, by);
    int along = cross(ax, ay, rx, ry);
    *near_side = distance > 0;
    if (denominator < 0) {
        denominator = -denominator;
        distance = -distance;
        along = -along;
    }
    if (!denominator || distance <= 0 || along < 0 || along > denominator)
        return NO_HIT;

    /* Keep the fixed-point multiplication in signed 32-bit range. */
    while (distance > 0x7fffff) {
        distance >>= 1;
        denominator >>= 1;
    }
    if (!denominator)
        return NO_HIT;
    int depth = (distance * 256) / denominator;
    return depth > 0 && depth < NO_HIT ? depth : NO_HIT;
}

INLINE void wall_span(unsigned *surface, int column, unsigned *depths,
                      int high, int low, int eye, int depth, unsigned color)
{
    int top = VIEW_ROWS / 2 - ((high - eye) * FOCAL_LENGTH) / (depth * 4);
    int bottom = VIEW_ROWS / 2 - ((low - eye) * FOCAL_LENGTH) / (depth * 4);
    if (top < 0)
        top = 0;
    if (bottom > VIEW_ROWS)
        bottom = VIEW_ROWS;
    for (int row = top; row < bottom; ++row) {
        if ((unsigned)depth >= depths[row])
            continue;
        depths[row] = (unsigned)depth;
        unsigned *pixel = surface + row * 2 * PITCH + column * COLUMN_WIDTH;
#ifdef WAD_REMOTE_TEST
        pixel[3] = pixel[4] = pixel[5] = color;
        pixel[PITCH + 3] = pixel[PITCH + 4] = pixel[PITCH + 5] = color;
#endif
        pixel[0] = pixel[1] = pixel[2] = color;
        pixel[PITCH] = pixel[PITCH + 1] = pixel[PITCH + 2] = color;
    }
}

INLINE unsigned wall_color(unsigned color, unsigned light)
{
#ifdef WAD_REMOTE_TEST
    if (light < 160)
        return 0xff000000 | ((color & 0x00fefefe) >> 1);
    return color;
#else
    if (light > 255)
        light = 255;
#ifdef WAD_NETWORK
    unsigned intensity = 4 + (light * 12 + 127) / 255;
    unsigned red_blue = (((color & 0xff00ff) * intensity) >> 4) & 0xff00ff;
    unsigned green = (((color & 0xff00) * intensity) >> 4) & 0xff00;
    return 0xff000000 | red_blue | green;
#else
    /* Keep a small ambient contribution so the geometry remains legible. */
    unsigned intensity = 64 + (light * 191 + 127) / 255;
    unsigned red = (((color >> 16) & 255) * intensity + 127) / 255;
    unsigned green = (((color >> 8) & 255) * intensity + 127) / 255;
    unsigned blue = ((color & 255) * intensity + 127) / 255;
    return 0xff000000 | red << 16 | green << 8 | blue;
#endif
#endif
}

INLINE int first_person(unsigned *surface, const unsigned char *wad,
                         unsigned size, const unsigned char *directory,
                         const unsigned char *points, unsigned vertex_bytes,
                         const unsigned char *edges, unsigned line_bytes,
                         const unsigned char *actors, unsigned thing_bytes, unsigned turn
#ifdef WAD_WALK_TEST
                         , struct walk_camera *camera
#endif
                         )
{
    const unsigned char *side_entry = directory + 48;
    const unsigned char *sector_entry = directory + 128;
    if (u32(side_entry + 8) != 0x45444953 || u32(side_entry + 12) != 0x53464544 ||
        u32(sector_entry + 8) != 0x54434553 || u32(sector_entry + 12) != 0x0053524f ||
        !lump_fits(side_entry, size) || !lump_fits(sector_entry, size))
        return 0;

    unsigned side_bytes = u32(side_entry + 4);
    unsigned sector_bytes = u32(sector_entry + 4);
    if (side_bytes % 30 || sector_bytes % 26 || !sector_bytes)
        return 0;
    unsigned side_count = side_bytes / 30;
    unsigned sector_count = sector_bytes / 26;
    const unsigned char *sides = wad + u32(side_entry);
    const unsigned char *sectors = wad + u32(sector_entry);

    const unsigned char *start = actors;
    const unsigned char *end = actors + thing_bytes;
    while (start < end && u16(start + 6) != 1)
        start += 10;
    if (start == end)
        return 0;

    int px = coordinate(start);
    int py = coordinate(start + 2);
    unsigned direction = (((u16(start + 4) % 360 + 22) / 45) + turn) & 7;
    int axis = direction & 1 ? 181 : 256;
    int fx = direction == 2 || direction == 6 ? 0 : direction <= 1 || direction == 7 ? axis : -axis;
    int fy = direction == 0 || direction == 4 ? 0 : direction < 4 ? axis : -axis;
    int search_x = fx, search_y = fy;
#ifdef WAD_WALK_TEST
    px += camera->offset_x;
    py += camera->offset_y;
    unsigned movement = camera->command >> 3;
    if (movement == 2) {
        search_x = -fx;
        search_y = -fy;
    }
#endif

    int nearest = NO_HIT;
    unsigned home = sector_count;
    for (unsigned j = 0; j < line_bytes; j += 14) {
        const unsigned char *edge = edges + j;
        unsigned near_side;
        int depth = ray_distance(points, vertex_bytes, edge, px, py,
                                 search_x, search_y, &near_side);
        if (depth >= nearest)
            continue;
        unsigned sector = side_sector(sides, side_count, u16(edge + 10 + 2 * near_side), sector_count);
        if (sector != sector_count) {
            nearest = depth;
            home = sector;
        }
    }
    if (home == sector_count)
        return 0;
#ifdef WAD_WALK_TEST
    /* A step is 16 map units. Leave clearance and stop at sector boundaries
       until movement through passable two-sided lines is implemented. */
    if (movement && nearest >= 8) {
        int dx = search_x / 16;
        int dy = search_y / 16;
        px += dx;
        py += dy;
        camera->offset_x += dx;
        camera->offset_y += dy;
    }
#endif
    int eye = coordinate(sectors + home * 26) + 41;

    for (int row = 0; row < VIEW_ROWS * 2; ++row) {
        unsigned color = row < VIEW_ROWS ? 0xff2d2b28 : 0xff211e1a;
        for (int x = 0; x < PITCH; ++x)
            surface[row * PITCH + x] = color;
    }

    for (int col = 0; col < VIEW_COLS; ++col) {
        unsigned depths[VIEW_ROWS];
        for (int row = 0; row < VIEW_ROWS; ++row)
            depths[row] = NO_HIT;
        int lateral = col - VIEW_COLS / 2;
        int rx = fx + fy * lateral / RAY_FOCAL_LENGTH;
        int ry = fy - fx * lateral / RAY_FOCAL_LENGTH;
        for (unsigned j = 0; j < line_bytes; j += 14) {
            const unsigned char *edge = edges + j;
            unsigned near_side;
            int depth = ray_distance(points, vertex_bytes, edge, px, py, rx, ry, &near_side);
            if (depth == NO_HIT)
                continue;
            unsigned near = side_sector(sides, side_count, u16(edge + 10 + 2 * near_side), sector_count);
            unsigned far = side_sector(sides, side_count, u16(edge + 12 - 2 * near_side), sector_count);
            if (near == sector_count)
                continue;
            const unsigned char *room = sectors + near * 26;
            int floor = coordinate(room);
            int ceiling = coordinate(room + 2);
            unsigned light = u16(room + 20);
            int high[2] = {ceiling, floor};
            int low[2] = {floor, floor};
            unsigned color[2] = {0xffb4a18b, 0xff7d634d};
            int spans = 1;
            if (far != sector_count && (u16(edge + 4) & 4)) {
                const unsigned char *other = sectors + far * 26;
                int other_floor = coordinate(other);
                int other_ceiling = coordinate(other + 2);
                low[0] = other_ceiling < floor ? floor : other_ceiling;
                high[1] = other_floor > ceiling ? ceiling : other_floor;
                color[0] = 0xff918578;
                spans = 2;
            }
            for (int span = 0; span < spans; ++span)
                if (high[span] > low[span])
                    wall_span(surface, col, depths, high[span], low[span], eye,
                              depth, wall_color(color[span], light));
        }
    }
    return 1;
}
