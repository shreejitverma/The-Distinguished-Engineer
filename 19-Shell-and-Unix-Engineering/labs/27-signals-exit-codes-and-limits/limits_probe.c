/* limits_probe.c: kernel-level facts behind the Signals, Exit Codes, and Limits reference page.
 *
 * usage: limits_probe MODE [ARG...]
 *   signals                  print NAME=number for the signals in the table, plus NSIG, SIGRTMIN, SIGRTMAX
 *   signum NAME              print the number of one signal
 *   exit N                   _exit(N)
 *   selfkill NAME            reset NAME to its default action, unblock it, and raise it
 *   wstatus exit N           fork a child that calls _exit(N); print its raw wait status
 *   wstatus signal NAME      fork a child that raises NAME at its default action; print its raw wait status
 *   catch NAME               try to install a handler for NAME; print ok or the errno name
 *   limits DIR               print sysconf and pathconf values (DIR is a directory on the file system to ask about)
 *   rlimit-nofile            print the soft and hard RLIMIT_NOFILE the way the ulimit builtin prints them
 *   pathlen DIR              stat paths of PATH_MAX-1 and PATH_MAX bytes, built from "./" pairs
 *   namelen DIR              create file names of NAME_MAX and NAME_MAX+1 bytes in DIR
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

struct sig_entry {
  const char *name;
  int num;
};

static const struct sig_entry sig_table[] = {
  {"HUP", SIGHUP},   {"INT", SIGINT},   {"QUIT", SIGQUIT},     {"ILL", SIGILL},   {"TRAP", SIGTRAP},
  {"ABRT", SIGABRT}, {"BUS", SIGBUS},   {"FPE", SIGFPE},       {"KILL", SIGKILL}, {"USR1", SIGUSR1},
  {"SEGV", SIGSEGV}, {"USR2", SIGUSR2}, {"PIPE", SIGPIPE},     {"ALRM", SIGALRM}, {"TERM", SIGTERM},
  {"CHLD", SIGCHLD}, {"CONT", SIGCONT}, {"STOP", SIGSTOP},     {"TSTP", SIGTSTP}, {"TTIN", SIGTTIN},
  {"TTOU", SIGTTOU}, {"URG", SIGURG},   {"XCPU", SIGXCPU},     {"XFSZ", SIGXFSZ}, {"VTALRM", SIGVTALRM},
  {"WINCH", SIGWINCH}, {"SYS", SIGSYS},
};

static int sig_by_name(const char *name) {
  size_t i;
  for (i = 0; i < sizeof sig_table / sizeof sig_table[0]; i++) {
    if (strcmp(sig_table[i].name, name) == 0) {
      return sig_table[i].num;
    }
  }
  return -1;
}

static const char *errno_name(int e) {
  static char buf[32];
  switch (e) {
  case EINVAL: return "EINVAL";
  case ENAMETOOLONG: return "ENAMETOOLONG";
  case ENOENT: return "ENOENT";
  case E2BIG: return "E2BIG";
  case EEXIST: return "EEXIST";
  default:
    snprintf(buf, sizeof buf, "errno%d", e);
    return buf;
  }
}

static void print_rlim(rlim_t v) {
  if (v == RLIM_INFINITY) {
    printf("unlimited");
  } else {
    printf("%llu", (unsigned long long)v);
  }
}

/* Put the calling process in the state a default-action test needs: no core file, default
 * disposition, signal unblocked. SIGKILL and SIGSTOP have no disposition to reset. */
static int prepare_victim(int sig) {
  struct rlimit zero = {0, 0};
  sigset_t set;
  if (setrlimit(RLIMIT_CORE, &zero) != 0) {
    return -1;
  }
  if (sig != SIGKILL && sig != SIGSTOP && signal(sig, SIG_DFL) == SIG_ERR) {
    return -1;
  }
  sigemptyset(&set);
  sigaddset(&set, sig);
  if (sigprocmask(SIG_UNBLOCK, &set, NULL) != 0) {
    return -1;
  }
  return 0;
}

static pid_t g_child;

