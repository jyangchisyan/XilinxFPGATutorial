#include <stdio.h>
#include <sys/mount.h>
#include <unistd.h>

int main(void)
{
    if (mount("proc", "/proc", "proc", 0, NULL) < 0)
        perror("mount /proc");
    puts("Nexys A7 Linux: userspace reached");
    fflush(stdout);
    for (;;)
        pause();
}
