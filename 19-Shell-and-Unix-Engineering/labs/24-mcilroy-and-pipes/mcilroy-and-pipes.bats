#!/usr/bin/env bats
# Lab for McIlroy and Pipes: the six-stage word-frequency pipeline, the coroutine sieve,
# pipe(2) behavior measured by a C probe, and the POSIX pipeline rules under each shell.
# shellcheck disable=SC2016 # every code string below is meant to expand in the shell under test

setup_file() {
  "${CC:-cc}" -Wall -Wextra -Werror -o "${BATS_FILE_TMPDIR}/sieve" "${BATS_TEST_DIRNAME}/sieve.c"
  "${CC:-cc}" -Wall -Wextra -Werror -o "${BATS_FILE_TMPDIR}/pipeprobe" "${BATS_TEST_DIRNAME}/pipeprobe.c"
}

setup() {
  load ../lib/lab
  WORDFREQ="${BATS_TEST_DIRNAME}/wordfreq.sh"
  SIEVE="${BATS_FILE_TMPDIR}/sieve"
  PROBE="${BATS_FILE_TMPDIR}/pipeprobe"
}

# pipe_kind: set PIPE_KIND to what the shell under test joins pipeline stages with, probed through
# /dev/stdin of a stage: socket (ksh93u+m on Linux uses socketpair(2)) or pipe.
pipe_kind() {
  run_lab_c ': | if [ -S /dev/stdin ]; then echo socket; else echo pipe; fi'
  [ "${status}" -eq 0 ]
  PIPE_KIND=${output}
}

# --- Bentley and McIlroy, CACM June 1986 ---

@test "wordfreq: six stages fold case, count, and rank words" {
  printf 'The the THE cat Cat dog\n' >"${BATS_TEST_TMPDIR}/in.txt"
  run_lab "${WORDFREQ}" 2 "${BATS_TEST_TMPDIR}/in.txt"
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  # uniq -c pads its count differently in GNU and BSD, so read the fields instead of comparing text
  read -r count word <<<"${lines[0]}"
  [ "${count} ${word}" = "3 the" ]
  read -r count word <<<"${lines[1]}"
  [ "${count} ${word}" = "2 cat" ]
}

@test "wordfreq: the sixth stage keeps exactly K lines" {
  printf 'a a a b b c d\n' >"${BATS_TEST_TMPDIR}/in.txt"
  run_lab "${WORDFREQ}" 3 "${BATS_TEST_TMPDIR}/in.txt"
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  run_lab "${WORDFREQ}" 1 "${BATS_TEST_TMPDIR}/in.txt"
  [ "${#lines[@]}" -eq 1 ]
}

@test "wordfreq: an apostrophe splits a word because stage 1 keeps only letters" {
  printf "it's\n" >"${BATS_TEST_TMPDIR}/in.txt"
  run_lab "${WORDFREQ}" 9 "${BATS_TEST_TMPDIR}/in.txt"
  [ "${status}" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  read -r _ first <<<"${lines[0]}"
  read -r _ second <<<"${lines[1]}"
  case "${first} ${second}" in
    "it s" | "s it") ;;
    *) false ;;
  esac
}

@test "wordfreq: reads standard input when given no file" {
  run_lab_c 'printf "x y x\n" | "$1" 1' _ "${WORDFREQ}"
  [ "${status}" -eq 0 ]
  read -r count word <<<"${lines[0]}"
  [ "${count} ${word}" = "2 x" ]
}

# --- McIlroy's coroutine sieve: one process and one pipe per prime ---

@test "sieve: the primes up to 50 come out of a chain of culling processes" {
  run_lab_c '"$1" 50 2>"$2"' _ "${SIEVE}" "${BATS_TEST_TMPDIR}/err"
  [ "${status}" -eq 0 ]
  [ "${lines[*]}" = "2 3 5 7 11 13 17 19 23 29 31 37 41 43 47" ]
  # 15 primes, one cull process each, plus the source
  err=$(<"${BATS_TEST_TMPDIR}/err")
  [ "${err}" = "processes=16" ]
}

