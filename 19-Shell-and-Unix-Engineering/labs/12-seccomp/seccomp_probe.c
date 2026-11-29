/*
 * seccomp_probe.c - Linux-only probe for the seccomp lab.
 *
 * Every mode installs a classic-BPF seccomp filter on itself (or on a child)
 * and prints what the kernel did, so the lab can assert the documented
 * semantics of seccomp(2).  The probe is a demonstration, not a sandbox: its
 * filters are deny-lists on one or two system calls, and the x86-64 ones do
 * not mask __X32_SYSCALL_BIT.
 *
 * Build: cc -O1 -Wall -Wextra -pthread -o seccomp_probe seccomp_probe.c
 *
 * Supported architectures: x86-64 and aarch64 (both little-endian LP64).
 * Every mode arms alarm(30) so a hung probe dies instead of blocking a suite.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <grp.h>
#include <pthread.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>

#if defined(__x86_64__)
#define PROBE_ARCH AUDIT_ARCH_X86_64
#elif defined(__aarch64__)
#define PROBE_ARCH AUDIT_ARCH_AARCH64
#else
#error "seccomp_probe.c supports x86-64 and aarch64 only"
#endif

#ifndef SYS_SECCOMP
#define SYS_SECCOMP 1
#endif

#define ARRAY_LEN(a) (sizeof(a) / sizeof((a)[0]))
#define MAX_PROG 4097
#define ERRNO_ACTION(e) (SECCOMP_RET_ERRNO | ((unsigned int)(e) & SECCOMP_RET_DATA))

_Static_assert(sizeof(void *) == 8, "the siginfo mirror below assumes LP64");

/* Mirror of the first 32 bytes of the kernel's siginfo for a SIGSYS (LP64). */
struct kernel_sigsys {
  int signo;
  int err;
  int code;
  int pad;
  void *call_addr;
  int syscall;
  unsigned int arch;
};

/* The pid, read before any filter exists: getpid is the call the filters deny. */
static pid_t g_pid;

static void die(const char *what)
{
  perror(what);
  exit(2);
}

static long sys_seccomp(unsigned int op, unsigned int flags, void *args)
{
  return syscall(SYS_seccomp, op, flags, args);
}

static long install(struct sock_filter *insns, size_t n, unsigned int flags)
{
  struct sock_fprog prog = {.len = (unsigned short)n, .filter = insns};
  return sys_seccomp(SECCOMP_SET_MODE_FILTER, flags, &prog);
}

static void set_nnp(void)
{
  if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0)
    die("PR_SET_NO_NEW_PRIVS");
}

static void no_core(void)
{
  struct rlimit rl = {0, 0};
  if (setrlimit(RLIMIT_CORE, &rl) != 0)
    die("setrlimit");
}

static void drop_root(void)
{
  if (geteuid() != 0)
    return;
  if (setgroups(0, NULL) != 0 || setgid(65534) != 0 || setuid(65534) != 0)
    die("drop root");
  if (geteuid() == 0)
    die("still root");
}

/*
 * Deny-list filter: KILL_PROCESS on a foreign architecture, `action` for each
 * listed syscall number, ALLOW for everything else.  Returns the length.
 */
static size_t build_filter(struct sock_filter *f, const unsigned int *nrs, size_t n,
                           unsigned int action)
{
  size_t p = 0, i;
  f[p++] = (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS,
                                        offsetof(struct seccomp_data, arch));
  f[p++] = (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, PROBE_ARCH, 1, 0);
  f[p++] = (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS);
  f[p++] = (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS,
                                        offsetof(struct seccomp_data, nr));
  for (i = 0; i < n; i++)
    f[p++] = (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, nrs[i],
                                          (unsigned char)(n - i), 0);
  f[p++] = (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW);
  f[p++] = (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, action);
  return p;
}

static void install_for_getpid(unsigned int action, unsigned int flags)
{
  struct sock_filter f[16];
  unsigned int nrs[1] = {SYS_getpid};
  size_t n = build_filter(f, nrs, 1, action);
  if (install(f, n, flags) < 0)
    die("seccomp");
}

static void install_allow_all(void)
{
  struct sock_filter f[16];
  size_t n = build_filter(f, NULL, 0, SECCOMP_RET_ALLOW);
  if (install(f, n, 0) < 0)
    die("seccomp");
}

