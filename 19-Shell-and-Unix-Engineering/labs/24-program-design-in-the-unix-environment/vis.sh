#!/bin/sh
# vis: make the bytes of its input visible, as the paper's separate program for cat -v's job.
# Usage: vis.sh [-s] [-t] [FILE...]
#   default  printable ASCII passes; backslash is written as two backslashes; tab as \t;
#            every other byte except newline as a backslash and three octal digits
#   -t       leave tab alone
#   -s       strip: discard the bytes that would have been made visible (tab and newline stay)
# Unlike cat -v, the output is unambiguous: a literal backslash is always doubled.
strip=0
tabs=visible
while getopts st opt; do
  case $opt in
    s) strip=1 ;;
    t) tabs=raw ;;
    *)
      echo "usage: vis.sh [-s] [-t] [FILE...]" >&2
      exit 2
      ;;
  esac
done
shift $((OPTIND - 1))
{
  if [ "$#" -gt 0 ]; then
    cat -- "$@"
  else
    cat
  fi
} | od -A n -v -t u1 | awk -v strip="$strip" -v tabs="$tabs" '
  {
    for (i = 1; i <= NF; i++) {
      b = $i + 0
      if (b == 10) printf "\n"
      else if (b == 9 && (tabs == "raw" || strip)) printf "\t"
      else if (b >= 32 && b <= 126 && b != 92) printf "%c", b
      else if (strip) continue
      else if (b == 92) printf "\\\\"
      else if (b == 9) printf "\\t"
      else printf "\\%03o", b
    }
  }'
