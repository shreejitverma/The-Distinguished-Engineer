#!/usr/bin/env bats
# shellcheck disable=SC2312 # command substitutions below build expected strings with printf and cat; a failure shows up as a mismatch
# shellcheck disable=SC2016 # run_lab_c code and bpftrace program text belong to the shell under test and to bpftrace
# shellcheck disable=SC2030,SC2031 # bats run sets status and output in the test shell; ShellCheck cannot see that
# Tests for btl, bthist and quote-probe.
# bpftrace itself is Linux-only and needs privilege, so every test that launches it drives a stub
# that records its argv and stdin: these tests prove what the shell side delivers, never that a
# kernel accepts a program. The stub lives in a directory whose name contains a space.

setup() {
  load ../lib/lab
  BTL="$BATS_TEST_DIRNAME/btl"
  BTHIST="$BATS_TEST_DIRNAME/bthist"
  PROBE="$BATS_TEST_DIRNAME/quote-probe"
  FIX="$BATS_TEST_DIRNAME/fixtures"
  mkdir -p "$BATS_TEST_TMPDIR/stub bin"
  export STUB_LOG="$BATS_TEST_TMPDIR/stub.log"
  export BPFTRACE="$BATS_TEST_TMPDIR/stub bin/bpftrace"
  export BTL_OS=Linux BTL_EUID=0
  cat >"$BPFTRACE" <<'STUB'
#!/bin/sh
printf 'call\n' >>"$STUB_LOG"
for a in "$@"; do
  printf 'arg<%s>\n' "$a" >>"$STUB_LOG"
done
if [ "${1-}" = - ]; then cat >"$STUB_LOG.stdin"; fi
if [ -n "${STUB_STDOUT_FILE-}" ]; then cat "$STUB_STDOUT_FILE"; fi
printf 'Attached 1 probe\n' >&2
exit "${STUB_EXIT:-0}"
STUB
  chmod +x "$BPFTRACE"
}

# rejects ARGS...: btl run -n ARGS must exit 64 and print no argv.
rejects() {
  run_lab "$BTL" run -n "$@"
  [ "$status" -eq 64 ] || {
    echo "not rejected (status $status): $*"
    return 1
  }
  case $output in
    *argv\[*)
      echo "argv printed for: $*"
      return 1
      ;;
    *) ;;
  esac
}

# for_each_awk CMD...: run CMD once per awk implementation installed here, with AWK set to it.
for_each_awk() {
  local cmd
  while IFS= read -r cmd; do
    case $cmd in
      *' '*)
        printf '#!/bin/sh\nexec %s "$@"\n' "$cmd" >"$BATS_TEST_TMPDIR/awk-wrapper"
        chmod +x "$BATS_TEST_TMPDIR/awk-wrapper"
        AWK="$BATS_TEST_TMPDIR/awk-wrapper"
        ;;
      *) AWK=$cmd ;;
    esac
    export AWK
    "$@" || {
      echo "failed under awk: $cmd"
      return 1
    }
  done < <(lab_awks)
}

tab() { printf '\t'; }

# ---- btl: catalog and argument vector -------------------------------------------------------

@test "list prints the seven catalogued one-liners in order" {
  run_lab "$BTL" list
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' opens syscalls readsize readlat blocksize profile sched)" ]
}

@test "show prints the tutorial's syscall-count and read-latency programs byte for byte" {
  run_lab "$BTL" show syscalls
  [ "$status" -eq 0 ]
  [ "$output" = 'tracepoint:raw_syscalls:sys_enter { @[comm] = count(); }' ]
  run_lab "$BTL" show readlat
  [ "$output" = 'kprobe:vfs_read { @start[tid] = nsecs; } kretprobe:vfs_read /@start[tid]/ { @ns[comm] = hist(nsecs - @start[tid]); delete(@start, tid); }' ]
}

@test "show keeps the bpftrace positional parameter dollar-1 literal" {
  run_lab "$BTL" show blocksize
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # $1 is bpftrace syntax
  [ "$output" = 'tracepoint:block:block_rq_issue /args.bytes > $1/ { @ = hist(args.bytes); }' ]
}