static const char *signame(int sig)
{
  static char buf[16];
  if (sig == SIGSYS)
    return "SIGSYS";
  if (sig == SIGKILL)
    return "SIGKILL";
  snprintf(buf, sizeof buf, "%d", sig);
  return buf;
}

/* Format the outcome of a getpid-style call: allowed, denied with errno, or a raw value. */
static void fmt_call(long rc, int err, char *buf, size_t sz)
{
  if (rc == -1)
    snprintf(buf, sz, "denied errno=%d", err);
  else if (rc == (long)g_pid)
    snprintf(buf, sz, "allowed");
  else
    snprintf(buf, sz, "rc=%ld", rc);
}

static void print_getpid(const char *label)
{
  char buf[64];
  long rc;
  int err;
  errno = 0;
  rc = syscall(SYS_getpid);
  err = errno;
  fmt_call(rc, err, buf, sizeof buf);
  printf("%s: %s\n", label, buf);
}

/* Read one "Key:\tvalue" field of /proc/self/status; "n/a" when the key is absent. */
static void status_field(const char *key, char *out, size_t sz)
{
  FILE *fp = fopen("/proc/self/status", "r");
  char *line = NULL;
  size_t cap = 0;
  size_t klen = strlen(key);
  snprintf(out, sz, "n/a");
  if (fp == NULL)
    return;
  while (getline(&line, &cap, fp) > 0) {
    if (strncmp(line, key, klen) == 0) {
      const char *v = line + klen;
      size_t len;
      while (*v == ' ' || *v == '\t')
        v++;
      len = strcspn(v, "\n");
      if (len >= sz)
        len = sz - 1;
      memcpy(out, v, len);
      out[len] = '\0';
      break;
    }
  }
  free(line);
  fclose(fp);
}

static int reap(pid_t pid, const char *label)
{
  int st;
  if (waitpid(pid, &st, 0) != pid)
    die("waitpid");
  if (WIFSIGNALED(st))
    printf("%s: terminated_by_signal=%s\n", label, signame(WTERMSIG(st)));
  else
    printf("%s: exited=%d\n", label, WEXITSTATUS(st));
  return st;
}

/* ---- modes ------------------------------------------------------------ */

static int mode_nnp_required(void)
{
  struct sock_filter f[16];
  size_t n;
  long rc;
  int err;
  printf("nnp_initial=%d\n", prctl(PR_GET_NO_NEW_PRIVS, 0, 0, 0, 0));
  drop_root();
  n = build_filter(f, NULL, 0, SECCOMP_RET_ALLOW);
  rc = install(f, n, 0);
  err = errno;
  printf("without_nnp: rc=%ld errno=%d\n", rc, rc < 0 ? err : 0);
  set_nnp();
  rc = install(f, n, 0);
  err = errno;
  printf("with_nnp: rc=%ld errno=%d\n", rc, rc < 0 ? err : 0);
  return 0;
}

static int mode_errno(const char *arg)
{
  unsigned long data = strtoul(arg, NULL, 0);
  set_nnp();
  install_for_getpid(SECCOMP_RET_ERRNO | (unsigned int)(data & 0xffff), 0);
  print_getpid("after");
  return 0;
}

static int mode_kill(unsigned int action, const char *label)
{
  pid_t pid;
  fflush(stdout);
  pid = fork();
  if (pid < 0)
    die("fork");
  if (pid == 0) {
    no_core();
    set_nnp();
    install_for_getpid(action, 0);
    (void)syscall(SYS_getpid);
    _exit(99); /* only reached if the filter failed to stop the call */
  }
  reap(pid, label);
  return 0;
}

static volatile unsigned long g_hit, g_code, g_errno, g_syscall, g_arch;

static void on_sigsys(int sig, siginfo_t *info, void *uc)
{
  struct kernel_sigsys k;
  (void)sig;
  (void)uc;
  memcpy(&k, info, sizeof k);
  g_code = (unsigned long)k.code;
  g_errno = (unsigned long)k.err;
  g_syscall = (unsigned long)k.syscall;
  g_arch = (unsigned long)k.arch;
  g_hit = 1;
}

