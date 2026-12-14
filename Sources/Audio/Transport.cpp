#include <new>
#include "Bridge.h"
#include "Transport.hpp"
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

/** Only the two local processes map these pages. The child unlinks the name after opening it. */
void *transportCreate(const char *name) {
    int fd = shm_open(name, O_CREAT | O_EXCL | O_RDWR, 0600);
    if (fd < 0) {
        return nullptr;
    }

    size_t bytes = sizeof(tonebar::Transport);
    void *memory = MAP_FAILED;
    if (ftruncate(fd, bytes) == 0) {
        memory = mmap(nullptr, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    }

    close(fd);
    if (memory == MAP_FAILED) {
        shm_unlink(name);
        return nullptr;
    }

    return new (memory) tonebar::Transport();
}

void transportRelease(void *memory, const char *name) {
    shm_unlink(name);
    munmap(memory, sizeof(tonebar::Transport));
}

void transportUpdate(void *memory, uint64_t revision) {
    auto link = static_cast<tonebar::Transport *>(memory);
    link->revision.store(revision);
    link->route.fetch_add(1);
}
