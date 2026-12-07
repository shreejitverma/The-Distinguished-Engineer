#!/usr/bin/env bats
# Tests for agentctl.sh, a small command designed for agents, and for the anti-patterns it avoids.
# Every command runs through run_lab_c so the matrix can swap the shell (LAB_SHELL); the scripts run
# under the shell under test, and the pty cases run it as the child of ptyrun.c.
# shellcheck disable=SC2016 # the code strings belong to the shell under test
# shellcheck disable=SC2154 # bats run sets status and output

setup_file() {
  "${CC:-cc}" -std=c11 -O1 -Wall -Wextra -Werror -o "$BATS_FILE_TMPDIR/ptyrun" "$BATS_TEST_DIRNAME/ptyrun.c"
}

setup() {
  load ../lib/lab
  lab_shell_words
  AGENTCTL=$BATS_TEST_DIRNAME/agentctl.sh
  NAIVE=$BATS_TEST_DIRNAME/naive-rm.sh
  PTYRUN=$BATS_FILE_TMPDIR/ptyrun
  ROOT=$BATS_TEST_TMPDIR/root
  mkdir -p "$ROOT"
}

# ac ARG...: run agentctl.sh with stdin from /dev/null and no AGENTCTL_ROOT.
ac() {
  run_lab_c 'unset AGENTCTL_ROOT; exec "$@" </dev/null' sh "${LAB_SHELL_WORDS[@]}" "$AGENTCTL" "$@"
}

# acin PAYLOAD ARG...: run agentctl.sh with stdin a pipe that carries PAYLOAD and then ends.
acin() {
  local payload=$1
  shift
  run_lab_c 'unset AGENTCTL_ROOT; printf "%s" "$1" | { shift; exec "$@"; }' sh "$payload" "${LAB_SHELL_WORDS[@]}" "$AGENTCTL" "$@"
}

# pty SECONDS INPUT CMD ARG...: run a command on a pseudo-terminal; sets CLEAN to its output without CRs.
pty() {
  local secs=$1 input=$2
  shift 2
  run_lab_c 'unset AGENTCTL_ROOT; exec "$@"' sh "$PTYRUN" "$secs" "$input" "$@"
  CLEAN=$(printf '%s' "$output" | tr -d '\r')
}

# snapshot: print every entry under ROOT with its content, so two snapshots can be compared.
snapshot() {
  local f value
  for f in "$ROOT"/* "$ROOT"/.[!.]*; do
    if [ -L "$f" ]; then
      value=$(readlink "$f") || return
      printf '%s -> %s\n' "${f##*/}" "$value"
    elif [ -d "$f" ]; then
      printf '%s/\n' "${f##*/}"
    elif [ -e "$f" ]; then
      value=$(cat "$f") || return
      printf '%s=%s\n' "${f##*/}" "$value"
    fi
  done
}

# snapshot_is TEXT: the snapshot of ROOT is exactly TEXT, and taking it succeeded.
snapshot_is() {
  local got
  got=$(snapshot) || return
  [ "$got" = "$1" ]
}

# holds FILE TEXT: FILE reads back as exactly TEXT (trailing newlines dropped), and the read succeeded.
holds() {
  local got
  got=$(cat -- "$1") || return
  [ "$got" = "$2" ]
}

# inode_is FILE INODE and inode_not FILE INODE: compare the inode number of FILE.
inode_is() {
  local got
  got=$(inode "$1") || return
  [ "$got" = "$2" ]
}

inode_not() {
  local got
  got=$(inode "$1") || return
  [ "$got" != "$2" ]
}

inode() {
  # shellcheck disable=SC2012 # ls -i prints the inode of one fixed test path
  local listing
  listing=$(ls -i "$1") || return
  awk '{ print $1 }' <<<"$listing"
}

@test "help and --help print the usage and touch nothing, and -- ends the --help scan" {
  ac help
  [ "$status" -eq 0 ]
  [[ $output == *"usage: agentctl.sh"* ]]
  [[ $output == *"await NAME SECS"* ]]
  ac -r "$ROOT" put --help
  [ "$status" -eq 0 ]
  [[ $output == *"usage: agentctl.sh"* ]]
  snapshot_is ""
  ac -r "$ROOT" rm -y -- --help
  case $(lab_shell_family) in
    posh)
      # posh's getopts permutes (see the getopts test below): the first pass moves -y and -- ahead
      # of rm and consumes the --, so the second pass reads --help as the unknown option -
      [ "$status" -eq 2 ]
      [ "${lines[0]}" = "agentctl: usage error: unknown option --" ]
      ;;
    *)
      [ "$status" -eq 0 ]
      [ "$output" = "absent --help" ]
      ;;
  esac
}