@test "show of an unknown name fails with status 64 and says which name" {
  run_lab "$BTL" show nosuch
  [ "$status" -eq 64 ]
  case $output in
    *'unknown one-liner: nosuch'*) ;;
    *) false ;;
  esac
}

@test "no arguments and an unknown subcommand both print usage with status 64" {
  run_lab "$BTL"
  [ "$status" -eq 64 ]
  case $output in
    'usage: btl '*) ;;
    *) false ;;
  esac
  run_lab "$BTL" frobnicate
  [ "$status" -eq 64 ]
  case $output in
    'usage: btl '*) ;;
    *) false ;;
  esac
}

@test "run -n prints the argv with a ten second bound by default" {
  unset BPFTRACE
  run_lab "$BTL" run -n syscalls
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'argv[0]=bpftrace' 'argv[1]=-e' 'argv[2]=tracepoint:raw_syscalls:sys_enter { @[comm] = count(); } interval:s:10 { exit(); }')" ]
}

@test "run -n -t replaces the bound" {
  run_lab "$BTL" run -n -t 5 sched
  [ "$status" -eq 0 ]
  case $output in
    *'argv[2]=tracepoint:sched:sched* { @[probe] = count(); } interval:s:5 { exit(); }') ;;
    *) false ;;
  esac
}

@test "run -n -p puts the pid in front of the program as a separate argument" {
  run_lab "$BTL" run -n -p 1234 readsize
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n '2,4p')" = "$(printf '%s\n' 'argv[1]=-p' 'argv[2]=1234' 'argv[3]=-e')" ]
}

@test "run -n -m passes the byte threshold as a positional parameter after the program" {
  run_lab "$BTL" run -n -m 4096 blocksize
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # $1 is bpftrace syntax
  [ "$output" = "$(printf '%s\n' 'argv[0]='"$BPFTRACE" 'argv[1]=-e' 'argv[2]=tracepoint:block:block_rq_issue /args.bytes > $1/ { @ = hist(args.bytes); } interval:s:10 { exit(); }' 'argv[3]=4096')" ]
}

@test "run -n -k splices a validated comm into the opens predicate" {
  run_lab "$BTL" run -n -k nginx opens
  [ "$status" -eq 0 ]
  case $output in
    *'argv[2]=tracepoint:syscalls:sys_enter_openat /comm == "nginx"/ { printf("%s %s\n", comm, str(args.filename)); } interval:s:10 { exit(); }') ;;
    *) false ;;
  esac
}

@test "every catalogued program is the one show prints, followed only by the interval bound" {
  local name
  for name in opens syscalls readsize readlat blocksize profile sched; do
    run_lab "$BTL" show "$name"
    [ "$status" -eq 0 ]
    shown=$output
    if [ "$name" = blocksize ]; then
      run_lab "$BTL" run -n -m 1 "$name"
    else
      run_lab "$BTL" run -n "$name"
    fi
    [ "$status" -eq 0 ]
    case $output in
      *"argv[2]=$shown interval:s:10 { exit(); }"*) ;;
      *)
        echo "run -n does not embed show output for $name"
        false
        ;;
    esac
    case $output in
      *--unsafe*)
        echo "--unsafe passed for $name"
        false
        ;;
      *) ;;
    esac
  done
}

@test "invalid parameters are rejected with status 64 before anything is printed or run" {
  rejects -p 0 syscalls
  rejects -p 007 syscalls
  rejects -p 12a syscalls
  rejects -p 4194304 syscalls
  rejects -p '' syscalls
  rejects -t 0 syscalls
  rejects -t 86401 syscalls
  rejects -t '' syscalls
  rejects -k 'x" || 1 == 1 || comm == "y' opens
  rejects -k -x opens
  rejects -k 1234567890123456 opens
  rejects -k nginx syscalls
  rejects -m 12 syscalls
  rejects blocksize
  rejects nosuch
}

