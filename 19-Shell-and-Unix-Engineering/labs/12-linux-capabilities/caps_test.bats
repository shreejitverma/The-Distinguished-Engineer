#!/usr/bin/env bats
# Tests for Linux capabilities: mask decoding and the execve(2) transformation in pure sh,
# and the capability system calls an unprivileged process may use, through a C probe.

setup_file() {
  # A missing compiler must fail the suite, never skip it.
  "${CC:-cc}" -std=c11 -O1 -Wall -Wextra -Werror \
    -o "$BATS_FILE_TMPDIR/cap_probe" "$BATS_TEST_DIRNAME/cap_probe.c"
}

setup() {
  load ../lib/lab
  CAPMASK="$BATS_TEST_DIRNAME/capmask.sh"
  PROBE="$BATS_FILE_TMPDIR/cap_probe"
  case $(uname -s) in
    Linux) HAS_LINUX=yes ;;
    Darwin) HAS_LINUX=no ;;
    *) false ;;
  esac
  FULL=000001ffffffffff
}

# run_probe MODE: run the compiled probe through the shell under test.
run_probe() {
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  run_lab_c 'exec "$1" "$2"' probe "$PROBE" "$1"
}

# line_is TEXT: succeed when some line of $output equals TEXT exactly.
line_is() {
  local l
  for l in "${lines[@]}"; do
    if [ "$l" = "$1" ]; then return 0; fi
  done
  printf 'missing line: %s\n--- output ---\n%s\n' "$1" "$output" >&2
  return 1
}

# ---- mask decoding: pure sh, identical in every shell ----

@test "decode of an empty mask says none" {
  run_lab "$CAPMASK" decode 0000000000000000
  [ "$status" -eq 0 ]
  [ "$output" = none ]
}

@test "decode names bit 10 as CAP_NET_BIND_SERVICE" {
  run_lab "$CAPMASK" decode 0000000000000400
  [ "$status" -eq 0 ]
  [ "$output" = CAP_NET_BIND_SERVICE ]
}

@test "decode of the default container mask a80425fb yields exactly the 14 default capabilities" {
  run_lab "$CAPMASK" decode 00000000a80425fb
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 14 ]
  expected=$(printf '%s\n' CAP_CHOWN CAP_DAC_OVERRIDE CAP_FSETID CAP_FOWNER CAP_MKNOD CAP_NET_RAW \
    CAP_SETGID CAP_SETUID CAP_SETFCAP CAP_SETPCAP CAP_NET_BIND_SERVICE CAP_SYS_CHROOT CAP_KILL \
    CAP_AUDIT_WRITE | sort)
  got=$(printf '%s\n' "${lines[@]}" | sort)
  [ "$got" = "$expected" ]
}

@test "decode of the valid mask lists 41 capabilities from CAP_CHOWN to CAP_CHECKPOINT_RESTORE" {
  run_lab "$CAPMASK" decode "$FULL"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 41 ]
  [ "${lines[0]}" = CAP_CHOWN ]
  [ "${lines[40]}" = CAP_CHECKPOINT_RESTORE ]
}

@test "decode of all ones marks bits 41 to 63 as unassigned, as /proc showed before Linux 3.8" {
  run_lab "$CAPMASK" decode ffffffffffffffff
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 64 ]
  [ "${lines[41]}" = 'CAP_41 (unassigned)' ]
  [ "${lines[63]}" = 'CAP_63 (unassigned)' ]
}

