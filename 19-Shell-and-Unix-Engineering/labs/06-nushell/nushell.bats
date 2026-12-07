#!/usr/bin/env bats
# Tests for the POSIX side of the Nushell boundary: how a POSIX shell hands text to `nu`, and the
# word splitting, globbing, pipeline status and signal status rules that Nushell does differently.
# Nothing here needs a real Nushell: fake-nu.sh records what a POSIX shell passes to it.
# Nushell's own behavior is captured separately by probe.nu (run by hand, not part of the matrix).

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  export NU="$LAB/fake-nu.sh"
  PAYLOAD='x"; print pwned; "'
}

# A directory with three files, one of whose names contains a newline.
make_awkward_dir() {
  AWKWARD=$BATS_TEST_TMPDIR/awkward
  mkdir -p "$AWKWARD"
  : >"$AWKWARD/a b"
  : >"$AWKWARD/c"
  : >"$AWKWARD/$(printf 'd\ne')"
}

@test "interp mode splices the payload into the -c code word, so it can end the string literal" {
  run_lab "$LAB/callnu.sh" interp "$PAYLOAD"
  [ "$status" -eq 0 ]
  expected=$(printf 'argv<-n>\nargv<-c>\nargv<print "hello %s">\nenv<unset>' "$PAYLOAD")
  [ "$output" = "$expected" ]
}

@test "env mode keeps the code word constant and delivers the payload only through PAYLOAD" {
  run_lab "$LAB/callnu.sh" env "$PAYLOAD"
  [ "$status" -eq 0 ]
  first=$output
  run_lab "$LAB/callnu.sh" env 'other value'
  [ "$status" -eq 0 ]
  second=$output
  # Everything except the env line is identical for two different payloads.
  code_first=$(printf '%s\n' "$first" | head -n 3)
  code_second=$(printf '%s\n' "$second" | head -n 3)
  env_first=$(printf '%s\n' "$first" | tail -n 1)
  env_second=$(printf '%s\n' "$second" | tail -n 1)
  [ "$code_first" = "$code_second" ]
  [ "$env_first" = "env<$PAYLOAD>" ]
  [ "$env_second" = "env<other value>" ]
}

@test "args mode keeps the code word constant and delivers the payload byte for byte after --" {
  run_lab "$LAB/callnu.sh" args "$PAYLOAD"
  [ "$status" -eq 0 ]
  first=$output
  run_lab "$LAB/callnu.sh" args 'other value'
  [ "$status" -eq 0 ]
  second=$output
  code_first=$(printf '%s\n' "$first" | head -n 3)
  code_second=$(printf '%s\n' "$second" | head -n 3)
  dash_first=$(printf '%s\n' "$first" | sed -n 4p)
  pay_first=$(printf '%s\n' "$first" | sed -n 5p)
  pay_second=$(printf '%s\n' "$second" | sed -n 5p)
  env_first=$(printf '%s\n' "$first" | tail -n 1)
  [ "$code_first" = "$code_second" ]
  [ "$dash_first" = "argv<-->" ]
  [ "$pay_first" = "argv<$PAYLOAD>" ]
  [ "$pay_second" = "argv<other value>" ]
  [ "$env_first" = "env<unset>" ]
}

@test "callnu.sh rejects an unknown mode with status 2" {
  run_lab "$LAB/callnu.sh" nonsense x
  [ "$status" -eq 2 ]
}

@test "a pipeline's status is the last command's, so an upstream failure is invisible" {
  run_lab "$LAB/exitcodes.sh" pipe
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
}

@test "pipefail, where the shell has it, surfaces the upstream status; otherwise it is absent" {
  run_lab "$LAB/exitcodes.sh" pipefail
  [ "$status" -eq 0 ]
  # Predict support from the shell's identity rather than asking the shell, so a probe that
  # wrongly fails or succeeds cannot pass the test.
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash | busybox) want=yes ;;
    posh) want=no ;;
    dash) want=$(lab_dash_pipefail) ;;
    *) false ;;
  esac
  if [ "$want" = yes ]; then
    [ "$output" = "supported 3" ]
  else
    [ "$output" = unsupported ]
  fi
}

@test "a child killed by SIGTERM gets a shell-specific status above 128" {
  run_lab "$LAB/exitcodes.sh" signal
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | posh | mksh) [ "$output" = 143 ] ;;
    ksh93) [ "$output" = 271 ] ;;
    yash) [ "$output" = 399 ] ;;
    *) false ;;
  esac
}

@test "a script goes on after a failing command unless errexit is set" {
  run_lab "$LAB/exitcodes.sh" continue
  [ "$status" -eq 0 ]
  [ "$output" = after ]
  run_lab "$LAB/exitcodes.sh" errexit
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "an unquoted variable holding a glob expands to the matching files, except in native zsh" {
  mkdir -p "$BATS_TEST_TMPDIR/g"
  : >"$BATS_TEST_TMPDIR/g/a.txt"
  : >"$BATS_TEST_TMPDIR/g/b.txt"
  run_lab "$LAB/expand.sh" '*.txt' "$BATS_TEST_TMPDIR/g"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = '1:<*.txt>' ] ;;
    bash | zsh-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$output" = '2:<a.txt><b.txt>' ] ;;
    *) false ;;
  esac
}

@test "a glob that matches nothing is passed through literally" {
  mkdir -p "$BATS_TEST_TMPDIR/g"
  : >"$BATS_TEST_TMPDIR/g/a.txt"
  run_lab "$LAB/expand.sh" '*.none' "$BATS_TEST_TMPDIR/g"
  [ "$status" -eq 0 ]
  [ "$output" = '1:<*.none>' ]
}

@test "an unquoted variable holding a space is split into two words, except in native zsh" {
  mkdir -p "$BATS_TEST_TMPDIR/g"
  run_lab "$LAB/expand.sh" 'a b.txt' "$BATS_TEST_TMPDIR/g"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = '1:<a b.txt>' ] ;;
    bash | zsh-sh | dash | busybox | posh | mksh | ksh93 | yash) [ "$output" = '2:<a><b.txt>' ] ;;
    *) false ;;
  esac
}

@test "newline-separated text turns three files into four records; the glob keeps three" {
  make_awkward_dir
  run_lab "$LAB/records.sh" glob "$AWKWARD"
  [ "$status" -eq 0 ]
  [ "$output" = 3 ]
  run_lab "$LAB/records.sh" lines "$AWKWARD"
  [ "$status" -eq 0 ]
  [ "$output" = 4 ]
}
