#!/usr/bin/env bats
# Tests for drills.sh: every drill line is a model answer, asserted exactly per shell family.
# shellcheck disable=SC2016 # probes and expected values are literal shell text
# Every family has its measured value asserted, except `echo -n` in ksh93, mksh, busybox, and posh,
# which POSIX leaves implementation-defined and which was not measured there.

setup() {
  load ../lib/lab
  DRILLS="$BATS_TEST_DIRNAME/drills.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
}

# drill NAME: run one drill under the shell under test; the output lines are then in "$lines".
drill() {
  run_lab "$DRILLS" "$1"
  [ "$status" -eq 0 ]
}

# got LABEL: print the text after "LABEL: " from the drill output.
got() {
  local l
  for l in "${lines[@]}"; do
    case $l in
      "$1: "*)
        printf '%s\n' "${l#"$1: "}"
        return 0
        ;;
      *) ;;
    esac
  done
  printf 'no output line for %s\n' "$1" >&2
  return 1
}

# expect LABEL VALUE...: the drill's value for LABEL must equal one of the VALUEs.
expect() {
  local label=$1 v w
  shift
  v=$(got "$label") || return 1
  for w in "$@"; do
    [ "$v" = "$w" ] && return 0
  done
  printf 'drill %s: got <%s>, want one of: %s\n' "$label" "$v" "$*" >&2
  return 1
}

# in_posix_mode: succeed when the shell under test reports "set -o posix" in `set +o` (bash POSIX mode).
in_posix_mode() {
  run_lab_c 'case $(set +o) in *"set -o posix"*) exit 0 ;; esac; exit 1'
  [ "$status" -eq 0 ]
}

@test "an unknown or missing drill name exits 2 with usage on stderr" {
  run_lab "$DRILLS" nonesuch
  [ "$status" -eq 2 ]
  run_lab "$DRILLS"
  [ "$status" -eq 2 ]
}

@test "every drill line ends with the exit status of its subshell" {
  for name in glob ifs scope errexit status echo prefix arith case heredoc trap func; do
    drill "$name"
    for l in "${lines[@]}"; do
      case $l in
        *": "*" ["[0-9]*"]") ;;
        *)
          printf '%s: malformed line <%s>\n' "$name" "$l" >&2
          false
          ;;
      esac
    done
  done
}

@test "glob: quoting, assignment, and an empty expansion are shell-independent" {
  drill glob
  expect quoted '1 args: <*.txt> [0]'
  expect literal '1 args: <*.txt> [0]'
  expect assign-quoted '1 args: <*.txt> [0]'
  expect assign-unquoted '*.txt [0]'
  expect empty '0 args: [0]'
  expect empty-quoted '1 args: <> [0]'
}

@test "glob: an unquoted expansion is split then globbed, except in native zsh" {
  drill glob
  case $(lab_shell_family) in
    zsh)
      expect unquoted '1 args: <*.txt> [0]'
      expect noglob '1 args: <*.txt> [0]'
      ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      expect unquoted '2 args: <a.txt> <b.txt> [0]'
      expect noglob '1 args: <*.txt> [0]'
      ;;
    *) false ;;
  esac
}

@test "glob: the drill removes its scratch directory" {
  drill glob
  leftovers=$(ls -A "$TMPDIR")
  [ -z "$leftovers" ]
}

@test "ifs: \"\$*\", \"\$@\", an unset IFS, and an embedded \"\$@\" follow the spec" {
  drill ifs
  expect star-colon '1 args: <a b:c> [0]'
  expect at-colon '2 args: <a b> <c> [0]'
  expect star-unquoted '2 args: <a b> <c> [0]'
  expect star-unset '1 args: <a b c> [0]'
  expect at-none '0 args: [0]'
  expect at-embedded '2 args: <xa> <by> [0]'
}

@test "ifs: a non-whitespace IFS delimiter terminates a field and the last one adds none" {
  drill ifs
  case $(lab_shell_family) in
    zsh)
      expect colon-lead '1 args: <:a::b:> [0]'
      expect mixed '1 args: <a : b> [0]'
      expect blanks '1 args: <   > [0]'
      ;;
    zsh-sh)
      # measured with zsh 5.9.2: sh emulation keeps a trailing empty field the POSIX algorithm drops
      expect colon-lead '5 args: <> <a> <> <b> <> [0]'
      expect mixed '2 args: <a> <b> [0]'
      expect blanks '0 args: [0]'
      ;;
    bash | yash | busybox | posh | mksh | ksh93 | dash)
      expect colon-lead '4 args: <> <a> <> <b> [0]'
      expect mixed '2 args: <a> <b> [0]'
      expect blanks '0 args: [0]'
      ;;
    *) false ;;
  esac
}

