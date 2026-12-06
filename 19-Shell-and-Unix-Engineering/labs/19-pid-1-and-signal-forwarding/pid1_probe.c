/*
 * pid1_probe.c - what the Linux kernel does to the first process of a PID namespace.
 *
 * Usage: pid1_probe MODE      MODE is same-ns, orphan, or ancestor
 *
 * The probe unshares a user and a PID namespace (no privilege needed where unprivileged user
 * namespaces are allowed), forks, and the child becomes PID 1 of the new namespace.
 * It prints PIDNS=ok and then KEY=VALUE lines, or one PIDNS=unavailable errno=NAME line when
 * the host refuses (Docker's default seccomp profile and some AppArmor setups do), or
 * PIDNS=unsupported on a kernel that has no PID namespaces (macOS).
 *
 *   same-ns   a sibling inside the namespace signals PID 1: default disposition vs a handler
 *   orphan    an orphaned grandchild is reparented to PID 1, which holds it as a zombie until it waits
 *   ancestor  the parent namespace signals PID 1: TERM needs a handler, KILL always works
 */
#define _GNU_SOURCE

#include <stdio.h>
#include <string.h>

#ifndef __linux__

int main(int argc, char **argv) {
  (void)argc;
  (void)argv;
  puts("PIDNS=unsupported os=not-linux");
  return 0;
}

#else

#include <errno.h>
#include <sched.h>
#include <signal.h>
#include <stdarg.h>
#include <stdlib.h>
#include <sys/prctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t g_term = 0;
static volatile sig_atomic_t g_si_pid = -1;

static void on_term(int sig, siginfo_t *info, void *ctx) {
  (void)sig;
  (void)ctx;
  g_term = 1;
  g_si_pid = (sig_atomic_t)info->si_pid;
}

static void say(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vprintf(fmt, ap);
  va_end(ap);
  fflush(stdout);
}

static void nap_ms(long ms) {
  struct timespec req = {ms / 1000, (ms % 1000) * 1000000L};
  while (nanosleep(&req, &req) < 0 && errno == EINTR) {
  }
}

static const char *errno_name(int e) {
  switch (e) {
  case EPERM:
    return "EPERM";
  case EACCES:
    return "EACCES";
  case EINVAL:
    return "EINVAL";
  case ENOSPC:
    return "ENOSPC";
  case ENOSYS:
    return "ENOSYS";
  default:
    return "OTHER";
  }
}

static int reap(pid_t pid, int *status) {
  pid_t r;
  do {
    r = waitpid(pid, status, 0);
  } while (r < 0 && errno == EINTR);
  return r < 0 ? -1 : 0;
}

static void install_term_handler(void) {
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_term;
  sa.sa_flags = SA_SIGINFO;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGTERM, &sa, NULL) < 0) {
    _exit(3);
  }
}

static void token(int fd, char c) {
  if (write(fd, &c, 1) != 1) {
    _exit(3);
  }
}

/* Runs as PID 1 of the namespace. */
static int init_same_ns(void) {
  int status = 0;
  say("INIT_PID=%ld\n", (long)getpid());
  pid_t sibling = fork();
  if (sibling < 0) {
    return 3;
  }
  if (sibling == 0) {
    int term = kill(1, SIGTERM);
    int kill9 = kill(1, SIGKILL);
    _exit(term == 0 && kill9 == 0 ? 0 : 1);
  }
  if (reap(sibling, &status) < 0) {
    return 3;
  }
  say("SAME_NS_KILL_RC=%d\n", WIFEXITED(status) ? WEXITSTATUS(status) : -1);
  say("SAME_NS_DEFAULT_SURVIVED=1\n");
  install_term_handler();
  sibling = fork();
  if (sibling < 0) {
    return 3;
  }
  if (sibling == 0) {
    _exit(kill(1, SIGTERM) == 0 ? 0 : 1);
  }
  if (reap(sibling, &status) < 0) {
    return 3;
  }
  say("SAME_NS_HANDLER_RAN=%d\n", (int)g_term);
  return 0;
}

