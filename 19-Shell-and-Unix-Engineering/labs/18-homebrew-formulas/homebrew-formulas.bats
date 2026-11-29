#!/usr/bin/env bats
# Tests for the Homebrew formula shell mechanisms in this directory.
# Every script runs under the shell under test (LAB_SHELL); the generated wrappers run under bash,
# because that is what Homebrew's template names.

# shellcheck disable=SC2030,SC2031 # bats runs each test in its own subshell, so the exports are per-test by design

setup() {
  load ../lib/lab
  LABDIR="$BATS_TEST_DIRNAME"
  WORK="$BATS_TEST_TMPDIR"
  unset LAB_BASH LAB_INNER_SH AWK
}

# has_line LINE: succeed when $output contains LINE as a whole line.
has_line() {
  printf '%s\n' "$output" | grep -qxF -- "$1"
}

# file_is FILE EXPECTED: succeed when FILE holds exactly EXPECTED (trailing newlines ignored).
file_is() {
  actual=$(cat "$1")
  [ "$actual" = "$2" ]
}

# lacks_line LINE: fail when $output contains LINE as a whole line (a bare `! has_line` would not fail a bats test).
lacks_line() {
  if has_line "$1"; then return 1; fi
}

# --- write_exec_script and write_env_script -----------------------------------------------------

@test "write_exec_script text is a bash shebang and exec of the quoted target" {
  run_lab "$LABDIR/wrapper.sh" exec /opt/x/bin/tool
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' '#!/bin/bash' 'exec "/opt/x/bin/tool" "$@"')" ]
}

@test "write_env_script text puts KEY=\"value\" before exec and leaves two spaces for the empty args" {
  # shellcheck disable=SC2016 # $HOME stays literal: the wrapper text must contain it unexpanded
  run_lab "$LABDIR/wrapper.sh" env /opt/x/bin/tool 'FOO=a b' 'BAR=$HOME'
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the expected text holds a literal $HOME
  [ "$output" = "$(printf '%s\n' '#!/bin/bash' 'FOO="a b" BAR="$HOME" exec "/opt/x/bin/tool"  "$@"')" ]
}

@test "the hardened wrapper single-quotes the target and every value" {
  run_lab "$LABDIR/wrapper.sh" env-quoted "/opt/x/it's/tool" "FOO=it's here"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' '#!/bin/bash' "FOO='it'\\''s here' exec '/opt/x/it'\\''s/tool' \"\$@\"")" ]
}

@test "an exec wrapper passes arguments through intact, including empty and spaced ones" {
  run_lab "$LABDIR/wrapper-demo.sh" args "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' '3 args: <a> <b c> <>' 'FOO=<unset>')" ]
}

@test "an exec wrapper returns the target's exit status" {
  run_lab "$LABDIR/wrapper-demo.sh" status "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "status=7" ]
}

@test "an env wrapper bakes in its variable and overrides the inherited one" {
  run_lab "$LABDIR/wrapper-demo.sh" env "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' '1 args: <x>' 'FOO=<a b>')" ]
}

@test "a command substitution inside a raw env value runs every time the wrapper starts" {
  run_lab "$LABDIR/wrapper-demo.sh" inject-raw "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' '0 args:' 'FOO=<INJECTED>')" ]
}

@test "the same value through the hardened wrapper stays literal" {
  run_lab "$LABDIR/wrapper-demo.sh" inject-quoted "$WORK"
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the output holds a literal command substitution
  [ "$output" = "$(printf '%s\n' '0 args:' 'FOO=<$(printf INJECTED)>')" ]
}

@test "a double quote in a raw env value breaks the wrapper before the target can run" {
  run_lab "$LABDIR/wrapper-demo.sh" quote-break "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'raw wrapper failed, target did not run' '0 args:' 'FOO=<a"b>' 'quoted wrapper status=0')" ]
}

# --- the sh -c idioms ----------------------------------------------------------------------------

@test "sh -c on a path with a space splits it, the exec \"\$1\" form does not" {
  run_lab "$LABDIR/sh-c-idioms.sh" string-vs-argv "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'string form status=127' 'prog-ran' 'argv form status=0')" ]
}

@test "the command_name operand of sh -c becomes \$0" {
  run_lab "$LABDIR/sh-c-idioms.sh" arg0
  [ "$status" -eq 0 ]
  [ "$output" = "brew-sandbox-exec" ]
}

