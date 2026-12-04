#!/usr/bin/env bats
# Tests for the direnv note. Needs bash on PATH, and the direnv binary for every test after the first.
# Test 1 asserts whether direnv 2.x is on PATH; where it is genuinely absent (neither matrix image installs it),
# the direnv tests skip with that reason, so the matrix counts them as skipped, never as passed.
# Tests that only exercise direnv itself run lifecycle.bash under bash, because direnv evaluates every
# .envrc under bash; the tests that eval direnv's output or call it from a script use the shell under test.

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  ROOT=$(cd "$BATS_TEST_TMPDIR" && pwd -P)/root
  mkdir -p "$ROOT"
  if command -v direnv >/dev/null 2>&1; then DIRENV_PRESENT=yes; else DIRENV_PRESENT=no; fi
}

# need_direnv: skip the calling test, with the reason, when direnv is not on PATH (test 1 asserts which).
need_direnv() {
  [ "$DIRENV_PRESENT" = yes ] || skip "direnv is not installed here (test 1 asserts its absence)"
}

# lifecycle MODE: run one lifecycle.bash probe under bash, started through the shell under test.
lifecycle() {
  run_lab_c 'exec bash "$@"' lab "$LAB_DIR/lifecycle.bash" "$1" "$ROOT"
}

# direnv_minor: the minor number of the installed direnv 2.x.
direnv_minor() {
  local v
  v=$(direnv version)
  v=${v#*.}
  printf '%s\n' "${v%%.*}"
}

# dollar_single_supported: succeed when the shell under test parses $'...'; fail when it keeps the dollar sign.
dollar_single_supported() {
  run_lab_c "printf '%s' \$'x'"
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # a literal dollar sign is the expected output
  case $output in
    x) return 0 ;;
    '$x') return 1 ;;
    *) false ;;
  esac
}

@test "bash is installed, and direnv is either a 2.x release or absent" {
  if [ "$DIRENV_PRESENT" = yes ]; then
    run direnv version
    [ "$status" -eq 0 ]
    [[ $output =~ ^2\.[0-9]+\.[0-9]+$ ]]
  else
    # run -127 states the expected status, so bats does not warn about a missing command.
    run -127 direnv version
  fi
  run bash -c 'echo "$BASH_VERSION"'
  [ "$status" -eq 0 ]
  [ -n "$output" ]
}

@test "the export output of an approved .envrc loads and unloads in the shell under test, as far as it parses dollar-single-quotes" {
  need_direnv
  local supported=no
  if dollar_single_supported; then supported=yes; fi
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | yash | mksh | ksh93 | busybox) [ "$supported" = yes ] ;;
    dash | posh) ;;
    *) false ;;
  esac
  run_lab "$LAB_DIR/session.sh" "$ROOT"
  [ "$status" -eq 0 ]
  if [ "$supported" = yes ]; then
    [ "$output" = $'loaded: FOO=foo COLON=a:b\nleft: FOO=unset COLON=unset\nrevert_failed=0' ]
  else
    # The value arrives as a dollar sign plus a literal word, and the corrupted DIRENV_DIFF makes the revert fail:
    # once through 2.37 (the second prompt in proj), twice from 2.38 (that prompt and the one in elsewhere).
    local fails=1 minor
    minor=$(direnv_minor)
    if [ "$minor" -ge 38 ]; then fails=2; fi
    [ "$output" = $'loaded: FOO=$foo COLON=$a:b\nleft: FOO=$foo COLON=$a:b\nrevert_failed='"$fails" ]
  fi
}

@test "the export output quotes by character class and ends every statement with a semicolon" {
  need_direnv
  mkdir -p "$ROOT/proj"
  cat >"$ROOT/proj/.envrc" <<'EOF'
export UP=ABC123.-,/
export LOW=abc
export NL=$'a\nb'
export TAB=$'a\tb'
export QUOTE=$'it\'s'
export BS=$'a\\b'
export HIGH=$'\xc3\xa9'
export SPACE='a b'
export EMPTY=
EOF
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '. "$1"; lab_isolate "$2"; cd "$2/proj" || exit 2; direnv allow; direnv export bash 2>/dev/null' lab "$LAB_DIR/isolate.sh" "$ROOT"
  [ "$status" -eq 0 ]
  [[ $output == *'export UP=ABC123.-,/;'* ]]
  [[ $output == *"export LOW=\$'abc';"* ]]
  [[ $output == *"export NL=\$'a\\nb';"* ]]
  [[ $output == *"export TAB=\$'a\\tb';"* ]]
  [[ $output == *"export QUOTE=\$'it\\'s';"* ]]
  [[ $output == *"export BS=\$'a\\\\b';"* ]]
  [[ $output == *"export HIGH=\$'\\xc3\\xa9';"* ]]
  [[ $output == *"export SPACE=\$'a b';"* ]]
  [[ $output == *"export EMPTY='';"* ]]
  [[ $output == *';' ]]
}

