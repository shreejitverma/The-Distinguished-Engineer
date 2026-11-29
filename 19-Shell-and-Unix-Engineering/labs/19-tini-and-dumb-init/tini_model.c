/*
 * tini_model.c - a teaching model of the control flow of tini v0.19.0 (src/tini.c).
 *
 * It keeps the parts that decide behavior: block every signal, fork one child in its own
 * process group, wait for a signal with a timeout, forward it, reap with waitpid(-1, WNOHANG)
 * until nothing is left, and exit with the child's status (128 + N for a signal).
 * It leaves out -p, -l, -h, the license text, and the tty hand-off (tcsetpgrp).
 *
 * Differences from the real program, on purpose:
 *   - sigtimedwait() exists only on Linux; elsewhere the model uses sigwait() with no tick.
 *   - Messages use the same "[WARN  tini (pid)]" prefix but are not the full set.
 *
 * Usage: tini_model [-s] [-g] [-w] [-v] [-e CODE]... [--] PROGRAM [ARGS]
 */
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/prctl.h>
#endif

#ifdef PR_SET_CHILD_SUBREAPER
#define HAS_SUBREAPER 1
#define OPT_STRING "sgwve:"
#else
#define HAS_SUBREAPER 0
#define OPT_STRING "gwve:"
#endif

#define STATUS_MAX 255

static unsigned verbosity = 1;
#if HAS_SUBREAPER
static int subreaper;
#endif
static int kill_process_group;
static int warn_on_reap;
static unsigned char expect_status[STATUS_MAX + 1];

/* What tini inherited, restored in the child before exec (tini restore_signals()). */
static sigset_t inherited_mask;
static struct sigaction inherited_ttin;
static struct sigaction inherited_ttou;

#define WARN(...)                                            \
  do {                                                       \
    if (verbosity > 0) {                                     \
      fprintf(stderr, "[WARN  tini (%i)] ", (int)getpid());  \
      fprintf(stderr, __VA_ARGS__);                          \
      fprintf(stderr, "\n");                                 \
    }                                                        \
  } while (0)

#define FATAL(...)                                           \
  do {                                                       \
    fprintf(stderr, "[FATAL tini (%i)] ", (int)getpid());    \
    fprintf(stderr, __VA_ARGS__);                            \
    fprintf(stderr, "\n");                                   \
  } while (0)

#define INFO(...)                                            \
  do {                                                       \
    if (verbosity > 1) {                                     \
      fprintf(stderr, "[INFO  tini (%i)] ", (int)getpid());  \
      fprintf(stderr, __VA_ARGS__);                          \
      fprintf(stderr, "\n");                                 \
    }                                                        \
  } while (0)

#ifndef __linux__
static void dummy_handler(int signum) {
  (void)signum;
}
#endif

static void reaper_check(void) {
  /* tini warns unless it is PID 1 or registered as a subreaper. */
#if HAS_SUBREAPER
  int bit = 0;
#endif
  if (getpid() == 1) {
    return;
  }
#if HAS_SUBREAPER
  if (prctl(PR_GET_CHILD_SUBREAPER, &bit) == 0 && bit == 1) {
    return;
  }
#endif
  WARN("Tini is not running as PID 1 %sZombie processes will not be re-parented to Tini, "
       "so zombie reaping won't work.",
       HAS_SUBREAPER ? "and isn't registered as a child subreaper. " : ". ");
}

static int spawn(char *const argv[], pid_t *child_pid) {
  pid_t pid = fork();
  if (pid < 0) {
    FATAL("fork failed: %s", strerror(errno));
    return 1;
  }
  if (pid == 0) {
    int status = 1;
    /* tini isolate_child(): own process group, so -g can signal -pid. */
    if (setpgid(0, 0) < 0) {
      FATAL("setpgid failed: %s", strerror(errno));
      return 1;
    }
    /* tini restore_signals(): the child gets the mask and the TTIN/TTOU actions tini inherited. */
    if (sigprocmask(SIG_SETMASK, &inherited_mask, NULL) ||
        sigaction(SIGTTIN, &inherited_ttin, NULL) || sigaction(SIGTTOU, &inherited_ttou, NULL)) {
      FATAL("Restoring child signal mask failed: '%s'", strerror(errno));
      return 1;
    }
    execvp(argv[0], argv);
    /* tini maps the exec errno to the shell convention. */
    if (errno == ENOENT) {
      status = 127;
    } else if (errno == EACCES) {
      status = 126;
    }
    FATAL("exec %s failed: %s", argv[0], strerror(errno));
    return status;
  }
  INFO("Spawned child process '%s' with pid '%i'", argv[0], (int)pid);
  *child_pid = pid;
  return 0;
}

static int wait_and_forward_signal(const sigset_t *set, pid_t child_pid) {
  siginfo_t sig;
  int rc;
#ifdef __linux__
  struct timespec ts = {.tv_sec = 1, .tv_nsec = 0};
  rc = sigtimedwait(set, &sig, &ts);
  if (rc == -1) {
    if (errno == EAGAIN || errno == EINTR) {
      return 0;
    }
    FATAL("Unexpected error in sigtimedwait: '%s'", strerror(errno));
    return 1;
  }
#else
  int signo;
  rc = sigwait(set, &signo);
  if (rc != 0) {
    FATAL("Unexpected error in sigwait: '%s'", strerror(rc));
    return 1;
  }
  sig.si_signo = signo;
#endif
  if (sig.si_signo == SIGCHLD) {
    return 0; /* never forwarded; the caller reaps */
  }
  if (kill(kill_process_group ? -child_pid : child_pid, sig.si_signo)) {
    if (errno == ESRCH) {
      WARN("Child was dead when forwarding signal");
    } else {
      FATAL("Unexpected error when forwarding signal: '%s'", strerror(errno));
      return 1;
    }
  }
  return 0;
}

