#!/usr/bin/env bats

setup() {
  load ../lib/lab
  SCRIPT="$BATS_TEST_DIRNAME/sixty.sh"
  FX="$BATS_TEST_DIRNAME/fixtures"
  unset SIXTY_AWK SIXTY_PATH
}

# make_stubs DIR: one stub per checklist tool; each appends "name args" to DIR/../calls.log.
make_stubs() {
  local dir=$1 name
  mkdir -p "$dir"
  for name in uptime dmesg vmstat mpstat pidstat iostat free sar top; do
    cat >"$dir/$name" <<EOF
#!/bin/sh
printf '%s' '$name' >>"$BATS_TEST_TMPDIR/calls.log"
for a in "\$@"; do printf ' %s' "\$a" >>"$BATS_TEST_TMPDIR/calls.log"; done
echo >>"$BATS_TEST_TMPDIR/calls.log"
echo "out-$name"
EOF
    chmod +x "$dir/$name"
  done
}

# --- loadavg -------------------------------------------------------------------------------

@test "loadavg: splits the five /proc/loadavg fields and divides by the CPU count" {
  run_lab "$SCRIPT" loadavg "$FX/loadavg.sample" 32
  [ "$status" -eq 0 ]
  [ "$output" = "load1=30.02 load5=26.43 load15=19.02 running=34 threads=871 lastpid=66128 trend=rising per_cpu1=0.94" ]
}

@test "loadavg: trend is falling when load1 is below load15 and flat when equal" {
  printf '1.00 5.00 9.00 1/100 5\n' >"$BATS_TEST_TMPDIR/falling"
  printf '2.00 2.00 2.00 1/100 5\n' >"$BATS_TEST_TMPDIR/flat"
  run_lab "$SCRIPT" loadavg "$BATS_TEST_TMPDIR/falling"
  [ "$output" = "load1=1.00 load5=5.00 load15=9.00 running=1 threads=100 lastpid=5 trend=falling" ]
  run_lab "$SCRIPT" loadavg "$BATS_TEST_TMPDIR/flat"
  [ "$output" = "load1=2.00 load5=2.00 load15=2.00 running=1 threads=100 lastpid=5 trend=flat" ]
}

@test "loadavg: an unreadable file is a usage error, not an empty report" {
  run_lab "$SCRIPT" loadavg "$BATS_TEST_TMPDIR/absent"
  [ "$status" -eq 2 ]
  [[ $output == *"cannot read"* ]]
}

# --- ewma ----------------------------------------------------------------------------------

@test "ewma: the EXP constants derived from exp(-5/period) are the kernel's 1884, 2014, 2037" {
  run_lab "$SCRIPT" ewma 0 0
  [ "$status" -eq 0 ]
  [[ $output == "exp=1884,2014,2037 "* ]]
}

@test "ewma: 12 ticks (one minute) of constant demand 10 lift the 1-minute average to about 63 percent" {
  run_lab "$SCRIPT" ewma 12 10
  [ "$output" = "exp=1884,2014,2037 load1=6.33 load5=1.82 load15=0.63" ]
}

@test "ewma: 60 ticks (five minutes) of demand 10 leave the 15-minute average at 2.77" {
  run_lab "$SCRIPT" ewma 60 10
  [ "$output" = "exp=1884,2014,2037 load1=9.94 load5=6.35 load15=2.77" ]
}

@test "ewma: a load of 10 with no demand decays to 3.67 after one minute in the 1-minute average" {
  run_lab "$SCRIPT" ewma 12 0 10
  [ "$output" = "exp=1884,2014,2037 load1=3.67 load5=8.18 load15=9.37" ]
}

# --- vmstat --------------------------------------------------------------------------------

@test "vmstat: the first (since-boot) row is skipped, so r=34 there never counts" {
  run_lab "$SCRIPT" vmstat "$FX/vmstat.gregg" 33
  [ "$status" -eq 0 ]
  [[ $output != *"r=34"* ]]
  [[ $output == "sample=1 r=32 cpus=33 runq_saturated=no "* ]]
}

