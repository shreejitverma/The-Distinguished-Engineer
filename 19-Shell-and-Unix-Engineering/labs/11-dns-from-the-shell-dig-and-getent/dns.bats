#!/usr/bin/env bats
# Tests for DNS from the shell: dig against a local toy server, getaddrinfo, and getent.
# The server (dnsd.c) is authoritative for lab.test. on 127.0.0.1 and logs every query it
# receives, so each test checks what dig put on the wire, not only what dig printed.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  BIN=$BATS_FILE_TMPDIR/bin
  DIR=$BATS_TEST_TMPDIR/dns
  export CC="${CC:-cc}"
}

teardown() {
  if [ -s "$DIR/pid" ]; then
    kill "$(cat "$DIR/pid")" 2>/dev/null || true
  fi
}

# start_server: start dnsd through the shell under test; fail the test if it does not come up.
start_server() {
  run_lab "$LAB/dnslab.sh" start "$BIN" "$DIR"
  [ "$status" -eq 0 ]
  PORT=$(cat "$DIR/port")
}

# lab_dig ARG...: run dig against the server, through the shell under test.
lab_dig() {
  run_lab "$LAB/dnslab.sh" dig "$DIR" "$@"
}

# logged FIELD: print FIELD of every logged query, one per line, through the shell under test.
logged() {
  run_lab "$LAB/dnslab.sh" field "$DIR" "$1"
  [ "$status" -eq 0 ]
}

# gai NAME FAMILY FLAGS: run the getaddrinfo probe through the shell under test.
gai() {
  # shellcheck disable=SC2016 # code runs in the shell under test
  run_lab_c '"$1" "$2" "$3" "$4"' sh "$BIN/gai" "$@"
}

# dig_at_least MAJOR MINOR PATCH: succeed when `dig -v` reports BIND MAJOR.MINOR.PATCH or later.
dig_at_least() {
  local v major minor patch
  v=$(dig -v 2>&1)
  v=${v#DiG }
  v=${v%%[!0-9.]*}
  IFS=. read -r major minor patch <<<"$v"
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && { [ "$minor" -gt "$2" ] || { [ "$minor" -eq "$2" ] && [ "${patch:-0}" -ge "$3" ]; }; }; }
}

# localhost_v4_count: how many IPv4 answers getaddrinfo gives for localhost, computed from /etc/hosts.
# Every libc returns each "127.0.0.1 ... localhost" line; glibc's files backend also maps an
# "::1 ... localhost" line to 127.0.0.1 for an AF_INET lookup (nss/nss_files/files-hosts.c), so Docker's
# /etc/hosts, which lists localhost on both, yields 127.0.0.1 twice there and once on musl and macOS.
localhost_v4_count() {
  local addrs='127.0.0.1'
  if getconf GNU_LIBC_VERSION >/dev/null 2>&1; then
    addrs='127.0.0.1 ::1'
  fi
  awk -v addrs="$addrs" '
    BEGIN { split(addrs, a, " "); for (k in a) want[a[k]] = 1 }
    { sub(/#.*/, "") }
    $1 in want { for (i = 2; i <= NF; i++) if ($i == "localhost") { n++; break } }
    END { print n + 0 }' /etc/hosts
}

# squash: set SQ to $output with runs of blanks collapsed, so a tab-separated dig record compares equal to a space-separated one.
squash() {
  SQ=$(printf '%s\n' "$output" | tr -s '[:blank:]' ' ')
}

@test "dig +noall +answer prints one resource record per line: owner, TTL, class, type, data" {
  start_server
  lab_dig +noall +answer www.lab.test A
  [ "$status" -eq 0 ]
  squash
  [ "$SQ" = "www.lab.test. 300 IN A 192.0.2.10" ]
  logged proto
  [ "$output" = "udp" ]
  logged qname
  [ "$output" = "www.lab.test." ]
  logged qtype
  [ "$output" = "1" ]
}

@test "NODATA and NXDOMAIN are different answers, and the SOA TTL bounds the negative cache (RFC 2308)" {
  start_server
  lab_dig +noall +comments v4only.lab.test AAAA
  [ "$status" -eq 0 ]
  case $output in
    *"status: NOERROR"*"ANSWER: 0, AUTHORITY: 1"*) ;;
    *) false ;;
  esac
  lab_dig +noall +comments nosuch.lab.test A
  [ "$status" -eq 0 ]
  case $output in
    *"status: NXDOMAIN"*"ANSWER: 0, AUTHORITY: 1"*) ;;
    *) false ;;
  esac
  # the zone's SOA has TTL 300 and MINIMUM 60, so the authority record carries min(300, 60)
  lab_dig +noall +authority nosuch.lab.test A
  squash
  [ "$SQ" = "lab.test. 60 IN SOA ns1.lab.test. hostmaster.lab.test. 2026112801 3600 600 86400 60" ]
}

