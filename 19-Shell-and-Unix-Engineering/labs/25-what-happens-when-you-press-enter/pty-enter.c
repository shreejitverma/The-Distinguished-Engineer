/*
 * pty-enter.c: pseudo-terminal probes for "what happens when you press Enter".
 *
 * Usage:
 *   pty-enter line icrnl|no-icrnl|two-lines|eof
 *       Drive a pty line discipline directly: the probe plays both the terminal
 *       emulator (the master side) and the program that reads (the slave side).
 *   pty-enter run INPUT CMD [ARG...]
 *       Run CMD with a new pty as its controlling terminal, stdin, stdout and
 *       stderr; type INPUT into it one line at a time, waiting for the output to
 *       go quiet between lines; then print the child pid, how it ended, and the
 *       whole terminal transcript on one escaped line.
 *       INPUT understands \r \n \t \\ and \NNN (three octal digits).
 *   pty-enter fgreport
 *       Print this process's pid, process group, and the terminal's foreground
 *       process group (tcgetpgrp on fd 0).
 */
#if defined(__linux__)
#define _GNU_SOURCE
#else
#define _DARWIN_C_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#define QUIET_MS 400
#define QUIET_CAP_MS 3000
#define OVERALL_MS 25000
#define TRANSCRIPT_MAX 65536

static long now_ms(void)
{
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (long)ts.tv_sec * 1000L + ts.tv_nsec / 1000000L;
}

static int wait_readable(int fd, int ms)
{
  fd_set set;
  struct timeval tv;
  FD_ZERO(&set);
  FD_SET(fd, &set);
  tv.tv_sec = ms / 1000;
  tv.tv_usec = (ms % 1000) * 1000;
  return select(fd + 1, &set, NULL, NULL, &tv) > 0;
}

static void print_escaped(const char *buf, size_t n)
{
  size_t i;
  for (i = 0; i < n; i++) {
    unsigned char c = (unsigned char)buf[i];
    if (c == '\r') {
      fputs("\\r", stdout);
    } else if (c == '\n') {
      fputs("\\n", stdout);
    } else if (c == '\\') {
      fputs("\\\\", stdout);
    } else if (c >= 32 && c < 127) {
      fputc(c, stdout);
    } else {
      printf("\\%03o", c);
    }
  }
}

static int open_pty(int *master, int *slave)
{
  const char *name;
  *master = posix_openpt(O_RDWR | O_NOCTTY);
  if (*master < 0 || grantpt(*master) < 0 || unlockpt(*master) < 0) {
    return -1;
  }
  name = ptsname(*master);
  if (name == NULL) {
    return -1;
  }
  *slave = open(name, O_RDWR | O_NOCTTY);
  return *slave < 0 ? -1 : 0;
}

/* Put the slave in the usual interactive state, with ICRNL on or off. */
static int set_sane(int slave, int icrnl)
{
  struct termios t;
  if (tcgetattr(slave, &t) < 0) {
    return -1;
  }
  t.c_iflag &= ~(tcflag_t)(INLCR | IGNCR | ICRNL);
  if (icrnl) {
    t.c_iflag |= ICRNL;
  }
  t.c_oflag |= OPOST | ONLCR;
  t.c_lflag |= ICANON | ECHO | ISIG;
  t.c_cc[VEOF] = 4;
  return tcsetattr(slave, TCSANOW, &t);
}

/* Read whatever the master has within ms of quiet, up to cap bytes. */
static size_t drain_master(int master, char *buf, size_t cap, int ms)
{
  size_t n = 0;
  while (n < cap && wait_readable(master, ms)) {
    ssize_t r = read(master, buf + n, cap - n);
    if (r <= 0) {
      break;
    }
    n += (size_t)r;
  }
  return n;
}

static int write_all(int fd, const char *s, size_t n)
{
  while (n > 0) {
    ssize_t w = write(fd, s, n);
    if (w < 0) {
      return -1;
    }
    s += w;
    n -= (size_t)w;
  }
  return 0;
}

