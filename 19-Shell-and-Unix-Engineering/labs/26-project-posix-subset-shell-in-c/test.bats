#!/usr/bin/env bats
# Tests for msh, the POSIX-subset shell in msh.c, and the test suite that defines "done" for it.
#
# Two kinds of tests:
#  - a golden corpus (corpus/NN-name.case plus .expected) that msh must reproduce byte for byte, and that the
#    shell under test (LAB_SHELL) must reproduce too, which proves the goldens are what real shells print;
#  - process-level tests of the things a C shell must get right: exit statuses, descriptors, signals,
#    here-documents and command substitutions larger than a pipe, and reading a script from stdin.
# Every msh run goes through labtool, which bounds it with a timeout and kills its process group.

# shellcheck disable=SC2016 # every single-quoted string is code for msh or for the shell under test
bats_require_minimum_version 1.5.0

setup_file() {
  "$BATS_TEST_DIRNAME/msh-build.sh" "$BATS_FILE_TMPDIR" >/dev/null
  export MSH="$BATS_FILE_TMPDIR/msh"
  export TOOL="$BATS_FILE_TMPDIR/labtool"
}

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  export TMPDIR="$BATS_TEST_TMPDIR"
  cd "$BATS_TEST_TMPDIR" || return 1
}

# run_msh ARG...: run msh with ARGs, bounded to 20 seconds.
run_msh() {
  run "$TOOL" timeout 20 "$MSH" "$@"
}

# run_msh_c CODE [NAME [ARG...]]: run CODE with msh -c.
run_msh_c() {
  run "$TOOL" timeout 20 "$MSH" -c "$@"
}

# run_feed TEXT ARG...: run msh with ARGs while TEXT is its standard input (written by the shell under test).
run_feed() {
  local text=$1
  shift
  run_lab_c 'text=$1; shift; printf "%s" "$text" | "$@"' lab "$text" "$TOOL" timeout 20 "$MSH" "$@"
}

@test "the build script compiles msh and labtool under the shell under test" {
  run_lab "$LAB/msh-build.sh" "$BATS_TEST_TMPDIR/build"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$BATS_TEST_TMPDIR/build/msh" ]
  [ -x "$BATS_TEST_TMPDIR/build/msh" ]
  [ -x "$BATS_TEST_TMPDIR/build/labtool" ]
}

@test "msh runs a command and prints its output" {
  run_msh_c 'echo hello world'
  [ "$status" -eq 0 ]
  [ "$output" = "hello world" ]
}

@test "golden corpus: msh reproduces every expected output and exit status" {
  local f b d want got
  for f in "$LAB"/corpus/*.case; do
    b=${f##*/}
    b=${b%.case}
    d="$BATS_TEST_TMPDIR/msh-$b"
    mkdir "$d"
    cd "$d" || return 1
    run --separate-stderr "$TOOL" timeout 20 "$MSH" "$f"
    got="$output"$'\n'"exit=$status"
    want=$(cat "$LAB/corpus/$b.expected")
    if [ "$got" != "$want" ]; then
      printf 'corpus case %s differs\n--- want\n%s\n--- got\n%s\n' "$b" "$want" "$got" >&2
      return 1
    fi
  done
}

@test "golden corpus: the shell under test prints the same, so the goldens are what real shells print" {
  local f b d want got golden family
  family=$(lab_shell_family)
  for f in "$LAB"/corpus/*.case; do
    b=${f##*/}
    b=${b%.case}
    d="$BATS_TEST_TMPDIR/ref-$b"
    mkdir "$d"
    cd "$d" || return 1
    golden="$LAB/corpus/$b.expected"
    case $family in
      zsh) if [ -f "$LAB/corpus/$b.zsh.expected" ]; then golden="$LAB/corpus/$b.zsh.expected"; fi ;; # native zsh: no word splitting, nomatch is an error
      zsh-sh | bash | yash | busybox | posh | mksh | ksh93 | dash) ;;
      *) false ;;
    esac
    run_lab_c 'exec 2>/dev/null; . "$1"' lab "$f"
    got="$output"$'\n'"exit=$status"
    want=$(cat "$golden")
    if [ "$got" != "$want" ]; then
      printf 'corpus case %s differs under %s\n--- want\n%s\n--- got\n%s\n' "$b" "$family" "$want" "$got" >&2
      return 1
    fi
  done
}

