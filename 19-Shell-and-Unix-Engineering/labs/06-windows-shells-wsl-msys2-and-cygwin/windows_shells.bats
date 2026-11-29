#!/usr/bin/env bats
# Tests for the Windows shell lab: the MSYS2 argument-conversion model, environment detection,
# and what a carriage return does to a Unix shell script.
# shellcheck disable=SC2030,SC2031 # bats runs every test in its own subshell, so exports stay per test

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  MODEL=$LAB_DIR/msys_pathconv.sh
  DETECT=$LAB_DIR/detect_env.sh
  PROBE=$LAB_DIR/crlf_probe.sh
  unset MSYS_NO_PATHCONV MSYS2_ARG_CONV_EXCL LAB_MSYS_ROOT MSYSTEM
}

# --- MSYS2 argument conversion model (msys2-runtime winsup/cygwin/msys2_path_conv.cc) ---

@test "model: a rooted POSIX path hangs off the MSYS2 root and uses forward slashes" {
  run_lab "$MODEL" /foo
  [ "$status" -eq 0 ]
  [ "$output" = "C:/msys64/foo" ]
}

@test "model: the root's Windows location comes from the runtime, not from the argument" {
  export LAB_MSYS_ROOT=D:/tools/msys
  run_lab "$MODEL" /foo
  [ "$output" = "D:/tools/msys/foo" ]
}

@test "model: --dir=/foo converts only the value after the equals sign" {
  run_lab "$MODEL" --dir=/foo
  [ "$output" = "--dir=C:/msys64/foo" ]
}

@test "model: a POSIX path list becomes a semicolon list with backslashes" {
  run_lab "$MODEL" --dir=/foo:/bla
  [ "$output" = '--dir=C:\msys64\foo;C:\msys64\bla' ]
}

@test "model: an environment entry KEY=VALUE goes through the same heuristic" {
  run_lab "$MODEL" MYVAR=/foo MYVAR=/foo:/bar
  [ "${lines[0]}" = "MYVAR=C:/msys64/foo" ]
  [ "${lines[1]}" = 'MYVAR=C:\msys64\foo;C:\msys64\bar' ]
}

@test "model: a single-letter first element is the drive automount" {
  run_lab "$MODEL" /c/Users/x /c
  [ "${lines[0]}" = "C:/Users/x" ]
  [ "${lines[1]}" = "C:/" ]
}

@test "model: /dev/null becomes nul" {
  run_lab "$MODEL" /dev/null
  [ "$output" = "nul" ]
}

@test "model: arguments that already look like Windows paths are left alone" {
  run_lab "$MODEL" 'C:\nope' C:/nope
  [ "${lines[0]}" = 'C:\nope' ]
  [ "${lines[1]}" = "C:/nope" ]
}

@test "model: /c:\\dir (escaped Windows path) drops the leading slash" {
  run_lab "$MODEL" '/c:\Users\x'
  [ "$output" = "c:/Users/x" ]
}

@test "model: -I/path and -Wl,-rpath,/path convert the path part" {
  run_lab "$MODEL" -I/usr/include -Wl,-rpath,/foo
  [ "${lines[0]}" = "-IC:/msys64/usr/include" ]
  [ "${lines[1]}" = "-Wl,-rpath,C:/msys64/foo" ]
}

@test "model: a sed or awk address that looks like a path is converted (the false positive)" {
  run_lab "$MODEL" /pattern/d
  [ "$output" = "C:/msys64/pattern/d" ]
}

@test "model: a double leading slash with a later slash is UNC and is copied unchanged" {
  run_lab "$MODEL" //pattern/d
  [ "$output" = "//pattern/d" ]
}

@test "model: a double leading slash with no later slash loses one slash (cmd //c)" {
  run_lab "$MODEL" //c //foo
  [ "${lines[0]}" = "/c" ]
  [ "${lines[1]}" = "/foo" ]
}

@test "model: cmd's /c switch is read as the drive-C automount" {
  run_lab "$MODEL" /c
  [ "$output" = "C:/" ]
}

@test "model: a rooted path ends at the first space and the rest is copied untouched" {
  run_lab "$MODEL" '/foo bar'
  [ "$output" = "C:/msys64/foo bar" ]
}

@test "model: whitespace before the first slash switches the conversion off" {
  run_lab "$MODEL" 'hello /foo'
  [ "$output" = "hello /foo" ]
}

