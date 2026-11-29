/*
 * affinity_probe: report and change a task's CPU affinity and scheduling policy.
 *
 * It does what taskset(1) and chrt(1) do, through the raw system calls, so a lab can
 * assert behavior without depending on util-linux, BusyBox, or privileges.
 * The Linux-only calls sit behind __linux__; elsewhere the modes report "unsupported".
 *
 * Modes (every mode is exercised by cpu_affinity.bats):
 *   show                         allowed=N online=M list=L cpu=C policy=P prio=R nice=Z
 *   set-affinity PID WHICH [CMD...]
 *                                WHICH is first, last, empty, or a CPU number;
 *                                prints ok or errno=NAME, then execs CMD when given
 *   set-policy PID POLICY PRIO [CMD...]
 *                                POLICY is other, batch, idle, fifo, or rr
 *   idle-roundtrip               SCHED_IDLE, then back to SCHED_OTHER, in one process
 *   limits                       rtprio=N nice_rlimit=M euid=U (RLIMIT_RTPRIO, RLIMIT_NICE)
 *   prio-range                   sched_get_priority_min/max per policy
 *   thread-scope                 which threads a pid-style affinity call reaches
 *   darwin-affinity              THREAD_AFFINITY_POLICY result on macOS
 */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/types.h>
#include <unistd.h>

#ifdef __linux__
#include <sys/syscall.h>
#endif

#ifdef __APPLE__
#include <mach/mach.h>
#include <mach/thread_policy.h>
#endif

#if defined(__GNUC__)
#define MAYBE_UNUSED __attribute__((unused))
#else
#define MAYBE_UNUSED
#endif

/* errname and policy_from_name are used only by the Linux-only modes. */
MAYBE_UNUSED static const char *errname(int e) {
  static char buf[32];
  switch (e) {
  case EPERM:
    return "EPERM";
  case ESRCH:
    return "ESRCH";
  case EINVAL:
    return "EINVAL";
  case ENOSYS:
    return "ENOSYS";
  case EBUSY:
    return "EBUSY";
  case EFAULT:
    return "EFAULT";
  case ENOMEM:
    return "ENOMEM";
  case EAGAIN:
    return "EAGAIN";
  default:
    snprintf(buf, sizeof buf, "E%d", e);
    return buf;
  }
}

static const char *policy_name(int p) {
  switch (p) {
  case SCHED_OTHER:
    return "other";
  case SCHED_FIFO:
    return "fifo";
  case SCHED_RR:
    return "rr";
#ifdef SCHED_BATCH
  case SCHED_BATCH:
    return "batch";
#endif
#ifdef SCHED_IDLE
  case SCHED_IDLE:
    return "idle";
#endif
  default:
    return "unknown";
  }
}

MAYBE_UNUSED static int policy_from_name(const char *s) {
  if (strcmp(s, "other") == 0)
    return SCHED_OTHER;
  if (strcmp(s, "fifo") == 0)
    return SCHED_FIFO;
  if (strcmp(s, "rr") == 0)
    return SCHED_RR;
#ifdef SCHED_BATCH
  if (strcmp(s, "batch") == 0)
    return SCHED_BATCH;
#endif
#ifdef SCHED_IDLE
  if (strcmp(s, "idle") == 0)
    return SCHED_IDLE;
#endif
  return -1;
}

#ifdef __linux__

/*
 * Raw system calls for the scheduling-policy interface.
 * musl returns ENOSYS from its sched_setscheduler wrapper because the Linux system call does not
 * follow POSIX (util-linux schedutils/chrt.c says so and calls the system call directly), so the
 * lab does the same for the set and get calls instead of depending on the libc.
 */
static int raw_getscheduler(pid_t pid) {
  return (int)syscall(SYS_sched_getscheduler, pid);
}

static int raw_getparam(pid_t pid, struct sched_param *sp) {
  return (int)syscall(SYS_sched_getparam, pid, sp);
}

static int raw_setscheduler(pid_t pid, int policy, const struct sched_param *sp) {
  return (int)syscall(SYS_sched_setscheduler, pid, policy, sp);
}

/*
 * Fetch the affinity mask of PID into a dynamically sized set.
 * The kernel rejects a buffer smaller than its own mask with EINVAL, and glibc's fixed cpu_set_t
 * holds only 1024 CPUs (sched_setaffinity(2)), so grow the buffer until the call is accepted.
 */
