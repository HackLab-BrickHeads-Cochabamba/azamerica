#include <limits.h>
#include <string.h>

#include "s926_platform.h"
#include "w_file.h"

static wad_file_t iwad;
static const char *iwad_name;
static const unsigned char *iwad_bytes;
static size_t bytes_read;

int s926_doom_bind_iwad(const char *name, const void *bytes, size_t length)
{
    if (!name || !bytes || length < 12 || memcmp(bytes, "IWAD", 4) != 0)
        return 0;
#if SIZE_MAX > UINT_MAX
    if (length > UINT_MAX)
        return 0;
#endif
    iwad_name = name;
    iwad_bytes = bytes;
    iwad.length = (unsigned int)length;
    bytes_read = 0;
    return 1;
}

size_t s926_doom_iwad_bytes_read(void)
{
    return bytes_read;
}

wad_file_t *W_OpenFile(char *path)
{
    return iwad_name && strcmp(path, iwad_name) == 0 ? &iwad : NULL;
}

void W_CloseFile(wad_file_t *file)
{
    /* The platform, which owns the USB buffer, releases it after engine exit. */
    (void)file;
}

size_t W_Read(wad_file_t *file, unsigned int offset, void *buffer, size_t length)
{
    if (file != &iwad || offset >= iwad.length)
        return 0;
    size_t available = iwad.length - offset;
    if (length > available)
        length = available;
    memcpy(buffer, iwad_bytes + offset, length);
    bytes_read += length;
    return length;
}
