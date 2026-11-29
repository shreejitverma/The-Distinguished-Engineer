#!/bin/sh
# bench: time sort over one input file under LC_ALL=C and under another locale, best of N runs each.
# Usage: bench.sh WALLTIME INPUT LOCALE [N]
#   WALLTIME  path of the compiled walltime helper (walltime.c)
#   INPUT     file to sort; LOCALE is the locale to compare against C (for example en_US.UTF-8)
# Prints: sort C=<seconds> <LOCALE>=<seconds> ratio=<LOCALE time / C time>
set -eu

walltime=${1:?usage: bench.sh WALLTIME INPUT LOCALE [N]}
input=${2:?input file required}
locale=${3:?locale required}
runs=${4:-3}

t_c=$("$walltime" "$runs" "$input" env LC_ALL=C sort)
t_l=$("$walltime" "$runs" "$input" env LC_ALL="$locale" sort)
awk -v c="$t_c" -v l="$t_l" -v loc="$locale" 'BEGIN { printf "sort C=%s %s=%s ratio=%.1f\n", c, loc, l, (c > 0 ? l / c : 0) }'
