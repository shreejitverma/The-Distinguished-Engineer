/* ttyrun: run COMMAND with stdin, stdout and stderr on a fresh pseudo-terminal and copy everything
 * it writes to our stdout, so a lab can compare what a command prints on a terminal and on a pipe.
 * Usage: ttyrun COMMAND [ARG...]
 * The terminal is 24 rows by 80 columns; the child is a session leader without a controlling terminal.
 * Exit status: the command's; 128+N if it died of signal N; 124 after a 20 second timeout;
 * 2 for a usage error; 125 when the pseudo-terminal could not be set up.
 * Output is raw terminal output: the line discipline turns each newline into a carriage return and newline.
 */
#define _XOPEN_SOURCE 700
#define _DEFAULT_SOURCE 1
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define TIMEOUT_SECONDS 20

static int write_all(int fd, const char *buf, size_t len)
{
  while (len > 0) {
    ssize_t n = write(fd, buf, len);
    if (n < 0) {
      if (errno == EINTR)
        continue;
      return -1;
    }
    buf += n;
    len -= (size_t)n;
  }
  return 0;
}

/* wait_readable: 1 when fd has data (or hang-up), 0 on timeout, -1 on error. */
static int wait_readable(int fd, long usec)
{
  fd_set rfds;
  struct timeval tv;
  FD_ZERO(&rfds);
  FD_SET(fd, &rfds);
  tv.tv_sec = usec / 1000000L;
  tv.tv_usec = usec % 1000000L;
  int r = select(fd + 1, &rfds, NULL, NULL, &tv);
  if (r < 0)
    return errno == EINTR ? 0 : -1;
  return r > 0;
}

/* copy_some: move one read's worth of master output to stdout; 0 at end of output, -1 on error. */
static int copy_some(int master)
{
  char buf[4096];
  ssize_t n = read(master, buf, sizeof buf);
  if (n > 0)
    return write_all(STDOUT_FILENO, buf, (size_t)n) < 0 ? -1 : 1;
  if (n < 0 && errno == EINTR)
    return 1;
  return 0;
}

int main(int argc, char **argv)
{
  if (argc < 2) {
    fputs("usage: ttyrun COMMAND [ARG...]\n", stderr);
    return 2;
  }
  int master = posix_openpt(O_RDWR | O_NOCTTY);
  if (master < 0 || grantpt(master) < 0 || unlockpt(master) < 0) {
    perror("ttyrun: pseudo-terminal");
    return 125;
  }
  const char *slave_name = ptsname(master);
  if (slave_name == NULL) {
    perror("ttyrun: ptsname");
    return 125;
  }
  int slave = open(slave_name, O_RDWR | O_NOCTTY);
  if (slave < 0) {
    perror("ttyrun: open slave");
    return 125;
  }
  struct winsize ws;
  memset(&ws, 0, sizeof ws);
  ws.ws_row = 24;
  ws.ws_col = 80;
  if (ioctl(slave, TIOCSWINSZ, &ws) < 0) {
    perror("ttyrun: TIOCSWINSZ");
    return 125;
  }
  pid_t pid = fork();
  if (pid < 0) {
    perror("ttyrun: fork");
    return 125;
  }
  if (pid == 0) {
    close(master);
    if (setsid() < 0 || dup2(slave, 0) < 0 || dup2(slave, 1) < 0 || dup2(slave, 2) < 0)
      _exit(125);
    if (slave > 2)
      close(slave);
    execvp(argv[1], argv + 1);
    _exit(127);
  }

  /* Keep our slave descriptor open while the child runs, so the master never reports end of file early. */
  time_t deadline = time(NULL) + TIMEOUT_SECONDS;
  int status = 0;
  int timed_out = 0;
  for (;;) {
    int ready = wait_readable(master, 100000L);
    if (ready > 0 && copy_some(master) < 0) {
      perror("ttyrun: copy");
      kill(-pid, SIGKILL);
    }
    if (waitpid(pid, &status, WNOHANG) == pid)
      break;
    if (time(NULL) >= deadline) {
      kill(-pid, SIGKILL);
      if (waitpid(pid, &status, 0) < 0)
        status = 0;
      timed_out = 1;
      break;
    }
  }
  /* Close our slave end, then drain: the master returns what is left, then end of file or EIO. */
  close(slave);
  while (wait_readable(master, 1000000L) > 0) {
    if (copy_some(master) <= 0)
      break;
  }
  if (timed_out)
    return 124;
  if (WIFEXITED(status))
    return WEXITSTATUS(status);
  if (WIFSIGNALED(status))
    return 128 + WTERMSIG(status);
  return 125;
}
