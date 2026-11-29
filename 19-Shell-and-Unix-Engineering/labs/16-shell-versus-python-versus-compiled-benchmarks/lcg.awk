# lcg.awk: the awk implementation of the lcg workload (see lcg.c).
# Usage: awk -f lcg.awk N
BEGIN {
  n = ARGV[1] + 0
  x = 1
  for (i = 0; i < n; i++) {
    x = (x * 75 + 74) % 65537
  }
  printf "%.0f\n", x
}
