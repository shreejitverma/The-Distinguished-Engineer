#!/usr/bin/env bats
# Tests for the kernel-module and kernel-log probes: /dev/kmsg decoding, /proc/modules parsing,
# taint decoding, the live probe, and the module system calls' unprivileged errors.

setup() {
  load ../lib/lab
  HERE="$BATS_TEST_DIRNAME"
  TMPDIR="$BATS_TEST_TMPDIR"
  export TMPDIR
}

@test "kmsg: priority splits into facility (pri >> 3) and level (pri & 7), time pads to %5d.%06d" {
  printf '30,340,5690716,-;udevd[80]: starting version 181\n' >"$BATS_TEST_TMPDIR/in"
  run_lab "$HERE/kmsg-decode.sh" "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "daemon.info [    5.690716] udevd[80]: starting version 181" ]
}

@test "kmsg: the whole fixture decodes, with continuation lines and lost-record markers" {
  run_lab "$HERE/kmsg-decode.sh" "$HERE/fixtures/kmsg.txt"
  [ "$status" -eq 0 ]
  expected="kern.debug [    0.424069] pci_root PNP0A03:00: host bridge window [io  0x0000-0x0cf7] (ignored)
    SUBSYSTEM=acpi
    DEVICE=+acpi:PNP0A03:00
-- lost 178 records --
kern.info [    5.140900] NET: Registered protocol family 10
daemon.info [    5.690716] udevd[80]: starting version 181
-- lost 4 records --
kern.warn [    5.700000] fragment one (fragment)
-- lost 4 records --
kern.err [   12.000123] usb 1-1: device descriptor read/64, error -71"
  [ "$output" = "$expected" ]
}

@test "kmsg: -l 3 hides less severe records and their continuation lines, but still counts lost records" {
  run_lab "$HERE/kmsg-decode.sh" -l 3 "$HERE/fixtures/kmsg.txt"
  [ "$status" -eq 0 ]
  expected="-- lost 178 records --
-- lost 4 records --
-- lost 4 records --
kern.err [   12.000123] usb 1-1: device descriptor read/64, error -71"
  [ "$output" = "$expected" ]
}

@test "kmsg: a userspace-injected record with facility 1 is user, not kern" {
  printf '13,1,1,-;injected\n' >"$BATS_TEST_TMPDIR/in"
  run_lab "$HERE/kmsg-decode.sh" "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "user.notice [    0.000001] injected" ]
}

@test "kmsg: text keeps its own semicolons and unknown extra header fields are ignored" {
  printf '6,1,2,-,future=1;a;b;c\n' >"$BATS_TEST_TMPDIR/in"
  run_lab "$HERE/kmsg-decode.sh" "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "kern.info [    0.000002] a;b;c" ]
}

@test "kmsg: a \\x1b escape is passed through as four characters, never expanded to ESC" {
  printf '6,1,1,-;a\\x1b[31mb\n' >"$BATS_TEST_TMPDIR/in"
  run_lab "$HERE/kmsg-decode.sh" "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = 'kern.info [    0.000001] a\x1b[31mb' ]
  esc=$(printf '\033')
  case $output in
    *"$esc"*) false ;;
    *) true ;;
  esac
}

@test "kmsg: a timestamp past a day keeps full microsecond precision (split as a string, not divided)" {
  printf '6,1,100000123456,-;late\n6,2,0,-;boot\n6,3,1000000,-;one\n' >"$BATS_TEST_TMPDIR/in"
  run_lab "$HERE/kmsg-decode.sh" "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' 'kern.info [100000.123456] late' 'kern.info [    0.000000] boot' \
    'kern.info [    1.000000] one')" ]
}

@test "kmsg: shell arithmetic on a microsecond timestamp wraps in mksh, whose integers are 32-bit" {
  # shellcheck disable=SC2016 # the arithmetic belongs to the shell under test
  run_lab_c 'echo "$((100000123456 / 1000000)) $((2147483647 + 1))"'
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    mksh) [ "$output" = "1215 -2147483648" ] ;;
    *) [ "$output" = "100000 2147483648" ] ;;
  esac
}

@test "kmsg: more than one input operand is a usage error" {
  run_lab "$HERE/kmsg-decode.sh" a b
  [ "$status" -eq 2 ]
}

@test "modules: list shows size, refcount, state and taint flags per module" {
  run_lab "$HERE/modules-parse.sh" list "$HERE/fixtures/proc-modules.txt"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "nf_conntrack size=172032 refs=2 state=Live taint=none" ]
  [ "${lines[4]}" = "nvidia size=56123392 refs=0 state=Live taint=(PO)" ]
  [ "${#lines[@]}" -eq 7 ]
}

