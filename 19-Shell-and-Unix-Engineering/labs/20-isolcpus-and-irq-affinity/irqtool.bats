#!/usr/bin/env bats
# shellcheck disable=SC2030,SC2031 # bats runs each test in its own subshell, and AWK is exported to the tool on purpose
# Tests for irqtool.sh: boot-parameter parsing, the IRQ affinity audit and its fixes, and interrupt-count deltas.
# Every test works on a fixture tree built by fixture.sh, so it runs the same on Linux and macOS.

setup() {
  load ../lib/lab
  TOOL="$BATS_TEST_DIRNAME/irqtool.sh"
  FIXTURE="$BATS_TEST_DIRNAME/fixture.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
  ROOT="$BATS_TEST_TMPDIR/root"
}

# t SUBCOMMAND ARG...: run irqtool.sh under the shell under test.
t() {
  run_lab "$TOOL" "$@"
}

# mkroot [leaky|clean]: build a fixture tree at ROOT.
mkroot() {
  run_lab "$FIXTURE" "$ROOT" "${1:-leaky}"
  [ "$status" -eq 0 ]
}

# setcmd TEXT: replace the fixture's kernel command line.
setcmd() {
  printf '%s\n' "$1" >"$ROOT/proc/cmdline"
}

# lines TEXT...: print one argument per line, the way $output holds a multi-line result.
lines() {
  printf '%s\n' "$@"
}

# expect TEXT...: assert that $output is exactly the arguments, one per line.
expect() {
  local want
  want=$(lines "$@")
  [ "$output" = "$want" ]
}

# file_is FILE TEXT: assert that the first line of FILE is TEXT.
file_is() {
  local got
  IFS= read -r got <"$1"
  [ "$got" = "$2" ]
}

@test "fixture.sh builds both variants and rejects an unknown one" {
  mkroot leaky
  [ -f "$ROOT/proc/irq/24/smp_affinity_list" ]
  file_is "$ROOT/proc/irq/default_smp_affinity" "ff"
  rm -rf "$ROOT"
  mkroot clean
  file_is "$ROOT/proc/irq/default_smp_affinity" "03"
  run_lab "$FIXTURE" "$ROOT/other" weird
  [ "$status" -eq 2 ]
}

@test "an unknown subcommand and missing arguments print usage and exit 2" {
  t frobnicate
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage:"* ]]
  t audit
  [ "$status" -eq 2 ]
  t delta only-one
  [ "$status" -eq 2 ]
}

@test "cmdline reads the leaky fixture's boot parameters" {
  mkroot
  t cmdline "$ROOT"
  [ "$status" -eq 0 ]
  expect domain=2-7 managed_irq=2-7 nohz=2-7 rcu_nocbs=2-7 irqaffinity=none
}

@test "isolcpus with no flag means domain isolation only" {
  mkroot
  setcmd "ro isolcpus=2-7"
  t cmdline "$ROOT"
  expect domain=2-7 managed_irq=none nohz=none rcu_nocbs=none irqaffinity=none
}

@test "isolcpus=nohz alone sets the tick flag and no scheduler-domain isolation" {
  mkroot
  setcmd "ro isolcpus=nohz,2-7"
  t cmdline "$ROOT"
  expect domain=none managed_irq=none nohz=2-7 rcu_nocbs=none irqaffinity=none
}

@test "isolcpus=managed_irq alone does not isolate the scheduler domain either" {
  mkroot
  setcmd "ro isolcpus=managed_irq,7 irqaffinity=0-6 nohz_full=7"
  t cmdline "$ROOT"
  expect domain=none managed_irq=7 nohz=7 rcu_nocbs=none irqaffinity=0-6
}

@test "a flag spelled with a hyphen invalidates the whole isolcpus parameter" {
  mkroot
  setcmd "ro isolcpus=managed-irq,2-7"
  t cmdline "$ROOT"
  [ "$status" -eq 0 ]
  expect 'warn: isolcpus: invalid flag managed-irq, the whole parameter is ignored' domain=none managed_irq=none nohz=none rcu_nocbs=none irqaffinity=none
}

@test "an unknown but well-formed flag is skipped and the default domain flag applies" {
  mkroot
  setcmd "ro isolcpus=frob,2-7"
  t cmdline "$ROOT"
  expect 'info: isolcpus: skipped unknown flag frob' domain=2-7 managed_irq=none nohz=none rcu_nocbs=none irqaffinity=none
}

@test "the kernel documentation's two-parameter example gives each flag its own CPU list" {
  mkroot
  setcmd "irqaffinity=0,1 isolcpus=domain,2-7 isolcpus=managed_irq,1-3,5-7"
  t cmdline "$ROOT"
  expect domain=2-7 managed_irq=1-3,5-7 nohz=none rcu_nocbs=none irqaffinity=0-1
}

