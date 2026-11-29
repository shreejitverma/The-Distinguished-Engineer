#!/usr/bin/env bats
# Tests for cgtool.sh, the read-side model of the cgroup v2 file formats and structural rules.
# Fixtures are built under BATS_TEST_TMPDIR from the formats in the kernel's cgroup-v2.rst; nothing here writes to a real cgroup.

setup() {
  load ../lib/lab
  CG="$BATS_TEST_DIRNAME/cgtool.sh"
}

# put FILE CONTENT: create FILE (and its directory) holding CONTENT followed by a newline, or empty when CONTENT is empty.
put() {
  mkdir -p "${1%/*}"
  if [ -n "$2" ]; then
    printf '%s\n' "$2" >"$1"
  else
    : >"$1"
  fi
}

# --- /proc/PID/cgroup ---------------------------------------------------------------------------

@test "self-path reads the 0:: entry of a v2-only file" {
  printf '0::/user.slice/session-3.scope\n' >"$BATS_TEST_TMPDIR/cg"
  run_lab "$CG" self-path "$BATS_TEST_TMPDIR/cg"
  [ "$status" -eq 0 ]
  [ "$output" = "path=/user.slice/session-3.scope deleted=no v1lines=0" ]
}

@test "self-path finds the v2 entry in a hybrid file and counts the v1 lines" {
  printf '12:cpu,cpuacct:/a\n3:memory:/a\n0::/b\n' >"$BATS_TEST_TMPDIR/cg"
  run_lab "$CG" self-path "$BATS_TEST_TMPDIR/cg"
  [ "$output" = "path=/b deleted=no v1lines=2" ]
}

@test "self-path reports none when there is no v2 entry" {
  printf '12:cpu,cpuacct:/a\n' >"$BATS_TEST_TMPDIR/cg"
  run_lab "$CG" self-path "$BATS_TEST_TMPDIR/cg"
  [ "$output" = "path=none deleted=no v1lines=1" ]
}

@test "self-path keeps colons inside the path and strips the deleted marker" {
  printf '0::/a:b/c (deleted)\n' >"$BATS_TEST_TMPDIR/cg"
  run_lab "$CG" self-path "$BATS_TEST_TMPDIR/cg"
  [ "$output" = "path=/a:b/c deleted=yes v1lines=0" ]
}

@test "self-path accepts a last line with no newline" {
  printf '0::/x' >"$BATS_TEST_TMPDIR/cg"
  run_lab "$CG" self-path "$BATS_TEST_TMPDIR/cg"
  [ "$output" = "path=/x deleted=no v1lines=0" ]
}

# --- keyed files --------------------------------------------------------------------------------

@test "flat-get looks keys up by name, not by position or prefix" {
  put "$BATS_TEST_TMPDIR/events" 'low 0
high 3
max 12
oom 2
oom_kill 5
oom_group_kill 7'
  run_lab "$CG" flat-get "$BATS_TEST_TMPDIR/events" oom
  [ "$output" = 2 ]
  run_lab "$CG" flat-get "$BATS_TEST_TMPDIR/events" oom_kill
  [ "$output" = 5 ]
  run_lab "$CG" flat-get "$BATS_TEST_TMPDIR/events" oom_group_kill
  [ "$output" = 7 ]
}

@test "flat-get survives a new key appearing in the middle of the file" {
  put "$BATS_TEST_TMPDIR/events" 'low 0
high 3
new_counter 99
max 12
oom 2
oom_kill 5'
  run_lab "$CG" flat-get "$BATS_TEST_TMPDIR/events" oom_kill
  [ "$output" = 5 ]
}

@test "flat-get fails with status 1 on a missing key" {
  put "$BATS_TEST_TMPDIR/events" 'populated 1
frozen 0'
  run_lab "$CG" flat-get "$BATS_TEST_TMPDIR/events" nope
  [ "$status" -eq 1 ]
  [[ $output == *"no key nope"* ]]
}

