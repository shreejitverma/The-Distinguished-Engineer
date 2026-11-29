/*
 * probe: one small program per claim in "The UNIX Time-Sharing System" (Ritchie and Thompson),
 * run through the system calls the paper names.
 * Usage: probe MODE [ARG...]; every mode prints one line computed from what the kernel did.
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static const char *errname(int e)
{
  switch (e) {
  case EBADF: return "EBADF";
  case ECHILD: return "ECHILD";
  case EISDIR: return "EISDIR";
  case EPERM: return "EPERM";
  case ESPIPE: return "ESPIPE";
  default: return "other";
  }
}

static int fail(const char *what)
{
  fprintf(stderr, "probe: %s: %s\n", what, strerror(errno));
  return 2;
}

/* 5.1, 6.5: with 0 and 1 closed, open returns 0 then 1; after close(0) it returns 0 again. */
static int mode_lowest(void)
{
  int a, b, c;

  close(0);
  close(1);
  a = open("/dev/null", O_RDONLY);
  b = open("/dev/null", O_RDONLY);
  close(0);
  c = open("/dev/null", O_RDONLY);
  if (dprintf(2, "%d %d %d\n", a, b, c) < 0)
    return 2;
  return 0;
}

/* 5.1: after fork parent and child share the open file and its offset. */
static int mode_fork_share(const char *path)
{
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0666);
  pid_t pid;

  if (fd < 0)
    return fail("open");
  pid = fork();
  if (pid < 0)
    return fail("fork");
  if (pid == 0) {
    if (write(fd, "child\n", 6) != 6)
      _exit(1);
    _exit(0);
  }
  if (waitpid(pid, NULL, 0) != pid)
    return fail("waitpid");
  if (write(fd, "parent\n", 7) != 7)
    return fail("write");
  return 0;
}

/* 5: independent copies of the memory image; the child sees fork return 0. */
static int mode_fork_memory(void)
{
  int x = 1;
  int status;
  pid_t pid = fork();

  if (pid < 0)
    return fail("fork");
  if (pid == 0) {
    x = 2;
    _exit(pid == 0 ? 40 + x : 99);
  }
  if (waitpid(pid, &status, 0) != pid)
    return fail("waitpid");
  printf("x=%d child-status=%d\n", x, WEXITSTATUS(status));
  return 0;
}

/* 5.4, 5.5: wait returns the child's id and status; with no children it is an error. */
static int mode_wait_status(void)
{
  int status;
  pid_t pid = fork();
  pid_t got;

  if (pid < 0)
    return fail("fork");
  if (pid == 0)
    _exit(7);
  got = wait(&status);
  printf("matched=%s status=%d ", got == pid ? "yes" : "no", WEXITSTATUS(status));
  errno = 0;
  got = wait(&status);
  printf("second=%d %s\n", (int)got, errname(errno));
  return 0;
}

/* 5.3: exec keeps open files, including the offset; FD_CLOEXEC (not in the paper) closes one. */
static int mode_exec(const char *self, const char *path, int cloexec)
{
  char num[16];
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0666);

  if (fd < 0)
    return fail("open");
  if (write(fd, "AB", 2) != 2)
    return fail("write");
  if (cloexec && fcntl(fd, F_SETFD, FD_CLOEXEC) < 0)
    return fail("fcntl");
  snprintf(num, sizeof num, "%d", fd);
  execl(self, self, "fdcheck", num, (char *)NULL);
  return fail("execl");
}

static int mode_fdcheck(const char *num)
{
  int fd = atoi(num);

  if (fcntl(fd, F_GETFD) < 0) {
    printf("fd: closed %s\n", errname(errno));
    return 0;
  }
  if (write(fd, "C", 1) != 1)
    return fail("write");
  printf("fd: open\n");
  return 0;
}

