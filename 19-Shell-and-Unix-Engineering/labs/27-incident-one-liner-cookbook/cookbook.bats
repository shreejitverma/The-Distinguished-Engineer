#!/usr/bin/env bats
# Tests for the incident one-liner cookbook: every recipe in cookbook.sh, on fixtures with known answers.
# Recipes that run awk are repeated under every awk installed here (lab_awks), because the shell under test
# never changes which awk runs.

setup() {
  load ../lib/lab
  COOK="$BATS_TEST_DIRNAME/cookbook.sh"
  ORIG_PATH=$PATH
  TMPDIR="$BATS_TEST_TMPDIR/tmp"
  export TMPDIR
  mkdir -p "$TMPDIR"
  cd "$BATS_TEST_TMPDIR" || return 1
}

# use_awk ENTRY: put a directory first in PATH whose "awk" is the implementation named by a lab_awks entry.
use_awk() {
  local shim="$BATS_TEST_TMPDIR/shim-${1// /-}" target
  mkdir -p "$shim"
  if [ "$1" = "busybox awk" ]; then
    target=$(command -v busybox)
  else
    target=$(PATH=$ORIG_PATH command -v "$1")
  fi
  ln -sf "$target" "$shim/awk"
  PATH="$shim:$ORIG_PATH"
}

# each_awk FUNCTION: call FUNCTION once per installed awk, naming the awk in any failure.
each_awk() {
  local entry
  # shellcheck disable=SC2312 # lab_awks only prints, so its status carries no information
  while IFS= read -r entry; do
    use_awk "$entry"
    printf 'awk under test: %s\n' "$entry"
    "$1"
  done < <(PATH=$ORIG_PATH lab_awks)
  PATH=$ORIG_PATH
}

# expect_output TEXT...: the captured output is exactly TEXT, one argument per line.
expect_output() {
  local want
  want=$(printf '%s\n' "$@")
  [ "$output" = "$want" ] || {
    printf 'want:\n%s\ngot:\n%s\n' "$want" "$output" >&2
    return 1
  }
}

write_access_log() {
  cat >"$1" <<'EOF'
203.0.113.7 - - [29/Nov/2026:10:15:03 +0000] "GET /a HTTP/1.1" 200 512 "-" "curl/8.5.0"
203.0.113.7 - - [29/Nov/2026:10:15:41 +0000] "GET /b?q=x y HTTP/1.1" 500 12 "-" "Mozilla/5.0 (X11; Linux x86_64) Gecko/20100101"
198.51.100.9 - - [29/Nov/2026:10:16:02 +0000] "GET /c HTTP/1.1" 200 7 "-" "-"
198.51.100.9 - - [29/Nov/2026:10:16:09 +0000] "GET /a\"b HTTP/1.1" 404 9 "-" "-"
192.0.2.1 - - [29/Nov/2026:10:16:30 +0000] "GET /e\\" 200 3 "-" "-"
203.0.113.7 - - [29/Nov/2026:10:17:00 +0000] "GET /a HTTP/1.1" 200 512 "-" "curl/8.5.0"
EOF
}

# tcp_line N LOCAL REMOTE STATE UID INODE: one /proc/net/tcp row in the kernel's format (tcp_ipv4.c, get_tcp4_sock).
tcp_line() {
  printf '%4d: %s %s %s 00000000:00000000 00:00000000 00000000 %5d %8d %s 1 0000000000000000 100 0 0 10 0\n' "$1" "$2" "$3" "$4" "$5" 0 "$6"
}

tcp_header() {
  printf '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n'
}

