/* execprobe: call execv(2) on a path and report the errno by name, the way strace does when it
 * runs a command without a shell. Prints "execv: ENOEXEC" for a script with no shebang line. */
#include <errno.h>
#include <stdio.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: execprobe PATH\n");
    return 2;
  }
  char *args[2] = {argv[1], NULL};
  execv(argv[1], args);
  if (errno == ENOEXEC) {
    puts("execv: ENOEXEC");
  } else if (errno == ENOENT) {
    puts("execv: ENOENT");
  } else {
    printf("execv: errno=%d\n", errno);
  }
  return 1;
}
