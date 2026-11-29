#!/usr/bin/env bats
# What the Oils design says about every other shell: run under the matrix shell, no Oils binary needed.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/oils-probe.sh"
}

@test "shopt -s strict:all is a status-1 error in bash and not-found elsewhere, and || true hides both" {
  run_lab "$PROBE" guard
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash) [ "$output" = "raw=1 guarded=0" ] ;;
    zsh | zsh-sh | dash | ksh93 | mksh | yash | posh | busybox) [ "$output" = "raw=127 guarded=0" ] ;;
    oils-for-unix) [ "$output" = "raw=0 guarded=0" ] ;;
    *) false ;;
  esac
}

@test "the last stage of a pipeline runs in the current shell in zsh, ksh93 and Oils only" {
  run_lab "$PROBE" lastpipe
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh | ksh93 | oils-for-unix) [ "$output" = "x=hi" ] ;;
    bash | zsh-sh | dash | mksh | yash | posh | busybox) [ "$output" = "x=none" ] ;;
    *) false ;;
  esac
}

@test "a command substitution in an array subscript held in a variable runs in bash, zsh and old ksh" {
  run_lab "$PROBE" subscript "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    # posh has no arrays, but its arithmetic still expands the subscript's command substitution before failing.
    bash | zsh | zsh-sh | mksh | posh) [ "$output" = "payload=ran" ] ;;
    ksh93)
      case $(lab_shell_version) in
        *93u+m*) [ "$output" = "payload=blocked" ] ;;
        *) [ "$output" = "payload=ran" ] ;;
      esac
      ;;
    dash | yash | busybox | oils-for-unix) [ "$output" = "payload=blocked" ] ;;
    *) false ;;
  esac
}

@test "the probe rejects an unknown mode" {
  run_lab "$PROBE" bogus
  [ "$status" -eq 2 ]
}