static cpu_set_t *get_set(pid_t pid, size_t *size) {
  int nbits;
  for (nbits = 1024; nbits <= (1 << 20); nbits *= 2) {
    cpu_set_t *set = CPU_ALLOC(nbits);
    size_t sz = CPU_ALLOC_SIZE(nbits);
    int e;
    if (set == NULL)
      return NULL;
    CPU_ZERO_S(sz, set);
    if (sched_getaffinity(pid, sz, set) == 0) {
      *size = sz;
      return set;
    }
    e = errno;
    CPU_FREE(set);
    if (e != EINVAL) {
      errno = e;
      return NULL;
    }
  }
  errno = EINVAL;
  return NULL;
}

/* Write set as a kernel-style list ("0-3,8"): every maximal run of two or more CPUs is a-b. */
static void print_list(const cpu_set_t *set, size_t size) {
  size_t nbits = size * 8;
  size_t i = 0;
  int first = 1;
  while (i < nbits) {
    size_t j;
    if (!CPU_ISSET_S(i, size, set)) {
      i++;
      continue;
    }
    j = i;
    while (j + 1 < nbits && CPU_ISSET_S(j + 1, size, set))
      j++;
    if (!first)
      putchar(',');
    first = 0;
    if (j == i)
      printf("%zu", i);
    else
      printf("%zu-%zu", i, j);
    i = j + 1;
  }
  if (first)
    putchar('-');
}

static int first_cpu(const cpu_set_t *set, size_t size) {
  size_t i;
  for (i = 0; i < size * 8; i++)
    if (CPU_ISSET_S(i, size, set))
      return (int)i;
  return -1;
}

static int last_cpu(const cpu_set_t *set, size_t size) {
  size_t i;
  int last = -1;
  for (i = 0; i < size * 8; i++)
    if (CPU_ISSET_S(i, size, set))
      last = (int)i;
  return last;
}

static int allowed_count(pid_t pid) {
  size_t size;
  cpu_set_t *set = get_set(pid, &size);
  int n;
  if (set == NULL)
    return -1;
  n = CPU_COUNT_S(size, set);
  CPU_FREE(set);
  return n;
}

#endif /* __linux__ */

static int cmd_show(void) {
  int policy;
  struct sched_param sp;
  int nice;
  long online = sysconf(_SC_NPROCESSORS_ONLN);
#ifdef __linux__
  size_t size;
  cpu_set_t *set = get_set(0, &size);
  if (set == NULL) {
    fprintf(stderr, "show: sched_getaffinity: %s\n", strerror(errno));
    return 1;
  }
  policy = raw_getscheduler(0);
  if (policy < 0 || raw_getparam(0, &sp) != 0) {
    fprintf(stderr, "show: sched_getscheduler: %s\n", strerror(errno));
    CPU_FREE(set);
    return 1;
  }
  errno = 0;
  nice = getpriority(PRIO_PROCESS, 0);
  /* A reset-on-fork flag would be ORed into the policy; mask it so the name stays readable. */
#ifdef SCHED_RESET_ON_FORK
  policy &= ~SCHED_RESET_ON_FORK;
#endif
  printf("allowed=%d online=%ld list=", CPU_COUNT_S(size, set), online);
  print_list(set, size);
  printf(" cpu=%d policy=%s prio=%d nice=%d\n", sched_getcpu(), policy_name(policy),
         sp.sched_priority, nice);
  CPU_FREE(set);
#else
  /* No affinity API here; the policy comes from the thread, since macOS has no sched_getscheduler. */
  if (pthread_getschedparam(pthread_self(), &policy, &sp) != 0) {
    fprintf(stderr, "show: pthread_getschedparam failed\n");
    return 1;
  }
  errno = 0;
  nice = getpriority(PRIO_PROCESS, 0);
  printf("allowed=n/a online=%ld list=n/a cpu=n/a policy=%s prio=%d nice=%d\n", online,
         policy_name(policy), sp.sched_priority, nice);
#endif
  return 0;
}