# shellcheck disable=SC2088 # the literal tilde is the argument under test
@test "model: the skip rules leave tilde, glob, IPv6, URL and Git revision syntax alone" {
  run_lab "$MODEL" '~/x' '/tmp/*.o' 'a::b/c' 'http://example.com/x' ':/message' 'HEAD:./name'
  [ "${lines[0]}" = "~/x" ]
  [ "${lines[1]}" = "/tmp/*.o" ]
  [ "${lines[2]}" = "a::b/c" ]
  [ "${lines[3]}" = "http://example.com/x" ]
  [ "${lines[4]}" = ":/message" ]
  [ "${lines[5]}" = "HEAD:./name" ]
}

@test "model: MSYS2_ARG_CONV_EXCL excludes by prefix and only the matching arguments" {
  export MSYS2_ARG_CONV_EXCL='--dir='
  run_lab "$MODEL" --dir=/foo /foo
  [ "${lines[0]}" = "--dir=/foo" ]
  [ "${lines[1]}" = "C:/msys64/foo" ]
}

@test "model: MSYS2_ARG_CONV_EXCL takes several prefixes separated by semicolons" {
  export MSYS2_ARG_CONV_EXCL='--dir=;--bla=;/test'
  run_lab "$MODEL" --bla=/x /test/y /other
  [ "${lines[0]}" = "--bla=/x" ]
  [ "${lines[1]}" = "/test/y" ]
  [ "${lines[2]}" = "C:/msys64/other" ]
}

@test "model: MSYS2_ARG_CONV_EXCL=* excludes everything" {
  export MSYS2_ARG_CONV_EXCL='*'
  run_lab "$MODEL" /foo --dir=/foo:/bla
  [ "${lines[0]}" = "/foo" ]
  [ "${lines[1]}" = "--dir=/foo:/bla" ]
}

@test "model: MSYS_NO_PATHCONV disables conversion even when it is set to the empty string" {
  export MSYS_NO_PATHCONV=
  run_lab "$MODEL" /foo
  [ "$output" = "/foo" ]
}

# --- environment detection ---

@test "detect: MSYSTEM unset means MSYS, and the empty string means MINGW64" {
  run_lab "$DETECT" sysname
  [ "$output" = "MSYS" ]
  export MSYSTEM=
  run_lab "$DETECT" sysname
  [ "$output" = "MINGW64" ]
}

@test "detect: MSYSTEM maps to the sysname prefix the way uname.cc get_sysname does" {
  local pair
  for pair in MSYS=MSYS CYGWIN=CYGWIN MINGW64=MINGW64 UCRT64=MINGW64 CLANG64=MINGW64 CLANGARM64=MINGW64 MINGW32=MINGW32 CLANG32=MINGW32; do
    export MSYSTEM=${pair%%=*}
    run_lab "$DETECT" sysname
    [ "$status" -eq 0 ]
    [ "$output" = "${pair#*=}" ] || {
      echo "MSYSTEM=$MSYSTEM gave $output, wanted ${pair#*=}" >&2
      false
    }
  done
}

@test "detect: classify tells the four Windows-hosted environments apart" {
  run_lab "$DETECT" classify CYGWIN_NT-10.0-26100 ''
  [ "$output" = "cygwin" ]
  run_lab "$DETECT" classify MSYS_NT-10.0-26100 ''
  [ "$output" = "msys" ]
  run_lab "$DETECT" classify MINGW64_NT-10.0-26100 ''
  [ "$output" = "mingw" ]
  run_lab "$DETECT" classify Linux '5.15.167.4-microsoft-standard-WSL2 (root@build) #1 SMP'
  [ "$output" = "wsl2" ]
}

@test "detect: a plain Linux kernel and macOS are not Windows" {
  run_lab "$DETECT" classify Linux 'Linux version 6.8.0-generic (buildd@host) #1 SMP'
  [ "$output" = "linux" ]
  run_lab "$DETECT" classify Darwin ''
  [ "$output" = "other" ]
}

@test "detect: WSLENV entries carry NAME/flags with p, l, u and w" {
  run_lab "$DETECT" wslenv 'GOPATH/l:USERPROFILE/w:SOMEVAR/wp:PLAIN:WSLPATH/up'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "GOPATH list" ]
  [ "${lines[1]}" = "USERPROFILE win32-from-wsl-only" ]
  [ "${lines[2]}" = "SOMEVAR path win32-from-wsl-only" ]
  [ "${lines[3]}" = "PLAIN plain" ]
  [ "${lines[4]}" = "WSLPATH path wsl-from-win32-only" ]
  [ "${#lines[@]}" -eq 5 ]
}

