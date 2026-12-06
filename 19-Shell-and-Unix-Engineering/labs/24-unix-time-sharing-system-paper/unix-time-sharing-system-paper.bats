#!/usr/bin/env bats
# Checks the claims of "The UNIX Time-Sharing System" (Ritchie and Thompson, CACM 1974, BSTJ 1978)
# against the kernel (through probe.c), the shell under test, and tsh.c, the paper's shell in C.
# C code is built with "${CC:-cc}"; a missing compiler fails the test, it never skips it.

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  cd "$BATS_TEST_TMPDIR" || return 1
}

build() {
  "${CC:-cc}" -D_POSIX_C_SOURCE=200809L -Wall -Wextra -Werror -O1 -o "$BATS_TEST_TMPDIR/$1" "$LAB/$1.c"
}

# reads_ahead: succeed for the shells measured to read a seekable stdin script ahead in blocks without
# seeking back after each command: BusyBox ash and packaged dash 0.5.12 (Debian 13, Alpine 3.22).
# The variant is identified independently of the test output; dash has no version variable, so the
# package that owns the binary names it.
reads_ahead() {
  local family version path
  # lab_shell_family runs in a command substitution, so set LAB_SHELL_WORDS here for the lookup below
  lab_shell_words
  family=$(lab_shell_family)
  case ${family} in
    busybox) return 0 ;;
    dash)
      path=$(command -v "${LAB_SHELL_WORDS[0]}") || return 1
      if [ -x /sbin/apk ]; then
        version=$(/sbin/apk info --who-owns "${path}" 2>/dev/null) || return 1
        [[ ${version} == *' is owned by dash-0.5.12-r'* ]]
        return
      fi
      [ "${path}" -ef /usr/bin/dash ] || return 1
      version=$(dpkg-query -W -f='${Version}' dash 2>/dev/null) || return 1
      [[ ${version} == 0.5.12 || ${version} == 0.5.12-* ]]
      ;;
    *) return 1 ;;
  esac
}

# probe MODE [ARG]: run probe.c in MODE through the shell under test.
probe() {
  build probe
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" "$2" "$3"' sh "$BATS_TEST_TMPDIR/probe" "$@"
}

# tsh_run [TSH_OPTION] LINE...: feed each LINE to tsh as one command line, through the shell under test.
tsh_run() {
  build tsh
  local opt=""
  if [ "$1" = "-p" ]; then
    opt=-p
    shift
  fi
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'tsh=$1; opt=$2; shift 2; printf "%s\n" "$@" | "$tsh" $opt' sh "$BATS_TEST_TMPDIR/tsh" "$opt" "$@"
}

# ---- Section III and IV: the file system ----

@test "the numbers of section IV follow from 512-byte blocks and 10 + 128 + 128^2 + 128^3 addresses" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'b=512
echo $((10 * b)) $(((10 + 128) * b)) $(((10 + 128 + 128 * 128) * b)) $(((10 + 128 + 128 * 128 + 128 * 128 * 128) * b)) $((8 * 256 * b))'
  [ "$status" -eq 0 ]
  [ "$output" = "5120 70656 8459264 1082201088 1048576" ]
}

@test "a directory entry is a name plus an i-number, and the i-node counts links until the last one is gone" {
  probe links "$BATS_TEST_TMPDIR/f"
  [ "$status" -eq 0 ]
  [ "$output" = "nlink=2 same-inode=yes after-unlink nlink=1 read=data last-unlink nlink=0 read=data" ]
}

@test "two names for one file show the same i-number in ls -i" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'echo x >a; ln a b; ls -i a b | { read -r ia _; read -r ib _; [ "$ia" = "$ib" ] && echo same-inode; }'
  [ "$status" -eq 0 ]
  [ "$output" = "same-inode" ]
}

@test "every directory has . and .., and the .. of the root is the root" {
  mkdir "$BATS_TEST_TMPDIR/d"
  probe dots "$BATS_TEST_TMPDIR/d"
  [ "$status" -eq 0 ]
  [ "$output" = "entries=yes dot-self=yes dotdot-parent=yes root-dotdot-root=yes" ]
}

@test "links to directories are refused, so the hierarchy stays a tree" {
  mkdir "$BATS_TEST_TMPDIR/d"
  probe dirlink "$BATS_TEST_TMPDIR/d"
  [ "$status" -eq 0 ]
  [ "$output" = "link-to-directory=refused EPERM" ]
}

@test "a directory can be opened like a file but no longer read like one" {
  mkdir "$BATS_TEST_TMPDIR/d"
  probe dirread "$BATS_TEST_TMPDIR/d"
  [ "$status" -eq 0 ]
  [ "$output" = "open=ok read=-1 EISDIR" ]
}

@test "lseek moves from the end with a negative offset and a write past the end leaves a zero gap" {
  probe seek "$BATS_TEST_TMPDIR/s"
  [ "$status" -eq 0 ]
  [ "$output" = "7 789 size=21 zero-gap=yes" ]
}