@test "modules: users lists the modules that depend on a module, without the trailing comma" {
  run_lab "$HERE/modules-parse.sh" users "$HERE/fixtures/proc-modules.txt" nf_conntrack
  [ "$status" -eq 0 ]
  [ "$output" = "nf_nat
xt_conntrack" ]
}

@test "modules: names compare with dash equal to underscore" {
  run_lab "$HERE/modules-parse.sh" users "$HERE/fixtures/proc-modules.txt" nf-nat
  [ "$status" -eq 0 ]
  [ "$output" = "xt_nat" ]
  run_lab "$HERE/modules-parse.sh" norm 'nf-nat-ipv4'
  [ "$output" = "nf_nat_ipv4" ]
}

@test "modules: a module nothing uses has an empty user list but a refcount can still be held" {
  run_lab "$HERE/modules-parse.sh" users "$HERE/fixtures/proc-modules.txt" fuse
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run_lab "$HERE/modules-parse.sh" list "$HERE/fixtures/proc-modules.txt"
  [ "${lines[5]}" = "fuse size=163840 refs=3 state=Live taint=none" ]
}

@test "modules: [permanent] marks a module with init but no exit" {
  run_lab "$HERE/modules-parse.sh" users "$HERE/fixtures/proc-modules.txt" oldmod
  [ "$status" -eq 0 ]
  [ "$output" = "[permanent]" ]
}

@test "modules: unload-order puts every transitive user before the module" {
  run_lab "$HERE/modules-parse.sh" unload-order "$HERE/fixtures/proc-modules.txt" nf_conntrack
  [ "$status" -eq 0 ]
  [ "$output" = "xt_nat
nf_nat
xt_conntrack
nf_conntrack" ]
}

@test "modules: an unloaded module is an error" {
  run_lab "$HERE/modules-parse.sh" users "$HERE/fixtures/proc-modules.txt" nosuchmod
  [ "$status" -eq 1 ]
  run_lab "$HERE/modules-parse.sh" unload-order "$HERE/fixtures/proc-modules.txt" nosuchmod
  [ "$status" -eq 1 ]
}

@test "taint: 0 prints G and blanks" {
  run_lab "$HERE/taint-decode.sh" 0
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'Tainted: %-20s' G)" ]
}

@test "taint: 4609 is P (bit 0), W (bit 9), O (bit 12), as in the kernel documentation" {
  run_lab "$HERE/taint-decode.sh" 4609
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "$(printf 'Tainted: P%8sW%2sO%7s' '' '' '')" ]
  [ "${lines[1]}" = "0 P proprietary module" ]
  [ "${lines[2]}" = "9 W warning" ]
  [ "${lines[3]}" = "12 O out-of-tree module" ]
  [ "${#lines[@]}" -eq 4 ]
}

@test "taint: all twenty bits give the letters in kernel/panic.c order" {
  run_lab "$HERE/taint-decode.sh" 1048575
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Tainted: PFSRMBUDAWCIOELKXTNJ" ]
  [ "${#lines[@]}" -eq 21 ]
}

@test "taint: bit 19 alone is J (fwctl)" {
  run_lab "$HERE/taint-decode.sh" 524288
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "19 J fwctl debug" ]
}

@test "taint: a non-number is a usage error" {
  run_lab "$HERE/taint-decode.sh" 12x
  [ "$status" -eq 2 ]
}

@test "taint: --live decodes the running kernel where /proc/sys/kernel/tainted exists, and fails where it does not" {
  run_lab "$HERE/taint-decode.sh" --live
  if [ -r /proc/sys/kernel/tainted ]; then
    [ "$status" -eq 0 ]
    case ${lines[0]} in
      "Tainted: "*) true ;;
      *) false ;;
    esac
    # the letter field is 20 characters wide
    letters=${lines[0]#Tainted: }
    [ "${#letters}" -eq 20 ]
  else
    [ "$status" -ne 0 ]
  fi
}

@test "live: platform and module state match what the kernel exposes here" {
  run_lab "$HERE/live-probe.sh"
  [ "$status" -eq 0 ]
  platform=$(uname -s)
  if [ "$platform" = Linux ]; then
    [ "${lines[0]}" = "platform=linux" ]
    case ${lines[1]} in
      "modules_disabled=0" | "modules_disabled=1") true ;;
      *) false ;;
    esac
    case ${lines[2]} in
      "dmesg_restrict=0" | "dmesg_restrict=1") true ;;
      *) false ;;
    esac
    printk=$(tr '\t' ' ' </proc/sys/kernel/printk)
    [ "${lines[3]}" = "printk=$printk" ]
    read -r -a levels <<<"$printk"
    [ "${#levels[@]}" -eq 4 ]
    if [ ! -e /dev/kmsg ]; then
      want=absent
    elif (: </dev/kmsg) 2>/dev/null; then
      want=open-ok
    else
      want=open-denied
    fi
    [ "${lines[5]}" = "kmsg=$want" ]
    [ "${lines[7]}" = "modules_without_sysfs_dir=0" ]
  else
    [ "$output" = "platform=not-linux" ]
  fi
}

@test "syscalls: unprivileged delete_module and finit_module fail with EPERM before looking at their arguments" {
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -D_FORTIFY_SOURCE=2 -o "$BATS_TEST_TMPDIR/modctl" "$HERE/modctl.c"
  platform=$(uname -s)
  uid=$(id -u)
  if [ "$platform" != Linux ]; then
    run "$BATS_TEST_TMPDIR/modctl" delete nosuchmod
    [ "$output" = "platform=not-linux" ]
    return 0
  fi
  run "$BATS_TEST_TMPDIR/modctl" delete nosuchmod_lab
  [ "$status" -eq 0 ]
  if [ "$uid" -ne 0 ]; then
    [ "$output" = "ret=-1 errno=EPERM" ]
    run "$BATS_TEST_TMPDIR/modctl" finit
    [ "$output" = "ret=-1 errno=EPERM" ]
  else
    # root: ENOENT with CAP_SYS_MODULE and modules enabled, EPERM otherwise
    case $output in
      "ret=-1 errno=ENOENT" | "ret=-1 errno=EPERM") true ;;
      *) false ;;
    esac
    run "$BATS_TEST_TMPDIR/modctl" finit
    case $output in
      "ret=-1 errno=EBADF" | "ret=-1 errno=EPERM" | "ret=-1 errno=ENOEXEC") true ;;
      *) false ;;
    esac
  fi
}
