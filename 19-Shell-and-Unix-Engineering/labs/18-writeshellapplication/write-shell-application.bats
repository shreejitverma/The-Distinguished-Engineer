#!/usr/bin/env bats
# shellcheck disable=SC2016 # code strings and expected text are meant for the shell under test, not this shell

setup() {
  load ../lib/lab
  gen="$BATS_TEST_DIRNAME/wsa-gen.sh"
  check="$BATS_TEST_DIRNAME/wsa-check.sh"
  app="$BATS_TEST_DIRNAME/uppercase-file.sh"
  out="$BATS_TEST_TMPDIR/generated"
  # Store paths copied from a real `nix eval` of writeShellApplication (nixos-unstable, 2026-11-28).
  bash_store=/nix/store/glmhn7dgp82whw0zb942w653g6di3p6j-bash-5.3p20/bin/bash
  coreutils_bin=/nix/store/85xccc0wq2nqmp5ivaqbbb36mr5pkxxf-coreutils-9.12/bin
  portable=(-o errexit -o nounset)
}

# generate TEXT_CONTENT ARGS...: write TEXT_CONTENT to a file, run the generator on it, expect success.
generate() {
  local text=$1
  shift
  printf '%s' "$text" >"$BATS_TEST_TMPDIR/text"
  run_lab "$gen" -f "$out" "$@" "$BATS_TEST_TMPDIR/text"
  [ "$status" -eq 0 ]
}

make_tool() {
  printf '%s\n' '#!/bin/sh' "printf '%s\\n' '$2'" >"$1"
  chmod +x "$1"
}

make_path_fixture() {
  declared="$BATS_TEST_TMPDIR/declared bin"
  ambient="$BATS_TEST_TMPDIR/ambient bin"
  mkdir "$declared" "$ambient"
  make_tool "$declared/wsa-tool" declared
  make_tool "$ambient/wsa-tool" ambient
  make_tool "$ambient/wsa-fallback" fallback
  cd "$BATS_TEST_TMPDIR" || return 1
  make_tool "$BATS_TEST_TMPDIR/wsa-cwd" cwd
}

# --- the template, compared byte for byte with what nixpkgs generated ---

@test "default application: shebang line and body equal nixpkgs output" {
  generate 'echo "hi $(echo x | tr x y)"' -s "$bash_store" -p "$coreutils_bin"
  first=$(head -n 1 "$out")
  [ "$first" = "#!$bash_store" ]
  tail -n +2 "$out" >"$BATS_TEST_TMPDIR/body"
  cmp "$BATS_TEST_TMPDIR/body" "$BATS_TEST_DIRNAME/golden/default.body"
}

@test "runtimeEnv entries, escapeShellArg quoting and inheritPath=false equal nixpkgs output" {
  generate "printf '%s\\n' \"\$A\" \"\$Q\"" -s "$bash_store" -e 'A=x y' -e "Q=it's" -n -p "$coreutils_bin"
  tail -n +2 "$out" >"$BATS_TEST_TMPDIR/body"
  cmp "$BATS_TEST_TMPDIR/body" "$BATS_TEST_DIRNAME/golden/env.body"
}

@test "a custom bashOptions list and an empty runtimeInputs list equal nixpkgs output" {
  generate 'echo "$PATH"' -s "$bash_store" -o errexit
  tail -n +2 "$out" >"$BATS_TEST_TMPDIR/body"
  cmp "$BATS_TEST_TMPDIR/body" "$BATS_TEST_DIRNAME/golden/opts.body"
}

@test "bashOptions = [ ] with inheritPath = false leaves two blank lines and an empty PATH" {
  generate true -s "$bash_store" -N -n
  tail -n +2 "$out" >"$BATS_TEST_TMPDIR/body"
  cmp "$BATS_TEST_TMPDIR/body" "$BATS_TEST_DIRNAME/golden/none.body"
}

