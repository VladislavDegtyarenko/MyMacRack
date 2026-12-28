#include "../Sources/Audio/Transport.hpp"
#include "../Sources/Audio/Bridge.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <sys/wait.h>
#include <unistd.h>
#include <string>

int main(int argc, char **argv) {
    std::string name = "/mmrtest" + std::to_string(getpid());
    auto link = static_cast<mymacrack::Transport *>(transportCreate(name.c_str()));
    assert(link);
    int commands[2], responses[2];
    assert(pipe(commands) == 0 && pipe(responses) == 0);
    pid_t pid = fork();
    assert(pid >= 0);
    if (!pid) {
        close(commands[1]);
        close(responses[0]);
        dup2(commands[0], 0);
        dup2(responses[1], 1);
        execl(argv[1], argv[1], name.c_str(), nullptr);
        _exit(1);
    }
    close(commands[0]);
    close(responses[1]);
    FILE *reply = fdopen(responses[0], "r");
    auto receive = [&](const char *expected) {
        char answer[2048];
        do {
            assert(fgets(answer, sizeof(answer), reply));
        } while (strncmp(answer, "MYMACRACK ", sizeof("MYMACRACK ") - 1) || strstr(answer, "\"dirty\":true"));
        puts(answer);
        assert(strstr(answer, expected));
    };
    auto send = [&](std::string json, const char *expected = "\"error\":\"\"") {
        dprintf(commands[1], "%s\n", json.c_str());
        receive(expected);
    };
    alarm(25);
    transportUpdate(link, 1);
    send(R"({"revision":1,"effects":[],"rate":44100})");
    float buffer[1024]{};
    for (unsigned i = 0; i < 12; ++i) {
        buffer[0] = float(i);
        buffer[1] = -float(i);
        link->exchange(buffer, 512, 44100, i);
        usleep(11000);
        if (i >= 2) {
            assert(buffer[0] == float(i - 2) && buffer[1] == -float(i - 2));
        }
    }
    puts("PASS separate process identity");
    transportUpdate(link, 2);
    const std::string CONFIGURATION = R"("revision":2,"rate":44100,"effects":[{"plugin":{"format":"AU","key":"61756d664651347046616246","name":"Pro-Q 4"},"id":"a","wet":1},{"plugin":{"format":"CLAP","path":"/Library/Audio/Plug-Ins/CLAP/FabFilter Pro-C 3.clap","key":"com.FabFilter.Pro-C.3","name":"Pro-C 3"},"id":"b","wet":0.72},{"plugin":{"format":"VST3","path":"/Library/Audio/Plug-Ins/VST3/ValhallaSupermassive.vst3","key":"VlNUc01hc3ZhbGhhbGxhcw==","name":"Supermassive"},"id":"c","wet":0.24}])";
    send("{" + CONFIGURATION + "}");
    if (argc > 2) {
        send(R"({"open":"a","name":"Pro-Q 4"})");
        send(R"({"open":"b","name":"Pro-C 3"})");
        send(R"({"open":"c","name":"ValhallaSupermassive"})");
    }
    double energy = 0;
    const auto ROUTE = link->route.load();
    const auto MISSES = link->misses.load();
    for (unsigned i = 0; i < 125; ++i) {
        if (i == 25 || i == 50 || i == 75 || i == 100) {
            const int MODE = i == 25 ? 1 : i == 75 ? 2 : 0;
            dprintf(commands[1], "{\"globalBypass\":%d,%s}\n", MODE, CONFIGURATION.c_str());
        }

        for (unsigned frame = 0; frame < 512; ++frame) {
            buffer[frame * 2] = 0.1 * sin((i * 512 + frame) * 0.15);
            buffer[frame * 2 + 1] = -buffer[frame * 2];
        }
        link->exchange(buffer, 512, 44100, i);
        for (float sample : buffer) {
            energy += sample * sample;
        }
        usleep(14000);
    }

    for (unsigned i = 0; i < 4; ++i) {
        receive("\"error\":\"\"");
    }

    assert(link->route.load() == ROUTE && link->misses.load() == MISSES);
    puts("PASS global bypass in both modes preserves the route and replies with loaded effects");
    printf("Energy %.3f, missed %llu\n", energy, link->misses.load());
    assert(std::isfinite(energy) && energy > 0);
    transportUpdate(link, 3);
    send(R"({"revision":3,"rate":44100,"effects":[{"id":"x","plugin":{"format":"AU","key":"missing","name":"Missing"}}]})",
         "Cannot load Missing");
    send(R"({"open":"x","name":"Missing"})", "Cannot load Missing");
    transportUpdate(link, 4);
    send(R"({"revision":4,"effects":[],"rate":44100})");
    puts("PASS auto-open preserves load errors until recovery");
    close(commands[1]);
    int status;
    waitpid(pid, &status, 0);
    assert(WIFEXITED(status) && WEXITSTATUS(status) == 0);
    transportRelease(link, name.c_str());
    puts("PASS three formats and clean exit");
}
