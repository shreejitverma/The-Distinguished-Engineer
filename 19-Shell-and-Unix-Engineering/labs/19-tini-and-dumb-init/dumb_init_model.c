/*
 * dumb_init_model.c - a teaching model of the control flow of dumb-init v1.2.5 (dumb-init.c).
 *
 * Kept from the real program: every signal blocked and given a dummy handler, a child in its
 * own session, signals forwarded to the child's process group (-pid) unless --single-child,
 * SIGTSTP/SIGTTIN/SIGTTOU rewritten to SIGSTOP in session mode, self-suspension on a job
 * control signal, a SIGCHLD handler that reaps with waitpid(-1, WNOHANG) and, when the main
 * child is among them, sends SIGTERM and exits with 128 + N or the child's status.
 * Left out: the tty hand-off (TIOCNOTTY, TIOCSCTTY), the version banner, signal numbers on the
 * command line (this model takes names, because numbers differ between Linux and macOS).
 *
 * Usage: dumb_init_model [-c] [-v] [-r NAME:NAME]... [--] PROGRAM [ARGS]
 *   NAME is TERM, INT, HUP, QUIT, USR1, USR2, TSTP, TTIN, TTOU, STOP, or CONT; NAME:0 drops it.
 */
#include <errno.h>
#include <getopt.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#define MAXSIG 31

static int signal_rewrite[MAXSIG + 1];
static pid_t child_pid = -1;
static int debug;
static int use_setsid = 1;

#define DEBUG(...)                                \
  do {                                            \
    if (debug) {                                  \
      fprintf(stderr, "[dumb-init] " __VA_ARGS__); \
    }                                             \
  } while (0)

static const struct {
  const char *name;
  int number;
} names[] = {
    {"HUP", SIGHUP},   {"INT", SIGINT},   {"QUIT", SIGQUIT}, {"USR1", SIGUSR1}, {"USR2", SIGUSR2},
    {"TERM", SIGTERM}, {"CONT", SIGCONT}, {"STOP", SIGSTOP}, {"TSTP", SIGTSTP}, {"TTIN", SIGTTIN},
    {"TTOU", SIGTTOU},
};

static int lookup(const char *name) {
  size_t i;
  if (strcmp(name, "0") == 0) {
    return 0;
  }
  for (i = 0; i < sizeof names / sizeof names[0]; i++) {
    if (strcmp(names[i].name, name) == 0) {
      return names[i].number;
    }
  }
  return -1;
}

static int translate_signal(int signum) {
  if (signum <= 0 || signum > MAXSIG) {
    return signum;
  }
  return signal_rewrite[signum] == -1 ? signum : signal_rewrite[signum];
}

static void forward_signal(int signum) {
  signum = translate_signal(signum);
  if (signum != 0) {
    /* The real program ignores the result; so does the model. */
    if (kill(use_setsid ? -child_pid : child_pid, signum) == -1) {
      DEBUG("kill failed: %s\n", strerror(errno));
    }
    DEBUG("Forwarded signal %d to children.\n", signum);
  } else {
    DEBUG("Not forwarding signal %d to children (ignored).\n", signum);
  }
}

static void handle_signal(int signum) {
  DEBUG("Received signal %d.\n", signum);
  if (signum == SIGCHLD) {
    int status, exit_status;
    pid_t killed_pid;
    while ((killed_pid = waitpid(-1, &status, WNOHANG)) > 0) {
      if (WIFEXITED(status)) {
        exit_status = WEXITSTATUS(status);
      } else {
        exit_status = 128 + WTERMSIG(status);
      }
      if (killed_pid == child_pid) {
        forward_signal(SIGTERM); /* "send SIGTERM to any remaining children" */
        DEBUG("Child exited with status %d. Goodbye.\n", exit_status);
        exit(exit_status);
      }
    }
  } else {
    forward_signal(signum);
    if (signum == SIGTSTP || signum == SIGTTOU || signum == SIGTTIN) {
      DEBUG("Suspending self due to TTY signal.\n");
      kill(getpid(), SIGSTOP);
    }
  }
}

static void dummy(int signum) {
  (void)signum;
}

int main(int argc, char *argv[]) {
  int opt, i;
  sigset_t all_signals;
  struct option long_options[] = {{"single-child", no_argument, NULL, 'c'},
                                  {"rewrite", required_argument, NULL, 'r'},
                                  {"verbose", no_argument, NULL, 'v'},
                                  {NULL, 0, NULL, 0}};

  for (i = 0; i <= MAXSIG; i++) {
    signal_rewrite[i] = -1;
  }
  while ((opt = getopt_long(argc, argv, "+vcr:", long_options, NULL)) != -1) {
    switch (opt) {
      case 'v':
        debug = 1;
        break;
      case 'c':
        use_setsid = 0;
        break;
      case 'r': {
        char *colon = strchr(optarg, ':');
        int from, to;
        if (colon == NULL) {
          return 1;
        }
        *colon = 0;
        from = lookup(optarg);
        to = lookup(colon + 1);
        if (from < 1 || to < 0) {
          fprintf(stderr, "Usage: -r takes NAME:NAME\n");
          return 1;
        }
        signal_rewrite[from] = to;
        break;
      }
      default:
        return 1;
    }
  }
  if (optind >= argc) {
    fprintf(stderr, "Usage: %s [option] program [args]\n", argv[0]);
    return 1;
  }
  if (use_setsid) {
    /* set_rewrite_to_sigstop_if_not_defined() */
    int stops[3] = {SIGTSTP, SIGTTOU, SIGTTIN};
    for (i = 0; i < 3; i++) {
      if (signal_rewrite[stops[i]] == -1) {
        signal_rewrite[stops[i]] = SIGSTOP;
      }
    }
  }

  sigfillset(&all_signals);
  sigprocmask(SIG_BLOCK, &all_signals, NULL);
  for (i = 1; i <= MAXSIG; i++) {
    signal(i, dummy); /* also turns an inherited SIG_IGN into a handler; exec resets it to SIG_DFL */
  }

  child_pid = fork();
  if (child_pid < 0) {
    return 1;
  }
  if (child_pid == 0) {
    sigprocmask(SIG_UNBLOCK, &all_signals, NULL);
    if (use_setsid && setsid() == -1) {
      fprintf(stderr, "[dumb-init] Unable to setsid (errno=%d %s). Exiting.\n", errno,
              strerror(errno));
      exit(1);
    }
    execvp(argv[optind], &argv[optind]);
    fprintf(stderr, "[dumb-init] %s: %s\n", argv[optind], strerror(errno));
    return 2; /* every exec failure is 2, unlike tini's 127 and 126 */
  }
  DEBUG("Child spawned with PID %d.\n", (int)child_pid);
  if (chdir("/") == -1) {
    DEBUG("Unable to chdir\n");
  }
  for (;;) {
    int signum;
    sigwait(&all_signals, &signum);
    handle_signal(signum);
  }
}
