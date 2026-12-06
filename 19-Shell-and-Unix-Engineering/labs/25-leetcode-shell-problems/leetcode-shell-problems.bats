#!/usr/bin/env bats
# Tests for the four LeetCode shell problems (192 to 195): the scripts in this directory,
# the portable and non-portable spellings around them, and the trap each one sets.
#
# shellcheck disable=SC2016 # the code strings given to run_lab_c are for the shell under test, not expanded here

setup() {
  load ../lib/lab
  SCRIPTS=$BATS_TEST_DIRNAME
  cd "$BATS_TEST_TMPDIR" || return 1
}

# sed_flavor: gnu, busybox or bsd, from what `sed --version` prints (BSD sed rejects the option).
# BusyBox prints "This is not GNU sed version 4.0", which contains "GNU sed", so that arm is first.
sed_flavor() {
  local out
  out=$(sed --version 2>&1 </dev/null) || true
  case $out in
    *"not GNU sed"* | *BusyBox*) echo busybox ;;
    *"GNU sed"*) echo gnu ;;
    *"illegal option"*) echo bsd ;;
    *) echo unknown ;;
  esac
}

# grep_flavor: gnu, busybox or bsd, from what `grep --version` and `grep --help` print.
grep_flavor() {
  local out
  out="$(grep --version 2>&1 </dev/null) $(grep --help 2>&1 </dev/null)" || true
  case $out in
    *"GNU grep"*) echo gnu ;;
    *BusyBox*) echo busybox ;;
    *"BSD grep"*) echo bsd ;;
    *) echo unknown ;;
  esac
}

# lab_make_awk_wrapper N COMMAND: write an executable wrapper $BATS_TEST_TMPDIR/awk-N that runs COMMAND
# (for example "busybox awk"), so a script can take one path in $AWK for every implementation.
lab_make_awk_wrapper() {
  printf '#!/bin/sh\nexec %s "$@"\n' "$2" >"$BATS_TEST_TMPDIR/awk-$1"
  chmod +x "$BATS_TEST_TMPDIR/awk-$1"
}

# ---------------------------------------------------------------- 192 Word Frequency

@test "192: the problem's example prints the table the statement shows" {
  printf 'the day is sunny the the\nthe sunny is is\n' >words.txt
  run_lab "$SCRIPTS/word-frequency.sh" words.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'the 4\nis 3\nsunny 2\nday 1')" ]
}

@test "192: equal counts come out in byte order of the word, not in hash order" {
  printf 'b a c a b d\n' >ties.txt
  run_lab "$SCRIPTS/word-frequency.sh" ties.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a 2\nb 2\nc 1\nd 1')" ]
}

@test "192: the tr, sort, uniq pipeline agrees with the awk program on blanks, tabs and empty lines" {
  printf '\n  b a\tc a\n\n\tb d  \n' >messy.txt
  run_lab "$SCRIPTS/word-frequency.sh" messy.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a 2\nb 2\nc 1\nd 1')" ]
  awk_out=$output
  run_lab "$SCRIPTS/word-frequency-pipe.sh" messy.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$awk_out" ]
}

@test "192: the vault's original sort -k2 -nr orders ties by the whole line, reversed (POSIX last-resort comparison)" {
  run_lab_c 'printf "a 2\nb 2\nc 1\nd 2\n" | LC_ALL=C sort -k2 -nr'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'd 2\nb 2\na 2\nc 1')" ]
  # the fixed script keeps the same counts but lists the tied words in ascending order
  printf 'a b b c d d\n' >fixed.txt
  run_lab "$SCRIPTS/word-frequency.sh" fixed.txt
  [ "$output" = "$(printf 'b 2\nd 2\na 1\nc 1')" ]
}

@test "192: a CRLF file counts 'a' and 'a<CR>' as different words until the CR is stripped" {
  printf 'a a\r\na\r\n' >crlf.txt
  run_lab "$SCRIPTS/word-frequency.sh" crlf.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a\r 2\na 1')" ]
  tr -d '\r' <crlf.txt >lf.txt
  run_lab "$SCRIPTS/word-frequency.sh" lf.txt
  [ "$output" = "a 3" ]
}

