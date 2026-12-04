#!/usr/bin/env bats
# Tests for PATH management: pathlib.sh, the path_helper model, path_audit.sh, and the lookup facts they rely on.
# shellcheck disable=SC2016 # most test bodies are code for the shell under test, so their expansions are literal here
# shellcheck disable=SC2030,SC2031 # each bats test runs in its own subshell, so its exports are test-local by design

setup() {
  load ../lib/lab
  LIB=$BATS_TEST_DIRNAME/pathlib.sh
  PHLIB=$BATS_TEST_DIRNAME/path_helper_lib.sh
  PHSIM=$BATS_TEST_DIRNAME/path_helper_sim.sh
  AUDIT=$BATS_TEST_DIRNAME/path_audit.sh
  ROOT=$BATS_TEST_TMPDIR/root
  unset MANPATH
}

# make_root: a scratch tree shaped like /etc on macOS, with the awkward cases path_helper must handle.
make_root() {
  mkdir -p "$ROOT/etc/paths.d" "$ROOT/etc/manpaths.d" "$ROOT/real" "$ROOT/etc/paths.d/70-dir"
  printf '/usr/local/bin\n/usr/bin\n\n/bin\n' >"$ROOT/etc/paths"
  printf '/opt/a\n' >"$ROOT/etc/paths.d/3-a"
  printf '/opt/b\n/usr/bin\n' >"$ROOT/etc/paths.d/20-b"
  printf '/opt/z"q$HOME\n' >"$ROOT/etc/paths.d/100-z"
  printf "/opt/it's\n" >"$ROOT/etc/paths.d/101-sq"
  printf '/opt/dot\n' >"$ROOT/etc/paths.d/.dot"
  printf '/opt/nonl' >"$ROOT/etc/paths.d/50-nonl"
  printf '/opt/linked\n' >"$ROOT/real/target"
  ln -s ../../real/target "$ROOT/etc/paths.d/60-link"
  printf '/opt/in-dir\n' >"$ROOT/etc/paths.d/70-dir/f"
  printf '/opt/Y\n' >"$ROOT/etc/paths.d/Y-name"
  printf '/opt/x\n' >"$ROOT/etc/paths.d/x-name"
  printf '/usr/share/man\n' >"$ROOT/etc/manpaths"
  printf '/opt/man\n' >"$ROOT/etc/manpaths.d/10-extra"
}

# run_sim STYLE_ARGS PATH_VALUE [MANPATH_VALUE]: run the path_helper model in the shell under test.
run_sim() {
  local args=$1 pathv=$2
  export PATH_HELPER_ROOT=$ROOT SHELL=/bin/zsh
  if [ "$#" -ge 3 ]; then
    run_lab_c 'PATH=$2; MANPATH=$3; . "$1"; path_helper_main '"$args" x "$PHLIB" "$pathv" "$3"
  else
    run_lab_c 'unset MANPATH; PATH=$2; . "$1"; path_helper_main '"$args" x "$PHLIB" "$pathv"
  fi
}

@test "path_prepend moves an existing entry to the front and never duplicates it" {
  run_lab_c '
    . "$1"
    PATH=/a:/b:/c
    path_prepend /c; command -p printf "%s\n" "$PATH"
    path_prepend /d; command -p printf "%s\n" "$PATH"
    path_prepend /d; command -p printf "%s\n" "$PATH"' x "$LIB"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "/c:/a:/b" ]
  [ "${lines[1]}" = "/d:/c:/a:/b" ]
  [ "${lines[2]}" = "/d:/c:/a:/b" ]
}

@test "path_append adds at the end once and leaves an existing entry where it was" {
  run_lab_c '
    . "$1"
    PATH=/a:/b
    path_append /c; command -p printf "%s\n" "$PATH"
    path_append /a; command -p printf "%s\n" "$PATH"
    path_append /c; command -p printf "%s\n" "$PATH"' x "$LIB"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "/a:/b:/c" ]
  [ "${lines[1]}" = "/a:/b:/c" ]
  [ "${lines[2]}" = "/a:/b:/c" ]
}