@test "escapeShellArg leaves safe words bare and quotes everything else" {
  # value|expected right-hand side of the generated assignment
  cases=(
    "plain-value_1.0|plain-value_1.0"
    "50%@host:/p,q+r|50%@host:/p,q+r"
    "|''"
    "a b|'a b'"
    "it's|'it'\\''s'"
    "~|'~'"
    "a=b|'a=b'"
    '$HOME|'"'"'$HOME'"'"
  )
  for pair in "${cases[@]}"; do
    value=${pair%%|*}
    expected=${pair#*|}
    generate true -o errexit -e "V=$value"
    grep -Fx -- "V=$expected" "$out"
  done
}

@test "runtimeEnv values round-trip through the generated script and reach child processes" {
  value='a b'\''c "d" $HOME `x` * \ ~'
  generate 'printf "%s\n" "$V"; /bin/sh -c '\''printf "%s\n" "$V"'\''' "${portable[@]}" -e "V=$value"
  run_lab "$out"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$value" ]
  [ "${lines[1]}" = "$value" ]
}

@test "a runtimeEnv name that is not a valid shell name is refused before anything is written" {
  printf '%s' true >"$BATS_TEST_TMPDIR/text"
  for name in bad-name 9lives 'a b'; do
    run_lab "$gen" -f "$out" -e "$name=1" "$BATS_TEST_TMPDIR/text"
    [ "$status" -eq 64 ]
    [ ! -e "$out" ]
  done
}

# --- PATH construction ---

@test "runtimeInputs directories come before the inherited PATH" {
  make_path_fixture
  generate wsa-tool "${portable[@]}" -p "$declared"
  run_lab_c 'PATH=$1; export PATH; . "$2"' sh "$ambient" "$out"
  [ "$status" -eq 0 ]
  [ "$output" = declared ]
}

@test "inheritPath = true still finds a tool that only the inherited PATH has" {
  make_path_fixture
  generate wsa-fallback "${portable[@]}" -p "$declared"
  run_lab_c 'PATH=$1; export PATH; . "$2"' sh "$ambient" "$out"
  [ "$status" -eq 0 ]
  [ "$output" = fallback ]
}

@test "inheritPath = false hides the inherited PATH completely" {
  make_path_fixture
  generate 'wsa-tool; command -v wsa-fallback || echo missing' "${portable[@]}" -n -p "$declared"
  run_lab_c 'PATH=$1; export PATH; . "$2"' sh "$ambient" "$out"
  [ "${lines[0]}" = declared ]
  case $(lab_shell_family) in
    yash)
      # yash runs its substitutive built-ins (echo, printf, test, [) only when PATH also has the external
      # command, so the declared directory alone hides echo too, and errexit ends the script
      [ "$status" -eq 127 ]
      # yash names the running dot command in the message: ".: no such command `echo'"
      [[ ${lines[1]} == *": no such command \`echo'" ]]
      ;;
    *)
      [ "$status" -eq 0 ]
      [ "${lines[1]}" = missing ]
      ;;
  esac
}

@test "an empty inherited PATH leaves a trailing colon that searches the current directory" {
  make_path_fixture
  generate 'wsa-cwd' "${portable[@]}" -p "$declared"
  run_lab_c 'PATH=; export PATH; . "$1"' sh "$out"
  [ "$status" -eq 0 ]
  [ "$output" = cwd ]
  generate 'command -v wsa-cwd || echo missing' "${portable[@]}" -n -p "$declared"
  run_lab_c 'PATH=; export PATH; . "$1"' sh "$out"
  case $(lab_shell_family) in
    yash)
      # wsa-cwd is not found, as elsewhere, but yash's substitutive echo needs an external echo on PATH
      [ "$status" -eq 127 ]
      [[ $output == *": no such command \`echo'" ]]
      [ "${#lines[@]}" -eq 1 ]
      ;;
    *) [ "$output" = missing ] ;;
  esac
}