@test "usage errors exit 2 and change nothing" {
  printf 'keep\n' >"$ROOT/a"
  before=$(snapshot)
  for args in "" "bogus" "-z put a" "--frobnicate put a" "-r" "put" "put a b" "rm" "await" "await a" "await a 1 2"; do
    # shellcheck disable=SC2086,SC2248 # each case is a word list built to be split
    ac -r "$ROOT" $args
    [ "$status" -eq 2 ] || {
      echo "args=<$args> status=$status output=$output"
      false
    }
    [[ $output == *"usage error"* ]]
  done
  snapshot_is "$before"
}

@test "every operand is validated before the first side effect" {
  printf 'keep\n' >"$ROOT/a"
  before=$(snapshot)
  for bad in 'x/y' '..' '.hidden' 'a b' '' "$(printf 'a\nb')" "$(printf '\303\251')"; do
    ac -r "$ROOT" rm -y a "$bad"
    [ "$status" -eq 2 ] || {
      echo "bad=<$bad> status=$status output=$output"
      false
    }
    snapshot_is "$before"
  done
}

@test "a name that starts with a hyphen needs -- and then works" {
  ac -r "$ROOT" put -x
  [ "$status" -eq 2 ]
  # Under posh the first getopts pass consumes a -- that follows the command, so it takes two.
  local ends=(--) family
  family=$(lab_shell_family)
  if [ "$family" = posh ]; then
    acin 'dash' -r "$ROOT" put -- -x
    [ "$status" -eq 2 ]
    [ "${lines[0]}" = "agentctl: usage error: unknown option -x" ]
    [ ! -e "$ROOT/-x" ]
    ends=(-- --)
  fi
  acin 'dash' -r "$ROOT" put "${ends[@]}" -x
  [ "$status" -eq 0 ]
  [ "$output" = "written -x" ]
  holds "$ROOT/-x" dash
  ac -r "$ROOT" rm -y "${ends[@]}" -x
  [ "$status" -eq 0 ]
  [ "$output" = "removed -x" ]
  [ ! -e "$ROOT/-x" ]
}

@test "options may follow the command but a flag after an operand is an operand, and the tool fails closed" {
  printf 'keep\n' >"$ROOT/a"
  ac rm -y -r "$ROOT" a
  [ "$status" -eq 0 ]
  [ "$output" = "removed a" ]
  printf 'keep\n' >"$ROOT/a"
  ac -r "$ROOT" rm a -y
  case $(lab_shell_family) in
    posh)
      # posh permutes like GNU getopt(3): the trailing -y becomes an option, so the rm goes ahead
      [ "$status" -eq 0 ]
      [ "$output" = "removed a" ]
      [ ! -e "$ROOT/a" ]
      ac -r "$ROOT" put a -n
      [ "$status" -eq 0 ]
      [ "$output" = "would write a" ]
      ;;
    *)
      [ "$status" -eq 3 ]
      [ -e "$ROOT/a" ]
      ac -r "$ROOT" put a -n
      [ "$status" -eq 2 ]
      ;;
  esac
}

@test "getopts stops at the first operand, except in posh, whose getopts permutes the parameters" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'set -- -r R rm -y x
    while getopts :nyr: opt; do printf "%s " "$opt"; done
    echo "OPTIND=$OPTIND args=$*"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    # posh 0.14 implements getopts with libc getopt(3) on the positional parameters, and glibc's
    # getopt moves options ahead of operands in place unless POSIXLY_CORRECT was in the environment
    posh) [ "$output" = "r y OPTIND=4 args=-r R -y rm x" ] ;;
    *) [ "$output" = "r OPTIND=3 args=-r R rm -y x" ] ;;
  esac
}

@test "rm without -y never reads stdin to decide, even when stdin says y" {
  printf 'keep\n' >"$ROOT/a"
  acin 'y
' -r "$ROOT" rm a
  [ "$status" -eq 3 ]
  [[ $output == *"refused"* ]]
  holds "$ROOT/a" keep
  ac -r "$ROOT" rm a
  [ "$status" -eq 3 ]
  [ -e "$ROOT/a" ]
}

@test "the naive prompt script treats end of input as yes and deletes" {
  printf 'keep\n' >"$ROOT/a"
  run_lab_c 'exec "$@" </dev/null' sh "${LAB_SHELL_WORDS[@]}" "$NAIVE" "$ROOT/a"
  [ "$status" -eq 0 ]
  [[ $output == *"deleted $ROOT/a"* ]]
  [ ! -e "$ROOT/a" ]
}