@test "path_remove deletes exact entries only, not prefixes, suffixes, or substrings" {
  run_lab_c '
    . "$1"
    PATH=/a:/ab:/a:/b/a:/ba
    path_remove /a; command -p printf "%s\n" "$PATH"
    path_remove /missing; command -p printf "%s\n" "$PATH"' x "$LIB"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "/ab:/b/a:/ba" ]
  [ "${lines[1]}" = "/ab:/b/a:/ba" ]
}

@test "path_clean drops empty entries and keeps the first of each duplicate in order" {
  run_lab_c '
    . "$1"
    PATH=:/a::/b:/a:/c:
    path_clean; command -p printf "[%s]\n" "$PATH"
    PATH=
    path_clean; command -p printf "[%s]\n" "$PATH"
    PATH=/a:/b:/a
    path_has /b && command -p printf "has-b "
    path_has /c || command -p printf "no-c "
    path_has /a: || command -p printf "no-colon-form\n"' x "$LIB"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "[/a:/b:/c]" ]
  [ "${lines[1]}" = "[]" ]
  [ "${lines[2]}" = "has-b no-c no-colon-form" ]
}

@test "entries with spaces, glob characters, and a leading dash survive every edit unexpanded" {
  run_lab_c '
    . "$1"
    PATH="/x y:/*:/[ab]"
    path_prepend "/-d"
    path_append "/z z"
    path_remove "/*"
    command -p printf "%s\n" "$PATH"' x "$LIB"
  [ "$status" -eq 0 ]
  [ "$output" = "/-d:/x y:/[ab]:/z z" ]
}

@test "path_prepend and path_append refuse empty, relative, tilde, and colon-bearing directories" {
  run_lab_c '
    . "$1"
    PATH=/keep
    for d in "" . ./bin bin "~/bin" "/a:/b"; do
      path_prepend "$d"; command -p printf "%s" "$? "
      path_append "$d"; command -p printf "%s" "$? "
    done
    command -p printf "\n%s\n" "$PATH"' x "$LIB"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "1 1 1 1 1 1 1 1 1 1 1 1 " ]
  [ "${lines[1]}" = "/keep" ]
}

@test "an empty PATH entry searches the current directory in every shell, and path_clean ends that" {
  mkdir "$BATS_TEST_TMPDIR/cwd"
  printf '#!/bin/sh\necho ran-from-cwd\n' >"$BATS_TEST_TMPDIR/cwd/cwdtool"
  chmod +x "$BATS_TEST_TMPDIR/cwd/cwdtool"
  run_lab_c '
    cd "$2" || exit 9
    PATH=:/usr/bin:/bin
    command -p printf "with-empty=%s\n" "$(cwdtool 2>&1)"
    . "$1"
    path_clean
    cwdtool >/dev/null 2>&1
    command -p printf "after-clean=%s PATH=%s\n" "$?" "$PATH"' x "$LIB" "$BATS_TEST_TMPDIR/cwd"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "with-empty=ran-from-cwd" ]
  [ "${lines[1]}" = "after-clean=127 PATH=/usr/bin:/bin" ]
}

@test "a remembered command location outlives a new earlier entry until PATH is assigned again" {
  mkdir -p "$BATS_TEST_TMPDIR/d1" "$BATS_TEST_TMPDIR/d2"
  printf '#!/bin/sh\necho second\n' >"$BATS_TEST_TMPDIR/d2/runner"
  chmod +x "$BATS_TEST_TMPDIR/d2/runner"
  run_lab_c '
    PATH="$1:$2:/usr/bin:/bin"
    runner >/dev/null
    command -p printf "#!/bin/sh\necho first\n" >"$1/runner"
    chmod +x "$1/runner"
    stale=$(runner)
    PATH=$PATH
    fresh=$(runner)
    command -p printf "%s %s\n" "$stale" "$fresh"' x "$BATS_TEST_TMPDIR/d1" "$BATS_TEST_TMPDIR/d2"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | dash | busybox | mksh | yash) [ "$output" = "second first" ] ;;
    ksh93 | posh) [ "$output" = "first first" ] ;; # no usable command hash: ksh93 walks PATH each time, posh has none
    *) false ;;
  esac
}

