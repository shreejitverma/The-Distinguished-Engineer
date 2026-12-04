#!/usr/bin/env bats
# Tests for the journald lab: native-protocol encoding and parsing, the per-unit rate limiter,
# the export format, stdout level prefixes, and the JOURNAL_STREAM check.
# journald itself is Linux plus systemd only, so every test checks a model that mirrors the
# systemd source (see journal_probe.c) and runs on any POSIX host.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_TMPDIR/journal_probe"
  PREFIX="$BATS_TEST_DIRNAME/prefix_priority.sh"
  SDLOG="$BATS_TEST_DIRNAME/sd_log.sh"
  ISSTREAM="$BATS_TEST_DIRNAME/is_journal_stream.sh"
  "${CC:-cc}" -O2 -Wall -Wextra -pedantic "$BATS_TEST_DIRNAME/journal_probe.c" -o "$PROBE"
}

# bytes_equal FORMAT FILE: compare FILE against the bytes printf builds from FORMAT.
bytes_equal() {
  # shellcheck disable=SC2059 # the caller passes a printf format with octal escapes
  printf "$1" >"$BATS_TEST_TMPDIR/expected"
  cmp "$2" "$BATS_TEST_TMPDIR/expected"
}

# --- native protocol, client side -------------------------------------------------------------

@test "encode writes plain fields as NAME=VALUE newline" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" encode PRIORITY=3 MESSAGE=hello >"$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  bytes_equal 'PRIORITY=3\nMESSAGE=hello\n' "$BATS_TEST_TMPDIR/dg"
}

@test "encode writes a value with a newline as name, newline, 64-bit little-endian size, data, newline" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" encode "MESSAGE=$2" >"$3"' -- "$PROBE" $'foo\nbar' "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  bytes_equal 'MESSAGE\n\007\000\000\000\000\000\000\000foo\nbar\n' "$BATS_TEST_TMPDIR/dg"
}

@test "encode puts the size in little-endian byte order (300 is 0x2c 0x01)" {
  value=$(awk 'BEGIN { while (i++ < 299) printf "x" }')
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" encode "MESSAGE=$2
" >"$3"' -- "$PROBE" "$value" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  size_bytes=$(od -An -tu1 -j 8 -N 8 "$BATS_TEST_TMPDIR/dg")
  read -r -a bytes <<<"$size_bytes"
  [ "${bytes[*]}" = "44 1 0 0 0 0 0 0" ]
}

@test "encode reproduces the example datagram of the native protocol document" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" encode PRIORITY=3 SYSLOG_FACILITY=3 CODE_FILE=src/foobar.c CODE_LINE=77 "BINARY_BLOB=$2" CODE_FUNC=some_func SYSLOG_IDENTIFIER=footool "MESSAGE=Something happened." >"$3"' -- "$PROBE" $'xx\nx' "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  bytes_equal 'PRIORITY=3\nSYSLOG_FACILITY=3\nCODE_FILE=src/foobar.c\nCODE_LINE=77\nBINARY_BLOB\n\004\000\000\000\000\000\000\000xx\nx\nCODE_FUNC=some_func\nSYSLOG_IDENTIFIER=footool\nMESSAGE=Something happened.\n' "$BATS_TEST_TMPDIR/dg"
}

# --- native protocol, server side (model of manager_process_entry) -----------------------------

@test "parse stores an accepted entry and appends _TRANSPORT=journal" {
  printf 'PRIORITY=3\nMESSAGE=hi\n' >"$BATS_TEST_TMPDIR/dg"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" parse <"$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  [ "$output" = $'PRIORITY=3\nMESSAGE=hi\n_TRANSPORT=journal' ]
}

@test "parse drops client-supplied trusted fields and invalid names" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" encode _PID=1 _TRANSPORT=forged lower=1 9X=1 GOOD=1 >"$2" && "$1" parse <"$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  [ "$output" = $'GOOD=1\n_TRANSPORT=journal' ]
}

@test "parse accepts a 64 character name and rejects a 65 character name" {
  name64=$(awk 'BEGIN { while (i++ < 64) printf "A" }')
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" encode "${2}=ok" "${2}B=bad" >"$3" && "$1" parse <"$3"' -- "$PROBE" "$name64" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  [ "$output" = "${name64}=ok"$'\n_TRANSPORT=journal' ]
}

