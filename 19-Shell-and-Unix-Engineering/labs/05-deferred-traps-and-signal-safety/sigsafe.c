/* sigsafe.c MODE: the C-level rules that make a shell defer its trap actions.
 *
 * Every mode is deterministic: signals are raised by the program itself, and
 * POSIX.1-2024 XSH 2.4 (signal generation and delivery) promises that an
 * unblocked signal raised to the calling thread is delivered before raise()
 * or kill() returns.  Handlers only write async-signal-safe state: volatile
 * sig_atomic_t objects and a fixed byte log; main prints the log afterwards.
 *
 * Modes:
 *   deferred    handler sets a flag; the "command loop" acts on it at a safe point
 *   errno-bad   a handler that does not save errno corrupts the interrupted code's errno
 *   errno-good  a handler that saves and restores errno does not
 *   naive-wait  while (!flag) pause() loses a signal that lands between test and pause
 *   mask-wait   block, test, sigsuspend() cannot lose it (the pattern dash uses)
 *   coalesce    three raises of a blocked signal run the handler once
 *   nest-open   sa_mask empty (bash set_signal_handler): a second signal nests
 *   nest-full   sa_mask full (dash setsignal): a second signal waits for the first
 */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t flag;
static volatile sig_atomic_t alarm_seen;
static volatile sig_atomic_t hits;
static volatile sig_atomic_t log_len;
static char event_log[64];

static void note(char c) {
  if (log_len < (sig_atomic_t)sizeof event_log - 1) {
    event_log[log_len] = c;
    log_len = log_len + 1;
  }
}

static void on_flag(int sig) {
  (void)sig;
  flag = 1;
}

static void on_alarm(int sig) {
  (void)sig;
  alarm_seen = 1;
}

static void on_count(int sig) {
  (void)sig;
  hits = hits + 1;
}

/* Clobbers errno the way close() on a bad descriptor does. */
static void on_errno_bad(int sig) {
  (void)sig;
  if (close(-1) < 0) {
    flag = 1; /* the failure is the point: errno is now EBADF */
  }
}

static void on_errno_good(int sig) {
  int saved = errno;
  (void)sig;
  if (close(-1) < 0) {
    flag = 1;
  }
  errno = saved;
}

static void on_usr2(int sig) {
  (void)sig;
  note('2');
  note('e'); /* usr2 exit */
}

static void on_usr1_nesting(int sig) {
  (void)sig;
  note('1');
  if (raise(SIGUSR2) != 0) {
    note('!');
  }
  note('E'); /* usr1 exit */
}

static int install(int sig, void (*fn)(int), int full_mask) {
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = fn;
  if (full_mask) {
    sigfillset(&sa.sa_mask);
  } else {
    sigemptyset(&sa.sa_mask);
  }
  return sigaction(sig, &sa, NULL);
}

static double now(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static int fail(const char *what) {
  perror(what);
  return 2;
}

static int mode_deferred(void) {
  int i;
  if (install(SIGUSR1, on_flag, 0) != 0) return fail("sigaction");
  for (i = 1; i <= 4; i++) {
    printf("command %d starts\n", i);
    if (i == 3 && raise(SIGUSR1) != 0) return fail("raise");
    printf("command %d ends, flag=%d\n", i, (int)flag);
    if (flag) { /* the safe point between two commands */
      flag = 0;
      printf("trap action runs here\n");
    }
  }
  return 0;
}

static int mode_errno(int good) {
  if (install(SIGUSR1, good ? on_errno_good : on_errno_bad, 0) != 0) return fail("sigaction");
  errno = ENOENT;
  if (raise(SIGUSR1) != 0) return fail("raise");
  printf("handler ran=%d, errno is %s\n", (int)flag, errno == EBADF ? "EBADF" : errno == ENOENT ? "ENOENT" : "other");
  return 0;
}

static int mode_naive_wait(void) {
  double t0;
  if (install(SIGUSR1, on_flag, 0) != 0 || install(SIGALRM, on_alarm, 0) != 0) return fail("sigaction");
  t0 = now();
  alarm(1); /* watchdog: the test must not hang */
  if (!flag) {
    /* the signal lands here, after the test and before pause() */
    if (kill(getpid(), SIGUSR1) != 0) return fail("kill");
    pause();
  }
  printf("naive: flag=%d, woken by the watchdog alarm=%d, waited at least 0.9 s=%d\n", (int)flag, (int)alarm_seen,
         now() - t0 >= 0.9);
  return 0;
}

static int mode_mask_wait(void) {
  sigset_t block, old;
  if (install(SIGUSR1, on_flag, 0) != 0 || install(SIGALRM, on_alarm, 0) != 0) return fail("sigaction");
  sigemptyset(&block);
  sigaddset(&block, SIGUSR1);
  alarm(5); /* watchdog: far longer than a correct run needs */
  sigprocmask(SIG_BLOCK, &block, &old);
  if (!flag) {
    /* blocked, so the signal stays pending instead of running the handler early */
    if (kill(getpid(), SIGUSR1) != 0) return fail("kill");
    sigsuspend(&old); /* atomically unblocks, waits, and re-blocks: nothing can slip in */
  }
  sigprocmask(SIG_SETMASK, &old, NULL);
  alarm(0);
  printf("mask: flag=%d, watchdog alarm fired=%d\n", (int)flag, (int)alarm_seen);
  return 0;
}

static int mode_coalesce(void) {
  sigset_t block, old;
  int i;
  if (install(SIGUSR1, on_count, 0) != 0) return fail("sigaction");
  sigemptyset(&block);
  sigaddset(&block, SIGUSR1);
  sigprocmask(SIG_BLOCK, &block, &old);
  for (i = 0; i < 3; i++) {
    if (raise(SIGUSR1) != 0) return fail("raise");
  }
  sigprocmask(SIG_SETMASK, &old, NULL);
  printf("raised 3, handler ran %d\n", (int)hits);
  return 0;
}

static int mode_nest(int full) {
  if (install(SIGUSR2, on_usr2, 0) != 0 || install(SIGUSR1, on_usr1_nesting, full) != 0) return fail("sigaction");
  if (raise(SIGUSR1) != 0) return fail("raise");
  event_log[log_len] = '\0';
  printf("event order: %s (1/E = usr1 enter/exit, 2/e = usr2 enter/exit)\n", event_log);
  return 0;
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "";
  if (strcmp(mode, "deferred") == 0) return mode_deferred();
  if (strcmp(mode, "errno-bad") == 0) return mode_errno(0);
  if (strcmp(mode, "errno-good") == 0) return mode_errno(1);
  if (strcmp(mode, "naive-wait") == 0) return mode_naive_wait();
  if (strcmp(mode, "mask-wait") == 0) return mode_mask_wait();
  if (strcmp(mode, "coalesce") == 0) return mode_coalesce();
  if (strcmp(mode, "nest-open") == 0) return mode_nest(0);
  if (strcmp(mode, "nest-full") == 0) return mode_nest(1);
  fprintf(stderr, "usage: sigsafe MODE\n");
  return 2;
}