@test "192: an empty file prints nothing and succeeds" {
  : >empty.txt
  run_lab "$SCRIPTS/word-frequency.sh" empty.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "192: a file name that starts with a dash is read, not parsed as an option" {
  printf 'q q\n' >./-x
  run_lab "$SCRIPTS/word-frequency.sh" -x
  [ "$status" -eq 0 ]
  [ "$output" = "q 2" ]
}

@test "192: a file that cannot be read is an error in both variants, not an empty table" {
  run_lab "$SCRIPTS/word-frequency.sh" missing.txt
  [ "$status" -eq 2 ]
  run_lab "$SCRIPTS/word-frequency-pipe.sh" missing.txt
  [ "$status" -eq 2 ]
}

@test "192: without pipefail a failed redirection in the first pipeline stage still gives status 0" {
  run_lab_c 'awk "{ print }" <"$1" | sort' x missing.txt
  [ "$status" -eq 0 ]
}

@test "192: no operand is a usage error with status 2" {
  run_lab "$SCRIPTS/word-frequency.sh"
  [ "$status" -eq 2 ]
}

# ---------------------------------------------------------------- 193 Valid Phone Numbers

@test "193: the problem's example prints exactly the two valid numbers" {
  printf '987-123-4567\n123 456 7890\n(123) 456-7890\n' >phones.txt
  run_lab "$SCRIPTS/valid-phone-numbers.sh" phones.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '987-123-4567\n(123) 456-7890')" ]
}

@test "193: near misses are rejected and the boundaries of both formats are accepted" {
  printf '%s\n' \
    '000-000-0000' '(000) 000-0000' \
    '123 456 7890' '123-456-789' '(123)456-7890' '(123 456-7890' '123) 456-7890' \
    '123-456-78901' '1234-456-7890' 'x123-456-7890' '123-456-7890x' '(123)-456-7890' \
    '123-456-7890 ' ' 123-456-7890' 'abc-def-ghij' '' >edges.txt
  run_lab "$SCRIPTS/valid-phone-numbers.sh" edges.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '000-000-0000\n(000) 000-0000')" ]
}

@test "193: a file with no valid number is an empty answer with status 0, not grep's status 1" {
  printf 'nope\n' >none.txt
  run_lab "$SCRIPTS/valid-phone-numbers.sh" none.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "193: a file that cannot be read is an error with status 2, not an empty answer" {
  run_lab "$SCRIPTS/valid-phone-numbers.sh" missing.txt
  [ "$status" -eq 2 ]
}

@test "193: a CRLF line is rejected because the CR sits between the digits and the end anchor" {
  printf '987-123-4567\r\n' >crlf.txt
  run_lab "$SCRIPTS/valid-phone-numbers.sh" crlf.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  tr -d '\r' <crlf.txt >lf.txt
  run_lab "$SCRIPTS/valid-phone-numbers.sh" lf.txt
  [ "$output" = "987-123-4567" ]
}

@test "193: a backslash-paren is a group in a BRE and a literal parenthesis in an ERE (POSIX 9.3.3, 9.4.3)" {
  run_lab_c 'printf "%s\n" "(123)" 123 | grep -E "$1"' x '^\(123\)$'
  [ "$status" -eq 0 ]
  [ "$output" = "(123)" ]
  run_lab_c 'printf "%s\n" "(123)" 123 | grep "$1"' x '^\(123\)$'
  [ "$status" -eq 0 ]
  [ "$output" = "123" ]
}

@test "193: grep -P and the \\d class are not portable: GNU has -P, BSD rejects it, and \\d means digit only on BSD" {
  printf '987-123-4567\n' >one.txt
  case $(grep_flavor) in
    gnu)
      run_lab_c 'grep -P "$1" <"$2"' x '^\d{3}-' one.txt
      [ "$status" -eq 0 ]
      [ "$output" = "987-123-4567" ]
      # \d in an ERE is a stray backslash: it matches the letter d, not a digit.
      # GNU grep 3.8 and later also warn "stray \ before d" on stderr, which bats `run` would fold into $output.
      run_lab_c 'printf "5\nd\n" | grep -E "$1" 2>/dev/null' x '^\d$'
      [ "$output" = "d" ]
      ;;
    bsd)
      run_lab_c 'grep -P "$1" <"$2"' x '^\d{3}-' one.txt
      [ "$status" -eq 2 ]
      [ "${output#*987}" = "$output" ]
      run_lab_c 'printf "5\nd\n" | grep -E "$1"' x '^\d$'
      [ "$output" = "5" ]
      ;;
    busybox)
      run_lab_c 'grep -P "$1" <"$2"' x '^\d{3}-' one.txt
      [ "$status" -ne 0 ]
      [ "${output#*987}" = "$output" ]
      # \d under -E depends on the C library's regcomp, so nothing is asserted for it here
      ;;
    *) false ;;
  esac
}