@test "nested-get picks the device line and the sub key from io.stat" {
  put "$BATS_TEST_TMPDIR/io.stat" '8:16 rbytes=1459200 wbytes=314773504 rios=192 wios=353 dbytes=0 dios=0
8:0 rbytes=90430464 wbytes=299008000 rios=8950 wios=1252 dbytes=50331648 dios=3021'
  run_lab "$CG" nested-get "$BATS_TEST_TMPDIR/io.stat" 8:0 wbytes
  [ "$output" = 299008000 ]
  run_lab "$CG" nested-get "$BATS_TEST_TMPDIR/io.stat" 8:16 wbytes
  [ "$output" = 314773504 ]
  run_lab "$CG" nested-get "$BATS_TEST_TMPDIR/io.stat" 8:16 dios
  [ "$output" = 0 ]
}

@test "nested-get reads the some and full lines of a pressure file" {
  put "$BATS_TEST_TMPDIR/memory.pressure" 'some avg10=0.00 avg60=1.23 avg300=4.56 total=789
full avg10=0.10 avg60=0.20 avg300=0.30 total=4242'
  run_lab "$CG" nested-get "$BATS_TEST_TMPDIR/memory.pressure" some avg60
  [ "$output" = 1.23 ]
  run_lab "$CG" nested-get "$BATS_TEST_TMPDIR/memory.pressure" full total
  [ "$output" = 4242 ]
}

@test "nested-get fails with status 1 when the device or the sub key is missing" {
  put "$BATS_TEST_TMPDIR/io.stat" '8:0 rbytes=1 wbytes=2'
  run_lab "$CG" nested-get "$BATS_TEST_TMPDIR/io.stat" 8:16 rbytes
  [ "$status" -eq 1 ]
  run_lab "$CG" nested-get "$BATS_TEST_TMPDIR/io.stat" 8:0 bytes
  [ "$status" -eq 1 ]
}

# --- cpu.max ------------------------------------------------------------------------------------

@test "cpu-max decodes quota and period into cores" {
  put "$BATS_TEST_TMPDIR/cpu.max" '150000 100000'
  run_lab "$CG" cpu-max "$BATS_TEST_TMPDIR/cpu.max"
  [ "$status" -eq 0 ]
  [ "$output" = "quota=150000 period=100000 cores=1.50" ]
  put "$BATS_TEST_TMPDIR/cpu.max" '1000 100000'
  run_lab "$CG" cpu-max "$BATS_TEST_TMPDIR/cpu.max"
  [ "$output" = "quota=1000 period=100000 cores=0.01" ]
  put "$BATS_TEST_TMPDIR/cpu.max" '200000 50000'
  run_lab "$CG" cpu-max "$BATS_TEST_TMPDIR/cpu.max"
  [ "$output" = "quota=200000 period=50000 cores=4.00" ]
}

@test "cpu-max reads the default file as unlimited" {
  put "$BATS_TEST_TMPDIR/cpu.max" 'max 100000'
  run_lab "$CG" cpu-max "$BATS_TEST_TMPDIR/cpu.max"
  [ "$output" = "quota=max period=100000 cores=unlimited" ]
}

@test "cpu-max rejects a malformed file with status 2" {
  put "$BATS_TEST_TMPDIR/cpu.max" 'abc 100000'
  run_lab "$CG" cpu-max "$BATS_TEST_TMPDIR/cpu.max"
  [ "$status" -eq 2 ]
  put "$BATS_TEST_TMPDIR/cpu.max" '50000 0'
  run_lab "$CG" cpu-max "$BATS_TEST_TMPDIR/cpu.max"
  [ "$status" -eq 2 ]
}

# --- paths, namespaces and delegation -------------------------------------------------------------

@test "view shows a cgroup namespace's path relative to the namespace root" {
  run_lab "$CG" view /batchjobs/container_id1/sub_cgrp_1 /batchjobs/container_id1
  [ "$output" = /sub_cgrp_1 ]
  run_lab "$CG" view /batchjobs/container_id1 /batchjobs/container_id1
  [ "$output" = / ]
  run_lab "$CG" view /batchjobs/container_id1/sub_cgrp_1 /
  [ "$output" = /batchjobs/container_id1/sub_cgrp_1 ]
}

