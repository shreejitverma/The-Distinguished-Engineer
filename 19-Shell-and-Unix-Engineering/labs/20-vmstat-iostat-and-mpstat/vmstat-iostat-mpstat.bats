#!/usr/bin/env bats
# Tests for kstat.sh: the vmstat, mpstat and iostat arithmetic recomputed from hand-made counter snapshots.
# Every expected number below was worked out by hand from fixture.sh; none is copied from the script's own output.

setup() {
  load ../lib/lab
  LAB=$BATS_TEST_DIRNAME
  KSTAT=$LAB/kstat.sh
  FX=$BATS_TEST_TMPDIR/fx
  run_lab "$LAB/fixture.sh" "$FX"
  [ "$status" -eq 0 ]
}

# norm: put the output with runs of spaces collapsed in $normed, so column padding is not part of the claim
norm() {
  normed=$(printf '%s\n' "$output" | sed 's/  */ /g;s/^ //')
}

@test "vmstat sample line: rates round half up over the nominal delay and cpu columns follow procps" {
  run_lab "$KSTAT" vmstat "$FX/prev" "$FX/curr" 10
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = "r b swpd free buff cache si so bi bo in cs us sy id wa st gu" ]
  # r is procs_running 5 minus vmstat itself; cache is Cached + SReclaimable; cs is (12345 + 5) / 10
  [ "${lines[1]}" = "4 2 500000 2000000 100000 5400000 8 1 3 30 450 1235 23 10 55 3 5 5" ]
}

@test "vmstat percentages are rounded one by one, so the six columns can sum to 101" {
  run_lab "$KSTAT" vmstat "$FX/prev" "$FX/curr" 10
  [ "$status" -eq 0 ]
  sum=$(printf '%s\n' "${lines[1]}" | awk '{ print $13 + $14 + $15 + $16 + $17 + $18 }')
  [ "$sum" -eq 101 ]
}

@test "vmstat since boot divides by uptime and truncates, and its percentages can sum to 99" {
  run_lab "$KSTAT" vmstat - "$FX/curr" 1
  [ "$status" -eq 0 ]
  # bi is 1025 / 5010 -> 0, in is 5004500 / 5010 = 998.9 -> 998 (a sample line would round to 999)
  [ "${lines[1]}" = "4 2 500000 2000000 100000 5400000 0 0 0 1 998 1998 28 10 58 3 0 0" ]
  sum=$(printf '%s\n' "${lines[1]}" | awk '{ print $13 + $14 + $15 + $16 + $17 + $18 }')
  [ "$sum" -eq 99 ]
}

@test "vmstat us excludes guest time but includes nice, so it is not iostat user" {
  run_lab "$KSTAT" vmstat "$FX/prev" "$FX/curr" 10
  vm_us=$(printf '%s\n' "${lines[1]}" | awk '{ print $13 }')
  run_lab "$KSTAT" mpstat "$FX/prev" "$FX/curr"
  norm
  mp=$(printf '%s\n' "$normed" | awk '$1 == "all" { print $2, $3, $9 }')
  [ "$mp" = "20.00 2.50 5.00" ]
  # us = round half up of (usr + nice) = round(22.5)
  [ "$vm_us" -eq 23 ]
}

@test "vmstat rejects a delay that is not a positive integer" {
  run_lab "$KSTAT" vmstat "$FX/prev" "$FX/curr" 0
  [ "$status" -eq 64 ]
  case $output in *"positive integer"*) ;; *) false ;; esac
  run_lab "$KSTAT" vmstat "$FX/prev" "$FX/curr" 1.5
  [ "$status" -eq 64 ]
}

@test "mpstat all is the sum of the per-CPU counters and usr excludes guest" {
  run_lab "$KSTAT" mpstat "$FX/prev" "$FX/curr"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  expected=$(printf '%s\n' \
    'CPU %usr %nice %sys %iowait %irq %soft %steal %guest %gnice %idle' \
    'all 20.00 2.50 7.50 2.50 0.50 2.00 5.00 5.00 0.00 55.00' \
    '0 30.00 0.00 10.00 5.00 1.00 4.00 0.00 10.00 0.00 40.00' \
    '1 10.00 5.00 5.00 0.00 0.00 0.00 10.00 0.00 0.00 70.00')
  norm
  [ "$normed" = "$expected" ]
}