@test "repeating a flag with a different CPU list ignores the whole second parameter" {
  mkroot
  setcmd "isolcpus=domain,2-7 isolcpus=domain,managed_irq,3-7"
  t cmdline "$ROOT"
  expect 'warn: isolcpus: domain is already 2-7, so 3-7 is ignored (the same flag must name the same CPUs)' domain=2-7 managed_irq=none nohz=none rcu_nocbs=none irqaffinity=none
}

@test "nohz_full and isolcpus=nohz must name the same CPUs" {
  mkroot
  setcmd "nohz_full=2-7 isolcpus=nohz,2-7"
  t cmdline "$ROOT"
  expect domain=none managed_irq=none nohz=2-7 rcu_nocbs=none irqaffinity=none
  setcmd "nohz_full=2-7 isolcpus=nohz,3-7"
  t cmdline "$ROOT"
  [[ "$output" == "warn: isolcpus: nohz is already 2-7, so 3-7 is ignored"* ]]
  [[ "$output" == *"nohz=2-7"* ]]
}

@test "a CPU list that is out of order or uses N is not silently accepted" {
  mkroot
  setcmd "nohz_full=7-2"
  t cmdline "$ROOT"
  [[ "$output" == "warn: nohz_full: incorrect CPU range '7-2', the parameter is ignored"* ]]
  [[ "$output" == *"nohz=none"* ]]
  setcmd "isolcpus=1,2,10-20,100-2000:2/25"
  t cmdline "$ROOT"
  [[ "$output" == "info: isolcpus: CPU list '1,2,10-20,100-2000:2/25' uses the N or used/group syntax"* ]]
  [[ "$output" == *"domain=none"* ]]
}

@test "cmdline fails with status 2 when the tree has no proc/cmdline" {
  mkroot
  rm "$ROOT/proc/cmdline"
  t cmdline "$ROOT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"cannot read"* ]]
}

@test "check flags the leaky fixture because irqaffinity is not set" {
  mkroot
  t check "$ROOT"
  [ "$status" -eq 1 ]
  expect 'warn: irqaffinity= is not set: IRQs allocated after boot default to every CPU, including 2-7' 'check: 1 warning(s)'
}

@test "check passes the clean fixture" {
  mkroot clean
  t check "$ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "check: ok" ]
}

@test "check passes a command line with no isolation at all" {
  mkroot
  setcmd "BOOT_IMAGE=/vmlinuz ro quiet"
  t check "$ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "check: ok (no isolated CPUs on the command line)" ]
}

@test "check warns when only the nohz flag is set" {
  mkroot
  setcmd "isolcpus=nohz,2-7 irqaffinity=0-1"
  t check "$ROOT"
  [ "$status" -eq 1 ]
  expect 'warn: CPUs 2-7 have no domain isolation: the scheduler can still balance tasks onto them' 'warn: managed_irq does not cover CPUs 2-7: managed interrupts such as NVMe queues are not steered away from them' 'check: 2 warning(s)'
}

@test "check warns when irqaffinity includes isolated CPUs" {
  mkroot
  setcmd "isolcpus=domain,managed_irq,2-7 irqaffinity=0-3"
  t check "$ROOT"
  [ "$status" -eq 1 ]
  expect 'warn: irqaffinity=0-3 includes isolated CPUs 2-3' 'check: 1 warning(s)'
}

@test "check warns when the isolated CPUs leave no housekeeping CPU" {
  mkroot
  setcmd "isolcpus=domain,managed_irq,0-7 irqaffinity=0-1"
  t check "$ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"warn: isolated CPUs cover all 8 CPUs: the kernel falls back to the boot CPU for housekeeping"* ]]
  [[ "$output" == *"check: 2 warning(s)" ]]
}

@test "audit classifies every IRQ of the leaky fixture and exits 1" {
  mkroot
  t audit "$ROOT"
  [ "$status" -eq 1 ]
  expect \
    "audit root=$ROOT protected=2-7 source=sysfs" \
    'LEAK  default_smp_affinity=ff cpus=0-7 overlap=2-7' \
    'OK    irq 0 timer smp=0 eff=0 movable=no' \
    'LEAK  irq 24 eth0-TxRx-0 smp=0-7 eff=3 movable=yes' \
    'STUCK irq 25 nvme0q1 smp=2-3 eff=2 movable=no' \
    'OK    irq 26 nvme0q2 smp=0-7 eff=1 movable=no' \
    'WIDE  irq 27 ens5-rx-1 smp=0-7 eff=0 movable=yes' \
    'OK    irq 28 mlx5_comp1 smp=0-1 eff=1 movable=yes' \
    'summary: irqs=6 ok=3 wide=1 leak=1 stuck=1 default=leak'
}

