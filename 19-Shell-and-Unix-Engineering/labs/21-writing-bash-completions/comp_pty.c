/*
 * comp_pty: type at an interactive shell on a pseudo-terminal, as a terminal emulator would,
 * and print what the shell wrote back.
 *
 *   comp_pty k:KEYS... -- SHELL [ARG...]
 *
 * The shell starts as the leader of a new session whose controlling terminal is the slave side.
 * The probe waits for the prompt "LAB> ", then sends each KEYS chunk and waits until the shell
 * has been silent for one second (at most ten seconds per chunk) before sending the next, so a
 * completion function always finishes before the next key arrives.
 * KEYS understands \t, \r, \n, \e, \\ and \xHH.
 * The transcript goes to stdout: CR is dropped, ESC is written as \e, and every other control
 * byte as \xHH.
 * Exit status: 0 when the prompt appeared and every chunk was sent, 1 when the prompt never
 * appeared, 2 for a usage error, 3 for a system error.
 * Every wait is bounded, and the shell's process groups are killed before the probe returns.
 */
#define _XOPEN_SOURCE 700
#define _DEFAULT_SOURCE
#define _DARWIN_C_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#define OUT_CAP (1 << 20)
#define MAX_CHUNKS 16
#define QUIET_MS 1000L
#define CHUNK_MAX_MS 10000L
#define PROMPT_MAX_MS 10000L

static int master_fd = -1;
static pid_t child = -1;
static char out[OUT_CAP];
static size_t out_len = 0;

static long now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* Read what the shell writes until it has been silent for quiet_ms or max_ms have passed. */
static void pump_until_quiet(long quiet_ms, long max_ms) {
  long deadline = now_ms() + max_ms;
  long last_data = now_ms();
  for (;;) {
    long now = now_ms();
    long wait = quiet_ms - (now - last_data);
    if (wait <= 0 || now >= deadline) {
      return;
    }
    if (wait > deadline - now) {
      wait = deadline - now;
    }
    struct pollfd pfd;
    pfd.fd = master_fd;
    pfd.events = POLLIN;
    pfd.revents = 0;
    int r = poll(&pfd, 1, (int)wait);
    if (r < 0 && errno != EINTR) {
      return;
    }
    if (r <= 0) {
      continue;
    }
    char buf[4096];
    ssize_t n = read(master_fd, buf, sizeof(buf));
    if (n <= 0) {
      return; /* hangup: the shell is gone */
    }
    for (ssize_t i = 0; i < n && out_len < OUT_CAP - 1; i++) {
      out[out_len++] = buf[i] == '\0' ? ' ' : buf[i];
    }
    out[out_len] = '\0';
    last_data = now_ms();
  }
}