write_tcp_fixtures() {
  {
    tcp_header
    tcp_line 0 00000000:1F90 00000000:0000 0A 1000 11111
    tcp_line 1 00000000:0016 00000000:0000 0A 0 22222
    tcp_line 2 0100007F:0050 00000000:0000 0A 33 33333
    tcp_line 3 0100007F:1F90 0100007F:C350 01 1000 44444
    tcp_line 4 0100007F:C350 0100007F:1F90 01 1000 55555
    tcp_line 5 0100007F:C351 0100007F:1F90 06 0 0
    tcp_line 6 0100007F:C352 0100007F:1F90 06 0 0
    tcp_line 7 0100007F:C353 0100007F:1F90 06 0 0
    tcp_line 8 0100007F:C354 0100007F:1F90 FF 0 0
  } >"$1"
  {
    tcp_header
    tcp_line 0 00000000000000000000000000000000:0016 00000000000000000000000000000000:0000 0A 0 66666
  } >"$2"
}

@test "an unknown mode is a usage error with status 2" {
  run_lab "$COOK" nonsense
  [ "$status" -eq 2 ]
  case $output in
    *usage:*) ;;
    *) false ;;
  esac
}

@test "topn ranks values by count, then by byte order, under every awk" {
  write_access_log log
  # shellcheck disable=SC2329 # invoked by name through each_awk
  check() {
    run_lab "$COOK" topn 1 2 <log
    [ "$status" -eq 0 ]
    expect_output '3 203.0.113.7' '2 198.51.100.9'
    run_lab "$COOK" topn 1 10 <log
    expect_output '3 203.0.113.7' '2 198.51.100.9' '1 192.0.2.1'
  }
  each_awk check
}

@test "topn breaks ties by value in byte order, not by awk's array order" {
  printf '%s\n' b a c b a c d >in
  # shellcheck disable=SC2329 # invoked by name through each_awk
  check() {
    run_lab "$COOK" topn 1 4 <in
    expect_output '2 a' '2 b' '2 c' '1 d'
  }
  each_awk check
}

@test "status finds the status field when the request line has spaces or escaped quotes" {
  write_access_log log
  # shellcheck disable=SC2329 # invoked by name through each_awk
  check() {
    run_lab "$COOK" status <log
    [ "$status" -eq 0 ]
    expect_output '4 200' '1 404' '1 500'
  }
  each_awk check
}

@test "the naive field-9 histogram is wrong on the same log" {
  write_access_log log
  # shellcheck disable=SC2016 # the awk program and "$1" belong to the shell under test
  run_lab_c 'awk "{ c[\$9]++ } END { for (v in c) print c[v], v }" "$1" | LC_ALL=C sort -k1,1nr -k2' sh log
  [ "$status" -eq 0 ]
  expect_output '3 200' '1 3' '1 404' '1 HTTP/1.1"'
}

@test "pct is the nearest-rank percentile on numerically sorted input" {
  printf '%s\n' 10 9 8 7 6 5 4 3 2 1 >ten
  # shellcheck disable=SC2329 # invoked by name through each_awk
  check() {
    run_lab "$COOK" pct 90 <ten
    expect_output 9
    run_lab "$COOK" pct 95 <ten
    expect_output 10
    run_lab "$COOK" pct 10 <ten
    expect_output 1
    run_lab "$COOK" pct 100 <ten
    expect_output 10
  }
  each_awk check
}

@test "p99 of 100 samples misses a single outlier that the mean and p100 show" {
  awk 'BEGIN { for (i = 1; i <= 99; i++) print 10; print 1000 }' >lat
  # shellcheck disable=SC2329 # invoked by name through each_awk
  check() {
    run_lab "$COOK" pct 99 <lat
    expect_output 10
    run_lab "$COOK" pct 100 <lat
    expect_output 1000
    run_lab "$COOK" mean <lat
    expect_output 19.9
  }
  each_awk check
}

@test "pct and mean fail loudly on empty input" {
  run_lab "$COOK" pct 50 </dev/null
  [ "$status" -eq 1 ]
  case $output in
    *"pct: no input"*) ;;
    *) false ;;
  esac
  run_lab "$COOK" mean </dev/null
  [ "$status" -eq 1 ]
  run_lab "$COOK" pct x </dev/null
  [ "$status" -eq 2 ]
}