@test "193: the awk version works in every installed awk when the digits are spelled out" {
  printf '987-123-4567\n123 456 7890\n(123) 456-7890\n123-456-789\n(123)456-7890\n' >phones.txt
  local n=0 line
  local awks
  awks=$(lab_awks)
  while IFS= read -r line; do
    n=$((n + 1))
    lab_make_awk_wrapper "$n" "$line"
    export AWK=$BATS_TEST_TMPDIR/awk-$n
    run_lab "$SCRIPTS/valid-phone-numbers-awk.sh" phones.txt
    [ "$status" -eq 0 ] || false
    [ "$output" = "$(printf '987-123-4567\n(123) 456-7890')" ] || false
  done <<<"$awks"
  [ "$n" -ge 1 ]
}

@test "193: an interval expression {3} works in gawk, the one true awk and BusyBox awk, and in mawk 20200724 and later" {
  local n=0 line wrapper flavor version date awks
  awks=$(lab_awks)
  while IFS= read -r line; do
    n=$((n + 1))
    lab_make_awk_wrapper "$n" "$line"
    wrapper=$BATS_TEST_TMPDIR/awk-$n
    flavor=$(lab_awk_flavor "$wrapper")
    case $flavor in
      gawk | onetrue | busybox) ;;
      mawk)
        # first line of -W version is "mawk 1.3.4 YYYYMMDD"; intervals became the default on 2020-07-24
        version=$("$wrapper" -W version 2>&1) || true
        IFS=' ' read -r _ _ date _ <<<"$version"
        [ "$date" -ge 20200724 ] || false
        ;;
      *) false ;;
    esac
    run "$wrapper" '/^[0-9]{3}$/' <(printf '123\n12\n1234\n')
    [ "$status" -eq 0 ] || false
    [ "$output" = "123" ] || false
  done <<<"$awks"
  [ "$n" -ge 1 ]
}

# ---------------------------------------------------------------- 194 Transpose File

@test "194: the problem's example transposes to the two lines the statement shows" {
  printf 'name age\nalice 21\nryan 30\n' >table.txt
  run_lab "$SCRIPTS/transpose-file.sh" table.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'name alice ryan\nage 21 30')" ]
}

@test "194: the awk program and the cut and paste loop agree on a wide table, a column and a single row" {
  printf '1 2 3 4\n5 6 7 8\n9 10 11 12\n' >wide.txt
  printf 'a\nb\nc\n' >column.txt
  printf 'x y z\n' >row.txt
  local f
  for f in wide.txt column.txt row.txt; do
    run_lab "$SCRIPTS/transpose-file.sh" "$f"
    [ "$status" -eq 0 ] || false
    awk_out=$output
    run_lab "$SCRIPTS/transpose-file-paste.sh" "$f"
    [ "$status" -eq 0 ] || false
    [ "$output" = "$awk_out" ] || false
  done
  run_lab "$SCRIPTS/transpose-file.sh" row.txt
  [ "$output" = "$(printf 'x\ny\nz')" ]
}

@test "194: a short row leaves an empty cell, so the last output line ends in a blank" {
  printf 'a b c\nd e\n' >ragged.txt
  run_lab "$SCRIPTS/transpose-file.sh" ragged.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'a d\nb e\nc ')" ]
}

@test "194: an empty file and a file without a final newline are both handled" {
  : >empty.txt
  run_lab "$SCRIPTS/transpose-file.sh" empty.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$SCRIPTS/transpose-file-paste.sh" empty.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf 'a b\nc d' >unterminated.txt
  run_lab "$SCRIPTS/transpose-file.sh" unterminated.txt
  [ "$output" = "$(printf 'a c\nb d')" ]
}

# ---------------------------------------------------------------- 195 Tenth Line

@test "195: the tenth line of a 12-line file, from sed and from the read builtin" {
  awk 'BEGIN { for (i = 1; i <= 12; i++) print "Line " i }' >l12.txt
  run_lab "$SCRIPTS/tenth-line.sh" l12.txt
  [ "$status" -eq 0 ]
  [ "$output" = "Line 10" ]
  run_lab "$SCRIPTS/tenth-line-read.sh" l12.txt
  [ "$status" -eq 0 ]
  [ "$output" = "Line 10" ]
}

