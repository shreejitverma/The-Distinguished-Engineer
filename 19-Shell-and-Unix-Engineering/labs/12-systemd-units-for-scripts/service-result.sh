#!/bin/sh
# service-result.sh: a model of how systemd classifies the end of a service's main process and
# whether Restart= then restarts it. It follows systemd.service(5) (Restart=, SuccessExitStatus=,
# RestartPreventExitStatus=, RestartForceExitStatus=, "Table 1. Exit causes and the effect of the
# Restart= settings") and the $SERVICE_RESULT table in systemd.exec(5). It is a model of the
# documented rules, not systemd's code.
#
# usage:
#   service-result.sh decide [-t TYPE] [-S LIST] [-P LIST] [-F LIST] POLICY CAUSE [DETAIL]
#   service-result.sh name CODE        print the systemd name of exit status CODE (0..255)
#   service-result.sh code NAME        print the exit status for NAME (without the EXIT_ or EX_ prefix)
#   service-result.sh selftest         check that every name maps back to its status and count the names
#
# CAUSE is "exited N", "killed SIG", "dumped SIG" (the wait-status helper prints these), or one of
# "timeout", "watchdog", "oom-kill". SIG is a name without the SIG prefix, such as TERM.
# -S, -P, -F take SuccessExitStatus=, RestartPreventExitStatus= and RestartForceExitStatus=
# lists: space-separated numbers, exit status names such as TEMPFAIL, or signal names such as SIGKILL.
# POLICY is a Restart= value; TYPE is "simple" (the default) or "oneshot".
# Prints "result=VALUE" ($SERVICE_RESULT) and "restart=yes" or "restart=no".
# Exit status 2 for a rejected combination (Type=oneshot with Restart=always or on-success).

LC_ALL=C
export LC_ALL

# status_name CODE: print the systemd name of an exit status, or "-" when it has none.
status_name() {
  case $1 in
    0) printf "%s\n" SUCCESS ;;
    1) printf "%s\n" FAILURE ;;
    2) printf "%s\n" INVALIDARGUMENT ;;
    3) printf "%s\n" NOTIMPLEMENTED ;;
    4) printf "%s\n" NOPERMISSION ;;
    5) printf "%s\n" NOTINSTALLED ;;
    6) printf "%s\n" NOTCONFIGURED ;;
    7) printf "%s\n" NOTRUNNING ;;
    200) printf "%s\n" CHDIR ;;
    201) printf "%s\n" NICE ;;
    202) printf "%s\n" FDS ;;
    203) printf "%s\n" EXEC ;;
    204) printf "%s\n" MEMORY ;;
    205) printf "%s\n" LIMITS ;;
    206) printf "%s\n" OOM_ADJUST ;;
    207) printf "%s\n" SIGNAL_MASK ;;
    208) printf "%s\n" STDIN ;;
    209) printf "%s\n" STDOUT ;;
    210) printf "%s\n" CHROOT ;;
    211) printf "%s\n" IOPRIO ;;
    212) printf "%s\n" TIMERSLACK ;;
    213) printf "%s\n" SECUREBITS ;;
    214) printf "%s\n" SETSCHEDULER ;;
    215) printf "%s\n" CPUAFFINITY ;;
    216) printf "%s\n" GROUP ;;
    217) printf "%s\n" USER ;;
    218) printf "%s\n" CAPABILITIES ;;
    219) printf "%s\n" CGROUP ;;
    220) printf "%s\n" SETSID ;;
    221) printf "%s\n" CONFIRM ;;
    222) printf "%s\n" STDERR ;;
    224) printf "%s\n" PAM ;;
    225) printf "%s\n" NETWORK ;;
    226) printf "%s\n" NAMESPACE ;;
    227) printf "%s\n" NO_NEW_PRIVILEGES ;;
    228) printf "%s\n" SECCOMP ;;
    229) printf "%s\n" SELINUX_CONTEXT ;;
    230) printf "%s\n" PERSONALITY ;;
    231) printf "%s\n" APPARMOR_PROFILE ;;
    232) printf "%s\n" ADDRESS_FAMILIES ;;
    233) printf "%s\n" RUNTIME_DIRECTORY ;;
    235) printf "%s\n" CHOWN ;;
    236) printf "%s\n" SMACK_PROCESS_LABEL ;;
    237) printf "%s\n" KEYRING ;;
    238) printf "%s\n" STATE_DIRECTORY ;;
    239) printf "%s\n" CACHE_DIRECTORY ;;
    240) printf "%s\n" LOGS_DIRECTORY ;;
    241) printf "%s\n" CONFIGURATION_DIRECTORY ;;
    242) printf "%s\n" NUMA_POLICY ;;
    243) printf "%s\n" CREDENTIALS ;;
    245) printf "%s\n" BPF ;;
    64) printf "%s\n" USAGE ;;
    65) printf "%s\n" DATAERR ;;
    66) printf "%s\n" NOINPUT ;;
    67) printf "%s\n" NOUSER ;;
    68) printf "%s\n" NOHOST ;;
    69) printf "%s\n" UNAVAILABLE ;;
    70) printf "%s\n" SOFTWARE ;;
    71) printf "%s\n" OSERR ;;
    72) printf "%s\n" OSFILE ;;
    73) printf "%s\n" CANTCREAT ;;
    74) printf "%s\n" IOERR ;;
    75) printf "%s\n" TEMPFAIL ;;
    76) printf "%s\n" PROTOCOL ;;
    77) printf "%s\n" NOPERM ;;
    78) printf "%s\n" CONFIG ;;
    *) printf '%s\n' - ;;
  esac
}

