#!/usr/bin/env bash
# run-matrix.sh: run the lab bats suites once per shell, on this machine or inside the matrix images.
#
# Usage:
#   labs/run-matrix.sh [--list] [--shell LABEL]... [LAB...]               every shell found on this machine
#   labs/run-matrix.sh --containers [--image NAME]... [--list] [--shell LABEL]... [LAB...]
#
#   LAB             a lab directory under labs/ (default: every lab that has a .bats test)
#   --list          print the shells that would run, with their versions, and exit
#   --shell LABEL   run only this shell (a label from --list, such as dash or bash-3.2); repeatable
#   --containers    build each matrix image, then run this script inside it as an unprivileged user
#   --image NAME    with --containers, only this image (alpine or debian, from labs/matrix/); repeatable
#
# A shell that is not installed is reported as "not installed", never silently dropped.
# Each lab runs as its own bounded bats suite, LAB_JOBS labs at a time (default half the CPUs).
# Exit status: 0 when every suite passes under every shell, 1 when any fails, 2 on a usage or setup error.
#
# Written for bash 3.2 so it runs with macOS /bin/bash as well as inside the images.

set -u

LABS_DIR=$(cd "$(dirname "$0")" && pwd -P)

# label|family|command: the shells to try, in report order.
# family is what lab_shell_family must report, exported to the tests as LAB_EXPECT_FAMILY;
# it is empty for sh, /bin/sh, and ksh, which are a different shell on each host.
# The command may carry arguments ("busybox ash"); it is split on spaces, as LAB_SHELL is.
CANDIDATES=(
  "sh||sh"
  "sh-system||/bin/sh"
  "bash-system|bash|/bin/bash"
  "bash-path|bash|bash"
  "bash-3.2|bash|/opt/shells/bash-3.2"
  "bash-4.4|bash|/opt/shells/bash-4.4"
  "bash-5.1|bash|/opt/shells/bash-5.1"
  "bash-5.2|bash|/opt/shells/bash-5.2"
  "bash-5.3|bash|/opt/shells/bash-5.3"
  "dash|dash|dash"
  "posh|posh|posh"
  "ksh93|ksh93|ksh93"
  "ksh||ksh"
  "mksh|mksh|mksh"
  "yash|yash|yash"
  "busybox-ash|busybox|busybox ash"
  "zsh|zsh|zsh"
  "zsh-sh|zsh-sh|zsh --emulate sh"
)

die() {
  printf 'run-matrix: %s\n' "$*" >&2
  exit 2
}

usage() {
  sed -n '2,15s/^# \{0,1\}//p' "$0"
}

# resolve PATH: print PATH with symlinks resolved, or PATH unchanged where readlink -f is unavailable.
resolve() {
  readlink -f "$1" 2>/dev/null || printf '%s\n' "$1"
}

# run_bounded SECONDS CMD...: run CMD through lib/detach (a new session with no controlling terminal,
# default signal dispositions, an empty signal mask) with stdin from /dev/null, kill its process group
# after SECONDS, and return CMD's status (137 when killed).
# So every suite starts the same way on every host, and cannot be stopped by a terminal;
# and BATS_TEST_TIMEOUT cannot end a suite whose stray child (a stopped one, say) keeps bats's output open.
run_bounded() {
  local limit=$1 pid watchdog rc
  shift
  "$DETACH" "$@" </dev/null &
  pid=$!
  # shellcheck disable=SC2016 # $1 and $2 are the inner sh's arguments, expanded there
  "$DETACH" sh -c 'sleep "$1" && kill -s KILL -- "-$2"' sh "$limit" "$pid" >/dev/null 2>&1 &
  watchdog=$!
  wait "$pid"
  rc=$?
  kill -- "-$watchdog" 2>/dev/null
  wait "$watchdog" 2>/dev/null
  return "$rc"
}

# live_count PID...: print how many of the PIDs are still running.
live_count() {
  local n=0 p
  for p in "$@"; do
    if kill -0 "$p" 2>/dev/null; then
      n=$((n + 1))
    fi
  done
  printf '%s\n' "$n"
}

