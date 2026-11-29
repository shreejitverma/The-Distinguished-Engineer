#!/usr/bin/env bats
# Tests for the Fish note.
# fish is always started from the shell under test (LAB_SHELL), so the matrix also proves what a
# POSIX shell sees when it runs a fish script, and the shell-versus-fish tests compare the two.
# Every test needs a fish on PATH (or LAB_FISH); a missing fish fails the first test and the rest.
# shellcheck disable=SC2016 # the code strings belong to fish or to the shell under test

setup() {
  load ../lib/lab
  FISHRUN="$BATS_TEST_DIRNAME/fishrun.sh"
  FISHCFG="$BATS_TEST_DIRNAME/fishcfg.sh"
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
  export XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"
}

# fish_stdout CODE [ARG...]: run fish code (config files disabled) through the shell under test,
# with stderr discarded so only stdout and the exit status remain.
fish_stdout() {
  local code=$1
  shift
  run_lab_c '"$@" 2>/dev/null' sh "$FISHRUN" -c "$code" "$@"
}

# fish_at_least MAJOR MINOR: succeed when the fish under test is at least that version.
fish_at_least() {
  local v major minor
  v=$("${LAB_FISH:-fish}" --version)
  v=${v##* }
  major=${v%%.*}
  minor=${v#*.}
  minor=${minor%%[!0-9]*}
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; }
}

# syntax_is MODE EXPECTED: run syntax.sh MODE and compare its single output line.
syntax_is() {
  run_lab "$BATS_TEST_DIRNAME/syntax.sh" "$1"
  [ "$status" -eq 0 ]
  [ "$output" = "$2" ]
}

@test "fish is installed and is a 3.x or 4.x release" {
  run_lab_c '"${LAB_FISH:-fish}" --version'
  [ "$status" -eq 0 ]
  [[ $output =~ ^fish,\ version\ [34]\. ]]
}

# ---------------------------------------------------------------- fish versus the POSIX shell under test

@test "an unquoted variable is one argument in fish and two in POSIX shells, except native zsh" {
  run_lab "$BATS_TEST_DIRNAME/split.sh"
  [ "$status" -eq 0 ]
  family=$(lab_shell_family)
  case $family in
    zsh) [ "$output" = "sh=1 fish=1" ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = "sh=2 fish=1" ] ;;
    *) false ;;
  esac
}

@test "fish rejects arithmetic expansion at parse time with status 127 and runs nothing" {
  syntax_is arith 'sh=[3] fish=[127:]'
}

@test "fish treats a backtick as an ordinary character instead of starting a command substitution" {
  syntax_is backtick 'sh=[hi] fish=[0:`echo hi`]'
}

@test "fish has no do and done: a POSIX for loop is a parse error" {
  syntax_is for 'sh=[1/2] fish=[127:]'
}

@test "fish rejects a braced variable name" {
  syntax_is brace 'sh=[7] fish=[127:]'
}

@test "fish has no dollar-question-mark: the parse error replaces the whole script" {
  syntax_is status 'sh=[1] fish=[127:]'
}

@test "fish has no dollar-dollar: the process id is fish_pid" {
  syntax_is pid 'sh=[ok] fish=[127:]'
}

@test "fish rejects the name() { ...; } function syntax" {
  syntax_is func 'sh=[hi] fish=[127:]'
}

@test "an unquoted backslash-n is a plain n in POSIX shells and a newline in fish" {
  syntax_is escape 'sh=[anb] fish=[0:a/b]'
}

@test "set -e is errexit in POSIX shells and an erase with a missing name in fish" {
  syntax_is errexit 'sh=[] fish=[0:survived]'
}

@test "a variable assignment in front of a command is applied before expansion in fish and after it in POSIX shells" {
  syntax_is override 'sh=[banana] fish=[0:gagaga]'
}

@test "syntax.sh rejects a mode it does not know" {
  run_lab "$BATS_TEST_DIRNAME/syntax.sh" nosuchmode
  [ "$status" -eq 2 ]
  [[ $output == *"unknown mode"* ]]
}