@test "path_helper model: system files first in order, then the incoming PATH, escaped as the real tool does" {
  make_root
  run_sim -s '/usr/bin:/home/u/bin:/opt/a::/rel'
  [ "$status" -eq 0 ]
  cat >"$BATS_TEST_TMPDIR/expected" <<'EOF'
PATH="/usr/local/bin:/usr/bin:/bin:/opt/dot:/opt/a:/opt/b:/opt/nonl:/opt/z\"q\$HOME:/opt/it\'s:/opt/Y:/opt/x:/home/u/bin:/rel"; export PATH;
EOF
  expected=$(cat "$BATS_TEST_TMPDIR/expected")
  [ "$output" = "$expected" ]
}

@test "path_helper model: the user's own earlier entries are demoted behind the system entries" {
  make_root
  run_sim -s '/home/u/bin:/opt/mine:/usr/bin'
  [ "$status" -eq 0 ]
  case $output in
    *'/opt/x:/home/u/bin:/opt/mine"; export PATH;') ;;
    *) false ;;
  esac
  case $output in
    'PATH="/usr/local/bin:/usr/bin:/bin:'*) ;;
    *) false ;;
  esac
}

@test "path_helper model: csh output is the default for a SHELL containing csh and -s overrides it" {
  make_root
  export PATH_HELPER_ROOT=$ROOT SHELL=/bin/tcsh
  run_lab_c 'PATH=/home/u/bin; MANPATH=/m1:/m2; . "$1"; path_helper_main' x "$PHLIB"
  [ "$status" -eq 0 ]
  cat >"$BATS_TEST_TMPDIR/expected" <<'EOF'
setenv PATH "/usr/local/bin:/usr/bin:/bin:/opt/dot:/opt/a:/opt/b:/opt/nonl:/opt/z\"q\$HOME:/opt/it\'s:/opt/Y:/opt/x:/home/u/bin";
setenv MANPATH "/usr/share/man:/opt/man:/m1:/m2":;
EOF
  expected=$(cat "$BATS_TEST_TMPDIR/expected")
  [ "$output" = "$expected" ]
  run_lab_c 'PATH=/home/u/bin; . "$1"; path_helper_main -s' x "$PHLIB"
  [ "$status" -eq 0 ]
  case $output in
    'PATH="'*'"; export PATH;') ;;
    *) false ;;
  esac
}

@test "path_helper model: MANPATH is touched only when it is set, and the sh form ends with a colon" {
  make_root
  run_sim -s '/home/u/bin'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  run_sim -s '/home/u/bin' '/m1:/m2'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[1]}" = 'MANPATH="/usr/share/man:/opt/man:/m1:/m2:"; export MANPATH;' ]
}

@test "path_helper model: a bad option or an operand prints the usage line and fails" {
  run_lab_c '. "$1"; path_helper_main -x; command -p printf "\nstatus=%s\n" "$?"; path_helper_main extra; command -p printf "\nstatus=%s\n" "$?"' x "$PHLIB"
  [ "$status" -eq 0 ]
  case $output in
    *'usage: path_helper [-c | -s]'*'status=1'*'usage: path_helper [-c | -s]'*'status=1') ;;
    *) false ;;
  esac
}

@test "the standalone path_helper_sim.sh runs under the shell under test and prints a PATH assignment" {
  make_root
  export PATH_HELPER_ROOT=$ROOT SHELL=/bin/zsh
  run_lab "$PHSIM" -s
  [ "$status" -eq 0 ]
  case $output in
    'PATH="/usr/local/bin:/usr/bin:/bin:/opt/dot:/opt/a:'*) ;;
    *) false ;;
  esac
}

@test "path_helper model: re-running it on its own output is stable when no entry needs escaping" {
  mkdir -p "$ROOT/etc/paths.d"
  printf '/usr/bin\n/bin\n' >"$ROOT/etc/paths"
  printf '/opt/with space\n' >"$ROOT/etc/paths.d/10-sp"
  export PATH_HELPER_ROOT=$ROOT SHELL=/bin/zsh
  run_lab_c '
    PATH=/home/u/bin; . "$1"
    eval "$(path_helper_main -s)"; first=$PATH
    eval "$(path_helper_main -s)"; second=$PATH
    [ "$first" = "$second" ] && command -p printf "stable\n"
    command -p printf "%s\n" "$first"' x "$PHLIB"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "stable" ]
  [ "${lines[1]}" = "/usr/bin:/bin:/opt/with space:/home/u/bin" ]
}