@test "parse skips comment lines and control lines" {
  printf '# comment\n.control\nA=1\n' >"$BATS_TEST_TMPDIR/dg"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" parse <"$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  [ "$output" = $'A=1\n_TRANSPORT=journal' ]
}

@test "parse treats an empty line as an entry separator and reads the next entry of the datagram" {
  printf 'A=1\n\nB=2\n' >"$BATS_TEST_TMPDIR/dg"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" parse <"$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  [ "$output" = $'A=1\n_TRANSPORT=journal\n\nB=2\n_TRANSPORT=journal' ]
}

@test "parse ignores trailing text without a newline" {
  printf 'A=1\nB=2' >"$BATS_TEST_TMPDIR/dg"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" parse <"$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  [ "$output" = $'A=1\n_TRANSPORT=journal' ]
}

@test "parse stops at the first entry that has no accepted field" {
  printf 'lower=1\n\nA=1\n' >"$BATS_TEST_TMPDIR/dg"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" parse <"$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "parse accepts 1024 fields and drops an entry with 1025" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" encode --gen=1024 >"$2" && "$1" parse <"$2" >"$3"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg" "$BATS_TEST_TMPDIR/out"
  [ "$status" -eq 0 ]
  n_eq=$(grep -c = "$BATS_TEST_TMPDIR/out")
  [ "$n_eq" -eq 1025 ]
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" encode --gen=1025 >"$2" && "$1" parse <"$2" >"$3"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg" "$BATS_TEST_TMPDIR/out"
  [ "$status" -eq 0 ]
  [ ! -s "$BATS_TEST_TMPDIR/out" ]
}

@test "parse exports a value with a control byte in the binary form" {
  printf 'X=a\001b\n' >"$BATS_TEST_TMPDIR/dg"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" parse <"$2" >"$3"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg" "$BATS_TEST_TMPDIR/out"
  [ "$status" -eq 0 ]
  bytes_equal 'X\n\003\000\000\000\000\000\000\000a\001b\n_TRANSPORT=journal\n\n' "$BATS_TEST_TMPDIR/out"
}

@test "parse keeps a TAB in the text form" {
  printf 'X=a\tb\n' >"$BATS_TEST_TMPDIR/dg"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" parse <"$2" >"$3"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg" "$BATS_TEST_TMPDIR/out"
  [ "$status" -eq 0 ]
  bytes_equal 'X=a\tb\n_TRANSPORT=journal\n\n' "$BATS_TEST_TMPDIR/out"
}

@test "parse drops a binary field whose length is not followed by a newline" {
  printf 'A=1\nB\n\003\000\000\000\000\000\000\000abcX' >"$BATS_TEST_TMPDIR/dg"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" parse <"$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/dg"
  [ "$status" -eq 0 ]
  [ "$output" = $'A=1\n_TRANSPORT=journal' ]
}

# --- a real AF_UNIX datagram socket ----------------------------------------------------------

@test "roundtrip delivers one datagram over an AF_UNIX SOCK_DGRAM socket unchanged" {
  mkdir "$BATS_TEST_TMPDIR/sock"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" roundtrip "$2" PRIORITY=4 MESSAGE=hello' -- "$PROBE" "$BATS_TEST_TMPDIR/sock"
  [ "$status" -eq 0 ]
  [ "$output" = $'PRIORITY=4\nMESSAGE=hello\n_TRANSPORT=journal' ]
}

@test "roundtrip preserves a multi-line MESSAGE and two entries in one datagram" {
  mkdir "$BATS_TEST_TMPDIR/sock"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" roundtrip "$2" "MESSAGE=$3" --entry MESSAGE=second >"$4"' -- "$PROBE" "$BATS_TEST_TMPDIR/sock" $'line1\nline2' "$BATS_TEST_TMPDIR/out"
  [ "$status" -eq 0 ]
  bytes_equal 'MESSAGE\n\013\000\000\000\000\000\000\000line1\nline2\n_TRANSPORT=journal\n\nMESSAGE=second\n_TRANSPORT=journal\n\n' "$BATS_TEST_TMPDIR/out"
}

@test "a 16 MiB datagram is refused with EMSGSIZE, the case that needs the memfd fallback" {
  mkdir "$BATS_TEST_TMPDIR/sock"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" send-big "$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/sock"
  [ "$status" -eq 0 ]
  [ "$output" = "send: EMSGSIZE" ]
}