static void on_alarm(int sig) {
  (void)sig;
  if (g_child > 0) {
    kill(g_child, SIGKILL);
  }
}

static int mode_wstatus(int argc, char **argv) {
  int st = 0;
  int sig = 0;
  long code = 0;
  pid_t pid;
  struct sigaction sa;
  const char *cls;
  if (argc < 4) {
    return 2;
  }
  if (strcmp(argv[2], "exit") == 0) {
    code = strtol(argv[3], NULL, 10);
  } else if (strcmp(argv[2], "signal") == 0) {
    sig = sig_by_name(argv[3]);
    if (sig < 0) {
      return 2;
    }
  } else {
    return 2;
  }
  pid = fork();
  if (pid < 0) {
    perror("fork");
    return 1;
  }
  if (pid == 0) {
    if (sig == 0) {
      _exit((int)code);
    }
    if (prepare_victim(sig) != 0) {
      _exit(98);
    }
    raise(sig);
    _exit(77); /* reached only when the default action is to ignore or to continue */
  }
  g_child = pid;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_alarm;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGALRM, &sa, NULL) != 0) {
    perror("sigaction");
    kill(pid, SIGKILL);
    return 1;
  }
  alarm(20); /* a bound: if the child neither dies nor stops, the handler kills it */
  while (waitpid(pid, &st, WUNTRACED) < 0) {
    if (errno != EINTR) {
      perror("waitpid");
      return 1;
    }
  }
  if (WIFSTOPPED(st)) {
    cls = "stopped";
    printf("raw=0x%04x\nclass=%s\nsignal=%d\n", (unsigned)st, cls, WSTOPSIG(st));
    kill(pid, SIGKILL);
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {
    }
  } else if (WIFSIGNALED(st)) {
    cls = "killed";
    printf("raw=0x%04x\nclass=%s\nsignal=%d\ncore=%d\n", (unsigned)st, cls, WTERMSIG(st), (st & 0x80) != 0);
  } else {
    cls = "exited";
    printf("raw=0x%04x\nclass=%s\ncode=%d\n", (unsigned)st, cls, WEXITSTATUS(st));
  }
  return 0;
}

static int mode_limits(const char *dir) {
  printf("ARG_MAX=%ld\n", sysconf(_SC_ARG_MAX));
  printf("CHILD_MAX=%ld\n", sysconf(_SC_CHILD_MAX));
  printf("OPEN_MAX=%ld\n", sysconf(_SC_OPEN_MAX));
  printf("NGROUPS_MAX=%ld\n", sysconf(_SC_NGROUPS_MAX));
  printf("NAME_MAX=%ld\n", pathconf(dir, _PC_NAME_MAX));
  printf("PATH_MAX=%ld\n", pathconf(dir, _PC_PATH_MAX));
  printf("PIPE_BUF=%ld\n", pathconf(dir, _PC_PIPE_BUF));
  return 0;
}

static int mode_pathlen(const char *dir) {
  long plen = pathconf(dir, _PC_PATH_MAX);
  char *buf;
  size_t i;
  struct stat sb;
  int ok_rc;
  int over_rc;
  int over_errno;
  if (plen < 2 || chdir(dir) != 0) {
    return 1;
  }
  buf = malloc((size_t)plen + 1);
  if (buf == NULL) {
    return 1;
  }
  /* ".", "/.", ... alternating, so the path is "./././." and always resolves to the directory */
  for (i = 0; i <= (size_t)plen; i++) {
    buf[i] = (i % 2 == 0) ? '.' : '/';
  }
  buf[plen - 1] = '\0';
  ok_rc = stat(buf, &sb);
  buf[plen - 1] = (((size_t)plen - 1) % 2 == 0) ? '.' : '/';
  buf[plen] = '\0';
  over_rc = stat(buf, &sb);
  over_errno = errno;
  printf("PATH_MAX=%ld\nat_limit_minus_1=%s\nat_limit=%s\n", plen, ok_rc == 0 ? "ok" : "fail",
         over_rc == 0 ? "ok" : errno_name(over_errno));
  free(buf);
  return 0;
}

