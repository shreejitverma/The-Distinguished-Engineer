#!/usr/bin/env bats
# Dockerfile shell form versus exec form, reproduced without a container engine.
# Shell form is /bin/sh -c STRING, which run_lab_c reproduces with the shell under test.
# Exec form is execve(2) of an argv with no shell, which rt (rt.c) reproduces the way runc does it.

setup_file() {
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$BATS_FILE_TMPDIR/rt" "$BATS_TEST_DIRNAME/rt.c"
}

setup() {
  load ../lib/lab
  lab_shell_words
  RT="$BATS_FILE_TMPDIR/rt"
  export RT
  SIGPROBE="$BATS_TEST_DIRNAME/sigprobe.sh"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
}

has_line() {
  printf '%s\n' "$output" | grep -Fxq -- "$1"
}

# bash_at_least_5_1: true when the bash under test is 5.1 or later (it runs the last command of a -c list in place).
bash_at_least_5_1() {
  local v major rest minor
  v=$(lab_shell_version)
  major=${v%%.*}
  rest=${v#*.}
  minor=${rest%%[!0-9]*}
  [ "$major" -gt 5 ] || { [ "$major" -eq 5 ] && [ "$minor" -ge 1 ]; }
}

# --- argv: what the program receives -------------------------------------------------------

@test "exec form hands the program exactly the JSON array, with no expansion" {
  mkdir "$WORK/files"
  : >"$WORK/files/a.txt"
  cd "$WORK/files"
  # shellcheck disable=SC2016 # the dollar sign must reach rt literally, as in RUN ["echo", "$HOME"]
  run_lab_c 'exec "$@"' x "$RT" exec "$RT" argv 'a  b' '$HOME' '*' ''
  [ "$status" -eq 0 ]
  [ "$output" = "4 args: <a  b> <\$HOME> <*> <>" ]
}

@test "shell form is re-parsed by the shell: quotes, variables, and globs are processed" {
  mkdir "$WORK/files"
  : >"$WORK/files/a.txt"
  cd "$WORK/files"
  # The same four words as the exec form test, written as a shell form string.
  HOME=/home/lab run_lab_c "\"\$RT\" argv 'a  b' \$HOME * ''"
  [ "$status" -eq 0 ]
  [ "$output" = "4 args: <a  b> </home/lab> <a.txt> <>" ]
}

@test "shell form with an unquoted multi-word variable is field split, exec form is not" {
  # shellcheck disable=SC2016 # the shell under test expands these
  HOME='/home/my lab' run_lab_c '"$RT" argv $HOME'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = "1 args: </home/my lab>" ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = "2 args: </home/my> <lab>" ] ;;
    *) false ;;
  esac
}

@test "a single-quoted array is not JSON, so the builder keeps it as shell text and sh cannot run it" {
  cd "$WORK"
  run_lab_c "['echo','hi']"
  [ "$status" -ne 0 ]
  [ "$status" -ne 126 ]
  case $(lab_shell_family) in
    zsh) [ "$status" -eq 1 ] ;; # native zsh: the bracket word is a glob with no match
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$status" -eq 127 ] ;;
    *) false ;;
  esac
}

# --- failure modes of the exec step --------------------------------------------------------

@test "exec form of a missing program fails with ENOENT, shell form with status 127" {
  cd "$WORK"
  run_lab_c 'exec "$@"' x "$RT" exec no-such-program-xyz
  [ "$status" -eq 127 ]
  [ "$output" = "exec failed: ENOENT" ]
  run_lab_c 'no-such-program-xyz'
  [ "$status" -eq 127 ]
}

@test "exec form of a file without the execute bit fails with EACCES, shell form with status 126" {
  cd "$WORK"
  printf '#!/bin/sh\necho ran\n' >plain
  chmod 644 plain
  run_lab_c 'exec "$@"' x "$RT" exec ./plain
  [ "$status" -eq 126 ]
  [ "$output" = "exec failed: EACCES" ]
  run_lab_c './plain'
  [ "$status" -eq 126 ]
}

@test "exec form of a script with no shebang fails with ENOEXEC, shell form falls back to running it" {
  cd "$WORK"
  printf 'echo ran-as-script\n' >noshebang
  chmod 755 noshebang
  run_lab_c 'exec "$@"' x "$RT" exec ./noshebang
  [ "$status" -eq 126 ]
  [ "$output" = "exec failed: ENOEXEC" ]
  run_lab_c './noshebang'
  [ "$status" -eq 0 ]
  [ "$output" = "ran-as-script" ]
}

@test "a shebang line ending in CR makes an existing script fail with ENOENT in exec form" {
  cd "$WORK"
  printf '#!/bin/sh\r\necho ran\n' >crlf
  chmod 755 crlf
  [ -x crlf ]
  run_lab_c 'exec "$@"' x "$RT" exec ./crlf
  [ "$status" -eq 127 ]
  [ "$output" = "exec failed: ENOENT" ]
  run_lab_c './crlf'
  [ "$status" -ne 0 ]
  [ "$output" != "ran" ]
}

