#!/usr/bin/env bats
# Bourne-side answers to the csh critique, run under the shell selected by LAB_SHELL.
# csh itself is not run here: the matrix images ship no csh, and a test may never skip.
# The csh-side behavior is measured by hand from csh-side/*.csh; see the note's worked example.

setup() {
  load ../lib/lab
  PROBE="${BATS_TEST_DIRNAME}/csh-critique-probe.sh"
  export TMPDIR="${BATS_TEST_TMPDIR}"
}

@test "stderr and stdout redirect independently and >&2 is a descriptor duplication, not a file named 2" {
  run_lab "${PROBE}" stderr-split
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "stdout=<out> stderr=<err>" ]
  [ "${lines[1]}" = "file-named-2=absent" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "only stderr goes through a pipe with 2>&1 1>&3 3>&-, except under zsh MULTIOS" {
  run_lab "${PROBE}" stderr-pipe
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "out" ]
  case $(lab_shell_family) in
    bash | zsh-sh | dash | ksh93 | yash | busybox | posh | mksh)
      [ "${#lines[@]}" -eq 2 ]
      [ "${lines[1]}" = "piped=<ERR>" ]
      ;;
    zsh)
      # MULTIOS is on in native zsh, so stdout is also teed into the pipe; the order of the two lines is not fixed.
      [ "${#lines[@]}" -eq 3 ]
      case "${lines[1]}|${lines[2]}" in
        "piped=<ERR|OUT>" | "piped=<OUT|ERR>") ;;
        *) false ;;
      esac
      ;;
    *)
      false
      ;;
  esac
}

@test "&& short-circuits, so an unset variable under set -u is never expanded" {
  run_lab "${PROBE}" short-circuit
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "guard=skipped" ]
  [ "${lines[1]}" = "default=fallback" ]
}

@test "loops sit in pipelines and pipelines sit in if conditions" {
  run_lab "${PROBE}" compound-pipe
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "got:a" ]
  [ "${lines[1]}" = "got:b" ]
  [ "${lines[2]}" = "got:c" ]
  [ "${lines[3]}" = "pipe-condition=true" ]
  [ "${#lines[@]}" -eq 4 ]
}

@test "functions get their own positional parameters and return a status" {
  run_lab "${PROBE}" function
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "hello world (2 args)" ]
  [ "${lines[1]}" = "status=3" ]
}

@test "trap handles TERM, USR1 and the EXIT pseudo-signal, in that order" {
  run_lab "${PROBE}" trap
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "handler=TERM" ]
  [ "${lines[1]}" = "handler=USR1" ]
  [ "${lines[2]}" = "handler=EXIT" ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "quoting nests quotes, escapes a dollar sign inside double quotes, spans lines, and leaves ! alone" {
  run_lab "${PROBE}" quoting
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "single=<Bill asked, \"How's tricks?\">" ]
  [ "${lines[1]}" = "escaped-dollar=<cost is \$5 and \"quoted\">" ]
  [ "${lines[2]}" = "multiline=yes" ]
  [ "${lines[3]}" = "bang=<hello!>" ]
}

@test "a quoted here-document delimiter ends at the bare word, and a line with the quotes is body text" {
  run_lab "${PROBE}" heredoc
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "quoted-delimiter=<v=\$v>" ]
  [ "${lines[1]}" = "unquoted-delimiter=<v=X>" ]
  [ "${lines[2]}" = "quoted-terminator-line-is-body=yes" ]
}

@test "set -C refuses to overwrite and >| overrides" {
  run_lab "${PROBE}" noclobber
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "second-write-refused=yes" ]
  [ "${lines[1]}" = "content-after-refusal=<>" ]
  [ "${lines[2]}" = "content-after-override=<c>" ]
}

@test "the probe rejects an unknown mode with status 2" {
  run_lab "${PROBE}" no-such-mode
  [ "${status}" -eq 2 ]
}

@test "a non-interactive shell does not read the ENV file (csh reads .cshrc every time)" {
  printf 'echo ENV-WAS-READ\n' >"${BATS_TEST_TMPDIR}/envfile"
  export ENV="${BATS_TEST_TMPDIR}/envfile"
  run_lab_c 'echo started'
  [ "${status}" -eq 0 ]
  [ "${output}" = "started" ]
}

@test "an executable file with no #! line runs as a shell script (csh needs a leading #)" {
  printf 'echo ran-without-shebang\n' >"${BATS_TEST_TMPDIR}/noshebang"
  chmod +x "${BATS_TEST_TMPDIR}/noshebang"
  # shellcheck disable=SC2016 # "$0" is expanded by the shell under test
  run_lab_c '"$0"' "${BATS_TEST_TMPDIR}/noshebang"
  [ "${status}" -eq 0 ]
  [ "${output}" = "ran-without-shebang" ]
}

@test "csh foreach syntax is a syntax error everywhere except zsh" {
  # shellcheck disable=SC2016 # $x belongs to the shell under test
  run_lab_c 'foreach x (a b); echo f:$x; end'
  case $(lab_shell_family) in
    zsh | zsh-sh)
      [ "${status}" -eq 0 ]
      [ "${lines[0]}" = "f:a" ]
      [ "${lines[1]}" = "f:b" ]
      ;;
    bash | dash | ksh93 | yash | busybox | posh | mksh)
      [ "${status}" -ne 0 ]
      case "${output}" in
        *f:a* | *f:b*) false ;;
        *) ;;
      esac
      ;;
    *)
      false
      ;;
  esac
}

@test "zsh keeps csh's \$status and path array natively but not under --emulate sh" {
  # shellcheck disable=SC2016 # expansions belong to the shell under test
  run_lab_c 'false; echo "status=[${status-unset}]"
    saved_path=$PATH
    PATH=/x:/y
    observed=${path-unset}
    PATH=$saved_path
    echo "path=[$observed]"'
  [ "${status}" -eq 0 ]
  case $(lab_shell_family) in
    zsh)
      [ "${lines[0]}" = "status=[1]" ]
      [ "${lines[1]}" = "path=[/x /y]" ]
      ;;
    bash | zsh-sh | dash | ksh93 | yash | busybox | posh | mksh)
      [ "${lines[0]}" = "status=[unset]" ]
      [ "${lines[1]}" = "path=[unset]" ]
      ;;
    *)
      false
      ;;
  esac
}

@test "the whole compound command is parsed before it runs, and -n finds the error" {
  # shellcheck disable=SC2016 # the arithmetic is evaluated only if the shell under test runs the branch
  run_lab_c 'if true; then echo ran-$((1+1)); else echo ) ; fi'
  [ "${status}" -ne 0 ]
  case "${output}" in
    *ran-2*) false ;;
    *) ;;
  esac
  # shellcheck disable=SC2016 # literal text written for the shell under test
  printf 'if true; then echo ran-$((1+1)); else echo ) ; fi\n' >"${BATS_TEST_TMPDIR}/bad.sh"
  run_lab -n "${BATS_TEST_TMPDIR}/bad.sh"
  [ "${status}" -ne 0 ]
  printf 'echo should-not-run\n' >"${BATS_TEST_TMPDIR}/good.sh"
  run_lab -n "${BATS_TEST_TMPDIR}/good.sh"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

@test "tilde expansion, which csh introduced, uses HOME from the environment" {
  export HOME=/x/y
  # shellcheck disable=SC2016 # the tilde is expanded by the shell under test
  run_lab_c 'echo ~/z'
  [ "${status}" -eq 0 ]
  [ "${output}" = "/x/y/z" ]
}