static int send_bytes(const char *buf, size_t len) {
  size_t done = 0;
  while (done < len) {
    ssize_t n = write(master_fd, buf + done, len - done);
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

static int hex_value(char c) {
  if (c >= '0' && c <= '9') {
    return c - '0';
  }
  if (c >= 'a' && c <= 'f') {
    return c - 'a' + 10;
  }
  if (c >= 'A' && c <= 'F') {
    return c - 'A' + 10;
  }
  return -1;
}

/* Decode \t, \r, \n, \e, \\ and \xHH in place; returns the decoded length, or -1 on a bad escape. */
static long decode_keys(char *s) {
  size_t r = 0;
  size_t w = 0;
  while (s[r] != '\0') {
    if (s[r] != '\\') {
      s[w++] = s[r++];
      continue;
    }
    char e = s[r + 1];
    if (e == 't') {
      s[w++] = '\t';
      r += 2;
    } else if (e == 'r') {
      s[w++] = '\r';
      r += 2;
    } else if (e == 'n') {
      s[w++] = '\n';
      r += 2;
    } else if (e == 'e') {
      s[w++] = '\033';
      r += 2;
    } else if (e == '\\') {
      s[w++] = '\\';
      r += 2;
    } else if (e == 'x' && hex_value(s[r + 2]) >= 0 && hex_value(s[r + 3]) >= 0) {
      s[w++] = (char)(hex_value(s[r + 2]) * 16 + hex_value(s[r + 3]));
      r += 4;
    } else {
      return -1;
    }
  }
  return (long)w;
}

static void kill_session(void) {
  if (child <= 0) {
    return;
  }
  pid_t fg = tcgetpgrp(master_fd);
  if (fg > 1 && fg != child) {
    kill(-fg, SIGKILL);
  }
  kill(-child, SIGKILL);
  kill(child, SIGKILL);
  waitpid(child, NULL, 0);
  child = -1;
}

/* Start the shell on a fresh pseudo-terminal sized 24x80, as the leader of its own session. */
static int spawn_shell(char **cmd) {
  master_fd = posix_openpt(O_RDWR | O_NOCTTY);
  if (master_fd < 0 || grantpt(master_fd) < 0 || unlockpt(master_fd) < 0) {
    perror("posix_openpt");
    return -1;
  }
  const char *name = ptsname(master_fd);
  if (name == NULL) {
    perror("ptsname");
    return -1;
  }
  int slave = open(name, O_RDWR | O_NOCTTY);
  if (slave < 0) {
    perror("open slave");
    return -1;
  }
  struct winsize ws;
  memset(&ws, 0, sizeof(ws));
  ws.ws_row = 24;
  ws.ws_col = 80;
  if (ioctl(slave, TIOCSWINSZ, &ws) < 0) {
    perror("TIOCSWINSZ");
    return -1;
  }
  child = fork();
  if (child < 0) {
    perror("fork");
    return -1;
  }
  if (child == 0) {
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);
    int sigs[] = {SIGINT, SIGQUIT, SIGTSTP, SIGTTIN, SIGTTOU, SIGHUP, SIGPIPE, SIGCHLD, SIGTERM};
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) {
      signal(sigs[i], SIG_DFL);
    }
    close(master_fd);
    close(slave);
    if (setsid() < 0) {
      _exit(126);
    }
    int fd = open(name, O_RDWR);
    if (fd < 0 || ioctl(fd, TIOCSCTTY, 0) < 0) {
      _exit(126);
    }
    dup2(fd, STDIN_FILENO);
    dup2(fd, STDOUT_FILENO);
    dup2(fd, STDERR_FILENO);
    if (fd > STDERR_FILENO) {
      close(fd);
    }
    execvp(cmd[0], cmd);
    _exit(127);
  }
  close(slave);
  return 0;
}

static void print_transcript(void) {
  for (size_t i = 0; i < out_len; i++) {
    unsigned char c = (unsigned char)out[i];
    if (c == '\r') {
      continue;
    }
    if (c == '\033') {
      fputs("\\e", stdout);
    } else if (c == '\n' || (c >= 0x20 && c < 0x7f)) {
      fputc(c, stdout);
    } else {
      printf("\\x%02x", c);
    }
  }
  fputc('\n', stdout);
}

int main(int argc, char **argv) {
  char *keys[MAX_CHUNKS];
  long key_len[MAX_CHUNKS];
  int nkeys = 0;
  int i;

  for (i = 1; i < argc && strcmp(argv[i], "--") != 0; i++) {
    if (strncmp(argv[i], "k:", 2) == 0 && nkeys < MAX_CHUNKS) {
      keys[nkeys] = argv[i] + 2;
      key_len[nkeys] = decode_keys(keys[nkeys]);
      if (key_len[nkeys] < 0) {
        fprintf(stderr, "bad escape in %s\n", argv[i]);
        return 2;
      }
      nkeys++;
    } else {
      fprintf(stderr, "usage: %s k:KEYS... -- SHELL [ARG...]\n", argv[0]);
      return 2;
    }
  }
  if (nkeys == 0 || i >= argc - 1) {
    fprintf(stderr, "usage: %s k:KEYS... -- SHELL [ARG...]\n", argv[0]);
    return 2;
  }

  if (spawn_shell(&argv[i + 1]) < 0) {
    return 3;
  }
  long end = now_ms() + PROMPT_MAX_MS;
  while (strstr(out, "LAB> ") == NULL && now_ms() < end) {
    pump_until_quiet(200, 200);
  }
  if (strstr(out, "LAB> ") == NULL) {
    fputs("ready=0\n", stdout);
    print_transcript();
    kill_session();
    return 1;
  }
  pump_until_quiet(QUIET_MS, CHUNK_MAX_MS);
  size_t mark = out_len;
  for (int k = 0; k < nkeys; k++) {
    if (send_bytes(keys[k], (size_t)key_len[k]) < 0) {
      kill_session();
      return 3;
    }
    pump_until_quiet(QUIET_MS, CHUNK_MAX_MS);
  }
  fputs("ready=1\n", stdout);
  memmove(out, out + mark, out_len - mark + 1);
  out_len -= mark;
  print_transcript();
  kill_session();
  return 0;
}
