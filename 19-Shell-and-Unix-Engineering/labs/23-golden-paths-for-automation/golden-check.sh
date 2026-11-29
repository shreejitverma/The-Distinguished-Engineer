#!/bin/sh
# golden-path: v1
# golden-check.sh - report whether shell scripts follow the golden path contract (a "golden state" check).
# Static checks read the file only. With -p the script is also executed twice (-h and -Z), so probe
# only scripts you would be willing to run.
set -eu

PROG=${0##*/}
min_version=${GOLDEN_MIN_VERSION:-1}
today=${GOLDEN_TODAY:-$(date +%Y-%m-%d)}
probe=0
total=0
failures=0
exempted=0
scratch=
cr=$(printf '\r')

usage() {
  printf 'Usage: %s [-hp] [-m MIN] FILE...\n' "$PROG"
  printf '  -m MIN  oldest accepted template version (default: GOLDEN_MIN_VERSION or 1)\n'
  printf '  -p      also run each script with -h and -Z (executes the script)\n'
  printf '  -h      print this help to stdout and exit 0\n'
  printf 'Output: PASS|FAIL|EXEMPT FILE CHECK. Exit status: 0 no FAIL, 1 a FAIL, 2 usage.\n'
  printf 'Env: GOLDEN_TODAY=YYYY-MM-DD, GOLDEN_PROBE_WRAP=prefix command for probes.\n'
}

die() {
  printf '%s: error: %s\n' "$PROG" "$1" >&2
  exit "${2:-1}"
}

cleanup() {
  if [ -n "$scratch" ]; then
    rm -rf -- "$scratch"
  fi
}

trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

report() {
  if [ "$#" -ge 4 ]; then
    printf '%s %s %s - %s\n' "$1" "$2" "$3" "$4"
  else
    printf '%s %s %s\n' "$1" "$2" "$3"
  fi
}

digits() {
  printf '%s\n' "$1" | sed 's/-//g'
}

# exemption_until FILE CHECK: print the expiry date of an exemption line for CHECK, if any.
exemption_until() {
  [ -r "$1" ] || return 0
  sed -n "s/^# golden-exempt: $2 until=\([0-9][0-9]*-[0-9][0-9]*-[0-9][0-9]*\) reason=..*\$/\1/p" "$1" | head -n 1
}

pass() {
  report PASS "$1" "$2"
}

# fail FILE CHECK DETAIL: a failed check is EXEMPT while an unexpired exemption names it.
fail() {
  until_date=$(exemption_until "$1" "$2")
  until_n=0
  if [ -n "$until_date" ]; then
    until_n=$(digits "$until_date")
  fi
  if [ -z "$until_date" ]; then
    report FAIL "$1" "$2" "$3"
    failures=$((failures + 1))
  elif [ "$until_n" -lt "$today_n" ]; then
    report FAIL "$1" "$2" "exemption expired $until_date"
    failures=$((failures + 1))
  else
    report EXEMPT "$1" "$2" "until $until_date"
    exempted=$((exempted + 1))
  fi
}

check_shebang() {
  case $2 in
    '#!/bin/sh' | '#!/usr/bin/env bash') pass "$1" shebang ;;
    *"$cr") fail "$1" shebang "carriage return at the end of line 1" ;;
    *) fail "$1" shebang "unexpected interpreter line" ;;
  esac
}

check_executable() {
  if [ -x "$1" ]; then
    pass "$1" executable
  else
    fail "$1" executable "no execute permission"
  fi
}

check_template() {
  version=$(sed -n 's/^# golden-path: v\([0-9][0-9]*\)$/\1/p' "$1" | head -n 1)
  if [ -z "$version" ]; then
    fail "$1" template "no '# golden-path: vN' marker"
  elif [ "$version" -lt "$min_version" ]; then
    fail "$1" template "stale: v$version < v$min_version"
  else
    pass "$1" template
  fi
}

check_strict() {
  if [ "$2" = '#!/usr/bin/env bash' ]; then
    want='set -euo pipefail'
  else
    want='set -eu'
  fi
  if grep -Fxq -e "$want" "$1"; then
    pass "$1" strict
  else
    fail "$1" strict "no line '$want'"
  fi
}

check_main() {
  last=$(awk 'NF { l = $0 } END { print l }' "$1")
  # shellcheck disable=SC2016 # the patterns are the literal text of the call
  case $last in
    'main "$@"' | 'main ${1+"$@"}') pass "$1" main ;;
    *) fail "$1" main "last line is not a main call" ;;
  esac
}

check_options() {
  if grep -q '^usage() *{' "$1" && grep -q 'getopts ' "$1"; then
    pass "$1" options
  else
    fail "$1" options "needs a usage() function and getopts"
  fi
}

# probe_run FILE ARG: run FILE with ARG in a scratch directory with a minimal environment.
# Sets probe_status; stdout and stderr land in $scratch/out and $scratch/err.
probe_run() {
  case $1 in
    /*) script=$1 ;;
    *) script=$PWD/$1 ;;
  esac
  probe_status=0
  # shellcheck disable=SC2086,SC2248 # GOLDEN_PROBE_WRAP is a command prefix that must word-split
  (cd "$scratch" && env -i PATH="$PATH" TMPDIR="$scratch" ${GOLDEN_PROBE_WRAP-} "$script" "$2" </dev/null >"$scratch/out" 2>"$scratch/err") || probe_status=$?
}

check_probe() {
  probe_run "$1" -h
  if [ "$probe_status" -eq 0 ] && [ -s "$scratch/out" ] && [ ! -s "$scratch/err" ]; then
    pass "$1" probe-help
  else
    fail "$1" probe-help "status $probe_status, want 0 with usage on stdout only"
  fi
  probe_run "$1" -Z
  if [ "$probe_status" -eq 2 ] && [ ! -s "$scratch/out" ] && [ -s "$scratch/err" ]; then
    pass "$1" probe-badopt
  else
    fail "$1" probe-badopt "status $probe_status, want 2 with usage on stderr only"
  fi
}

check_file() {
  total=$((total + 1))
  if [ ! -f "$1" ]; then
    fail "$1" exists "no such regular file"
    return 0
  fi
  first=
  IFS= read -r first <"$1" || true
  check_shebang "$1" "$first"
  check_executable "$1"
  check_template "$1"
  check_strict "$1" "$first"
  check_main "$1"
  check_options "$1"
  if [ "$probe" -eq 1 ]; then
    check_probe "$1"
  fi
}

main() {
  while getopts hm:p opt; do
    case $opt in
      h)
        usage
        exit 0
        ;;
      m) min_version=$OPTARG ;;
      p) probe=1 ;;
      *)
        usage >&2
        exit 2
        ;;
    esac
  done
  shift $((OPTIND - 1))
  [ "$#" -ge 1 ] || {
    usage >&2
    exit 2
  }
  case $min_version in
    '' | *[!0-9]*) die "-m wants a non-negative integer" 2 ;;
    *) ;;
  esac
  case $today in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
    *) die "GOLDEN_TODAY must be YYYY-MM-DD" 2 ;;
  esac
  today_n=$(digits "$today")
  if [ "$probe" -eq 1 ]; then
    scratch=$(mktemp -d "${TMPDIR:-/tmp}/$PROG.XXXXXX") || die "cannot create a scratch directory"
  fi
  for file; do
    check_file "$file"
  done
  printf '%s: %s file(s), %s failure(s), %s exempt\n' "$PROG" "$total" "$failures" "$exempted"
  [ "$failures" -eq 0 ] || exit 1
}

main ${1+"$@"}
