/* pipeprobe: one probe per claim the note makes about pipe(2) itself.
 * Usage: pipeprobe capacity | ends | eof | sigpipe | epipe
 * Every line printed is computed from a system call result, never a constant.
 */
/* glibc and musl declare F_GETPIPE_SZ only with _GNU_SOURCE; macOS ignores the macro. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

static int open_pipe(int fd[2]) {
  if (pipe(fd) < 0) {
    perror("pipe");
    return -1;
  }
  return 0;
}

/* Fill a pipe with 4096-byte writes until a nonblocking write fails with EAGAIN. */
static int capacity(void) {
  int fd[2];
  char block[4096];
  long total = 0;
  memset(block, 'x', sizeof block);
  if (open_pipe(fd) < 0)
    return 1;
  if (fcntl(fd[1], F_SETFL, fcntl(fd[1], F_GETFL) | O_NONBLOCK) < 0) {
    perror("fcntl");
    return 1;
  }
  for (;;) {
    ssize_t n = write(fd[1], block, sizeof block);
    if (n < 0) {
      if (errno == EAGAIN || errno == EWOULDBLOCK)
        break;
      perror("write");
      return 1;
    }
    total += n;
  }
  printf("filled=%ld\n", total);
#ifdef F_GETPIPE_SZ
  printf("F_GETPIPE_SZ=%d\n", fcntl(fd[1], F_GETPIPE_SZ));
#else
  printf("F_GETPIPE_SZ=unsupported\n");
#endif
  return 0;
}

/* pipe(2) returns two descriptors; try the wrong direction on each. */
static int ends(void) {
  int fd[2];
  char c = 'x';
  ssize_t w, r;
  if (open_pipe(fd) < 0)
    return 1;
  errno = 0;
  w = write(fd[0], &c, 1);
  printf("write-on-read-end=%ld errno=%d\n", (long)w, w < 0 ? errno : 0);
  if (fcntl(fd[0], F_SETFL, fcntl(fd[0], F_GETFL) | O_NONBLOCK) < 0) {
    perror("fcntl");
    return 1;
  }
  errno = 0;
  r = read(fd[0], &c, 1);
  printf("read-after-that=%ld errno=%d\n", (long)r, r < 0 ? errno : 0);
  return 0;
}

/* poll the read end with a 1000 ms timeout while a write descriptor is still open, then close it. */
static int eof(void) {
  int fd[2];
  struct pollfd p;
  char c;
  ssize_t n;
  int ready;
  if (open_pipe(fd) < 0)
    return 1;
  p.fd = fd[0];
  p.events = POLLIN;
  p.revents = 0;
  ready = poll(&p, 1, 1000);
  printf("writer-open: poll=%d\n", ready);
  close(fd[1]);
  p.revents = 0;
  ready = poll(&p, 1, 5000);
  printf("writer-closed: poll=%d\n", ready);
  n = read(fd[0], &c, 1);
  printf("read=%ld\n", (long)n);
  return 0;
}

/* The read end is closed before fork, so no process holds it when the child writes;
 * closing it in the parent after fork would race the child's write. */
static int child_write(int ignore_sigpipe) {
  int fd[2], status;
  pid_t pid;
  if (open_pipe(fd) < 0)
    return 1;
  close(fd[0]);
  pid = fork();
  if (pid < 0) {
    perror("fork");
    return 1;
  }
  if (pid == 0) {
    char c = 'x';
    ssize_t w;
    if (ignore_sigpipe)
      signal(SIGPIPE, SIG_IGN);
    errno = 0;
    w = write(fd[1], &c, 1);
    printf("write=%ld errno=%d\n", (long)w, w < 0 ? errno : 0);
    fflush(stdout);
    _exit(w < 0 ? 2 : 0);
  }
  close(fd[1]);
  if (waitpid(pid, &status, 0) < 0) {
    perror("waitpid");
    return 1;
  }
  if (WIFSIGNALED(status))
    printf("child killed by signal %d\n", WTERMSIG(status));
  else
    printf("child exited %d\n", WEXITSTATUS(status));
  return 0;
}

int main(int argc, char **argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: pipeprobe capacity|ends|eof|sigpipe|epipe\n");
    return 64;
  }
  if (strcmp(argv[1], "capacity") == 0)
    return capacity();
  if (strcmp(argv[1], "ends") == 0)
    return ends();
  if (strcmp(argv[1], "eof") == 0)
    return eof();
  if (strcmp(argv[1], "sigpipe") == 0)
    return child_write(0);
  if (strcmp(argv[1], "epipe") == 0)
    return child_write(1);
  fprintf(stderr, "pipeprobe: unknown mode %s\n", argv[1]);
  return 64;
}
