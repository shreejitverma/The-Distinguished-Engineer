#!/bin/sh
# Probes for the shell cost model note.
#
#   cost_probe.sh build DIR            compile cost_harness.c into DIR and print its path
#   cost_probe.sh where CONSTRUCT      print "direct" if the external command run by CONSTRUCT is a
#                                      child of this shell, "nested" if another process sits between
#   cost_probe.sh loop KIND N HARNESS  time N iterations of KIND and print one key=value line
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
    dir=$(mktemp -d) || die "mktemp failed"
    # The stub records its parent's pid; it is exec'd by whichever process the construct forks.
    cat >"$dir/tick" <<'STUB'
#!/bin/sh
echo "$PPID" >>"$OUT"
STUB
    chmod +x "$dir/tick"
    OUT=$dir/out
    export OUT
    PATH=$dir:$PATH
    : >"$OUT"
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
  loop)
    [ "$#" -eq 3 ] || die "usage: loop KIND N HARNESS"
    kind=$1 n=$2 h=$3
    noop() { :; }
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
    awk -v kind="$kind" -v n="$n" -v t="$total" \
      'BEGIN { printf "kind=%s n=%d total_us=%d per_iter_us=%.2f\n", kind, n, t, t / n }'
    ;;
  *) die "unknown mode: $mode" ;;
esac
