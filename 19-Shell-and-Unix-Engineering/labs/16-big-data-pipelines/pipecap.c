/* pipecap: measure how many bytes an empty pipe accepts before a write would block.
 *
 * usage: pipecap fill CHUNK   write CHUNK-byte pieces to a non-blocking pipe until EAGAIN,
 *                             print the byte total accepted
 *        pipecap getsz        print fcntl(F_GETPIPE_SZ) on Linux, or "n/a" elsewhere
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int fill(size_t chunk)
{
  int fds[2];
  char *buf;
  size_t total = 0;

  if (chunk == 0 || chunk > 65536) {
    fprintf(stderr, "chunk must be 1..65536\n");
    return 2;
  }
  if (pipe(fds) < 0) {
    perror("pipe");
    return 1;
  }
  if (fcntl(fds[1], F_SETFL, O_NONBLOCK) < 0) {
    perror("fcntl");
    return 1;
  }
  buf = malloc(chunk);
  if (buf == NULL) {
    return 1;
  }
  memset(buf, 'x', chunk);
  for (;;) {
    ssize_t n = write(fds[1], buf, chunk);
    if (n < 0) {
      if (errno == EAGAIN) {
        break;
      }
      perror("write");
      return 1;
    }
    total += (size_t)n;
  }
  printf("%zu\n", total);
  return 0;
}

static int getsz(void)
{
  int fds[2];

  if (pipe(fds) < 0) {
    perror("pipe");
    return 1;
  }
#ifdef F_GETPIPE_SZ
  {
    int sz = fcntl(fds[1], F_GETPIPE_SZ);
    if (sz < 0) {
      perror("fcntl");
      return 1;
    }
    printf("%d\n", sz);
  }
#else
  puts("n/a");
#endif
  return 0;
}

int main(int argc, char **argv)
{
  if (argc == 3 && strcmp(argv[1], "fill") == 0) {
    return fill((size_t)strtoul(argv[2], NULL, 10));
  }
  if (argc == 2 && strcmp(argv[1], "getsz") == 0) {
    return getsz();
  }
  fprintf(stderr, "usage: pipecap fill CHUNK | getsz\n");
  return 2;
}
