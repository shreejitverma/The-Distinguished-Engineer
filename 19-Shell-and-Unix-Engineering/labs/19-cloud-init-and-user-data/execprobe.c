/*
 * execprobe: call execve(2) on PATH directly, with no shell fallback, the way cloud-init's
 * Python subprocess does. On success the program is replaced; on failure print the errno name
 * to stderr and exit 126 (127 for ENOENT), the status a shell would report.
 * Usage: execprobe PATH [ARG...]
 */
#include <errno.h>
#include <stdio.h>
#include <unistd.h>

extern char **environ;

int main(int argc, char **argv) {
  const char *name;

  if (argc < 2) {
    fputs("usage: execprobe PATH [ARG...]\n", stderr);
    return 2;
  }
  execve(argv[1], argv + 1, environ);
  switch (errno) {
  case ENOEXEC:
    name = "ENOEXEC";
    break;
  case ENOENT:
    name = "ENOENT";
    break;
  case EACCES:
    name = "EACCES";
    break;
  default:
    name = "other";
    break;
  }
  fprintf(stderr, "execprobe: execve %s: %s\n", argv[1], name);
  return errno == ENOENT ? 127 : 126;
}