@test "sieve: the pipeline length follows the prime count" {
  run_lab_c '"$1" 100 2>"$2" | wc -l' _ "${SIEVE}" "${BATS_TEST_TMPDIR}/err"
  [ "${status}" -eq 0 ]
  [ "$((output))" -eq 25 ]
  err=$(<"${BATS_TEST_TMPDIR}/err")
  [ "${err}" = "processes=26" ]
}

@test "sieve: a limit below 2 is a usage error" {
  run_lab_c '"$1" 1' _ "${SIEVE}"
  [ "${status}" -eq 64 ]
}

# --- pipe(2) measured by the C probe ---

@test "pipe: the buffer holds more than the 4096 bytes of Sixth Edition and matches F_GETPIPE_SZ where it exists" {
  run_lab_c '"$1" capacity' _ "${PROBE}"
  [ "${status}" -eq 0 ]
  filled=${lines[0]#filled=}
  reported=${lines[1]#F_GETPIPE_SZ=}
  [ "${filled}" -gt 4096 ]
  case $(uname -s) in
    Linux) [ "${filled}" = "${reported}" ] ;;
    Darwin)
      [ "${reported}" = unsupported ]
      [ "${filled}" -eq 65536 ]
      ;;
    *) false ;;
  esac
}

@test "pipe: the read end cannot be written and has nothing to read yet (two descriptors, one direction each)" {
  run_lab_c '"$1" ends' _ "${PROBE}"
  [ "${status}" -eq 0 ]
  # EBADF is 9 on both; EAGAIN is 11 on Linux and 35 on macOS
  [ "${lines[0]}" = "write-on-read-end=-1 errno=9" ]
  case $(uname -s) in
    Linux) [ "${lines[1]}" = "read-after-that=-1 errno=11" ] ;;
    Darwin) [ "${lines[1]}" = "read-after-that=-1 errno=35" ] ;;
    *) false ;;
  esac
}

@test "pipe: a reader sees no end of file until every write descriptor is closed" {
  run_lab_c '"$1" eof' _ "${PROBE}"
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "writer-open: poll=0" ]
  [ "${lines[1]}" = "writer-closed: poll=1" ]
  [ "${lines[2]}" = "read=0" ]
}

@test "pipe: a write with no reader kills the writer with SIGPIPE (signal 13)" {
  run_lab_c '"$1" sigpipe' _ "${PROBE}"
  [ "${status}" -eq 0 ]
  [ "${output}" = "child killed by signal 13" ]
}

@test "pipe: with SIGPIPE ignored the same write fails with EPIPE (errno 32)" {
  run_lab_c '"$1" epipe' _ "${PROBE}"
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "write=-1 errno=32" ]
  [ "${lines[1]}" = "child exited 2" ]
}

# --- POSIX 2.9.2 pipelines under the shell under test ---

@test "pipeline: the exit status is the status of the last command" {
  run_lab_c 'false | true; echo $?; true | false; echo $?'
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = 0 ]
  [ "${lines[1]}" = 1 ]
}

@test "pipeline: a leading ! negates the status" {
  run_lab_c '! true | false; echo $?; ! false | true; echo $?'
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = 0 ]
  [ "${lines[1]}" = 1 ]
}

@test "pipeline: pipefail is accepted exactly where the shell implements it, and then follows the POSIX table" {
  run_lab_c 'set -o pipefail'
  if [ "${status}" -ne 0 ]; then
    # a shell without pipefail (posh, Alpine dash 0.5.12) rejects the option and keeps last-stage status
    run_lab_c '(exit 3) | true; echo $?'
    [ "${output}" = 0 ]
  else
    run_lab_c 'set -o pipefail; (exit 3) | (exit 5) | true; echo $?; (exit 3) | true | (exit 0); echo $?; ! (exit 3) | true; echo $?; ! true | true; echo $?'
    [ "${status}" -eq 0 ]
    [ "${lines[*]}" = "5 3 0 1" ]
  fi
}