@test "bucket counts events per timestamp prefix" {
  cat >events <<'EOF'
2026-11-29T10:15:03Z ERROR a
2026-11-29T10:15:59Z ERROR b
2026-11-29T10:16:00Z INFO c
2026-11-29T10:17:30Z ERROR d
2026-11-29T10:15:10Z WARN e
EOF
  # shellcheck disable=SC2329 # invoked by name through each_awk
  check() {
    run_lab "$COOK" bucket 16 <events
    expect_output '2026-11-29T10:15 3' '2026-11-29T10:16 1' '2026-11-29T10:17 1'
    run_lab "$COOK" bucket 13 <events
    expect_output '2026-11-29T10 5'
  }
  each_awk check
}

@test "tcpstates decodes the hex state column of /proc/net/tcp-format files" {
  write_tcp_fixtures tcp tcp6
  # shellcheck disable=SC2329 # invoked by name through each_awk
  check() {
    run_lab "$COOK" tcpstates tcp
    [ "$status" -eq 0 ]
    expect_output '3 LISTEN' '3 TIME_WAIT' '2 ESTABLISHED' '1 UNKNOWN_FF'
    run_lab "$COOK" tcpstates tcp tcp6
    expect_output '4 LISTEN' '3 TIME_WAIT' '2 ESTABLISHED' '1 UNKNOWN_FF'
  }
  each_awk check
}

@test "listen decodes hex ports and keeps only state 0A, across both files" {
  write_tcp_fixtures tcp tcp6
  # shellcheck disable=SC2329 # invoked by name through each_awk
  check() {
    run_lab "$COOK" listen tcp tcp6
    [ "$status" -eq 0 ]
    expect_output '22 0 22222' '22 0 66666' '80 33 33333' '8080 1000 11111'
  }
  each_awk check
}

@test "deleted names open unlinked files and separates a live lookalike by link count" {
  if [ -d /proc/self/fd ]; then
    : >"$BATS_TEST_TMPDIR/gone"
    : >"$BATS_TEST_TMPDIR/live (deleted)"
    # The probe runs as a child, so the descriptors under test belong to the shell that holds them.
    # shellcheck disable=SC2016 # the expansions belong to the shell under test
    run_lab_c 'exec 3<"$1" 4<"$2"; rm -f -- "$1"; "$3" deleted "$$"; rc=$?; exit "$rc"' sh "$BATS_TEST_TMPDIR/gone" "$BATS_TEST_TMPDIR/live (deleted)" "$COOK"
    [ "$status" -eq 0 ]
    expect_output "$(printf '3\t0\t%s (deleted)' "$BATS_TEST_TMPDIR/gone")" \
      "$(printf '4\t1\t%s' "$BATS_TEST_TMPDIR/live (deleted)")"
  else
    run_lab "$COOK" deleted
    [ "$status" -eq 2 ]
    case $output in
      *"no /proc/"*) ;;
      *) false ;;
    esac
  fi
}

@test "recent uses -newer, which is strict and ignores the reference file itself" {
  mkdir -p tree/sub
  : >tree/ref
  : >tree/old
  : >tree/same
  : >tree/sub/new
  touch -t 202611290000 tree/ref tree/same
  touch -t 202611282359 tree/old
  touch -t 202611290001 tree/sub/new
  run_lab "$COOK" recent tree/ref tree
  [ "$status" -eq 0 ]
  expect_output tree/sub/new
}

@test "bigger counts 512-byte blocks rounded up, so +1 means more than 512 bytes" {
  mkdir sz
  head -c 512 /dev/zero >sz/s512
  head -c 513 /dev/zero >sz/s513
  head -c 1024 /dev/zero >sz/s1024
  head -c 1025 /dev/zero >sz/s1025
  run_lab "$COOK" bigger 1 sz
  [ "$status" -eq 0 ]
  expect_output sz/s1024 sz/s1025 sz/s513
  run_lab "$COOK" bigger 2 sz
  expect_output sz/s1025
  run_lab "$COOK" bigger 0 sz
  expect_output sz/s1024 sz/s1025 sz/s512 sz/s513
}