# lab_dirs LAB...: print the lab directories to test, one per line.
lab_dirs() {
  local dir name
  if [ "$#" -gt 0 ]; then
    for name in "$@"; do
      [ -d "$LABS_DIR/$name" ] || die "no lab directory named '$name' under $LABS_DIR"
      printf '%s\n' "$LABS_DIR/$name"
    done
    return 0
  fi
  for dir in "$LABS_DIR"/*/; do
    dir=${dir%/}
    case ${dir##*/} in
      lib | matrix) continue ;;
      *) ;;
    esac
    if ls "$dir"/*.bats >/dev/null 2>&1; then
      printf '%s\n' "$dir"
    fi
  done
}

# run_containers IMAGES ARG...: IMAGES is a space-separated list of image names (empty for all).
run_containers() {
  local only=$1 dockerfile image name rc=0 status found=0
  shift
  if [ -n "$only" ]; then
    for name in $only; do
      [ -f "$LABS_DIR/matrix/$name.Dockerfile" ] || die "no matrix image named '$name' under $LABS_DIR/matrix"
    done
  fi
  command -v docker >/dev/null 2>&1 || die "docker not found; install Docker or OrbStack, or run without --containers"
  docker info >/dev/null 2>&1 || die "the docker daemon is not running (OrbStack: orb start)"
  for dockerfile in "$LABS_DIR"/matrix/*.Dockerfile; do
    name=$(basename "$dockerfile" .Dockerfile)
    case " $only " in
      "  " | *" $name "*) found=$((found + 1)) ;;
      *) continue ;;
    esac
    image="vault-shell-matrix:$name"
    printf '== building %s\n' "$image"
    docker build -q -t "$image" -f "$dockerfile" "$LABS_DIR/matrix" >/dev/null \
      || die "docker build failed for $dockerfile"
    docker run --rm -e BATS_TEST_TIMEOUT -e LAB_SUITE_TIMEOUT -e LAB_JOBS -v "$LABS_DIR:/labs:ro" "$image" bash /labs/run-matrix.sh --in-container "$@"
    status=$?
    [ "$status" -eq 0 ] || rc=$status
  done
  [ "$found" -gt 0 ] || die "no matrix images under $LABS_DIR/matrix"
  return "$rc"
}

main() {
  local containers=0 list=0 in_container=0 arg images="" want=""
  local -a labs=() shell_args=()
  while [ "$#" -gt 0 ]; do
    arg=$1
    shift
    case $arg in
      --containers) containers=1 ;;
      --list) list=1 ;;
      --in-container) in_container=1 ;;
      --image | --shell)
        [ "$#" -gt 0 ] && [ -n "$1" ] || die "$arg needs a value (see --help)"
        if [ "$arg" = --image ]; then
          images="$images $1"
        else
          want="$want $1"
          shell_args+=(--shell "$1")
        fi
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      -*) die "unknown option '$arg' (see --help)" ;;
      *) labs+=("$arg") ;;
    esac
  done

  # Backstop for one lab's suite under one shell, in case a test outlives its own timeout.
  LAB_SUITE_TIMEOUT="${LAB_SUITE_TIMEOUT:-600}"
  case $LAB_SUITE_TIMEOUT in
    '' | *[!0-9]*) die "LAB_SUITE_TIMEOUT must be a whole number of seconds, not '$LAB_SUITE_TIMEOUT'" ;;
    *) ;;
  esac
  # Labs run in parallel within one shell; the shells still run one after another.
  if [ -z "${LAB_JOBS:-}" ]; then
    LAB_JOBS=$(getconf _NPROCESSORS_ONLN 2>/dev/null) || LAB_JOBS=2
    LAB_JOBS=$((LAB_JOBS / 2))
    [ "$LAB_JOBS" -ge 1 ] || LAB_JOBS=1
  fi
  case $LAB_JOBS in
    '' | *[!0-9]* | 0) die "LAB_JOBS must be a positive whole number, not '$LAB_JOBS'" ;;
    *) ;;
  esac

  [ -z "$images" ] || [ "$containers" -eq 1 ] || die "--image needs --containers"
  if [ "$containers" -eq 1 ]; then
    local -a pass=()
    [ "$list" -eq 1 ] && pass+=(--list)
    run_containers "${images# }" ${pass[@]+"${pass[@]}"} ${shell_args[@]+"${shell_args[@]}"} ${labs[@]+"${labs[@]}"}
    exit $?
  fi

  command -v bats >/dev/null 2>&1 || die "bats not found; brew install bats-core (macOS) or apt-get install bats"
  # A lab that blocks (a FIFO open with no peer, a read with no input) must fail, not stall the matrix.
  export BATS_TEST_TIMEOUT="${BATS_TEST_TIMEOUT:-60}"
  # shellcheck source=SCRIPTDIR/lib/lab.bash
  . "$LABS_DIR/lib/lab.bash"

  local system os=""
  system=$(uname -srm) || system="unknown system"
  if [ "$in_container" -eq 1 ]; then
    os=$(sed -n 's/^PRETTY_NAME="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' /etc/os-release) || os=""
    printf '== container %s (%s)\n' "${os:-unknown OS}" "$system"
  else
    printf '== host (%s)\n' "$system"
  fi
  if [ "$in_container" -eq 1 ] && [ -r /etc/shell-matrix-versions ]; then
    sed 's/^/   pkg /' /etc/shell-matrix-versions
  fi

  local -a dirs=()
  local dir found
  # Capture first so a die inside lab_dirs stops the run instead of dying in a subshell.
  found=$(lab_dirs ${labs[@]+"${labs[@]}"}) || exit 2
  while IFS= read -r dir; do
    [ -n "$dir" ] && dirs+=("$dir")
  done <<EOF_DIRS
$found
EOF_DIRS
  [ "${#dirs[@]}" -gt 0 ] || die "no labs with .bats tests under $LABS_DIR"

  local entry label family cmd first path real key seen=" " version work log rc tests skipped passed note failed ran=0 bad=0 missing=0 skips=0
  local i out live lab_rc known_labels="" missing_want=""
  local -a failures=() pids=()
  for entry in "${CANDIDATES[@]}"; do
    known_labels="$known_labels ${entry%%|*}"
  done
  if [ -n "$want" ]; then
    for label in $want; do
      case "$known_labels " in
        *" $label "*) ;;
        *) die "no shell labeled '$label' in the matrix (see --list)" ;;
      esac
    done
  fi
  work=$(mktemp -d "${TMPDIR:-/tmp}/run-matrix.XXXXXX") || die "mktemp failed"
  # shellcheck disable=SC2064 # expand $work now; it never changes
  trap "rm -rf '$work'" EXIT
  log=$work/log
  DETACH=$work/detach
  if [ "$list" -eq 0 ]; then
    "${CC:-cc}" -O2 -o "$DETACH" "$LABS_DIR/lib/detach.c" || die "cannot compile lib/detach.c (set CC to a C compiler)"
  fi
  for entry in "${CANDIDATES[@]}"; do
    label=${entry%%|*}
    cmd=${entry#*|}
    family=${cmd%%|*}
    cmd=${cmd#*|}
    first=${cmd%% *}
    if [ -n "$want" ]; then
      case "$want " in
        *" $label "*) ;;
        *) continue ;;
      esac
    fi
    if ! command -v "$first" >/dev/null 2>&1; then
      printf '   %-12s %-38s not installed\n' "$label" "-"
      missing=$((missing + 1))
      if [ -n "$want" ]; then
        missing_want="$missing_want $label"
      fi
      continue
    fi
    # Skip a shell already run under another label (bash-path is often /bin/bash).
    # A shell invoked as "sh" is keyed apart: bash and zsh change behavior under that name.
    path=$(command -v "$first") || path=$first
    real=$(resolve "$path") || real=$path
    key="$real${cmd#"$first"}"
    if [ "${first##*/}" = sh ]; then
      key="as-sh:$key"
    fi
    case $seen in
      *" $key "*)
        printf '   %-12s %-38s same binary as an earlier entry (%s)\n' "$label" "-" "$real"
        continue
        ;;
      *) seen="$seen$key " ;;
    esac
    version=$(LAB_SHELL=$cmd lab_shell_version)
    if [ "$list" -eq 1 ]; then
      printf '   %-12s %-38s %s\n' "$label" "$version" "$real${cmd#"$first"}"
      continue
    fi
    # One bounded bats run per lab, LAB_JOBS at a time, so a hang or a stray costs only its own lab,
    # and the suite's wall time scales with LAB_JOBS rather than with the number of labs.
    out=$work/$label
    rm -rf "$out"
    mkdir "$out" || die "mkdir $out failed"
    i=0
    pids=()
    for dir in "${dirs[@]}"; do
      i=$((i + 1))
      while live=$(live_count ${pids[@]+"${pids[@]}"}) && [ "$live" -ge "$LAB_JOBS" ]; do
        sleep 1
      done
      (
        if LAB_SHELL=$cmd LAB_EXPECT_FAMILY=$family run_bounded "$LAB_SUITE_TIMEOUT" \
          bats --formatter tap --print-output-on-failure "$dir"/*.bats >"$out/$i.log" 2>&1; then
          rc=0
        else
          rc=$?
        fi
        if [ "$rc" -eq 137 ]; then
          printf 'not ok - %s suite killed after LAB_SUITE_TIMEOUT=%s seconds\n' "${dir##*/}" "$LAB_SUITE_TIMEOUT" >>"$out/$i.log"
        fi
        printf '%s\n' "$rc" >"$out/$i.rc"
      ) &
      pids+=("$!")
    done
    wait
    # Merge in lab order; a failing lab's output goes under its own heading.
    : >"$log"
    : >"$out/failed"
    rc=0
    i=0
    for dir in "${dirs[@]}"; do
      i=$((i + 1))
      cat "$out/$i.log" >>"$log"
      read -r lab_rc <"$out/$i.rc" || lab_rc=missing
      if [ "$lab_rc" != 0 ] || grep -q '^not ok ' "$out/$i.log"; then
        rc=1
        {
          printf -- '--- %s\n' "${dir##*/}"
          cat "$out/$i.log"
        } >>"$out/failed"
      fi
    done
    # A skipped test is reported as "ok N # skip" in TAP; count it apart so it never reads as a pass.
    tests=$(grep -c '^ok ' "$log")
    skipped=$(grep -c '^ok .*# skip' "$log")
    failed=$(grep -c '^not ok ' "$log")
    passed=$((tests - skipped))
    ran=$((ran + 1))
    skips=$((skips + skipped))
    note=""
    if [ "$skipped" -gt 0 ]; then
      note=" ($skipped skipped)"
    fi
    if [ "$rc" -eq 0 ] && [ "$failed" -eq 0 ]; then
      printf '   %-12s %-38s PASS %3s/%-3s %s%s\n' "$label" "$version" "$passed" "$((tests + failed))" "$real" "$note"
      if [ "$skipped" -gt 0 ]; then
        sed -n 's/^\(ok .*# skip.*\)$/      \1/p' "$log"
      fi
    else
      bad=$((bad + 1))
      printf '   %-12s %-38s FAIL %3s/%-3s %s%s\n' "$label" "$version" "$passed" "$((tests + failed))" "$real" "$note"
      failures+=("$label")
      sed 's/^/      /' "$out/failed"
    fi
  done

  [ "$list" -eq 1 ] && exit 0
  printf '   %s shells ran, %s failed, %s tests skipped, %s not installed; labs: %s\n' "$ran" "$bad" "$skips" "$missing" "${#dirs[@]}"
  if [ -n "$missing_want" ]; then
    die "requested shell(s) not installed:$missing_want"
  fi
  [ "$ran" -gt 0 ] || die "no shell from the matrix is installed here"
  if [ "$bad" -gt 0 ]; then
    printf '   failing shells: %s\n' "${failures[*]}"
    exit 1
  fi
  exit 0
}

main "$@"