@test "decode accepts a 0x prefix and uppercase digits and a short mask" {
  run_lab "$CAPMASK" decode 0x4A00
  [ "$status" -eq 0 ]
  # 0x4a00 = bits 9, 11, 14
  [ "${lines[0]}" = CAP_LINUX_IMMUTABLE ]
  [ "${lines[1]}" = CAP_NET_BROADCAST ]
  [ "${lines[2]}" = CAP_IPC_LOCK ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "encode of two names and an index gives the exact mask" {
  run_lab "$CAPMASK" encode CAP_NET_BIND_SERVICE SYS_ADMIN 0
  [ "$status" -eq 0 ]
  # bit 0 + bit 10 + bit 21
  [ "$output" = 0000000000200401 ]
}

@test "encode of the 14 default container capabilities round-trips to a80425fb" {
  run_lab "$CAPMASK" encode CAP_CHOWN CAP_DAC_OVERRIDE CAP_FSETID CAP_FOWNER CAP_MKNOD CAP_NET_RAW \
    CAP_SETGID CAP_SETUID CAP_SETFCAP CAP_SETPCAP CAP_NET_BIND_SERVICE CAP_SYS_CHROOT CAP_KILL \
    CAP_AUDIT_WRITE
  [ "$status" -eq 0 ]
  [ "$output" = 00000000a80425fb ]
}

@test "encode rejects an unknown capability name with status 2" {
  run_lab "$CAPMASK" encode CAP_BOGUS
  [ "$status" -eq 2 ]
  [ "$output" = 'capmask: unknown capability: CAP_BOGUS' ]
}

@test "decode rejects a non-hex digit and an over-long mask with status 2" {
  run_lab "$CAPMASK" decode 00000000000000zz
  [ "$status" -eq 2 ]
  run_lab "$CAPMASK" decode 00000000000000000
  [ "$status" -eq 2 ]
}

# ---- the execve(2) transformation model (capabilities(7); security/commoncap.c) ----

@test "exec: an unprivileged process with no file capabilities ends with empty sets" {
  run_lab "$CAPMASK" exec --pi 000001ffffffffff --pp 000001ffffffffff
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000000" ]
  [ "${lines[1]}" = "pE'=0000000000000000" ]
  [ "${lines[2]}" = "pA'=0000000000000000" ]
}

@test "exec: an ambient capability survives an exec of an unprivileged file and is effective" {
  run_lab "$CAPMASK" exec --pi 2000 --pp 2000 --pa 2000
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000002000" ]
  [ "${lines[1]}" = "pE'=0000000000002000" ]
  [ "${lines[2]}" = "pA'=0000000000002000" ]
}

@test "exec: root gets pP' = pB | pI and pE' = pP'" {
  run_lab "$CAPMASK" exec --root
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=$FULL" ]
  [ "${lines[1]}" = "pE'=$FULL" ]
}

@test "exec: the bounding set caps what root gains" {
  run_lab "$CAPMASK" exec --root --pb 0400
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000400" ]
  [ "${lines[1]}" = "pE'=0000000000000400" ]
}

@test "exec: a file with permitted and effective bits grants the capability in both sets" {
  run_lab "$CAPMASK" exec --fp 400 --fe
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000400" ]
  [ "${lines[1]}" = "pE'=0000000000000400" ]
}

@test "exec: a file with only the permitted bit leaves the effective set empty" {
  run_lab "$CAPMASK" exec --fp 400
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000400" ]
  [ "${lines[1]}" = "pE'=0000000000000000" ]
}

@test "exec: a file inheritable bit needs the same bit in the process inheritable set" {
  run_lab "$CAPMASK" exec --fi 2000
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000000" ]
  run_lab "$CAPMASK" exec --fi 2000 --pi 2000
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000002000" ]
  [ "${lines[1]}" = "pE'=0000000000000000" ]
}

@test "exec: a capability-dumb file fails with EPERM when the bounding set masks a permitted bit" {
  run_lab "$CAPMASK" exec --fp 400 --fe --pb 0
  [ "$status" -eq 1 ]
  [ "$output" = 'EPERM capability-dumb' ]
}

@test "exec: a file without the effective bit is silently reduced by the bounding set" {
  run_lab "$CAPMASK" exec --fp 400 --pb 0
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000000" ]
}

@test "exec: file capabilities clear the ambient set" {
  run_lab "$CAPMASK" exec --pi 2000 --pp 2000 --pa 2000 --fp 400
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000400" ]
  [ "${lines[2]}" = "pA'=0000000000000000" ]
}

@test "exec: set-user-ID-root without file capabilities gives the full bounded set" {
  run_lab "$CAPMASK" exec --suid-root
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=$FULL" ]
  [ "${lines[1]}" = "pE'=$FULL" ]
}

@test "exec: set-user-ID-root with file capabilities gains only what the file grants" {
  # handle_privileged_root returns early, so the file's effective bit decides pE'
  run_lab "$CAPMASK" exec --suid-root --fp 400
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000400" ]
  [ "${lines[1]}" = "pE'=0000000000000000" ]
  run_lab "$CAPMASK" exec --suid-root --fp 400 --fe
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000400" ]
  [ "${lines[1]}" = "pE'=0000000000000400" ]
}

@test "exec: no_new_privs removes everything the caller did not already hold" {
  run_lab "$CAPMASK" exec --suid-root --nnp --pp 0
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000000" ]
  [ "${lines[1]}" = "pE'=0000000000000000" ]
  run_lab "$CAPMASK" exec --root --nnp --pp 0400
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "pP'=0000000000000400" ]
}

# ---- the live process: /proc and the system calls ----

@test "proc decoding reports the five sets on Linux and says unavailable elsewhere" {
  run_lab "$CAPMASK" proc
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = yes ]; then
    [ "${#lines[@]}" -eq 5 ]
    [[ ${lines[0]} =~ ^CapInh\ [0-9a-f]{16}$ ]]
    [[ ${lines[1]} =~ ^CapPrm\ [0-9a-f]{16}$ ]]
    [[ ${lines[2]} =~ ^CapEff\ [0-9a-f]{16}$ ]]
    [[ ${lines[3]} =~ ^CapBnd\ [0-9a-f]{16}$ ]]
    [[ ${lines[4]} =~ ^CapAmb\ [0-9a-f]{16}$ ]]
  else
    [ "$output" = 'procfs: unavailable' ]
  fi
}

