#!/usr/bin/env bats
# shellcheck disable=SC2016 # code strings passed to run_lab_c are single-quoted so the shell under test expands them
# Tests for the lab "Program Design in the UNIX Environment".
# Each test checks one claim from Pike and Kernighan, "Program design in the UNIX environment" (1984),
# against the programs on this machine or the small tools in this directory.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  export LAB_SHELL="${LAB_SHELL:-sh}"
  PROBE=$BATS_TEST_TMPDIR/probe
  "${CC:-cc}" -O1 -Wall -Wextra -o "$PROBE" "$LAB/probe.c"
  DIR=$BATS_TEST_TMPDIR/d
  mkdir "$DIR"
}

# pty_run CMD [ARG...]: run CMD with standard output and error on a pseudo-terminal.
pty_run() {
  run_lab_c 'exec "$@"' probe "$PROBE" pty "$@"
}

# five_names: create the files a b c d e in $DIR.
five_names() {
  : >"$DIR/a"
  : >"$DIR/b"
  : >"$DIR/c"
  : >"$DIR/d"
  : >"$DIR/e"
}

# --- 1. one job per program: the tools the paper offers in place of cat's options ---

@test "linenumber is the paper's awk one-liner: it numbers lines across files" {
  printf 'a\nb\n' >"$DIR/f1"
  printf 'c\n' >"$DIR/f2"
  run_lab "$LAB/linenumber.sh" "$DIR/f1" "$DIR/f2"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '1\ta\n2\tb\n3\tc')" ]
}

@test "linenumber reads standard input when it is given no file" {
  printf 'x\ny\n' >"$DIR/in"
  run_lab "$LAB/linenumber.sh" <"$DIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '1\tx\n2\ty')" ]
}

@test "columns fills down each column first, as ls does, and leaves no trailing tab" {
  printf '1\n2\n3\n4\n5\n6\n7\n' >"$DIR/in"
  run_lab "$LAB/columns.sh" 3 <"$DIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '1\t4\t7\n2\t5\n3\t6')" ]
}

@test "columns with one column is the identity and empty input gives empty output" {
  printf 'p\nq\n' >"$DIR/in"
  run_lab "$LAB/columns.sh" 1 <"$DIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'p\nq')" ]
  : >"$DIR/empty"
  run_lab "$LAB/columns.sh" 4 <"$DIR/empty"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "columns rejects a bad column count: status 2, usage on stderr, nothing on stdout" {
  for bad in 0 abc ''; do
    # shellcheck disable=SC2016 # the expansions belong to the shell under test
    run_lab_c '$LAB_SHELL "$1" "$2" </dev/null 2>/dev/null' x "$LAB/columns.sh" "$bad"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
  done
  run_lab "$LAB/columns.sh" 0 </dev/null
  case $output in
    "usage: columns.sh N") ;;
    *) false ;;
  esac
}

@test "ls | columns is the paper's ls | 5: one command per job, joined by a pipe" {
  five_names
  run_lab_c 'ls -1 "$1" | $LAB_SHELL "$2" 5' x "$DIR" "$LAB/columns.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a\tb\tc\td\te')" ]
}

@test "vis writes an unambiguous visible form: backslash doubled, tab as \\t, other bytes as octal" {
  printf 'a\001\\b\t\377\n' >"$DIR/in"
  run_lab "$LAB/vis.sh" "$DIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = 'a\001\\b\t\377' ]
}

@test "vis shows a NUL byte and keeps one output line per input line" {
  printf 'x\000y\nz\n' >"$DIR/in"
  run_lab "$LAB/vis.sh" "$DIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'x\\000y\nz')" ]
}

@test "vis cannot be confused by input that already looks like its output; cat -v can" {
  printf '\001' >"$DIR/ctrl"
  printf '\\001' >"$DIR/text"
  run_lab "$LAB/vis.sh" "$DIR/ctrl"
  [ "$output" = '\001' ]
  run_lab "$LAB/vis.sh" "$DIR/text"
  [ "$output" = '\\001' ]
  printf '^A' >"$DIR/caret"
  run_lab_c 'cat -v "$1"' x "$DIR/ctrl"
  [ "$status" -eq 0 ]
  [ "$output" = '^A' ]
  run_lab_c 'cat -v "$1"' x "$DIR/caret"
  [ "$status" -eq 0 ]
  [ "$output" = '^A' ]
}