@test "mpstat rows add up to 100 percent because guest is carved out of usr" {
  run_lab "$KSTAT" mpstat "$FX/prev" "$FX/curr"
  [ "$status" -eq 0 ]
  bad=$(printf '%s\n' "$output" | awk 'NR > 1 { s = 0; for (i = 2; i <= 11; i++) s += $i; if (s < 99.99 || s > 100.01) print $1 }')
  [ -z "$bad" ]
}

@test "mpstat prints a tickless CPU as 100 percent idle instead of dividing by zero" {
  mkdir "$BATS_TEST_TMPDIR/tick"
  printf 'cpu  10 0 0 90 0 0 0 0 0 0\ncpu0 10 0 0 90 0 0 0 0 0 0\n' >"$BATS_TEST_TMPDIR/tick/stat"
  run_lab "$KSTAT" mpstat "$BATS_TEST_TMPDIR/tick" "$BATS_TEST_TMPDIR/tick"
  [ "$status" -eq 0 ]
  norm
  third=$(printf '%s\n' "$normed" | sed -n 3p)
  [ "$third" = "0 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 100.00" ]
}

@test "iostat avg-cpu counts guest inside user and folds irq and softirq into system" {
  run_lab "$KSTAT" iostat-cpu "$FX/prev" "$FX/curr"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "%user %nice %system %iowait %steal %idle" ]
  [ "${lines[1]}" = "25.00 2.50 10.00 2.50 5.00 55.00" ]
}

@test "the same window gives iostat user 25, mpstat usr 20 and vmstat us 23 because the tools define user differently" {
  run_lab "$KSTAT" iostat-cpu "$FX/prev" "$FX/curr"
  io_user=$(printf '%s\n' "${lines[1]}" | awk '{ print $1 }')
  run_lab "$KSTAT" mpstat "$FX/prev" "$FX/curr"
  norm
  mp_usr=$(printf '%s\n' "$normed" | awk '$1 == "all" { print $2 }')
  mp_guest=$(printf '%s\n' "$normed" | awk '$1 == "all" { print $9 }')
  [ "$io_user" = "25.00" ]
  [ "$mp_usr" = "20.00" ]
  # iostat user is mpstat usr plus guest
  same=$(awk -v a="$io_user" -v b="$mp_usr" -v g="$mp_guest" 'BEGIN { print (a == b + g) ? "yes" : "no" }')
  [ "$same" = yes ]
}

@test "iostat -x sda over 10 seconds: rates, merges, await, request size, queue and util" {
  run_lab "$KSTAT" iostat "$FX/prev" "$FX/curr" sda
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Device r/s rkB/s rrqm/s %rrqm r_await rareq-sz w/s wkB/s wrqm/s %wrqm w_await wareq-sz await areq-sz aqu-sz %util" ]
  [ "${lines[1]}" = "sda 20.00 800.00 5.00 20.00 5.00 40.00 40.00 400.00 10.00 20.00 20.00 10.00 15.00 20.00 0.90 40.00" ]
}

@test "iostat aqu-sz equals r/s * r_await + w/s * w_await (Little's law) for both devices" {
  for dev in sda nvme0n1; do
    run_lab "$KSTAT" iostat "$FX/prev" "$FX/curr" "$dev"
    [ "$status" -eq 0 ]
    row=${lines[1]}
    aqu=$(printf '%s\n' "$row" | awk '{ print $16 }')
    little=$(printf '%s\n' "$row" | awk '{ printf "%.2f\n", ($2 * $6 + $8 * $12) / 1000 }')
    [ "$aqu" = "$little" ]
  done
}

@test "iostat util is 100 for an NVMe device holding 8 requests in flight, so it cannot show saturation" {
  run_lab "$KSTAT" iostat "$FX/prev" "$FX/curr" nvme0n1
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "nvme0n1 10000.00 40000.00 0.00 0.00 0.80 4.00 0.00 0.00 0.00 0.00 0.00 0.00 0.80 4.00 8.00 100.00" ]
}

@test "iostat since boot averages the burst away: util 0.20 where the 10 second window said 40.00" {
  run_lab "$KSTAT" iostat - "$FX/curr" sda
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "sda 0.24 9.58 0.03 11.11 5.00 40.00 0.48 16.77 0.10 17.24 11.67 35.00 9.44 36.67 0.01 0.20" ]
}

