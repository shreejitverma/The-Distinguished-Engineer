#!/usr/bin/env bats
# Tests for top and Load Average: the fixed-point arithmetic behind the three numbers, parsing them
# out of uptime and top headers, reading them from the host, and top's two-frame batch idiom.

setup() {
  load ../lib/lab
  DIR="$BATS_TEST_DIRNAME"
  SIM="$DIR/loadavg_sim.sh"
  PARSE="$DIR/loadavg_parse.sh"
  READ="$DIR/loadavg_read.sh"
  FRAME="$DIR/top_last_frame.sh"
  SNAP="$DIR/top_snapshot.sh"
  PROBE="$DIR/runq_probe.sh"
  FIX="$DIR/fixtures"
}

# close_enough "A1 A5 A15" "B1 B5 B15": succeed when every pair differs by at most 0.01.
# /proc/loadavg rounds to nearest, BusyBox uptime truncates, so two honest readers can differ by one step.
close_enough() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    split(a, x, " "); split(b, y, " ")
    for (i = 1; i <= 3; i++) {
      d = x[i] - y[i]
      if (d < 0) d = -d
      if (d > 0.0100001) exit 1
    }
    exit 0
  }'
}

@test "the fixed-point decay constants are the nearest integers to 2048*exp(-5/T)" {
  run_lab "$SIM" constants
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "1min 1884 1884 0.920044" ]
  [ "${lines[1]}" = "5min 2014 2014 0.983471" ]
  [ "${lines[2]}" = "15min 2037 2037 0.994460" ]
}

@test "after one minute of one runnable task the 1-minute average is 0.63, not 1.00" {
  run_lab "$SIM" sim 1 0 1 60
  [ "$status" -eq 0 ]
  [ "$output" = "proc=0.63 sysinfo=0.63 fixed=1299 exact=0.63" ]
  run_lab "$SIM" sim 1 0 1 3600
  [ "$output" = "proc=1.00 sysinfo=1.00 fixed=2048 exact=1.00" ]
}

@test "the 15-minute average rises 0.65 after 15 minutes: round-up bias, and rounding differs by reader" {
  run_lab "$SIM" sim 15 0 1 900
  [ "$status" -eq 0 ]
  # /proc/loadavg adds FIXED_1/200 before printing; sysinfo(2) and BusyBox uptime truncate
  [ "$output" = "proc=0.65 sysinfo=0.64 fixed=1328 exact=0.63" ]
}

@test "decay floors in fixed point, so the 5-minute average of a 10 to 0 drop is 3.65 not 3.68" {
  run_lab "$SIM" sim 5 10 0 300
  [ "$status" -eq 0 ]
  [ "$output" = "proc=3.65 sysinfo=3.65 fixed=7482 exact=3.68" ]
}

@test "a constant load converges exactly and an idle machine decays to exactly zero" {
  run_lab "$SIM" sim 15 0 3 7200
  [ "$output" = "proc=3.00 sysinfo=3.00 fixed=6144 exact=3.00" ]
  run_lab "$SIM" sim 15 10 0 36000
  [ "$output" = "proc=0.00 sysinfo=0.00 fixed=0 exact=0.00" ]
}

@test "the simulator rejects a bad mode, a bad argument count and a bad window with status 2" {
  run_lab "$SIM" nothing
  [ "$status" -eq 2 ]
  run_lab "$SIM" sim 1 0 1
  [ "$status" -eq 2 ]
  run_lab "$SIM" sim 7 0 1 60
  [ "$status" -eq 2 ]
  case $output in
    *"bad window"*) ;;
    *) false ;;
  esac
}

@test "the parser reads the load triple out of every known header format" {
  run_lab "$PARSE" <"$FIX/uptime-procps.txt"
  [ "$output" = "25.25 23.40 23.46" ]
  run_lab "$PARSE" <"$FIX/uptime-macos.txt"
  [ "$output" = "33.23 27.07 24.94" ]
  run_lab "$PARSE" <"$FIX/top-header-procps.txt"
  [ "$output" = "25.25 23.14 23.37" ]
  run_lab "$PARSE" <"$FIX/top-header-macos.txt"
  [ "$output" = "33.23 27.07 24.94" ]
  run_lab "$PARSE" <"$FIX/top-header-busybox.txt"
  [ "$output" = "0.50 0.30 0.20" ]
  run_lab "$PARSE" <"$FIX/proc-loadavg.txt"
  [ "$output" = "25.72 23.19 23.35" ]
}

