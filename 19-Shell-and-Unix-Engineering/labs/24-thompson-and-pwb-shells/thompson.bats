#!/usr/bin/env bats
# Tests for the Thompson and PWB shell lab.
# seekctl.c reproduces the Sixth Edition `exit` and `goto` commands, v6glob.c the Sixth Edition /etc/glob.
# Both are compiled per test with "${CC:-cc}"; a missing compiler fails every test.

setup() {
  load ../lib/lab
  LAB="${BATS_TEST_DIRNAME}"
  SHOWARGS="${LAB}/../common/showargs.sh"
  export LC_ALL=C
  BIN="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${BIN}"
  build seekctl
  build v6glob
  SEEKCTL="${BIN}/seekctl"
  V6GLOB="${BIN}/v6glob"
  export SEEKCTL
}

build() {
  "${CC:-cc}" -std=c99 -O2 -Wall -Wextra -Werror -D_FORTIFY_SOURCE=2 -o "${BIN}/$1" "${LAB}/$1.c"
}

# Identify the measured read-ahead variants independently of their test output.
reads_ahead() {
  local family version path
  # lab_shell_family runs in a command substitution, so set LAB_SHELL_WORDS here for the lookup below
  lab_shell_words
  family=$(lab_shell_family)
  case ${family} in
    busybox) return 0 ;;
    dash)
      # Dash does not expose its version. Identify the installed package owning the binary.
      path=$(command -v "${LAB_SHELL_WORDS[0]}") || return 1
      if [ -x /sbin/apk ]; then
        version=$(/sbin/apk info --who-owns "${path}" 2>/dev/null) || return 1
        [[ ${version} == *' is owned by dash-0.5.12-r'* ]]
        return
      fi
      [ "${path}" -ef /usr/bin/dash ] || return 1
      version=$(dpkg-query -W -f='${Version}' dash 2>/dev/null) || return 1
      [[ ${version} == 0.5.12 || ${version} == 0.5.12-* ]]
      ;;
    *) return 1 ;;
  esac
}

# port_args DIR ARG...: run the V6 glob port in DIR, through the shell under test, on literal arguments.
port_args() {
  local dir=$1
  shift
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'cd "$1" || exit 99; shift; "$@"' sh "${dir}" "${V6GLOB}" "${SHOWARGS}" "$@"
}

# shell_args DIR WORDS: run showargs in DIR with WORDS written unquoted, so the shell under test expands them.
shell_args() {
  local dir=$1
  shift
  # shellcheck disable=SC2016 # $1 and $2 belong to the shell under test
  run_lab_c 'cd "$1" || exit 99; "$2" '"$*" sh "${dir}" "${SHOWARGS}"
}

make_files() {
  local dir=$1 name
  shift
  mkdir -p "${dir}"
  for name in "$@"; do
    : >"${dir}/${name}"
  done
}

# --- the shared offset of the script file: exit, goto, and what POSIX requires -----------------

@test "a child's seek to EOF stops a seek-following shell; read-ahead shells run the cached line" {
  # shellcheck disable=SC2016 # the script text is for the shell under test
  printf 'echo one\n"$SEEKCTL" exit\necho two\n' >"${BATS_TEST_TMPDIR}/exit.in"
  run_lab <"${BATS_TEST_TMPDIR}/exit.in"
  [ "${status}" -eq 0 ]
  if reads_ahead; then
    [ "${output}" = $'one\ntwo' ]
  else
    [ "${output}" = one ]
  fi
  # The control script differs only in not seeking, and then the last line runs.
  printf 'echo one\ntrue\necho two\n' >"${BATS_TEST_TMPDIR}/noseek.in"
  run_lab <"${BATS_TEST_TMPDIR}/noseek.in"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'one\ntwo' ]
}

@test "a backward seek repeats the loop; read-ahead shells reach the fall-through guard" {
  {
    printf 'set -- a b c\n'
    cat "${LAB}/loopdump.sh"
  } >"${BATS_TEST_TMPDIR}/loopdump.in"
  run_lab <"${BATS_TEST_TMPDIR}/loopdump.in"
  if reads_ahead; then
    [ "${status}" -eq 3 ]
    [ "${output}" = $'a b c\ngoto did not move the offset' ]
  else
    [ "${status}" -eq 0 ]
    [ "${output}" = $'a b c\nb c\nc' ]
  fi
}

@test "goto with an unknown label fails and the script continues after it" {
  # shellcheck disable=SC2016 # the script text is for the shell under test
  printf '"$SEEKCTL" goto nope\necho "status $?"\n' >"${BATS_TEST_TMPDIR}/nolabel.in"
  run_lab <"${BATS_TEST_TMPDIR}/nolabel.in"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'seekctl: goto: label not found\nstatus 1' ]
}