@test "native zsh keeps an unquoted expansion in one field, every other shell splits it" {
  run_lab_c 'x="a b"; set -- $x; echo "$#"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = 1 ] ;;
    zsh-sh | bash | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = 2 ] ;;
    *) false ;;
  esac
  run_msh_c 'x="a b"; set -- $x; echo "$#"'
  [ "$output" = 2 ]
}

@test "exit status 127 for a missing command, 126 for a file that cannot run, 128+n for a signal" {
  run_msh_c 'nosuchcmd_xyz 2>/dev/null; echo "missing=$?"; : > plain; ./plain 2>/dev/null; echo "plain=$?"; mkdir dir; ./dir 2>/dev/null; echo "dir=$?"; ./nosuch 2>/dev/null; echo "path=$?"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "missing=127" ]
  [ "${lines[1]}" = "plain=126" ]
  [ "${lines[2]}" = "dir=126" ]
  [ "${lines[3]}" = "path=127" ]
  run_msh_c 'sleep 5 & kill -TERM $!; wait $!; echo "term=$?"; sleep 5 & kill -KILL $!; wait $!; echo "kill=$?"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "term=143" ]
  [ "${lines[1]}" = "kill=137" ]
}

@test "a script without a shebang runs through the ENOEXEC fallback, a file with a NUL before the first newline gives 126" {
  printf 'echo from-script $1\n' >noshebang
  chmod +x noshebang
  run_msh_c './noshebang arg'
  [ "$status" -eq 0 ]
  [ "$output" = "from-script arg" ]
  printf '\000\001binary\n' >blob
  chmod +x blob
  run_msh_c './blob 2>/dev/null; echo "blob=$?"'
  [ "$output" = "blob=126" ]
  printf 'text-without-nul\n' >text
  chmod +x text
  run_msh_c './text 2>/dev/null; echo "text=$?"'
  [ "$output" = "text=127" ]
}

@test "an asynchronous list gets stdin from /dev/null and ignores SIGINT and SIGQUIT, a foreground command does not" {
  run_feed 'x' -c 'cat'
  [ "$status" -eq 0 ]
  [ "$output" = x ]
  run_feed 'x' -c 'cat & wait; echo done'
  [ "$status" -eq 0 ]
  [ "$output" = "done" ]
  run_msh_c '"$1" sigdisp & wait; "$1" sigdisp' lab "$TOOL"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "INT=ign QUIT=ign" ]
  [ "${lines[1]}" = "INT=dfl QUIT=dfl" ]
}

@test "an explicit redirection overrides the /dev/null stdin of an asynchronous list" {
  printf 'from-file\n' >in
  run_feed 'x' -c 'cat <in & wait; echo done'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = from-file ]
  [ "${lines[1]}" = "done" ]
}

@test "no descriptor above 2 leaks into pipeline stages, command substitutions or redirected compound commands" {
  run_msh_c '"$1" fds | cat; echo x | "$1" fds; v=$("$1" fds); echo "$v"; { "$1" fds; } >out; cat out; exec 3>f; "$1" fds' lab "$TOOL"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = none ]
  [ "${lines[1]}" = none ]
  [ "${lines[2]}" = none ]
  [ "${lines[3]}" = none ]
  [ "${lines[4]}" = "fd 3" ]
}

@test "pipelines terminate: every write end is closed, and SIGPIPE ends the writer" {
  run_msh_c 'echo hi | cat'
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
  run_msh_c 'yes | head -n 1; echo "plain=$?"; set -o pipefail; yes | head -n 1; echo "pipefail=$?"'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = y ]
  [ "${lines[1]}" = "plain=0" ]
  [ "${lines[2]}" = y ]
  [ "${lines[3]}" = "pipefail=141" ]
}