static int mode_trap(void)
{
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_sigsys;
  sa.sa_flags = SA_SIGINFO;
  sigemptyset(&sa.sa_mask);
  if (sigaction(SIGSYS, &sa, NULL) != 0)
    die("sigaction");
  set_nnp();
  install_for_getpid(SECCOMP_RET_TRAP | 42, 0);
  (void)syscall(SYS_getpid);
  printf("trap_hit=%lu\n", g_hit);
  printf("si_code_is_SYS_SECCOMP=%d\n", g_code == (unsigned long)SYS_SECCOMP);
  printf("si_errno=%lu\n", g_errno);
  printf("si_syscall_is_getpid=%d\n", g_syscall == (unsigned long)SYS_getpid);
  printf("si_arch_is_native=%d\n", g_arch == (unsigned long)PROBE_ARCH);
  return 0;
}

static int mode_precedence(void)
{
  set_nnp();
  install_for_getpid(ERRNO_ACTION(1), 0);
  print_getpid("older_errno_1");
  install_allow_all();
  print_getpid("plus_newer_allow_all");
  install_for_getpid(ERRNO_ACTION(13), 0);
  print_getpid("plus_newer_errno_13");
  return 0;
}

static int mode_call_getpid(const char *label)
{
  print_getpid(label);
  return 0;
}

static int mode_inherit(void)
{
  pid_t a, b;
  set_nnp();
  install_for_getpid(ERRNO_ACTION(1), 0);
  print_getpid("parent");
  fflush(stdout);
  a = fork();
  if (a < 0)
    die("fork");
  if (a == 0) {
    print_getpid("fork_child");
    _exit(0);
  }
  reap(a, "fork_child_reaped");
  fflush(stdout);
  b = fork();
  if (b < 0)
    die("fork");
  if (b == 0) {
    char *args[] = {"seccomp_probe", "call-getpid", "exec_child", NULL};
    execv("/proc/self/exe", args);
    die("execv");
  }
  reap(b, "exec_child_reaped");
  return 0;
}

static int mode_run_deny_mkdir(char **cmd)
{
  struct sock_filter f[16];
  unsigned int nrs[2];
  size_t cnt = 0, n;
  nrs[cnt++] = SYS_mkdirat;
#ifdef SYS_mkdir
  nrs[cnt++] = SYS_mkdir;
#endif
  set_nnp();
  n = build_filter(f, nrs, cnt, ERRNO_ACTION(1));
  if (install(f, n, 0) < 0)
    die("seccomp");
  execvp(cmd[0], cmd);
  perror("execvp");
  return 127;
}

static int mode_status(void)
{
  char s0[32], f0[32], n0[32], s1[32], f1[32], n1[32];
  status_field("Seccomp:", s0, sizeof s0);
  status_field("Seccomp_filters:", f0, sizeof f0);
  status_field("NoNewPrivs:", n0, sizeof n0);
  printf("before: seccomp=%s filters=%s nnp=%s\n", s0, f0, n0);
  set_nnp();
  install_allow_all();
  status_field("Seccomp:", s1, sizeof s1);
  status_field("Seccomp_filters:", f1, sizeof f1);
  status_field("NoNewPrivs:", n1, sizeof n1);
  printf("after: seccomp=%s filters=%s nnp=%s prctl_get=%d\n", s1, f1, n1,
         prctl(PR_GET_SECCOMP));
  if (strcmp(f0, "n/a") == 0 || strcmp(f1, "n/a") == 0)
    printf("filters_delta=n/a\n");
  else
    printf("filters_delta=%ld\n", strtol(f1, NULL, 10) - strtol(f0, NULL, 10));
  return 0;
}

static struct sock_filter g_big[MAX_PROG];

/* A straight-line program of `len` instructions: len-1 loads of nr, then RET ALLOW. */
static void fill_big(size_t len)
{
  size_t i;
  for (i = 0; i + 1 < len; i++)
    g_big[i] = (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS,
                                            offsetof(struct seccomp_data, nr));
  g_big[len - 1] = (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW);
}