@test "tell sees the command boundary or the end of the read-ahead buffer" {
  local bytes expected
  # shellcheck disable=SC2016 # the script text is for the shell under test
  printf 'echo a\n"$SEEKCTL" tell\necho b\necho c\n' >"${BATS_TEST_TMPDIR}/tell.in"
  head -n 2 "${BATS_TEST_TMPDIR}/tell.in" >"${BATS_TEST_TMPDIR}/tell.head"
  if reads_ahead; then
    bytes=$(wc -c <"${BATS_TEST_TMPDIR}/tell.in")
  else
    bytes=$(wc -c <"${BATS_TEST_TMPDIR}/tell.head")
  fi
  expected=$((bytes))
  run_lab <"${BATS_TEST_TMPDIR}/tell.in"
  [ "${status}" -eq 0 ]
  [ "${output}" = $'a\n'"${expected}"$'\nb\nc' ]
}

@test "an external cat receives the remaining script text unless the shell has read ahead" {
  printf 'echo one\n/bin/cat\necho two\necho three\n' >"${BATS_TEST_TMPDIR}/cat.in"
  run_lab <"${BATS_TEST_TMPDIR}/cat.in"
  [ "${status}" -eq 0 ]
  if reads_ahead; then
    [ "${output}" = $'one\ntwo\nthree' ]
  else
    [ "${output}" = $'one\necho two\necho three' ]
  fi
}

@test "exit and goto refuse a standard input that cannot seek" {
  # shellcheck disable=SC2016 # the script text is for the shell under test
  run_lab < <(printf '"$SEEKCTL" exit\necho "exit status $?"\n"$SEEKCTL" goto x\necho "goto status $?"\n')
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  case "${lines[0]}" in
    "seekctl: exit: "*) ;;
    *) false ;;
  esac
  [ "${lines[1]}" = "exit status 1" ]
  case "${lines[2]}" in
    "seekctl: goto: "*) ;;
    *) false ;;
  esac
  [ "${lines[3]}" = "goto status 1" ]
}

@test "seekctl rejects an unknown mode" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c '"$1" bogus' sh "${SEEKCTL}"
  [ "${status}" -eq 2 ]
  [ "${output}" = "usage: seekctl exit | tell | goto LABEL" ]
}

# --- the V6 /etc/glob port against the shell under test ------------------------------------------

@test "patterns the V6 glob and POSIX share give the same sorted list" {
  make_files "${BATS_TEST_TMPDIR}/d" a.s ab.s b.s c.s x yy.z az bk cq .hidden
  local pairs=(
    '*|9 args: <a.s> <ab.s> <az> <b.s> <bk> <c.s> <cq> <x> <yy.z>'
    '[ab]*.s|3 args: <a.s> <ab.s> <b.s>'
    '?[zi-m]|2 args: <az> <bk>'
    '?|1 args: <x>'
    '.h*|1 args: <.hidden>'
  )
  local pair pattern expected
  for pair in "${pairs[@]}"; do
    pattern=${pair%%|*}
    expected=${pair#*|}
    port_args "${BATS_TEST_TMPDIR}/d" "${pattern}"
    [ "${status}" -eq 0 ]
    [ "${output}" = "${expected}" ]
    shell_args "${BATS_TEST_TMPDIR}/d" "${pattern}"
    [ "${status}" -eq 0 ]
    [ "${output}" = "${expected}" ]
  done
}

@test "matches come back in byte order, as compar() in glob.c sorts them" {
  make_files "${BATS_TEST_TMPDIR}/d" Z a c B
  port_args "${BATS_TEST_TMPDIR}/d" '*'
  [ "${output}" = "4 args: <B> <Z> <a> <c>" ]
  shell_args "${BATS_TEST_TMPDIR}/d" '*'
  [ "${output}" = "4 args: <B> <Z> <a> <c>" ]
}

@test "a directory part is honored: d1/f* lists d1/f in both" {
  make_files "${BATS_TEST_TMPDIR}/d/d1" f
  port_args "${BATS_TEST_TMPDIR}/d" 'd1/f*'
  [ "${output}" = "1 args: <d1/f>" ]
  shell_args "${BATS_TEST_TMPDIR}/d" 'd1/f*'
  [ "${output}" = "1 args: <d1/f>" ]
}

@test "V6 glob has no ! in a class: [!a] is the set {!, a}, POSIX negates it" {
  make_files "${BATS_TEST_TMPDIR}/d" '!' a b
  port_args "${BATS_TEST_TMPDIR}/d" '[!a]'
  [ "${output}" = "2 args: <!> <a>" ]
  shell_args "${BATS_TEST_TMPDIR}/d" '[!a]'
  [ "${output}" = "2 args: <!> <b>" ]
}

@test "V6 glob treats a trailing - in a class as a range to the bracket, so [a-] never matches" {
  make_files "${BATS_TEST_TMPDIR}/d" - a b
  port_args "${BATS_TEST_TMPDIR}/d" '[a-]'
  [ "${status}" -eq 1 ]
  [ "${output}" = "No match" ]
  shell_args "${BATS_TEST_TMPDIR}/d" '[a-]'
  [ "${output}" = "2 args: <-> <a>" ]
}

@test "V6 glob refuses an unterminated [, POSIX makes it match itself" {
  make_files "${BATS_TEST_TMPDIR}/d" '[x' y
  port_args "${BATS_TEST_TMPDIR}/d" '[x'
  [ "${status}" -eq 1 ]
  [ "${output}" = "No match" ]
  shell_args "${BATS_TEST_TMPDIR}/d" '[x'
  case $(lab_shell_family) in
    zsh)
      # native zsh rejects the pattern instead of matching it literally, and the error ends the shell
      [ "${status}" -eq 1 ]
      [[ ${output} == *": bad pattern: [x" ]]
      ;;
    *) [ "${output}" = "1 args: <[x>" ] ;;
  esac
}