@test "audit passes the clean fixture with exit 0" {
  mkroot clean
  t audit "$ROOT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"summary: irqs=6 ok=6 wide=0 leak=0 stuck=0 default=ok" ]]
  [[ "$output" != *LEAK* ]]
}

@test "audit decides movability from the file mode, not from who runs it" {
  mkroot
  chmod 444 "$ROOT/proc/irq/24/smp_affinity_list"
  t audit "$ROOT"
  [[ "$output" == *"STUCK irq 24 eth0-TxRx-0 smp=0-7 eff=3 movable=no"* ]]
  [[ "$output" == *"summary: irqs=6 ok=3 wide=1 leak=0 stuck=2 default=leak" ]]
}

@test "audit uses the protected list given as an argument instead of sysfs" {
  mkroot
  t audit "$ROOT" 0-1
  [ "$status" -eq 1 ]
  [[ "$output" == "audit root=$ROOT protected=0-1 source=argument"* ]]
  [[ "$output" == *"summary: irqs=6 ok=1 wide=1 leak=2 stuck=2 default=leak" ]]
}

@test "audit falls back to the boot parameters when sysfs does not list the isolated CPUs" {
  mkroot
  rm "$ROOT/sys/devices/system/cpu/isolated" "$ROOT/sys/devices/system/cpu/nohz_full"
  t audit "$ROOT"
  [[ "$output" == "audit root=$ROOT protected=2-7 source=cmdline"* ]]
  [[ "$output" == *"summary: irqs=6 ok=3 wide=1 leak=1 stuck=1 default=leak" ]]
}

@test "audit says there is nothing to audit when no CPU is isolated" {
  mkroot
  printf '\n' >"$ROOT/sys/devices/system/cpu/isolated"
  printf '\n' >"$ROOT/sys/devices/system/cpu/nohz_full"
  t audit "$ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "audit root=$ROOT protected=none: no isolated CPUs to audit" ]
}

@test "audit exits 2 on a tree without proc/irq" {
  mkroot
  rm -r "$ROOT/proc/irq"
  t audit "$ROOT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no proc/irq under $ROOT"* ]]
}

@test "plan prints the writes and changes nothing" {
  mkroot
  t plan "$ROOT"
  [ "$status" -eq 0 ]
  expect \
    "echo 03 > $ROOT/proc/irq/default_smp_affinity" \
    "echo 0-1 > $ROOT/proc/irq/24/smp_affinity_list" \
    '# STUCK irq 25 nvme0q1 is not writable from user space: use isolcpus=managed_irq or change the device queue count' \
    "echo 0-1 > $ROOT/proc/irq/27/smp_affinity_list" \
    '# plan: protected=2-7 leak=1 wide=1 stuck=1'
  file_is "$ROOT/proc/irq/24/smp_affinity_list" "0-7"
  file_is "$ROOT/proc/irq/default_smp_affinity" "ff"
}

@test "plan sizes the default mask from the CPU count: 40 CPUs print as 00,00000003" {
  mkroot
  printf '0-39\n' >"$ROOT/sys/devices/system/cpu/possible"
  printf '0-39\n' >"$ROOT/sys/devices/system/cpu/online"
  printf '2-39\n' >"$ROOT/sys/devices/system/cpu/isolated"
  printf '2-39\n' >"$ROOT/sys/devices/system/cpu/nohz_full"
  printf 'ff,ffffffff\n' >"$ROOT/proc/irq/default_smp_affinity"
  t plan "$ROOT"
  [[ "$output" == "echo 00,00000003 > $ROOT/proc/irq/default_smp_affinity"* ]]
}

@test "apply rewrites the movable IRQs and the default mask and leaves the managed one alone" {
  mkroot
  t apply "$ROOT"
  [ "$status" -eq 0 ]
  expect \
    'wrote default_smp_affinity=03' \
    'wrote irq 24 eth0-TxRx-0 smp_affinity_list=0-1' \
    '# STUCK irq 25 nvme0q1 is not writable from user space: use isolcpus=managed_irq or change the device queue count' \
    'wrote irq 27 ens5-rx-1 smp_affinity_list=0-1' \
    'apply: wrote=3 failed=0 stuck=1'
  file_is "$ROOT/proc/irq/default_smp_affinity" "03"
  file_is "$ROOT/proc/irq/24/smp_affinity_list" "0-1"
  file_is "$ROOT/proc/irq/27/smp_affinity_list" "0-1"
  file_is "$ROOT/proc/irq/25/smp_affinity_list" "2-3"
  file_is "$ROOT/proc/irq/0/smp_affinity_list" "0"
}