@test "pipeline: stages run concurrently, so a consumer that quits ends an endless producer" {
  pipe_kind
  run_lab_c 'yes | head -n 3'
  [ "${status}" -eq 0 ]
  [ "${lines[*]:0:3}" = "y y y" ]
  if [ "${PIPE_KIND}" = socket ]; then
    # Over a socket, yes fails with ECONNRESET when head closed with bytes still unread, and is
    # killed by SIGPIPE when head had read all that was queued; which one happens is a race.
    [ "${#lines[@]}" -eq 3 ] || [ "${lines[*]:3}" = "yes: standard output: Connection reset by peer" ]
  else
    [ "${#lines[@]}" -eq 3 ]
  fi
}

@test "pipeline: the producer dies of SIGPIPE and pipefail reports it in the shell's own encoding" {
  pipe_kind
  run_lab_c 'set -o pipefail'
  if [ "${status}" -ne 0 ]; then
    run_lab_c 'yes | head -c 1 >/dev/null; echo $?'
    [ "${output}" = 0 ]
  elif [ "${PIPE_KIND}" = socket ]; then
    # Over a socketpair, yes gets ECONNRESET (exit 1 with diagnostic) if head closes with unread
    # bytes before yes enters write(2), or SIGPIPE (256 + 13 = 269) if yes is already inside
    # write(2) when the peer shuts down.
    run_lab_c 'set -o pipefail; yes | head -c 1 >/dev/null; echo $?'
    [ "${status}" -eq 0 ]
    case ${output} in
      $'yes: standard output: Connection reset by peer\n1' | 269) ;;
      *) false ;;
    esac
    # A death by SIGPIPE itself is still encoded as 256 + 13 there.
    run_lab_c '/bin/sh -c "kill -s PIPE \$\$"; echo $?'
    [ "${output}" = 269 ]
  else
    run_lab_c 'set -o pipefail; yes | head -c 1 >/dev/null; echo $?'
    [ "${status}" -eq 0 ]
    case $(lab_shell_family) in
      bash | zsh | zsh-sh | busybox | mksh | posh | dash) [ "${output}" = 141 ] ;;
      ksh93)
        # ksh93u+m reports 256 + 13; macOS ksh93u+ 2012 reports the bare signal number under pipefail
        case $(lab_shell_version) in
          *93u+m*) [ "${output}" = 269 ] ;;
          *) [ "${output}" = 13 ] ;;
        esac
        ;;
      yash) [ "${output}" = 397 ] ;;
      *) false ;;
    esac
  fi
}

@test "pipeline: the pipe is assigned before redirections, so a redirection overrides it" {
  local fam
  fam=$(lab_shell_family)
  run_lab_c 'echo hidden >/dev/null | cat'
  [ "${status}" -eq 0 ]
  case ${fam} in
    zsh)
      # Native zsh enables MULTIOS, duplicating stdout to both /dev/null and the pipe;
      # disabling MULTIOS restores the POSIX override.
      [ "${output}" = hidden ]
      run_lab_c 'unsetopt multios; echo hidden >/dev/null | cat'
      [ "${status}" -eq 0 ]
      [ -z "${output}" ]
      ;;
    *) [ -z "${output}" ] ;;
  esac
}

@test "pipeline: an assignment in the last stage survives only in shells that run it in the current environment" {
  run_lab_c '
    x=0
    if (set +m; shopt -s lastpipe) 2>/dev/null; then
      set +m
      shopt -s lastpipe
    fi
    printf "payload\n" | read -r x
    printf "x:%s\n" "$x"
  '
  [ "${status}" -eq 0 ]
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        [0-3].* | 4.[01].*) [ "${output}" = "x:0" ] ;;
        *) [ "${output}" = "x:payload" ] ;;
      esac
      ;;
    zsh | ksh93) [ "${output}" = "x:payload" ] ;;
    zsh-sh | yash | busybox | posh | mksh | dash) [ "${output}" = "x:0" ] ;;
    *) false ;;
  esac
}