@test "view climbs with dot-dot components from a sibling namespace, as kernfs does" {
  run_lab "$CG" view /batchjobs/container_id1/sub_cgrp_1 /batchjobs/container_id2
  [ "$output" = /../container_id1/sub_cgrp_1 ]
  # the three examples in the kernfs_path_from_node_locked comment
  run_lab "$CG" view /n1/n2/n3/n4/n5 /n1/n2/n3
  [ "$output" = /n4/n5 ]
  run_lab "$CG" view /n1/n2/n5 /n1/n2/n3/n4
  [ "$output" = /../../n5 ]
  run_lab "$CG" view /n1/n2/n3 /n1/n2/n3/n4/n5
  [ "$output" = /../.. ]
}

@test "view does not treat a name that merely shares a prefix as an ancestor" {
  run_lab "$CG" view /a/bcd /a/bc
  [ "$output" = /../bcd ]
}

@test "common-ancestor finds the nearest shared ancestor and can return an endpoint" {
  run_lab "$CG" common-ancestor /C0/C00 /C1/C10
  [ "$output" = / ]
  run_lab "$CG" common-ancestor /C0/C00 /C0/C01
  [ "$output" = /C0 ]
  run_lab "$CG" common-ancestor /C0 /C0/C00
  [ "$output" = /C0 ]
  run_lab "$CG" common-ancestor /C0/C00 /C0
  [ "$output" = /C0 ]
  run_lab "$CG" common-ancestor /a/bc /a/bcd
  [ "$output" = /a ]
  run_lab "$CG" common-ancestor / /x
  [ "$output" = / ]
}

@test "common-ancestor refuses a relative path instead of looping" {
  run_lab "$CG" common-ancestor C0 /C1
  [ "$status" -eq 2 ]
}

@test "can-move allows moves inside a delegated subtree and refuses crossing out of it" {
  # the kernel documentation's example: C0 and C1 are delegated to the same user
  run_lab "$CG" can-move /C1/C10 /C0/C00 /C0 /C1
  [ "$output" = EACCES ]
  run_lab "$CG" can-move /C0/C00 /C0/C01 /C0 /C1
  [ "$output" = allowed ]
  run_lab "$CG" can-move /C0 /C0/C00 /C0 /C1
  [ "$output" = allowed ]
}

@test "can-move refuses to pull the first process in from outside the delegated subtree" {
  run_lab "$CG" can-move / /C0 /C0
  [ "$output" = EACCES ]
  run_lab "$CG" can-move /C0 / /C0
  [ "$output" = EACCES ]
}

@test "can-move does not treat a sibling that shares a name prefix as delegated" {
  run_lab "$CG" can-move /C0x/a /C0x/b /C0
  [ "$output" = EACCES ]
}

# --- writing to cgroup.procs ----------------------------------------------------------------------

@test "pid-parse follows kstrtoint with base 0: octal, hex, signs, range" {
  rows='123|pid=123
010|pid=8
0x1f|pid=31
0X1F|pid=31
08|EINVAL
0|pid=0
-0|pid=0
-5|EINVAL
+7|pid=7
|EINVAL
12a|EINVAL
1 2|EINVAL
0x|EINVAL
-+5|EINVAL
+-5|EINVAL
2147483647|pid=2147483647
2147483648|ERANGE
-2147483649|ERANGE'
  while IFS='|' read -r input expected; do
    run_lab "$CG" pid-parse "$input"
    [ "$status" -eq 0 ]
    if [ "$output" != "$expected" ]; then
      printf 'pid-parse %s: got %s, want %s\n' "$input" "$output" "$expected" >&2
      false
    fi
  done <<EOF
$rows
EOF
}

# --- cpu.max argument checks ----------------------------------------------------------------------

@test "bandwidth applies the kernel's range checks" {
  rows='max 100000|ok
150000 100000|ok
1000 100000|ok
999 100000|EINVAL quota-below-1ms
50000 999|EINVAL period-below-1ms
50000 1000000|ok
50000 1000001|EINVAL period-above-1s
50000 100000 50000|ok
50000 100000 50001|EINVAL burst-above-quota
17592186044415 100000|ok
17592186044416 100000|EINVAL quota-above-max-bw'
  while IFS='|' read -r args expected; do
    # shellcheck disable=SC2086,SC2248 # the row holds several arguments
    run_lab "$CG" bandwidth $args
    [ "$status" -eq 0 ]
    if [ "$output" != "$expected" ]; then
      printf 'bandwidth %s: got %s, want %s\n' "$args" "$output" "$expected" >&2
      false
    fi
  done <<EOF
$rows
EOF
}

