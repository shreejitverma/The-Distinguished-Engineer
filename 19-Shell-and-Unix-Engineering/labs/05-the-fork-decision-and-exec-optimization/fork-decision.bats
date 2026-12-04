#!/usr/bin/env bats
# The fork decision: when does a shell create a child for a command, and when does it
# replace itself (or its subshell) with the command instead?
#
# Method: every scenario prints "top PID" (the pid of the shell under test, which POSIX requires
# `$$` to keep naming inside subshells) and then runs forkdepth-probe.sh once.
# The probe prints its own pid and ppid.
#   probe pid == top pid       -> depth 0: the shell exec'd the probe in place, no fork
#   probe ppid == top pid      -> depth 1: one fork between the shell and the probe
#   anything else              -> depth 2: two or more forks (for example a subshell plus a child)
# Expectations are per shell family; a family that is not asserted explicitly fails loudly.
# Values for yash, BusyBox ash, mksh, posh, ksh93u+m and Debian's dash were measured with these
# scenarios in the shell matrix images (Alpine 3.22, Debian 13), not on the authoring machine.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/forkdepth-probe.sh"
  export PROBE
}

# dash_elision_depth: print the depth a dash build gives for a command it may exec in place.
# Debian's dash carries debian/patches/0004 (2011), which calls evalstring(minusc, 0) instead of
# passing EV_EXIT, so the Debian build (and Debian's /bin/sh) never execs a -c command in place;
# upstream dash and Alpine's build do. The patch changes nothing else a script can observe, so
# the build is identified by its package owner.
dash_elision_depth() {
  local path resolved package
  lab_shell_words
  path=$(command -v "${LAB_SHELL_WORDS[0]}") || path=${LAB_SHELL_WORDS[0]}
  resolved=$(readlink -f "$path" 2>/dev/null) && path=$resolved
  if package=$(dpkg-query -S "$path" 2>/dev/null); then
    case $package in
      dash:*)
        echo 1
        return
        ;;
      *) ;;
    esac
  fi
  echo 0
}

# scenario_code NAME: print the code to run under the shell under test.
# Every scenario starts by printing the shell's pid and runs "$PROBE" exactly once.
# shellcheck disable=SC2016 # the expansions belong to the shell under test
scenario_code() {
  local top='printf "top %s\n" "$$"'
  case $1 in
    tail) printf '%s; "$PROBE"\n' "$top" ;;
    notlast) printf '%s; "$PROBE"; :\n' "$top" ;;
    exec) printf '%s; exec "$PROBE"\n' "$top" ;;
    bg) printf '%s; "$PROBE" & wait\n' "$top" ;;
    and) printf '%s && "$PROBE"\n' "$top" ;;
    sub) printf '%s; ( "$PROBE" )\n' "$top" ;;
    redir) printf '%s; "$PROBE" 2>&1\n' "$top" ;;
    comsub) printf '%s; echo "$("$PROBE")"\n' "$top" ;;
    exittrap) printf 'trap "echo trap-ran" EXIT; %s; "$PROBE"\n' "$top" ;;
    *) return 1 ;;
  esac
}

# depth_of NAME: run scenario NAME under the shell under test and set DEPTH to 0, 1 or 2 (2 means
# two or more forks).
# It fails unless the scenario exited 0 and the probe ran exactly once.
depth_of() {
  local code line family version top="" pid="" ppid="" probes=0
  code=$(scenario_code "$1")
  run_lab_c "$code"
  if [ "$status" -ne 0 ]; then
    printf 'scenario %s: status %s, output: %s\n' "$1" "$status" "$output" >&2
    return 1
  fi
  while IFS= read -r line; do
    case $line in
      "top "*) top=${line#top } ;;
      "probe "*)
        probes=$((probes + 1))
        read -r _ pid ppid <<<"$line"
        ;;
      *) ;;
    esac
  done <<<"$output"
  if [ "$probes" -ne 1 ] || [ -z "$top" ]; then
    printf 'scenario %s: probes=%s top=%s, output: %s\n' "$1" "$probes" "$top" "$output" >&2
    return 1
  fi
  if [ "$pid" = "$top" ]; then
    DEPTH=0
  elif [ "$ppid" = "$top" ]; then
    DEPTH=1
  else
    DEPTH=2
  fi
  family=$(lab_shell_family)
  version=$(lab_shell_version)
  echo "# $1: depth $DEPTH under $family $version" >&3
}

# expect_depth NAME WANT: depth_of NAME must give WANT.
expect_depth() {
  depth_of "$1" || return 1
  if [ "$DEPTH" -ne "$2" ]; then
    printf 'scenario %s: depth %s, wanted %s\n' "$1" "$DEPTH" "$2" >&2
    return 1
  fi
}