@test "the boundary values are accepted: a 15-character comm, pid 4194303, 86400 seconds" {
  run_lab "$BTL" run -n -k abcdefghijklmno opens
  [ "$status" -eq 0 ]
  run_lab "$BTL" run -n -p 4194303 -t 86400 syscalls
  [ "$status" -eq 0 ]
}

# ---- btl: preflight and launch --------------------------------------------------------------

@test "run refuses on a kernel that is not Linux, with status 69, and never starts bpftrace" {
  BTL_OS=Darwin run_lab "$BTL" run syscalls
  [ "$status" -eq 69 ]
  case $output in
    *'bpftrace needs Linux; this is Darwin'*) ;;
    *) false ;;
  esac
  [ ! -e "$STUB_LOG" ]
}

@test "run reports a missing bpftrace with status 69" {
  BPFTRACE="$BATS_TEST_TMPDIR/absent" run_lab "$BTL" run syscalls
  [ "$status" -eq 69 ]
  case $output in
    *'absent not found; install bpftrace'*) ;;
    *) false ;;
  esac
}

@test "run execs bpftrace with the exact argv, even when the bpftrace path contains a space" {
  run_lab "$BTL" run -p 77 -t 3 readsize
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG")" = "$(printf '%s\n' call 'arg<-p>' 'arg<77>' 'arg<-e>' 'arg<tracepoint:syscalls:sys_exit_read { @bytes = hist(args.ret); } interval:s:3 { exit(); }>')" ]
  case $output in
    *'Attached 1 probe'*) ;;
    *) false ;;
  esac
}

@test "run passes bpftrace's exit status through" {
  STUB_EXIT=3 run_lab "$BTL" run syscalls
  [ "$status" -eq 3 ]
}

@test "run warns when not root but still launches, and stays quiet as root" {
  BTL_EUID=1000 run_lab "$BTL" run syscalls
  [ "$status" -eq 0 ]
  case $output in
    *'warning: not root; bpftrace needs CAP_BPF and CAP_PERFMON'*) ;;
    *) false ;;
  esac
  [ -e "$STUB_LOG" ]
  rm -f "$STUB_LOG"
  run_lab "$BTL" run syscalls
  [ "$status" -eq 0 ]
  case $output in
    *warning*) false ;;
    *) ;;
  esac
}

@test "check prints the version, then asks bpftrace for a dry run" {
  run_lab "$BTL" check
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG")" = "$(printf '%s\n' call 'arg<--version>' call 'arg<--dry-run>' 'arg<-e>' 'arg<BEGIN { }>')" ]
}

@test "check refuses on a kernel that is not Linux" {
  BTL_OS=FreeBSD run_lab "$BTL" check
  [ "$status" -eq 69 ]
  [ ! -e "$STUB_LOG" ]
}

# ---- quote-probe: how program text reaches bpftrace ---------------------------------------

@test "single quotes deliver the program and its dollar-1 untouched" {
  run_lab "$PROBE" single
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2016 # $1 is bpftrace syntax
  [ "$(cat "$STUB_LOG")" = "$(printf '%s\n' call 'arg<-e>' 'arg<tracepoint:syscalls:sys_enter_openat /pid == $1/ { printf("%s\n", str(args.filename)); }>' 'arg<1234>')" ]
}

@test "double quotes let the shell expand dollar-1 before bpftrace sees the program" {
  run_lab "$PROBE" double
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG")" = "$(printf '%s\n' call 'arg<-e>' 'arg<tracepoint:syscalls:sys_enter_openat /pid == double/ { printf("%s\n", str(args.filename)); }>' 'arg<1234>')" ]
}

@test "a here-document with a quoted delimiter delivers the program on stdin untouched (POSIX XCU 2.7.4)" {
  run_lab "$PROBE" stdin-quoted
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG")" = "$(printf '%s\n' call 'arg<->')" ]
  # shellcheck disable=SC2016 # $1 is bpftrace syntax
  [ "$(cat "$STUB_LOG.stdin")" = 'tracepoint:syscalls:sys_enter_openat /pid == $1/ { printf("%s\n", str(args.filename)); }' ]
}