@test "sizes ranks entries including dotfiles and a name that starts with a hyphen" {
  mkdir -p disk/.hid "disk/sp ace"
  head -c 3145728 /dev/zero >disk/.hid/x
  head -c 2097152 /dev/zero >disk/-n
  head -c 1048576 /dev/zero >disk/big
  head -c 1048576 /dev/zero >"disk/sp ace/y"
  run_lab "$COOK" sizes disk 10
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  [ "${lines[0]#*"$(printf '\t')"}" = ./.hid ]
  [ "${lines[1]#*"$(printf '\t')"}" = ./-n ]
  [ "${lines[0]%%"$(printf '\t')"*}" -ge 3072 ]
  [ "${lines[1]%%"$(printf '\t')"*}" -ge 2048 ]
  run_lab "$COOK" sizes disk 2
  [ "${#lines[@]}" -eq 2 ]
}

@test "epoch converts seconds to UTC where date -d takes @N (GNU, BusyBox) and where date -r takes N (BSD)" {
  run_lab "$COOK" epoch 0
  [ "$status" -eq 0 ]
  expect_output 1970-01-01T00:00:00Z
  run_lab "$COOK" epoch 1000000000
  expect_output 2001-09-09T01:46:40Z
  run_lab "$COOK" epoch -1
  [ "$status" -eq 2 ]
  if date -u -d @0 +%Y >/dev/null 2>&1; then
    # Here -r names a file: the BSD spelling fails instead of converting.
    run date -u -r 0 +%Y
    [ "$status" -ne 0 ]
  else
    run date -u -r 0 +%Y
    [ "$status" -eq 0 ]
    expect_output 1970
  fi
}

@test "added prints lines new since a baseline, from unsorted input with duplicates, and leaves no temp files" {
  printf '%s\n' b a a z >old
  printf '%s\n' c b A c >new
  run_lab "$COOK" added old new
  [ "$status" -eq 0 ]
  expect_output A c
  leftover=$(ls -A "$TMPDIR")
  [ -z "$leftover" ]
}

@test "sanitize deletes ESC, CR, and NUL but keeps tab, newline, and UTF-8 bytes" {
  printf 'a\033[31mred\033[0m\tT\r\n' >dirty
  run_lab "$COOK" sanitize <dirty
  [ "$status" -eq 0 ]
  expect_output "$(printf 'a[31mred[0m\tT')"
  printf 'x\000y\n' >nul
  run_lab "$COOK" sanitize <nul
  expect_output xy
  printf 'caf\303\251\n' >utf8
  run_lab "$COOK" sanitize <utf8
  expect_output "$(printf 'caf\303\251')"
}

@test "the bracket idiom keeps grep from matching its own command line" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  code='printf "%s\n" "root 41 sleepx 30" "root 99 grep $1" | grep "$1"'
  run_lab_c "$code" sh sleepx
  [ "$status" -eq 0 ]
  expect_output 'root 41 sleepx 30' 'root 99 grep sleepx'
  run_lab_c "$code" sh '[s]leepx'
  [ "$status" -eq 0 ]
  expect_output 'root 41 sleepx 30'
}

@test "sort in the C locale orders by byte value, which is what a one-liner needs" {
  run_lab_c 'printf "%s\n" b B a A | LC_ALL=C sort | tr "\n" " "'
  [ "$status" -eq 0 ]
  [ "$output" = 'A B a b ' ]
}

@test "uniq -c pads its count by implementation, so a one-liner must not parse the raw column" {
  run_lab_c 'printf "%s\n" a a b | uniq -c'
  [ "$status" -eq 0 ]
  case $(uniq --version 2>&1 </dev/null) in
    *"GNU coreutils"*) [ "${lines[0]}" = '      2 a' ] ;;
    *)
      case $(uname -s) in
        Darwin) [ "${lines[0]}" = '   2 a' ] ;;
        *) [ "${lines[0]##* }" = a ] ;;
      esac
      ;;
  esac
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'printf "%s\n" a a b | uniq -c | while read -r n w; do printf "%s=%s\n" "$w" "$n"; done'
  expect_output a=2 b=1
}
