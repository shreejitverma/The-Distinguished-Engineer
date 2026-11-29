/* memprobe: reserve MiB of heap, optionally touch every page, report, then block until killed.
 * Usage: memprobe touch|untouched MiB
 * It prints "ready" on stdout once the allocation is in its final state, then sleeps.
 * The point: virtual size (what the allocator reserved) and physical footprint (what the kernel
 * charges as dirty) are different numbers, and only touching pages moves the second one. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: memprobe touch|untouched MiB\n");
    return 2;
  }
  size_t mib = (size_t)strtoul(argv[2], NULL, 10);
  size_t bytes = mib << 20;
  unsigned char *p = malloc(bytes);
  if (p == NULL) {
    fprintf(stderr, "memprobe: malloc failed\n");
    return 1;
  }
  if (strcmp(argv[1], "touch") == 0) {
    /* Non-zero fill: a zero-filled page may be elided by the compressor or the allocator. */
    memset(p, 0xA5, bytes);
  } else if (strcmp(argv[1], "untouched") != 0) {
    fprintf(stderr, "memprobe: mode must be touch or untouched\n");
    return 2;
  }
  printf("ready\n");
  fflush(stdout);
  /* Keep p alive and the process blocked; the test kills it. */
  for (;;) {
    if (sleep(60) == 0 && p[0] == 7) {
      break;
    }
  }
  return 0;
}
