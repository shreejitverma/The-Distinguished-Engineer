#!/usr/bin/env bats
# Tests for ns_probe.sh: Linux namespaces driven from the shell with unshare(1) and nsenter(1).
# Namespaces exist only on Linux, so on macOS every mode must say so.
# On Linux the kernel and the container runtime decide how much of this is allowed (user namespaces
# can be disabled by a sysctl, seccomp, or an LSM), so each behavior is asserted when the gate probe
# says it works here, and otherwise the refusal must be a known errno text and the behavior absent.

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/ns_probe.sh"
  export TMPDIR="$BATS_TEST_TMPDIR"
  OS=$(uname -s)
}

# on_non_linux MODE: where namespaces do not exist, assert the probe says so. Status 0 means the
# test is finished; status 1 means this is Linux and the caller continues; anything else fails.
on_non_linux() {
  [ "$OS" = Linux ] && return 1
  [ "$OS" = Darwin ] || return 2
  run_lab "$PROBE" "$1"
  [ "$status" -eq 0 ]
  [ "$output" = "unsupported: Darwin" ]
}

# read_gate: run the gate probe once and keep its lines in GATE.
read_gate() {
  run_lab "$PROBE" gate
  [ "$status" -eq 0 ]
  GATE=$output
}

# gate_ok FEATURE: succeeds when the gate probe reported FEATURE=ok.
gate_ok() {
  case $'\n'"$GATE"$'\n' in
    *$'\n'"$1=ok"$'\n'*) return 0 ;;
    *) return 1 ;;
  esac
}

# gate_reasons_known: every gate line is ok, or blocked with an errno text the docs predict.
gate_reasons_known() {
  local line low
  while IFS= read -r line; do
    case $line in
      *=ok) ;;
      *=blocked:*)
        low=$(printf '%s' "${line#*=blocked:}" | tr '[:upper:]' '[:lower:]')
        case $low in
          *"not permitted"* | *"permission denied"* | *"must be superuser"* | *"invalid argument"* | *"no space left"*) ;;
          *)
            printf 'unexpected block reason: %s\n' "$line" >&2
            return 1
            ;;
        esac
        ;;
      *) return 1 ;;
    esac
  done <<<"$GATE"
}

# expect_or_blocked FEATURE MODE EXPECTED: with FEATURE working, MODE must print exactly EXPECTED;
# otherwise the gate must show a known refusal and MODE must not print EXPECTED.
expect_or_blocked() {
  gate_reasons_known
  run_lab "$PROBE" "$2"
  if gate_ok "$1"; then
    [ "$status" -eq 0 ]
    [ "$output" = "$3" ]
  else
    [ "$output" != "$3" ]
  fi
}

@test "procns lists every handle namespaces(7) documents for a process" {
  if on_non_linux procns; then return 0; fi
  run_lab "$PROBE" procns
  [ "$status" -eq 0 ]
  for name in cgroup ipc mnt net pid pid_for_children user uts; do
    case " $output " in
      *" $name "*) ;;
      *) false ;;
    esac
  done
}

@test "a namespace handle reads as type:[inode]" {
  if on_non_linux link; then return 0; fi
  run_lab "$PROBE" link
  [ "$status" -eq 0 ]
  [[ $output =~ ^uts:\[[0-9]+\]$ ]]
}

@test "a forked child shares every namespace of its parent" {
  if on_non_linux sameparent; then return 0; fi
  run_lab "$PROBE" sameparent
  [ "$status" -eq 0 ]
  [ "$output" = same ]
}

@test "the gate reports each feature, and a refusal carries a documented errno" {
  if on_non_linux gate; then return 0; fi
  read_gate
  for name in userns rootmap uts mount pid; do
    case $'\n'"$GATE" in
      *$'\n'"$name="*) ;;
      *) false ;;
    esac
  done
  gate_reasons_known
  # A zero namespace limit is reported as ENOSPC (unshare(2) ERRORS), not as a permission error.
  max_userns=$(cat /proc/sys/user/max_user_namespaces)
  if [ "$max_userns" = 0 ]; then
    case $GATE in
      *"userns=blocked:"*"No space left on device"*) ;;
      *) false ;;
    esac
  fi
}