# status_code NAME: print the exit status for a systemd exit status name, or "-".
status_code() {
  case $1 in
    SUCCESS) printf "%s\n" 0 ;;
    FAILURE) printf "%s\n" 1 ;;
    INVALIDARGUMENT) printf "%s\n" 2 ;;
    NOTIMPLEMENTED) printf "%s\n" 3 ;;
    NOPERMISSION) printf "%s\n" 4 ;;
    NOTINSTALLED) printf "%s\n" 5 ;;
    NOTCONFIGURED) printf "%s\n" 6 ;;
    NOTRUNNING) printf "%s\n" 7 ;;
    CHDIR) printf "%s\n" 200 ;;
    NICE) printf "%s\n" 201 ;;
    FDS) printf "%s\n" 202 ;;
    EXEC) printf "%s\n" 203 ;;
    MEMORY) printf "%s\n" 204 ;;
    LIMITS) printf "%s\n" 205 ;;
    OOM_ADJUST) printf "%s\n" 206 ;;
    SIGNAL_MASK) printf "%s\n" 207 ;;
    STDIN) printf "%s\n" 208 ;;
    STDOUT) printf "%s\n" 209 ;;
    CHROOT) printf "%s\n" 210 ;;
    IOPRIO) printf "%s\n" 211 ;;
    TIMERSLACK) printf "%s\n" 212 ;;
    SECUREBITS) printf "%s\n" 213 ;;
    SETSCHEDULER) printf "%s\n" 214 ;;
    CPUAFFINITY) printf "%s\n" 215 ;;
    GROUP) printf "%s\n" 216 ;;
    USER) printf "%s\n" 217 ;;
    CAPABILITIES) printf "%s\n" 218 ;;
    CGROUP) printf "%s\n" 219 ;;
    SETSID) printf "%s\n" 220 ;;
    CONFIRM) printf "%s\n" 221 ;;
    STDERR) printf "%s\n" 222 ;;
    PAM) printf "%s\n" 224 ;;
    NETWORK) printf "%s\n" 225 ;;
    NAMESPACE) printf "%s\n" 226 ;;
    NO_NEW_PRIVILEGES) printf "%s\n" 227 ;;
    SECCOMP) printf "%s\n" 228 ;;
    SELINUX_CONTEXT) printf "%s\n" 229 ;;
    PERSONALITY) printf "%s\n" 230 ;;
    APPARMOR_PROFILE) printf "%s\n" 231 ;;
    ADDRESS_FAMILIES) printf "%s\n" 232 ;;
    RUNTIME_DIRECTORY) printf "%s\n" 233 ;;
    CHOWN) printf "%s\n" 235 ;;
    SMACK_PROCESS_LABEL) printf "%s\n" 236 ;;
    KEYRING) printf "%s\n" 237 ;;
    STATE_DIRECTORY) printf "%s\n" 238 ;;
    CACHE_DIRECTORY) printf "%s\n" 239 ;;
    LOGS_DIRECTORY) printf "%s\n" 240 ;;
    CONFIGURATION_DIRECTORY) printf "%s\n" 241 ;;
    NUMA_POLICY) printf "%s\n" 242 ;;
    CREDENTIALS) printf "%s\n" 243 ;;
    BPF) printf "%s\n" 245 ;;
    USAGE) printf "%s\n" 64 ;;
    DATAERR) printf "%s\n" 65 ;;
    NOINPUT) printf "%s\n" 66 ;;
    NOUSER) printf "%s\n" 67 ;;
    NOHOST) printf "%s\n" 68 ;;
    UNAVAILABLE) printf "%s\n" 69 ;;
    SOFTWARE) printf "%s\n" 70 ;;
    OSERR) printf "%s\n" 71 ;;
    OSFILE) printf "%s\n" 72 ;;
    CANTCREAT) printf "%s\n" 73 ;;
    IOERR) printf "%s\n" 74 ;;
    TEMPFAIL) printf "%s\n" 75 ;;
    PROTOCOL) printf "%s\n" 76 ;;
    NOPERM) printf "%s\n" 77 ;;
    CONFIG) printf "%s\n" 78 ;;
    *) printf '%s\n' - ;;
  esac
}