@test "dig exits 0 for NXDOMAIN, so an exit-status test cannot detect a missing name" {
  start_server
  # shellcheck disable=SC2016 # code runs in the shell under test
  run_lab_c 'if HOME="$2" dig @127.0.0.1 -p "$1" +short nosuch.lab.test >/dev/null; then echo found; else echo missing; fi' sh "$PORT" "$DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "found" ]
  # the working test is on the output: +short prints nothing for NXDOMAIN and for NODATA
  # shellcheck disable=SC2016 # code runs in the shell under test
  run_lab_c 'ans=$(HOME="$2" dig @127.0.0.1 -p "$1" +short nosuch.lab.test); if [ -n "$ans" ]; then echo found; else echo missing; fi' sh "$PORT" "$DIR"
  [ "$output" = "missing" ]
  # shellcheck disable=SC2016 # code runs in the shell under test
  run_lab_c 'ans=$(HOME="$2" dig @127.0.0.1 -p "$1" +short v4only.lab.test AAAA); if [ -n "$ans" ]; then echo found; else echo missing; fi' sh "$PORT" "$DIR"
  [ "$output" = "missing" ]
}

@test "dig exits 0 for REFUSED and SERVFAIL; the failure is only in the header" {
  start_server
  lab_dig +noall +comments www.example.com A
  [ "$status" -eq 0 ]
  case $output in
    *"status: REFUSED"*) ;;
    *) false ;;
  esac
  lab_dig +noall +comments servfail.lab.test A
  [ "$status" -eq 0 ]
  case $output in
    *"status: SERVFAIL"*) ;;
    *) false ;;
  esac
}

@test "a query nobody answers makes dig exit 9 and print the timeout message on stdout, even with +short" {
  start_server
  # shellcheck disable=SC2016 # code runs in the shell under test
  run_lab_c 'HOME="$1" dig @127.0.0.1 -p "$2" +short +tries=1 +timeout=1 drop.lab.test >"$1/out" 2>"$1/err"; echo "$?"' sh "$DIR" "$PORT"
  [ "$status" -eq 0 ]
  [ "$output" = "9" ]
  # BIND 9.18.6 (change 5930, GL #3407) split the one-line message into a per-server warning and a final error
  if dig_at_least 9 18 6; then
    expected=";; communications error to 127.0.0.1#$PORT: timed out
;; no servers could be reached"
    [ "$(<"$DIR/out")" = "$expected" ]
  else
    grep -q '^;; connection timed out; no servers could be reached$' "$DIR/out"
  fi
  [ ! -s "$DIR/err" ]
  # the server saw the query, so this was a lost answer and not a lost query
  logged qname
  [ "$output" = "drop.lab.test." ]
}

@test "command substitution around dig +short captures the timeout message as if it were an answer" {
  start_server
  # shellcheck disable=SC2016 # code runs in the shell under test
  run_lab_c 'ans=$(HOME="$1" dig @127.0.0.1 -p "$2" +short +tries=1 +timeout=1 drop.lab.test); rc=$?; case $ans in *"no servers could be reached"*) echo "captured rc=$rc" ;; *) echo "clean rc=$rc" ;; esac' sh "$DIR" "$PORT"
  [ "$status" -eq 0 ]
  [ "$output" = "captured rc=9" ]
}