@test "inheritPath = false without runtimeInputs sets PATH to the empty string" {
  make_path_fixture
  generate 'printf "%s\n" "${#PATH}"; wsa-cwd' "${portable[@]}" -n
  run_lab_c '. "$1"' sh "$out"
  # POSIX.1-2024 XBD 8.3 leaves the search for an unset or null PATH implementation-defined.
  case $(lab_shell_family) in
    mksh | yash | posh)
      # with PATH empty there is no printf at all: mksh R59 and posh 0.14.1 have no printf built-in,
      # and yash's substitutive printf needs an external printf on PATH; errexit ends the script there
      [ "$status" -eq 127 ]
      [ "${#lines[@]}" -eq 1 ]
      case ${lines[0]} in
        *"printf: inaccessible or not found" | *"no such command \`printf'" | *": printf: not found") ;;
        *) false ;;
      esac
      ;;
    *) [ "${lines[0]}" = 0 ] ;;
  esac
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash)
      [ "$status" -eq 0 ]
      [ "${lines[1]}" = cwd ]
      ;;
    ksh93)
      case $(lab_shell_version) in
        *93u+m*) [ "$status" -eq 0 ] || [ "$status" -eq 127 ] ;;
        *) [ "$status" -eq 127 ] ;;
      esac
      ;;
    busybox)
      [ "$status" -eq 0 ] || [ "$status" -eq 127 ]
      ;;
    mksh | yash | posh) ;; # the script ended at printf, above
    *) false ;;
  esac
}

# --- the bashOptions header ---

@test "without pipefail a failing pipeline stage is ignored" {
  generate 'false | cat </dev/null; echo after' "${portable[@]}"
  run_lab "$out"
  [ "$status" -eq 0 ]
  [ "$output" = after ]
}

@test "the default header aborts on a failed pipeline stage, or the shell rejects pipefail" {
  generate 'false | cat </dev/null; echo after'
  run_lab_c 'set -o pipefail'
  supported=$status
  run_lab "$out"
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93) [ "$supported" -eq 0 ] ;;
    yash | busybox | posh | mksh | dash) ;;
    *) false ;;
  esac
  if [ "$supported" -ne 0 ]; then
    [ "$status" -ne 0 ]
    case $output in
      *after*) false ;;
      *) ;;
    esac
    return 0
  fi
  case $(lab_shell_family) in
    ksh93)
      # ksh93u+ 2012-08-01 sets the pipeline status to 1 but errexit does not fire on it.
      case $(lab_shell_version) in
        *93u+m*) [ "$status" -eq 0 ] || [ "$status" -eq 1 ] ;;
        *)
          [ "$status" -eq 0 ]
          [ "$output" = after ]
          ;;
      esac
      ;;
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | dash)
      [ "$status" -eq 1 ]
      [ -z "$output" ]
      ;;
    *) false ;;
  esac
}

@test "nounset aborts on an unset variable and its absence does not" {
  generate 'echo "$WSA_UNSET_VARIABLE"; echo after' "${portable[@]}"
  run_lab "$out"
  [ "$status" -ne 0 ]
  case $output in
    *WSA_UNSET_VARIABLE*) ;;
    *) false ;;
  esac
  case $output in
    *after*) false ;;
    *) ;;
  esac
  generate 'echo "$WSA_UNSET_VARIABLE"; echo after' -o errexit
  run_lab "$out"
  [ "$status" -eq 0 ]
  expected=$(printf '\nafter')
  [ "$output" = "$expected" ]
}

@test "errexit is ignored in the places POSIX lists and fires on the last command of an AND-OR list" {
  generate 'false && true
echo "and-list: reached"
f() { false; echo "function-in-||: reached"; }
f || echo "f-failed"
if false; then :; fi
echo "if-condition: reached"
! true
echo "negated: reached"
true && false
echo "NOT-REACHED"' "${portable[@]}"
  run_lab "$out"
  [ "${lines[0]}" = "and-list: reached" ]
  [ "${lines[1]}" = "function-in-||: reached" ]
  [ "${lines[2]}" = "if-condition: reached" ]
  [ "${lines[3]}" = "negated: reached" ]
  case $(lab_shell_family) in
    posh)
      # posh 0.14.1 ignores errexit for every command of an AND-OR list, the last one included
      [ "$status" -eq 0 ]
      [ "${#lines[@]}" -eq 5 ]
      [ "${lines[4]}" = NOT-REACHED ]
      ;;
    *)
      [ "$status" -eq 1 ]
      [ "${#lines[@]}" -eq 4 ]
      ;;
  esac
}