@test "apply is idempotent: a second run writes nothing" {
  mkroot
  t apply "$ROOT"
  t apply "$ROOT"
  [ "$status" -eq 0 ]
  expect '# STUCK irq 25 nvme0q1 is not writable from user space: use isolcpus=managed_irq or change the device queue count' 'apply: wrote=0 failed=0 stuck=1'
}

@test "delta lists the interrupt counts that grew on the isolated CPUs, largest first" {
  mkroot
  t delta "$ROOT/proc/interrupts" "$ROOT/proc/interrupts.after" 2-7
  [ "$status" -eq 1 ]
  expect \
    'delta on CPUs 2-7 between snapshots:' \
    '    200 24: eth0-TxRx-0' \
    '     60 LOC: Local_timer_interrupts' \
    '     50 25: nvme0q1' \
    '      4 RES: Rescheduling_interrupts' \
    '      3 TLB: TLB_shootdowns' \
    'total 317'
}

@test "delta counts only the CPUs it is given" {
  mkroot
  t delta "$ROOT/proc/interrupts" "$ROOT/proc/interrupts.after" 0-1
  [ "$status" -eq 1 ]
  expect \
    'delta on CPUs 0-1 between snapshots:' \
    '   1000 LOC: Local_timer_interrupts' \
    '    550 24: eth0-TxRx-0' \
    '    300 27: ens5-rx-1' \
    '    100 26: nvme0q2' \
    '     50 28: mlx5_comp1' \
    '     20 RES: Rescheduling_interrupts' \
    '     10 CAL: Function_call_interrupts' \
    '      4 TLB: TLB_shootdowns' \
    'total 2034'
}

@test "delta of a snapshot against itself is quiet and exits 0" {
  mkroot
  t delta "$ROOT/proc/interrupts" "$ROOT/proc/interrupts" 2-7
  [ "$status" -eq 0 ]
  expect 'delta on CPUs 2-7 between snapshots:' 'total 0'
}

@test "delta rejects a malformed CPU list and an unreadable snapshot" {
  mkroot
  t delta "$ROOT/proc/interrupts" "$ROOT/proc/interrupts.after" 9-1
  [ "$status" -eq 2 ]
  t delta "$ROOT/proc/interrupts" "$ROOT/proc/nope" 2-7
  [ "$status" -eq 2 ]
}

@test "delta prints the same result under every awk implementation installed" {
  mkroot
  want=$(lines \
    'delta on CPUs 2-7 between snapshots:' \
    '    200 24: eth0-TxRx-0' \
    '     60 LOC: Local_timer_interrupts' \
    '     50 25: nvme0q1' \
    '      4 RES: Rescheduling_interrupts' \
    '      3 TLB: TLB_shootdowns' \
    'total 317')
  seen=0
  awks=$(lab_awks)
  while IFS= read -r impl; do
    [ -n "$impl" ] || continue
    export AWK="$impl"
    t delta "$ROOT/proc/interrupts" "$ROOT/proc/interrupts.after" 2-7
    unset AWK
    [ "$status" -eq 1 ]
    [ "$output" = "$want" ]
    seen=$((seen + 1))
  done <<EOF
$awks
EOF
  [ "$seen" -ge 1 ]
}

@test "the audit also names IRQs through every awk implementation installed" {
  mkroot
  seen=0
  awks=$(lab_awks)
  while IFS= read -r impl; do
    [ -n "$impl" ] || continue
    export AWK="$impl"
    t audit "$ROOT"
    unset AWK
    [[ "$output" == *"LEAK  irq 24 eth0-TxRx-0 smp=0-7 eff=3 movable=yes"* ]]
    seen=$((seen + 1))
  done <<EOF
$awks
EOF
  [ "$seen" -ge 1 ]
}

@test "against the live system the audit reads /proc/irq on Linux and reports its absence elsewhere" {
  t audit /
  if [ -d /proc/irq ]; then
    [ "$status" -le 1 ]
    [[ "$output" == "audit root=/ protected="* ]]
  else
    [ "$status" -eq 2 ]
    [[ "$output" == *"no proc/irq under /"* ]]
  fi
}

@test "against the live system cmdline parses /proc/cmdline when it exists" {
  t cmdline /
  if [ -r /proc/cmdline ]; then
    [ "$status" -eq 0 ]
    [[ "$output" == *"irqaffinity="* ]]
  else
    [ "$status" -eq 2 ]
  fi
}