# --- export format ---------------------------------------------------------------------------

@test "export-dump reads text, binary and address fields and splits entries at an empty line" {
  printf '__CURSOR=s=1;i=1\n__REALTIME_TIMESTAMP=1\nMESSAGE\n\007\000\000\000\000\000\000\000foo\nbar\nPRIORITY=4\n\n__CURSOR=s=2\nMESSAGE=x\n\n' >"$BATS_TEST_TMPDIR/export"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" export-dump <"$2"' -- "$PROBE" "$BATS_TEST_TMPDIR/export"
  [ "$status" -eq 0 ]
  [ "$output" = $'__CURSOR meta 7\n__REALTIME_TIMESTAMP meta 1\nMESSAGE binary 7\nPRIORITY text 1\n--\n__CURSOR meta 3\nMESSAGE text 1\n--\nentries=2' ]
}

@test "a multi-line message survives encode, parse and export-dump as one binary field" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" encode "MESSAGE=$2" A=1 >"$3" && "$1" parse <"$3" >"$4" && "$1" export-dump <"$4"' -- "$PROBE" $'a\nb' "$BATS_TEST_TMPDIR/dg" "$BATS_TEST_TMPDIR/out"
  [ "$status" -eq 0 ]
  [ "$output" = $'MESSAGE binary 3\nA text 1\n_TRANSPORT text 7\n--\nentries=1' ]
}

# --- per-unit rate limiter (model of journal_ratelimit_test) ---------------------------------

# shellcheck disable=SC2016 # $3 is the third field in this awk program
AWK_RESULTS='{ printf "%s%s", sep, $3; sep = " " } END { print "" }'
# shellcheck disable=SC2016 # $3 is the third field in this awk program
AWK_PERMITTED='$3 > 0 { n++ } END { print n + 0 }'

# results INTERVAL BURST AVAIL: read "TS PRIO" lines on stdin, print the results on one line.
results() {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" ratelimit "$3" "$4" "$5" | awk "$2"' -- "$PROBE" "$AWK_RESULTS" "$@"
}

@test "ratelimit allows BURST messages per interval, suppresses the rest, then reports the count" {
  printf '%s\n' '1000001 6' '1000002 6' '1000003 6' '1000004 6' '1000005 6' '1000006 6' '1000007 6' '1000008 6' '1000009 6' '1000010 6' '1000011 6' '1000012 6' '31000001 6' '31000003 6' >"$BATS_TEST_TMPDIR/in"
  results 30000000 10 0 <"$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  # 10 pass, 2 suppressed; the message exactly at begin+interval is still inside the window
  # (suppressed, now 3); the next one opens a new window and reports 1 + 3 = 4.
  [ "$output" = "1 1 1 1 1 1 1 1 1 1 0 0 0 4" ]
}

@test "ratelimit keeps one counter per priority class and shares one between notice and info" {
  printf '%s\n' '1000001 6' '1000002 6' '1000003 6' '1000004 3' '1000005 7' '1000006 5' >"$BATS_TEST_TMPDIR/in"
  results 30000000 2 0 <"$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "1 1 0 1 1 0" ]
}

