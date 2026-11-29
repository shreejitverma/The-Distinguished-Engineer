#!/usr/bin/env bats
# Tests for the CPU list and CPU mask arithmetic that isolcpus= and /proc/irq/N/smp_affinity use.

setup() {
  load ../lib/lab
  TOOL="$BATS_TEST_DIRNAME/irqtool.sh"
}

# t SUBCOMMAND ARG...: run irqtool.sh under the shell under test.
t() {
  run_lab "$TOOL" "$@"
}

@test "expand prints the canonical list: sorted, merged, deduplicated" {
  t expand 3,8-10,11,12-13,3
  [ "$status" -eq 0 ]
  [ "$output" = "3,8-13" ]
}

@test "expand reads leading zeros as decimal, not octal" {
  t expand 08-10
  [ "$status" -eq 0 ]
  [ "$output" = "8-10" ]
  t expand 010
  [ "$output" = "10" ]
}

@test "expand of an empty list is empty and succeeds" {
  t expand ""
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "expand rejects malformed lists with status 2" {
  for bad in 3-1 1,,2 ,1 "1," a 1-a -1 1-2-3 0x3; do
    t expand "$bad"
    [ "$status" -eq 2 ]
    [[ "$output" == *"bad CPU list"* ]]
  done
}

@test "expand rejects CPU numbers above the 8191 guard without looping" {
  t expand 0-99999999
  [ "$status" -eq 2 ]
  t expand 8192
  [ "$status" -eq 2 ]
  t expand 8191
  [ "$status" -eq 0 ]
  [ "$output" = "8191" ]
}

@test "minus, inter, and union compute set arithmetic on lists" {
  t minus 0-7 2-5
  [ "$output" = "0-1,6-7" ]
  t inter 0-7 4-11
  [ "$output" = "4-7" ]
  t union 0-1 6-7
  [ "$output" = "0-1,6-7" ]
  t inter 0-1 2-3
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  t minus 2-7 0-7
  [ -z "$output" ]
}

@test "mask prints the mask the way the kernel prints it: top chunk as wide as its CPUs" {
  t mask 8 0-3
  [ "$output" = "0f" ]
  t mask 8 4-7
  [ "$output" = "f0" ]
  t mask 4 0-3
  [ "$output" = "f" ]
  t mask 32 0-31
  [ "$output" = "ffffffff" ]
  t mask 40 32-39,0
  [ "$output" = "ff,00000001" ]
  t mask 64 0-63
  [ "$output" = "ffffffff,ffffffff" ]
  t mask 33 32
  [ "$output" = "1,00000000" ]
}

@test "mask groups 128 CPUs into four 32-bit chunks" {
  t mask 128 0
  [ "$output" = "00000000,00000000,00000000,00000001" ]
  t mask 128 127
  [ "$output" = "80000000,00000000,00000000,00000000" ]
}

@test "a mask and a list are different things: CPU 2 is mask 04, and mask 2 would mean CPU 1" {
  t mask 8 2
  [ "$output" = "04" ]
  t unmask 2
  [ "$output" = "1" ]
  t unmask 04
  [ "$output" = "2" ]
}

@test "mask rejects a CPU beyond NCPUS and a bad NCPUS" {
  for args in "8 8" "8 0-8" "0 0" "08 0" "x 0" "8193 0" "8 a"; do
    # shellcheck disable=SC2086 # the two words are the two arguments
    t mask $args
    [ "$status" -eq 2 ]
  done
}

@test "unmask turns a comma-grouped mask back into a list" {
  t unmask ff,00000001
  [ "$output" = "0,32-39" ]
  t unmask 0f
  [ "$output" = "0-3" ]
  t unmask 1,00000000
  [ "$output" = "32" ]
  t unmask FF
  [ "$output" = "0-7" ]
  t unmask 00000000
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "unmask rejects a chunk wider than 32 bits and non-hex input" {
  for bad in 123456789 xyz 0x3 ,1 "1," 1,,2 ""; do
    t unmask "$bad"
    [ "$status" -eq 2 ]
    [[ "$output" == *"bad CPU mask"* ]]
  done
}

@test "mask then unmask returns the canonical list for every width" {
  for pair in "128 0" "128 31" "128 32" "128 0-63" "128 5,40,100-127" "40 39" "9 8" "1 0" "256 255,1"; do
    n=${pair%% *}
    list=${pair#* }
    t mask "$n" "$list"
    [ "$status" -eq 0 ]
    mask=$output
    t unmask "$mask"
    [ "$status" -eq 0 ]
    got=$output
    t expand "$list"
    [ "$got" = "$output" ]
  done
}