@test "path_helper model: a backtick in a system file is not escaped, so eval executes it" {
  mkdir -p "$ROOT/etc/paths.d"
  # command -p echo, because yash finds its echo builtin only while PATH (here /home/u/bin) holds an echo.
  printf '/opt/inj/`command -p echo INJECTED`\n' >"$ROOT/etc/paths.d/10-x"
  export PATH_HELPER_ROOT=$ROOT SHELL=/bin/zsh
  run_lab_c '
    PATH=/home/u/bin; . "$1"
    path_helper_main -s
    eval "$(path_helper_main -s)"
    command -p printf "%s\n" "$PATH"' x "$PHLIB"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'PATH="/opt/inj/`command -p echo INJECTED`:/home/u/bin"; export PATH;' ]
  [ "${lines[1]}" = "/opt/inj/INJECTED:/home/u/bin" ]
}

@test "path_helper model: an apostrophe is escaped to backslash-apostrophe, which a double-quoted eval keeps" {
  mkdir -p "$ROOT/etc/paths.d"
  printf "/opt/it's\n" >"$ROOT/etc/paths.d/10-sq"
  export PATH_HELPER_ROOT=$ROOT SHELL=/bin/zsh
  run_lab_c '
    PATH=/home/u/bin; . "$1"
    eval "$(path_helper_main -s)"
    command -p printf "%s\n" "$PATH"' x "$PHLIB"
  [ "$status" -eq 0 ]
  [ "$output" = "/opt/it\\'s:/home/u/bin" ]
}

@test "the real macOS path_helper and the model print byte-identical output on the same tree" {
  make_root
  if [ -x /usr/libexec/path_helper ]; then
    real=$(env -i PATH='/usr/bin:/home/u/bin:/opt/a::/rel' MANPATH='/m1:/m2' SHELL=/bin/zsh PATH_HELPER_ROOT="$ROOT" /usr/libexec/path_helper -s)
    run_sim -s '/usr/bin:/home/u/bin:/opt/a::/rel' '/m1:/m2'
    [ "$status" -eq 0 ]
    [ "$output" = "$real" ]
    real=$(env -i PATH='/home/u/bin' MANPATH='/m1' SHELL=/bin/zsh PATH_HELPER_ROOT="$ROOT" /usr/libexec/path_helper -c)
    run_sim -c '/home/u/bin' '/m1'
    [ "$status" -eq 0 ]
    [ "$output" = "$real" ]
  else
    # No Apple tool on this host (Linux): path_helper is a macOS file and has no counterpart to compare with.
    [ ! -e /usr/libexec/path_helper ]
    if command -v path_helper >/dev/null 2>&1; then
      false
    fi
  fi
}

@test "path_audit.sh reports empty, relative, tilde, duplicate, missing, and world-writable entries" {
  mkdir -p "$BATS_TEST_TMPDIR/ok" "$BATS_TEST_TMPDIR/ww" "$BATS_TEST_TMPDIR/sticky"
  chmod 0777 "$BATS_TEST_TMPDIR/ww"
  chmod 1777 "$BATS_TEST_TMPDIR/sticky"
  ok=$BATS_TEST_TMPDIR/ok
  value="$ok:$ok:$BATS_TEST_TMPDIR/gone::bin:.:~/x:$BATS_TEST_TMPDIR/ww:$BATS_TEST_TMPDIR/sticky"
  run_lab "$AUDIT" "$value"
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "duplicate 2 $ok" ]
  [ "${lines[1]}" = "missing 3 $BATS_TEST_TMPDIR/gone" ]
  [ "${lines[2]}" = "empty 4 (empty)" ]
  [ "${lines[3]}" = "relative 5 bin" ]
  [ "${lines[4]}" = "relative 6 ." ]
  [ "${lines[5]}" = "tilde 7 ~/x" ]
  [ "${lines[6]}" = "writable 8 $BATS_TEST_TMPDIR/ww" ]
  [ "${lines[7]}" = "findings 7" ]
  [ "${#lines[@]}" -eq 8 ]
  run_lab "$AUDIT" "$ok:$BATS_TEST_TMPDIR/sticky"
  [ "$status" -eq 0 ]
  [ "$output" = "findings 0" ]
}

