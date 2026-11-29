/*
 * attempt: report, by errno name, whether one filesystem, exec, or loopback
 * TCP operation succeeds in the current sandbox.  It does no sandboxing itself.
 *
 *   attempt abi              Landlock ABI of this kernel, or why there is none
 *   attempt read PATH        open(PATH, O_RDONLY) and read one byte
 *   attempt write PATH       open(PATH, O_WRONLY|O_CREAT|O_TRUNC)
 *   attempt unlink PATH      unlink(PATH)
 *   attempt exec PATH [ARG]  execv(PATH, [PATH, ARG...]); only a failure returns
 *   attempt bind             bind a TCP socket to 127.0.0.1 port 0, then listen
 *   attempt connect          bind, listen, then connect() to that listener
 *
 * Output is one line, "OP [ARG]: ok" or "OP [ARG]: FAIL ERRNAME"; exit status 0 or 1.
 */
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/syscall.h>
#endif

static const char *errname(int e) {
  switch (e) {
#define E(x) \
  case x:    \
    return #x
    E(EACCES);
    E(EPERM);
    E(ENOENT);
    E(EEXIST);
    E(EXDEV);
    E(EROFS);
    E(E2BIG);
    E(ENOSYS);
    E(EOPNOTSUPP);
    E(EINVAL);
    E(ECONNREFUSED);
    E(EADDRINUSE);
#undef E
  default:
    return "EOTHER";
  }
}

static int fail(const char *op, const char *arg, int e) {
  if (arg)
    printf("%s %s: FAIL %s\n", op, arg, errname(e));
  else
    printf("%s: FAIL %s\n", op, errname(e));
  return 1;
}

static int succeed(const char *op, const char *arg) {
  if (arg)
    printf("%s %s: ok\n", op, arg);
  else
    printf("%s: ok\n", op);
  return 0;
}

static int do_abi(void) {
#if defined(__linux__) && defined(SYS_landlock_create_ruleset)
  long abi = syscall(SYS_landlock_create_ruleset, NULL, 0, 1U /* LANDLOCK_CREATE_RULESET_VERSION */);
  if (abi < 0) {
    printf("abi=none %s\n", errname(errno));
    return 0;
  }
  printf("abi=%ld\n", abi);
  return 0;
#elif defined(__linux__)
  printf("abi=none ENOSYS\n");
  return 0;
#else
  printf("abi=none not-linux\n");
  return 0;
#endif
}

static int do_read(const char *path) {
  char c;
  int fd = open(path, O_RDONLY);
  if (fd < 0)
    return fail("read", path, errno);
  if (read(fd, &c, 1) < 0) {
    int e = errno;
    close(fd);
    return fail("read", path, e);
  }
  close(fd);
  return succeed("read", path);
}

static int do_write(const char *path) {
  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0)
    return fail("write", path, errno);
  close(fd);
  return succeed("write", path);
}

static int do_unlink(const char *path) {
  if (unlink(path) < 0)
    return fail("unlink", path, errno);
  return succeed("unlink", path);
}

static int do_exec(char **argv) {
  execv(argv[0], argv);
  return fail("exec", argv[0], errno);
}

static int do_tcp(int want_connect) {
  struct sockaddr_in a;
  socklen_t len = sizeof a;
  int s = socket(AF_INET, SOCK_STREAM, 0);
  if (s < 0)
    return fail(want_connect ? "connect" : "bind", "socket", errno);
  memset(&a, 0, sizeof a);
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (bind(s, (struct sockaddr *)&a, sizeof a) < 0)
    return fail("bind", NULL, errno);
  if (listen(s, 1) < 0)
    return fail("listen", NULL, errno);
  if (!want_connect)
    return succeed("bind", NULL);
  if (getsockname(s, (struct sockaddr *)&a, &len) < 0)
    return fail("getsockname", NULL, errno);
  {
    int c = socket(AF_INET, SOCK_STREAM, 0);
    if (c < 0)
      return fail("connect", "socket", errno);
    if (connect(c, (struct sockaddr *)&a, sizeof a) < 0)
      return fail("connect", NULL, errno);
  }
  return succeed("connect", NULL);
}

int main(int argc, char **argv) {
  if (argc >= 2 && strcmp(argv[1], "abi") == 0)
    return do_abi();
  if (argc == 3 && strcmp(argv[1], "read") == 0)
    return do_read(argv[2]);
  if (argc == 3 && strcmp(argv[1], "write") == 0)
    return do_write(argv[2]);
  if (argc == 3 && strcmp(argv[1], "unlink") == 0)
    return do_unlink(argv[2]);
  if (argc >= 3 && strcmp(argv[1], "exec") == 0)
    return do_exec(argv + 2);
  if (argc == 2 && strcmp(argv[1], "bind") == 0)
    return do_tcp(0);
  if (argc == 2 && strcmp(argv[1], "connect") == 0)
    return do_tcp(1);
  fprintf(stderr, "usage: attempt abi|read P|write P|unlink P|exec P [A...]|bind|connect\n");
  return 2;
}
