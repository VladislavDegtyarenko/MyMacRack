#include <new>
#include "Bridge.h"
#include "Transport.hpp"
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

/** Only the two local processes map these pages. The parent unlinks the name on shutdown. */
void *transportCreate(const char *name) {
    int fd = shm_open(name, O_CREAT | O_EXCL | O_RDWR, 0600);
    if (fd < 0) {
        return nullptr;
    }

    size_t bytes = sizeof(mymacrack::Transport);
    void *memory = MAP_FAILED;
    if (ftruncate(fd, bytes) == 0) {
        memory = mmap(nullptr, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    }

    close(fd);
    if (memory == MAP_FAILED) {
        shm_unlink(name);
        return nullptr;
    }

    return new (memory) mymacrack::Transport();
}

void transportRelease(void *memory, const char *name) {
    shm_unlink(name);
    munmap(memory, sizeof(mymacrack::Transport));
}

void transportUpdate(void *memory, uint64_t revision) {
    auto link = static_cast<mymacrack::Transport *>(memory);
    link->approvedOutput.store(0);
    link->revision.store(revision);
    link->route.fetch_add(1);
}

/** Only a confirmed chain can produce audio on its selected output. */
void transportApprove(void *memory, uint64_t revision, uint32_t device) {
    auto link = static_cast<mymacrack::Transport *>(memory);
    if (link->revision.load() == revision) {
        link->approvedOutput.store(device);
    }
}
