/* sysprobe: small probes of the system call boundary, one mode per argv[1].
 * Build: "${CC:-cc}" -std=gnu99 -Wall -Wextra -Wno-deprecated-declarations -o sysprobe sysprobe.c
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/auxv.h>
#endif

static volatile sig_atomic_t g_fired;

static void on_alarm(int sig)
{
  (void)sig;
  g_fired++;
}

/* Raw kernel call with no libc errno handling: the kernel's own return convention. */
#if defined(__linux__) && defined(__x86_64__)
#define RAW_ABI "x86_64"
static long raw_syscall3(long nr, long a, long b, long c)
{
  long ret;
  __asm__ volatile("syscall" : "=a"(ret) : "a"(nr), "D"(a), "S"(b), "d"(c) : "rcx", "r11", "memory");
  return ret;
}
#elif defined(__linux__) && defined(__aarch64__)
#define RAW_ABI "aarch64"
static long raw_syscall3(long nr, long a, long b, long c)
{
  register long x8 __asm__("x8") = nr;
  register long x0 __asm__("x0") = a;
  register long x1 __asm__("x1") = b;
  register long x2 __asm__("x2") = c;
  __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2) : "memory");
  return x0;
}
#else
#define RAW_ABI "none"
#endif

static int mode_raw_close(void)
{
  int rc = close(-1);
  int saved = errno;
  printf("libc_ret=%d libc_errno=%d ebadf=%d\n", rc, saved, EBADF);
#if defined(__linux__) && (defined(__x86_64__) || defined(__aarch64__))
  printf("raw_abi=%s raw_ret=%ld\n", RAW_ABI, raw_syscall3(SYS_close, -1, 0, 0));
#else
  printf("raw_abi=%s raw_ret=unsupported\n", RAW_ABI);
#endif
  return 0;
}

static int mode_enosys(void)
{
  /* In a child: an unknown number is ENOSYS on Linux but SIGSYS on macOS. */
  int fds[2];
  int status;
  pid_t child;
  char line[64];
  ssize_t n;

  if (pipe(fds) != 0) {
    return 2;
  }
  child = fork();
  if (child < 0) {
    return 2;
  }
  if (child == 0) {
    long rc = syscall(99999);
    int saved = errno;
    int len = snprintf(line, sizeof line, "ret=%ld errno=%d enosys=%d", rc, saved, ENOSYS);
    if (write(fds[1], line, (size_t)len) < 0) {
      _exit(1);
    }
    _exit(0);
  }
  close(fds[1]);
  n = read(fds[0], line, sizeof line - 1);
  line[n > 0 ? n : 0] = 0;
  if (waitpid(child, &status, 0) < 0) {
    return 2;
  }
  if (WIFSIGNALED(status)) {
    printf("outcome=signal sigsys=%s\n", WTERMSIG(status) == SIGSYS ? "yes" : "no");
  } else {
    printf("outcome=returned %s\n", line);
  }
  return 0;
}

static int mode_pid(void)
{
  /* Goes through syscall(): the kernel answer, which strace --inject can replace. */
  printf("pid=%ld\n", (long)syscall(SYS_getpid));
  return 0;
}

static int mode_raw_write(void)
{
  static const char msg[] = "raw-write\n";
  long rc = syscall(SYS_write, 1, msg, sizeof msg - 1);
  fprintf(stderr, "syscall_write_ret=%ld\n", rc);
  return rc == (long)(sizeof msg - 1) ? 0 : 1;
}

static int mode_hello(void)
{
  static const char msg[] = "hello\n";
  if (write(1, msg, sizeof msg - 1) != (ssize_t)(sizeof msg - 1)) {
    return 1;
  }
  return 0;
}

/* read(2) on an empty pipe, interrupted by SIGALRM after 1 s; a peer writes at 2 s. */
static int mode_eintr(int restart)
{
  struct sigaction sa;
  int fds[2];
  char c;
  ssize_t n;
  pid_t child;
  int status;

  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_alarm;
  sigemptyset(&sa.sa_mask);
  sa.sa_flags = restart ? SA_RESTART : 0;
  if (sigaction(SIGALRM, &sa, NULL) != 0 || pipe(fds) != 0) {
    return 2;
  }
  child = fork();
  if (child < 0) {
    return 2;
  }
  if (child == 0) {
    close(fds[0]);
    sleep(2);
    if (write(fds[1], "x", 1) < 0) {
      _exit(1);
    }
    _exit(0);
  }
  close(fds[1]);
  alarm(1);
  n = read(fds[0], &c, 1);
  printf("restart=%d read_ret=%ld errno_is_eintr=%s handler_runs=%d\n", restart, (long)n, (n < 0 && errno == EINTR) ? "yes" : "no", (int)g_fired);
  if (waitpid(child, &status, 0) < 0) {
    return 2;
  }
  return 0;
}