@test "the runner idiom changes directory and passes arguments untouched, even -n and a glob" {
  # shellcheck disable=SC2016 # the code belongs to the inner shell
  run_lab "$LABDIR/sh-c-idioms.sh" runner "$WORK" sh -c 'pwd -P; printf "<%s>" "$@"; echo' x -n '*' ''
  [ "$status" -eq 0 ]
  expected=$(cd "$WORK" && pwd -P)
  [ "$output" = "$(printf '%s\n' "$expected" '<-n><*><>')" ]
}

@test "the runner idiom returns the command's exit status because exec replaces the shell" {
  run_lab "$LABDIR/sh-c-idioms.sh" runner "$WORK" sh -c 'exit 7'
  [ "$status" -eq 7 ]
}

@test "the runner idiom does not run the command when cd fails" {
  run_lab "$LABDIR/sh-c-idioms.sh" runner "$WORK/no-such-dir" touch "$WORK/marker"
  [ "$status" -ne 0 ]
  [ ! -e "$WORK/marker" ]
}

# --- environment filtering -----------------------------------------------------------------------

@test "the sensitive? heuristic matches substrings of the lowercased name and misses other secret names" {
  run_lab "$LABDIR/env-scrub.sh" sensitive AWS_SECRET_ACCESS_KEY GITHUB_TOKEN SSH_AUTH_SOCK MY_PASSWORD \
    MONKEY GITHUB_PAT DATABASE_URL
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' 'AWS_SECRET_ACCESS_KEY yes' 'GITHUB_TOKEN yes' 'SSH_AUTH_SOCK yes' 'MY_PASSWORD yes' \
    'MONKEY yes' 'GITHUB_PAT no' 'DATABASE_URL no')
  [ "$output" = "$expected" ]
}

@test "the bin/brew filter keeps its allowlist and HOMEBREW_ names and drops everything else" {
  unset CI
  export AWS_SECRET_ACCESS_KEY=EXAMPLE-NOT-A-REAL-KEY
  export BASH_ENV=/evil/bash-env
  export LD_PRELOAD=/evil/preload.so
  export GITHUB_REPOSITORY=owner/repo
  export HOMEBREW_FOO='a b'
  export HOMEBREW_EMPTY=
  export HOME=/home/example
  run_lab "$LABDIR/env-scrub.sh" filter
  [ "$status" -eq 0 ]
  has_line 'HOMEBREW_FOO=a b'
  has_line 'HOME=/home/example'
  has_line 'PATH=/usr/bin:/bin:/usr/sbin:/sbin'
  lacks_line 'AWS_SECRET_ACCESS_KEY=EXAMPLE-NOT-A-REAL-KEY'
  lacks_line 'BASH_ENV=/evil/bash-env'
  lacks_line 'LD_PRELOAD=/evil/preload.so'
  lacks_line 'GITHUB_REPOSITORY=owner/repo'
  lacks_line 'HOMEBREW_EMPTY='
}

@test "under CI the filter keeps GITHUB_ names except those containing TOKEN, so GITHUB_PAT leaks through" {
  export CI=1
  export GITHUB_REPOSITORY=owner/repo
  export GITHUB_TOKEN=EXAMPLE-NOT-A-REAL-TOKEN
  export GITHUB_PAT=EXAMPLE-NOT-A-REAL-PAT
  run_lab "$LABDIR/env-scrub.sh" filter
  [ "$status" -eq 0 ]
  has_line 'CI=1'
  has_line 'GITHUB_REPOSITORY=owner/repo'
  has_line 'GITHUB_PAT=EXAMPLE-NOT-A-REAL-PAT'
  lacks_line 'GITHUB_TOKEN=EXAMPLE-NOT-A-REAL-TOKEN'
}

# --- brew.env loading ----------------------------------------------------------------------------

@test "brew.env values are literal: quotes stay, \$HOME is not expanded, backslashes stay, padding is trimmed" {
  # shellcheck disable=SC2016 # the file must contain a literal $HOME and a literal backslash-n
  printf '%s\n' 'HOMEBREW_QUOTED="a b"' 'HOMEBREW_DIR=$HOME/x' 'HOMEBREW_BS=a\nb' '  HOMEBREW_PAD=1  ' >"$WORK/brew.env"
  run_lab "$LABDIR/env-file.sh" "$WORK/brew.env" HOMEBREW_QUOTED HOMEBREW_DIR HOMEBREW_BS HOMEBREW_PAD
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # the expected text holds a literal $HOME and a literal backslash-n
  expected=$(printf '%s\n' 'HOMEBREW_QUOTED=<"a b">' 'HOMEBREW_DIR=<$HOME/x>' 'HOMEBREW_BS=<a\nb>' 'HOMEBREW_PAD=<1>')
  [ "$output" = "$expected" ]
}

