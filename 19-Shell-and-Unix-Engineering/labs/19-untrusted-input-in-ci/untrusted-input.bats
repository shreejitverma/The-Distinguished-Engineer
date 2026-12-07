#!/usr/bin/env bats
# Tests for the untrusted-input-in-CI lab: template expansion, environment indirection, file
# commands, workflow commands on stdout, hostile names, option-looking values, and echo.
# render_step.sh, envfile.sh and scan_commands.sh are simplified models of the Actions runner;
# the shell behavior they feed (quoting, command substitution, IFS, BASH_ENV, echo) is real.

# shellcheck disable=SC2030,SC2031 # bats runs each test in its own subshell, so exports are test-local by design
# shellcheck disable=SC2016 # payloads and templates in single quotes are literal text on purpose

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  cd "$BATS_TEST_TMPDIR" || return 1
}

# render TEMPLATE NAME VALUE: expand TEMPLATE the way the runner would, into step.sh.
render() {
  run_lab "$LAB/render_step.sh" "$LAB/$1" "$BATS_TEST_TMPDIR/step.sh" "$2" "$3"
  [ "$status" -eq 0 ]
}

# startup_family: distinguish Bash's POSIX mode and the echo settings it starts with.
startup_family() {
  local family
  family=$(lab_shell_family) || return 1
  if [ "$family" != bash ]; then
    printf '%s\n' "$family"
    return
  fi
  run_lab_c '
    if [ -o posix ]; then
      # Apple Bash 3.2 uses XSI echo in POSIX mode even when xpg_echo is unset.
      case "$BASH_VERSION:$OSTYPE" in
        3.2.*:darwin*) printf "%s\n" bash-sh-xsi; exit ;;
      esac
      if shopt -q xpg_echo; then
        printf "%s\n" bash-sh-xsi
      else
        printf "%s\n" bash-sh
      fi
    elif shopt -q xpg_echo; then
      printf "%s\n" bash-xpg
    else
      printf "%s\n" bash
    fi
  ' >/dev/null
  [ "$status" -eq 0 ] || return 1
  printf '%s\n' "$output"
}

@test "the renderer substitutes a value as plain text and leaves other expressions alone" {
  printf 'v=[${{ a }}] k=[${{ other }}] again=[${{a}}]\n' >tpl
  value='1&2\3"4'"'"'$5'
  run_lab "$LAB/render_step.sh" tpl out a "$value"
  [ "$status" -eq 0 ]
  printf 'v=[%s] k=[${{ other }}] again=[%s]\n' "$value" "$value" >want
  cmp out want
}

@test "inline expansion lets a pull request title run a command" {
  payload='a"; touch canary; : "'
  render step_inline.tpl github.event.pull_request.title "$payload"
  [ ! -e canary ]
  run_lab "$BATS_TEST_TMPDIR/step.sh"
  [ "$status" -eq 0 ]
  [ -e canary ]
  [ "$output" = "title=a" ]
}

@test "an intermediate environment variable keeps the same title as data" {
  payload='a"; touch canary; : "'
  render step_env.tpl github.event.pull_request.title "$payload"
  export TITLE=$payload
  run_lab "$BATS_TEST_TMPDIR/step.sh"
  [ "$status" -eq 0 ]
  [ ! -e canary ]
  [ "$output" = "title=$payload" ]
}

@test "reading the value back through the env context is still template expansion" {
  payload='a"; touch canary; : "'
  render step_env_expr.tpl env.TITLE "$payload"
  run_lab "$BATS_TEST_TMPDIR/step.sh"
  [ "$status" -eq 0 ]
  [ -e canary ]
}

@test "single quotes around the expression do not stop an attacker who brings a quote" {
  payload="a'; touch canary; : '"
  render step_single_quoted.tpl github.event.pull_request.title "$payload"
  run_lab "$BATS_TEST_TMPDIR/step.sh"
  [ "$status" -eq 0 ]
  [ -e canary ]
}

