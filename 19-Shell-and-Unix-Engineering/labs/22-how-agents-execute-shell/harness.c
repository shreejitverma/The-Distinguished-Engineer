/*
 * harness.c: a minimal agent shell harness, the loop every coding-agent shell tool reduces to.
 *
 * usage: harness [-S SHELL] [-t SECS] [-P] [-w eof|exit] [-k group|leader] [-m BYTES]
 *                [-U] [-i FILE] [-C FILE] [--] [SHELL-ARG...]
 *
 *   -S SHELL   the shell command, split on spaces (default "sh"); SHELL-ARGs follow it
 *   -t SECS    deadline for the whole run, default 30
 *   -P         give the child a pseudo-terminal (stdin, stdout, stderr and controlling tty)
 *              instead of /dev/null for stdin and one shared pipe for stdout and stderr
 *   -w MODE    eof: read until the pipe reports end of file (default);
 *              exit: stop when the shell itself has exited and the pipe is drained
 *   -k MODE    group: kill the whole process group on timeout and reap it afterwards (default);
 *              leader: on timeout kill only the shell
 *   -m BYTES   keep at most this many output bytes (default 1048576); the rest is drained
 *   -U         give the child a socketpair as stdin, as a Node child_process with stdio "pipe" does
 *   -i FILE    send FILE (at most 4096 bytes) to the child's stdin through a pipe, then close it
 *   -C FILE    pass the contents of FILE as the command string, as the arguments "-c" CONTENTS
 *
 * The child runs in a new session (setsid), so its pid is also its process group id.
 * Report on stdout: key=value lines, then a line "--", then the captured output.
 */
#define _GNU_SOURCE
#define _DARWIN_C_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MAXARGS 64
#define SLOP_BYTES 4096

static long now_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) < 0) {
    exit(125);
  }
  return (long)ts.tv_sec * 1000L + (long)(ts.tv_nsec / 1000000L);
}

static void die(const char *what) {
  perror(what);
  exit(125);
}

/* Signal a process or group; "nothing left to signal" is not an error.
 * macOS answers EPERM, not ESRCH, when the only members left are zombies (seen here with kill -pgid). */
static void send_kill(pid_t target) {
  if (kill(target, SIGKILL) < 0 && errno != ESRCH && errno != EPERM) {
    die("kill");
  }
}

/* Read a whole file of at most limit bytes into a NUL-terminated heap buffer. */
static char *slurp(const char *path, size_t limit, size_t *len) {
  int fd = open(path, O_RDONLY);
  if (fd < 0) {
    die(path);
  }
  char *buf = malloc(limit + 1);
  if (buf == NULL) {
    die("malloc");
  }
  size_t used = 0;
  for (;;) {
    ssize_t n = read(fd, buf + used, limit + 1 - used);
    if (n < 0) {
      die("read");
    }
    if (n == 0) {
      break;
    }
    used += (size_t)n;
    if (used > limit) {
      fprintf(stderr, "%s: more than %zu bytes\n", path, limit);
      exit(2);
    }
  }
  close(fd);
  buf[used] = '\0';
  *len = used;
  return buf;
}

