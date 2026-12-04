# shellcheck shell=bash
# Helpers shared by the SSH lab tests. Load with: load helpers

# need_openssh TOOL...: skip the test, naming what is missing, when an OpenSSH program it drives is not on PATH.
# Every assertion here is about the real OpenSSH, so there is no substitute to fall back to; a skip is
# counted apart from passes by bats and by run-matrix.sh, so a host without OpenSSH never reads as green.
need_openssh() {
  local tool missing=
  for tool; do
    command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
  done
  [ -z "$missing" ] || skip "OpenSSH is not installed here (missing:$missing)"
}

# ssh_version_major_minor: print "MAJOR MINOR" of the ssh on PATH, from its ssh -V line (OpenSSH_9.6p1 -> "9 6").
ssh_version_major_minor() {
  local line
  line=$(ssh -V 2>&1)
  line=${line#OpenSSH_}
  line=${line%%[!0-9.]*}
  printf '%s %s\n' "${line%%.*}" "${line#*.}"
}

# ssh_at_least MAJOR MINOR: succeed when the ssh on PATH is that release or newer.
ssh_at_least() {
  local major minor
  local vers
  vers=$(ssh_version_major_minor)
  read -r major minor <<<"$vers"
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; }
}

# build_fakesrv: compile fakesrv.c into $BATS_TEST_TMPDIR/fakesrv (a missing compiler fails the test).
build_fakesrv() {
  FAKESRV=$BATS_TEST_TMPDIR/fakesrv
  "${CC:-cc}" -Wall -Wextra -Werror -O1 -o "$FAKESRV" "$BATS_TEST_DIRNAME/fakesrv.c"
}

# start_fakesrv BANNERFILE|-: start the listener in the background; sets SRV_PID, PORT, CAP.
start_fakesrv() {
  local portfile=$BATS_TEST_TMPDIR/port
  CAP=$BATS_TEST_TMPDIR/cap
  rm -f "$portfile" "$CAP"
  "$FAKESRV" "$portfile" "$CAP" "$1" &
  SRV_PID=$!
  lab_poll 5 test -s "$portfile"
  PORT=$(cat "$portfile")
}

# ssh_client [SSH-ARG...]: run the real ssh client against the listener with no config and no prompts.
ssh_client() {
  ssh -F /dev/null -o BatchMode=yes -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null \
    -o ConnectTimeout=5 -p "$PORT" "$@" lab@127.0.0.1 true
}

# stop_fakesrv: wait for the listener to finish (it exits by itself) so no process is left behind.
stop_fakesrv() {
  if [ -n "${SRV_PID-}" ]; then
    wait "$SRV_PID" || true
    SRV_PID=
  fi
}

# kv_is KEY VALUE: succeed when KEY=VALUE appears in $output with exactly that value.
kv_is() {
  local got
  got=$(kv "$1") || return 1
  [ "$got" = "$2" ]
}

# kv_num KEY OP N: numeric test (for example -ge 4) of the value of KEY in $output.
kv_num() {
  local got
  got=$(kv "$1") || return 1
  case $2 in
    -eq) [ "$got" -eq "$3" ] ;;
    -ne) [ "$got" -ne "$3" ] ;;
    -ge) [ "$got" -ge "$3" ] ;;
    -le) [ "$got" -le "$3" ] ;;
    *) return 2 ;;
  esac
}

# kv KEY: print the value of KEY=VALUE from $output (first match).
# shellcheck disable=SC2154 # output is set by the bats run builtin
kv() {
  local line
  while IFS= read -r line; do
    case $line in
      "$1="*)
        printf '%s\n' "${line#*=}"
        return 0
        ;;
      *) ;;
    esac
  done <<<"$output"
  return 1
}