@test "a brew.env whose last line has no newline silently loses that line" {
  printf 'HOMEBREW_FIRST=1\nHOMEBREW_LAST=2' >"$WORK/brew.env"
  run_lab "$LABDIR/env-file.sh" "$WORK/brew.env" HOMEBREW_FIRST HOMEBREW_LAST
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'HOMEBREW_FIRST=<1>' 'HOMEBREW_LAST unset')" ]
}

@test "brew.env cannot replace the variables bin/brew sets, but a longer name is accepted, and other names are ignored" {
  printf '%s\n' 'HOMEBREW_PREFIX=/evil' 'HOMEBREW_PREFIXED=1' 'PATH=/evil' 'LD_PRELOAD=/evil.so' 'https_proxy=http://proxy.example:3128' \
    >"$WORK/brew.env"
  original_path=$PATH
  run_lab "$LABDIR/env-file.sh" "$WORK/brew.env" HOMEBREW_PREFIX HOMEBREW_PREFIXED PATH LD_PRELOAD https_proxy
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' 'HOMEBREW_PREFIX=</real/prefix>' 'HOMEBREW_PREFIXED=<1>' "PATH=<$original_path>" \
    'LD_PRELOAD unset' 'https_proxy=<http://proxy.example:3128>')
  [ "$output" = "$expected" ]
}

@test "a CRLF brew.env keeps the carriage return inside the value" {
  printf 'HOMEBREW_CR=1\r\n' >"$WORK/brew.env"
  run_lab "$LABDIR/env-file.sh" "$WORK/brew.env" HOMEBREW_CR
  [ "$status" -eq 0 ]
  [ "$output" = "HOMEBREW_CR=<1$(printf '\r')>" ]
}

@test "HOMEBREW_EXPERIMENTAL_RUST_FRONTEND in brew.env is refused with a warning" {
  printf 'HOMEBREW_EXPERIMENTAL_RUST_FRONTEND=1\n' >"$WORK/brew.env"
  run_lab "$LABDIR/env-file.sh" "$WORK/brew.env" HOMEBREW_EXPERIMENTAL_RUST_FRONTEND
  [ "$status" -eq 0 ]
  has_line 'Warning: Ignoring HOMEBREW_EXPERIMENTAL_RUST_FRONTEND. This cannot be set in an env file.'
  has_line 'HOMEBREW_EXPERIMENTAL_RUST_FRONTEND unset'
}

# --- inreplace -----------------------------------------------------------------------------------

@test "gsub replaces every literal occurrence, sub only the first" {
  printf '%s\n' 'PREFIX=/usr/local' 'BIN=/usr/local/bin /usr/local/sbin' >"$WORK/Makefile"
  cp "$WORK/Makefile" "$WORK/Makefile.sub"
  run_lab "$LABDIR/inreplace.sh" gsub "$WORK/Makefile" /usr/local /opt/homebrew
  [ "$status" -eq 0 ]
  file_is "$WORK/Makefile" "$(printf '%s\n' 'PREFIX=/opt/homebrew' 'BIN=/opt/homebrew/bin /opt/homebrew/sbin')"
  run_lab "$LABDIR/inreplace.sh" sub "$WORK/Makefile.sub" /usr/local /opt/homebrew
  [ "$status" -eq 0 ]
  file_is "$WORK/Makefile.sub" "$(printf '%s\n' 'PREFIX=/opt/homebrew' 'BIN=/usr/local/bin /usr/local/sbin')"
}

@test "a replacement that matches nothing fails loudly and leaves the file alone" {
  printf '%s\n' 'PREFIX=/usr/local' >"$WORK/Makefile"
  run_lab "$LABDIR/inreplace.sh" gsub "$WORK/Makefile" /nowhere /opt/homebrew
  [ "$status" -eq 1 ]
  [ "$output" = "inreplace failed: expected replacement of /nowhere" ]
  file_is "$WORK/Makefile" 'PREFIX=/usr/local'
}