int main(int argc, char **argv) {
  long timeout_s = 30;
  size_t keep_max = 1048576;
  int use_pty = 0;
  int sock_stdin = 0;
  int wait_eof = 1;
  int kill_group = 1;
  const char *shell = "sh";
  const char *infile = NULL;
  const char *cmdfile = NULL;
  int opt;

  while ((opt = getopt(argc, argv, "t:Pw:k:m:S:i:C:U")) != -1) {
    switch (opt) {
    case 't': timeout_s = atol(optarg); break;
    case 'P': use_pty = 1; break;
    case 'U': sock_stdin = 1; break;
    case 'w':
      if (strcmp(optarg, "eof") == 0) {
        wait_eof = 1;
      } else if (strcmp(optarg, "exit") == 0) {
        wait_eof = 0;
      } else {
        return 2;
      }
      break;
    case 'k':
      if (strcmp(optarg, "group") == 0) {
        kill_group = 1;
      } else if (strcmp(optarg, "leader") == 0) {
        kill_group = 0;
      } else {
        return 2;
      }
      break;
    case 'm': keep_max = (size_t)atol(optarg); break;
    case 'S': shell = optarg; break;
    case 'i': infile = optarg; break;
    case 'C': cmdfile = optarg; break;
    default: return 2;
    }
  }
  if ((use_pty && infile != NULL) || (sock_stdin && (use_pty || infile != NULL))) {
    fprintf(stderr, "-i, -P and -U are mutually exclusive\n");
    return 2;
  }

  /* Build the child's argv: the shell words, then the extra arguments. */
  char *cargv[MAXARGS];
  int cn = 0;
  char *words = strdup(shell);
  if (words == NULL) {
    die("strdup");
  }
  for (char *w = strtok(words, " "); w != NULL; w = strtok(NULL, " ")) {
    if (cn >= MAXARGS - 4) {
      return 2;
    }
    cargv[cn++] = w;
  }
  if (cmdfile != NULL) {
    size_t clen = 0;
    char *cmd = slurp(cmdfile, 4u * 1024u * 1024u, &clen);
    cargv[cn++] = "-c";
    cargv[cn++] = cmd;
  }
  for (int i = optind; i < argc && cn < MAXARGS - 1; i++) {
    cargv[cn++] = argv[i];
  }
  cargv[cn] = NULL;

  char *stdin_data = NULL;
  size_t stdin_len = 0;
  if (infile != NULL) {
    stdin_data = slurp(infile, 4096, &stdin_len);
  }

  int outp[2] = {-1, -1};
  int inp[2] = {-1, -1};
  int sv[2] = {-1, -1};
  int errp[2];
  int master = -1;
  char slave_name[256] = "";
  if (use_pty) {
    master = posix_openpt(O_RDWR | O_NOCTTY);
    if (master < 0 || grantpt(master) < 0 || unlockpt(master) < 0) {
      die("pty");
    }
    const char *sn = ptsname(master);
    if (sn == NULL) {
      die("ptsname");
    }
    snprintf(slave_name, sizeof slave_name, "%s", sn);
  } else {
    if (pipe(outp) < 0) {
      die("pipe");
    }
    if (infile != NULL && pipe(inp) < 0) {
      die("pipe");
    }
    if (sock_stdin && socketpair(AF_UNIX, SOCK_STREAM, 0, sv) < 0) {
      die("socketpair");
    }
  }
  /* A close-on-exec pipe tells the parent whether execve itself failed, and with which errno. */
  if (pipe(errp) < 0 || fcntl(errp[1], F_SETFD, FD_CLOEXEC) < 0) {
    die("pipe");
  }

  long start = now_ms();
  pid_t pid = fork();
  if (pid < 0) {
    die("fork");
  }
  if (pid == 0) {
    int saved;
    if (setsid() < 0) {
      _exit(125);
    }
    if (use_pty) {
      int s = open(slave_name, O_RDWR);
      if (s < 0 || ioctl(s, TIOCSCTTY, 0) < 0) {
        _exit(125);
      }
      if (dup2(s, 0) < 0 || dup2(s, 1) < 0 || dup2(s, 2) < 0) {
        _exit(125);
      }
      if (s > 2) {
        close(s);
      }
      close(master);
    } else {
      int in = sock_stdin ? sv[0] : (infile != NULL) ? inp[0] : open("/dev/null", O_RDONLY);
      if (in < 0 || dup2(in, 0) < 0 || dup2(outp[1], 1) < 0 || dup2(outp[1], 2) < 0) {
        _exit(125);
      }
      if (in > 2) {
        close(in);
      }
      close(outp[0]);
      close(outp[1]);
      if (infile != NULL) {
        close(inp[1]);
      }
      if (sock_stdin) {
        close(sv[1]);
      }
    }
    close(errp[0]);
    execvp(cargv[0], cargv);
    saved = errno;
    if (write(errp[1], &saved, sizeof saved) < 0) {
      _exit(125);
    }
    _exit(127);
  }

  close(errp[1]);
  int rfd;
  if (use_pty) {
    rfd = master;
  } else {
    close(outp[1]);
    rfd = outp[0];
    if (sock_stdin) {
      close(sv[0]);
    }
    if (infile != NULL) {
      close(inp[0]);
      if (write(inp[1], stdin_data, stdin_len) != (ssize_t)stdin_len) {
        die("write stdin");
      }
      close(inp[1]);
    }
  }

  int exec_errno = 0;
  if (read(errp[0], &exec_errno, sizeof exec_errno) != (ssize_t)sizeof exec_errno) {
    exec_errno = 0;
  }
  close(errp[0]);

  char *kept = malloc(keep_max + 1);
  if (kept == NULL) {
    die("malloc");
  }
  size_t nkept = 0;
  unsigned long long total = 0;
  int eof = 0;
  int timed_out = 0;
  int reaped = 0;
  int status = 0;
  long deadline = start + timeout_s * 1000L;
  char chunk[SLOP_BYTES];

  while (!eof) {
    long left = deadline - now_ms();
    if (left <= 0) {
      timed_out = 1;
      break;
    }
    struct pollfd p = {rfd, POLLIN, 0};
    int r = poll(&p, 1, left < 50 ? (int)left : 50);
    if (r > 0) {
      ssize_t n = read(rfd, chunk, sizeof chunk);
      if (n > 0) {
        total += (unsigned long long)n;
        size_t room = keep_max - nkept;
        size_t take = (size_t)n < room ? (size_t)n : room;
        memcpy(kept + nkept, chunk, take);
        nkept += take;
      } else if (n == 0 || (n < 0 && errno == EIO)) {
        eof = 1;
      } else if (errno != EINTR) {
        die("read");
      }
    }
    if (!reaped && waitpid(pid, &status, WNOHANG) == pid) {
      reaped = 1;
      if (!wait_eof) {
        /* the shell is gone: take what is already in the pipe, then stop waiting for EOF */
        for (;;) {
          struct pollfd q = {rfd, POLLIN, 0};
          ssize_t n;
          if (poll(&q, 1, 0) <= 0) {
            break;
          }
          n = read(rfd, chunk, sizeof chunk);
          if (n <= 0) {
            break;
          }
          total += (unsigned long long)n;
          size_t room = keep_max - nkept;
          size_t take = (size_t)n < room ? (size_t)n : room;
          memcpy(kept + nkept, chunk, take);
          nkept += take;
        }
        break;
      }
    }
  }

  if (timed_out) {
    send_kill(kill_group ? -pid : pid);
  }
  while (!reaped) {
    pid_t w = waitpid(pid, &status, WNOHANG);
    if (w == pid) {
      reaped = 1;
    } else if (now_ms() > deadline) {
      timed_out = 1;
      send_kill(kill_group ? -pid : pid);
      if (waitpid(pid, &status, 0) == pid) {
        reaped = 1;
      }
    } else {
      usleep(10000);
    }
  }
  if (kill_group) {
    send_kill(-pid);
  }
  long elapsed = now_ms() - start;

  if (exec_errno != 0) {
    printf("exec_error=%s\n", strerror(exec_errno));
  }
  if (WIFEXITED(status)) {
    printf("exit=%d\n", WEXITSTATUS(status));
  } else if (WIFSIGNALED(status)) {
    printf("signal=%d\n", WTERMSIG(status));
  }
  printf("timeout=%s\n", timed_out ? "yes" : "no");
  printf("eof=%s\n", eof ? "yes" : "no");
  printf("bytes=%llu\n", total);
  printf("kept=%zu\n", nkept);
  printf("elapsed_ms=%ld\n", elapsed);
  printf("--\n");
  fwrite(kept, 1, nkept, stdout);
  fflush(stdout);
  return 0;
}