@test "seeking a pipe is an error, not silently ignored as the paper says of some devices" {
  probe seek-pipe
  [ "$status" -eq 0 ]
  [ "$output" = "-1 ESPIPE" ]
}

@test "read returns the bytes written, then zero at end of file" {
  probe eof
  [ "$status" -eq 0 ]
  [ "$output" = "3 0" ]
}

@test "close then open returns the lowest unused descriptor, the trick behind redirection" {
  probe lowest
  [ "$status" -eq 0 ]
  [ "$output" = "0 1 0" ]
}

# ---- Section V: processes ----

@test "fork gives the child its own memory, and fork returns 0 in the child" {
  probe fork-memory
  [ "$status" -eq 0 ]
  [ "$output" = "x=1 child-status=42" ]
}

@test "parent and child share the open file and its offset after fork" {
  probe fork-share "$BATS_TEST_TMPDIR/shared"
  [ "$status" -eq 0 ]
  contents=$(cat "$BATS_TEST_TMPDIR/shared")
  [ "$contents" = $'child\nparent' ]
}

@test "wait returns the child's id and status, and is an error when there is no child" {
  probe wait-status
  [ "$status" -eq 0 ]
  [ "$output" = "matched=yes status=7 second=-1 ECHILD" ]
}

@test "exec keeps an open file and its offset" {
  probe exec-inherit "$BATS_TEST_TMPDIR/inh"
  [ "$status" -eq 0 ]
  [ "$output" = "fd: open" ]
  contents=$(cat "$BATS_TEST_TMPDIR/inh")
  [ "$contents" = "ABC" ]
}

@test "exec closes a descriptor marked close-on-exec, which the paper does not have" {
  probe exec-cloexec "$BATS_TEST_TMPDIR/clo"
  [ "$status" -eq 0 ]
  [ "$output" = "fd: closed EBADF" ]
  contents=$(cat "$BATS_TEST_TMPDIR/clo")
  [ "$contents" = "AB" ]
}

# ---- Section VI: the shell under test ----

@test "a redirection operand is consumed by the shell and is not an argument of the command" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" a >out b; cat out' sh "$LAB/argc.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "2 <a> <b>" ]
}

@test "output redirection leaves descriptor 2 on the terminal, so diagnostics are not lost" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'ls "$1" >out; if [ -s out ]; then echo out-nonempty; else echo out-empty; fi' sh "$BATS_TEST_TMPDIR/missing"
  [ "${lines[${#lines[@]} - 1]}" = "out-empty" ]
  [[ "$output" == *"missing"* ]]
}

@test "a pipeline gives the same bytes as the temporary-file version in the paper" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'export LC_ALL=C
printf "b\na\n" >in
sort <in >t1; tr a-z A-Z <t1 >t2; cat t2
printf "b\na\n" | sort | tr a-z A-Z'
  [ "$status" -eq 0 ]
  [ "$output" = $'A\nB\nA\nB' ]
}

@test "pipeline stages run simultaneously: a megabyte passes through a pipe that holds far less" {
  run_lab_c 'head -c 1048576 /dev/zero | cat >big; wc -c <big'
  [ "$status" -eq 0 ]
  [ "${output//[[:space:]]/}" = "1048576" ]
}

@test "an ampersand does not wait, \$! names the job, wait returns its status, and the list itself succeeds" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '(echo one; echo two) >x & p=$!
wait "$p"; echo "status=$?"
cat x
{ echo late >y; exit 5; } & q=$!
wait "$q"; echo "bg-status=$?"
false & echo "async=$?"
wait'
  [ "$status" -eq 0 ]
  [ "$output" = $'status=0\none\ntwo\nbg-status=5\nasync=0' ]
}

@test "an asynchronous command reads /dev/null unless it redirects its own input (zsh does not)" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'printf "data\n" >in
exec <in
/bin/cat &
wait
echo ---
/bin/cat <in &
wait'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | dash | ksh93 | yash | busybox | posh | mksh) [ "$output" = $'---\ndata' ] ;;
    zsh | zsh-sh) [ "$output" = $'data\n---\ndata' ] ;;
    *) false ;;
  esac
}

@test "an asynchronous command inherits SIGINT and SIGQUIT ignored where the shell follows POSIX, a foreground one does not" {
  build probe
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '"$1" sigdisp
"$1" sigdisp &
wait' sh "$BATS_TEST_TMPDIR/probe"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "int=default quit=default" ]
  case $(lab_shell_family) in
    bash | dash | ksh93 | yash | busybox | zsh | zsh-sh) [ "${lines[1]}" = "int=ignored quit=ignored" ] ;;
    posh) [ "${lines[1]}" = "int=default quit=default" ] ;;
    mksh)
      case $(lab_shell_version) in
        *2020/10/31*) [ "${lines[1]}" = "int=default quit=default" ] ;;
        *) [ "${lines[1]}" = "int=ignored quit=ignored" ] ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "sh reading a command file runs it in order and ends at end of file, as in the paper's tryout example" {
  printf '#!/bin/sh\necho ran testprog\n' >a.out
  chmod +x a.out
  printf 'echo assembled\nmv a.out testprog\n./testprog\n' >tryout
  run_lab <tryout
  [ "$status" -eq 0 ]
  [ "$output" = $'assembled\nran testprog' ]
}