@test "bandwidth rejects a non-numeric argument with status 2" {
  run_lab "$CG" bandwidth abc 100000
  [ "$status" -eq 2 ]
  run_lab "$CG" bandwidth 50000 1x
  [ "$status" -eq 2 ]
}

# --- names --------------------------------------------------------------------------------------

@test "reserved-name flags names that collide with core and controller files" {
  run_lab "$CG" reserved-name memory.foo
  [ "$output" = "collides prefix=memory." ]
  run_lab "$CG" reserved-name cgroup.procs
  [ "$output" = "collides prefix=cgroup." ]
  run_lab "$CG" reserved-name cpuset.mems
  [ "$output" = "collides prefix=cpuset." ]
  run_lab "$CG" reserved-name cpu.weight
  [ "$output" = "collides prefix=cpu." ]
}

@test "reserved-name accepts ordinary names, bare controller names and underscore-escaped names" {
  run_lab "$CG" reserved-name web-service
  [ "$output" = ok ]
  run_lab "$CG" reserved-name memory
  [ "$output" = ok ]
  run_lab "$CG" reserved-name _memory.foo
  [ "$output" = ok ]
  run_lab "$CG" reserved-name cpus.x
  [ "$output" = ok ]
}

# --- structural rules over a tree ---------------------------------------------------------------

# mk_valid_tree DIR: root enables cpu and memory; a enables memory; a/b holds a process.
mk_valid_tree() {
  put "$1/cgroup.controllers" 'cpu io memory pids'
  put "$1/cgroup.subtree_control" 'cpu memory'
  put "$1/a/cgroup.controllers" 'cpu memory'
  put "$1/a/cgroup.subtree_control" 'memory'
  put "$1/a/cgroup.procs" ''
  put "$1/a/b/cgroup.controllers" 'memory'
  put "$1/a/b/cgroup.subtree_control" ''
  put "$1/a/b/cgroup.procs" '4242'
}

@test "check-tree accepts a tree where processes sit only in leaves" {
  mk_valid_tree "$BATS_TEST_TMPDIR/t"
  run_lab "$CG" check-tree "$BATS_TEST_TMPDIR/t"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
}

@test "check-tree reports a process in a cgroup that enables a domain controller" {
  mk_valid_tree "$BATS_TEST_TMPDIR/t"
  put "$BATS_TEST_TMPDIR/t/a/cgroup.procs" '777'
  run_lab "$CG" check-tree "$BATS_TEST_TMPDIR/t"
  [ "$status" -eq 1 ]
  [ "$output" = "VIOLATION no-internal-process /a memory" ]
}

@test "check-tree exempts threaded controllers from the no internal process rule" {
  mk_valid_tree "$BATS_TEST_TMPDIR/t"
  put "$BATS_TEST_TMPDIR/t/a/cgroup.subtree_control" 'cpu'
  put "$BATS_TEST_TMPDIR/t/a/b/cgroup.controllers" 'cpu'
  put "$BATS_TEST_TMPDIR/t/a/cgroup.procs" '777'
  run_lab "$CG" check-tree "$BATS_TEST_TMPDIR/t"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
}

@test "check-tree reports a controller enabled below a parent that did not enable it" {
  mk_valid_tree "$BATS_TEST_TMPDIR/t"
  put "$BATS_TEST_TMPDIR/t/a/b/cgroup.subtree_control" 'io'
  put "$BATS_TEST_TMPDIR/t/a/b/cgroup.procs" ''
  run_lab "$CG" check-tree "$BATS_TEST_TMPDIR/t"
  [ "$status" -eq 1 ]
  [ "$output" = "VIOLATION top-down /a/b io" ]
}

@test "check-tree reports a cgroup whose available controllers differ from its parent's subtree_control" {
  mk_valid_tree "$BATS_TEST_TMPDIR/t"
  put "$BATS_TEST_TMPDIR/t/a/b/cgroup.controllers" 'io'
  run_lab "$CG" check-tree "$BATS_TEST_TMPDIR/t"
  [ "$status" -eq 1 ]
  [ "$output" = "VIOLATION controllers-differ-from-parent-subtree-control /a/b" ]
}

