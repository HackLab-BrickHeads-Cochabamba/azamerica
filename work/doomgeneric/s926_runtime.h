#ifndef S926_DOOM_RUNTIME_H
#define S926_DOOM_RUNTIME_H

#include "s926_platform.h"

/* The loader initializes the ELF load segments and supplies owned buffers.
 * Call the entry in a dedicated task with an O32 stack and interrupts enabled.
 */
struct s926_doom_runtime {
    const struct s926_doom_platform *platform;
    const char *iwad_name;
    const void *iwad;
    size_t iwad_length;
    void *heap;
    size_t heap_length;
    void (*log)(const char *bytes, size_t length);
    void (*stop)(int status); /* Terminates the Doom task. Must not return. */
};

/* Bind the heap and low-level services for a freestanding payload. */
int s926_runtime_configure(const struct s926_doom_runtime *services);

int s926_doom_entry(const struct s926_doom_runtime *runtime,
                    int argc, char **argv);

#endif