static int init_orphan(void) {
  int fds[2];
  int status = 0;
  char buf[64];
  say("INIT_PID=%ld\n", (long)getpid());
  if (pipe(fds) < 0) {
    return 3;
  }
  pid_t middle = fork();
  if (middle < 0) {
    return 3;
  }
  if (middle == 0) {
    pid_t grandchild = fork();
    if (grandchild == 0) {
      for (int i = 0; i < 100 && getppid() != 1; i++) {
        nap_ms(50);
      }
      int n = snprintf(buf, sizeof buf, "%ld %ld\n", (long)getpid(), (long)getppid());
      if (write(fds[1], buf, (size_t)n) != n) {
        _exit(2);
      }
      _exit(7);
    }
    _exit(grandchild < 0 ? 1 : 0);
  }
  close(fds[1]);
  if (reap(middle, &status) < 0) {
    return 3;
  }
  ssize_t got = read(fds[0], buf, sizeof buf - 1);
  if (got <= 0) {
    return 3;
  }
  buf[got] = '\0';
  long gpid = 0;
  long gppid = 0;
  if (sscanf(buf, "%ld %ld", &gpid, &gppid) != 2) {
    return 3;
  }
  say("ORPHAN_PPID=%ld\n", gppid);
  siginfo_t info;
  int held = 0;
  for (int i = 0; i < 100 && !held; i++) {
    memset(&info, 0, sizeof info);
    if (waitid(P_ALL, 0, &info, WEXITED | WNOHANG | WNOWAIT) == 0 && info.si_pid == (pid_t)gpid) {
      held = 1;
    } else {
      nap_ms(50);
    }
  }
  say("ORPHAN_ZOMBIE_HELD=%d\n", held);
  if (reap((pid_t)gpid, &status) < 0) {
    return 3;
  }
  say("ORPHAN_REAPED_STATUS=%d\n", WIFEXITED(status) ? WEXITSTATUS(status) : -1);
  return 0;
}

/* Never returns: the parent namespace ends it with SIGKILL in phase 3. */
static _Noreturn void init_ancestor(int fd) {
  say("INIT_PID=%ld\n", (long)getpid());
  token(fd, '1');
  nap_ms(1500);
  say("ANCESTOR_TERM_DEFAULT_SURVIVED=1\n");
  install_term_handler();
  token(fd, '2');
  for (int i = 0; i < 60 && !g_term; i++) {
    nap_ms(50);
  }
  say("ANCESTOR_HANDLER_RAN=%d SI_PID=%ld\n", (int)g_term, (long)g_si_pid);
  token(fd, '3');
  for (;;) {
    pause();
  }
}

static int read_token(int fd, char want) {
  char c = 0;
  ssize_t n;
  do {
    n = read(fd, &c, 1);
  } while (n < 0 && errno == EINTR);
  return n == 1 && c == want;
}

static void report_exit(int status) {
  if (WIFSIGNALED(status)) {
    say("INIT_SIGNAL=%d\n", WTERMSIG(status));
  } else {
    say("INIT_EXIT=%d\n", WEXITSTATUS(status));
  }
}

int main(int argc, char **argv) {
  if (argc != 2 || (strcmp(argv[1], "same-ns") != 0 && strcmp(argv[1], "orphan") != 0 &&
                    strcmp(argv[1], "ancestor") != 0)) {
    fprintf(stderr, "usage: pid1_probe same-ns|orphan|ancestor\n");
    return 2;
  }
  int fds[2] = {-1, -1};
  if (pipe(fds) < 0) {
    return 3;
  }
  if (unshare(CLONE_NEWUSER | CLONE_NEWPID) < 0) {
    say("PIDNS=unavailable errno=%s\n", errno_name(errno));
    return 0;
  }
  say("PIDNS=ok\n");
  pid_t init = fork();
  if (init < 0) {
    return 3;
  }
  if (init == 0) {
    /* Never outlive the probe: the kernel delivers this SIGKILL even to a namespace init. */
    if (prctl(PR_SET_PDEATHSIG, SIGKILL) < 0) {
      _exit(3);
    }
    close(fds[0]);
    int rc = 3;
    if (strcmp(argv[1], "same-ns") == 0) {
      rc = init_same_ns();
    } else if (strcmp(argv[1], "orphan") == 0) {
      rc = init_orphan();
    } else {
      init_ancestor(fds[1]);
    }
    _exit(rc);
  }
  close(fds[1]);
  int status = 0;
  if (strcmp(argv[1], "ancestor") == 0) {
    /* Phase 1: default disposition. TERM from the parent namespace is still dropped. */
    if (read_token(fds[0], '1')) {
      say("ANCESTOR_TERM_RC=%d\n", kill(init, SIGTERM));
      /* Phase 2: PID 1 installed a handler; TERM is delivered, with si_pid 0. */
      if (read_token(fds[0], '2')) {
        kill(init, SIGTERM);
        /* Phase 3: KILL is forced through whatever PID 1 does. */
        if (read_token(fds[0], '3')) {
          say("ANCESTOR_KILL_RC=%d\n", kill(init, SIGKILL));
        }
      }
    }
    kill(init, SIGKILL);
  }
  if (reap(init, &status) < 0) {
    return 3;
  }
  report_exit(status);
  return 0;
}

#endif