static int mode_line(const char *which)
{
  int master, slave, icrnl;
  char buf[256], echo[256];
  size_t echoed;
  ssize_t n;
  int before, after;

  if (open_pty(&master, &slave) < 0) {
    perror("open_pty");
    return 2;
  }
  icrnl = strcmp(which, "no-icrnl") != 0;
  if (set_sane(slave, icrnl) < 0) {
    perror("set_sane");
    return 2;
  }

  if (strcmp(which, "icrnl") == 0) {
    if (write_all(master, "ls", 2) < 0) {
      return 2;
    }
    before = wait_readable(slave, 400);
    if (write_all(master, "\r", 1) < 0) {
      return 2;
    }
    after = wait_readable(slave, 2000);
    n = after ? read(slave, buf, sizeof buf) : -1;
    echoed = drain_master(master, echo, sizeof echo, 300);
    printf("readable_before_enter=%d readable_after_enter=%d bytes=%d data=", before, after, (int)n);
    if (n > 0) {
      print_escaped(buf, (size_t)n);
    }
    printf(" echo=");
    print_escaped(echo, echoed);
    printf("\n");
    return 0;
  }

  if (strcmp(which, "no-icrnl") == 0) {
    int after_cr, after_nl;
    if (write_all(master, "ls\r", 3) < 0) {
      return 2;
    }
    after_cr = wait_readable(slave, 500);
    if (write_all(master, "\n", 1) < 0) {
      return 2;
    }
    after_nl = wait_readable(slave, 2000);
    n = after_nl ? read(slave, buf, sizeof buf) : -1;
    printf("readable_after_cr=%d readable_after_nl=%d bytes=%d data=", after_cr, after_nl, (int)n);
    if (n > 0) {
      print_escaped(buf, (size_t)n);
    }
    printf("\n");
    return 0;
  }

  if (strcmp(which, "two-lines") == 0) {
    ssize_t n1, n2;
    char buf2[256];
    if (write_all(master, "a\rb\r", 4) < 0) {
      return 2;
    }
    if (!wait_readable(slave, 2000)) {
      printf("no input became readable\n");
      return 1;
    }
    n1 = read(slave, buf, sizeof buf);
    n2 = wait_readable(slave, 2000) ? read(slave, buf2, sizeof buf2) : -1;
    printf("first_bytes=%d first=", (int)n1);
    if (n1 > 0) {
      print_escaped(buf, (size_t)n1);
    }
    printf(" second_bytes=%d second=", (int)n2);
    if (n2 > 0) {
      print_escaped(buf2, (size_t)n2);
    }
    printf("\n");
    return 0;
  }

  if (strcmp(which, "eof") == 0) {
    ssize_t n2;
    char buf2[16];
    if (write_all(master, "x\004", 2) < 0) {
      return 2;
    }
    if (!wait_readable(slave, 2000)) {
      printf("no input became readable\n");
      return 1;
    }
    n = read(slave, buf, sizeof buf);
    if (write_all(master, "\004", 1) < 0) {
      return 2;
    }
    n2 = wait_readable(slave, 2000) ? read(slave, buf2, sizeof buf2) : -1;
    printf("partial_bytes=%d partial=", (int)n);
    if (n > 0) {
      print_escaped(buf, (size_t)n);
    }
    printf(" then_bytes=%d\n", (int)n2);
    return 0;
  }

  fprintf(stderr, "unknown line mode: %s\n", which);
  return 2;
}

/* Decode the escapes in s into out (size cap); returns the decoded length. */
static size_t unescape(const char *s, char *out, size_t cap)
{
  size_t n = 0;
  while (*s != '\0' && n < cap) {
    if (*s != '\\') {
      out[n++] = *s++;
      continue;
    }
    s++;
    if (*s == 'r') {
      out[n++] = '\r';
      s++;
    } else if (*s == 'n') {
      out[n++] = '\n';
      s++;
    } else if (*s == 't') {
      out[n++] = '\t';
      s++;
    } else if (*s == '\\') {
      out[n++] = '\\';
      s++;
    } else if (s[0] >= '0' && s[0] <= '7' && s[1] >= '0' && s[1] <= '7' && s[2] >= '0' && s[2] <= '7') {
      out[n++] = (char)(((s[0] - '0') << 6) | ((s[1] - '0') << 3) | (s[2] - '0'));
      s += 3;
    } else {
      out[n++] = '\\';
    }
  }
  return n;
}