@test "scope: subshell, group, command substitution, cd, and \$\$ are shell-independent" {
  drill scope
  expect subshell '0 [0]'
  expect group '2 [0]'
  expect cmdsub '0 5 [0]'
  expect cd 'kept [0]'
  expect pid 'same [0]'
}

@test "scope: the last stage of a pipeline runs in a subshell except in ksh93 and native zsh" {
  drill scope
  case $(lab_shell_family) in
    bash | zsh-sh | dash | busybox | mksh | posh | yash)
      expect pipe-read 'unset [0]'
      expect pipe-read-brace 'in:hi/out:unset [0]'
      ;;
    zsh | ksh93)
      expect pipe-read 'b [0]'
      expect pipe-read-brace 'in:hi/out:hi [0]'
      ;;
    *) false ;;
  esac
}

@test "errexit: the exceptions POSIX lists keep a failing command from exiting the shell" {
  drill errexit
  expect and-list 'reached [0]'
  expect func-or 'in-f [0]'
  expect pipe-sub 'two [0]'
  expect bang 'after-bang [0]'
  expect if-cond 'after-if [0]'
}

@test "errexit: a failing last AND-OR command or assignment with a failing substitution exits, except last-and in posh" {
  drill errexit
  case $(lab_shell_family) in
    # posh 0.14.1 exempts the entire && list from errexit, even its final command.
    posh) expect last-and 'reached [0]' ;;
    bash | zsh | zsh-sh | dash | ksh93 | mksh | yash | busybox) expect last-and ' [1]' ;;
    *) false ;;
  esac
  expect assign-cmdsub ' [1]'
}

@test "errexit: a command substitution in an argument inherits -e only where POSIX says" {
  case $(lab_shell_family) in
    bash)
      # bash clears -e inside a command substitution unless POSIX mode is on (bash 3.2 and 5.3 measured)
      if in_posix_mode; then
        want='two [0]'
      else
        want='one two [0]'
      fi
      drill errexit
      expect cmdsub-arg "$want"
      ;;
    zsh | zsh-sh | dash | ksh93)
      drill errexit
      expect cmdsub-arg 'two [0]'
      ;;
    mksh | yash | posh)
      drill errexit
      expect cmdsub-arg 'two [0]'
      ;;
    busybox)
      drill errexit
      expect cmdsub-arg 'one two [0]'
      ;;
    *) false ;;
  esac
}

@test "status: an assignment takes the status of its last substitution, export does not" {
  drill status
  expect assign '3 [0]'
  expect two-assign '4 [0]'
  expect export '0 [0]'
}

@test "status: ! negates, and a pipeline reports its last stage" {
  drill status
  expect bang-true '1 [0]'
  expect bang-false '0 [0]'
  expect pipe-last '0 [0]'
  expect pipe-first '1 [0]'
}

@test "status: pipefail makes the pipeline report the failure when the shell has it; otherwise set aborts the subshell" {
  drill status
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash | busybox) expect pipefail '1 [0]' ;;
    # set is a special built-in (XCU 2.15), so an unsupported -o pipefail aborts the subshell before false | true runs.
    posh) expect pipefail ' [1]' ;;
    dash)
      want=$(lab_dash_pipefail)
      if [ "$want" = yes ]; then
        expect pipefail '1 [0]'
      else
        expect pipefail ' [2]'
      fi
      ;;
    *) false ;;
  esac
}

@test "status: a child killed by SIGTERM is reported as 128+15, 256+15 in ksh93, 384+15 in yash" {
  drill status
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) expect signal '143 [0]' ;;
    ksh93) expect signal '271 [0]' ;;
    yash) expect signal '399 [0]' ;;
    *) false ;;
  esac
}

@test "echo: printf is portable, echo is not" {
  drill echo
  expect printf-escape 'a\tb [0]'
  expect printf-recycle '<a><b><c> [0]'
  expect printf-none '<> [0]'
  tab=$(printf '\t')
  expect printf-format "a${tab}b [0]"
}