/* 5.2, 3.6: a pipe read returns what was written, then zero at end of file. */
static int mode_eof(void)
{
  int p[2];
  char buf[100];
  ssize_t n1, n2;

  if (pipe(p) < 0)
    return fail("pipe");
  if (write(p[1], "abc", 3) != 3)
    return fail("write");
  close(p[1]);
  n1 = read(p[0], buf, sizeof buf);
  n2 = read(p[0], buf, sizeof buf);
  printf("%d %d\n", (int)n1, (int)n2);
  return 0;
}

/* 3.6: lseek moves the pointer from the start, current position or end; offset may be negative. */
static int mode_seek(const char *path)
{
  char buf[4] = "";
  off_t where;
  struct stat st;
  int fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0666);
  int gap = 1;
  char big[32];
  int i;

  if (fd < 0)
    return fail("open");
  if (write(fd, "0123456789", 10) != 10)
    return fail("write");
  where = lseek(fd, -3, SEEK_END);
  if (read(fd, buf, 3) != 3)
    return fail("read");
  printf("%d %s ", (int)where, buf);
  if (lseek(fd, 20, SEEK_SET) != 20 || write(fd, "X", 1) != 1)
    return fail("seek-past-end");
  if (fstat(fd, &st) < 0)
    return fail("fstat");
  if (pread(fd, big, 21, 0) != 21)
    return fail("pread");
  for (i = 10; i < 20; i++)
    if (big[i] != 0)
      gap = 0;
  printf("size=%d zero-gap=%s\n", (int)st.st_size, gap ? "yes" : "no");
  return 0;
}

/* 3.6 says seeks on some devices are ignored; POSIX makes it an error on a pipe. */
static int mode_seek_pipe(void)
{
  int p[2];
  off_t r;

  if (pipe(p) < 0)
    return fail("pipe");
  errno = 0;
  r = lseek(p[0], 0, SEEK_SET);
  printf("%d %s\n", (int)r, errname(errno));
  return 0;
}

static int read_all(const char *path, char *buf, size_t size)
{
  int fd = open(path, O_RDONLY);
  ssize_t n;

  if (fd < 0)
    return -1;
  n = read(fd, buf, size - 1);
  close(fd);
  if (n < 0)
    return -1;
  buf[n] = '\0';
  return 0;
}

/* 3.2, 4: a directory entry is a name and an i-number; the i-node counts its links. */
static int mode_links(const char *path)
{
  char two[1024];
  char data[16];
  struct stat a, b;
  int fd;

  snprintf(two, sizeof two, "%s.2", path);
  fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0666);
  if (fd < 0 || write(fd, "data", 4) != 4)
    return fail("create");
  close(fd);
  if (link(path, two) < 0)
    return fail("link");
  if (stat(path, &a) < 0 || stat(two, &b) < 0)
    return fail("stat");
  printf("nlink=%d same-inode=%s ", (int)a.st_nlink, a.st_ino == b.st_ino ? "yes" : "no");
  if (unlink(path) < 0 || stat(two, &b) < 0)
    return fail("unlink");
  if (read_all(two, data, sizeof data) < 0)
    return fail("read");
  printf("after-unlink nlink=%d read=%s ", (int)b.st_nlink, data);
  fd = open(two, O_RDONLY);
  if (fd < 0 || unlink(two) < 0 || fstat(fd, &b) < 0)
    return fail("last-unlink");
  if (read(fd, data, 4) != 4)
    return fail("read-open");
  data[4] = '\0';
  printf("last-unlink nlink=%d read=%s\n", (int)b.st_nlink, data);
  close(fd);
  return 0;
}