@test "export NAME=\$(cmd) masks the failure that a bare assignment does not" {
  generate 'export V=$(false); echo masked-and-reached' "${portable[@]}"
  run_lab "$out"
  [ "$status" -eq 0 ]
  [ "$output" = masked-and-reached ]
  generate 'V=$(false); echo reached' "${portable[@]}"
  run_lab "$out"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "errexit inside a command substitution depends on the shell and on bash's mode" {
  generate 'x=$(false; echo still); echo "x=$x"' "${portable[@]}"
  run_lab "$out"
  status_plain=$status
  output_plain=$output
  case $(lab_shell_family) in
    bash)
      run_lab_c '[ -o posix ]'
      if [ "$status" -eq 0 ]; then
        [ "$status_plain" -eq 1 ]
        [ -z "$output_plain" ]
      else
        [ "$status_plain" -eq 0 ]
        [ "$output_plain" = x=still ]
      fi
      run_lab_c 'shopt -s inherit_errexit'
      if [ "$status" -eq 0 ]; then
        generate 'shopt -s inherit_errexit
x=$(false; echo still); echo "x=$x"' "${portable[@]}"
        run_lab "$out"
        [ "$status" -eq 1 ]
        [ -z "$output" ]
      fi
      ;;
    zsh | zsh-sh | yash | posh | mksh | ksh93 | dash)
      [ "$status_plain" -eq 1 ]
      [ -z "$output_plain" ]
      ;;
    busybox)
      # BusyBox ash 1.37.0 does not apply -e inside the command substitution (measured), like bash outside POSIX mode
      [ "$status_plain" -eq 0 ]
      [ "$output_plain" = x=still ]
      ;;
    *) false ;;
  esac
}

# --- the build-time check ---

@test "the dry-run check reports a syntax error and executes nothing" {
  cd "$BATS_TEST_TMPDIR" || return 1
  printf '%s\n' 'echo ran >ran.marker' 'if true; then echo x' >bad.sh
  run_lab "$check" bad.sh
  [ "$status" -ne 0 ]
  case $output in
    *"syntax error"*) ;;
    *) false ;;
  esac
  [ ! -e ran.marker ]
}

@test "the dry-run check passes a valid script without running it" {
  cd "$BATS_TEST_TMPDIR" || return 1
  printf '%s\n' 'echo ran >ran.marker' >good.sh
  run_lab "$check" good.sh
  [ "$status" -eq 0 ]
  [ ! -e ran.marker ]
}

@test "-O extglob is what lets the dry run parse an extglob pattern" {
  cd "$BATS_TEST_TMPDIR" || return 1
  printf '%s\n' 'shopt -s extglob' 'case $1 in +(a|b)) echo ab ;; esac' >ext.sh
  run_lab "$check" ext.sh
  [ "$status" -eq 0 ]
  run_lab "$check" -X ext.sh
  [ "$status" -ne 0 ]
  case $output in
    *"syntax error"*) ;;
    *) false ;;
  esac
}

@test "an array in runtimeEnv is declared but not exported to children" {
  run_lab_c 'bash -c '\''declare -a L=(1 2); export L; S=1; export S; env | grep -c "^L="; env | grep -c "^S="'\'''
  [ "${lines[0]}" = 0 ]
  [ "${lines[1]}" = 1 ]
}

# --- a complete application ---

@test "uppercase-file translates ASCII from an option-like filename with spaces" {
  cd "$BATS_TEST_TMPDIR" || return 1
  printf '%s\n' 'build 42' >./-build\ label
  LC_ALL=C run_lab "$app" '-build label'
  [ "$status" -eq 0 ]
  [ "$output" = 'BUILD 42' ]
}

@test "uppercase-file rejects missing arguments before opening input" {
  run_lab "$app"
  [ "$status" -eq 64 ]
  [ "$output" = 'usage: uppercase-file FILE' ]
}