@test "vmstat: saturation needs r strictly greater than the CPU count" {
  run_lab "$SCRIPT" vmstat "$FX/vmstat.gregg" 32
  matching=$(grep -c 'runq_saturated=no' <<<"$output")
  [ "$matching" -eq 4 ]
  run_lab "$SCRIPT" vmstat "$FX/vmstat.gregg" 31
  matching=$(grep -c 'runq_saturated=yes' <<<"$output")
  [ "$matching" -eq 4 ]
}

@test "vmstat: SKIP=0 keeps the first row, as for vmstat -y" {
  run_lab "$SCRIPT" vmstat "$FX/vmstat.gregg" 33 0
  [ "${#lines[@]}" -eq 5 ]
  [[ $output == "sample=1 r=34 cpus=33 runq_saturated=yes "* ]]
}

@test "vmstat: columns are found by name, across a repeated header and an extra gu column" {
  run_lab "$SCRIPT" vmstat "$FX/vmstat.gu" 4
  [ "$status" -eq 0 ]
  [ "$output" = "sample=1 r=2 cpus=4 runq_saturated=no swapping=no blocked=0 iowait=0
sample=2 r=9 cpus=4 runq_saturated=yes swapping=yes blocked=2 iowait=30
sample=3 r=1 cpus=4 runq_saturated=no swapping=no blocked=0 iowait=0" ]
}

@test "vmstat: a missing or zero CPU count is refused" {
  run_lab "$SCRIPT" vmstat "$FX/vmstat.gregg" 0
  [ "$status" -eq 2 ]
  run_lab "$SCRIPT" vmstat "$FX/vmstat.gregg" many
  [ "$status" -eq 2 ]
}

# --- iostat and the generic table ----------------------------------------------------------

@test "iostat: current sysstat names; the first report is skipped" {
  run_lab "$SCRIPT" iostat "$FX/iostat.new"
  [ "$status" -eq 0 ]
  [ "$output" = "report=2 dev=nvme0n1 aqu_sz=7.40 util=91.00 queue_gt_1=yes util_ge_60=yes
report=2 dev=sdb aqu_sz=0.02 util=0.30 queue_gt_1=no util_ge_60=no" ]
}

@test "iostat: the 2015 names (avgqu-sz, Device:) give the same shape of verdict" {
  run_lab "$SCRIPT" iostat "$FX/iostat.old"
  [ "$output" = "report=2 dev=xvda aqu_sz=2.50 util=75.00 queue_gt_1=yes util_ge_60=yes" ]
}

@test "iostat: the thresholds are parameters, and 91 percent busy is below 95" {
  run_lab "$SCRIPT" iostat "$FX/iostat.new" 95 10
  [[ $output == *"dev=nvme0n1 aqu_sz=7.40 util=91.00 queue_gt_10=no util_ge_95=no"* ]]
}

@test "table: retrseg/s or the older retrans/s, joined with isegerr/s, excludes the NFS block" {
  run_lab "$SCRIPT" table 'retrseg/s|retrans/s,isegerr/s' "$FX/sar-etcp.new"
  [ "$output" = "report=1 row=1 key=00:17:20 retrseg/s=12.00 isegerr/s=1.00
report=2 row=2 key=00:17:21 retrseg/s=0.00 isegerr/s=0.00" ]
  run_lab "$SCRIPT" table 'retrseg/s|retrans/s,isegerr/s' "$FX/sar-etcp.2015"
  [ "$output" = "report=1 row=1 key=12:17:20 retrseg/s=0.00 isegerr/s=0.00
report=2 row=2 key=12:17:21 retrseg/s=4.00 isegerr/s=0.00
report=3 row=3 key=Average: retrseg/s=2.00 isegerr/s=0.00" ]
}

@test "table: retrans/s alone also matches the NFS client block, which is why names are joined" {
  run_lab "$SCRIPT" table 'retrans/s' "$FX/sar-etcp.new"
  [[ $output == *"key=00:17:21 retrans/s=9.00"* ]]
}

@test "table: a non-numeric cell is reported as skipped, never silently dropped" {
  printf 'r b\n1 2\nx 3\n4 5\n' >"$BATS_TEST_TMPDIR/bad"
  run_lab "$SCRIPT" table 'r,b' "$BATS_TEST_TMPDIR/bad"
  [ "$output" = "report=1 row=1 key=1 r=1 b=2
skipped report=1 key=x reason=non-numeric
report=1 row=2 key=4 r=4 b=5" ]
}

# --- meminfo and psi -----------------------------------------------------------------------

@test "meminfo: used is total minus MemAvailable, not total minus MemFree" {
  run_lab "$SCRIPT" meminfo "$FX/meminfo.sample"
  [ "$output" = "total_kb=16384000 free_kb=200000 available_kb=9000000 used_kb=7384000 avail_pct=54.9 source=MemAvailable swap_total_kb=2097148 swap_used_kb=597148" ]
}

@test "meminfo: without MemAvailable (before Linux 3.14) the fallback is MemFree" {
  run_lab "$SCRIPT" meminfo "$FX/meminfo.noavail"
  [ "$output" = "total_kb=1000000 free_kb=250000 available_kb=250000 used_kb=750000 avail_pct=25.0 source=MemFree-fallback swap_total_kb=0 swap_used_kb=0" ]
}

@test "meminfo: a MemAvailable above MemTotal (distorted in a container) is clamped to MemFree" {
  run_lab "$SCRIPT" meminfo "$FX/meminfo.lxc"
  [[ $output == *"available_kb=250000 used_kb=750000 avail_pct=25.0 source=MemFree-clamped"* ]]
}

@test "psi: some and full lines parse, and hot follows the avg10 threshold" {
  run_lab "$SCRIPT" psi "$FX/psi.cpu"
  [ "$output" = "kind=some avg10=12.34 avg60=3.21 avg300=0.50 total_us=123456 hot=yes
kind=full avg10=0.00 avg60=0.00 avg300=0.00 total_us=0 hot=no" ]
  run_lab "$SCRIPT" psi "$FX/psi.cpu" 20
  [[ $output == *"kind=some avg10=12.34 avg60=3.21 avg300=0.50 total_us=123456 hot=no"* ]]
}

@test "psi: a line that is not a pressure line fails loudly" {
  printf 'some avg10=1.00\n' >"$BATS_TEST_TMPDIR/psi"
  run_lab "$SCRIPT" psi "$BATS_TEST_TMPDIR/psi"
  [ "$status" -eq 1 ]
  [[ $output == "error: not a pressure line"* ]]
}

# --- dmesg ---------------------------------------------------------------------------------

@test "dmesg: tags oom, both hung-task spellings, SYN flooding and conntrack, and counts the rest" {
  run_lab "$SCRIPT" dmesg "$FX/dmesg.sample"
  [ "$status" -eq 0 ]
  tags=$(cut -f1 <<<"$output")
  [ "${tags//$'\n'/ } " = "oom-invoked oom-kill hung-task hung-task syn-flood conntrack-full scanned=16 matched=6 " ]
}

@test "dmesg: the last ten lines (dmesg | tail) miss every event this fixture holds" {
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c 'tail -n 10 "$1" | grep -c -E "oom-killer|Out of memory|Possible SYN|blocked|conntrack"' x "$FX/dmesg.sample"
  [ "$output" = "0" ]
  run_lab "$SCRIPT" dmesg "$FX/dmesg.sample"
  [[ $output == *"matched=6" ]]
}

# --- uptime parsing and the live load ------------------------------------------------------

@test "parse-uptime: procps, macOS and BusyBox spellings give the same three numbers" {
  run_lab "$SCRIPT" parse-uptime <<<' 23:51:26 up 21:31,  1 user,  load average: 30.02, 26.43, 19.02'
  [ "$output" = "30.02 26.43 19.02" ]
  run_lab "$SCRIPT" parse-uptime <<<'22:21  up 6 days, 23:26, 8 users, load averages: 28.89 26.43 24.75'
  [ "$output" = "28.89 26.43 24.75" ]
  run_lab "$SCRIPT" parse-uptime <<<'  1:55pm  up  2:30, load average: 0.09, 0.04, 0.00'
  [ "$output" = "0.09 0.04 0.00" ]
}

@test "parse-uptime: decimal commas and lines without load averages are rejected, not mis-split" {
  run_lab "$SCRIPT" parse-uptime <<<'up 1 day, load average: 0,15, 0,10, 0,05'
  [ "$status" -eq 1 ]
  [[ $output == *"cannot parse"* ]]
  run_lab "$SCRIPT" parse-uptime <<<'no such line'
  [ "$status" -eq 1 ]
}

@test "live: this machine reports three non-negative decimals" {
  run_lab "$SCRIPT" live
  [ "$status" -eq 0 ]
  [[ $output =~ ^[0-9]+\.[0-9]+\ [0-9]+\.[0-9]+\ [0-9]+\.[0-9]+$ ]]
}

# --- capture -------------------------------------------------------------------------------

@test "capture: runs the ten commands in order, each bounded by the sample count" {
  make_stubs "$BATS_TEST_TMPDIR/bin"
  SIXTY_PATH="$BATS_TEST_TMPDIR/bin" run_lab "$SCRIPT" capture "$BATS_TEST_TMPDIR/out" 3
  [ "$status" -eq 0 ]
  [[ $output == *"done ok=10 missing=0 failed=0" ]]
  actual=$(cat "$BATS_TEST_TMPDIR/calls.log")
  [ "$actual" = "uptime
dmesg
vmstat 1 3
mpstat -P ALL 1 3
pidstat 1 3
iostat -xz 1 3
free -m
sar -n DEV 1 3
sar -n TCP,ETCP 1 3
top -b -n 1" ]
  actual=$(cat "$BATS_TEST_TMPDIR/out/03-vmstat.out")
  [ "$actual" = "out-vmstat" ]
  actual=$(cat "$BATS_TEST_TMPDIR/out/09-sar-tcp.out")
  [ "$actual" = "out-sar" ]
}

@test "capture: the default is five samples" {
  make_stubs "$BATS_TEST_TMPDIR/bin"
  SIXTY_PATH="$BATS_TEST_TMPDIR/bin" run_lab "$SCRIPT" capture "$BATS_TEST_TMPDIR/out"
  [ "$status" -eq 0 ]
  grep -q '^vmstat 1 5$' "$BATS_TEST_TMPDIR/calls.log"
}

@test "capture: absent tools are reported as MISSING and make the run fail" {
  mkdir "$BATS_TEST_TMPDIR/empty"
  SIXTY_PATH="$BATS_TEST_TMPDIR/empty" run_lab "$SCRIPT" capture "$BATS_TEST_TMPDIR/out" 1
  [ "$status" -eq 1 ]
  matching=$(grep -c ' MISSING$' <<<"$output")
  [ "$matching" -eq 10 ]
  [[ $output == *"done ok=0 missing=10 failed=0" ]]
}

@test "capture: a failing tool keeps its status and its stderr, and the run fails" {
  make_stubs "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho "dmesg: read kernel buffer failed: Operation not permitted" >&2\nexit 1\n' >"$BATS_TEST_TMPDIR/bin/dmesg"
  SIXTY_PATH="$BATS_TEST_TMPDIR/bin" run_lab "$SCRIPT" capture "$BATS_TEST_TMPDIR/out" 1
  [ "$status" -eq 1 ]
  [[ $output == *"02 dmesg status=1 "* ]]
  [[ $output == *"done ok=9 missing=0 failed=1" ]]
  grep -q 'Operation not permitted' "$BATS_TEST_TMPDIR/out/02-dmesg.out"
}

@test "capture: a sample count of zero, text, or more than 60 runs nothing" {
  make_stubs "$BATS_TEST_TMPDIR/bin"
  for n in 0 abc 61 100 -1; do
    SIXTY_PATH="$BATS_TEST_TMPDIR/bin" run_lab "$SCRIPT" capture "$BATS_TEST_TMPDIR/out" "$n"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$BATS_TEST_TMPDIR/calls.log" ]
}

@test "pipeline: dmesg | tail reports tail's status, so a failed dmesg looks like success" {
  make_stubs "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/bin/dmesg"
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c '"$1"/dmesg | tail -n 10; echo "$?"' x "$BATS_TEST_TMPDIR/bin"
  [ "$output" = "0" ]
}

@test "pipeline: with pipefail (POSIX.1-2024) the failing stage's status wins, where the shell has it" {
  run_lab_c '/bin/sh -c "exit 3" | /bin/cat; echo "$?"'
  [ "$output" = "0" ]
  run_lab_c 'set -o pipefail'
  if [ "$status" -eq 0 ]; then
    run_lab_c 'set -o pipefail; /bin/sh -c "exit 3" | /bin/cat; echo "$?"'
    [ "$output" = "3" ]
  else
    # no pipefail in this shell: the plain pipeline result above is all it can offer
    [ "$status" -ne 0 ]
  fi
}

# --- the same answers from every installed awk ---------------------------------------------

@test "awk: every installed implementation prints byte-identical reports" {
  local a count=0
  awks=$(lab_awks)
  while IFS= read -r a; do
    count=$((count + 1))
    export SIXTY_AWK="$a"
    read -r -a words <<<"$a"
    flavor=$(lab_awk_flavor "${words[@]}")
    run_lab "$SCRIPT" ewma 12 10
    if [ "$flavor" = busybox ] && ! "${words[@]}" 'BEGIN { x = exp(0) }' 2>/dev/null; then
      # Debian's busybox is built without FEATURE_AWK_LIBM, so exp() is refused (measured, 1:1.37.0-6).
      [ "$status" -ne 0 ]
      [[ $output == *"Math support is not compiled in"* ]]
    else
      [ "$output" = "exp=1884,2014,2037 load1=6.33 load5=1.82 load15=0.63" ]
    fi
    run_lab "$SCRIPT" vmstat "$FX/vmstat.gu" 4
    [ "$output" = "sample=1 r=2 cpus=4 runq_saturated=no swapping=no blocked=0 iowait=0
sample=2 r=9 cpus=4 runq_saturated=yes swapping=yes blocked=2 iowait=30
sample=3 r=1 cpus=4 runq_saturated=no swapping=no blocked=0 iowait=0" ]
    run_lab "$SCRIPT" iostat "$FX/iostat.old"
    [ "$output" = "report=2 dev=xvda aqu_sz=2.50 util=75.00 queue_gt_1=yes util_ge_60=yes" ]
    run_lab "$SCRIPT" meminfo "$FX/meminfo.sample"
    [ "$output" = "total_kb=16384000 free_kb=200000 available_kb=9000000 used_kb=7384000 avail_pct=54.9 source=MemAvailable swap_total_kb=2097148 swap_used_kb=597148" ]
    run_lab "$SCRIPT" dmesg "$FX/dmesg.sample"
    [[ $output == *"scanned=16 matched=6" ]]
    run_lab "$SCRIPT" parse-uptime <<<'22:21  up 6 days, 23:26, 8 users, load averages: 28.89 26.43 24.75'
    [ "$output" = "28.89 26.43 24.75" ]
  done <<<"$awks"
  [ "$count" -ge 1 ]
}