/* Collect master output until it has been quiet for QUIET_MS, or capMs passes. */
static void collect(int master, char *tr, size_t *trn, long deadline)
{
  long start = now_ms();
  while (now_ms() - start < QUIET_CAP_MS && now_ms() < deadline) {
    if (!wait_readable(master, QUIET_MS)) {
      return;
    }
    if (*trn < TRANSCRIPT_MAX) {
      ssize_t r = read(master, tr + *trn, TRANSCRIPT_MAX - *trn);
      if (r <= 0) {
        return;
      }
      *trn += (size_t)r;
    } else {
      char sink[256];
      if (read(master, sink, sizeof sink) <= 0) {
        return;
      }
    }
  }
}

static int mode_run(const char *input, char *const *cmd)
{
  int master, slave, status;
  pid_t pid, got;
  char decoded[4096];
  static char tr[TRANSCRIPT_MAX];
  size_t trn = 0, dn, pos = 0;
  long deadline = now_ms() + OVERALL_MS;
  int i, killed = 0;

  if (open_pty(&master, &slave) < 0) {
    perror("open_pty");
    return 2;
  }
  if (set_sane(slave, 1) < 0) {
    perror("set_sane");
    return 2;
  }
  dn = unescape(input, decoded, sizeof decoded);

  pid = fork();
  if (pid < 0) {
    perror("fork");
    return 2;
  }
  if (pid == 0) {
    close(master);
    if (setsid() < 0 || ioctl(slave, TIOCSCTTY, 0) < 0) {
      perror("setsid/TIOCSCTTY");
      _exit(126);
    }
    if (dup2(slave, 0) < 0 || dup2(slave, 1) < 0 || dup2(slave, 2) < 0) {
      _exit(126);
    }
    if (slave > 2) {
      close(slave);
    }
    execvp(cmd[0], cmd);
    perror("execvp");
    _exit(127);
  }
  close(slave);

  collect(master, tr, &trn, deadline);
  while (pos < dn && now_ms() < deadline) {
    size_t end = pos;
    while (end < dn && decoded[end] != '\r' && decoded[end] != '\n') {
      end++;
    }
    if (end < dn) {
      end++;
    }
    if (write_all(master, decoded + pos, end - pos) < 0) {
      break;
    }
    pos = end;
    collect(master, tr, &trn, deadline);
  }

  /* Closing the master hangs up the session; give the child a second to leave. */
  close(master);
  got = 0;
  for (i = 0; i < 10 && got == 0; i++) {
    got = waitpid(pid, &status, WNOHANG);
    if (got == 0) {
      usleep(100000);
    }
  }
  if (got == 0) {
    kill(-pid, SIGKILL);
    kill(pid, SIGKILL);
    got = waitpid(pid, &status, 0);
    killed = 1;
  }

  printf("child=%d\n", (int)pid);
  if (got < 0) {
    printf("status=unknown\n");
  } else if (killed) {
    printf("status=killed\n");
  } else if (WIFEXITED(status)) {
    printf("status=exit:%d\n", WEXITSTATUS(status));
  } else if (WIFSIGNALED(status)) {
    printf("status=signal:%d\n", WTERMSIG(status));
  } else {
    printf("status=other\n");
  }
  printf("transcript=");
  print_escaped(tr, trn);
  printf("\n");
  return 0;
}

static int mode_fgreport(void)
{
  printf("fg: pid=%d pgrp=%d tpgrp=%d\n", (int)getpid(), (int)getpgrp(), (int)tcgetpgrp(0));
  return 0;
}

int main(int argc, char **argv)
{
  if (argc >= 3 && strcmp(argv[1], "line") == 0) {
    return mode_line(argv[2]);
  }
  if (argc >= 4 && strcmp(argv[1], "run") == 0) {
    return mode_run(argv[2], argv + 3);
  }
  if (argc == 2 && strcmp(argv[1], "fgreport") == 0) {
    return mode_fgreport();
  }
  fprintf(stderr, "usage: pty-enter line MODE | run INPUT CMD [ARG...] | fgreport\n");
  return 2;
}