@test "BEFORE is a literal and AFTER keeps backslashes and ampersands, in every installed awk" {
  tried=0
  all_awks=$(lab_awks)
  awks=$(printf '%s\n' "$all_awks" | grep -v ' ')
  for awk_cmd in $awks; do
    printf '%s\n' 'x 1.2 1x2 y' >"$WORK/f"
    # shellcheck disable=SC2016 # the backslash-one and ampersand are the literal replacement text
    export AWK=$awk_cmd
    run_lab "$LABDIR/inreplace.sh" gsub "$WORK/f" '1.2' '\1&'
    [ "$status" -eq 0 ]
    file_is "$WORK/f" 'x \1& 1x2 y'
    tried=$((tried + 1))
  done
  [ "$tried" -ge 1 ]
}

@test "the naive sed form treats BEFORE as a regexp and also rewrites 1x2" {
  printf '%s\n' 'x 1.2 1x2 y' >"$WORK/f"
  run_lab "$LABDIR/inreplace.sh" sed-naive "$WORK/f" '1.2' X
  [ "$status" -eq 0 ]
  [ "$output" = 'x X X y' ]
}

# --- the bash startup the shebang selects --------------------------------------------------------

@test "a plain bash sources BASH_ENV before the command" {
  run_lab "$LABDIR/bash-p-probe.sh" benv-plain "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'BASH_ENV-ran' 'body')" ]
}

@test "bash -p ignores BASH_ENV" {
  run_lab "$LABDIR/bash-p-probe.sh" benv-p "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "body" ]
}

@test "a plain bash imports an exported function from its parent" {
  run_lab "$LABDIR/bash-p-probe.sh" func-plain "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "function imported" ]
}

@test "bash -p does not import exported functions" {
  run_lab "$LABDIR/bash-p-probe.sh" func-p "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "function not imported" ]
}

@test "a #!bash -pu script runs with both privileged mode and nounset" {
  run_lab "$LABDIR/bash-p-probe.sh" shebang "$WORK"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'p=yes' 'u=yes')" ]
}

@test "the bin/brew guard passes only in bash and fails cleanly, in single-bracket syntax, in every other shell" {
  run_lab "$LABDIR/brew-guard.sh"
  case $(lab_shell_family) in
    bash)
      [ "$status" -eq 0 ]
      [ "$output" = "bash-ok" ]
      ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -eq 1 ]
      [ "$output" = "Error: Bash is required to run brew." ]
      ;;
    *) false ;;
  esac
}

# --- brew shellenv -------------------------------------------------------------------------------

@test "the shellenv PATH line adds no trailing colon when PATH was unset, and prepends when it was set" {
  run_lab "$LABDIR/shellenv-lines.sh" path UNSET
  [ "$status" -eq 0 ]
  [ "$output" = "</opt/h/bin:/opt/h/sbin>" ]
  run_lab "$LABDIR/shellenv-lines.sh" path /usr/bin
  [ "$status" -eq 0 ]
  [ "$output" = "</opt/h/bin:/opt/h/sbin:/usr/bin>" ]
}

@test "the shellenv MANPATH line trims surrounding colons, then leads with one so man keeps its default path" {
  export MANPATH='::/a:/b::'
  run_lab "$LABDIR/shellenv-lines.sh" manpath
  [ "$status" -eq 0 ]
  [ "$output" = "<:/a:/b>" ]
  export MANPATH=/a
  run_lab "$LABDIR/shellenv-lines.sh" manpath
  [ "$status" -eq 0 ]
  [ "$output" = "<:/a>" ]
}

@test "the shellenv MANPATH line leaves an empty or unset MANPATH alone" {
  export MANPATH=
  run_lab "$LABDIR/shellenv-lines.sh" manpath
  [ "$status" -eq 0 ]
  [ "$output" = "<>" ]
  unset MANPATH
  run_lab "$LABDIR/shellenv-lines.sh" manpath
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = "<>" ] ;; # zsh ties MANPATH to the manpath array, so it is never unset
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = "<unset>" ] ;;
    *) false ;;
  esac
}

# --- what the generated wrapper depends on ------------------------------------------------------

@test "an assignment prefix on exec reaches the program exec starts, although POSIX leaves its export unspecified" {
  run_lab_c 'FOO=bar exec /usr/bin/env'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) has_line 'FOO=bar' ;;
    *) false ;;
  esac
}