@test "the parser stops at the first load line" {
  run_lab "$PARSE" <"$FIX/two-uptimes.txt"
  [ "$status" -eq 0 ]
  [ "$output" = "1.00 2.00 3.00" ]
}

@test "the parser exits 1 without a load line and 2 for a decimal-comma locale" {
  run_lab "$PARSE" <"$FIX/none.txt"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run_lab "$PARSE" <"$FIX/uptime-comma-locale.txt"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "loadavg_read picks /proc/loadavg, then vm.loadavg, then uptime" {
  if [ -r /proc/loadavg ]; then
    want=proc
  elif sysctl -n vm.loadavg >/dev/null 2>&1; then
    want=sysctl
  else
    want=uptime
  fi
  run_lab "$READ" source
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
  run_lab "$READ" bogus
  [ "$status" -eq 2 ]
}

@test "loadavg_read agrees with uptime within one hundredth" {
  ok=0
  for _ in 1 2 3 4 5; do
    run_lab "$READ" triple
    [ "$status" -eq 0 ]
    a=$output
    # shellcheck disable=SC2016 # $0 belongs to the shell under test
    run_lab_c 'LC_ALL=C uptime | "$0"' "$PARSE"
    [ "$status" -eq 0 ]
    b=$output
    if close_enough "$a" "$b"; then
      ok=1
      break
    fi
  done
  [ "$ok" -eq 1 ]
}

@test "top_last_frame keeps only the last frame of each top flavour" {
  run_lab "$FRAME" count <"$FIX/top-batch-procps.txt"
  [ "$output" = 2 ]
  run_lab "$FRAME" <"$FIX/top-batch-procps.txt"
  [ "${lines[0]}" = "top - 16:48:42 up  4:12,  1 user,  load average: 25.30, 23.16, 23.38" ]
  [ "${#lines[@]}" -eq 5 ]
  run_lab "$FRAME" <"$FIX/top-batch-macos.txt"
  [ "${lines[0]}" = "Processes: 1011 total, 8 running, 2 stuck, 1001 sleeping, 6497 threads" ]
  case $output in
    *"56.73%"*) false ;;
    *"49.34% user"*) ;;
    *) false ;;
  esac
  run_lab "$FRAME" count <"$FIX/top-batch-busybox.txt"
  [ "$output" = 2 ]
  run_lab "$FRAME" <"$FIX/top-batch-busybox.txt"
  [ "${lines[2]}" = "Load average: 0.55 0.31 0.20 2/100 1235" ]
  run_lab "$FRAME" bogus
  [ "$status" -eq 2 ]
}

@test "this host's top makes two frames in batch mode and its header matches the kernel's load" {
  run_lab "$SNAP" frames
  [ "$status" -eq 0 ]
  [ "$output" = 2 ]
  ok=0
  for _ in 1 2 3 4 5; do
    run_lab "$SNAP" triple
    [ "$status" -eq 0 ]
    a=$output
    run_lab "$READ" triple
    [ "$status" -eq 0 ]
    b=$output
    if close_enough "$a" "$b"; then
      ok=1
      break
    fi
  done
  [ "$ok" -eq 1 ]
  run_lab "$SNAP" bogus
  [ "$status" -eq 2 ]
}

@test "busy processes show up in the runnable count of /proc/loadavg, or the file is absent" {
  run_lab "$PROBE" 3
  [ "$status" -eq 0 ]
  if [ -r /proc/loadavg ]; then
    case $output in
      max_runnable=*) ;;
      *) false ;;
    esac
    [ "${output#max_runnable=}" -ge 4 ]
  else
    [ "$output" = unavailable ]
  fi
  run_lab "$PROBE" abc
  [ "$status" -eq 2 ]
  run_lab "$PROBE"
  [ "$status" -eq 2 ]
}