@test "V6 glob expands only the last directory level: d*/f matches nothing, POSIX expands it" {
  make_files "${BATS_TEST_TMPDIR}/d/d1" f
  make_files "${BATS_TEST_TMPDIR}/d/d2" f
  port_args "${BATS_TEST_TMPDIR}/d" 'd*/f'
  [ "${status}" -eq 1 ]
  [ "${output}" = "No match" ]
  shell_args "${BATS_TEST_TMPDIR}/d" 'd*/f'
  [ "${output}" = "2 args: <d1/f> <d2/f>" ]
}

@test "a pattern with no match: V6 glob does not run the command, POSIX shells pass the pattern, zsh aborts" {
  make_files "${BATS_TEST_TMPDIR}/d" a
  port_args "${BATS_TEST_TMPDIR}/d" 'zzz*'
  [ "${status}" -eq 1 ]
  [ "${output}" = "No match" ]
  shell_args "${BATS_TEST_TMPDIR}/d" 'zzz*'
  case $(lab_shell_family) in
    zsh)
      [ "${status}" -ne 0 ]
      case "${output}" in
        *"no matches found"*) ;;
        *) false ;;
      esac
      ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      [ "${status}" -eq 0 ]
      [ "${output}" = "1 args: <zzz*>" ]
      ;;
    *) false ;;
  esac
}

@test "in V6 a pattern that matches nothing vanishes when another pattern matched" {
  make_files "${BATS_TEST_TMPDIR}/d" a b
  port_args "${BATS_TEST_TMPDIR}/d" 'a*' 'zzz*'
  [ "${status}" -eq 0 ]
  [ "${output}" = "1 args: <a>" ]
  shell_args "${BATS_TEST_TMPDIR}/d" 'a*' 'zzz*'
  case $(lab_shell_family) in
    zsh)
      [ "${status}" -ne 0 ]
      ;;
    bash | zsh-sh | dash | ksh93 | mksh | yash | busybox | posh)
      [ "${status}" -eq 0 ]
      [ "${output}" = "2 args: <a> <zzz*>" ]
      ;;
    *) false ;;
  esac
}

@test "V6 glob generates at most 522 bytes of names: 40 names of 9 bytes pass, 60 do not" {
  local i name
  mkdir -p "${BATS_TEST_TMPDIR}/small" "${BATS_TEST_TMPDIR}/big"
  for i in $(seq 1 60); do
    printf -v name 'f%08d' "${i}"
    : >"${BATS_TEST_TMPDIR}/big/${name}"
    if [ "${i}" -le 40 ]; then
      : >"${BATS_TEST_TMPDIR}/small/${name}"
    fi
  done
  port_args "${BATS_TEST_TMPDIR}/small" 'f*'
  [ "${status}" -eq 0 ]
  [ "${output%%:*}" = "40 args" ]
  port_args "${BATS_TEST_TMPDIR}/big" 'f*'
  [ "${status}" -eq 1 ]
  [ "${output}" = "Arg list too long" ]
  shell_args "${BATS_TEST_TMPDIR}/big" 'f*'
  [ "${status}" -eq 0 ]
  [ "${output%%:*}" = "60 args" ]
}

@test "v6glob needs a command and one argument, and reports a directory or command that is missing" {
  make_files "${BATS_TEST_TMPDIR}/d" a
  port_args "${BATS_TEST_TMPDIR}/d"
  [ "${status}" -eq 1 ]
  [ "${output}" = "Arg count" ]
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'cd "$1" && "$2" "$3" "$4"' sh "${BATS_TEST_TMPDIR}/d" "${V6GLOB}" "${SHOWARGS}" 'nodir/*'
  [ "${status}" -eq 1 ]
  [ "${output}" = "No directory" ]
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'cd "$1" && "$2" "$3" "$4"' sh "${BATS_TEST_TMPDIR}/d" "${V6GLOB}" "${BATS_TEST_TMPDIR}/no-such-command" 'a*'
  [ "${status}" -eq 1 ]
  [ "${output}" = "Command not found." ]
}