static int mode_limits(void)
{
  char mode[32], filters[32];
  long rc;
  int err, count = 0;
  status_field("Seccomp:", mode, sizeof mode);
  status_field("Seccomp_filters:", filters, sizeof filters);
  printf("mode_before=%s existing_filters=%s\n", mode, filters);
  set_nnp();
  fill_big(MAX_PROG);
  rc = install(g_big, 0, 0);
  err = errno;
  printf("len_0: rc=%ld errno=%d\n", rc, rc < 0 ? err : 0);
  rc = install(g_big, MAX_PROG, 0);
  err = errno;
  printf("len_4097: rc=%ld errno=%d\n", rc, rc < 0 ? err : 0);
  fill_big(4096);
  for (;;) {
    rc = install(g_big, 4096, 0);
    err = errno;
    if (rc < 0)
      break;
    if (++count > 64)
      die("limit never reached");
  }
  printf("max_filters_4096=%d fail_errno=%d\n", count, err);
  return 0;
}

static int mode_action_avail(void)
{
  static const struct {
    const char *name;
    unsigned int value;
  } actions[] = {
      {"kill_process", SECCOMP_RET_KILL_PROCESS},
      {"kill_thread", SECCOMP_RET_KILL_THREAD},
      {"trap", SECCOMP_RET_TRAP},
      {"errno", SECCOMP_RET_ERRNO},
      {"user_notif", SECCOMP_RET_USER_NOTIF},
      {"trace", SECCOMP_RET_TRACE},
      {"log", SECCOMP_RET_LOG},
      {"allow", SECCOMP_RET_ALLOW},
      {"unknown", 0x00010000U},
  };
  size_t i;
  for (i = 0; i < ARRAY_LEN(actions); i++) {
    unsigned int v = actions[i].value;
    long rc = sys_seccomp(SECCOMP_GET_ACTION_AVAIL, 0, &v);
    int err = errno;
    if (rc == 0)
      printf("%s=ok\n", actions[i].name);
    else
      printf("%s=errno%d\n", actions[i].name, err);
  }
  return 0;
}

struct worker {
  int wait_fd;
  int calls;
  volatile long rc[2];
  volatile int err[2];
  volatile pid_t tid;
};

static void *worker_main(void *arg)
{
  struct worker *w = arg;
  int i;
  w->tid = (pid_t)syscall(SYS_gettid);
  if (w->wait_fd >= 0) {
    char c;
    if (read(w->wait_fd, &c, 1) != 1)
      return NULL;
  }
  for (i = 0; i < w->calls; i++) {
    errno = 0;
    w->rc[i] = syscall(SYS_getpid);
    w->err[i] = errno;
  }
  return NULL;
}

static void print_worker(const struct worker *w, int i, const char *label)
{
  char buf[64];
  fmt_call(w->rc[i], w->err[i], buf, sizeof buf);
  printf("%s: %s\n", label, buf);
}

static int mode_tsync(const char *arg)
{
  int on = strcmp(arg, "on") == 0;
  int pfd[2];
  pthread_t th;
  struct worker w;
  memset((void *)&w, 0, sizeof w);
  if (pipe(pfd) != 0)
    die("pipe");
  w.wait_fd = pfd[0];
  w.calls = 1;
  if (pthread_create(&th, NULL, worker_main, &w) != 0)
    die("pthread_create");
  set_nnp();
  install_for_getpid(ERRNO_ACTION(1), on ? SECCOMP_FILTER_FLAG_TSYNC : 0);
  if (write(pfd[1], "x", 1) != 1)
    die("write");
  pthread_join(th, NULL);
  printf("tsync=%s\n", on ? "on" : "off");
  print_worker(&w, 0, "preexisting_thread_getpid");
  return 0;
}