@test "approval is a file named by sha256 of the path, a newline and the content; an edit needs a new approval; deny is keyed by path" {
  need_direnv
  lifecycle allow
  [ "$status" -eq 0 ]
  [ "$output" = "allow_file_is_sha256_of_path_newline_content=yes
allow_file_body_is_rc_path=yes
allow_entries_after_first_allow=1
edit_export_status=1
edit_is_blocked=yes
allow_entries_after_second_allow=2
allow_entries_after_deny=1
deny_file_is_sha256_of_path=yes
deny_export_status=0
deny_prints_blocked_message=no
deny_exports_FOO=no" ]
}

@test "a blocked .envrc still records its state, so the hook does not retry on every prompt" {
  need_direnv
  mkdir -p "$ROOT/proj"
  printf 'export FOO=foo\n' >"$ROOT/proj/.envrc"
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '. "$1"; lab_isolate "$2"; cd "$2/proj" || exit 2
    direnv export bash >"$2/out" 2>"$2/err"; echo "status=$?"
    for k in DIRENV_DIR DIRENV_FILE DIRENV_DIFF DIRENV_WATCHES FOO; do
      if grep -qF "export $k=" "$2/out"; then echo "$k=exported"; else echo "$k=absent"; fi
    done
    if grep -qF "is blocked" "$2/err"; then echo "message=blocked"; else echo "message=none"; fi' lab "$LAB_DIR/isolate.sh" "$ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "status=1
DIRENV_DIR=exported
DIRENV_FILE=exported
DIRENV_DIFF=exported
DIRENV_WATCHES=exported
FOO=absent
message=blocked" ]
}

@test "reload detection compares whole-second mtimes, so an edit that keeps the second is not noticed" {
  need_direnv
  lifecycle samesecond
  [ "$status" -eq 0 ]
  [ "$output" = "loaded_FOO=one
same_mtime_export_status=0
same_mtime_stdout_empty=yes
same_mtime_stderr_empty=yes
mtime_plus_one_second_is_noticed=yes" ]
}

@test "unloading replays the recorded reverse diff, which discards a later edit to a variable the .envrc touched" {
  need_direnv
  lifecycle clobber
  [ "$status" -eq 0 ]
  [ "$output" = "path_gained_project_bin=yes
later_path_edit_survives_unload=no
path_restored_to_value_before_load=yes
FOO_after_unload=unset" ]
}

@test "a failing .envrc loads nothing, exits non-zero once, and stays quiet afterwards" {
  need_direnv
  lifecycle failing
  [ "$status" -eq 0 ]
  [ "$output" = "export_status=1
stderr_reports_exit_status=yes
stdout_carries_FOO=no
stdout_records_DIRENV_FILE=yes
FOO_after_eval=unset
second_export_status=0
second_export_stdout_empty=yes
second_export_stderr_empty=yes" ]
}

@test "source_env loads a file the approval never covered, and an edit to it reloads without a new approval" {
  need_direnv
  lifecycle sourceenv
  [ "$status" -eq 0 ]
  [ "$output" = "allow_entries=1
FROM_OTHER=yes
FROM_OTHER_after_edit_of_sourced_file=changed" ]
}

@test "a whitelist prefix is a plain string prefix, so a sibling directory sharing the text is trusted" {
  need_direnv
  lifecycle prefix
  [ "$status" -eq 0 ]
  [ "$output" = "sibling_with_same_text_prefix_loads=yes
sibling_with_same_text_prefix_is_blocked=no
unrelated_directory_loads=no
unrelated_directory_is_blocked=yes" ]
}

@test "the .envrc runs under bash with stdout sent to stderr, and the diff drops shell-owned variables and exported functions" {
  need_direnv
  lifecycle ignored
  [ "$status" -eq 0 ]
  [ "$output" = "stdout_has_envrc_stdout=no
stderr_has_envrc_stdout=yes
exports_SHLVL=no
exports_PWD=no
exports_OLDPWD=no
exports_PS1=no
exports_exported_function=no
exports_DIRENV_IN_ENVRC=no
exports_BASHISM=yes
SEEN_IN_ENVRC=1
DIRENV_IN_ENVRC_here=unset
PWD_still_the_directory=yes" ]
}

@test "the state variables are zlib plus base64url and record the directory and file" {
  need_direnv
  lifecycle gzenv
  [ "$status" -eq 0 ]
  [ "$output" = "DIRENV_DIFF_starts_with_zlib_header_in_base64=yes
DIRENV_DIFF_is_urlsafe_base64_alphabet=yes
DIRENV_WATCHES_starts_with_zlib_header_in_base64=yes
DIRENV_WATCHES_is_urlsafe_base64_alphabet=yes
DIRENV_DIR_is_dash_then_directory=yes
DIRENV_FILE_is_rc_path=yes" ]
}

# Measured with each release built from its tag: 2.32.1 and 2.32.3 unload, 2.33.0 through 2.37.1 keep the
# environment, and 2.38.2 unloads again (the 2.38.1 notes list #1562).
@test "deleting the .envrc unloads the environment through 2.32, leaves it loaded from 2.33 to 2.37, and unloads it from 2.38 on" {
  need_direnv
  lifecycle delete
  [ "$status" -eq 0 ]
  local minor
  minor=$(direnv_minor)
  if [ "$minor" -ge 33 ] && [ "$minor" -lt 38 ]; then
    [ "$output" = "loaded_FOO=foo
FOO_after_rm=foo
FOO_after_leaving=foo" ]
  else
    [ "$output" = "loaded_FOO=foo
FOO_after_rm=unset
FOO_after_leaving=unset" ]
  fi
}

@test "direnv exec from the shell under test evaluates the .envrc under bash, refuses a blocked one, and passes the exit status through" {
  need_direnv
  run_lab "$LAB_DIR/exec-probe.sh" "$ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "blocked_status=1
FOO=foo BASHISM=ok
loaded_status=7" ]
}

@test "the bash and zsh hooks register themselves; no other shell name is a hook target" {
  need_direnv
  local name
  case $(lab_shell_family) in
    bash)
      # shellcheck disable=SC2016 # the expansions belong to the shell under test
      run_lab_c '. "$1"; lab_isolate "$2"; cd "$2" || exit 2
        eval "$(direnv hook bash)"; eval "$(direnv hook bash)"
        echo "scalar=$PROMPT_COMMAND"
        false; _direnv_hook; echo "preserved=$?"
        unset PROMPT_COMMAND; PROMPT_COMMAND=(first second)
        eval "$(direnv hook bash)"; echo "array_first=${PROMPT_COMMAND[0]} n=${#PROMPT_COMMAND[@]}"
        eval "$(direnv hook bash)"; echo "array_n_after_second_eval=${#PROMPT_COMMAND[@]}"' lab "$LAB_DIR/isolate.sh" "$ROOT"
      [ "$status" -eq 0 ]
      [ "$output" = "scalar=_direnv_hook
preserved=1
array_first=_direnv_hook n=3
array_n_after_second_eval=4" ]
      ;;
    zsh)
      # shellcheck disable=SC2016 # the expansions belong to the shell under test
      run_lab_c '. "$1"; lab_isolate "$2"; cd "$2" || exit 2
        eval "$(direnv hook zsh)"; eval "$(direnv hook zsh)"
        echo "precmd=${(j: :)precmd_functions} chpwd=${(j: :)chpwd_functions}"' lab "$LAB_DIR/isolate.sh" "$ROOT"
      [ "$status" -eq 0 ]
      [ "$output" = "precmd=_direnv_hook chpwd=_direnv_hook" ]
      ;;
    zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      case $(lab_shell_family) in
        zsh-sh) name='sh' ;;
        busybox) name=ash ;;
        ksh93) name=ksh ;;
        *) name=$(lab_shell_family) ;;
      esac
      # shellcheck disable=SC2016 # the expansions belong to the shell under test
      run_lab_c 'direnv hook "$1" 2>&1; echo "status=$?"' lab "$name"
      [[ $output == *"unknown target shell '$name'"* ]]
      [[ $output == *'status=1' ]]
      ;;
    *) false ;;
  esac
}

@test "direnv hook rejects every POSIX shell name" {
  need_direnv
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'for n in sh dash ksh mksh yash posh ash; do direnv hook "$n" >/dev/null 2>&1; echo "$n=$?"; done'
  [ "$status" -eq 0 ]
  [ "$output" = "sh=1
dash=1
ksh=1
mksh=1
yash=1
posh=1
ash=1" ]
}