@test "-f with a missing batch file is an error, and a bad query option exits 1" {
  start_server
  lab_dig -f "$BATS_TEST_TMPDIR/no-such-batch-file"
  # the BIND 9 manual documents 8; the 9.10.6 binary on macOS exits 10, so accept both
  case $status in
    8 | 10) ;;
    *) false ;;
  esac
  lab_dig +nosuchoption www.lab.test
  [ "$status" -eq 1 ]
}

@test "batch mode (-f) sends the file's queries in order" {
  start_server
  printf 'www.lab.test A\ntxt.lab.test TXT\n' >"$BATS_TEST_TMPDIR/batch"
  lab_dig +short -f "$BATS_TEST_TMPDIR/batch"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '192.0.2.10\n"v=lab1 hello"')" ]
  run_lab "$LAB/dnslab.sh" qnames "$DIR"
  [ "$output" = "$(printf 'www.lab.test.\ntxt.lab.test.')" ]
}

@test "without EDNS a UDP answer over 512 bytes is truncated and dig retries over TCP" {
  start_server
  lab_dig +noedns +noall +comments big.lab.test TXT
  [ "$status" -eq 0 ]
  case $output in
    *"Truncated, retrying in TCP mode"*"ANSWER: 1"*) ;;
    *) false ;;
  esac
  logged proto
  [ "$output" = "$(printf 'udp\ntcp')" ]
  logged tc
  [ "$output" = "$(printf '1\n0')" ]
  logged edns
  [ "$output" = "$(printf '0\n0')" ]
}

@test "+ignore keeps the truncated UDP answer: TC set, no records, no TCP retry" {
  start_server
  lab_dig +noedns +ignore big.lab.test TXT
  [ "$status" -eq 0 ]
  case $output in
    *"flags: qr aa tc"*"ANSWER: 0"*) ;;
    *) false ;;
  esac
  logged proto
  [ "$output" = "udp" ]
}

@test "an EDNS buffer that fits the answer avoids TCP, one that does not still falls back" {
  start_server
  lab_dig +bufsize=4096 +noall +answer big.lab.test TXT
  [ "$status" -eq 0 ]
  logged proto
  [ "$output" = "udp" ]
  logged bufsize
  [ "$output" = "4096" ]
  # the full answer is 1271 bytes, above 1232, the size RFC 9715 recommends not to exceed on the wire
  logged len
  [ "$output" -gt 1232 ]
  : >"$DIR/queries.log"
  lab_dig +bufsize=1232 +noall +answer big.lab.test TXT
  [ "$status" -eq 0 ]
  logged proto
  [ "$output" = "$(printf 'udp\ntcp')" ]
  logged bufsize
  [ "$output" = "$(printf '1232\n1232')" ]
}

@test "+tcp sends the query over TCP only" {
  start_server
  lab_dig +tcp +noall +answer www.lab.test A
  [ "$status" -eq 0 ]
  squash
  [ "$SQ" = "www.lab.test. 300 IN A 192.0.2.10" ]
  logged proto
  [ "$output" = "tcp" ]
}

@test "query flags and EDNS options reach the wire as asked: RD, DO, NSID, no OPT" {
  start_server
  lab_dig +norecurse +noall www.lab.test A
  logged rd
  [ "$output" = "0" ]
  : >"$DIR/queries.log"
  lab_dig +recurse +noall www.lab.test A
  logged rd
  [ "$output" = "1" ]
  : >"$DIR/queries.log"
  lab_dig +dnssec +noall www.lab.test A
  logged "do"
  [ "$output" = "1" ]
  : >"$DIR/queries.log"
  lab_dig +nsid www.lab.test A
  case $output in
    *'("dnsd-lab")'*) ;;
    *) false ;;
  esac
  logged nsid
  [ "$output" = "1" ]
  : >"$DIR/queries.log"
  lab_dig +noedns +noall www.lab.test A
  logged edns
  [ "$output" = "0" ]
}

@test "an ANY query gets one synthesized HINFO, not the records (RFC 8482)" {
  start_server
  lab_dig +short any www.lab.test
  [ "$status" -eq 0 ]
  [ "$output" = '"RFC8482" ""' ]
  logged qtype
  [ "$output" = "255" ]
}