@test "--map-root-user writes a one-line map, root inside, and setgroups deny" {
  if on_non_linux idmap; then return 0; fi
  read_gate
  euid=$(id -u)
  expect_or_blocked rootmap idmap "uid=0 gid=0 uid_map=0 $euid 1 setgroups=deny"
}

@test "a user namespace without a map shows the overflow ids" {
  if on_non_linux unmapped; then return 0; fi
  read_gate
  overflow_uid=$(cat /proc/sys/kernel/overflowuid)
  overflow_gid=$(cat /proc/sys/kernel/overflowgid)
  expect_or_blocked userns unmapped "$(printf 'uid=%s gid=%s\noverflowuid=%s' "$overflow_uid" "$overflow_gid" "$overflow_uid")"
}

@test "a new UTS namespace changes the hostname only inside" {
  if on_non_linux uts; then return 0; fi
  read_gate
  host=$(uname -n)
  expect_or_blocked uts uts "$(printf 'before=%s\ninside=lab-inner\nafter=%s' "$host" "$host")"
}

@test "--pid without --fork leaves the caller outside; with --fork it is PID 1" {
  if on_non_linux pid-self-fork; then return 0; fi
  read_gate
  expect_or_blocked pid pid-self-fork 1
  run_lab "$PROBE" pid-self-nofork
  if gate_ok pid; then
    [ "$status" -eq 0 ]
    [ "$output" -gt 1 ]
  else
    [ "$status" -ne 0 ] || [ -z "$output" ]
  fi
}

@test "without --fork the first child is init and the next fork fails" {
  if on_non_linux pid-kids-nofork; then return 0; fi
  read_gate
  gate_reasons_known
  run_lab "$PROBE" pid-kids-nofork
  if gate_ok pid; then
    # The inner sh fails to fork the second command and exits non-zero: dash prints "Cannot fork" and
    # exits 2 (measured); BusyBox ash sets exitstatus = 2 before raising the error (ash.c, forkshell).
    [ "$status" -ne 0 ]
    [ "$output" = first ]
  else
    [ "$output" != first ]
  fi
}

@test "with --fork the shell is init and both children run" {
  if on_non_linux pid-kids-fork; then return 0; fi
  read_gate
  expect_or_blocked pid pid-kids-fork "$(printf 'first\nsecond')"
}

@test "a namespace bind mounted on a file outlives its processes and nsenter joins it" {
  if on_non_linux persist; then return 0; fi
  read_gate
  gate_reasons_known
  run_lab "$PROBE" persist
  if gate_ok uts && gate_ok mount; then
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf 'entered=lab-persist\nouter-is-unchanged=yes\nafter-umount=refused')" ]
  else
    [[ $output != *entered=lab-persist* ]]
  fi
}

@test "nsenter --target joins the namespace of a live process" {
  if on_non_linux target; then return 0; fi
  read_gate
  expect_or_blocked uts target "target=lab-target"
}

@test "mount propagation tags in mountinfo follow make-shared and make-slave" {
  if on_non_linux mountprop; then return 0; fi
  read_gate
  expect_or_blocked mount mountprop "$(printf 'new=private\nmade-shared=shared\nslave-of-sole-peer=private\ninside=inside-file\noutside=')"
}

@test "a non-user namespace needs CAP_SYS_ADMIN" {
  if on_non_linux privilege; then return 0; fi
  run_lab "$PROBE" privilege
  [ "$status" -eq 0 ]
  case $output in
    "cap_sys_admin=1"*"plain-uts=ok") ;;
    "cap_sys_admin=0"*"plain-uts=blocked:"*) ;;
    *) false ;;
  esac
}
