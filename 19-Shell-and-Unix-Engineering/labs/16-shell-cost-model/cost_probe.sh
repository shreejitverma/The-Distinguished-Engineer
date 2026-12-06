#!/bin/sh
# Probes for the shell cost model note.
#
#   cost_probe.sh build DIR            compile cost_harness.c into DIR and print its path
#   cost_probe.sh where CONSTRUCT      print "direct" if the external command run by CONSTRUCT is a
#                                      child of this shell, "nested" if another process sits between
#   cost_probe.sh loop KIND N HARNESS  time N iterations of KIND and print one key=value line
#   cost_probe.sh count KIND N         run N iterations of an external KIND (external or
#                                      comsub-external) and count the processes that ran the
#                                      command and how many of them were direct children
#
# CONSTRUCT: plain, subshell-last, subshell-two, subshell-trap, comsub-last, comsub-two, comsub-trap,
#            pipeline-stage, group-stage
# KIND:      empty, builtin, function, subshell, comsub-builtin, pipeline, external, comsub-external
# Scratch files go under mktemp -d, which honors TMPDIR.

set -u

here=$(cd "$(dirname "$0")" && pwd)

die() {
  printf 'cost_probe: %s\n' "$*" >&2
  exit 2
}

# make_tick: create the stub command tick in a new directory first on PATH. It records its
# parent's pid in $OUT; it is exec'd by whichever process the construct forks.
make_tick() {
  dir=$(mktemp -d) || die "mktemp failed"
  cat >"$dir/tick" <<'STUB'
#!/bin/sh
echo "$PPID" >>"$OUT"
STUB
  chmod +x "$dir/tick"
  OUT=$dir/out
  export OUT
  PATH=$dir:$PATH
  : >"$OUT"
}

# timed KIND N H: run N iterations of KIND between two reads of the harness clock and set total
# to the elapsed microseconds.
timed() {
  kind=$1 n=$2 h=$3
  i=0
  t0=$("$h" now)
  case $kind in
    empty)
      while [ "$i" -lt "$n" ]; do i=$((i + 1)); done
      ;;
    builtin)
      while [ "$i" -lt "$n" ]; do
        :
        i=$((i + 1))
      done
      ;;
    function)
      while [ "$i" -lt "$n" ]; do
        noop
        i=$((i + 1))
      done
      ;;
    subshell)
      while [ "$i" -lt "$n" ]; do
        (:)
        i=$((i + 1))
      done
      ;;
    comsub-builtin)
      while [ "$i" -lt "$n" ]; do
        # shellcheck disable=SC2034 # the substitution itself is the cost being measured
        x=$(:)
        i=$((i + 1))
      done
      ;;
    pipeline)
      while [ "$i" -lt "$n" ]; do
        # shellcheck disable=SC2312 # the two-process pipeline is the cost being measured
        : | :
        i=$((i + 1))
      done
      ;;
    external)
      while [ "$i" -lt "$n" ]; do
        "$h" nop
        i=$((i + 1))
      done
      ;;
    comsub-external)
      while [ "$i" -lt "$n" ]; do
        # shellcheck disable=SC2034 # the substitution itself is the cost being measured
        x=$("$h" nop)
        i=$((i + 1))
      done
      ;;
    *) die "unknown kind: $kind" ;;
  esac
  t1=$("$h" now)
  total=$(((t1 - t0 + 1000000000) % 1000000000))
}

noop() { :; }

mode=${1:-}
[ "$#" -gt 0 ] && shift

case $mode in
  build)
    [ "$#" -eq 1 ] || die "usage: build DIR"
    "${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$1/cost_harness" "$here/cost_harness.c" || exit 1
    printf '%s\n' "$1/cost_harness"
    ;;
  where)
    [ "$#" -eq 1 ] || die "usage: where CONSTRUCT"
    make_tick
    case $1 in
      plain) eval 'tick' ;;
      subshell-last) eval '( tick )' ;;
      subshell-two) eval '( tick; : )' ;;
      comsub-last) eval 'x=$(tick)' ;;
      comsub-two) eval 'x=$(tick; :)' ;;
      subshell-trap) eval '( trap : EXIT; tick )' ;;
      comsub-trap) eval 'x=$(trap : EXIT; tick)' ;;
      pipeline-stage) eval 'tick | cat' ;;
      group-stage) eval '{ tick; } | cat' ;;
      *) die "unknown construct: $1" ;;
    esac
    parent=$(tail -n 1 "$OUT")
    rm -rf "$dir"
    if [ "$parent" = "$$" ]; then
      echo direct
    else
      echo nested
    fi
    ;;
  count)
    [ "$#" -eq 2 ] || die "usage: count KIND N"
    kind=$1 n=$2
    make_tick
    i=0
    case $kind in
      external)
        while [ "$i" -lt "$n" ]; do
          tick
          i=$((i + 1))
        done
        ;;
      comsub-external)
        while [ "$i" -lt "$n" ]; do
          # shellcheck disable=SC2034 # the substitution itself is what is counted
          x=$(tick)
          i=$((i + 1))
        done
        ;;
      *) die "unknown kind: $kind" ;;
    esac
    processes=0 direct=0
    while read -r parent; do
      processes=$((processes + 1))
      if [ "$parent" = "$$" ]; then direct=$((direct + 1)); fi
    done <"$OUT"
    rm -rf "$dir"
    echo "kind=$kind n=$n processes=$processes direct=$direct"
    ;;
  loop)
    [ "$#" -eq 3 ] || die "usage: loop KIND N HARNESS"
    timed "$1" "$2" "$3"
    awk -v kind="$kind" -v n="$n" -v t="$total" \
      'BEGIN { printf "kind=%s n=%d total_us=%d per_iter_us=%.2f\n", kind, n, t, (n > 0 ? t / n : 0) }'
    ;;
  *) die "unknown mode: $mode" ;;
esac
