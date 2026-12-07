/* ctty: run COMMAND with a fresh pseudo-terminal as its controlling terminal (/dev/tty)
 * while leaving stdin, stdout, and stderr untouched.
 * Usage: ctty COMMAND [ARG...]
 */
#define _XOPEN_SOURCE 700
#define _DEFAULT_SOURCE 1
#ifdef __APPLE__
#define _DARWIN_C_SOURCE 1
#endif
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv)
{
  if (argc < 2) {
    fputs("usage: ctty COMMAND [ARG...]\n", stderr);
    return 2;
  }
  int master = posix_openpt(O_RDWR | O_NOCTTY);
  if (master < 0 || grantpt(master) < 0 || unlockpt(master) < 0) {
    perror("ctty: pseudo-terminal");
    return 125;
  }
  const char *slave_name = ptsname(master);
  if (slave_name == NULL) {
    perror("ctty: ptsname");
    return 125;
  }
  int hold_slave = open(slave_name, O_RDWR | O_NOCTTY);
  if (hold_slave < 0) {
    perror("ctty: open slave");
    return 125;
  }
  pid_t pid = fork();
  if (pid < 0) {
    perror("ctty: fork");
    return 125;
  }
  if (pid == 0) {
    close(master);
    close(hold_slave);
    if (setsid() < 0)
      _exit(125);
    int slave = open(slave_name, O_RDWR | O_NOCTTY);
    if (slave < 0)
      _exit(125);
    if (ioctl(slave, TIOCSCTTY, 0) < 0)
      _exit(125);
    close(slave);
    execvp(argv[1], argv + 1);
    _exit(127);
  }
  int status = 0;
  pid_t r;
  do {
    r = waitpid(pid, &status, 0);
  } while (r < 0 && errno == EINTR);
  close(hold_slave);
  close(master);
  if (r != pid)
    return 125;
  if (WIFEXITED(status))
    return WEXITSTATUS(status);
  if (WIFSIGNALED(status))
    return 128 + WTERMSIG(status);
  return 125;
}
