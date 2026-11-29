#!/usr/bin/env bats
# Tests for sysctl_probe.sh: the sysctl.d(5) key rule, the line format, and read-only facts about /proc/sys.
# Tests about /proc/sys expect the probe to fail with status 2 ("unknown key") where there is no procfs.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/sysctl_probe.sh"
  # The kernel decides: Linux has /proc/sys, macOS has the BSD sysctl MIB and no procfs.
  case $(uname -s) in
    Linux) KERNEL=linux ;;
    Darwin) KERNEL=darwin ;;
    *) false ;;
  esac
  UNAME_S=$(uname -s)
  UNAME_R=$(uname -r)
  UNAME_N=$(uname -n)
  UID_NOW=$(id -u)
}

# expect_probe EXPECTED MODE ARG: run the probe under the shell under test and compare the whole output.
expect_probe() {
  run_lab "$PROBE" "$2" "$3"
  [ "$status" -eq 0 ]
  [ "$output" = "$1" ]
}

# expect_unknown_oid KEY: macOS has no such Linux key in its MIB, so the reader fails the way sysctl(8) does.
expect_unknown_oid() {
  run_lab "$PROBE" value "$1"
  [ "$status" -eq 1 ]
  [ "$output" = "sysctl: unknown oid '$1'" ]
}

# expect_no_procfs MODE ARG: the probe must report an unknown key, which is what a kernel without /proc/sys gives.
expect_no_procfs() {
  run_lab "$PROBE" "$1" "$2"
  [ "$status" -eq 2 ]
  [ "$output" = "error: unknown key $2" ]
}

@test "a leading dot means dots and slashes trade places in the whole key" {
  expect_probe 'kernel/domainname' normalize 'kernel.domainname'
  expect_probe 'net/ipv4/conf/enp3s0.200/forwarding' normalize 'net.ipv4.conf.enp3s0/200.forwarding'
  expect_probe 'key/middle.part.with.dots/foo' normalize 'key.middle/part/with/dots.foo'
}

@test "a leading slash means the key is already a path and nothing is rewritten" {
  expect_probe 'kernel/domainname' normalize 'kernel/domainname'
  expect_probe 'net/ipv4/conf/enp3s0.200/forwarding' normalize 'net/ipv4/conf/enp3s0.200/forwarding'
  expect_probe 'key/middle.part.with.dots/foo' normalize 'key/middle.part.with.dots/foo'
}

@test "a key with no separator is left alone" {
  expect_probe 'hostname' normalize 'hostname'
}

@test "the dotted and slashed spellings of one key name one path" {
  run_lab "$PROBE" normalize 'net.ipv4.conf.enp3s0/200.forwarding'
  dotted=$output
  run_lab "$PROBE" normalize 'net/ipv4/conf/enp3s0.200/forwarding'
  [ "$dotted" = "$output" ]
}

@test "comments, blanks and malformed lines are classified without touching any key" {
  expect_probe 'kind=blank' parse ''
  expect_probe 'kind=blank' parse '   '
  expect_probe 'kind=comment' parse '# a comment'
  expect_probe 'kind=comment' parse '   ; indented semicolon comment'
  expect_probe 'kind=invalid' parse 'net.ipv4.ip_forward'
}

@test "spaces around the equals sign are stripped and spaces inside the value are kept" {
  expect_probe 'kind=set ignore_failure=no key=<kernel.domainname> value=<example.com>' parse 'kernel.domainname = example.com'
  expect_probe 'kind=set ignore_failure=no key=<kernel.modprobe> value=</sbin/mod probe>' parse 'kernel.modprobe = /sbin/mod probe'
  expect_probe 'kind=set ignore_failure=no key=<net.ipv4.ip_local_reserved_ports> value=<8080,9148>' parse 'net.ipv4.ip_local_reserved_ports=8080,9148'
}

@test "only the first equals sign splits the line" {
  expect_probe 'kind=set ignore_failure=no key=<kernel.core_pattern> value=<core=%e.%p>' parse 'kernel.core_pattern = core=%e.%p'
}

@test "a leading dash on an assignment ignores failure and a lone dash key excludes" {
  expect_probe 'kind=set ignore_failure=yes key=<key.that.will.not.fail> value=<value>' parse '-key.that.will.not.fail = value'
  expect_probe 'kind=exclude key=<net.ipv4.conf.all.rp_filter>' parse '-net.ipv4.conf.all.rp_filter'
}

@test "an unknown key is an error in the reader on both kernels" {
  run_lab "$PROBE" value no.such.key
  if [ "$KERNEL" = linux ]; then
    [ "$status" -eq 2 ]
    [ "$output" = "error: unknown key no.such.key" ]
  else
    [ "$status" -eq 1 ]
    [ "$output" = "sysctl: unknown oid 'no.such.key'" ]
  fi
}

@test "a sysctl file has st_size 0 yet streams its value" {
  if [ "$KERNEL" = linux ]; then
    run_lab "$PROBE" meta kernel.ngroups_max
    [ "$status" -eq 0 ]
    case $output in
      'mode=-r--r--r-- size=0 bytes='[1-9]*) ;;
      *) false ;;
    esac
  else
    expect_no_procfs meta kernel.ngroups_max
  fi
}

@test "the read-only entry is not writable and carries no execute bit" {
  if [ "$KERNEL" = linux ]; then
    run_lab "$PROBE" meta kernel/ngroups_max
    [ "$status" -eq 0 ]
    case $output in
      *' r=yes w=no x=no') ;;
      *) false ;;
    esac
  else
    expect_no_procfs meta kernel/ngroups_max
  fi
}

