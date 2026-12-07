#!/bin/sh
# taint-decode: decode a /proc/sys/kernel/tainted value into the "Tainted:" letter string of an
# oops (bit 0 is G when clear and P when set; bits 1..19 are a blank or the letter) and a reason list.
# Letters and bit order: kernel/panic.c taint_flags[] (as of 2026-11, bits 0 to 19).
# Usage: taint-decode.sh VALUE | taint-decode.sh --live
if [ "${1-}" = --live ]; then
  tainted=$(cat /proc/sys/kernel/tainted) || exit 1
  set -- "$tainted"
fi
[ "$#" -eq 1 ] || exit 2
case $1 in
  '' | *[!0-9]*)
    echo "taint-decode: not a number: $1" >&2
    exit 2
    ;;
  *) ;;
esac
v=$1
letters=PFSRMBUDAWCIOELKXTNJ
reasons='proprietary module|forced module load|out of spec CPU|forced module unload|machine check|bad page|user request|kernel died|ACPI table overridden|warning|staging driver|firmware workaround|out-of-tree module|unsigned module|soft lockup|live patched|auxiliary|randstruct|in-kernel test|fwctl debug'
out=
list=
i=0
while [ "$i" -lt 20 ]; do
  c=$(printf '%s' "$letters" | cut -c "$((i + 1))")
  if [ $(((v >> i) & 1)) -eq 1 ]; then
    out="$out$c"
    list="$list$i $c $(printf '%s' "$reasons" | cut -d '|' -f "$((i + 1))")
"
  elif [ "$i" -eq 0 ]; then
    out="${out}G"
  else
    out="$out "
  fi
  i=$((i + 1))
done
printf 'Tainted: %s\n' "$out"
printf '%s' "$list"