@test "ratelimit multiplies the burst by a factor derived from the free disk space" {
  awk 'BEGIN { for (i = 1; i <= 100; i++) print 1000000 + i, 6 }' >"$BATS_TEST_TMPDIR/in"
  for pair in 0:10 1048575:10 1048576:10 2097152:12 16777216:20 1073741824:35 4294967296:40; do
    avail=${pair%%:*}
    want=${pair##*:}
    # shellcheck disable=SC2016 # the expansion belongs to the shell under test
    run_lab_c '"$1" ratelimit 30000000 10 "$3" <"$4" | awk "$2"' -- "$PROBE" "$AWK_PERMITTED" "$avail" "$BATS_TEST_TMPDIR/in"
    [ "$status" -eq 0 ]
    [ "$output" = "$want" ]
  done
}

@test "ratelimit with interval 0 disables limiting" {
  awk 'BEGIN { for (i = 1; i <= 50; i++) print 1000000 + i, 6 }' >"$BATS_TEST_TMPDIR/in"
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c '"$1" ratelimit 0 10 0 <"$3" | awk "$2"' -- "$PROBE" "$AWK_PERMITTED" "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "50" ]
}

# --- stdout level prefixes -------------------------------------------------------------------

@test "a level prefix of one digit 0..7, optionally zero padded, sets the priority and is removed" {
  printf '%s\n' '<3>disk full' 'plain' '<8>not a level' '<10>facility form' '<>empty' '<3 open' '<a>letter' ' <4>leading space' '<3><4>double' '<03>padded' '<003>padded twice' '<08>bad padded' '<013>bad padded two' '<5>' '<0>user-controlled' >"$BATS_TEST_TMPDIR/in"
  run_lab "$PREFIX" 6 <"$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  want=$(printf '%s\t%s\n' 3 'disk full' 6 plain 6 '<8>not a level' 6 '<10>facility form' 6 '<>empty' 6 '<3 open' 6 '<a>letter' 6 ' <4>leading space' 3 '<4>double' 3 padded 3 'padded twice' 6 '<08>bad padded' 6 '<013>bad padded two' 0 user-controlled)
  [ "$output" = "$want" ]
}

@test "the default priority applies to unprefixed lines and a final line without a newline is kept" {
  printf 'a\n<2>b' >"$BATS_TEST_TMPDIR/in"
  run_lab "$PREFIX" 4 <"$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '4\ta\n2\tb')" ]
}

@test "a default priority outside 0..7 is rejected" {
  run_lab "$PREFIX" 8 </dev/null
  [ "$status" -eq 2 ]
}

@test "sd_log gives every line of a multi-line message its own prefix" {
  run_lab "$SDLOG" err $'first\nsecond'
  [ "$status" -eq 0 ]
  [ "$output" = $'<3>first\n<3>second' ]
}

@test "a message with one prefix loses the priority on its second line, sd_log does not" {
  printf '<3>first\nsecond\n' >"$BATS_TEST_TMPDIR/naive"
  run_lab "$PREFIX" 6 <"$BATS_TEST_TMPDIR/naive"
  [ "$output" = "$(printf '3\tfirst\n6\tsecond')" ]
  run_lab "$SDLOG" err $'first\nsecond'
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/good"
  run_lab "$PREFIX" 6 <"$BATS_TEST_TMPDIR/good"
  [ "$output" = "$(printf '3\tfirst\n3\tsecond')" ]
}

@test "untrusted text that looks like a prefix cannot raise its own priority behind sd_log" {
  run_lab "$SDLOG" info '<0>attacker text'
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/out"
  run_lab "$PREFIX" 6 <"$BATS_TEST_TMPDIR/out"
  [ "$output" = "$(printf '6\t<0>attacker text')" ]
  printf '<0>attacker text\n' >"$BATS_TEST_TMPDIR/raw"
  run_lab "$PREFIX" 6 <"$BATS_TEST_TMPDIR/raw"
  [ "$output" = "$(printf '0\tattacker text')" ]
}

@test "sd_log rejects an unknown level" {
  run_lab "$SDLOG" loud message
  [ "$status" -eq 2 ]
}

# --- JOURNAL_STREAM --------------------------------------------------------------------------

@test "is_journal_stream says yes only when stderr is the stream named by JOURNAL_STREAM" {
  : >"$BATS_TEST_TMPDIR/err"
  id=$("$PROBE" stream-id 2>>"$BATS_TEST_TMPDIR/err")
  JOURNAL_STREAM=$id run_lab "$ISSTREAM" "$PROBE" "$BATS_TEST_TMPDIR/err"
  [ "$status" -eq 0 ]
  [ "$output" = "yes" ]
  # stderr redirected to another file, as a service script might do: same value, different inode
  : >"$BATS_TEST_TMPDIR/other"
  JOURNAL_STREAM=$id run_lab "$ISSTREAM" "$PROBE" "$BATS_TEST_TMPDIR/other"
  [ "$output" = "no" ]
  # stderr left as the pipe that bats captures: not the file the value names
  JOURNAL_STREAM=$id run_lab "$ISSTREAM" "$PROBE"
  [ "$output" = "no" ]
}

@test "is_journal_stream says no when JOURNAL_STREAM is unset" {
  unset JOURNAL_STREAM
  run_lab "$ISSTREAM" "$PROBE"
  [ "$status" -eq 0 ]
  [ "$output" = "no" ]
}
