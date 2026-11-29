#!/bin/sh
# tracerpid.sh self|child: print the TracerPid line of this shell (self) or of a child process
# (child), read from /proc/PID/status. TracerPid is 0 unless a ptrace tracer is attached.
case ${1-} in
  self)
    # Read with the builtin `read`, so no child process is involved: the status is this shell's.
    while read -r key val; do
      if [ "$key" = "TracerPid:" ]; then
        printf 'tracerpid=%s\n' "$val"
      fi
    done </proc/$$/status
    ;;
  child)
    # sed reads /proc/self, which is sed's own process: a child of this shell.
    # Keeping a command after sed stops a shell that execs a final command in place from
    # making sed the traced process itself.
    rc=0
    sed -n 's/^TracerPid:[[:space:]]*/tracerpid=/p' /proc/self/status || rc=$?
    exit "$rc"
    ;;
  *)
    echo "usage: tracerpid.sh self|child" >&2
    exit 64
    ;;
esac