static int cmd_set_affinity(int argc, char **argv) {
#ifdef __linux__
  pid_t pid;
  const char *which;
  size_t size;
  cpu_set_t *cur;
  cpu_set_t *want;
  int cpu;
  if (argc < 4) {
    fprintf(stderr, "usage: set-affinity PID first|last|empty|N [CMD...]\n");
    return 2;
  }
  pid = (pid_t)atoi(argv[2]);
  which = argv[3];
  cur = get_set(pid, &size);
  if (cur == NULL) {
    printf("errno=%s\n", errname(errno));
    return 0;
  }
  want = CPU_ALLOC(size * 8);
  if (want == NULL) {
    CPU_FREE(cur);
    return 1;
  }
  CPU_ZERO_S(size, want);
  if (strcmp(which, "empty") == 0) {
    cpu = -1;
  } else if (strcmp(which, "first") == 0) {
    cpu = first_cpu(cur, size);
  } else if (strcmp(which, "last") == 0) {
    cpu = last_cpu(cur, size);
  } else {
    cpu = atoi(which);
  }
  if (cpu >= 0 && (size_t)cpu < size * 8)
    CPU_SET_S((size_t)cpu, size, want);
  if (sched_setaffinity(pid, size, want) != 0) {
    printf("errno=%s\n", errname(errno));
  } else {
    printf("ok\n");
    fflush(stdout);
    if (argc > 4) {
      execvp(argv[4], argv + 4);
      fprintf(stderr, "set-affinity: exec %s: %s\n", argv[4], strerror(errno));
      return 127;
    }
  }
  CPU_FREE(cur);
  CPU_FREE(want);
  return 0;
#else
  (void)argc;
  (void)argv;
  printf("unsupported\n");
  return 0;
#endif
}

static int cmd_set_policy(int argc, char **argv) {
#ifdef __linux__
  pid_t pid;
  int policy;
  struct sched_param sp;
  if (argc < 5) {
    fprintf(stderr, "usage: set-policy PID POLICY PRIO [CMD...]\n");
    return 2;
  }
  pid = (pid_t)atoi(argv[2]);
  policy = policy_from_name(argv[3]);
  if (policy < 0) {
    fprintf(stderr, "set-policy: unknown policy %s\n", argv[3]);
    return 2;
  }
  memset(&sp, 0, sizeof sp);
  sp.sched_priority = atoi(argv[4]);
  if (raw_setscheduler(pid, policy, &sp) != 0) {
    printf("errno=%s\n", errname(errno));
    return 0;
  }
  printf("ok\n");
  fflush(stdout);
  if (argc > 5) {
    execvp(argv[5], argv + 5);
    fprintf(stderr, "set-policy: exec %s: %s\n", argv[5], strerror(errno));
    return 127;
  }
  return 0;
#else
  (void)argc;
  (void)argv;
  printf("unsupported\n");
  return 0;
#endif
}

#ifdef __linux__

/* Format the soft limit of RES, printing "inf" for RLIM_INFINITY so a shell never sees a 2^64-1 operand. */
static int fmt_rlimit(int res, char *buf, size_t len) {
  struct rlimit rl;
  if (getrlimit(res, &rl) != 0) {
    fprintf(stderr, "getrlimit: %s\n", strerror(errno));
    return 1;
  }
  if (rl.rlim_cur == RLIM_INFINITY)
    snprintf(buf, len, "inf");
  else
    snprintf(buf, len, "%llu", (unsigned long long)rl.rlim_cur);
  return 0;
}

#endif

static int cmd_idle_roundtrip(void) {
#if defined(__linux__) && defined(SCHED_IDLE)
  struct sched_param sp;
  char lim[32];
  int to_idle;
  int to_other;
  memset(&sp, 0, sizeof sp);
  if (fmt_rlimit(RLIMIT_NICE, lim, sizeof lim) != 0)
    return 1;
  to_idle = raw_setscheduler(0, SCHED_IDLE, &sp) == 0 ? 0 : errno;
  to_other = raw_setscheduler(0, SCHED_OTHER, &sp) == 0 ? 0 : errno;
  printf("to_idle=%s to_other=%s nice_rlimit=%s euid=%ld\n", to_idle ? errname(to_idle) : "ok",
         to_other ? errname(to_other) : "ok", lim, (long)geteuid());
  return 0;
#else
  printf("unsupported\n");
  return 0;
#endif
}

static int cmd_limits(void) {
#ifdef __linux__
  char rt[32];
  char nice[32];
  if (fmt_rlimit(RLIMIT_RTPRIO, rt, sizeof rt) != 0 || fmt_rlimit(RLIMIT_NICE, nice, sizeof nice) != 0)
    return 1;
  printf("rtprio=%s nice_rlimit=%s euid=%ld\n", rt, nice, (long)geteuid());
#else
  printf("unsupported\n");
#endif
  return 0;
}

static void print_range(const char *name, int policy) {
  printf(" %s=%d/%d", name, sched_get_priority_min(policy), sched_get_priority_max(policy));
}

