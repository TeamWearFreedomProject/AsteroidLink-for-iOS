/* Compile/run the disabled-by-default lifecycle against a nonexistent flag. */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <stdbool.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/wait.h>
static time_t monotonic_sec(void) { return 1; }
#define TERMINAL_FLAG "/proc/self/asteroidlink-nonexistent-terminal-flag"
#include "../Watch/terminal-session.h"
int main(void) {
    uint8_t b[180]={0};
    if(terminal_start()) return 1;
    if(terminal_write(b,1)) return 2;
    if(terminal_read(b,sizeof(b))!=1||b[0]!=2) return 3;
    terminal_stop();
    puts("Terminal disabled-by-default test passed");
    return 0;
}
