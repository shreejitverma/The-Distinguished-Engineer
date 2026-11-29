#!/bin/sh
# mkhistory.sh DIR N BAD_AT: write DIR/v01.sh .. vNN.sh, N versions of the toy tool tsvcol.
# Versions before BAD_AT use awk with a literal tab separator and keep empty fields.
# From BAD_AT on, a "speedup" reads the fields with the read builtin and IFS set to a tab.
# A tab is IFS white space, so consecutive tabs collapse into one separator (POSIX XCU 2.6.5)
# and an empty column silently disappears.
set -eu

if [ "$#" -ne 3 ]; then
  echo "usage: mkhistory.sh DIR N BAD_AT" >&2
  exit 2
fi
dir=$1
n=$2
bad_at=$3
if [ "$n" -lt 1 ] || [ "$n" -gt 99 ]; then
  echo "mkhistory.sh: N must be 1 to 99" >&2
  exit 2
fi

mkdir -p "$dir"
i=1
while [ "$i" -le "$n" ]; do
  file=$(printf '%s/v%02d.sh' "$dir" "$i")
  printf '#!/bin/sh\n# version %02d\n' "$i" >"$file"
  if [ "$i" -ge "$bad_at" ]; then
    cat >>"$file" <<'BODY'
# tsvcol COL: print column COL (1 to 3) of the tab-separated lines on stdin
tab=$(printf '\t')
while IFS=$tab read -r f1 f2 f3 _; do
  case $1 in
    1) printf '%s\n' "$f1" ;;
    2) printf '%s\n' "$f2" ;;
    3) printf '%s\n' "$f3" ;;
    *) exit 2 ;;
  esac
done
BODY
  else
    cat >>"$file" <<'BODY'
# tsvcol COL: print column COL of the tab-separated lines on stdin
exec awk -F '\t' -v c="$1" '{ print $c }'
BODY
  fi
  chmod +x "$file"
  i=$((i + 1))
done
