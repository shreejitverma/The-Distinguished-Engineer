/* launch: run a program with a chosen argv[0], the way login(1) and sshd mark a login shell.
 * Usage: launch -a NAME PATH [ARG...]
 *   -a NAME  pass NAME as argv[0] instead of PATH (login(1) passes "-bash" to mark a login shell)
 * PATH is run with execv, so it must name the file (no PATH search). */
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc < 4 || strcmp(argv[1], "-a") != 0) {
    fprintf(stderr, "usage: launch -a NAME PATH [ARG...]\n");
    return 2;
  }
  char *file = argv[3];
  argv[3] = argv[2]; /* what the program sees as argv[0] */
  execv(file, argv + 3);
  perror("launch: execv");
  return 127;
}