@test "the last command of a -c list takes over the shell only where the fork is elided" {
  local want
  case $(lab_shell_family) in
    # bash 5.1 added the `;` connector to the -c optimization (NEWS, bash-5.1); 5.0 and older fork.
    bash)
      case $(lab_shell_version) in
        [34].* | 5.0*) want=1 ;;
        5.* | [6-9].*) want=0 ;;
        *) false ;;
      esac
      ;;
    dash) want=$(dash_elision_depth) ;;
    zsh | zsh-sh | ksh93 | yash | busybox) want=0 ;;
    # mksh marks only a -c string that is a single simple command with no C_QUOTE character
    # (DOTCOMEXEC), and these scenarios contain `$`, `"` and `;`; posh forks even a single command.
    mksh | posh) want=1 ;;
    *) false ;;
  esac
  expect_depth tail "$want"
}

@test "a command that is not last always costs one fork" {
  case $(lab_shell_family) in
    bash | dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh) ;;
    *) false ;;
  esac
  expect_depth notlast 1
}

@test "the exec builtin never forks" {
  case $(lab_shell_family) in
    bash | dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh) ;;
    *) false ;;
  esac
  expect_depth exec 0
}

@test "a background command costs exactly one fork" {
  case $(lab_shell_family) in
    bash | dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh) ;;
    *) false ;;
  esac
  expect_depth bg 1
}

@test "the right side of && takes over the shell where the fork is elided" {
  local want
  case $(lab_shell_family) in
    # bash 4.4 elides the right side of && and || (NEWS, bash-4.4); 3.x and 4.0 to 4.3 fork.
    bash)
      case $(lab_shell_version) in
        3.* | 4.[0-3]*) want=1 ;;
        4.* | 5.* | [6-9].*) want=0 ;;
        *) false ;;
      esac
      ;;
    dash) want=$(dash_elision_depth) ;;
    zsh | zsh-sh | ksh93 | yash | busybox) want=0 ;;
    mksh | posh) want=1 ;;
    *) false ;;
  esac
  expect_depth and "$want"
}

@test "a subshell around one command costs one fork in bash and none in shells that exec the subshell itself" {
  local want
  case $(lab_shell_family) in
    bash | mksh | posh) want=1 ;;
    dash) want=$(dash_elision_depth) ;;
    zsh | zsh-sh | ksh93 | yash | busybox) want=0 ;;
    *) false ;;
  esac
  expect_depth sub "$want"
}

@test "a redirection on the last command blocks the elision in bash and yash but not in dash, zsh, ksh93 or BusyBox" {
  local want
  case $(lab_shell_family) in
    # yash execs in place only when no descriptor was saved for undoing (savefd == NULL).
    bash | yash | mksh | posh) want=1 ;;
    dash) want=$(dash_elision_depth) ;;
    zsh | zsh-sh | ksh93 | busybox) want=0 ;;
    *) false ;;
  esac
  expect_depth redir "$want"
}

@test "the last command of a command substitution takes over the substitution's subshell" {
  local want
  case $(lab_shell_family) in
    # bash 5.1 resets parse_and_execute_level in command_substitute; before that the comsub forks twice.
    bash)
      case $(lab_shell_version) in
        [34].* | 5.0*) want=2 ;;
        5.* | [6-9].*) want=1 ;;
        *) false ;;
      esac
      ;;
    dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh) want=1 ;;
    *) false ;;
  esac
  expect_depth comsub "$want"
}

@test "an EXIT trap keeps the shell alive, and the trap still runs after the command" {
  case $(lab_shell_family) in
    bash | dash | zsh | zsh-sh | ksh93 | yash | busybox | mksh | posh) ;;
    *) false ;;
  esac
  expect_depth exittrap 1
  [ "${lines[${#lines[@]} - 1]}" = "trap-ran" ]
}

@test "a missing last command is 127 and a non-executable one is 126, even where the shell execs it in place" {
  printf 'echo not-run\n' >"$BATS_TEST_TMPDIR/not-executable"
  chmod 644 "$BATS_TEST_TMPDIR/not-executable"
  NOTEXEC="$BATS_TEST_TMPDIR/not-executable"
  MISSING="$BATS_TEST_TMPDIR/does-not-exist"
  export NOTEXEC MISSING
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c ': ; "$MISSING"'
  [ "$status" -eq 127 ]
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c ': ; "$NOTEXEC"'
  [ "$status" -eq 126 ]
  [[ $output != *not-run* ]]
}

@test "a last command without a shebang is still run as a script by the shell" {
  printf 'echo script-ran\n' >"$BATS_TEST_TMPDIR/no-shebang"
  chmod 755 "$BATS_TEST_TMPDIR/no-shebang"
  NOSHEBANG="$BATS_TEST_TMPDIR/no-shebang"
  export NOSHEBANG
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c ': ; "$NOSHEBANG"'
  [ "$status" -eq 0 ]
  [ "$output" = "script-ran" ]
}
