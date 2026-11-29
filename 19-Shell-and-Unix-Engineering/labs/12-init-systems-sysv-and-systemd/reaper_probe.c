/* reaper_probe.c - how an orphan is adopted: by init, or by a subreaper such as a container init.
 *
 * Usage: reaper_probe supported | plain | subreaper
 *   supported   print 1 when this platform has prctl(PR_SET_CHILD_SUBREAPER), else 0
 *   plain       fork a child that forks a grandchild and exits at once; print whether the
 *               grandchild was reparented to this process (it is not: init adopts it)
 *   subreaper   the same after becoming a subreaper; the grandchild is reparented to this
 *               process and its exit status is collected with waitpid(-1)
 * Where a subreaper does not exist the last two modes print "unsupported".
 */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#if defined(__linux__)
#include <sys/prctl.h>
#ifdef PR_SET_CHILD_SUBREAPER
#define HAVE_SUBREAPER 1
#endif
#endif

#ifndef HAVE_SUBREAPER
#define HAVE_SUBREAPER 0
#endif

#if HAVE_SUBREAPER
/* grandchild: wait (at most 5 s) until the middle process is gone, report the new parent. */
static void grandchild(pid_t middle, int report_fd)
{
    struct timespec nap = {0, 50 * 1000 * 1000};
    char buf[64];
    int n;
    pid_t parent;
    int i;

    for (i = 0; i < 100 && getppid() == middle; i++) {
        nanosleep(&nap, NULL);
    }
    parent = getppid();
    n = snprintf(buf, sizeof buf, "%ld\n", (long)parent);
    if (n < 0 || write(report_fd, buf, (size_t)n) < 0) {
        _exit(2);
    }
    _exit(7);
}
#endif

static int run(int subreaper)
{
#if HAVE_SUBREAPER
    int fds[2];
    pid_t me = getpid();
    pid_t middle;
    pid_t reaped;
    int status;
    char buf[64];
    ssize_t got;
    long reported;

    if (pipe(fds) < 0) {
        perror("pipe");
        return 1;
    }
    if (subreaper && prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0) < 0) {
        perror("prctl");
        return 1;
    }
    middle = fork();
    if (middle < 0) {
        perror("fork");
        return 1;
    }
    if (middle == 0) {
        pid_t mid = getpid();
        pid_t gc = fork();
        if (gc < 0) {
            _exit(1);
        }
        if (gc == 0) {
            close(fds[0]);
            grandchild(mid, fds[1]);
        }
        _exit(0);
    }
    close(fds[1]);
    if (waitpid(middle, &status, 0) < 0) {
        perror("waitpid middle");
        return 1;
    }
    got = read(fds[0], buf, sizeof buf - 1);
    if (got <= 0) {
        fprintf(stderr, "no report from the grandchild\n");
        return 1;
    }
    buf[got] = '\0';
    reported = strtol(buf, NULL, 10);
    printf("reparented-to-self=%d", reported == (long)me);
    if (subreaper) {
        reaped = waitpid(-1, &status, 0);
        printf(" reaped=%d status=%d", reaped > 0, reaped > 0 && WIFEXITED(status) ? WEXITSTATUS(status) : -1);
    } else {
        reaped = waitpid(-1, &status, WNOHANG);
        printf(" reaped=%d", reaped > 0);
    }
    printf("\n");
    return 0;
#else
    (void)subreaper;
    printf("unsupported\n");
    return 0;
#endif
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "usage: %s supported|plain|subreaper\n", argv[0]);
        return 2;
    }
    if (strcmp(argv[1], "supported") == 0) {
        printf("%d\n", HAVE_SUBREAPER);
        return 0;
    }
    if (strcmp(argv[1], "plain") == 0) {
        return run(0);
    }
    if (strcmp(argv[1], "subreaper") == 0) {
        return run(1);
    }
    fprintf(stderr, "unknown mode %s\n", argv[1]);
    return 2;
}