@test "echo: backslash handling and -n differ by shell and build" {
  tab=$(printf '\t')
  family=$(lab_shell_family)
  version=$(lab_shell_version)
  xpg=no
  if in_posix_mode; then
    case $version in 3.2*) xpg=yes ;; *) ;; esac
  fi
  drill echo
  case $family in
    bash)
      # bash 3.2 as sh (macOS /bin/sh) turns on xpg_echo: it interprets escapes and prints -n
      if [ "$xpg" = yes ]; then
        expect echo-escape "a${tab}b [0]"
        expect echo-n '-n x/y [0]'
      else
        expect echo-escape 'a\tb [0]'
        expect echo-n 'xy [0]'
      fi
      ;;
    zsh | dash)
      expect echo-escape "a${tab}b [0]"
      expect echo-n 'xy [0]'
      ;;
    zsh-sh)
      expect echo-escape 'a\tb [0]'
      expect echo-n 'xy [0]'
      ;;
    ksh93 | busybox)
      # POSIX makes both implementation-defined; ksh93u+ 2012 and u+m 1.0.10 and BusyBox ash print literal
      expect echo-escape 'a\tb [0]'
      expect echo-n 'xy [0]' '-n x/y [0]'
      ;;
    mksh | posh)
      expect echo-escape "a${tab}b [0]"
      expect echo-n 'xy [0]' '-n x/y [0]'
      ;;
    yash)
      expect echo-escape "a${tab}b [0]"
      expect echo-n '-n x/y [0]'
      ;;
    *) false ;;
  esac
}

@test "prefix: an assignment before an external command or a child's environment is temporary" {
  drill prefix
  expect external 'unset [0]'
  expect child '1 [0]'
  expect child-order '2/1 [0]'
  expect expand-order '1 [0]'
  expect cmdword-order '1 [0]'
}

@test "prefix: an assignment before a special built-in persists where the shell follows POSIX" {
  case $(lab_shell_family) in
    bash)
      if in_posix_mode; then
        want='1 [0]'
      else
        want='unset [0]'
      fi
      drill prefix
      expect special "$want"
      ;;
    zsh)
      drill prefix
      expect special 'unset [0]'
      ;;
    zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      drill prefix
      expect special '1 [0]'
      ;;
    *) false ;;
  esac
}

@test "prefix: whether an assignment before a function call persists is unspecified" {
  drill prefix
  case $(lab_shell_family) in
    bash | zsh | dash) expect function 'unset [0]' ;;
    zsh-sh | ksh93) expect function '1 [0]' ;;
    mksh | yash | busybox | posh) expect function 'unset [0]' ;;
    *) false ;;
  esac
}

@test "arith: division and remainder truncate toward zero, and logic yields 0 or 1" {
  drill arith
  expect div '3 -3 -1 1 [0]'
  expect shift '8 -4 [0]'
  expect logic '0 1 0 [0]'
  expect ternary '2 [0]'
}

@test "arith: a leading zero is octal in bash and dash, decimal in native zsh, ksh93, and mksh" {
  drill arith
  case $(lab_shell_family) in
    bash | zsh-sh | dash | yash | busybox | posh) expect leading-zero '9 [0]' ;;
    zsh | ksh93 | mksh) expect leading-zero '11 [0]' ;;
    *) false ;;
  esac
}

@test "case: quoting a pattern makes it literal, and the first match wins" {
  drill case
  expect quoted 'none [0]'
  expect literal 'literal [0]'
  expect first-wins 'one [0]'
  expect empty 'empty [0]'
}

@test "case: an unquoted expansion in a pattern is a glob, except in native zsh" {
  drill case
  case $(lab_shell_family) in
    zsh) expect glob 'none [0]' ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh) expect glob 'glob [0]' ;;
    *) false ;;
  esac
}

@test "heredoc: an unquoted delimiter expands, a quoted one does not, <<- strips tabs" {
  drill heredoc
  expect plain 'v=1 $x 2 [0]'
  # shellcheck disable=SC2016 # the expected text is literal shell syntax
  expect quoted 'v=$x \$x $((1 + 1)) [0]'
  expect tabs 'indented [0]'
}

@test "trap: an EXIT trap runs once in the shell that set it, not in its subshells" {
  drill trap
  expect exit-trap 'sub/T [0]'
  expect exit-status 'T [4]'
  expect exit-in-trap ' [9]'
}

@test "func: variables are global, positional parameters are restored, recursion shares n" {
  drill func
  expect global '2 [0]'
  expect args 'inner/outer [0]'
  expect return '3 [0]'
  expect recursion '0/0/0 [0]'
}