@test "a here-document with an unquoted delimiter expands dollar-1 (POSIX XCU 2.7.4)" {
  run_lab "$PROBE" stdin-unquoted
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG.stdin")" = 'tracepoint:syscalls:sys_enter_openat /pid == stdin-unquoted/ { printf("%s\n", str(args.filename)); }' ]
}

@test "printf of the program keeps the backslash-n in every shell" {
  run_lab "$PROBE" printf
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_LOG.stdin")" = 'BEGIN { printf("hello\n"); }' ]
}

@test "echo of the program may turn backslash-n into a newline, which POSIX leaves implementation-defined" {
  run_lab "$PROBE" echo
  [ "$status" -eq 0 ]
  got=$(cat "$STUB_LOG.stdin")
  literal='BEGIN { printf("hello\n"); }'
  newline_form=$(printf 'BEGIN { printf("hello\n"); }')
  [ "$literal" != "$newline_form" ]
  case $(lab_shell_family) in
    dash | zsh) [ "$got" = "$newline_form" ] ;;
    zsh-sh) [ "$got" = "$literal" ] ;;
    bash | yash | busybox | posh | mksh | ksh93) [ "$got" = "$literal" ] || [ "$got" = "$newline_form" ] ;;
    *) false ;;
  esac
}

@test "quote-probe rejects an unknown mode with status 64" {
  run_lab "$PROBE" nosuch
  [ "$status" -eq 64 ]
}

@test "an unquoted probe glob is passed through unchanged, except that native zsh stops with an error" {
  mkdir -p "$BATS_TEST_TMPDIR/empty"
  run_lab_c 'cd "$1" && printf "%s\n" tracepoint:syscalls:sys_enter_*' sh "$BATS_TEST_TMPDIR/empty"
  case $(lab_shell_family) in
    zsh)
      [ "$status" -ne 0 ]
      case $output in
        *'no matches found'*) ;;
        *) false ;;
      esac
      ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$status" -eq 0 ]
      [ "$output" = 'tracepoint:syscalls:sys_enter_*' ]
      ;;
    *) false ;;
  esac
}

@test "a quoted probe glob stays literal, an unquoted one expands when a file in the directory matches" {
  mkdir -p "$BATS_TEST_TMPDIR/hit"
  : >"$BATS_TEST_TMPDIR/hit/tracepoint:syscalls:sys_enter_openat"
  run_lab_c 'cd "$1" && printf "%s\n" tracepoint:syscalls:sys_enter_*' sh "$BATS_TEST_TMPDIR/hit"
  [ "$status" -eq 0 ]
  [ "$output" = 'tracepoint:syscalls:sys_enter_openat' ]
  run_lab_c 'cd "$1" && printf "%s\n" "tracepoint:syscalls:sys_enter_*"' sh "$BATS_TEST_TMPDIR/hit"
  [ "$status" -eq 0 ]
  [ "$output" = 'tracepoint:syscalls:sys_enter_*' ]
}

# ---- bthist: reading bpftrace output ------------------------------------------------------

hist_readlat() {
  run_lab "$BTHIST" hist "$FIX/readlat.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\t' name total p50 p90 p99 max)p99_lo
@ns[snmp-pass]$(tab)374$(tab)[16k, 32k)$(tab)[64k, 128k)$(tab)[512k, 1M)$(tab)[1M, 2M)$(tab)524288" ]
}

@test "hist reads the tutorial's read-latency output: 374 samples, p99 in [512k, 1M), under every awk" {
  for_each_awk hist_readlat
}

hist_all_shapes() {
  run_lab "$BTHIST" hist "$FIX/readbytes-lhist.txt" "$FIX/blockio.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\t' name total p50 p90 p99 max)p99_lo
@bytes$(tab)115$(tab)[0, 200)$(tab)[2000,...)$(tab)[2000,...)$(tab)[2000,...)$(tab)2000
@$(tab)39$(tab)[4K, 8K)$(tab)[32K, 64K)$(tab)[128K, 256K)$(tab)[128K, 256K)$(tab)131072" ]
}

