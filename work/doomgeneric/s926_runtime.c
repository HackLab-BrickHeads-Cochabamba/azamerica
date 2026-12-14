#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>

#include "doomgeneric.h"
#include "s926_runtime.h"

/* Newlib's MIPS ELF configuration copies this global into its reentrancy
 * state after low-level calls return. */
#undef errno
extern int errno;

enum { IWAD_FD = 3 };

static const struct s926_doom_runtime *runtime;
static size_t heap_used;
static size_t file_offset;
static int file_open;

static int fail(int error)
{
    errno = error;
    *__errno() = error;
    return -1;
}

int s926_runtime_configure(const struct s926_doom_runtime *services)
{
    if (!services || !services->stop || !services->heap ||
        ((uintptr_t)services->heap & 15) || !services->heap_length)
        return -1;
    runtime = services;
    return 0;
}

int s926_doom_run(const struct s926_doom_runtime *services, int argc, char **argv)
{
    if (!services || !services->platform ||
        !s926_doom_bind_iwad(services->iwad_name, services->iwad, services->iwad_length) ||
        s926_runtime_configure(services))
        return -1;

    s926_doom_bind(services->platform);
    doomgeneric_Create(argc, argv);
    for (;;)
        doomgeneric_Tick();
}

void *sbrk(ptrdiff_t increment)
{
    char *previous = (char *)runtime->heap + heap_used;
    if (increment < 0) {
        size_t released = (size_t)(-(increment + 1)) + 1;
        if (released <= heap_used) {
            heap_used -= released;
            return previous;
        }
    } else if ((size_t)increment <= runtime->heap_length - heap_used) {
        heap_used += (size_t)increment;
        return previous;
    }
    fail(ENOMEM);
    return (void *)-1;
}

int open(const char *path, int flags, ...)
{
    if ((flags & O_ACCMODE) != O_RDONLY)
        return fail(EROFS);
    if (!runtime->iwad_name || strcmp(path, runtime->iwad_name) != 0)
        return fail(ENOENT);
    if (file_open)
        return fail(EMFILE);
    file_open = 1;
    file_offset = 0;
    return IWAD_FD;
}

int close(int fd)
{
    if (fd != IWAD_FD || !file_open)
        return fail(EBADF);
    file_open = 0;
    return 0;
}

ssize_t read(int fd, void *buffer, size_t length)
{
    if (fd != IWAD_FD || !file_open)
        return fail(EBADF);
    size_t available = runtime->iwad_length - file_offset;
    if (length > available)
        length = available;
    memcpy(buffer, (const char *)runtime->iwad + file_offset, length);
    file_offset += length;
    return (ssize_t)length;
}

off_t lseek(int fd, off_t offset, int whence)
{
    if (fd != IWAD_FD || !file_open)
        return fail(EBADF);
    size_t base;
    switch (whence) {
        case SEEK_SET: base = 0; break;
        case SEEK_CUR: base = file_offset; break;
        case SEEK_END: base = runtime->iwad_length; break;
        default: return fail(EINVAL);
    }
    int64_t position = (int64_t)base + offset;
    if (position < 0 || (uint64_t)position > runtime->iwad_length)
        return fail(EINVAL);
    file_offset = (size_t)position;
    return (off_t)position;
}

ssize_t write(int fd, const void *buffer, size_t length)
{
    if (fd != 1 && fd != 2)
        return fail(EBADF);
    if (runtime->log)
        runtime->log(buffer, length);
    return (ssize_t)length;
}

int fstat(int fd, struct stat *state)
{
    memset(state, 0, sizeof(*state));
    if (fd >= 0 && fd <= 2) {
        state->st_mode = S_IFCHR;
        return 0;
    }
    if (fd == IWAD_FD && file_open) {
        state->st_mode = S_IFREG | S_IRUSR;
        state->st_size = runtime->iwad_length;
        return 0;
    }
    return fail(EBADF);
}

int isatty(int fd)
{
    return fd >= 0 && fd <= 2;
}

int unlink(const char *path)
{
    (void)path;
    return fail(EROFS);
}

int link(const char *old_path, const char *new_path)
{
    (void)old_path;
    (void)new_path;
    return fail(EROFS);
}

int mkdir(const char *path, mode_t mode)
{
    (void)path;
    (void)mode;
    return fail(EROFS);
}

int getpid(void)
{
    return 1;
}

int kill(int pid, int signal)
{
    (void)pid;
    (void)signal;
    return fail(ENOSYS);
}

int system(const char *command)
{
    return command ? fail(ENOSYS) : 0;
}

_Noreturn void _exit(int status)
{
    runtime->stop(status);
    for (;;)
        ;
}
