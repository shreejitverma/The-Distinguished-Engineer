/* try-exec.c: call execv(2) directly and name the errno, so the kernel's verdict is visible without a shell's own error mapping. */
#include <errno.h>
#include <stdio.h>
#include <unistd.h>

int main(int argc, char **argv) {
  const char *name;

  if (argc < 2) {
    fprintf(stderr, "usage: try-exec PATH [ARG...]\n");
    return 2;
  }
  execv(argv[1], argv + 1);
  switch (errno) {
  case ENOEXEC:
    name = "ENOEXEC";
    break;
  case ELOOP:
    name = "ELOOP";
    break;
  case ENOENT:
    name = "ENOENT";
    break;
  case EACCES:
    name = "EACCES";
    break;
  case EPERM:
    name = "EPERM";
    break;
  default:
    name = "other";
    break;
  }
  printf("execv failed: %s\n", name);
  return 99;
}