@test "pipefail reports the last non-zero status, and ! negates after pipefail is applied" {
  run_msh_c 'set -o pipefail; false | true; echo $?; (exit 3) | (exit 4) | true; echo $?; ! false | true; echo $?; true | true; echo $?'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 1 ]
  [ "${lines[1]}" = 4 ]
  [ "${lines[2]}" = 0 ]
  [ "${lines[3]}" = 0 ]
  run_msh -o pipefail -c 'false | true; echo $?'
  [ "$output" = 1 ]
}

@test "a forty-stage pipeline delivers its data" {
  local code="echo hi"
  for _ in $(seq 40); do code="$code | cat"; done
  run_msh_c "$code"
  [ "$status" -eq 0 ]
  [ "$output" = hi ]
}

@test "a here-document of 220000 bytes works, so the body does not travel through a bounded pipe" {
  awk 'BEGIN { print "wc -c <<EOF | tr -d \" \""; for (i = 0; i < 20000; i++) print "0123456789"; print "EOF" }' >big.case
  run "$TOOL" timeout 20 "$MSH" big.case
  [ "$status" -eq 0 ]
  [ "$output" = 220000 ]
}

@test "a command substitution of 200000 bytes works, so the parent drains the pipe before it waits" {
  run_msh_c 'x=$(head -c 200000 /dev/zero | tr "\000" a); echo ${#x}'
  [ "$status" -eq 0 ]
  [ "$output" = 200000 ]
}

@test "two here-documents on one line are read in order after the newline" {
  run_msh_c 'cat <<A; cat <<B
first
A
second
B
'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = first ]
  [ "${lines[1]}" = second ]
}

@test "a script on standard input is read without read-ahead, so a child sees the rest of it" {
  run_feed $'cat\nfoo\nbar\n'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = foo ]
  [ "${lines[1]}" = bar ]
  run_feed $'read x\nhello\necho got:$x\n'
  [ "$status" -eq 0 ]
  [ "$output" = "got:hello" ]
}

@test "an earlier command runs before a later syntax error, then the shell exits with status 2" {
  run_msh_c 'echo before
)
echo after'
  [ "$status" -eq 2 ]
  [ "${lines[0]}" = before ]
  case $output in
    *after*) false ;;
    *) ;;
  esac
  run_msh_c 'echo a; { echo b'
  [ "$status" -eq 2 ]
}

@test "non-interactive error consequences: readonly assignment and special built-in redirection exit, others do not" {
  run_msh_c 'readonly x=1; x=2; echo after'
  [ "$status" -eq 2 ]
  case $output in
    *after*) false ;;
    *) ;;
  esac
  run_msh_c ': >/nonexistent-dir/x; echo after'
  [ "$status" -eq 1 ]
  case $output in
    *after*) false ;;
    *) ;;
  esac
  run_msh_c '{ echo hi >/nonexistent-dir/x; } 2>/dev/null; echo "after=$?"'
  [ "$status" -eq 0 ]
  [ "$output" = "after=1" ]
}

@test "set -u makes an unset expansion fatal, set -f turns off pathname expansion" {
  run_msh_c 'set -u; echo "${a-ok}"; echo $undefined_var; echo after'
  [ "$status" -eq 2 ]
  [ "${lines[0]}" = ok ]
  case $output in
    *after*) false ;;
    *) ;;
  esac
  : >fa
  run_msh_c 'echo f*; set -f; echo f*'
  [ "${lines[0]}" = fa ]
  [ "${lines[1]}" = "f*" ]
}

@test "set -e applies to each subshell separately and to the failure of a whole pipeline, not to its stages" {
  run_msh_c 'set -e; (false; echo one) | cat; echo two; echo $(false; echo one) three'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = two ]
  [ "${lines[1]}" = three ]
}