@test "detect: an empty WSLENV has no entries" {
  run_lab "$DETECT" wslenv ''
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "detect: the automount root decides the WSL path of a drive" {
  run_lab "$DETECT" wslmap /mnt/ /mnt/c/Users/me
  [ "$output" = 'C:\Users\me' ]
  run_lab "$DETECT" wslmap /windir/ /windir/d
  [ "$output" = "D:\\" ]
  run_lab "$DETECT" wslmap /mnt/ 'C:\Users\me'
  [ "$output" = "/mnt/c/Users/me" ]
  run_lab "$DETECT" wslmap /mnt/ /home/me
  [ "$output" = "unmapped" ]
}

# --- carriage returns ---

@test "crlf: read keeps the carriage return as part of the line" {
  run_lab "$PROBE" read "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "lf=3 crlf=4 stripped=3" ]
}

@test "crlf: command substitution strips only newlines, so a CR survives until tr removes it" {
  run_lab "$PROBE" subst "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "lf=3 crlf=4 fixed=3" ]
}

@test "crlf: a value ending in CR matches neither case nor test until the CR is stripped" {
  run_lab "$PROBE" compare
  [ "$status" -eq 0 ]
  [ "$output" = "case=no test=no after-strip=yes" ]
}

@test "crlf: a script saved with CRLF fails where the LF copy succeeds" {
  printf 'true\n' >"$BATS_TEST_TMPDIR/lf.sh"
  printf 'true\r\n' >"$BATS_TEST_TMPDIR/crlf.sh"
  run_lab "$BATS_TEST_TMPDIR/lf.sh"
  [ "$status" -eq 0 ]
  run_lab "$BATS_TEST_TMPDIR/crlf.sh"
  [ "$status" -eq 127 ]
}

@test "crlf: the CR becomes part of the last word of an assignment" {
  # shellcheck disable=SC2016 # the script text is written verbatim and expanded by the shell under test
  printf 'x=a\r\nprintf "%%s\\n" "${#x}"\n' >"$BATS_TEST_TMPDIR/crlf.sh"
  # shellcheck disable=SC2016 # same: written verbatim for the shell under test
  printf 'x=a\nprintf "%%s\\n" "${#x}"\n' >"$BATS_TEST_TMPDIR/lf.sh"
  run_lab "$BATS_TEST_TMPDIR/crlf.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "2" ]
  run_lab "$BATS_TEST_TMPDIR/lf.sh"
  [ "$output" = "1" ]
}

@test "crlf: CR on the shebang line names an interpreter that does not exist" {
  printf '#!/bin/sh\r\nprintf "%%s\\n" ok\n' >"$BATS_TEST_TMPDIR/crlf-shebang.sh"
  printf '#!/bin/sh\nprintf "%%s\\n" ok\n' >"$BATS_TEST_TMPDIR/lf-shebang.sh"
  chmod +x "$BATS_TEST_TMPDIR/crlf-shebang.sh" "$BATS_TEST_TMPDIR/lf-shebang.sh"
  # shellcheck disable=SC2016 # "$1" belongs to the shell under test
  run_lab_c '"$1"' sh "$BATS_TEST_TMPDIR/lf-shebang.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "ok" ]
  # shellcheck disable=SC2016 # "$1" belongs to the shell under test
  run_lab_c '"$1"' sh "$BATS_TEST_TMPDIR/crlf-shebang.sh"
  case $output in
    *ok*) false ;;
    *) ;;
  esac
  # POSIX does not name this case (execve fails with ENOENT on an existing file), so shells differ.
  # bash 5.2 shell_execve() reports ENOENT as "required file not found" (127); bash 3.2 and 5.3
  # read the #! line first and report "bad interpreter" (126). posh 0.14.1 exits 1.
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        5.2.*) [ "$status" -eq 127 ] ;;
        *) [ "$status" -eq 126 ] ;;
      esac
      ;;
    dash | zsh | zsh-sh | ksh93 | yash | busybox) [ "$status" -eq 127 ] ;;
    mksh) [ "$status" -eq 126 ] ;;
    posh) [ "$status" -eq 1 ] ;;
    *) false ;;
  esac
}
