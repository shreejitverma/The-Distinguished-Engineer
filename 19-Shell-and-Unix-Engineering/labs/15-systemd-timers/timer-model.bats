#!/usr/bin/env bats
# Tests for timer-model.sh, the executable model of systemd timer calculation.

setup() {
  load ../lib/lab
  MODEL="$BATS_TEST_DIRNAME/timer-model.sh"
}

@test "shorthand normalizes standard systemd calendar aliases" {
  run_lab "$MODEL" shorthand daily
  [ "$status" -eq 0 ]
  [ "$output" = "*-*-* 00:00:00" ]

  run_lab "$MODEL" shorthand weekly
  [ "$status" -eq 0 ]
  [ "$output" = "Mon *-*-* 00:00:00" ]

  run_lab "$MODEL" shorthand hourly
  [ "$status" -eq 0 ]
  [ "$output" = "*-*-* *:00:00" ]

  run_lab "$MODEL" shorthand monthly
  [ "$status" -eq 0 ]
  [ "$output" = "*-*-01 00:00:00" ]
}

@test "epoch and format convert UTC civil dates and timestamps bidirectionally" {
  run_lab "$MODEL" epoch '2026-11-21 00:00:00'
  [ "$status" -eq 0 ]
  [ "$output" = "1795219200" ]

  run_lab "$MODEL" format 1795219200
  [ "$status" -eq 0 ]
  [ "$output" = "Sat 2026-11-21 00:00:00" ]
}

@test "next computes the first elapse strictly after a given epoch timestamp" {
  # 1795219200 is Sat 2026-11-21 00:00:00 UTC
  run_lab "$MODEL" next daily 1795219200
  [ "$status" -eq 0 ]
  [ "$output" = "1795305600 Sun 2026-11-22 00:00:00" ]

  # Weekday range: next Mon..Fri 09:00 after Saturday morning
  run_lab "$MODEL" next 'Mon..Fri 09:00:00' 1795219200
  [ "$status" -eq 0 ]
  [ "$output" = "1795424400 Mon 2026-11-23 09:00:00" ]
}

@test "span converts time spans to microsecond integers" {
  run_lab "$MODEL" span '1h 30min'
  [ "$status" -eq 0 ]
  [ "$output" = "5400000000" ]

  run_lab "$MODEL" span '250ms'
  [ "$status" -eq 0 ]
  [ "$output" = "250000" ]

  run_lab "$MODEL" span 'infinity'
  [ "$status" -eq 0 ]
  [ "$output" = "infinity" ]
}

@test "sleep-between executes sd-event coalescing arithmetic" {
  # Window [1s, 60s] (in usec: 1000000 to 60000000) with perturb 12345678
  run_lab "$MODEL" sleep-between 1000000 60000000 12345678
  [ "$status" -eq 0 ]
  [ "$output" = "12345678" ]

  # Window where minute alignment falls outside window, falling back to 10s alignment
  run_lab "$MODEL" sleep-between 15000000 25000000 12345678
  [ "$status" -eq 0 ]
  [ "$output" = "22345678" ]
}

@test "sleep-between falls through the 1 s and 250 ms tiers and the b fallback" {
  # Perturb 12345678: the minute candidate 12345678 and the 10 s candidate 22345678 both precede a,
  # so the 1 s tier answers: floor(24e6 / 1e6) * 1e6 + 345678 = 24345678 >= b, minus 1 s = 23345678.
  run_lab "$MODEL" sleep-between 23000000 24000000 12345678
  [ "$status" -eq 0 ]
  [ "$output" = "23345678" ]

  # The 1 s candidate 23345678 precedes a, so the 250 ms tier answers:
  # floor(23.6e6 / 250000) * 250000 + (12345678 % 250000) = 23500000 + 95678 = 23595678.
  run_lab "$MODEL" sleep-between 23400000 23600000 12345678
  [ "$status" -eq 0 ]
  [ "$output" = "23595678" ]

  # No tier fits inside [23.4 s, 23.5 s]: the result is b itself.
  run_lab "$MODEL" sleep-between 23400000 23500000 12345678
  [ "$status" -eq 0 ]
  [ "$output" = "23500000" ]
}

@test "sleep-between guard clauses: a <= 0 gives 0, a one-usec window gives a, a small b gives b" {
  run_lab "$MODEL" sleep-between 0 100 5
  [ "$status" -eq 0 ]
  [ "$output" = "0" ]

  run_lab "$MODEL" sleep-between 100 101 5
  [ "$status" -eq 0 ]
  [ "$output" = "100" ]

  # b < 60 s and the minute candidate (12345678) is >= b: the "c < MIN" early return gives b.
  run_lab "$MODEL" sleep-between 5000000 8000000 12345678
  [ "$status" -eq 0 ]
  [ "$output" = "8000000" ]
}

@test "catchup models Persistent= timer activation on startup" {
  # Case 1: No previous timestamp file exists (first start)
  run_lab "$MODEL" catchup daily none 1795220000
  [ "$status" -eq 0 ]
  [ "$output" = "stamp-created wait next=Sun 2026-11-22 00:00:00" ]

  # Case 2: Timestamp is in the future (clock skew anomaly)
  run_lab "$MODEL" catchup daily 1795300000 1795220000
  [ "$status" -eq 0 ]
  [ "$output" = "future-stamp-ignored wait next=Sun 2026-11-22 00:00:00" ]

  # Case 3: Missed elapse while system was powered down -> trigger immediate fire
  # Stamp is 2026-11-20 00:00:00 (1795132800), current time is 2026-11-21 00:13:20 (1795220000)
  run_lab "$MODEL" catchup daily 1795132800 1795220000
  [ "$status" -eq 0 ]
  [ "$output" = "fire next=Sun 2026-11-22 00:00:00" ]

  # Case 4: No missed elapse -> wait for next regular elapse
  # Stamp is 2026-11-21 00:00:00 (1795219200), current time is 2026-11-21 00:00:10 (1795219210)
  run_lab "$MODEL" catchup daily 1795219200 1795219210
  [ "$status" -eq 0 ]
  [ "$output" = "wait next=Sun 2026-11-22 00:00:00" ]
}

@test "invalid specifications exit with status 2 and diagnostic" {
  run_lab "$MODEL" next 'InvalidCalendarSpec' 1795219200
  [ "$status" -eq 2 ]

  run_lab "$MODEL" span 'invalid_span'
  [ "$status" -eq 2 ]
}
