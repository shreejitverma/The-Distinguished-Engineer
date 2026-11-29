/*
 * lcg: iterate x = (75 * x + 74) mod 65537 starting from x = 1, N times, and print the final x.
 * The loop-carried dependency means the compiler cannot replace it with a closed form.
 * Usage: lcg N
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: lcg N\n");
    return 1;
  }
  unsigned long long n = strtoull(argv[1], NULL, 10);
  uint32_t x = 1;
  for (unsigned long long i = 0; i < n; i++) {
    x = (x * 75u + 74u) % 65537u;
  }
  printf("%u\n", (unsigned)x);
  return 0;
}