@test "vis -s strips the strange bytes and keeps tab and newline" {
  printf 'a\001b\377c\td\n' >"$DIR/in"
  run_lab "$LAB/vis.sh" -s "$DIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'abc\td')" ]
}

@test "vis -t leaves tabs alone and still shows the other strange bytes" {
  printf 'a\tb\001\n' >"$DIR/in"
  run_lab "$LAB/vis.sh" -t "$DIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a\tb\\001')" ]
}

@test "vis rejects an unknown option with status 2 and a usage line, and accepts -- before a dash name" {
  run_lab "$LAB/vis.sh" -x </dev/null
  [ "$status" -eq 2 ]
  case $output in
    *"usage: vis.sh [-s] [-t] [FILE...]"*) ;;
    *) false ;;
  esac
  printf 'q\001\n' >"$DIR/-odd"
  cd "$DIR"
  run_lab "$LAB/vis.sh" -- -odd
  [ "$status" -eq 0 ]
  [ "$output" = 'q\001' ]
}

@test "linenumber file | vis is the paper's two-element pipeline and shows the tab it inserted" {
  printf 'a\001\nb\n' >"$DIR/in"
  run_lab_c '$LAB_SHELL "$1" "$3" | $LAB_SHELL "$2"' x "$LAB/linenumber.sh" "$LAB/vis.sh" "$DIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '1\\ta\\001\n2\\tb')" ]
}

# --- 2. cat concatenates and nothing else ---

@test "cat copies bytes unchanged, including NUL, 0xff, CR and a missing final newline" {
  printf 'one\000\377\r\n' >"$DIR/f1"
  printf 'two' >"$DIR/f2"
  printf 'one\000\377\r\ntwo' >"$DIR/want"
  run_lab_c 'cat "$1" "$2" >"$3"' x "$DIR/f1" "$DIR/f2" "$DIR/got"
  [ "$status" -eq 0 ]
  cmp "$DIR/got" "$DIR/want"
}

@test "cat -u, the only option POSIX gives cat, leaves the bytes unchanged" {
  printf 'a\tb\001\n\n\nc' >"$DIR/f"
  run_lab_c 'cat -u "$1" >"$2"' x "$DIR/f" "$DIR/got"
  [ "$status" -eq 0 ]
  cmp "$DIR/got" "$DIR/f"
}

@test "cat reads standard input at the position of a - operand" {
  printf 'A\n' >"$DIR/a"
  printf 'B\n' >"$DIR/b"
  printf 'MID\n' >"$DIR/mid"
  run_lab_c 'cat "$1" - "$2" <"$3"' x "$DIR/a" "$DIR/b" "$DIR/mid"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'A\nMID\nB')" ]
}

@test "cat has no destination-dependent behavior: a terminal and a file get the same bytes" {
  printf 'x\ty\001\n' >"$DIR/f"
  pty_run cat "$DIR/f"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'x\ty\001')" ]
  run_lab_c 'cat "$1"' x "$DIR/f"
  [ "$output" = "$(printf 'x\ty\001')" ]
}

@test "cat file2 file1 > file1 destroys file1 before cat starts, because the shell redirects" {
  printf 'one\n' >"$DIR/doc"
  printf 'two\n' >"$DIR/end"
  # POSIX allows cat to fail or to succeed here; either way the old contents are gone.
  run_lab_c 'cat "$1" "$2" >"$1"' x "$DIR/doc" "$DIR/end"
  run grep -q one "$DIR/doc"
  [ "$status" -ne 0 ]
}

@test "cat doc.end >> doc appends and keeps the original contents" {
  printf 'one\n' >"$DIR/doc"
  printf 'two\n' >"$DIR/end"
  run_lab_c 'cat "$2" >>"$1"' x "$DIR/doc" "$DIR/end"
  [ "$status" -eq 0 ]
  got=$(cat "$DIR/doc")
  [ "$got" = "$(printf 'one\ntwo')" ]
}

# --- 3. the shell, not the program, interprets the special characters ---

@test "the shell expands a filename pattern before the program runs; the program never sees it" {
  : >"$DIR/a1"
  : >"$DIR/a2"
  : >"$DIR/a3"
  run_lab_c 'cd "$1" && ls -d a*' x "$DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a1\na2\na3')" ]
  run_lab_c 'cd "$1" && ls -d "a*"' x "$DIR"
  [ "$status" -ne 0 ]
}