static int mode_namelen(const char *dir) {
  long nmax = pathconf(dir, _PC_NAME_MAX);
  char *name;
  int fd;
  int over_errno = 0;
  const char *at_result;
  if (nmax < 1 || chdir(dir) != 0) {
    return 1;
  }
  name = malloc((size_t)nmax + 2);
  if (name == NULL) {
    return 1;
  }
  memset(name, 'a', (size_t)nmax + 1);
  name[nmax] = '\0';
  fd = open(name, O_CREAT | O_EXCL | O_WRONLY, 0600);
  if (fd >= 0) {
    at_result = "ok";
    if (close(fd) != 0 || unlink(name) != 0) {
      at_result = "cleanup-failed";
    }
  } else {
    at_result = errno_name(errno);
  }
  name[nmax] = 'a';
  name[nmax + 1] = '\0';
  fd = open(name, O_CREAT | O_EXCL | O_WRONLY, 0600);
  if (fd >= 0) {
    over_errno = -1;
    if (close(fd) != 0 || unlink(name) != 0) {
      over_errno = -2;
    }
  } else {
    over_errno = errno;
  }
  printf("NAME_MAX=%ld\nat_limit=%s\nover_limit=%s\n", nmax, at_result,
         over_errno < 0 ? "created" : errno_name(over_errno));
  free(name);
  return 0;
}

int main(int argc, char **argv) {
  const char *mode = argc > 1 ? argv[1] : "";
  size_t i;
  int sig;

  if (strcmp(mode, "signals") == 0) {
    for (i = 0; i < sizeof sig_table / sizeof sig_table[0]; i++) {
      printf("%s=%d\n", sig_table[i].name, sig_table[i].num);
    }
    printf("NSIG=%d\n", NSIG);
#ifdef SIGRTMIN
    printf("SIGRTMIN=%d\nSIGRTMAX=%d\n", (int)SIGRTMIN, (int)SIGRTMAX);
#else
    printf("SIGRTMIN=none\nSIGRTMAX=none\n");
#endif
    return 0;
  }
  if (strcmp(mode, "signum") == 0 && argc > 2) {
    sig = sig_by_name(argv[2]);
    if (sig < 0) {
      return 2;
    }
    printf("%d\n", sig);
    return 0;
  }
  if (strcmp(mode, "exit") == 0 && argc > 2) {
    _exit((int)strtol(argv[2], NULL, 10));
  }
  if (strcmp(mode, "selfkill") == 0 && argc > 2) {
    sig = sig_by_name(argv[2]);
    if (sig < 0 || prepare_victim(sig) != 0) {
      return 98;
    }
    raise(sig);
    return 99; /* reached only if the signal did not end the process */
  }
  if (strcmp(mode, "wstatus") == 0) {
    return mode_wstatus(argc, argv);
  }
  if (strcmp(mode, "catch") == 0 && argc > 2) {
    struct sigaction sa;
    sig = sig_by_name(argv[2]);
    if (sig < 0) {
      return 2;
    }
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = SIG_IGN;
    sigemptyset(&sa.sa_mask);
    if (sigaction(sig, &sa, NULL) == 0) {
      printf("%s=ok\n", argv[2]);
    } else {
      printf("%s=%s\n", argv[2], errno_name(errno));
    }
    return 0;
  }
  if (strcmp(mode, "limits") == 0 && argc > 2) {
    return mode_limits(argv[2]);
  }
  if (strcmp(mode, "rlimit-nofile") == 0) {
    struct rlimit rl;
    if (getrlimit(RLIMIT_NOFILE, &rl) != 0) {
      return 1;
    }
    print_rlim(rl.rlim_cur);
    printf(" ");
    print_rlim(rl.rlim_max);
    printf("\n");
    return 0;
  }
  if (strcmp(mode, "pathlen") == 0 && argc > 2) {
    return mode_pathlen(argv[2]);
  }
  if (strcmp(mode, "namelen") == 0 && argc > 2) {
    return mode_namelen(argv[2]);
  }
  fprintf(stderr, "usage: limits_probe MODE [ARG...]\n");
  return 2;
}
