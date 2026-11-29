/* Print CLOCK_MONOTONIC in nanoseconds, so a test can time a command without a shell timer. */
#include <stdio.h>
#include <time.h>

int main(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 1;
  }
  printf("%lld\n", (long long)ts.tv_sec * 1000000000LL + (long long)ts.tv_nsec);
  return 0;
}