@test "hist handles lhist overflow rows, the closed first hist bucket and an anonymous map, under every awk" {
  for_each_awk hist_all_shapes
}

@test "hist reports an underflow percentile with a dash for its lower bound" {
  printf '%s\n' '@u:' '(...,0]              100 |@@@@|' '[0, 10)                1 |@|' >"$BATS_TEST_TMPDIR/under.txt"
  run_lab "$BTHIST" hist "$BATS_TEST_TMPDIR/under.txt"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 2p)" = "@u$(tab)101$(tab)(...,0]$(tab)(...,0]$(tab)(...,0]$(tab)[0, 10)$(tab)-" ]
}

@test "hist prints only the header for input with no histogram, and dashes for an all-zero one" {
  run_lab "$BTHIST" hist "$FIX/syscount.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\t' name total p50 p90 p99 max)p99_lo" ]
  printf '%s\n' '@z:' '[0, 1]                0 |    |' '[2, 4)                0 |    |' >"$BATS_TEST_TMPDIR/zero.txt"
  run_lab "$BTHIST" hist "$BATS_TEST_TMPDIR/zero.txt"
  [ "$(printf '%s\n' "$output" | sed -n 2p)" = "@z$(tab)0$(tab)-$(tab)-$(tab)-$(tab)-$(tab)-" ]
}

@test "hist reads stdin and ignores banner and warning lines mixed into the stream" {
  {
    printf '%s\n' 'Attached 2 probes' 'stdin:1:1-10: WARNING: something'
    cat "$FIX/blockio.txt"
  } >"$BATS_TEST_TMPDIR/noisy.txt"
  run_lab "$BTHIST" hist <"$BATS_TEST_TMPDIR/noisy.txt"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 2p)" = "@$(tab)39$(tab)[4K, 8K)$(tab)[32K, 64K)$(tab)[128K, 256K)$(tab)[128K, 256K)$(tab)131072" ]
}

top_syscount() {
  run_lab "$BTHIST" top 2 "$FIX/syscount.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "125$(tab)@$(tab)sshd
96$(tab)@$(tab)snmp-pass" ]
}

@test "top lists the largest rows of a counted map, under every awk" {
  for_each_awk top_syscount
}

@test "top defaults to ten rows, reads stdin, and keeps multi-key, scalar and negative maps" {
  run_lab "$BTHIST" top <"$FIX/syscount.txt"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" = 4 ]
  printf '%s\n' '@[a, b]: 7' '@c: 5' '@x: -3' '@[x: y]: 4' >"$BATS_TEST_TMPDIR/maps.txt"
  run_lab "$BTHIST" top "$BATS_TEST_TMPDIR/maps.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "7$(tab)@$(tab)a, b
5$(tab)@c$(tab)
4$(tab)@$(tab)x: y
-3$(tab)@x$(tab)" ]
}

@test "top prints nothing for a histogram-only stream" {
  run_lab "$BTHIST" top "$FIX/readlat.txt"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "bthist with no mode or an unknown mode exits 64" {
  run_lab "$BTHIST"
  [ "$status" -eq 64 ]
  run_lab "$BTHIST" nosuch
  [ "$status" -eq 64 ]
}

@test "a stub-driven pipeline gives the same summary whether the banner goes to stderr or is merged in" {
  export STUB_STDOUT_FILE="$FIX/readlat.txt"
  run_lab_c '"$1" run -t 3 readlat 2>/dev/null | "$2" hist' sh "$BTL" "$BTHIST"
  [ "$status" -eq 0 ]
  quiet=$output
  run_lab_c '"$1" run -t 3 readlat 2>&1 | "$2" hist' sh "$BTL" "$BTHIST"
  [ "$status" -eq 0 ]
  [ "$output" = "$quiet" ]
  case $quiet in
    *"@ns[snmp-pass]$(tab)374$(tab)[16k, 32k)"*) ;;
    *) false ;;
  esac
}