@test "a 0644 entry is world readable and, for a non-root user, not writable" {
  if [ "$KERNEL" = linux ]; then
    run_lab "$PROBE" meta kernel.sysctl_writes_strict
    [ "$status" -eq 0 ]
    case $output in
      'mode=-rw-r--r-- size=0 bytes='[1-9]*' r=yes w='*) ;;
      *) false ;;
    esac
    if [ "$UID_NOW" -ne 0 ]; then
      case $output in
        *' w=no x=no') ;;
        *) false ;;
      esac
    fi
  else
    expect_no_procfs meta kernel.sysctl_writes_strict
  fi
}

@test "the write-mode switch holds one of its three documented values" {
  if [ "$KERNEL" = linux ]; then
    run_lab "$PROBE" value kernel.sysctl_writes_strict
    [ "$status" -eq 0 ]
    case $output in
      -1 | 0 | 1) ;;
      *) false ;;
    esac
  else
    expect_unknown_oid kernel.sysctl_writes_strict
  fi
}

@test "an integer file ends in one newline and an array separates its elements with tabs" {
  if [ "$KERNEL" = linux ]; then
    expect_probe 'lines=1 tabs=0' shape kernel.ngroups_max
    expect_probe 'lines=1 tabs=3' shape kernel.printk
    expect_probe 'lines=1 tabs=1' shape net.ipv4.ip_local_port_range
  else
    expect_no_procfs shape kernel.printk
  fi
}

@test "uname reads the same strings as /proc/sys/kernel" {
  if [ "$KERNEL" = linux ]; then
    expect_probe "$UNAME_S" value kernel.ostype
    expect_probe "$UNAME_R" value kernel.osrelease
    expect_probe "$UNAME_N" value kernel.hostname
  else
    expect_unknown_oid kernel.ostype
  fi
}

@test "the dotted and slashed spellings read the same file" {
  if [ "$KERNEL" = linux ]; then
    run_lab "$PROBE" value net.ipv4.conf.all.forwarding
    [ "$status" -eq 0 ]
    dotted=$output
    run_lab "$PROBE" value net/ipv4/conf/all/forwarding
    [ "$status" -eq 0 ]
    [ "$dotted" = "$output" ]
    case $dotted in
      0 | 1) ;;
      *) false ;;
    esac
  else
    expect_unknown_oid net.ipv4.conf.all.forwarding
  fi
}

@test "the per-interface tree has the all, default and lo directories" {
  run_lab_c '[ -d /proc/sys/net/ipv4/conf/all ] && [ -d /proc/sys/net/ipv4/conf/default ] && [ -d /proc/sys/net/ipv4/conf/lo ]'
  if [ "$KERNEL" = linux ]; then
    [ "$status" -eq 0 ]
  else
    [ "$status" -ne 0 ]
  fi
}

@test "the BSD MIB answers through sysctl on macOS and is absent on Linux" {
  if [ "$KERNEL" = darwin ]; then
    run_lab_c '[ ! -e /proc/sys ]'
    [ "$status" -eq 0 ]
    expect_probe "$UNAME_S" value kern.ostype
    run_lab "$PROBE" value hw.ncpu
    [ "$status" -eq 0 ]
    case $output in
      '' | *[!0-9]*) false ;;
      *) [ "$output" -ge 1 ] ;;
    esac
  else
    run_lab_c '[ -d /proc/sys ]'
    [ "$status" -eq 0 ]
    expect_no_procfs value kern.ostype
  fi
}

@test "on macOS an unknown name fails unless -i is given" {
  if [ "$KERNEL" = darwin ]; then
    expect_probe 'rc=1 rc_ignore=0' unknown no.such.key
  else
    run_lab_c '[ ! -e /proc/sys/no/such/key ]'
    [ "$status" -eq 0 ]
  fi
}

@test "a strict decimal integer is accepted and zero padding, plus, hex, and junk are refused" {
  for v in 0 10 -5 4194304 18446744073709551615; do
    expect_probe ok intarg "$v"
  done
  for v in 010 08 00 +5 0x10 '' ' 5' '1 2' 12abc - --5 123456789012345678901; do
    expect_probe bad intarg "$v"
  done
}

@test "a key is safe only when no component is empty or dot-only after normalization" {
  for k in net.ipv4.ip_forward net.bridge.bridge-nf-call-iptables net.ipv4.conf.eth0.100.forwarding \
    net/ipv4/conf/eth0.100/forwarding net.ipv4.conf.eth0/100.forwarding; do
    expect_probe ok checkkey "$k"
  done
  for k in '' ../../etc/passwd net/../x net/ipv4/.. net.ipv4..ip_forward /proc/sys/vm/swappiness kernel/printk/ \
    'vm.swappiness;rm' 'a b' .hidden; do
    expect_probe bad checkkey "$k"
  done
}

@test "the shell opens a redirection before it runs the command, so a failed open means the command never runs" {
  marker="$BATS_TEST_TMPDIR/ran"
  # Control: with a target that can be opened, the external command runs and creates the marker.
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'touch "$2" > "$1/ok.out"' _ "$BATS_TEST_TMPDIR" "$marker"
  [ "$status" -eq 0 ]
  [ -e "$marker" ]
  rm -f "$marker"
  # A target in a directory that does not exist cannot be opened by any user, root included.
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'touch "$2" > "$1/missing/dir/out"' _ "$BATS_TEST_TMPDIR" "$marker"
  [ "$status" -ne 0 ]
  [ ! -e "$marker" ]
}
