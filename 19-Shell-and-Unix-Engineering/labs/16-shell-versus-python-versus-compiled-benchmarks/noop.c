/* noop: exit immediately with the status in argv[1] (default 0); the cheapest external command. */
#include <stdlib.h>

int main(int argc, char **argv) {
  return argc > 1 ? atoi(argv[1]) : 0;
}