@test "check-tree ignores the order of controllers in the files" {
  mk_valid_tree "$BATS_TEST_TMPDIR/t"
  put "$BATS_TEST_TMPDIR/t/cgroup.subtree_control" 'memory cpu'
  put "$BATS_TEST_TMPDIR/t/a/cgroup.controllers" 'memory cpu'
  run_lab "$CG" check-tree "$BATS_TEST_TMPDIR/t"
  [ "$output" = ok ]
}

# --- the live host ------------------------------------------------------------------------------

@test "live agrees with an independent reading of /proc/self/mounts and /proc/self/cgroup" {
  run_lab "$CG" live
  [ "$status" -eq 0 ]
  if [ -r /proc/self/mounts ]; then
    want=$(grep -c '^[^ ]* [^ ]* cgroup2 ' /proc/self/mounts || true)
  else
    want=0
  fi
  [[ ${lines[0]} == "cgroup2-mounts=$want" ]]
  if [ -r /proc/self/cgroup ]; then
    # the test runs in the same cgroup as the probe, so both see the same v2 entry
    path=$(sed -n 's/^0:://p' /proc/self/cgroup)
    path=${path% (deleted)}
    if [ -z "$path" ]; then
      path=none
    fi
    [[ ${lines[1]} == "self: path=$path "* ]]
  else
    [ "${lines[1]}" = "self: absent" ]
  fi
}

# --- shell facts the note relies on -------------------------------------------------------------

@test "a subshell reports the parent's process ID in dollar-dollar (POSIX XCU 2.5.2)" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'a=$$; b=$(echo $$); c=$( ( echo $$ ) ); printf "%s %s %s\n" "$a" "$b" "$c"'
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2086,SC2248 # split the probe output into its fields
  set -- $output
  [ "$#" -eq 3 ]
  [ "$1" = "$2" ]
  [ "$1" = "$3" ]
  case $1 in
    '' | *[!0-9]*) false ;;
    *) ;;
  esac
}

@test "an external command is a child of the shell, so pid 0 written by it would name the child" {
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'p=$$; /bin/sh -c "echo \$PPID" >"$1"; q=$(cat "$1"); printf "%s %s\n" "$p" "$q"' probe "$BATS_TEST_TMPDIR/ppid"
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2086,SC2248 # split the probe output into its fields
  set -- $output
  [ "$#" -eq 2 ]
  [ "$1" = "$2" ]
  # and the child's own process ID is not the shell's
  # shellcheck disable=SC2016 # the expansions belong to the shell under test
  run_lab_c 'p=$$; /bin/sh -c "echo \$\$" >"$1"; q=$(cat "$1"); printf "%s %s\n" "$p" "$q"' probe "$BATS_TEST_TMPDIR/pid"
  # shellcheck disable=SC2086,SC2248 # split the probe output into its fields
  set -- $output
  [ "$1" != "$2" ]
}

@test "unquoted expansion splits in every family except native zsh, which is why cgtool.sh switches zsh to sh mode" {
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  run_lab_c 'x="a  b"; set -- $x; echo "$#"'
  [ "$status" -eq 0 ]
  family=$(lab_shell_family)
  case $family in
    zsh) [ "$output" = 1 ] ;;
    bash | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = 2 ] ;;
    *) false ;;
  esac
  # cgtool.sh splits SUBKEY=VALUE fields this way, so it must give the same answer under every family
  put "$BATS_TEST_TMPDIR/io.stat" '8:0 rbytes=1 wbytes=2 rios=3'
  run_lab "$CG" nested-get "$BATS_TEST_TMPDIR/io.stat" 8:0 rios
  [ "$output" = 3 ]
}

# --- usage --------------------------------------------------------------------------------------

@test "an unknown mode and a missing mode both fail with status 2" {
  run_lab "$CG" frobnicate
  [ "$status" -eq 2 ]
  [[ $output == *"unknown mode: frobnicate"* ]]
  run_lab "$CG"
  [ "$status" -eq 2 ]
}