@test "+short on a CNAME prints the chain: the target name first, the address last" {
  start_server
  lab_dig +short alias.lab.test A
  [ "$output" = "$(printf 'www.lab.test.\n192.0.2.10')" ]
  # taking the first line as the address, as head -n1 does, yields a name
  first=$(printf '%s\n' "$output" | head -n 1)
  [ "$first" = "www.lab.test." ]
}

@test "an RRset is returned in rotating order, so the first answer is not a stable choice" {
  start_server
  lab_dig +short multi.lab.test A
  first=$(printf '%s\n' "$output" | head -n 1)
  lab_dig +short multi.lab.test A
  second=$(printf '%s\n' "$output" | head -n 1)
  lab_dig +short multi.lab.test A
  third=$(printf '%s\n' "$output" | head -n 1)
  [ "$first" = "192.0.2.1" ]
  [ "$second" = "192.0.2.2" ]
  [ "$third" = "192.0.2.3" ]
}

@test "-x builds the in-addr.arpa name and, for IPv6, the 32-nibble ip6.arpa name" {
  start_server
  lab_dig +short -x 192.0.2.10
  [ "$output" = "www.lab.test." ]
  lab_dig +short -x 2001:db8::10
  [ "$output" = "www.lab.test." ]
  logged qname
  [ "$output" = "$(printf '10.2.0.192.in-addr.arpa.\n0.1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa.')" ]
  logged qtype
  [ "$output" = "$(printf '12\n12')" ]
}

@test "with +search a relative name tries the search list first, advances only on NXDOMAIN, then tries the name as given" {
  start_server
  lab_dig +search +domain=lab.test +noall nosuch
  [ "$status" -eq 0 ]
  run_lab "$LAB/dnslab.sh" qnames "$DIR"
  [ "$output" = "$(printf 'nosuch.lab.test.\nnosuch.')" ]
  : >"$DIR/queries.log"
  lab_dig +search +domain=lab.test +short www
  [ "$output" = "192.0.2.10" ]
  run_lab "$LAB/dnslab.sh" qnames "$DIR"
  [ "$output" = "www.lab.test." ]
}

@test "ndots decides whether the name is tried as given first: dots >= ndots means yes, and REFUSED stops the search" {
  start_server
  # one dot, ndots 1: tried as given, REFUSED is not NXDOMAIN, so the search list is never used
  lab_dig +search +domain=lab.test +noall nosuch.lab
  run_lab "$LAB/dnslab.sh" qnames "$DIR"
  [ "$output" = "nosuch.lab." ]
  : >"$DIR/queries.log"
  # one dot, ndots 2: relative, so the search list comes first
  lab_dig +search +domain=lab.test +ndots=2 +noall nosuch.lab
  run_lab "$LAB/dnslab.sh" qnames "$DIR"
  [ "$output" = "$(printf 'nosuch.lab.lab.test.\nnosuch.lab.')" ]
}

@test "dig never reads /etc/hosts, while getaddrinfo does" {
  start_server
  run_lab "$LAB/dnslab.sh" build "$BIN"
  [ "$status" -eq 0 ]
  gai localhost 4 -
  [ "$status" -eq 0 ]
  expected=$(localhost_v4_count)
  [ "$expected" -ge 1 ]
  [ "${#lines[@]}" -eq "$expected" ]
  local line
  for line in "${lines[@]}"; do
    [ "$line" = "inet 127.0.0.1" ]
  done
  lab_dig +short localhost A
  [ "$output" = "" ]
  logged qname
  [ "$output" = "localhost." ]
  logged qtype
  [ "$output" = "1" ]
}

@test "AI_NUMERICHOST makes getaddrinfo parse the string and never ask DNS" {
  start_server
  gai 192.0.2.7 4 n
  [ "$status" -eq 0 ]
  [ "$output" = "inet 192.0.2.7" ]
  gai www.lab.test 4 n
  [ "$status" -eq 1 ]
  [ "$output" = "error EAI_NONAME" ]
}