static int same_file(const char *x, const char *y)
{
  struct stat a, b;

  return stat(x, &a) == 0 && stat(y, &b) == 0 && a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

/* 3.2: every directory has "." and ".."; the root's ".." is the root. */
static int mode_dots(const char *dir)
{
  char sub[1024], subdotdot[1024], self[1024];
  DIR *d;
  struct dirent *e;
  int has_dot = 0, has_dotdot = 0;

  snprintf(sub, sizeof sub, "%s/sub", dir);
  snprintf(subdotdot, sizeof subdotdot, "%s/sub/..", dir);
  snprintf(self, sizeof self, "%s/.", dir);
  if (mkdir(sub, 0777) < 0)
    return fail("mkdir");
  d = opendir(dir);
  if (d == NULL)
    return fail("opendir");
  while ((e = readdir(d)) != NULL) {
    if (strcmp(e->d_name, ".") == 0)
      has_dot = 1;
    if (strcmp(e->d_name, "..") == 0)
      has_dotdot = 1;
  }
  closedir(d);
  printf("entries=%s dot-self=%s dotdot-parent=%s root-dotdot-root=%s\n",
         has_dot && has_dotdot ? "yes" : "no", same_file(self, dir) ? "yes" : "no",
         same_file(subdotdot, dir) ? "yes" : "no", same_file("/..", "/") ? "yes" : "no");
  rmdir(sub);
  return 0;
}

/* 3.2 says anyone may read a directory like a file; read(2) on one now fails. */
static int mode_dirread(const char *dir)
{
  char buf[64];
  int fd = open(dir, O_RDONLY);
  ssize_t n;

  if (fd < 0)
    return fail("open");
  errno = 0;
  n = read(fd, buf, sizeof buf);
  printf("open=ok read=%d %s\n", (int)n, errname(errno));
  return 0;
}

/* 3.2: links to directories are not allowed, so the hierarchy stays a rooted tree. */
static int mode_dirlink(const char *dir)
{
  char alias[1024];
  int r;

  snprintf(alias, sizeof alias, "%s.alias", dir);
  errno = 0;
  r = link(dir, alias);
  if (r == 0) {
    unlink(alias);
    printf("link-to-directory=allowed\n");
  } else {
    printf("link-to-directory=refused %s\n", errname(errno));
  }
  return 0;
}

/* 7: whether SIGINT and SIGQUIT are ignored here, which is how a shell shields an asynchronous command. */
static int mode_sigdisp(void)
{
  struct sigaction i, q;

  if (sigaction(SIGINT, NULL, &i) < 0 || sigaction(SIGQUIT, NULL, &q) < 0)
    return fail("sigaction");
  printf("int=%s quit=%s\n", i.sa_handler == SIG_IGN ? "ignored" : "default",
         q.sa_handler == SIG_IGN ? "ignored" : "default");
  return 0;
}

int main(int argc, char **argv)
{
  const char *mode = argc > 1 ? argv[1] : "";
  const char *arg = argc > 2 ? argv[2] : "";

  alarm(30);
  if (strcmp(mode, "lowest") == 0)
    return mode_lowest();
  if (strcmp(mode, "fork-share") == 0)
    return mode_fork_share(arg);
  if (strcmp(mode, "fork-memory") == 0)
    return mode_fork_memory();
  if (strcmp(mode, "wait-status") == 0)
    return mode_wait_status();
  if (strcmp(mode, "exec-inherit") == 0)
    return mode_exec(argv[0], arg, 0);
  if (strcmp(mode, "exec-cloexec") == 0)
    return mode_exec(argv[0], arg, 1);
  if (strcmp(mode, "fdcheck") == 0)
    return mode_fdcheck(arg);
  if (strcmp(mode, "eof") == 0)
    return mode_eof();
  if (strcmp(mode, "seek") == 0)
    return mode_seek(arg);
  if (strcmp(mode, "seek-pipe") == 0)
    return mode_seek_pipe();
  if (strcmp(mode, "links") == 0)
    return mode_links(arg);
  if (strcmp(mode, "dots") == 0)
    return mode_dots(arg);
  if (strcmp(mode, "dirread") == 0)
    return mode_dirread(arg);
  if (strcmp(mode, "dirlink") == 0)
    return mode_dirlink(arg);
  if (strcmp(mode, "sigdisp") == 0)
    return mode_sigdisp();
  fprintf(stderr, "usage: probe MODE [ARG]\n");
  return 2;
}