static int mode_notif(void)
{
  struct seccomp_notif_sizes sz;
  struct seccomp_notif *req;
  struct seccomp_notif_resp *resp;
  struct sock_filter f[16];
  unsigned int nrs[1] = {SYS_getpid};
  struct worker w;
  pthread_t th;
  size_t n;
  long lfd;
  int i;
  if (sys_seccomp(SECCOMP_GET_NOTIF_SIZES, 0, &sz) != 0)
    die("SECCOMP_GET_NOTIF_SIZES");
  req = calloc(1, sz.seccomp_notif);
  resp = calloc(1, sz.seccomp_notif_resp);
  if (req == NULL || resp == NULL)
    die("calloc");
  printf("sizes_cover_structs=%d\n", (size_t)sz.seccomp_notif >= sizeof *req &&
                                         (size_t)sz.seccomp_notif_resp >= sizeof *resp);
  set_nnp();
  n = build_filter(f, nrs, 1, SECCOMP_RET_USER_NOTIF);
  lfd = install(f, n, SECCOMP_FILTER_FLAG_NEW_LISTENER);
  if (lfd < 0)
    die("seccomp NEW_LISTENER");
  memset((void *)&w, 0, sizeof w);
  w.wait_fd = -1;
  w.calls = 2;
  if (pthread_create(&th, NULL, worker_main, &w) != 0)
    die("pthread_create");
  for (i = 0; i < 2; i++) {
    __u64 id;
    memset(req, 0, sz.seccomp_notif);
    if (ioctl((int)lfd, SECCOMP_IOCTL_NOTIF_RECV, req) != 0)
      die("NOTIF_RECV");
    id = req->id;
    printf("notif%d: nr_is_getpid=%d pid_is_target_tid=%d id_valid=%d\n", i + 1,
           req->data.nr == SYS_getpid, req->pid == (__u32)w.tid,
           ioctl((int)lfd, SECCOMP_IOCTL_NOTIF_ID_VALID, &id) == 0);
    memset(resp, 0, sz.seccomp_notif_resp);
    resp->id = id;
    if (i == 0)
      resp->val = 987654321;
    else
      resp->error = -EPERM;
    if (ioctl((int)lfd, SECCOMP_IOCTL_NOTIF_SEND, resp) != 0)
      die("NOTIF_SEND");
  }
  pthread_join(th, NULL);
  print_worker(&w, 0, "reply1_val_987654321");
  print_worker(&w, 1, "reply2_error_EPERM");
  close((int)lfd);
  free(req);
  free(resp);
  return 0;
}

static int mode_notif_gone(void)
{
  struct sock_filter f[16];
  unsigned int nrs[1] = {SYS_getpid};
  struct worker w;
  pthread_t th;
  size_t n;
  long lfd;
  set_nnp();
  n = build_filter(f, nrs, 1, SECCOMP_RET_USER_NOTIF);
  lfd = install(f, n, SECCOMP_FILTER_FLAG_NEW_LISTENER);
  if (lfd < 0)
    die("seccomp NEW_LISTENER");
  close((int)lfd);
  memset((void *)&w, 0, sizeof w);
  w.wait_fd = -1;
  w.calls = 1;
  if (pthread_create(&th, NULL, worker_main, &w) != 0)
    die("pthread_create");
  pthread_join(th, NULL);
  print_worker(&w, 0, "no_supervisor_getpid");
  return 0;
}

/*
 * Filter on dup(2)'s argument.  check_hi = 1 compares the full 64-bit register
 * (low word, then high word); check_hi = 0 compares the low word only.
 * Offsets assume little-endian: the low word of args[0] comes first.
 */
static size_t build_dup_filter(struct sock_filter *f, unsigned int lo, unsigned int hi,
                               int check_hi)
{
  size_t p = 0, j_nr, j_lo, j_hi = 0, allow;
  f[p++] = (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS,
                                        offsetof(struct seccomp_data, arch));
  f[p++] = (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, PROBE_ARCH, 1, 0);
  f[p++] = (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS);
  f[p++] = (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS,
                                        offsetof(struct seccomp_data, nr));
  j_nr = p;
  f[p++] = (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_dup, 0, 0);
  f[p++] = (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS,
                                        offsetof(struct seccomp_data, args[0]));
  j_lo = p;
  f[p++] = (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, lo, 0, 0);
  if (check_hi) {
    f[p++] = (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS,
                                          offsetof(struct seccomp_data, args[0]) + 4);
    j_hi = p;
    f[p++] = (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, hi, 0, 0);
  }
  f[p++] = (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, ERRNO_ACTION(1));
  allow = p;
  f[p++] = (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW);
  f[j_nr].jf = (unsigned char)(allow - (j_nr + 1));
  f[j_lo].jf = (unsigned char)(allow - (j_lo + 1));
  if (check_hi)
    f[j_hi].jf = (unsigned char)(allow - (j_hi + 1));
  return p;
}

static void print_dup(const char *label, unsigned long long arg)
{
  long rc;
  int err;
  errno = 0;
  rc = syscall(SYS_dup, arg);
  err = errno;
  if (rc >= 0) {
    printf("%s: allowed\n", label);
    if (close((int)rc) != 0)
      die("close");
  } else {
    printf("%s: denied errno=%d\n", label, err);
  }
}