@test "an exec without file capabilities leaves a nonzero uid with CapEff equal to CapAmb" {
  [ "$HAS_LINUX" = yes ] || {
    run_lab "$CAPMASK" proc
    [ "$output" = 'procfs: unavailable' ]
    return 0
  }
  run_lab "$CAPMASK" proc
  uid=$(id -u)
  if [ "$uid" -ne 0 ]; then
    [ "${lines[2]#CapEff }" = "${lines[4]#CapAmb }" ]
  else
    # root: pE' = pP' on exec
    [ "${lines[2]#CapEff }" = "${lines[1]#CapPrm }" ]
  fi
}

@test "the kernel bounding set shows no bit above CAP_CHECKPOINT_RESTORE in this lab's table" {
  run_probe sets
  if [ "$HAS_LINUX" = no ]; then
    [ "$output" = unsupported ]
    return 0
  fi
  [ "$status" -eq 0 ]
  bnd=
  for l in "${lines[@]}"; do
    case $l in
      proc_bnd=*)
        bnd=${l#proc_bnd=}
        bnd=${bnd%% *}
        ;;
      *) ;;
    esac
  done
  [ -n "$bnd" ]
  run_lab "$CAPMASK" decode "$bnd"
  [ "$status" -eq 0 ]
  case $output in
    *unassigned*) false ;;
    *) ;;
  esac
}

@test "capget version negotiation returns the preferred version 0x20080522" {
  run_probe version
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = yes ]; then
    [ "${lines[0]}" = 'null_data_ret=0 null_data_preferred=0x20080522' ]
    [ "${lines[1]}" = 'with_data_ret=-1 with_data_errno=EINVAL with_data_preferred=0x20080522' ]
  else
    [ "$output" = unsupported ]
  fi
}

@test "capget agrees with the /proc/self/status masks and the uid" {
  run_probe sets
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = yes ]; then
    line_is 'match=yes'
    uid=$(id -u)
    line_is "uid=$uid"
  else
    [ "$output" = unsupported ]
  fi
}

@test "capset cannot grow a set, and a dropped capability cannot be restored" {
  run_probe capset
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = no ]; then
    [ "$output" = unsupported ]
    return 0
  fi
  line_is 'drop_all=OK'
  line_is 'after_eff=0000000000000000 after_prm=0000000000000000 after_inh=0000000000000000'
  line_is 'grow_permitted=EPERM'
  line_is 'effective_not_in_permitted=EPERM'
  line_is 'grow_inheritable=EPERM'
  if line_is 'had_permitted=yes' 2>/dev/null; then
    line_is 'restore=EPERM'
  else
    line_is 'had_permitted=no'
    line_is 'restore=n/a'
  fi
}

