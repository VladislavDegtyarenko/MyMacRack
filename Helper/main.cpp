#include <unistd.h>

// Keep the chain host alive only while Tonebar owns the command pipe.
int main() {
    char command;
    while (read(STDIN_FILENO, &command, 1) == 1) {
        if (command == 'q') {
            break;
        }
    }
    return 0;
}