static int mode_arg_trunc(void)
{
  struct sock_filter f[32];
  size_t n;
  set_nnp();
  n = build_dup_filter(f, 1, 0, 1);
  if (install(f, n, 0) < 0)
    die("seccomp");
  print_dup("full64_filter dup(1)", 1ULL);
  print_dup("full64_filter dup(0x100000001)", 0x100000001ULL);
  n = build_dup_filter(f, 1, 0, 0);
  if (install(f, n, 0) < 0)
    die("seccomp");
  print_dup("plus_low32_filter dup(0x100000001)", 0x100000001ULL);
  return 0;
}

static int mode_strict(void)
{
  char mode[32];
  pid_t pid;
  status_field("Seccomp:", mode, sizeof mode);
  printf("mode_before=%s\n", mode);
  fflush(stdout);
  pid = fork();
  if (pid < 0)
    die("fork");
  if (pid == 0) {
    if (sys_seccomp(SECCOMP_SET_MODE_STRICT, 0, NULL) != 0)
      _exit(errno & 0x7f);
    (void)syscall(SYS_getpid); /* not in {read, write, _exit, sigreturn}: SIGKILL */
    _exit(99);
  }
  {
    int st;
    if (waitpid(pid, &st, 0) != pid)
      die("waitpid");
    if (WIFSIGNALED(st))
      printf("strict: terminated_by_signal=%s\n", signame(WTERMSIG(st)));
    else
      printf("strict: set_mode_failed errno=%d\n", WEXITSTATUS(st));
  }
  return 0;
}

static int mode_mode_lock(void)
{
  long rc;
  int err;
  set_nnp();
  install_allow_all();
  rc = sys_seccomp(SECCOMP_SET_MODE_STRICT, 0, NULL);
  err = errno;
  printf("strict_after_filter: rc=%ld errno=%d\n", rc, rc < 0 ? err : 0);
  return 0;
}

static int mode_die_sigsys(void)
{
  no_core();
  set_nnp();
  install_for_getpid(SECCOMP_RET_KILL_PROCESS, 0);
  (void)syscall(SYS_getpid);
  printf("survived\n");
  return 3;
}

int main(int argc, char **argv)
{
  const char *mode = argc > 1 ? argv[1] : "";
  g_pid = getpid();
  setvbuf(stdout, NULL, _IOLBF, 0);
  alarm(30);
  if (strcmp(mode, "nnp-required") == 0)
    return mode_nnp_required();
  if (strcmp(mode, "errno") == 0 && argc == 3)
    return mode_errno(argv[2]);
  if (strcmp(mode, "kill") == 0)
    return mode_kill(SECCOMP_RET_KILL_PROCESS, "kill_process");
  if (strcmp(mode, "unknown-action") == 0)
    return mode_kill(0x00010000U, "unknown_action");
  if (strcmp(mode, "trap") == 0)
    return mode_trap();
  if (strcmp(mode, "precedence") == 0)
    return mode_precedence();
  if (strcmp(mode, "call-getpid") == 0 && argc == 3)
    return mode_call_getpid(argv[2]);
  if (strcmp(mode, "inherit") == 0)
    return mode_inherit();
  if (strcmp(mode, "run-deny-mkdir") == 0 && argc >= 3)
    return mode_run_deny_mkdir(argv + 2);
  if (strcmp(mode, "status") == 0)
    return mode_status();
  if (strcmp(mode, "limits") == 0)
    return mode_limits();
  if (strcmp(mode, "action-avail") == 0)
    return mode_action_avail();
  if (strcmp(mode, "tsync") == 0 && argc == 3)
    return mode_tsync(argv[2]);
  if (strcmp(mode, "notif") == 0)
    return mode_notif();
  if (strcmp(mode, "notif-gone") == 0)
    return mode_notif_gone();
  if (strcmp(mode, "arg-trunc") == 0)
    return mode_arg_trunc();
  if (strcmp(mode, "strict") == 0)
    return mode_strict();
  if (strcmp(mode, "mode-lock") == 0)
    return mode_mode_lock();
  if (strcmp(mode, "die-sigsys") == 0)
    return mode_die_sigsys();
  fprintf(stderr, "usage: seccomp_probe MODE [ARG...]\n");
  return 64;
}
