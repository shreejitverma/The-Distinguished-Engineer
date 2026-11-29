/*
 * bench_harness: the measurement core of a benchmarking tool, in the shape hyperfine uses.
 *
 *   bench_harness run [-i TAG] [-o null|pipe|FILE] -- CMD [ARG...]
 *       fork, exec CMD with stdin from /dev/null, wait4 it, and print one line:
 *       wall_ns=N user_us=N sys_us=N maxrss_bytes=N exit=N sig=N
 *       (exit=-1 when the child died from signal sig), or spawn_errno=N when exec failed.
 *   bench_harness busy MS       spin until this process has used MS ms of CPU time
 *   bench_harness alloc MIB     touch MIB MiB of memory, then exit
 *   bench_harness pid-is PID    exit 0 when getpid() == PID, else 1
 *   bench_harness stdout-kind   exit 10 /dev/null, 11 pipe, 12 regular file, 13 other
 *   bench_harness args ARG...   print each argument on its own line
 *   bench_harness getenv NAME   print the value of NAME, or <unset>
 */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static long long mono_ns(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    perror("clock_gettime");
    exit(2);
  }
  return (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

/* A random length in 0..4095, as hyperfine's randomized_environment_offset uses. */
static int random_offset(void) {
  unsigned char b[2];
  int fd = open("/dev/urandom", O_RDONLY);
  if (fd < 0) {
    return rand() % 4096;
  }
  if (read(fd, b, sizeof b) != (ssize_t)sizeof b) {
    close(fd);
    return rand() % 4096;
  }
  close(fd);
  return ((b[0] << 8) | b[1]) % 4096;
}

static int run_mode(int argc, char **argv) {
  const char *tag = NULL;
  const char *out = "null";
  int i = 2;
  while (i < argc && strcmp(argv[i], "--") != 0) {
    if (strcmp(argv[i], "-i") == 0 && i + 1 < argc) {
      tag = argv[i + 1];
    } else if (strcmp(argv[i], "-o") == 0 && i + 1 < argc) {
      out = argv[i + 1];
    } else {
      fprintf(stderr, "bench_harness run: bad option %s\n", argv[i]);
      return 2;
    }
    i += 2;
  }
  if (i >= argc - 1) {
    fprintf(stderr, "usage: bench_harness run [-i TAG] [-o POLICY] -- CMD [ARG...]\n");
    return 2;
  }
  char **cmd = &argv[i + 1];

  int errp[2];
  int outp[2] = {-1, -1};
  if (pipe(errp) != 0) {
    perror("pipe");
    return 2;
  }
  if (fcntl(errp[1], F_SETFD, FD_CLOEXEC) != 0) {
    perror("fcntl");
    return 2;
  }
  int is_pipe = strcmp(out, "pipe") == 0;
  if (is_pipe && pipe(outp) != 0) {
    perror("pipe");
    return 2;
  }

  fflush(NULL);
  long long t0 = mono_ns();
  pid_t pid = fork();
  if (pid < 0) {
    perror("fork");
    return 2;
  }
  if (pid == 0) {
    int devnull = open("/dev/null", O_RDWR);
    int ofd = devnull;
    if (is_pipe) {
      ofd = outp[1];
    } else if (strcmp(out, "null") != 0) {
      ofd = open(out, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    }
    if (devnull < 0 || ofd < 0 || dup2(devnull, 0) < 0 || dup2(ofd, 1) < 0 || dup2(devnull, 2) < 0) {
      int e = errno;
      if (write(errp[1], &e, sizeof e) < 0) {
        /* nothing more can be done: the parent sees an empty pipe and reports a bad exit */
      }
      _exit(127);
    }
    char buf[4097];
    int n = random_offset();
    memset(buf, 'X', (size_t)n);
    buf[n] = '\0';
    setenv("HYPERFINE_RANDOMIZED_ENVIRONMENT_OFFSET", buf, 1);
    if (tag != NULL) {
      setenv("HYPERFINE_ITERATION", tag, 1);
    }
    execvp(cmd[0], cmd);
    int e = errno;
    if (write(errp[1], &e, sizeof e) < 0) {
      /* the parent then sees exit 127 without an errno */
    }
    _exit(127);
  }
  close(errp[1]);
  if (is_pipe) {
    close(outp[1]);
    char sink[65536];
    while (read(outp[0], sink, sizeof sink) > 0) {
    }
    close(outp[0]);
  }
  int child_errno = 0;
  ssize_t got = read(errp[0], &child_errno, sizeof child_errno);
  close(errp[0]);

  int status = 0;
  struct rusage ru;
  memset(&ru, 0, sizeof ru);
  pid_t w;
  do {
    w = wait4(pid, &status, 0, &ru);
  } while (w < 0 && errno == EINTR);
  long long t1 = mono_ns();
  if (w < 0) {
    perror("wait4");
    return 2;
  }
  if (got == (ssize_t)sizeof child_errno) {
    printf("spawn_errno=%d\n", child_errno);
    return 0;
  }
  long long rss = ru.ru_maxrss;
#ifndef __APPLE__
  rss *= 1024; /* Linux and the BSDs report KiB, Darwin reports bytes */
#endif
  int ex = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
  int sig = WIFSIGNALED(status) ? WTERMSIG(status) : 0;
  printf("wall_ns=%lld user_us=%lld sys_us=%lld maxrss_bytes=%lld exit=%d sig=%d\n", t1 - t0,
         (long long)ru.ru_utime.tv_sec * 1000000LL + ru.ru_utime.tv_usec,
         (long long)ru.ru_stime.tv_sec * 1000000LL + ru.ru_stime.tv_usec, rss, ex, sig);
  return 0;
}

static int busy_mode(const char *ms_arg) {
  long long ms = atoll(ms_arg);
  volatile unsigned long sink = 0;
  struct timespec ts;
  do {
    for (int k = 0; k < 20000; k++) {
      sink += (unsigned long)k * 2654435761UL;
    }
    if (clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts) != 0) {
      perror("clock_gettime");
      return 2;
    }
  } while ((long long)ts.tv_sec * 1000LL + ts.tv_nsec / 1000000LL < ms);
  return 0;
}

static int alloc_mode(const char *mib_arg) {
  size_t bytes = (size_t)atoll(mib_arg) * 1024 * 1024;
  volatile char *p = malloc(bytes);
  if (p == NULL) {
    return 2;
  }
  for (size_t off = 0; off < bytes; off += 4096) {
    p[off] = 1;
  }
  return 0;
}

static int stdout_kind(void) {
  struct stat so, dn;
  if (fstat(1, &so) != 0 || stat("/dev/null", &dn) != 0) {
    return 2;
  }
  if (S_ISCHR(so.st_mode) && so.st_rdev == dn.st_rdev) {
    return 10;
  }
  if (S_ISFIFO(so.st_mode)) {
    return 11;
  }
  if (S_ISREG(so.st_mode)) {
    return 12;
  }
  return 13;
}

int main(int argc, char **argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: bench_harness run|busy|alloc|pid-is|stdout-kind|args|getenv ...\n");
    return 2;
  }
  const char *m = argv[1];
  if (strcmp(m, "run") == 0) {
    return run_mode(argc, argv);
  }
  if (strcmp(m, "busy") == 0 && argc == 3) {
    return busy_mode(argv[2]);
  }
  if (strcmp(m, "alloc") == 0 && argc == 3) {
    return alloc_mode(argv[2]);
  }
  if (strcmp(m, "pid-is") == 0 && argc == 3) {
    return getpid() == (pid_t)atol(argv[2]) ? 0 : 1;
  }
  if (strcmp(m, "stdout-kind") == 0) {
    return stdout_kind();
  }
  if (strcmp(m, "args") == 0) {
    for (int i = 2; i < argc; i++) {
      printf("%s\n", argv[i]);
    }
    return 0;
  }
  if (strcmp(m, "getenv") == 0 && argc == 3) {
    const char *v = getenv(argv[2]);
    printf("%s\n", v != NULL ? v : "<unset>");
    return 0;
  }
  fprintf(stderr, "bench_harness: bad mode or arguments\n");
  return 2;
}
