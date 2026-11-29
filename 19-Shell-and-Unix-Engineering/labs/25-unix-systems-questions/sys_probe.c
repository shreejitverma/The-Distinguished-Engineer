/* sys_probe.c MODE [PATH] - kernel-level probes behind the Unix Systems Questions note.
 * Modes: cow, fork-offset PATH, zombie, emfile, e2big.
 * Every mode prints key=value lines computed from what the kernel returned. */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static void die(const char *what) {
  perror(what);
  exit(2);
}

static void nap(long ms) {
  struct timespec ts;
  ts.tv_sec = ms / 1000;
  ts.tv_nsec = (ms % 1000) * 1000000L;
  nanosleep(&ts, NULL);
}

static int mode_cow(void) {
  static int private_value = 1;
  int *shared = mmap(NULL, sizeof *shared, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0);
  if (shared == MAP_FAILED) die("mmap");
  *shared = 1;
  pid_t pid = fork();
  if (pid < 0) die("fork");
  if (pid == 0) {
    private_value = 2;
    *shared = 2;
    _exit(0);
  }
  int st;
  if (waitpid(pid, &st, 0) < 0) die("waitpid");
  printf("private_after_child_write=%d\n", private_value);
  printf("shared_mapping_after_child_write=%d\n", *shared);
  return 0;
}

/* Read the whole file back through a fresh descriptor. */
static void show(const char *label, const char *path) {
  char buf[64];
  int fd = open(path, O_RDONLY);
  if (fd < 0) die("open for readback");
  ssize_t n = read(fd, buf, sizeof buf - 1);
  if (n < 0) die("read");
  buf[n] = '\0';
  close(fd);
  printf("%s=%s\n", label, buf);
}

static void put(int fd, const char *s) {
  if (write(fd, s, strlen(s)) < 0) die("write");
}

static int mode_fork_offset(const char *path) {
  int st;
  /* Case 1: the descriptor is opened before fork, so parent and child share one open file description. */
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) die("open");
  pid_t pid = fork();
  if (pid < 0) die("fork");
  if (pid == 0) {
    put(fd, "child-");
    _exit(0);
  }
  if (waitpid(pid, &st, 0) < 0) die("waitpid");
  put(fd, "parent");
  close(fd);
  show("shared_description", path);
  /* Case 2: the child opens the path itself, so it gets its own description and its own offset 0. */
  fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) die("open");
  pid = fork();
  if (pid < 0) die("fork");
  if (pid == 0) {
    int own = open(path, O_WRONLY);
    if (own < 0) _exit(3);
    put(own, "child-");
    _exit(0);
  }
  if (waitpid(pid, &st, 0) < 0) die("waitpid");
  put(fd, "par");
  close(fd);
  show("separate_description", path);
  return 0;
}

/* proc_state: process state letter, or 0 when the pid is gone. Linux reads /proc, others use ps. */
static char proc_state(pid_t pid) {
  char cmd[128];
  char line[512];
  char state = 0;
  FILE *f;
  snprintf(cmd, sizeof cmd, "/proc/%ld/stat", (long)pid);
  f = fopen(cmd, "r");
  if (f) {
    if (fgets(line, sizeof line, f)) {
      char *p = strrchr(line, ')');
      if (p && p[1] == ' ') state = p[2];
    }
    fclose(f);
    return state;
  }
  snprintf(cmd, sizeof cmd, "ps -o stat= -p %ld 2>/dev/null", (long)pid);
  f = popen(cmd, "r");
  if (!f) die("popen");
  if (fgets(line, sizeof line, f) && line[0] != '\n') state = line[0];
  pclose(f);
  return state;
}

static int mode_zombie(void) {
  int st;
  pid_t pid = fork();
  if (pid < 0) die("fork");
  if (pid == 0) _exit(7);
  char s = 0;
  for (int i = 0; i < 100; i++) {
    s = proc_state(pid);
    if (s == 'Z') break;
    nap(50);
  }
  printf("state_before_wait=%c\n", s ? s : '-');
  printf("kill0_before_wait=%d\n", kill(pid, 0));
  if (waitpid(pid, &st, 0) < 0) die("waitpid");
  printf("exit_status_from_wait=%d\n", WIFEXITED(st) ? WEXITSTATUS(st) : -1);
  s = proc_state(pid);
  printf("state_after_wait=%c\n", s ? s : '-');
  int rc = kill(pid, 0);
  printf("kill0_after_wait=%d errno=%s\n", rc, errno == ESRCH ? "ESRCH" : "other");
  return 0;
}

static int mode_emfile(void) {
  struct rlimit rl;
  if (getrlimit(RLIMIT_NOFILE, &rl) < 0) die("getrlimit");
  rl.rlim_cur = 16;
  if (setrlimit(RLIMIT_NOFILE, &rl) < 0) die("setrlimit");
  int preopen = 0;
  for (int fd = 0; fd < 16; fd++) {
    if (fcntl(fd, F_GETFD) >= 0) preopen++;
  }
  int opened = 0;
  int err = 0;
  for (;;) {
    int fd = open("/dev/null", O_RDONLY);
    if (fd < 0) {
      err = errno;
      break;
    }
    opened++;
  }
  printf("rlimit_nofile=16\n");
  printf("preopen_plus_opened=%d\n", preopen + opened);
  printf("errno=%s\n", err == EMFILE ? "EMFILE" : "other");
  return 0;
}

static int mode_e2big(void) {
  long limit = sysconf(_SC_ARG_MAX);
  size_t per = 60000;
  /* 16 MiB of pointers to one string: above every known limit (macOS 1 MiB, Linux at most 6 MiB, musl reports only 128 KiB). */
  size_t count = (16u << 20) / per + 1;
  char **argv = calloc(count + 2, sizeof *argv);
  char *blob = malloc(per + 1);
  if (!argv || !blob) die("alloc");
  memset(blob, 'a', per);
  blob[per] = '\0';
  argv[0] = "echo";
  for (size_t i = 1; i <= count; i++) argv[i] = blob;
  pid_t pid = fork();
  if (pid < 0) die("fork");
  if (pid == 0) {
    execv("/bin/echo", argv);
    _exit(errno == E2BIG ? 126 : 127);
  }
  int st;
  if (waitpid(pid, &st, 0) < 0) die("waitpid");
  printf("big_exec_child_status=%d\n", WIFEXITED(st) ? WEXITSTATUS(st) : -1);
  pid = fork();
  if (pid < 0) die("fork");
  if (pid == 0) {
    char *small[] = {"echo", "ok", NULL};
    int out = open("/dev/null", O_WRONLY);
    if (out >= 0 && dup2(out, 1) < 0) _exit(127);
    execv("/bin/echo", small);
    _exit(127);
  }
  if (waitpid(pid, &st, 0) < 0) die("waitpid");
  printf("small_exec_child_status=%d\n", WIFEXITED(st) ? WEXITSTATUS(st) : -1);
  printf("sysconf_arg_max_positive=%s\n", limit > 0 ? "yes" : "no");
  return 0;
}

int main(int argc, char **argv) {
  const char *m = argc > 1 ? argv[1] : "";
  if (strcmp(m, "cow") == 0) return mode_cow();
  if (strcmp(m, "fork-offset") == 0 && argc > 2) return mode_fork_offset(argv[2]);
  if (strcmp(m, "zombie") == 0) return mode_zombie();
  if (strcmp(m, "emfile") == 0) return mode_emfile();
  if (strcmp(m, "e2big") == 0) return mode_e2big();
  fprintf(stderr, "usage: sys_probe MODE [PATH]\n");
  return 2;
}