@test "the shell expands command substitution; cat given the text literally looks for a file of that name" {
  printf 'hello\n' >"$DIR/one"
  printf 'world\n' >"$DIR/two"
  printf 'one\ntwo\n' >"$DIR/filelist"
  # shellcheck disable=SC2046 # the paper's backquote example, unquoted on purpose
  run_lab_c 'cd "$1" && cat $(cat filelist)' x "$DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'hello\nworld')" ]
  run_lab_c 'cd "$1" && cat '\''$(cat filelist)'\''' x "$DIR"
  [ "$status" -ne 0 ]
  case $output in
    *'$(cat filelist)'*) ;;
    *) false ;;
  esac
}

# --- 4. a program that behaves differently on a terminal ---

@test "a shell script sees a pipe, not a terminal, when its output is captured" {
  run_lab_c 'if [ -t 1 ]; then echo tty; else echo not-tty; fi'
  [ "$status" -eq 0 ]
  [ "$output" = not-tty ]
}

@test "the same test sees a terminal when standard output is a pseudo-terminal" {
  lab_shell_words
  pty_run "${LAB_SHELL_WORDS[@]}" -c 'if [ -t 1 ]; then echo tty; else echo not-tty; fi'
  [ "$status" -eq 0 ]
  [ "$output" = tty ]
}

@test "isatty(3) agrees with the shell's test -t on both a pipe and a pseudo-terminal" {
  run_lab_c '"$1" isatty 1' x "$PROBE"
  [ "$status" -eq 0 ]
  [ "$output" = not-tty ]
  pty_run "$PROBE" isatty 1
  [ "$status" -eq 0 ]
  [ "$output" = tty ]
}

@test "lsc, the paper's Berkeley ls in miniature, prints different data to a pipe and a terminal" {
  five_names
  run_lab "$LAB/lsc.sh" "$DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a\nb\nc\nd\ne')" ]
  lab_shell_words
  pty_run "${LAB_SHELL_WORDS[@]}" "$LAB/lsc.sh" "$DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a\tc\te\nb\td')" ]
}

@test "the real ls is one entry per line to a pipe and columnar to a terminal" {
  five_names
  run_lab_c 'ls "$1"' x "$DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a\nb\nc\nd\ne')" ]
  # BusyBox ls colors a tty by default (ANSI), which GNU and BSD ls do not do unless asked.
  # --color=never is accepted by GNU and BusyBox and rejected by BSD ls.
  if ls --color=never "$DIR" >/dev/null 2>&1; then
    pty_run env -u CLICOLOR -u CLICOLOR_FORCE -u LS_COLORS COLUMNS=80 ls --color=never "$DIR"
  else
    pty_run env -u CLICOLOR -u CLICOLOR_FORCE -u LS_COLORS COLUMNS=80 ls "$DIR"
  fi
  [ "$status" -eq 0 ]
  nlines=$(printf '%s\n' "$output" | wc -l)
  [ "$nlines" -eq 1 ]
  letters=$(printf '%s' "$output" | tr -d ' \t')
  [ "$letters" = abcde ]
}

# --- 5. cat file | prog is not the same as prog < file ---

@test "a program reading a redirected file can seek; one reading a pipe from cat cannot" {
  printf 'data\n' >"$DIR/f"
  run_lab_c '"$1" seekable <"$2"' x "$PROBE" "$DIR/f"
  [ "$status" -eq 0 ]
  [ "$output" = seekable ]
  run_lab_c 'cat "$2" | "$1" seekable' x "$PROBE" "$DIR/f"
  [ "$status" -eq 0 ]
  [ "$output" = "not-seekable ESPIPE" ]
}

# --- the probe's own modes ---

@test "probe pty kills a command that outlives the timeout and exits 3" {
  PROBE_TIMEOUT_MS=1500 run_lab_c '"$@"' x "$PROBE" pty /bin/sleep 30
  [ "$status" -eq 3 ]
}

@test "probe pty returns the exit status of the command it runs" {
  run_lab_c '"$@"' x "$PROBE" pty /bin/sh -c 'exit 7'
  [ "$status" -eq 7 ]
}

@test "probe with no mode prints a usage line and exits 2" {
  run_lab_c '"$1" 2>&1' x "$PROBE"
  [ "$status" -eq 2 ]
  case $output in
    "usage: probe"*) ;;
    *) false ;;
  esac
}