@test "iostat treats counters that went backwards as zero activity, never a negative number" {
  run_lab "$KSTAT" iostat "$FX/prev" "$FX/reset" sda
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "sda 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00 0.00" ]
  case $output in *-[0-9]*) false ;; *) ;; esac
}

@test "iostat reads an 11-statistic diskstats line the same as the full 17-statistic line" {
  run_lab "$KSTAT" iostat "$FX/prev" "$FX/old" sda
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "sda 20.00 800.00 5.00 20.00 5.00 40.00 40.00 400.00 10.00 20.00 20.00 10.00 15.00 20.00 0.90 40.00" ]
}

@test "iostat on an unknown device fails with status 2 and names the device" {
  run_lab "$KSTAT" iostat "$FX/prev" "$FX/curr" sdz
  [ "$status" -eq 2 ]
  case $output in *"no device sdz"*) ;; *) false ;; esac
}

@test "a missing snapshot file is an error naming the file, not an all-zero report" {
  rm "$FX/curr/stat"
  run_lab "$KSTAT" vmstat "$FX/prev" "$FX/curr" 10
  [ "$status" -eq 2 ]
  case $output in *"curr/stat"*) ;; *) false ;; esac
}

@test "an unknown mode prints the usage and exits 64" {
  run_lab "$KSTAT" bogus
  [ "$status" -eq 64 ]
  case $output in *"usage: kstat.sh"*) ;; *) false ;; esac
}

@test "on Linux a live snapshot pair gives a vmstat line of 18 numbers whose cpu columns sum to about 100" {
  if [ -r /proc/diskstats ] && [ -r /proc/stat ]; then
    run_lab "$KSTAT" snap "$BATS_TEST_TMPDIR/a"
    [ "$status" -eq 0 ]
    /bin/sleep 1
    run_lab "$KSTAT" snap "$BATS_TEST_TMPDIR/b"
    [ "$status" -eq 0 ]
    run_lab "$KSTAT" vmstat "$BATS_TEST_TMPDIR/a" "$BATS_TEST_TMPDIR/b" 1
    [ "$status" -eq 0 ]
    fields=$(printf '%s\n' "${lines[1]}" | awk '{ print NF }')
    [ "$fields" -eq 18 ]
    sum=$(printf '%s\n' "${lines[1]}" | awk '{ print $13 + $14 + $15 + $16 + $17 + $18 }')
    [ "$sum" -ge 97 ]
    [ "$sum" -le 103 ]
    cpus=$(awk '/^cpu[0-9]/ { n++ } END { print n + 0 }' "$BATS_TEST_TMPDIR/b/stat")
    run_lab "$KSTAT" mpstat "$BATS_TEST_TMPDIR/a" "$BATS_TEST_TMPDIR/b"
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq $((cpus + 2)) ]
  else
    run_lab "$KSTAT" snap "$BATS_TEST_TMPDIR/a"
    [ "$status" -eq 3 ]
    [ ! -e "$BATS_TEST_TMPDIR/a" ]
  fi
}

@test "the kernel files kstat reads have the shape the note relies on (Linux) or the BSD tools differ (macOS)" {
  case $(uname -s) in
    Linux)
      # /proc/stat: the aggregate cpu line carries at least user nice system idle (4 counters); diskstats lines have 14 or more columns
      first=$(awk 'NR == 1 { print $1, (NF >= 5) ? "ok" : "short" }' /proc/stat)
      [ "$first" = "cpu ok" ]
      short=$(awk 'NF < 14 { n++ } END { print n + 0 }' /proc/diskstats)
      [ "$short" -eq 0 ]
      ;;
    Darwin)
      # macOS has no vmstat or mpstat, and its iostat takes -w and -c and prints KB/t, tps, MB/s
      run_lab_c 'command -v vmstat'
      [ "$status" -ne 0 ]
      run_lab_c 'command -v mpstat'
      [ "$status" -ne 0 ]
      run_lab_c 'iostat -w 1 -c 2'
      [ "$status" -eq 0 ]
      [ "${#lines[@]}" -eq 4 ]
      case ${lines[1]} in *KB/t*tps*MB/s*) ;; *) false ;; esac
      ;;
    *) false ;;
  esac
}
