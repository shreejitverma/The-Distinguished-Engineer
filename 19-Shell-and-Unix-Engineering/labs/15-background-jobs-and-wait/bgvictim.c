/*
 * bgvictim: a real exec'd process the lab starts in the background and inspects.
 *
 *   bgvictim probe OUT    write one line describing the state this process inherited to OUT, exit 0:
 *                         "stdin=devnull|file|stream|other int=ignored|default quit=ignored|default term=ignored|default"
 *   bgvictim hold READY   create READY (so the shell can tell the child has exec'd and is running),
 *                         then wait for a signal, with a 20 s fallback alarm.
 *   bgvictim exit N       exit with status N at once (a real exec'd child, not a shell builtin).
 *   bgvictim pid OUT N    write its PID to OUT, then exit with status N.
 *   bgvictim after S N    sleep S seconds, then exit with status N.
 *   bgvictim touch S F    sleep S seconds, then create the file F.
 *
 * The probe reports the dispositions the shell handed to an exec'd child (SIG_IGN survives exec, a
 * handler does not) and whether file descriptor 0 is the character device /dev/null.
 */
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *disp(int sig) {
  struct sigaction sa;
  if (sigaction(sig, NULL, &sa) != 0) {
    return "error";
  }
  return sa.sa_handler == SIG_IGN ? "ignored" : "default";
}

static const char *stdin_kind(void) {
  struct stat in;
  struct stat null;
  if (fstat(0, &in) != 0 || stat("/dev/null", &null) != 0) {
    return "error";
  }
  if (S_ISCHR(in.st_mode) && in.st_rdev == null.st_rdev) {
    return "devnull";
  }
  if (S_ISREG(in.st_mode)) {
    return "file";
  }
  if (S_ISFIFO(in.st_mode) || S_ISSOCK(in.st_mode)) {
    return "stream";
  }
  return "other";
}

static int create_file(const char *path) {
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) {
    return -1;
  }
  return close(fd);
}

int main(int argc, char **argv) {
  if (argc == 3 && strcmp(argv[1], "probe") == 0) {
    FILE *f = fopen(argv[2], "w");
    if (f == NULL) {
      return 2;
    }
    fprintf(f, "stdin=%s int=%s quit=%s term=%s\n", stdin_kind(), disp(SIGINT), disp(SIGQUIT),
            disp(SIGTERM));
    return fclose(f) == 0 ? 0 : 2;
  }
  if (argc == 3 && strcmp(argv[1], "hold") == 0) {
    if (create_file(argv[2]) != 0) {
      return 2;
    }
    alarm(20);
    for (;;) {
      pause();
    }
  }
  if (argc == 3 && strcmp(argv[1], "exit") == 0) {
    return atoi(argv[2]);
  }
  if (argc == 4 && strcmp(argv[1], "pid") == 0) {
    FILE *f = fopen(argv[2], "w");
    if (f == NULL) {
      return 2;
    }
    fprintf(f, "%ld\n", (long)getpid());
    return fclose(f) == 0 ? atoi(argv[3]) : 2;
  }
  if (argc == 4 && strcmp(argv[1], "after") == 0) {
    sleep((unsigned)atoi(argv[2]));
    return atoi(argv[3]);
  }
  if (argc == 4 && strcmp(argv[1], "touch") == 0) {
    sleep((unsigned)atoi(argv[2]));
    return create_file(argv[3]) == 0 ? 0 : 2;
  }
  fputs("usage: bgvictim probe OUT | hold READY | exit N | pid OUT N | after S N | touch S FILE\n",
        stderr);
  return 2;
}