@test "195: a file with fewer than ten lines prints nothing, while head -n 10 | tail -n 1 prints the last line" {
  awk 'BEGIN { for (i = 1; i <= 9; i++) print "Line " i }' >l9.txt
  run_lab "$SCRIPTS/tenth-line.sh" l9.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$SCRIPTS/tenth-line-read.sh" l9.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab_c 'head -n 10 <"$1" | tail -n 1' x l9.txt
  [ "$output" = "Line 9" ]
  run_lab_c 'tail -n +10 <"$1" | head -n 1' x l9.txt
  [ -z "$output" ]
}

@test "195: exactly ten lines, and the second argument picks another line" {
  awk 'BEGIN { for (i = 1; i <= 10; i++) print "Line " i }' >l10.txt
  run_lab "$SCRIPTS/tenth-line.sh" l10.txt
  [ "$output" = "Line 10" ]
  run_lab "$SCRIPTS/tenth-line.sh" l10.txt 3
  [ "$output" = "Line 3" ]
  run_lab "$SCRIPTS/tenth-line-read.sh" l10.txt 3
  [ "$output" = "Line 3" ]
}

@test "195: N is checked as digits before it reaches the sed script, so it cannot inject a command" {
  awk 'BEGIN { for (i = 1; i <= 10; i++) print "Line " i }' >l10.txt
  run_lab "$SCRIPTS/tenth-line.sh" l10.txt "1w $BATS_TEST_TMPDIR/pwned"
  [ "$status" -eq 2 ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
  run_lab "$SCRIPTS/tenth-line.sh" l10.txt 0
  [ "$status" -eq 2 ]
  run_lab "$SCRIPTS/tenth-line.sh" l10.txt abc
  [ "$status" -eq 2 ]
  run_lab "$SCRIPTS/tenth-line.sh" l10.txt ''
  [ "$status" -eq 2 ]
}

@test "195: an unterminated tenth line is still printed by the read loop, and lost without the -n test" {
  printf 'a\nb\nc' >partial.txt
  run_lab "$SCRIPTS/tenth-line-read.sh" partial.txt 3
  [ "$status" -eq 0 ]
  [ "$output" = "c" ]
  # i starts at 0 explicitly: posh 0.14.1 rejects an unset name in $(( )) ("unexpected end of expression").
  run_lab_c 'i=0; while IFS= read -r line; do if [ "$((i = i + 1))" -eq 3 ]; then printf "%s\n" "$line"; fi; done <"$1"' x partial.txt
  [ -z "$output" ]
}

@test "195: read with IFS empty and -r keeps leading blanks and backslashes" {
  printf 'one\n  lead\\back  trail  \nthree\n' >odd.txt
  run_lab "$SCRIPTS/tenth-line-read.sh" odd.txt 2
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '  lead\\back  trail  ')" ]
  run_lab "$SCRIPTS/tenth-line.sh" odd.txt 2
  [ "$output" = "$(printf '  lead\\back  trail  ')" ]
}

@test "195: GNU and BSD sed -n 10p keep a missing final newline, GNU sed q writes it, and awk adds one" {
  awk 'BEGIN { for (i = 1; i <= 9; i++) print "Line " i; printf "Line 10" }' >noeol.txt
  run_lab_c 'sed -n 10p <"$1" | wc -c | tr -d " "' x noeol.txt
  case $(sed_flavor) in
    gnu | bsd) [ "$output" = 7 ] ;;
    # BusyBox sed.c puts_maybe_newline writes the newline for the p command itself.
    # Measured on BusyBox 1.37.0: "Line 10" with no input newline becomes 8 bytes.
    busybox) [ "$output" = 8 ] ;;
    *) false ;;
  esac
  run_lab_c 'sed -n "10{p;q;}" <"$1" | wc -c | tr -d " "' x noeol.txt
  case $(sed_flavor) in
    # GNU q calls dump_append_queue(), which calls output_missing_newline() before quitting.
    # BusyBox q does not undo the newline that p already wrote (measured, 8 bytes).
    gnu | busybox) [ "$output" = 8 ] ;;
    bsd) [ "$output" = 7 ] ;;
    *) false ;;
  esac
  run_lab_c 'awk "NR == 10" <"$1" | wc -c | tr -d " "' x noeol.txt
  [ "$output" = 8 ]
}