@test "a literal tilde in PATH is never expanded by env, and only bash outside POSIX mode expands it for its own lookups" {
  mkdir -p "$BATS_TEST_TMPDIR/home/bin"
  printf '#!/bin/sh\necho tilde-tool-ran\n' >"$BATS_TEST_TMPDIR/home/bin/ttool"
  chmod +x "$BATS_TEST_TMPDIR/home/bin/ttool"
  # HOME goes in through the environment: an in-script HOME assignment did not change `~` in bash 5.3.15 on macOS.
  HOME=$BATS_TEST_TMPDIR/home run_lab_c '
    PATH="~/bin:/usr/bin:/bin"; export PATH
    [ -n "${BASH_VERSION-}" ] && set +o posix
    ttool >/dev/null 2>&1; command -p printf "default=%s " "$?"
    [ -n "${BASH_VERSION-}" ] && set -o posix
    hash -r 2>/dev/null
    ttool >/dev/null 2>&1; command -p printf "posix=%s " "$?"
    env ttool >/dev/null 2>&1; command -p printf "env=%s\n" "$?"' x
  [ "$status" -eq 0 ]
  family=$(lab_shell_family)
  version=$(lab_shell_version)
  case $family in
    bash)
      # bash 3.2.57 (Apple) expands the tilde even in POSIX mode; bash 5.3 (findcmd.c) does not; versions between are not asserted.
      case $version in
        3.2.*) [ "$output" = "default=0 posix=0 env=127" ] ;;
        5.3.*) [ "$output" = "default=0 posix=127 env=127" ] ;;
        *)
          case $output in
            'default=0 posix='*' env=127') ;;
            *) false ;;
          esac
          ;;
      esac
      ;;
    zsh | zsh-sh | dash | ksh93) [ "$output" = "default=127 posix=127 env=127" ] ;;
    yash | busybox | posh | mksh) # the shell's own lookup is not asserted (unverified here); env never expands a tilde
      case $output in
        *' env=127') ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "native zsh ties the path array to PATH and typeset -U keeps the first of each entry; zsh as sh and other shells do not" {
  run_lab_c '
    PATH=/x:/y
    out=$( eval "typeset -U path; path=(/p /q /p /r); printf %s \"\$PATH\"" 2>/dev/null )
    command -p printf "[%s]\n" "$out"' x
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = "[/p:/q:/r]" ] ;;
    zsh-sh) [ "$output" = "[/x:/y]" ] ;;
    bash | dash | busybox | mksh | yash | posh | ksh93) [ "$output" != "[/p:/q:/r]" ] ;;
    *) false ;;
  esac
}

@test "getconf PATH under command -p names the standard utility directories" {
  # The value is captured first: macOS ksh93u+ 2012 fails a command -p lookup that is the first command of a -c string.
  run_lab_c 'out=$(command -p getconf PATH); command -p printf "%s\n" "$out"' x
  [ "$status" -eq 0 ]
  case ":$output:" in
    *:/usr/bin:* | *:/bin:*) ;;
    *) false ;;
  esac
  case $output in
    /*) ;;
    *) false ;;
  esac
}

@test "execvp falls back to a built-in default path when PATH is unset, and that default never includes the current directory" {
  mkdir "$BATS_TEST_TMPDIR/cwd2"
  printf '#!/bin/sh\necho ran-from-cwd\n' >"$BATS_TEST_TMPDIR/cwd2/cwdtool2"
  chmod +x "$BATS_TEST_TMPDIR/cwd2/cwdtool2"
  run_lab_c '
    envbin=$(command -v env) || exit 9
    cd "$1" || exit 9
    "$envbin" -i sh -c "echo found-sh"
    "$envbin" -i cwdtool2 >/dev/null 2>&1; command -p printf "cwdtool2=%s\n" "$?"' x "$BATS_TEST_TMPDIR/cwd2"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "found-sh" ]
  [ "${lines[1]}" = "cwdtool2=127" ]
}