@test "an ambient capability needs it permitted and inheritable first" {
  run_probe ambient
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = no ]; then
    [ "$output" = unsupported ]
    return 0
  fi
  line_is 'raise=EPERM'
  line_is 'is_set=0'
  line_is 'is_set_beyond_last=EINVAL'
  line_is 'clear_all=OK'
}

@test "the bounding set read through prctl matches /proc and cannot be dropped without CAP_SETPCAP" {
  run_probe bset
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = no ]; then
    [ "$output" = unsupported ]
    return 0
  fi
  [[ ${lines[0]} =~ ^last_cap=([0-9]+)\ bset_count=([0-9]+)\ proc_bnd_count=([0-9]+)$ ]]
  [ "${BASH_REMATCH[1]}" -ge 37 ]
  [ "${BASH_REMATCH[2]}" -eq "${BASH_REMATCH[3]}" ]
  line_is 'read_beyond_last=EINVAL'
  line_is 'drop_without_setpcap=EPERM'
}

@test "changing the NOROOT securebit needs CAP_SETPCAP" {
  run_probe securebits
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = yes ]; then
    [ "$output" = 'set_noroot_without_setpcap=EPERM' ]
  else
    [ "$output" = unsupported ]
  fi
}

@test "no_new_privs sticks, cannot be unset, and survives execve" {
  run_probe nnp
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = no ]; then
    [ "$output" = unsupported ]
    return 0
  fi
  line_is 'set=OK'
  line_is 'get_after_set=1'
  line_is 'proc_nnp=1'
  line_is 'unset=EINVAL'
  line_is 'get_after_exec=1'
}

@test "SECBIT_KEEP_CAPS is cleared by execve" {
  run_probe keepcaps
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = no ]; then
    [ "$output" = unsupported ]
    return 0
  fi
  line_is 'get_before_set=0'
  line_is 'set=OK'
  line_is 'get_after_set=1'
  line_is 'get_after_exec=0'
}

@test "a new user namespace starts full and a root exec inside it regains the bounding set" {
  run_probe userns
  [ "$status" -eq 0 ]
  if [ "$HAS_LINUX" = no ]; then
    [ "$output" = unsupported ]
    return 0
  fi
  line_is 'parent_effective_unchanged=yes'
  if line_is 'userns=ok' 2>/dev/null; then
    line_is 'child_exit=0'
    line_is 'exec_uid=0'
    [[ $output =~ unshared_eff=([0-9a-f]{16})\ unshared_prm=([0-9a-f]{16})\ unshared_inh=([0-9a-f]{16}) ]]
    [ "${BASH_REMATCH[1]}" = "${BASH_REMATCH[2]}" ]
    [ "${BASH_REMATCH[3]}" = 0000000000000000 ]
    [ "${BASH_REMATCH[1]}" != 0000000000000000 ]
    line_is 'exec_eff_equals_bnd=yes'
    line_is 'exec_eff_equals_prm=yes'
    [[ $output =~ exec_inh=0000000000000000\ exec_bnd=[0-9a-f]{16}\ exec_amb=0000000000000000 ]]
  elif [[ $output =~ userns=partial\ step=(setgroups|gid_map|uid_map)\ errno=(EPERM|EACCES) ]]; then
    # Ubuntu 24.04 restricts unprivileged user namespaces through AppArmor: unshare(CLONE_NEWUSER)
    # succeeds, the task moves to the unprivileged_userns profile, and the capability sets read
    # inside the new namespace are empty, so the map write is refused (measured on the GitHub
    # ubuntu-24.04 runner, 2026-12-07: the effective set was 0000000000000000).
    [[ $output =~ unshared_eff=([0-9a-f]{16})\ unshared_prm=([0-9a-f]{16})\ unshared_inh=([0-9a-f]{16}) ]]
    [ "${BASH_REMATCH[1]}" = 0000000000000000 ]
    [ "${BASH_REMATCH[2]}" = 0000000000000000 ]
    [ "${BASH_REMATCH[3]}" = 0000000000000000 ]
    line_is 'child_exit=1'
  else
    [[ $output =~ userns=denied\ errno=(EPERM|EINVAL|ENOSPC|EACCES) ]]
    line_is 'child_exit=0'
  fi
}
