#!/bin/sh
# perf-gate: say whether an unprivileged perf scope is allowed under kernel.perf_event_paranoid,
# using the checks in kernel/events/core.c: perf_allow_kernel() denies when paranoid > 1,
# perf_allow_cpu() when paranoid > 0, perf_allow_tracepoint() when paranoid > -1, each unless
# the caller has CAP_PERFMON (modelled here by -c).
# Usage: perf-gate.sh [-f PARANOID_FILE] [-c] SCOPE
#   SCOPE: count-user | profile-user | profile-kernel | system-wide | tracepoint
# Exit 0 allowed, 1 denied, 2 usage error or no perf_event support (the paranoid file is absent,
# which perf_event_open(2) documents as the official test for support).
file=/proc/sys/kernel/perf_event_paranoid
cap=no
while getopts f:c opt; do
  case $opt in
    f) file=$OPTARG ;;
    c) cap=yes ;;
    *)
      printf 'usage: perf-gate.sh [-f PARANOID_FILE] [-c] SCOPE\n' >&2
      exit 2
      ;;
  esac
done
shift $((OPTIND - 1))
if [ "$#" -ne 1 ]; then
  printf 'usage: perf-gate.sh [-f PARANOID_FILE] [-c] SCOPE\n' >&2
  exit 2
fi
scope=$1

if [ ! -r "$file" ]; then
  printf 'scope=%s verdict=unsupported reason=no-%s\n' "$scope" "$file"
  exit 2
fi
paranoid=$(cat "$file")
case $paranoid in
  -1 | [0-9] | [0-9][0-9]) ;;
  *)
    printf 'perf-gate: unexpected paranoid value: %s\n' "$paranoid" >&2
    exit 2
    ;;
esac

# need = the highest paranoid level at which the scope is still allowed without CAP_PERFMON.
case $scope in
  count-user | profile-user) need=99 ;;
  profile-kernel)
    need=1
    errno=EACCES
    ;;
  system-wide)
    need=0
    errno=EACCES
    ;;
  tracepoint)
    need=-1
    errno=EPERM
    ;;
  *)
    printf 'perf-gate: unknown scope: %s\n' "$scope" >&2
    exit 2
    ;;
esac

if [ "$cap" = yes ] || [ "$paranoid" -le "$need" ]; then
  printf 'scope=%s paranoid=%s cap=%s verdict=allow\n' "$scope" "$paranoid" "$cap"
  exit 0
fi
printf 'scope=%s paranoid=%s cap=%s verdict=deny errno=%s max_paranoid=%s\n' \
  "$scope" "$paranoid" "$cap" "$errno" "$need"
exit 1