# ---------------------------------------------------------------- exit statuses

@test "an unknown command gives status 127" {
  fish_stdout 'nosuchcmd_lab; echo st=$status'
  [ "$status" -eq 0 ]
  [ "$output" = "st=127" ]
}

@test "a wildcard with no match gives status 124 and the command does not run" {
  mkdir "$BATS_TEST_TMPDIR/empty"
  fish_stdout 'cd $argv[1]; echo ran; echo *.zz; echo st=$status' "$BATS_TEST_TMPDIR/empty"
  [ "$status" -eq 0 ]
  [ "$output" = "ran
st=124" ]
}

@test "set, count and for expand an unmatched wildcard to nothing instead of failing" {
  mkdir "$BATS_TEST_TMPDIR/empty"
  fish_stdout 'cd $argv[1]; set f *.zz; echo (count $f); echo (count *.zz); for x in *.zz; echo loop; end; echo done' "$BATS_TEST_TMPDIR/empty"
  [ "$status" -eq 0 ]
  [ "$output" = "0
0
done" ]
}

@test "an invalid argument to a builtin gives status 2" {
  fish_stdout 'string nosuchsub_lab; echo st=$status'
  [ "$output" = "st=2" ]
}

@test "a list index of zero is an expansion error with status 121" {
  fish_stdout 'set -l x 1 2; echo $x[0]; echo st=$status'
  [ "$output" = "st=121" ]
}

@test "an index past the end of a list expands to no argument, so a word that contains it vanishes unless quoted" {
  fish_stdout 'set -l x 1 2; count $x[5]; echo "[$x[5]]"; echo [$x[5]]; echo end'
  [ "$status" -eq 0 ]
  [ "$output" = "0
[]

end" ]
}

@test "exit saturates at 255 where a POSIX status would wrap modulo 256" {
  fish_stdout 'exit 300'
  [ "$status" -eq 255 ]
}

@test "a parse error makes fish exit with status 127 before running any statement" {
  run_lab_c '"$@" 2>/dev/null; echo "rc=$?"' sh "$FISHRUN" -c 'echo before; if true'
  [ "$output" = "rc=127" ]
}

@test "fish -n checks syntax without running the script" {
  printf '%s\n' 'echo RAN' 'if true' >"$BATS_TEST_TMPDIR/bad.fish"
  printf '%s\n' 'echo RAN' >"$BATS_TEST_TMPDIR/good.fish"
  run_lab_c '"$@" 2>/dev/null; echo "rc=$?"' sh "$FISHRUN" -n "$BATS_TEST_TMPDIR/bad.fish"
  [ "$output" = "rc=127" ]
  run_lab_c '"$@" 2>/dev/null; echo "rc=$?"' sh "$FISHRUN" -n "$BATS_TEST_TMPDIR/good.fish"
  [ "$output" = "rc=0" ]
}

@test "the arguments after the -c string become argv" {
  fish_stdout 'echo $argv[2]' one two
  [ "$output" = "two" ]
}

@test "status is-interactive and is-login are false for a -c command" {
  fish_stdout 'status is-interactive; echo $status; status is-login; echo $status'
  [ "$output" = "1
1" ]
}

# ---------------------------------------------------------------- launching files: ENOEXEC and the /bin/sh fallback

@test "a script with no shebang line is re-run by /bin/sh after ENOEXEC (POSIX.1-2024 XCU 2.9.1.4)" {
  printf '%s\n' 'x=$(( 1 + 2 ))' 'echo "sh says $x"' >"$BATS_TEST_TMPDIR/noshebang"
  chmod +x "$BATS_TEST_TMPDIR/noshebang"
  fish_stdout '$argv[1]; echo st=$status' "$BATS_TEST_TMPDIR/noshebang"
  [ "$output" = "sh says 3
st=0" ]
}

# Both files give 126 on a host whose /bin/sh is bash, so the tests tell fish's own refusal apart
# from /bin/sh's by fish's "Failed to execute process" message on stderr.
@test "a file with a NUL and no lowercase letter, dollar or backtick is refused by fish itself, not handed to /bin/sh" {
  printf '\177ELF\0\001 FOO\n' >"$BATS_TEST_TMPDIR/binlike"
  chmod +x "$BATS_TEST_TMPDIR/binlike"
  run_lab_c '"$@" 2>&1' sh "$FISHRUN" -c '$argv[1]; echo st=$status' "$BATS_TEST_TMPDIR/binlike"
  [[ $output == *"Failed to execute process"* ]]
  [[ $output == *"st=126" ]]
}

@test "a NUL before the first lowercase letter does not stop the hand-off: the text check scans past it" {
  printf '\177ELF\0abc\n' >"$BATS_TEST_TMPDIR/nulfirst"
  chmod +x "$BATS_TEST_TMPDIR/nulfirst"
  run_lab_c '"$@" 2>&1' sh "$FISHRUN" -c '$argv[1]; echo st=$status' "$BATS_TEST_TMPDIR/nulfirst"
  [[ $output != *"Failed to execute process"* ]]
}

@test "a file ending in .fish without a shebang is never handed to /bin/sh" {
  printf '%s\n' 'echo "sh says hi"' >"$BATS_TEST_TMPDIR/lab.fish"
  chmod +x "$BATS_TEST_TMPDIR/lab.fish"
  fish_stdout '$argv[1]; echo st=$status' "$BATS_TEST_TMPDIR/lab.fish"
  [ "$output" = "st=126" ]
}

@test "a file without the execute bit gives status 126" {
  printf '%s\n' 'echo plain' >"$BATS_TEST_TMPDIR/noexec"
  chmod 644 "$BATS_TEST_TMPDIR/noexec"
  fish_stdout '$argv[1]; echo st=$status' "$BATS_TEST_TMPDIR/noexec"
  [ "$output" = "st=126" ]
}

# ---------------------------------------------------------------- the process model

@test "a fish function piped into a fish function runs to completion before the consumer sees any data" {
  run_lab "$FISHRUN" "$BATS_TEST_DIRNAME/pipeline.fish" internal "$BATS_TEST_TMPDIR/flag"
  [ "$status" -eq 0 ]
  [ "$output" = "producer-finished" ]
}

@test "an external producer piped into a fish function runs concurrently with the consumer" {
  run_lab "$FISHRUN" "$BATS_TEST_DIRNAME/pipeline.fish" external "$BATS_TEST_TMPDIR/flag"
  [ "$status" -eq 0 ]
  [ "$output" = "producer-running" ]
}

@test "pipeline.fish rejects a mode it does not know" {
  run_lab "$FISHRUN" "$BATS_TEST_DIRNAME/pipeline.fish" nosuchmode "$BATS_TEST_TMPDIR/flag"
  [ "$status" -eq 2 ]
  [[ $output == *"unknown mode"* ]]
}

@test "a POSIX shell function is killed by SIGPIPE when the reader of its pipe has exited" {
  run_lab "$BATS_TEST_DIRNAME/sigpipe.sh" "$BATS_TEST_TMPDIR/flag"
  [ "$status" -eq 0 ]
  [ "$output" = "killed" ]
}

@test "a fish function keeps running after the reader of its pipe has exited, because fish ignores SIGPIPE" {
  run_lab "$FISHRUN" "$BATS_TEST_DIRNAME/sigpipe.fish" "$BATS_TEST_TMPDIR/flag"
  [ "$status" -eq 0 ]
  [ "$output" = "survived" ]
}

@test "exit inside a pipeline stage ends the whole fish shell" {
  fish_stdout 'true | exit 3; echo after'
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "exit inside a command substitution ends the whole fish shell" {
  fish_stdout 'set -l x (echo a; exit 4); echo after'
  [ "$status" -eq 4 ]
  [ -z "$output" ]
}

@test "read at the end of a pipeline sets a variable in the current shell" {
  fish_stdout 'echo x | read -l v; echo "[$v]"'
  [ "$output" = "[x]" ]
}

@test "pipestatus lists every stage and ignores not, and a failing early stage does not fail the pipeline (no pipefail)" {
  fish_stdout 'true | false | true; echo $pipestatus; not true | true; echo "$status $pipestatus"; false | true; echo $status'
  [ "$output" = "0 1 0
1 0 0
0" ]
}

@test "a command substitution in the same word runs first and its status replaces dollar-status" {
  fish_stdout 'set -l n; set -q n; echo "q=$status"; set -q n; echo "q=$status c="(count $n)'
  [ "$output" = "q=0
q=1 c=0" ]
}

@test "command lookup finds a function, then a builtin, then an external command" {
  fish_stdout 'function lab_f; end; type -t lab_f; type -t echo; type -t uname'
  [ "$output" = "function
builtin
file" ]
}

@test "braces as a compound command exist from fish 4.1 and are a parse error before it" {
  fish_stdout '{ echo one; echo two }'
  if fish_at_least 4 1; then
    [ "$status" -eq 0 ]
    [ "$output" = "one
two" ]
  else
    [[ $output != *one* ]]
  fi
}

# ---------------------------------------------------------------- variables, lists, expansion

@test "set -l in an if block is gone after end, an unscoped set at top level is global, and a function-local is not visible outside" {
  fish_stdout 'if true; set -l inner 1; set outer 2; end; echo "[$inner][$outer]"; function f; set -l loc 1; set -g glob 2; end; f; echo "[$loc][$glob]"'
  [ "$output" = "[][2]
[][2]" ]
}

@test "set -q is true for any variable that exists, even an empty list, and false for one never set" {
  fish_stdout 'set -l e ""; set -q e; echo $status; echo (count $e); set -l n; set -q n; echo $status; echo (count $n); set -q lab_never_set; echo $status'
  [ "$output" = "0
1
0
0
1" ]
}

@test "test -n with an unset variable is true unless the variable is quoted or test-require-arg is on" {
  fish_stdout 'set -l v; test -n $v; echo $status; test -n "$v"; echo $status'
  [ "$output" = "0
1" ]
  if fish_at_least 4 0; then
    run_lab_c '"$@" 2>/dev/null' sh "$FISHRUN" --features test-require-arg -c 'set -l v; test -n $v; echo $status; test -n "$v"; echo $status'
    [ "$output" = "1
1" ]
  fi
}

@test "a command substitution splits on newlines only and a double-quoted one stays one argument" {
  fish_stdout 'set -l v (printf "a b\nc"); count $v; set -l w "$(printf "a\nb\n\n\n")"; string length -- $w'
  [ "$output" = "2
3" ]
}

@test "wildcard results sort naturally and case-insensitively and skip dotfiles" {
  mkdir "$BATS_TEST_TMPDIR/g"
  : >"$BATS_TEST_TMPDIR/g/a10"
  : >"$BATS_TEST_TMPDIR/g/a2"
  : >"$BATS_TEST_TMPDIR/g/a1"
  : >"$BATS_TEST_TMPDIR/g/B1"
  : >"$BATS_TEST_TMPDIR/g/b2"
  : >"$BATS_TEST_TMPDIR/g/.hid"
  fish_stdout 'cd $argv[1]; echo *; echo .*' "$BATS_TEST_TMPDIR/g"
  [ "$output" = "a1 a2 a10 B1 b2
.hid" ]
}

@test "an exported list is joined with spaces, except a path variable, which is joined with colons" {
  fish_stdout 'set -gx LAB_LIST a b; set -gx LAB_PATH x y; /usr/bin/env | grep -E "^(LAB_LIST|LAB_PATH)=" | sort'
  [ "$output" = "LAB_LIST=a b
LAB_PATH=x:y" ]
}

@test "the expansion limit is 524288 results: 724 times 724 passes and 725 times 725 fails with status 121" {
  fish_stdout 'set -l a (seq 724); echo $a$a >/dev/null; echo st=$status'
  [ "$output" = "st=0" ]
  fish_stdout 'set -l a (seq 725); echo $a$a >/dev/null; echo st=$status'
  [ "$output" = "st=121" ]
}

@test "a command substitution larger than fish_read_limit is discarded with status 122 and its command does not run" {
  run_lab_c 'fish_read_limit=10 "$@" 2>/dev/null' sh "$FISHRUN" -c 'set -l x (string repeat -n 100 a); echo st=$status; echo (string repeat -n 100 a); echo after'
  [ "$status" -eq 0 ]
  [ "$output" = "st=122
after" ]
}

@test "a command substitution within fish_read_limit is kept" {
  run_lab_c 'fish_read_limit=10 "$@" 2>/dev/null' sh "$FISHRUN" -c 'echo (string repeat -n 5 a)'
  [ "$output" = "aaaaa" ]
}

@test "math refuses results of magnitude 2^53 and above" {
  fish_stdout 'math 9007199254740991; math 9007199254740992; echo st=$status'
  [ "$output" = "9007199254740991
st=1" ]
}

@test "math is floating point with a default scale of six" {
  fish_stdout 'math 5 / 2; math 10 / 3; math --scale=0 10 / 3'
  [ "$output" = "2.5
3.333333
3" ]
}

@test "eval of an interpolated string runs injected commands and string escape stops it" {
  fish_stdout 'set f "a; echo INJECTED"; eval "echo $f"; echo ---; eval echo (string escape -- $f)'
  [ "$output" = "a
INJECTED
---
a; echo INJECTED" ]
}

@test "a Unicode non-character in command substitution output is not turned into a variable expansion (CVE-2023-49284)" {
  fish_stdout 'echo (printf "\357\267\222HOME")'
  expected=$(printf '\357\267\222HOME')
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
}

@test "the feature flags that stage breaking changes are listed by status features" {
  fish_stdout 'status features'
  [ "$status" -eq 0 ]
  [[ $output == *"qmark-noglob"* ]]
  [[ $output == *"stderr-nocaret"* ]]
}

# ---------------------------------------------------------------- configuration and universal variables

@test "conf.d snippets run in natural order before config.fish, and --no-config skips all of them" {
  mkdir -p "$XDG_CONFIG_HOME/fish/conf.d"
  printf '%s\n' 'echo LAB:conf-10' >"$XDG_CONFIG_HOME/fish/conf.d/10-a.fish"
  printf '%s\n' 'echo LAB:conf-2' >"$XDG_CONFIG_HOME/fish/conf.d/2-b.fish"
  printf '%s\n' 'echo LAB:conf-3' >"$XDG_CONFIG_HOME/fish/conf.d/3-c.fish"
  printf '%s\n' 'echo LAB:config' >"$XDG_CONFIG_HOME/fish/config.fish"
  run_lab_c '"$@" 2>/dev/null | grep "^LAB:"' sh "$FISHCFG" -c 'echo LAB:body'
  [ "$output" = "LAB:conf-2
LAB:conf-3
LAB:conf-10
LAB:config
LAB:body" ]
  fish_stdout 'echo LAB:body'
  [ "$output" = "LAB:body" ]
}

@test "set -U writes SETUVAR lines to fish_variables and another fish process reads them" {
  run_lab_c '"$@" 2>/dev/null' sh "$FISHCFG" -c 'set -U lab_uv one "two words"; set -Ux lab_ux x'
  [ "$status" -eq 0 ]
  run_lab_c 'grep "^SETUVAR.*lab_" "$1"' sh "$XDG_CONFIG_HOME/fish/fish_variables"
  [ "$status" -eq 0 ]
  [ "$output" = 'SETUVAR lab_uv:one\x1etwo\x20words
SETUVAR --export lab_ux:x' ]
  run_lab_c '"$@" 2>/dev/null | grep "^LAB:"' sh "$FISHCFG" -c 'echo "LAB:$lab_uv[2]"; /usr/bin/env | grep "^lab_ux=" | sed "s/^/LAB:/"'
  [ "$output" = "LAB:two words
LAB:lab_ux=x" ]
}

@test "with --no-config a universal set lands in the global scope and is not saved" {
  fish_stdout 'set -U lab_nc 1; set -S lab_nc'
  [[ $output == *"set in global scope"* ]]
  [ ! -e "$XDG_CONFIG_HOME/fish/fish_variables" ]
}
