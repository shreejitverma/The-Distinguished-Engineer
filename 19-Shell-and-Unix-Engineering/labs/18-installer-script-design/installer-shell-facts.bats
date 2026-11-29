#!/usr/bin/env bats
# shellcheck disable=SC2016 # every code string here is meant for the shell under test, not this one
# Shell and utility facts an installer author depends on, each stated by POSIX or measured.
# Every script runs through run_lab_c so the matrix can swap the shell (LAB_SHELL).

setup() {
  load ../lib/lab
}

@test "a second trap on EXIT replaces the first, so a helper that sets one clobbers the caller's cleanup" {
  run_lab_c 'trap "printf A" EXIT; trap "printf B" EXIT; exit 0'
  [ "$status" -eq 0 ]
  [ "$output" = 'B' ]
}

@test "an EXIT trap runs after exit N and the status N survives" {
  run_lab_c 'trap "printf done" EXIT; exit 3'
  [ "$status" -eq 3 ]
  [ "$output" = 'done' ]
}

@test "under set -u an empty \"\$@\" aborts posh only, and \${1+\"\$@\"} is safe in every shell" {
  run_lab_c 'set -u; set --; : "$@"; printf "%s\n" ok'
  case $(lab_shell_family) in
    posh)
      [ "$status" -ne 0 ]
      [[ "$output" != *ok* ]]
      ;;
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93 | dash)
      [ "$status" -eq 0 ]
      [ "$output" = 'ok' ]
      ;;
    *) false ;;
  esac
  run_lab_c 'set -u; set --; : ${1+"$@"}; printf "%s\n" ok'
  [ "$status" -eq 0 ]
  [ "$output" = 'ok' ]
}

@test "an empty variable turns rm -rf \"\$dir/\"* into a glob of the root directory, and \${dir:?} stops it" {
  # Nothing is removed: set -- shows what the word would have expanded to.
  run_lab_c 'dir=""; set -- "$dir/"*; case $1 in /?*) printf "root-glob %s\n" "$(test "$#" -gt 1 && echo many)" ;; *) printf "no-glob\n" ;; esac'
  [ "$status" -eq 0 ]
  [ "$output" = 'root-glob many' ]
  run_lab_c 'dir=""; printf "%s\n" "${dir:?dir is empty}/cache"; printf "%s\n" survived'
  [ "$status" -ne 0 ]
  [[ "$output" != *survived* ]]
}

@test "with CDPATH set, cd prints the directory, so \$(cd dir && pwd) captures two lines, except in native zsh" {
  mkdir -p "$BATS_TEST_TMPDIR/base/sub"
  run_lab_c 'cd /; out=$(CDPATH=$1 cd sub && pwd); first=${out%%"
"*}; second=${out#*"
"}; if [ "$first" = "$second" ] && [ "$out" != "$first" ]; then echo two-lines; else echo one-line; fi' _ "$BATS_TEST_TMPDIR/base"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    # Non-interactive native zsh prints nothing unless POSIX_CD is set (emulate sh sets it).
    zsh) [ "$output" = 'one-line' ] ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ "$output" = 'two-lines' ] ;;
    *) false ;;
  esac
  run_lab_c 'cd "$1" && out=$(cd sub && pwd) && case $out in *"
"*) echo two-lines ;; *) echo one-line ;; esac' _ "$BATS_TEST_TMPDIR/base"
  [ "$output" = 'one-line' ]
}

@test "mv onto a symlink to a directory moves the file inside that directory, as POSIX requires" {
  mkdir "$BATS_TEST_TMPDIR/arena"
  run_lab_c 'cd "$1" && mkdir real && ln -s real link && : >stage && mv -f stage link && [ -L link ] && [ -e real/stage ] && [ ! -e stage ] && echo moved-inside' _ "$BATS_TEST_TMPDIR/arena"
  [ "$status" -eq 0 ]
  [ "$output" = 'moved-inside' ]
}

@test "printf with an octal escape writes one ESC byte in every shell" {
  run_lab_c 'printf "\033" | od -An -tu1'
  [ "$status" -eq 0 ]
  [ "${output//[[:space:]]/}" = '27' ]
}

@test "command -v succeeds for a builtin and fails, silently, for a missing command" {
  run_lab_c 'command -v cd >/dev/null'
  [ "$status" -eq 0 ]
  run_lab_c 'if command -v no-such-command-installer-lab; then echo found; else echo missing; fi'
  [ "$status" -eq 0 ]
  [ "$output" = missing ]
}

@test "a trap set inside a subshell runs at the subshell's end and leaves the parent's EXIT trap in place" {
  run_lab_c 'trap "printf parent" EXIT; ( trap "printf child-" EXIT ); printf "after-"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    # posh 0.14.1 skips the EXIT trap of a subshell whose only command is trap (measured in the Debian image).
    posh) [ "$output" = 'after-parent' ] ;;
    bash | zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox) [ "$output" = 'child-after-parent' ] ;;
    *) false ;;
  esac
  run_lab_c 'trap "printf parent" EXIT; ( trap "printf child-" EXIT; : ); printf "after-"'
  [ "$status" -eq 0 ]
  [ "$output" = 'child-after-parent' ]
}

@test "an EXIT trap set inside a function replaces the global one, except in native zsh where it runs at function exit" {
  run_lab_c 'trap "printf A" EXIT; f() { trap "printf B" EXIT; }; f; printf "-"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) [ "$output" = '-B' ] ;;
    zsh) [ "$output" = 'B-A' ] ;;
    *) false ;;
  esac
}
