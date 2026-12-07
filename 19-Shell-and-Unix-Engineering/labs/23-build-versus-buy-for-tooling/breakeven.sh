#!/bin/sh
# breakeven.sh: cumulative cost of building versus buying a tool, year by year, and where the lines cross.
# The model is linear: total(year) = upfront + annual * year, in any one unit (for example person-weeks).
# It is a bookkeeping device for an argument, not a forecast; every input is a claim someone must defend.
# Usage: breakeven.sh BUILD_UPFRONT BUILD_ANNUAL BUY_UPFRONT BUY_ANNUAL YEARS
# Inputs are non-negative decimal integers of at most 9 digits with no leading zero; YEARS is at most 100.
# Exit: 0 table printed, 2 usage error, 3 a total would overflow this shell's 32-bit arithmetic (mksh).
usage() {
  echo "usage: breakeven.sh BUILD_UPFRONT BUILD_ANNUAL BUY_UPFRONT BUY_ANNUAL YEARS" >&2
  exit 2
}
[ "$#" -eq 5 ] || usage
for v in "$@"; do
  # A leading zero would be octal in some shells' arithmetic and decimal in others; refuse it.
  case $v in
    0) ;;
    '' | 0* | *[!0-9]* | ??????????*) usage ;;
    *) ;;
  esac
done
[ "$5" -le 100 ] || usage
build_up=$1
build_yr=$2
buy_up=$3
buy_yr=$4
horizon=$5
# POSIX requires only signed long arithmetic, and mksh computes in 32 bits on every platform, so
# 2147483647 + 1 wraps there; refuse inputs whose last total would wrap instead of printing it.
if [ $((2147483647 + 1)) -lt 0 ]; then
  for pair in "$build_up $build_yr" "$buy_up $buy_yr"; do
    up=${pair% *}
    yr=${pair#* }
    if [ "$yr" -gt 0 ] && [ $(((2147483647 - up) / yr)) -lt "$horizon" ]; then
      echo "breakeven.sh: a total would exceed 2147483647, the limit of this shell's arithmetic" >&2
      exit 3
    fi
  done
fi
printf 'year build buy cheaper\n'
y=0
ref=
cross=
cross_who=
while [ "$y" -le "$horizon" ]; do
  build=$((build_up + build_yr * y))
  buy=$((buy_up + buy_yr * y))
  if [ "$build" -lt "$buy" ]; then
    cheaper=build
  elif [ "$build" -gt "$buy" ]; then
    cheaper=buy
  else
    cheaper=tie
  fi
  printf '%s %s %s %s\n' "$y" "$build" "$buy" "$cheaper"
  if [ "$y" -eq 0 ]; then
    ref=$cheaper
  elif [ -z "$cross" ] && [ "$ref" != tie ] && [ "$cheaper" != tie ] && [ "$cheaper" != "$ref" ]; then
    cross=$y
    cross_who=$cheaper
  fi
  y=$((y + 1))
done
if [ -n "$cross" ]; then
  printf 'crossover: year %s (%s is cheaper from here)\n' "$cross" "$cross_who"
else
  printf 'crossover: none within %s years\n' "$horizon"
fi