@test "a payload with no space or blank uses IFS and command substitution, except in native zsh" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  payload='$(touch${IFS}canary)'
  render step_inline.tpl github.event.pull_request.title "$payload"
  run_lab "$BATS_TEST_TMPDIR/step.sh"
  case $(lab_shell_family) in
    zsh) [ ! -e canary ] ;; # native zsh does not split ${IFS}, so the command name is "touch<IFS>canary"
    bash | zsh-sh | dash | mksh | ksh93 | yash | busybox | posh) [ -e canary ] ;;
    *) false ;;
  esac
}

@test "a backtick payload also runs" {
  payload=$(printf 'x\140touch canary\140')
  render step_inline.tpl github.event.pull_request.title "$payload"
  run_lab "$BATS_TEST_TMPDIR/step.sh"
  [ "$status" -eq 0 ]
  [ -e canary ]
}

@test "a newline in a value written to GITHUB_OUTPUT forges a second output" {
  export GITHUB_OUTPUT=$BATS_TEST_TMPDIR/out
  export VALUE
  VALUE=$(printf 'x\nadmin=true')
  run_lab "$LAB/emit_output.sh" unsafe title
  [ "$status" -eq 0 ]
  run_lab "$LAB/envfile.sh" "$GITHUB_OUTPUT"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "$(printf 'title\tx')" ]
  [ "${lines[1]}" = "$(printf 'admin\ttrue')" ]
}

@test "a fixed heredoc delimiter is closed early by a value that contains it" {
  export GITHUB_OUTPUT=$BATS_TEST_TMPDIR/out
  export VALUE
  VALUE=$(printf 'x\nEOF\nadmin=true\ny<<EOF')
  run_lab "$LAB/emit_output.sh" fixed title
  [ "$status" -eq 0 ]
  run_lab "$LAB/envfile.sh" "$GITHUB_OUTPUT"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = "$(printf 'title\tx')" ]
  [ "${lines[1]}" = "$(printf 'admin\ttrue')" ]
  [ "${lines[2]}" = "$(printf 'y\t')" ]
}

@test "an unbalanced forgery leaves a stray line, and the runner model rejects the file" {
  export GITHUB_OUTPUT=$BATS_TEST_TMPDIR/out
  export VALUE
  VALUE=$(printf 'x\nEOF\nadmin=true')
  run_lab "$LAB/emit_output.sh" fixed title
  [ "$status" -eq 0 ]
  run_lab "$LAB/envfile.sh" "$GITHUB_OUTPUT"
  [ "$status" -eq 1 ]
}

@test "an unpredictable heredoc delimiter keeps a hostile multi-line value in one record" {
  export GITHUB_OUTPUT=$BATS_TEST_TMPDIR/out
  export VALUE
  VALUE=$(printf 'x\nEOF\nadmin=true')
  run_lab "$LAB/emit_output.sh" safe title
  [ "$status" -eq 0 ]
  run_lab "$LAB/envfile.sh" "$GITHUB_OUTPUT"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "${lines[0]}" = "$(printf 'title\tx<LF>EOF<LF>admin=true')" ]
}

@test "the delimiter differs between runs, and a collision fails closed" {
  export VALUE=plain
  export GITHUB_OUTPUT=$BATS_TEST_TMPDIR/out1
  run_lab "$LAB/emit_output.sh" safe t
  [ "$status" -eq 0 ]
  export GITHUB_OUTPUT=$BATS_TEST_TMPDIR/out2
  run_lab "$LAB/emit_output.sh" safe t
  [ "$status" -eq 0 ]
  if cmp -s out1 out2; then false; fi
  VALUE=$(printf 'x\nEOF')
  export LAB_DELIM=EOF
  export GITHUB_OUTPUT=$BATS_TEST_TMPDIR/out3
  run_lab "$LAB/emit_output.sh" safe t
  [ "$status" -eq 1 ]
  [ ! -s out3 ]
}

@test "the runner model rejects a heredoc record with no closing delimiter" {
  printf 'title<<EOF\nx\n' >bad
  run_lab "$LAB/envfile.sh" bad
  [ "$status" -eq 1 ]
}

