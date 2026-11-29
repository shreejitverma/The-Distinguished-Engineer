/*
 * rt: a tiny container-runtime stand-in for the Dockerfile shell and exec form lab.
 *
 *   rt exec ARGV...   look up ARGV[0] the way runc does (Go exec.LookPath), then execve(2) it
 *                     with no shell in between; on failure print the errno name and exit
 *                     127 (ENOENT) or 126 (anything else), the codes docker run reports.
 *   rt argv ARG...    print the argument count and each argument between angle brackets.
 *   rt idle OUT       write "PID PPID" to OUT (atomically), then wait for a signal;
 *                     SIGTERM writes a marker to OUT.term and exits 0; SIGALRM ends it after 30 s.
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

extern char **environ;

static int term_fd = -1;

static const char *errname(int e) {
  switch (e) {
  case ENOENT:
    return "ENOENT";
  case EACCES:
    return "EACCES";
  case ENOEXEC:
    return "ENOEXEC";
  case ENOTDIR:
    return "ENOTDIR";
  default:
    return "EOTHER";
  }
}

/* Go's exec.LookPath: a name with a slash is used as is, otherwise the first PATH entry holding
 * an executable regular file wins. Returns 0 and fills out, or an errno value. */
static int find_executable(const char *file) {
  struct stat st;
  if (stat(file, &st) != 0) {
    return errno;
  }
  if (!S_ISREG(st.st_mode)) {
    return EACCES;
  }
  if (access(file, X_OK) != 0) {
    return errno;
  }
  return 0;
}

static int lookpath(const char *name, char *out, size_t n) {
  const char *path;
  char *copy;
  char *dir;
  char *save = NULL;
  int err = ENOENT;
  if (strchr(name, '/') != NULL) {
    if (snprintf(out, n, "%s", name) >= (int)n) {
      return ENOENT;
    }
    return find_executable(out);
  }
  path = getenv("PATH");
  if (path == NULL) {
    return ENOENT;
  }
  copy = strdup(path);
  if (copy == NULL) {
    return ENOENT;
  }
  for (dir = strtok_r(copy, ":", &save); dir != NULL; dir = strtok_r(NULL, ":", &save)) {
    if (snprintf(out, n, "%s/%s", dir, name) >= (int)n) {
      continue;
    }
    if (find_executable(out) == 0) {
      free(copy);
      return 0;
    }
  }
  free(copy);
  return err;
}

static int do_exec(char **argv) {
  char path[4096];
  int err = lookpath(argv[0], path, sizeof path);
  if (err == 0) {
    execve(path, argv, environ);
    err = errno;
  }
  printf("exec failed: %s\n", errname(err));
  return err == ENOENT ? 127 : 126;
}

static int do_argv(int argc, char **argv) {
  int i;
  printf("%d args:", argc);
  for (i = 0; i < argc; i++) {
    printf(" <%s>", argv[i]);
  }
  printf("\n");
  return 0;
}

static void on_term(int sig) {
  (void)sig;
  if (write(term_fd, "T\n", 2) < 0) {
    /* nothing useful to do in a handler; the missing marker fails the test */
  }
  _exit(0);
}

static int do_idle(const char *out) {
  char tmp[4096];
  char mark[4096];
  FILE *fp;
  struct sigaction sa;
  if (snprintf(tmp, sizeof tmp, "%s.tmp", out) >= (int)sizeof tmp ||
      snprintf(mark, sizeof mark, "%s.term", out) >= (int)sizeof mark) {
    return 2;
  }
  term_fd = open(mark, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (term_fd < 0) {
    return 2;
  }
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_term;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGTERM, &sa, NULL) != 0) {
    return 2;
  }
  fp = fopen(tmp, "w");
  if (fp == NULL) {
    return 2;
  }
  fprintf(fp, "%ld %ld\n", (long)getpid(), (long)getppid());
  if (fclose(fp) != 0 || rename(tmp, out) != 0) {
    return 2;
  }
  alarm(30);
  for (;;) {
    pause();
  }
}

int main(int argc, char **argv) {
  if (argc >= 3 && strcmp(argv[1], "exec") == 0) {
    return do_exec(argv + 2);
  }
  if (argc >= 2 && strcmp(argv[1], "argv") == 0) {
    return do_argv(argc - 2, argv + 2);
  }
  if (argc == 3 && strcmp(argv[1], "idle") == 0) {
    return do_idle(argv[2]);
  }
  fprintf(stderr, "usage: rt exec ARGV... | rt argv ARG... | rt idle OUT\n");
  return 2;
}