static int cmd_prio_range(void) {
  printf("range:");
  print_range("fifo", SCHED_FIFO);
  print_range("rr", SCHED_RR);
  print_range("other", SCHED_OTHER);
#ifdef SCHED_BATCH
  print_range("batch", SCHED_BATCH);
#endif
#ifdef SCHED_IDLE
  print_range("idle", SCHED_IDLE);
#endif
  printf("\n");
  return 0;
}

#ifdef __linux__

struct thread_report {
  int pipe_rd; /* the thread blocks on this descriptor until main has pinned itself */
  int count;
};

static void *report_after_gate(void *arg) {
  struct thread_report *r = arg;
  char c;
  if (r->pipe_rd >= 0 && read(r->pipe_rd, &c, 1) != 1)
    r->count = -1;
  else
    r->count = allowed_count(0);
  return NULL;
}

#endif

static int cmd_thread_scope(void) {
#ifdef __linux__
  pthread_t early;
  pthread_t late;
  struct thread_report er = {-1, 0};
  struct thread_report lr = {-1, 0};
  int gate[2];
  size_t size;
  cpu_set_t *cur;
  cpu_set_t *want;
  int before;
  int main_after;
  int cpu;
  if (pipe(gate) != 0)
    return 1;
  er.pipe_rd = gate[0];
  before = allowed_count(0);
  /* The early thread is created while the mask is still wide, and parks on the pipe. */
  if (pthread_create(&early, NULL, report_after_gate, &er) != 0)
    return 1;
  /* Pin the main thread only: a pid-style call with getpid() reaches the thread whose tid is the pid. */
  cur = get_set(0, &size);
  if (cur == NULL)
    return 1;
  want = CPU_ALLOC(size * 8);
  if (want == NULL)
    return 1;
  CPU_ZERO_S(size, want);
  cpu = first_cpu(cur, size);
  CPU_SET_S((size_t)cpu, size, want);
  if (sched_setaffinity(getpid(), size, want) != 0) {
    fprintf(stderr, "thread-scope: sched_setaffinity: %s\n", strerror(errno));
    return 1;
  }
  main_after = allowed_count(0);
  /* The late thread inherits the creating thread's (narrow) mask. */
  if (pthread_create(&late, NULL, report_after_gate, &lr) != 0)
    return 1;
  pthread_join(late, NULL);
  if (write(gate[1], "x", 1) != 1)
    return 1;
  pthread_join(early, NULL);
  printf("before=%d main=%d early=%d late=%d\n", before, main_after, er.count, lr.count);
  CPU_FREE(cur);
  CPU_FREE(want);
  return 0;
#else
  printf("unsupported\n");
  return 0;
#endif
}

static int cmd_darwin_affinity(void) {
#ifdef __APPLE__
  thread_affinity_policy_data_t pol;
  kern_return_t kr;
  const char *name;
  pol.affinity_tag = 1;
  kr = thread_policy_set(mach_thread_self(), THREAD_AFFINITY_POLICY, (thread_policy_t)&pol,
                         THREAD_AFFINITY_POLICY_COUNT);
  switch (kr) {
  case KERN_SUCCESS:
    name = "KERN_SUCCESS";
    break;
  case KERN_INVALID_ARGUMENT:
    name = "KERN_INVALID_ARGUMENT";
    break;
  case KERN_NOT_SUPPORTED:
    name = "KERN_NOT_SUPPORTED";
    break;
  case KERN_INVALID_POLICY:
    name = "KERN_INVALID_POLICY";
    break;
  default:
    name = "KERN_OTHER";
    break;
  }
  printf("thread_policy_set(THREAD_AFFINITY_POLICY)=%d %s\n", (int)kr, name);
#else
  printf("not-darwin\n");
#endif
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: %s MODE [ARG...]\n", argv[0]);
    return 2;
  }
  if (strcmp(argv[1], "show") == 0)
    return cmd_show();
  if (strcmp(argv[1], "set-affinity") == 0)
    return cmd_set_affinity(argc, argv);
  if (strcmp(argv[1], "set-policy") == 0)
    return cmd_set_policy(argc, argv);
  if (strcmp(argv[1], "idle-roundtrip") == 0)
    return cmd_idle_roundtrip();
  if (strcmp(argv[1], "limits") == 0)
    return cmd_limits();
  if (strcmp(argv[1], "prio-range") == 0)
    return cmd_prio_range();
  if (strcmp(argv[1], "thread-scope") == 0)
    return cmd_thread_scope();
  if (strcmp(argv[1], "darwin-affinity") == 0)
    return cmd_darwin_affinity();
  fprintf(stderr, "%s: unknown mode %s\n", argv[0], argv[1]);
  return 2;
}
