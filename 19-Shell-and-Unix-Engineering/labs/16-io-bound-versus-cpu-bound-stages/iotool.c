/*
 * iotool: deterministic pipeline stages and a per-stage resource meter.
 *
 *   iotool burn MS               spin until the process has used MS ms of CPU time
 *   iotool gen BYTES BLOCK       write BYTES zero bytes in BLOCK-byte writes (BYTES 0 = until write fails)
 *   iotool filter CPU_MS DELAY_MS BLOCK
 *                                read BLOCK bytes, burn CPU_MS of CPU, sleep DELAY_MS, write them
 *   iotool timed LABEL CMD...    run CMD, then append one key=value line to the file named by
 *                                $STAGETIME_LOG: wall, user+system CPU, context switches, exit status
 *
 * ASCII only; build with: "${CC:-cc}" -O2 -o iotool iotool.c
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static long long now_us(clockid_t clock)
{
  struct timespec ts;
  if (clock_gettime(clock, &ts) != 0) {
    perror("clock_gettime");
    exit(2);
  }
  return (long long)ts.tv_sec * 1000000LL + ts.tv_nsec / 1000;
}

/* Busy-wait until this process has consumed ms of CPU time (not wall time). */
static void burn_cpu(long ms)
{
  long long end = now_us(CLOCK_PROCESS_CPUTIME_ID) + ms * 1000LL;
  volatile unsigned long sink = 0;
  while (now_us(CLOCK_PROCESS_CPUTIME_ID) < end) {
    sink += 1;
  }
}

static void sleep_ms(long ms)
{
  struct timespec ts;
  ts.tv_sec = ms / 1000;
  ts.tv_nsec = (ms % 1000) * 1000000L;
  while (nanosleep(&ts, &ts) != 0 && errno == EINTR) {
  }
}

/* Read exactly want bytes unless EOF comes first; return the count (0 at EOF), -1 on error. */
static ssize_t read_full(int fd, char *buf, size_t want)
{
  size_t got = 0;
  while (got < want) {
    ssize_t n = read(fd, buf + got, want - got);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      return -1;
    }
    if (n == 0) {
      break;
    }
    got += (size_t)n;
  }
  return (ssize_t)got;
}

static int write_full(int fd, const char *buf, size_t len)
{
  size_t done = 0;
  while (done < len) {
    ssize_t n = write(fd, buf + done, len - done);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      return -1;
    }
    done += (size_t)n;
  }
  return 0;
}

static int cmd_gen(long long bytes, size_t block)
{
  char *buf = calloc(1, block);
  long long sent = 0;
  if (buf == NULL) {
    return 2;
  }
  while (bytes == 0 || sent < bytes) {
    size_t n = block;
    if (bytes != 0 && (long long)n > bytes - sent) {
      n = (size_t)(bytes - sent);
    }
    if (write_full(1, buf, n) != 0) {
      return 1;
    }
    sent += (long long)n;
  }
  return 0;
}

static int cmd_filter(long cpu_ms, long delay_ms, size_t block)
{
  char *buf = malloc(block);
  if (buf == NULL) {
    return 2;
  }
  for (;;) {
    ssize_t n = read_full(0, buf, block);
    if (n < 0) {
      return 2;
    }
    if (n == 0) {
      return 0;
    }
    if (cpu_ms > 0) {
      burn_cpu(cpu_ms);
    }
    if (delay_ms > 0) {
      sleep_ms(delay_ms);
    }
    if (write_full(1, buf, (size_t)n) != 0) {
      return 1;
    }
  }
}

static int cmd_timed(const char *label, char **argv)
{
  const char *log = getenv("STAGETIME_LOG");
  long long start = now_us(CLOCK_MONOTONIC);
  struct rusage ru;
  int st;
  pid_t pid;
  char line[512];
  int fd, len, status = 0, sig = 0;

  if (log == NULL || *log == '\0') {
    fprintf(stderr, "iotool timed: STAGETIME_LOG is not set\n");
    return 2;
  }
  pid = fork();
  if (pid < 0) {
    perror("fork");
    return 2;
  }
  if (pid == 0) {
    execvp(argv[0], argv);
    perror(argv[0]);
    _exit(127);
  }
  while (wait4(pid, &st, 0, &ru) < 0) {
    if (errno != EINTR) {
      perror("wait4");
      return 2;
    }
  }
  if (WIFSIGNALED(st)) {
    sig = WTERMSIG(st);
    status = 128 + sig;
  } else {
    status = WEXITSTATUS(st);
  }
  len = snprintf(line, sizeof line,
                 "label=%s start_us=%lld end_us=%lld cpu_us=%lld user_us=%lld sys_us=%lld nvcsw=%ld nivcsw=%ld status=%d signal=%d\n",
                 label, start, now_us(CLOCK_MONOTONIC),
                 (long long)(ru.ru_utime.tv_sec + ru.ru_stime.tv_sec) * 1000000LL + ru.ru_utime.tv_usec + ru.ru_stime.tv_usec,
                 (long long)ru.ru_utime.tv_sec * 1000000LL + ru.ru_utime.tv_usec,
                 (long long)ru.ru_stime.tv_sec * 1000000LL + ru.ru_stime.tv_usec,
                 ru.ru_nvcsw, ru.ru_nivcsw, status, sig);
  /* One write(2) to an O_APPEND file keeps concurrent stages' lines whole. */
  fd = open(log, O_WRONLY | O_APPEND | O_CREAT, 0600);
  if (fd < 0 || write_full(fd, line, (size_t)len) != 0) {
    perror(log);
    return 2;
  }
  close(fd);
  return status;
}

int main(int argc, char **argv)
{
  if (argc >= 3 && strcmp(argv[1], "burn") == 0) {
    burn_cpu(atol(argv[2]));
    return 0;
  }
  if (argc == 4 && strcmp(argv[1], "gen") == 0) {
    return cmd_gen(atoll(argv[2]), (size_t)atol(argv[3]));
  }
  if (argc == 5 && strcmp(argv[1], "filter") == 0) {
    return cmd_filter(atol(argv[2]), atol(argv[3]), (size_t)atol(argv[4]));
  }
  if (argc >= 4 && strcmp(argv[1], "timed") == 0) {
    return cmd_timed(argv[2], argv + 3);
  }
  fprintf(stderr, "usage: iotool burn MS | gen BYTES BLOCK | filter CPU_MS DELAY_MS BLOCK | timed LABEL CMD...\n");
  return 2;
}