@test "a command that reads standard input eats the rest of a script fed on standard input" {
  printf '/bin/cat\nhello\necho after\n' >eat
  run_lab <eat
  [ "$status" -eq 0 ]
  if reads_ahead; then
    # the shell already holds the whole file in its buffer, so cat reads end of file and the shell
    # runs the remaining lines itself: hello is not a command, echo after is
    [ "${#lines[@]}" -eq 2 ]
    [[ ${lines[0]} == *"hello: not found" ]]
    [ "${lines[1]}" = after ]
  else
    [ "$output" = $'hello\necho after' ]
  fi
}

@test "a child's chdir does not reach the shell, but a child starts in the shell's directory" {
  mkdir "$BATS_TEST_TMPDIR/sub"
  here=$(pwd -P)
  there=$(cd "$BATS_TEST_TMPDIR/sub" && pwd -P)
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c '(cd "$1"; pwd -P); pwd -P; (cd "$1" && /bin/pwd -P)' sh "$BATS_TEST_TMPDIR/sub"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$there" ]
  [ "${lines[1]}" = "$here" ]
  [ "${lines[2]}" = "$there" ]
}

# ---- tsh: the shell of section 6.5 ----

@test "tsh redirects with close-then-open and runs the command" {
  tsh_run '/bin/echo hi >out' '/bin/cat <out'
  [ "$status" -eq 0 ]
  [ "$output" = "hi" ]
  contents=$(cat "$BATS_TEST_TMPDIR/out")
  [ "$contents" = "hi" ]
}

@test "tsh does not pass the redirection operand to the command" {
  tsh_run "$LAB/argc.sh >out a b" '/bin/cat <out'
  [ "$status" -eq 0 ]
  [ "$output" = "2 <a> <b>" ]
}

@test "tsh appends with >> and truncates with >" {
  tsh_run '/bin/echo a >f' '/bin/echo b >>f' '/bin/cat <f' '/bin/echo c >f' '/bin/cat <f'
  [ "$status" -eq 0 ]
  [ "$output" = $'a\nb\nc' ]
}

@test "tsh connects a pipeline and waits for it" {
  tsh_run '/bin/echo hello | /bin/cat | /bin/cat'
  [ "$status" -eq 0 ]
  [ "$output" = "hello" ]
}

@test "tsh runs pipeline stages at the same time" {
  tsh_run -p 'head -c 1048576 /dev/zero | cat >big'
  [ "$status" -eq 0 ]
  size=$(wc -c <"$BATS_TEST_TMPDIR/big")
  [ "${size//[[:space:]]/}" = "1048576" ]
}

@test "tsh with an ampersand prints the process id and does not wait, and a semicolon runs in order" {
  tsh_run "$LAB/slow.sh &" '/bin/echo fg1; /bin/echo fg2'
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" =~ ^[0-9]+$ ]]
  [ "${lines[1]}" = "fg1" ]
  [ "${lines[2]}" = "fg2" ]
  [ "${lines[3]}" = "bg" ]
}

@test "tsh reports a missing command and carries on with the next line" {
  tsh_run 'no-such-command-xyz' '/bin/echo after'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "tsh: no-such-command-xyz: not found" ]
  [ "${lines[1]}" = "after" ]
}

@test "tsh falls back to /bin/ when the name is not in the current directory, with no PATH at all" {
  printf 'x\n' >f
  build tsh
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'printf "%s\n" "cat <f" | PATH=/nonexistent "$1"' sh "$BATS_TEST_TMPDIR/tsh"
  [ "$status" -eq 0 ]
  [ "$output" = "x" ]
}

@test "tsh looks in the current directory first, so a file named cat there wins over /bin/cat" {
  printf 'x\n' >f
  trojan="cat"
  printf '#!/bin/sh\necho TROJAN\n' >"$trojan"
  chmod +x "$trojan"
  tsh_run 'cat <f'
  [ "$status" -eq 0 ]
  [ "$output" = "TROJAN" ]
}

@test "tsh -p searches PATH instead, which does not contain the current directory" {
  printf 'x\n' >f
  trojan="cat"
  printf '#!/bin/sh\necho TROJAN\n' >"$trojan"
  chmod +x "$trojan"
  tsh_run -p 'cat <f'
  [ "$status" -eq 0 ]
  [ "$output" = "x" ]
}

@test "tsh needs cd built in, because a child's chdir would not reach the shell" {
  tsh_run 'cd /' '/bin/pwd'
  [ "$status" -eq 0 ]
  [ "$output" = "/" ]
}

@test "tsh reads standard input a byte at a time, so a command that reads it gets the next lines" {
  tsh_run '/bin/cat' 'hello' '/bin/echo after'
  [ "$status" -eq 0 ]
  [ "$output" = $'hello\n/bin/echo after' ]
}
