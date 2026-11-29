#!/bin/sh
# oils-probe.sh MODE [DIR]: three facts about the Oils-style shell subset, computed by whichever shell runs this script.
#   guard      what "shopt -s strict:all" does here, raw and behind the "|| true" guard
#   lastpipe   whether the last stage of "echo hi | read -r x" ran in the current shell
#   subscript  whether a command substitution inside an array subscript held in a variable ran
#              (DIR is a scratch directory the probe may write a marker file into)

guard() {
  # shellcheck disable=SC3044 # shopt is not POSIX; probing it is the point
  shopt -s strict:all 2>/dev/null
  raw=$?
  # shellcheck disable=SC3044 # same probe, now behind the guard idiom
  shopt -s strict:all 2>/dev/null || true
  printf 'raw=%s guarded=%s\n' "$raw" "$?"
}

lastpipe() {
  x=none
  # shellcheck disable=SC2030,SC2031 # the pipeline subshell is exactly what is being probed
  echo hi | read -r x
  # shellcheck disable=SC2031 # same probe
  printf 'x=%s\n' "$x"
}

subscript() {
  dir=$1
  # A subshell tells us whether this shell has arrays at all (dash, posh and BusyBox ash do not).
  if (eval 'a=(5 6 7)') 2>/dev/null; then
    eval 'a=(5 6 7)'
  fi
  # shellcheck disable=SC2016,SC2034 # the text must stay literal until the arithmetic evaluator sees it; eval reads code
  code='a[$(echo ran >"$dir/marker"; echo 1)]'
  # The subshell isolates a fatal arithmetic error (dash exits on one); only the marker file matters.
  (eval 'echo "$(( code ))"') >/dev/null 2>&1 || true
  if [ -e "$dir/marker" ]; then
    echo payload=ran
  else
    echo payload=blocked
  fi
}

case ${1-} in
  guard) guard ;;
  lastpipe) lastpipe ;;
  subscript) subscript "${2:?scratch directory required}" ;;
  *)
    echo "usage: oils-probe.sh guard|lastpipe|subscript DIR" >&2
    exit 2
    ;;
esac
