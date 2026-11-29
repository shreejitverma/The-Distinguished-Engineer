/*
 * swap.c: probe how a symlink is replaced, the operation every symlink-based dotfile manager performs.
 *
 *   swap rename TMP LINK       rename(2) TMP over LINK; prints "renamed" or the errno text.
 *   swap race MODE DIR N       replace DIR/cur N times while a child process reads it in a loop.
 *                              MODE is "rename" (symlink a temp name, rename(2) it over cur) or
 *                              "unlink" (unlink cur, then symlink it again: two system calls).
 *                              Prints "mode=M swaps=N reads=R missing=X other=Y"; "missing" counts
 *                              reads that failed with ENOENT, i.e. saw no link at all.
 *
 * Build: "${CC:-cc}" -std=c99 -Wall -Wextra -Werror -o swap swap.c
 */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static int usage(void) {
  fputs("usage: swap rename TMP LINK | swap race rename|unlink DIR N\n", stderr);
  return 2;
}

/* The child's loop: read the link until the parent closes its end of the done pipe. */
static int reader(const char *cur, int done_fd, int ready_fd, int report_fd) {
  long reads = 0, missing = 0, other = 0;
  int announced = 0;
  char buf[PATH_MAX];
  for (;;) {
    ssize_t n = readlink(cur, buf, sizeof buf);
    reads++;
    if (n < 0) {
      if (errno == ENOENT) {
        missing++;
      } else {
        other++;
      }
    } else if (!announced) {
      announced = 1;
      if (write(ready_fd, "r", 1) < 0) {
        return 1;
      }
    }
    char c;
    if (announced && read(done_fd, &c, 1) >= 0) {
      break; /* 0 means EOF: the parent is finished */
    }
  }
  char line[128];
  int len = snprintf(line, sizeof line, "%ld %ld %ld", reads, missing, other);
  if (len < 0 || write(report_fd, line, (size_t)len) < 0) {
    return 1;
  }
  return 0;
}

static int race(const char *mode, const char *dir, long swaps) {
  int use_rename = strcmp(mode, "rename") == 0;
  if (!use_rename && strcmp(mode, "unlink") != 0) {
    return usage();
  }
  char cur[PATH_MAX], tmp[PATH_MAX];
  if (snprintf(cur, sizeof cur, "%s/cur", dir) >= (int)sizeof cur ||
      snprintf(tmp, sizeof tmp, "%s/cur.new", dir) >= (int)sizeof tmp) {
    fputs("path too long\n", stderr);
    return 2;
  }
  (void)unlink(cur); /* start clean; a missing file is the normal case */
  if (symlink("a", cur) < 0) {
    perror("symlink");
    return 1;
  }
  int done[2], ready[2], report[2];
  if (pipe(done) < 0 || pipe(ready) < 0 || pipe(report) < 0) {
    perror("pipe");
    return 1;
  }
  if (fcntl(done[0], F_SETFL, O_NONBLOCK) < 0) {
    perror("fcntl");
    return 1;
  }
  pid_t pid = fork();
  if (pid < 0) {
    perror("fork");
    return 1;
  }
  if (pid == 0) {
    close(done[1]);
    close(ready[0]);
    close(report[0]);
    _exit(reader(cur, done[0], ready[1], report[1]));
  }
  close(done[0]);
  close(ready[1]);
  close(report[1]);
  char c;
  if (read(ready[0], &c, 1) < 0) { /* wait until the child has read the link once */
    perror("read");
  }
  for (long i = 0; i < swaps; i++) {
    const char *want = (i % 2 == 0) ? "b" : "a";
    if (use_rename) {
      (void)unlink(tmp);
      if (symlink(want, tmp) < 0 || rename(tmp, cur) < 0) {
        perror("swap");
        break;
      }
    } else if (unlink(cur) < 0 || symlink(want, cur) < 0) {
      perror("swap");
      break;
    }
  }
  close(done[1]); /* the child sees EOF and reports */
  char line[128];
  ssize_t got = read(report[0], line, sizeof line - 1);
  int wstatus = 0;
  if (waitpid(pid, &wstatus, 0) < 0 || got <= 0) {
    fputs("reader failed\n", stderr);
    return 1;
  }
  line[got] = '\0';
  long reads = 0, missing = 0, other = 0;
  if (sscanf(line, "%ld %ld %ld", &reads, &missing, &other) != 3) {
    fputs("bad report\n", stderr);
    return 1;
  }
  printf("mode=%s swaps=%ld reads=%ld missing=%ld other=%ld\n", mode, swaps, reads, missing, other);
  return 0;
}

int main(int argc, char **argv) {
  if (argc == 4 && strcmp(argv[1], "rename") == 0) {
    if (rename(argv[2], argv[3]) < 0) {
      printf("rename failed: %s\n", strerror(errno));
      return 1;
    }
    puts("renamed");
    return 0;
  }
  if (argc == 5 && strcmp(argv[1], "race") == 0) {
    char *end = NULL;
    long swaps = strtol(argv[4], &end, 10);
    if (*argv[4] == '\0' || *end != '\0' || swaps < 1) {
      return usage();
    }
    return race(argv[2], argv[3], swaps);
  }
  return usage();
}