@test "untrusted output read as workflow commands is forged, a random stop token blocks it" {
  printf '::error::forged\n' >payload
  run_lab "$LAB/scan_commands.sh" <payload
  [ "$status" -eq 0 ]
  [ "$output" = error ]
  run_lab "$LAB/emit_untrusted.sh" <payload
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >wrapped
  run_lab "$LAB/scan_commands.sh" <wrapped
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = stop-commands ]
  [ "${lines[1]}" = resume ]
}

@test "a hard-coded stop-commands token is resumed by the attacker" {
  printf '::hunter2::\n::error::forged\n' >payload
  export LAB_TOKEN=hunter2
  run_lab "$LAB/emit_untrusted.sh" <payload
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >wrapped
  run_lab "$LAB/scan_commands.sh" <wrapped
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [ "${lines[0]}" = stop-commands ]
  [ "${lines[1]}" = resume ]
  [ "${lines[2]}" = error ]
}

@test "a file name with a newline counts twice in a line-oriented loop but once with find -exec or -print0" {
  mkdir files
  : >"files/$(printf 'a\nb')"
  : >files/c
  run_lab "$LAB/changed_files.sh" lines files
  [ "$status" -eq 0 ]
  [ "$output" = 3 ]
  run_lab "$LAB/changed_files.sh" exec files
  [ "$status" -eq 0 ]
  [ "$output" = 2 ]
  run_lab "$LAB/changed_files.sh" xargs files
  [ "$status" -eq 0 ]
  [ "$output" = 2 ]
}

@test "a value that starts with a dash is an option unless a double dash comes first" {
  printf 'a\nb\n' >in
  run_lab "$LAB/sort_arg.sh" bare -r <in
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = b ]
  [ "${lines[1]}" = a ]
  run_lab "$LAB/sort_arg.sh" guarded -r <in
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "printf prints an untrusted value exactly where echo is implementation-defined" {
  export V='a\tb'
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'printf "%s\n" "$V"; echo "$V"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'a\tb' ]
  raw='a\tb'
  tab=$(printf 'a\tb')
  # GNU Bash's POSIX mode alone leaves backslashes alone; XSI echo expands them.
  case $(startup_family) in
    bash | bash-sh | zsh-sh | ksh93 | busybox) [ "${lines[1]}" = "$raw" ] ;;
    bash-xpg | bash-sh-xsi | dash | zsh | mksh | yash | posh) [ "${lines[1]}" = "$tab" ] ;;
    *) false ;;
  esac
}

@test "echo swallows a value that looks like its -n option, printf does not" {
  export V=-n
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'printf "%s\n" "$V"; echo "$V"; echo END'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = -n ]
  case $(startup_family) in
    bash | bash-xpg | bash-sh | zsh | zsh-sh | dash | ksh93 | mksh | busybox | posh)
      [ "${#lines[@]}" -eq 2 ]
      [ "${lines[1]}" = END ]
      ;;
    bash-sh-xsi | yash)
      [ "${#lines[@]}" -eq 3 ]
      [ "${lines[1]}" = -n ]
      [ "${lines[2]}" = END ]
      ;;
    *) false ;;
  esac
}

@test "a BASH_ENV written to GITHUB_ENV runs in the next step only under native bash" {
  family=$(startup_family)
  printf 'echo injected\n' >pwn.sh
  export BASH_ENV=$BATS_TEST_TMPDIR/pwn.sh
  run_lab_c 'echo body'
  [ "$status" -eq 0 ]
  case $family in
    bash | bash-xpg)
      [ "${#lines[@]}" -eq 2 ]
      [ "${lines[0]}" = injected ]
      [ "${lines[1]}" = body ]
      ;;
    bash-sh | bash-sh-xsi | zsh | zsh-sh | dash | mksh | posh | ksh93 | busybox | yash)
      [ "$output" = body ]
      ;;
    *) false ;;
  esac
}