# --- PWB and Thompson semantics against what POSIX fixed --------------------------------------

@test "PWB gave && higher precedence than ||; POSIX gives them equal precedence, left to right" {
  run_lab_c 'true || false && echo X'
  [ "${status}" -eq 0 ]
  [ "${output}" = X ]
  # What the PWB manual describes (true || (false && echo X)) needs explicit grouping today.
  run_lab_c 'true || { false && echo X; }'
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "PWB shift n discards only argument n; POSIX shift n discards the first n" {
  run_lab_c 'set -- a b c; shift 2; echo "$*"'
  [ "${output}" = c ]
}

@test "Thompson substitution is text pasted into the command line; a modern expansion is not parsed" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'set -- "a; echo injected"; eval "echo $1"; echo "$1"'
  [ "${lines[0]}" = a ]
  [ "${lines[1]}" = injected ]
  [ "${lines[2]}" = "a; echo injected" ]
}

@test "an executable text file uses ENOEXEC fallback; ksh93u+m 1.0.10 may crash on it" {
  local version
  ulimit -c 0
  mkdir -p "${BATS_TEST_TMPDIR}/d"
  printf 'echo ran\n' >"${BATS_TEST_TMPDIR}/d/noshebang"
  chmod +x "${BATS_TEST_TMPDIR}/d/noshebang"
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'cd "$1" && ./noshebang; echo "status $?"' sh "${BATS_TEST_TMPDIR}/d"
  [ "${status}" -eq 0 ]
  version=$(lab_shell_version)
  case ${version} in
    *93u+m/1.0.10 | *93u+m/1.0.10\ *)
      # 1.0.10 corrupts its heap on this path, and the symptom depends on how many variables the shell
      # holds (measured in the Debian 13 image, 2026-12): an abort in realloc before the script runs
      # (status 262), a memory fault after it ran (status 267), or, with a large environment such as
      # the one bats passes, a clean run. Each outcome is matched exactly.
      if [[ ${output} == *'realloc(): invalid pointer'* ]]; then
        [ "${lines[${#lines[@]} - 1]}" = 'status 262' ]
        [[ ${output} != $'ran\n'* && ${output} != *$'\nran\n'* ]]
        echo "ksh93u+m 1.0.10: aborted in realloc" >&3
      elif [[ ${output} == *'Memory fault'* ]]; then
        [ "${lines[0]}" = ran ]
        [ "${lines[${#lines[@]} - 1]}" = 'status 267' ]
        echo "ksh93u+m 1.0.10: memory fault after running the script" >&3
      else
        [ "${output}" = $'ran\nstatus 0' ]
        echo "ksh93u+m 1.0.10: ran cleanly in this environment" >&3
      fi
      ;;
    *) [ "${output}" = $'ran\nstatus 0' ] ;;
  esac
}

@test "the colon command, the Thompson label, expands its arguments in POSIX" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c ': ${v:=colon-set}; echo "$v"'
  [ "${output}" = colon-set ]
}

@test "a missing command ends with status 127 and the script goes on; V6 aborted by seeking fd 0 to the end" {
  # shellcheck disable=SC2016 # the code belongs to the shell under test
  run_lab_c 'no-such-command-xyz-lab; echo "status $?"; echo after'
  [ "${status}" -eq 0 ]
  [ "${lines[1]}" = "status 127" ]
  [ "${lines[2]}" = after ]
}

@test "demo.sh prints the output shown in the note" {
  mkdir -p "${BATS_TEST_TMPDIR}/tmp"
  lab_shell_words
  TMPDIR="${BATS_TEST_TMPDIR}/tmp" run_lab "${LAB}/demo.sh" "${SEEKCTL}" "${V6GLOB}" "${SHOWARGS}" "${LAB_SHELL_WORDS[@]}"
  local loop glob
  if reads_ahead; then
    [ "${status}" -eq 3 ]
    loop=$'a b c\ngoto did not move the offset'
  else
    [ "${status}" -eq 0 ]
    loop=$'a b c\nb c\nc'
  fi
  glob=$(
    cat <<'WANT'
== [!a] over the files !, a, b
v6glob: 2 args: <!> <a>
shell:  2 args: <!> <b>
== d*/f over d1/f and d2/f
v6glob: No match
shell:  2 args: <d1/f> <d2/f>
WANT
  )
  [ "${output}" = '== loopdump a b c, with the script on standard input'$'\n'"${loop}"$'\n'"${glob}" ]
}