# listed LIST KIND VALUE: succeed when LIST names the exit code (KIND exited) or signal (KIND signal) VALUE.
listed() {
  l_kind=$2
  l_val=$3
  printf '%s\n' "$1" | tr -s ' ' '\n' | (
    while IFS= read -r l_tok; do
      case $l_kind:$l_tok in
        exited:[0-9]*)
          [ "$l_tok" = "$l_val" ] && exit 0
          ;;
        exited:SIG*) ;;
        exited:?*)
          l_num=$(status_code "$l_tok")
          [ "$l_num" = "$l_val" ] && exit 0
          ;;
        signal:SIG*)
          [ "${l_tok#SIG}" = "$l_val" ] && exit 0
          ;;
        *) ;;
      esac
    done
    exit 1
  )
}

decide() {
  type=simple
  succ=
  prevent=
  force=
  while [ "$#" -gt 0 ]; do
    case $1 in
      -t)
        type=$2
        shift 2
        ;;
      -S)
        succ=$2
        shift 2
        ;;
      -P)
        prevent=$2
        shift 2
        ;;
      -F)
        force=$2
        shift 2
        ;;
      *) break ;;
    esac
  done
  policy=$1
  cause=$2
  detail=${3-}
  if [ "$type" = oneshot ]; then
    case $policy in
      always | on-success)
        printf 'Restart=%s is rejected for Type=oneshot\n' "$policy" >&2
        return 2
        ;;
      *) ;;
    esac
  fi
  # result: the $SERVICE_RESULT value; category: the row of Table 1.
  case $cause in
    exited)
      if [ "$detail" = 0 ] || listed "$succ" exited "$detail"; then
        result=success
        category=clean
      else
        result=exit-code
        category=exitcode
      fi
      ;;
    killed | dumped)
      case $detail in
        HUP | INT | TERM | PIPE) clean_signal=1 ;;
        *) clean_signal=0 ;;
      esac
      if [ "$type" = oneshot ]; then clean_signal=0; fi
      if [ "$clean_signal" -eq 1 ] || listed "$succ" signal "$detail"; then
        result=success
        category=clean
      elif [ "$cause" = dumped ]; then
        result=core-dump
        category=signal
      else
        result=signal
        category=signal
      fi
      ;;
    timeout)
      result=timeout
      category=timeout
      ;;
    watchdog)
      result=watchdog
      category=watchdog
      ;;
    oom-kill)
      result=oom-kill
      category=oom
      ;;
    *)
      printf 'unknown cause: %s\n' "$cause" >&2
      return 2
      ;;
  esac
  case $policy:$category in
    no:*) restart=no ;;
    always:*) restart=yes ;;
    on-success:clean) restart=yes ;;
    on-failure:exitcode | on-failure:signal | on-failure:timeout | on-failure:watchdog | on-failure:oom) restart=yes ;;
    on-abnormal:signal | on-abnormal:timeout | on-abnormal:watchdog | on-abnormal:oom) restart=yes ;;
    on-abort:signal) restart=yes ;;
    on-watchdog:watchdog) restart=yes ;;
    on-success:* | on-failure:* | on-abnormal:* | on-abort:* | on-watchdog:*) restart=no ;;
    *)
      printf 'unknown Restart= value: %s\n' "$policy" >&2
      return 2
      ;;
  esac
  kind=
  case $cause in
    exited) kind=exited ;;
    killed | dumped) kind=signal ;;
    *) ;;
  esac
  if [ -n "$kind" ]; then
    prevented=0
    forced=0
    if listed "$prevent" "$kind" "$detail"; then prevented=1; fi
    if listed "$force" "$kind" "$detail"; then forced=1; fi
    if [ "$prevented" -eq 1 ] && [ "$forced" -eq 1 ]; then
      printf "status is in both RestartPreventExitStatus= and RestartForceExitStatus=; the man page does not define the winner\n" >&2
      return 2
    fi
    if [ "$prevented" -eq 1 ]; then restart=no; fi
    if [ "$forced" -eq 1 ]; then restart=yes; fi
  fi
  printf 'result=%s\nrestart=%s\n' "$result" "$restart"
}

# selftest: for every exit status 0..255 that has a name, check that the name maps back to the status;
# print the number of named statuses.
selftest() {
  s_n=0
  s_named=0
  while [ "$s_n" -le 255 ]; do
    s_name=$(status_name "$s_n")
    if [ "$s_name" != - ]; then
      s_back=$(status_code "$s_name")
      if [ "$s_back" != "$s_n" ]; then
        printf "mismatch: %s -> %s -> %s\n" "$s_n" "$s_name" "$s_back"
        return 1
      fi
      s_named=$((s_named + 1))
    fi
    s_n=$((s_n + 1))
  done
  printf "named=%s\n" "$s_named"
}

mode=${1-}
[ "$#" -gt 0 ] && shift
case $mode in
  decide) decide "$@" ;;
  name) status_name "$1" ;;
  code) status_code "$1" ;;
  selftest) selftest ;;
  *)
    printf 'usage: %s decide|name|code ...\n' "$0" >&2
    exit 2
    ;;
esac