@test "195: sed quits after the line and the producer dies on SIGPIPE; sed -n 10p reads to the end" {
  rm -f early.marker full.marker
  run_lab_c '"$1" "$2" | sed -n "10{p;q;}"' x "$SCRIPTS/producer.sh" "$BATS_TEST_TMPDIR/early.marker"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Line 10" ]
  [ ! -e early.marker ]
  local -a early=("${lines[@]}")
  # ksh93u+m on Linux builds a pipeline from a socketpair, not a pipe. When sed exits with
  # unread data queued, the kernel marks the writer's socket ECONNRESET, so the producer's
  # next write may fail with that error (awk reports it and exits) instead of raising SIGPIPE;
  # a write already blocked for space still gets EPIPE and SIGPIPE. Both stop it early.
  run_lab_c 'true | { if [ -S /dev/stdin ]; then echo socket; else echo pipe; fi; }'
  case $output in
    socket)
      [ "${#early[@]}" -le 2 ]
      [ "${#early[@]}" -eq 1 ] || [[ ${early[1]} == *"Connection reset by peer"* ]]
      ;;
    pipe) [ "${#early[@]}" -eq 1 ] ;;
    *) false ;;
  esac
  run_lab_c '"$1" "$2" | sed -n 10p' x "$SCRIPTS/producer.sh" "$BATS_TEST_TMPDIR/full.marker"
  [ "$status" -eq 0 ]
  [ "$output" = "Line 10" ]
  [ -e full.marker ]
}

@test "195: a closing brace right after q is a GNU extension; the POSIX spelling q;} works everywhere" {
  awk 'BEGIN { for (i = 1; i <= 12; i++) print "Line " i }' >l12.txt
  run_lab_c 'sed -n "$1" <"$2"' x '10{p;q;}' l12.txt
  [ "$status" -eq 0 ]
  [ "$output" = "Line 10" ]
  case $(sed_flavor) in
    gnu)
      run_lab_c 'sed -n "$1" <"$2"' x '10{p;q}' l12.txt
      [ "$status" -eq 0 ]
      [ "$output" = "Line 10" ]
      ;;
    bsd)
      run_lab_c 'sed -n "$1" <"$2" 2>&1' x '10{p;q}' l12.txt
      [ "$status" -ne 0 ]
      [ "${output#*Line 10}" = "$output" ]
      ;;
    busybox) ;;
    *) false ;;
  esac
}

@test "195: sed -n 1q leaves a seekable file positioned after line 1 and leaves nothing on a pipe (POSIX 1.4)" {
  awk 'BEGIN { for (i = 1; i <= 5; i++) print "Line " i }' >l5.txt
  run_lab_c '{ sed -n 1q; cat; } <"$1"' x l5.txt
  [ "$status" -eq 0 ]
  case $(sed_flavor) in
    gnu | bsd)
      [ "$output" = "$(printf 'Line 2\nLine 3\nLine 4\nLine 5')" ]
      ;;
    # BusyBox editors/sed.c process_files() reads one line ahead so '$' can match.
    # q discards that lookahead. At exit musl's stdio seeks the descriptor back over the
    # unread buffered bytes only, so cat sees line 3 onward (measured, Alpine BusyBox 1.37.0).
    busybox)
      [ "$output" = "$(printf 'Line 3\nLine 4\nLine 5')" ]
      ;;
    *) false ;;
  esac
  run_lab_c 'cat "$1" | { sed -n 1q; cat; }' x l5.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "195: read takes exactly one line from a pipe and from a seekable file" {
  run_lab_c 'printf "a\nb\nc\n" | { read -r x; cat; }'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'b\nc')" ]
  printf 'a\nb\nc\n' >abc.txt
  run_lab_c '{ read -r x; cat; } <"$1"' x abc.txt
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'b\nc')" ]
}

@test "195: the shell's own read loop and sed agree on a file of 2000 lines for every line number tried" {
  awk 'BEGIN { for (i = 1; i <= 2000; i++) print "row " i " of 2000" }' >big.txt
  local n
  for n in 1 10 1999 2000 2001; do
    run_lab "$SCRIPTS/tenth-line.sh" big.txt "$n"
    [ "$status" -eq 0 ] || false
    sed_out=$output
    run_lab "$SCRIPTS/tenth-line-read.sh" big.txt "$n"
    [ "$status" -eq 0 ] || false
    [ "$output" = "$sed_out" ] || false
  done
  [ -z "$sed_out" ]
}