@test "msh ignores IFS from the environment, as POSIX requires, and posh does not" {
  run_msh_c 'x=a:b; set -- $x; echo $#'
  [ "$output" = 1 ]
  run env IFS=: "$TOOL" timeout 20 "$MSH" -c 'x=a:b; set -- $x; echo $#'
  [ "$status" -eq 0 ]
  [ "$output" = 1 ]
  lab_shell_words
  run env IFS=: "${LAB_SHELL_WORDS[@]}" -c 'x=a:b; set -- $x; echo $#'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh) [ "$output" = 2 ] ;;
    zsh | zsh-sh | bash | yash | busybox | mksh | ksh93 | dash) [ "$output" = 1 ] ;;
    *) false ;;
  esac
}

@test "export and readonly are declaration utilities in msh, and not in posh" {
  run_msh_c 'v="a b"; export x=$v; readonly y=$v; echo "[$x][$y]"'
  [ "$output" = "[a b][a b]" ]
  run_lab_c 'v="a b"; export x=$v; echo "[$x]"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    posh) [ "$output" = "[a]" ] ;;
    zsh | zsh-sh | bash | yash | busybox | mksh | ksh93 | dash) [ "$output" = "[a b]" ] ;;
    *) false ;;
  esac
}

@test "\$\$ names the original shell in a subshell and a command substitution, \$! names the last async child" {
  run_msh_c 'echo $$; (echo $$); echo $(echo $$); sleep 1 & echo $!; echo $$; wait'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "${lines[1]}" ]
  [ "${lines[0]}" = "${lines[2]}" ]
  [ "${lines[4]}" = "${lines[0]}" ]
  [ "${lines[3]}" != "${lines[0]}" ]
  [ "${lines[3]}" -gt 1 ]
}

@test "msh keeps the status of a job after a bare wait, and the families that forget it are the ones the matrix named" {
  run_msh_c '/bin/sleep 1 & p=$!; wait; wait $p; echo "again=$?"'
  [ "$status" -eq 0 ]
  [ "$output" = "again=0" ]
  run_lab_c 'exec 2>/dev/null; /bin/sleep 1 & p=$!; wait; wait $p; echo "again=$?"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | yash | mksh | posh) [ "$output" = "again=127" ] ;;
    zsh | zsh-sh | dash | busybox | ksh93) [ "$output" = "again=0" ] ;;
    *) false ;;
  esac
}

@test "wait returns 127 for a pid that is not a child, and exec replaces the shell" {
  run_msh_c 'wait 99999999; echo "unknown=$?"'
  [ "$output" = "unknown=127" ]
  run_msh_c 'exec echo replaced; echo not-reached'
  [ "$status" -eq 0 ]
  [ "$output" = replaced ]
}

@test "redirections are applied left to right" {
  run_msh_c '{ echo out; echo err >&2; } 2>&1 >/dev/null | cat; echo ---; { echo out; echo err >&2; } >/dev/null 2>&1 | cat'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = err ]
  [ "${lines[1]}" = --- ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "arithmetic uses C constants: octal, hexadecimal, and truncating division" {
  run_msh_c 'echo $((010)) $((0x10)) $((-7/2)) $((7%-3)) $((1<<4))'
  [ "$status" -eq 0 ]
  [ "$output" = "8 16 -3 1 16" ]
}

@test "msh forks for the last command of -c, while some shells exec it in place" {
  run_lab_c 'echo $$; "$1" pid' lab "$TOOL"
  [ "$status" -eq 0 ]
  local same=no
  [ "${lines[0]}" = "${lines[1]}" ] && same=yes
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        3.* | 4.[0-4]*) [ "$same" = no ] ;;
        5.[1-9]*) [ "$same" = yes ] ;;
        4.[5-9]* | 5.0*) ;; # not covered by the matrix notes
        *) false ;;
      esac
      ;;
    zsh | zsh-sh | ksh93 | yash | busybox) [ "$same" = yes ] ;;
    dash)
      case $(lab_dash_lineage) in
        debian-patch) [ "$same" = no ] ;;
        upstream-old | upstream-new) [ "$same" = yes ] ;;
        *) false ;;
      esac
      ;;
    mksh | posh) [ "$same" = no ] ;;
    *) false ;;
  esac
  run_msh_c 'echo $$; "$1" pid' lab "$TOOL"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" != "${lines[1]}" ]
}