@test "word splitting of dig +short output: native zsh keeps one word, the other shells split into three" {
  start_server
  lab_dig +short multi.lab.test A
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/answers"
  run_lab "$LAB/answers.sh" split "$BATS_TEST_TMPDIR/answers"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh) [ "$output" = "1" ] ;;
    bash | zsh-sh | dash | posh | mksh | busybox | ksh93 | yash) [ "$output" = "3" ] ;;
    *) false ;;
  esac
  run_lab "$LAB/answers.sh" read "$BATS_TEST_TMPDIR/answers"
  [ "$status" -eq 0 ]
  [ "$output" = "3" ]
}

@test "getent: macOS has none and offers dscacheutil; Linux getent reports a missing key with status 2" {
  case $(uname -s) in
    Darwin)
      # shellcheck disable=SC2016 # code runs in the shell under test
      run_lab_c 'command -v getent'
      [ "$status" -ne 0 ]
      # shellcheck disable=SC2016 # code runs in the shell under test
      run_lab_c 'dscacheutil -q host -a name localhost'
      [ "$status" -eq 0 ]
      case $output in
        *"ip_address: 127.0.0.1"*) ;;
        *) false ;;
      esac
      ;;
    Linux)
      # shellcheck disable=SC2016 # code runs in the shell under test
      run_lab_c 'getent passwd root >/dev/null; echo "$?"; getent passwd no-such-user-for-the-dns-lab >/dev/null; echo "$?"; getent no-such-database x >/dev/null 2>&1; echo "$?"'
      [ "$output" = "$(printf '0\n2\n1')" ]
      # one found and one missing key: the found entry is printed and the status is still 2
      # shellcheck disable=SC2016 # code runs in the shell under test
      run_lab_c 'getent passwd root no-such-user-for-the-dns-lab >"$1/out"; echo "$?"' sh "$BATS_TEST_TMPDIR"
      [ "$output" = "2" ]
      names=$(cut -d: -f1 "$BATS_TEST_TMPDIR/out")
      [ "$names" = "root" ]
      ;;
    *) false ;;
  esac
}

@test "getent hosts reads /etc/hosts through NSS; glibc -s files restricts the lookup to it, musl has no -s" {
  case $(uname -s) in
    Darwin)
      # macOS has no getent; its NSS-like front end is dscacheutil, which reads the same /etc/hosts
      # shellcheck disable=SC2016 # code runs in the shell under test
      run_lab_c 'dscacheutil -q host -a ip_address 127.0.0.1'
      [ "$status" -eq 0 ]
      case $output in
        *"name: localhost"*) ;;
        *) false ;;
      esac
      ;;
    Linux)
      # shellcheck disable=SC2016 # code runs in the shell under test
      run_lab_c 'getent hosts localhost'
      [ "$status" -eq 0 ]
      case $output in
        "127.0.0.1"*localhost* | "::1"*localhost*) ;;
        *) false ;;
      esac
      # shellcheck disable=SC2016 # code runs in the shell under test
      run_lab_c 'getent -s files hosts localhost >/dev/null 2>&1; echo "$?"'
      if [ "$output" = "0" ]; then
        # glibc: -s files limits hosts to /etc/hosts, so an absent name is a clean 2 with no DNS traffic
        # shellcheck disable=SC2016 # code runs in the shell under test
        run_lab_c 'getent -s files hosts no-such-host.invalid >/dev/null; echo "$?"'
        [ "$output" = "2" ]
        # shellcheck disable=SC2016 # code runs in the shell under test
        run_lab_c 'getent ahostsv4 localhost'
        [ "$status" -eq 0 ]
        socktypes=$(awk '{ printf "%s ", $2 }' <<<"$output")
        # one STREAM, DGRAM, RAW triple per answer, and glibc answers once per localhost line, ::1 included
        expected=
        n=$(localhost_v4_count)
        while [ "$n" -gt 0 ]; do
          expected="${expected}STREAM DGRAM RAW "
          n=$((n - 1))
        done
        [ "$socktypes" = "$expected" ]
      else
        [ "$output" = "1" ]
      fi
      ;;
    *) false ;;
  esac
}