/* Blocking write of 1 MiB into a pipe nobody reads, interrupted after the pipe fills. */
static int mode_write_eintr(void)
{
  struct sigaction sa;
  int fds[2];
  static char buf[1 << 20];
  ssize_t n;

  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_alarm;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGALRM, &sa, NULL) != 0 || pipe(fds) != 0) {
    return 2;
  }
  memset(buf, 'a', sizeof buf);
  alarm(1);
  n = write(fds[1], buf, sizeof buf);
  printf("requested=%zu wrote=%ld partial=%s errno_is_eintr=%s\n", sizeof buf, (long)n, (n > 0 && (size_t)n < sizeof buf) ? "yes" : "no", (n < 0 && errno == EINTR) ? "yes" : "no");
  return 0;
}

/* O_NONBLOCK write of 4 MiB: a short count, then EAGAIN. */
static int mode_short_write(void)
{
  int fds[2];
  static char buf[4 << 20];
  ssize_t first;
  ssize_t second;
  int second_errno;

  if (pipe(fds) != 0 || fcntl(fds[1], F_SETFL, O_NONBLOCK) != 0) {
    return 2;
  }
  memset(buf, 'b', sizeof buf);
  first = write(fds[1], buf, sizeof buf);
  second = write(fds[1], buf, sizeof buf);
  second_errno = errno;
  printf("requested=%zu first_short=%s first_positive=%s second_ret=%ld second_eagain=%s\n", sizeof buf, (first > 0 && (size_t)first < sizeof buf) ? "yes" : "no", first > 0 ? "yes" : "no", (long)second, (second < 0 && second_errno == EAGAIN) ? "yes" : "no");
  return 0;
}

static int mode_vdso(void)
{
#ifdef __linux__
  unsigned long base = getauxval(AT_SYSINFO_EHDR);
  printf("vdso=%s\n", base != 0 ? "present" : "absent");
#else
  printf("vdso=not-linux\n");
#endif
  return 0;
}

/* fork + execv(path) n times, waiting for each; for strace -f. */
static int mode_spawn(int n, const char *path)
{
  int i;
  for (i = 0; i < n; i++) {
    int status;
    pid_t child = fork();
    if (child < 0) {
      return 2;
    }
    if (child == 0) {
      char *const args[] = {(char *)path, NULL};
      execv(path, args);
      _exit(127);
    }
    if (waitpid(child, &status, 0) < 0 || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
      return 3;
    }
  }
  printf("spawned=%d\n", n);
  return 0;
}

static long long nsec(const struct timespec *a, const struct timespec *b)
{
  return (long long)(b->tv_sec - a->tv_sec) * 1000000000LL + (b->tv_nsec - a->tv_nsec);
}

/* Cost per call of a real system call (getppid via syscall()) and of clock_gettime. */
static int mode_bench(long n)
{
  struct timespec t0, t1, t2, tmp;
  long i;
  long sink = 0;

  clock_gettime(CLOCK_MONOTONIC, &t0);
  for (i = 0; i < n; i++) {
    sink += syscall(SYS_getppid);
  }
  clock_gettime(CLOCK_MONOTONIC, &t1);
  for (i = 0; i < n; i++) {
    clock_gettime(CLOCK_MONOTONIC, &tmp);
    sink += tmp.tv_nsec & 1;
  }
  clock_gettime(CLOCK_MONOTONIC, &t2);
  printf("calls=%ld getppid_ns=%lld clock_gettime_ns=%lld sink_nonneg=%s\n", n, nsec(&t0, &t1) / n, nsec(&t1, &t2) / n, sink >= 0 ? "yes" : "no");
  return 0;
}

int main(int argc, char **argv)
{
  const char *mode = argc > 1 ? argv[1] : "";

  if (strcmp(mode, "raw-close") == 0) {
    return mode_raw_close();
  }
  if (strcmp(mode, "enosys") == 0) {
    return mode_enosys();
  }
  if (strcmp(mode, "pid") == 0) {
    return mode_pid();
  }
  if (strcmp(mode, "raw-write") == 0) {
    return mode_raw_write();
  }
  if (strcmp(mode, "hello") == 0) {
    return mode_hello();
  }
  if (strcmp(mode, "eintr") == 0) {
    return mode_eintr(0);
  }
  if (strcmp(mode, "eintr-restart") == 0) {
    return mode_eintr(1);
  }
  if (strcmp(mode, "write-eintr") == 0) {
    return mode_write_eintr();
  }
  if (strcmp(mode, "short-write") == 0) {
    return mode_short_write();
  }
  if (strcmp(mode, "vdso") == 0) {
    return mode_vdso();
  }
  if (strcmp(mode, "spawn") == 0 && argc == 4) {
    return mode_spawn(atoi(argv[2]), argv[3]);
  }
  if (strcmp(mode, "bench") == 0 && argc == 3) {
    return mode_bench(atol(argv[2]));
  }
  fprintf(stderr, "usage: sysprobe raw-close|enosys|pid|raw-write|hello|eintr|eintr-restart|write-eintr|short-write|vdso|spawn N PATH|bench N\n");
  return 64;
}
