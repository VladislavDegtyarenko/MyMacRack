#include <new>
#include <servers/bootstrap.h>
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

    auto link = new (memory) mymacrack::Transport();
    if (semaphore_create(mach_task_self(), &link->producerSignal, SYNC_POLICY_FIFO, 0) != KERN_SUCCESS) {
        munmap(memory, bytes);
        shm_unlink(name);
        return nullptr;
    }

    // The restartable helper looks up its own send right using the session's unique name.
    name_t service{};
    strlcpy(service, name, sizeof(service));
    if (bootstrap_register(bootstrap_port, service, link->producerSignal) != KERN_SUCCESS) {
        transportRelease(memory, name);
        return nullptr;
    }

    return link;
}

void transportRelease(void *memory, const char *name) {
    shm_unlink(name);
    auto link = static_cast<mymacrack::Transport *>(memory);
    semaphore_destroy(mach_task_self(), link->producerSignal);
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