static int reap_zombies(pid_t child_pid, int *child_exitcode) {
  for (;;) {
    int status;
    pid_t pid = waitpid(-1, &status, WNOHANG);
    if (pid == -1) {
      if (errno == ECHILD) {
        return 0;
      }
      FATAL("Error while waiting for pids: '%s'", strerror(errno));
      return 1;
    }
    if (pid == 0) {
      return 0;
    }
    if (pid == child_pid) {
      if (WIFEXITED(status)) {
        *child_exitcode = WEXITSTATUS(status);
      } else if (WIFSIGNALED(status)) {
        *child_exitcode = 128 + WTERMSIG(status);
      } else {
        FATAL("Main child exited for unknown reason");
        return 1;
      }
      *child_exitcode %= (STATUS_MAX + 1);
      if (expect_status[*child_exitcode]) {
        *child_exitcode = 0;
      }
    } else if (warn_on_reap) {
      WARN("Reaped zombie process with pid=%i", (int)pid);
    }
  }
}

int main(int argc, char *argv[]) {
  int c;
  sigset_t set;
  pid_t child_pid;
  int child_exitcode = -1;

  while ((c = getopt(argc, argv, OPT_STRING)) != -1) {
    switch (c) {
#if HAS_SUBREAPER
      case 's':
        subreaper++;
        break;
#endif
      case 'g':
        kill_process_group++;
        break;
      case 'w':
        warn_on_reap++;
        break;
      case 'v':
        verbosity++;
        break;
      case 'e': {
        char *end = NULL;
        long v = strtol(optarg, &end, 10);
        if (end == NULL || *end != 0 || v < 0 || v > STATUS_MAX) {
          FATAL("Not a valid option for -e: %s", optarg);
          return 1;
        }
        expect_status[v] = 1;
        break;
      }
      default:
        fprintf(stderr, "Usage: %s [OPTIONS] PROGRAM -- [ARGS]\n", argv[0]);
        return 1;
    }
  }
  if (optind >= argc) {
    fprintf(stderr, "Usage: %s [OPTIONS] PROGRAM -- [ARGS]\n", argv[0]);
    return 1;
  }

  /* Block everything the main loop should collect; synchronous fault signals stay deliverable. */
  sigfillset(&set);
  sigdelset(&set, SIGFPE);
  sigdelset(&set, SIGILL);
  sigdelset(&set, SIGSEGV);
  sigdelset(&set, SIGBUS);
  sigdelset(&set, SIGABRT);
  sigdelset(&set, SIGTRAP);
  sigdelset(&set, SIGSYS);
  sigdelset(&set, SIGTTIN);
  sigdelset(&set, SIGTTOU);
  if (sigprocmask(SIG_SETMASK, &set, &inherited_mask)) {
    FATAL("sigprocmask failed: '%s'", strerror(errno));
    return 1;
  }
#ifndef __linux__
  /*
   * Model-only: without sigtimedwait() on Linux semantics, a blocked signal whose default action
   * is "ignore" can be discarded by the kernel instead of staying pending, so sigwait() would
   * never see SIGCHLD. dumb-init solves the same problem with dummy handlers on every signal.
   */
  {
    static const int ign_by_default[] = {SIGCHLD, SIGURG, SIGWINCH};
    size_t k;
    for (k = 0; k < sizeof ign_by_default / sizeof ign_by_default[0]; k++) {
      struct sigaction cur;
      if (sigaction(ign_by_default[k], NULL, &cur) == 0 && cur.sa_handler == SIG_DFL) {
        signal(ign_by_default[k], dummy_handler);
      }
    }
  }
#endif
  /* tini ignores SIGTTIN and SIGTTOU itself and restores them in the child. */
  {
    struct sigaction ign;
    memset(&ign, 0, sizeof ign);
    ign.sa_handler = SIG_IGN;
    sigemptyset(&ign.sa_mask);
    if (sigaction(SIGTTIN, &ign, &inherited_ttin) || sigaction(SIGTTOU, &ign, &inherited_ttou)) {
      FATAL("Failed to ignore SIGTTIN or SIGTTOU");
      return 1;
    }
  }

#if HAS_SUBREAPER
  if (getenv("TINI_SUBREAPER") != NULL) {
    subreaper++;
  }
  if (subreaper > 0 && prctl(PR_SET_CHILD_SUBREAPER, 1)) {
    FATAL("Failed to register as child subreaper: %s", strerror(errno));
    return 1;
  }
#endif
  if (getenv("TINI_KILL_PROCESS_GROUP") != NULL) {
    kill_process_group++;
  }
  reaper_check();

  {
    int rc = spawn(&argv[optind], &child_pid);
    if (rc) {
      return rc;
    }
  }
  for (;;) {
    if (wait_and_forward_signal(&set, child_pid)) {
      return 1;
    }
    if (reap_zombies(child_pid, &child_exitcode)) {
      return 1;
    }
    if (child_exitcode != -1) {
      return child_exitcode;
    }
  }
}