@test "rm -y is idempotent: removed once, absent after, both exit 0" {
  printf 'keep\n' >"$ROOT/a"
  ac -r "$ROOT" rm -y a b
  [ "$status" -eq 0 ]
  [ "$output" = "removed a
absent b" ]
  ac -r "$ROOT" rm -y a b
  [ "$status" -eq 0 ]
  [ "$output" = "absent a
absent b" ]
}

@test "a dry run reports the plan and writes nothing" {
  printf 'keep\n' >"$ROOT/a"
  before=$(snapshot)
  ac -n -r "$ROOT" rm a b
  [ "$status" -eq 0 ]
  [ "$output" = "would remove a
absent b" ]
  ac -r "$ROOT" put -n new
  [ "$status" -eq 0 ]
  [ "$output" = "would write new" ]
  snapshot_is "$before"
  [ ! -e "$ROOT/new" ]
}

@test "put is idempotent and a second identical put does not rewrite the file" {
  acin 'one
' -r "$ROOT" put a
  [ "$output" = "written a" ]
  first=$(inode "$ROOT/a")
  acin 'one
' -r "$ROOT" put a
  [ "$status" -eq 0 ]
  [ "$output" = "unchanged a" ]
  inode_is "$ROOT/a" "$first"
  acin 'two
' -r "$ROOT" put a
  [ "$output" = "written a" ]
  holds "$ROOT/a" two
}

@test "a failed put leaves the old entry and no temp file; a plain redirect truncates it" {
  printf 'old\n' >"$ROOT/a"
  printf 'old\n' >"$ROOT/b"
  acin '' -r "$ROOT" put a
  [ "$status" -eq 3 ]
  [[ $output == *"empty input"* ]]
  holds "$ROOT/a" old
  listing=$(ls -A "$ROOT")
  [ "$listing" = "a
b" ]
  run_lab_c ': | cat >"$1"' sh "$ROOT/b"
  [ "$status" -eq 0 ]
  [ ! -s "$ROOT/b" ]
}

@test "put replaces the file by rename, so a hard link keeps the old content and the inode changes" {
  printf 'old\n' >"$ROOT/a"
  ln "$ROOT/a" "$ROOT/h"
  before=$(inode "$ROOT/a")
  acin 'new
' -r "$ROOT" put a
  [ "$status" -eq 0 ]
  holds "$ROOT/a" new
  holds "$ROOT/h" old
  inode_not "$ROOT/a" "$before"
  inode_is "$ROOT/h" "$before"
  printf 'old\n' >"$ROOT/c"
  ln "$ROOT/c" "$ROOT/d"
  run_lab_c 'printf "new\n" | cat >"$1"' sh "$ROOT/c"
  holds "$ROOT/d" new
}

@test "put replaces a symlink instead of writing through it; a redirect writes through" {
  printf 'outside-old\n' >"$BATS_TEST_TMPDIR/outside"
  ln -s "$BATS_TEST_TMPDIR/outside" "$ROOT/link"
  acin 'new
' -r "$ROOT" put link
  [ "$status" -eq 0 ]
  [ ! -L "$ROOT/link" ]
  holds "$ROOT/link" new
  holds "$BATS_TEST_TMPDIR/outside" outside-old
  ln -sf "$BATS_TEST_TMPDIR/outside" "$ROOT/link2"
  run_lab_c 'printf "new\n" >"$1"' sh "$ROOT/link2"
  holds "$BATS_TEST_TMPDIR/outside" new
}

@test "a directory in the way is refused for put and rm, and rm of a symlink to a directory removes only the link" {
  mkdir "$ROOT/d"
  acin 'data
' -r "$ROOT" put d
  [ "$status" -eq 3 ]
  [[ $output == *"is a directory"* ]]
  listing=$(ls -A "$ROOT/d")
  [ -z "$listing" ]
  ac -r "$ROOT" rm -y d
  [ "$status" -eq 3 ]
  [ -d "$ROOT/d" ]
  ln -s "$ROOT/d" "$ROOT/l"
  ac -r "$ROOT" rm -y l
  [ "$status" -eq 0 ]
  [ "$output" = "removed l" ]
  [ ! -L "$ROOT/l" ]
  [ -d "$ROOT/d" ]
}

@test "the root is explicit: missing, empty, slash, and nonexistent roots are rejected before any work" {
  ac put a
  [ "$status" -eq 2 ]
  [[ $output == *"no root"* ]]
  ac -r '' rm -y a
  [ "$status" -eq 2 ]
  ac -r / rm -y a
  [ "$status" -eq 3 ]
  ac -r "$BATS_TEST_TMPDIR/nope" put a
  [ "$status" -eq 3 ]
  [ ! -e "$BATS_TEST_TMPDIR/nope" ]
  run_lab_c 'AGENTCTL_ROOT=$1; export AGENTCTL_ROOT; shift; exec "$@" </dev/null' sh "$ROOT" "${LAB_SHELL_WORDS[@]}" "$AGENTCTL" rm -y a
  [ "$status" -eq 0 ]
  [ "$output" = "absent a" ]
}

@test "await returns at once when present, times out with status 4, and really waits" {
  : >"$ROOT/here"
  ac -r "$ROOT" await here 5
  [ "$status" -eq 0 ]
  [ "$output" = "present here" ]
  start=$(date +%s)
  ac -r "$ROOT" await never 1
  end=$(date +%s)
  [ "$status" -eq 4 ]
  [ "$output" = "timeout never" ]
  [ $((end - start)) -ge 1 ]
  [ $((end - start)) -lt 20 ]
  run_lab_c 'r=$1; shift; ( /bin/sleep 1; : >"$r/late" ) & "$@" </dev/null; s=$?; wait; exit "$s"' sh "$ROOT" "${LAB_SHELL_WORDS[@]}" "$AGENTCTL" -r "$ROOT" await late 10
  [ "$status" -eq 0 ]
  [ "$output" = "present late" ]
}

@test "await rejects a malformed SECS" {
  for secs in 08 -1 3601 99999 1.5 abc ''; do
    ac -r "$ROOT" await x "$secs"
    [ "$status" -eq 2 ] || {
      echo "secs=<$secs> status=$status output=$output"
      false
    }
  done
}

@test "an unset variable in front of a slash and a star expands to the whole root, and the :? form stops first" {
  run_lab_c 'unset d; set -- "$d/"*; printf "%s\n" "$#"; case $1 in /*) echo absolute ;; *) echo relative ;; esac'
  [ "$status" -eq 0 ]
  [ "${output%%$'\n'*}" -gt 1 ]
  [[ $output == *absolute ]]
  run_lab_c '( unset d; set -- "${d:?}/"*; echo reached ); echo "inner=$?"'
  [ "$status" -eq 0 ]
  [[ $output == *inner=* ]]
  [[ $output != *inner=0* ]]
  [[ $output != *reached* ]]
}

@test "on a terminal rm asks, and only an explicit y removes; the default answer is no" {
  printf 'keep\n' >"$ROOT/a"
  pty 10 'y
' "${LAB_SHELL_WORDS[@]}" "$AGENTCTL" -r "$ROOT" rm a
  [[ $CLEAN == *"remove 1 entries from $ROOT? [y/N]"* ]]
  [[ $CLEAN == *"removed a"* ]]
  [[ $CLEAN == *"ptyrun-status: 0" ]]
  [ ! -e "$ROOT/a" ]
  printf 'keep\n' >"$ROOT/a"
  pty 10 'n
' "${LAB_SHELL_WORDS[@]}" "$AGENTCTL" -r "$ROOT" rm a
  [[ $CLEAN == *"refused: not confirmed"* ]]
  [[ $CLEAN == *"ptyrun-status: 3" ]]
  [ -e "$ROOT/a" ]
  pty 10 '
' "${LAB_SHELL_WORDS[@]}" "$AGENTCTL" -r "$ROOT" rm a
  [[ $CLEAN == *"ptyrun-status: 3" ]]
  [ -e "$ROOT/a" ]
}

@test "the naive prompt script on a terminal treats an empty answer as yes" {
  printf 'keep\n' >"$ROOT/a"
  pty 10 '
' "${LAB_SHELL_WORDS[@]}" "$NAIVE" "$ROOT/a"
  [[ $CLEAN == *"deleted $ROOT/a"* ]]
  [ ! -e "$ROOT/a" ]
}

@test "put refuses to read from a terminal instead of hanging; a bare cat on a terminal blocks" {
  pty 10 '' "${LAB_SHELL_WORDS[@]}" "$AGENTCTL" -r "$ROOT" put a
  [[ $CLEAN == *"stdin is a terminal"* ]]
  [[ $CLEAN == *"ptyrun-status: 3" ]]
  [ ! -e "$ROOT/a" ]
  pty 2 '' /bin/cat
  [[ $CLEAN == *"ptyrun-status: timeout" ]]
}

@test "the pty probe gives its child a terminal on all three standard descriptors, and a pipe does not" {
  pty 10 '' "${LAB_SHELL_WORDS[@]}" -c 'if [ -t 0 ] && [ -t 1 ] && [ -t 2 ]; then echo tty; else echo notty; fi'
  [[ $CLEAN == "tty"*"ptyrun-status: 0" ]]
  run_lab_c 'if [ -t 0 ] || [ -t 1 ]; then echo tty; else echo notty; fi </dev/null' sh
  [ "$output" = notty ]
}