# --- ENTRYPOINT and CMD arguments ----------------------------------------------------------

@test "shell form ENTRYPOINT ignores CMD and run arguments: they become \$0, \$1, and \$2 of sh -c" {
  # The image config for ENTRYPOINT my-program start and CMD echo hello is
  # Entrypoint ["/bin/sh","-c","my-program start"] and Cmd ["/bin/sh","-c","echo hello"], and the
  # engine runs the concatenation. The shell takes the first word after the script as $0.
  run_lab_c 'echo base' /bin/sh -c 'echo hello'
  [ "$status" -eq 0 ]
  [ "$output" = "base" ]
  # shellcheck disable=SC2016 # the shell under test expands these
  run_lab_c 'echo "$0|$1|$2"' /bin/sh -c 'echo hello'
  [ "$output" = "/bin/sh|-c|echo hello" ]
}

@test "the exec idiom exec \"\$@\" passes run arguments through with no re-parsing" {
  # shellcheck disable=SC2016 # the shell under test expands these
  run_lab_c 'exec "$RT" argv "$@"' -- a 'b c' '$HOME' ''
  [ "$status" -eq 0 ]
  [ "$output" = "4 args: <a> <b c> <\$HOME> <>" ]
}

# --- exit status of a shell form string ------------------------------------------------------

@test "shell form has no errexit: an early failure is masked by a later command" {
  run_lab_c 'false; echo reached'
  [ "$status" -eq 0 ]
  [ "$output" = reached ]
  run_lab_c 'set -e; false; echo reached'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "a pipeline in shell form reports only the last command unless pipefail is on" {
  run_lab_c 'false | cat'
  [ "$status" -eq 0 ]
  if run_lab_c 'set -o pipefail' && [ "$status" -eq 0 ]; then
    # shellcheck disable=SC2016 # the shell under test expands these
    run_lab_c '"$@" -o pipefail -c "false | cat"' x "${LAB_SHELL_WORDS[@]}"
    [ "$status" -eq 1 ]
  else
    # SHELL ["/bin/sh", "-o", "pipefail", "-c"] cannot even start: the option does not exist
    # shellcheck disable=SC2016 # the shell under test expands these
    run_lab_c '"$@" -o pipefail -c "true"' x "${LAB_SHELL_WORDS[@]}"
    [ "$status" -ne 0 ]
  fi
}

# --- PID 1 and signals ---------------------------------------------------------------------

@test "exec form: the app is the launched process and receives SIGTERM" {
  run_lab "$SIGPROBE" exec "$WORK" "$RT" "${LAB_SHELL_WORDS[@]}"
  [ "$status" -eq 0 ]
  has_line app_is_launched_pid=yes
  has_line app_got_term=yes
}

@test "shell form with the exec prefix: the app replaces the shell and receives SIGTERM" {
  run_lab "$SIGPROBE" shell-exec "$WORK" "$RT" "${LAB_SHELL_WORDS[@]}"
  [ "$status" -eq 0 ]
  has_line app_is_launched_pid=yes
  has_line app_got_term=yes
}

@test "shell form, one command: the app gets SIGTERM exactly when the shell ran it in place" {
  run_lab "$SIGPROBE" shell "$WORK" "$RT" "${LAB_SHELL_WORDS[@]}"
  [ "$status" -eq 0 ]
  if has_line app_is_launched_pid=yes; then
    has_line app_parent_is_launched_pid=no
    has_line app_got_term=yes
  else
    has_line app_parent_is_launched_pid=yes
    has_line app_got_term=no
  fi
}

@test "shell form, two commands: whether the last runs in place depends on the shell and its version" {
  run_lab "$SIGPROBE" shell-list "$WORK" "$RT" "${LAB_SHELL_WORDS[@]}"
  [ "$status" -eq 0 ]
  local in_place
  case $(lab_shell_family) in
    zsh | zsh-sh | ksh93 | yash | busybox) in_place=yes ;;
    bash) if bash_at_least_5_1; then in_place=yes; else in_place=no; fi ;;
    mksh | posh) in_place=no ;;
    dash) in_place=either ;; # dash 0.5.12 forks the last command; 0.5.13.5 (measured here) runs it in place
    *) false ;;
  esac
  case $in_place in
    yes)
      has_line app_is_launched_pid=yes
      has_line app_got_term=yes
      ;;
    no)
      has_line app_is_launched_pid=no
      has_line app_parent_is_launched_pid=yes
      has_line app_got_term=no
      ;;
    either)
      if has_line app_is_launched_pid=yes; then
        has_line app_got_term=yes
      else
        has_line app_parent_is_launched_pid=yes
        has_line app_got_term=no
      fi
      ;;
    *) false ;;
  esac
}
