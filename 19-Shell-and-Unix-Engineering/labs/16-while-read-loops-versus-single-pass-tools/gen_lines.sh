#!/bin/sh
# gen_lines.sh: print N deterministic lines "id:userID:value" (ASCII), value = (id * 7) mod 100.
# Usage: gen_lines.sh N
awk -v n="${1:?usage: gen_lines.sh N}" 'BEGIN { for (i = 1; i <= n; i++) printf "%d:user%d:%d\n", i, i, (i * 7) % 100 }'
