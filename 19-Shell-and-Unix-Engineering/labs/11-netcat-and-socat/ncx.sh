#!/bin/sh
# ncx.sh: identify the netcat on PATH and drive it the way each flavor needs.
#
#   ncx.sh flavor              print apple, openbsd, ncat, busybox, traditional, unknown, or none
#                              (none: no such command, so every other mode exits 127)
#   ncx.sh send PORT SECS      copy stdin to 127.0.0.1:PORT and the reply to stdout, asking the
#                              flavor to half-close after stdin EOF (OpenBSD needs -N)
#   ncx.sh send-plain PORT SECS  the same with no EOF option, the way most one-liners are written
#   ncx.sh listen PORT         accept one connection on loopback PORT and copy it to stdout
#
# NC names the command to probe; it defaults to nc and must be a single word.
set -u

nc=${NC:-nc}

flavor() {
  command -v "${nc}" >/dev/null 2>&1 || {
    echo none
    return 0
  }
  out=$(
    "${nc}" -h 2>&1 </dev/null
    "${nc}" --version 2>&1 </dev/null
  ) || true
  case ${out} in
    *Ncat*) echo ncat ;;
    *--apple-*) echo apple ;;
    *BusyBox*) echo busybox ;;
    *"OpenBSD netcat"* | *"usage: nc [-46"*) echo openbsd ;;
    *"[v1.10"*) echo traditional ;;
    *) echo unknown ;;
  esac
}

# need_nc: exit 127, as the shell would for a missing command, when there is no nc to drive.
need_nc() {
  command -v "${nc}" >/dev/null 2>&1 || {
    echo "ncx.sh: ${nc} not found" >&2
    exit 127
  }
}

case ${1-} in
  flavor) flavor ;;
  send)
    [ "$#" -eq 3 ] || exit 64
    need_nc
    case $(flavor) in
      openbsd) exec "${nc}" -N -w "$3" 127.0.0.1 "$2" ;;
      apple | ncat | busybox | traditional) exec "${nc}" -w "$3" 127.0.0.1 "$2" ;;
      *) echo "ncx.sh: unknown nc flavor" >&2 && exit 2 ;;
    esac
    ;;
  send-plain)
    [ "$#" -eq 3 ] || exit 64
    need_nc
    exec "${nc}" -w "$3" 127.0.0.1 "$2"
    ;;
  listen)
    [ "$#" -eq 2 ] || exit 64
    need_nc
    case $(flavor) in
      apple | openbsd | ncat) exec "${nc}" -l 127.0.0.1 "$2" ;;
      busybox | traditional) exec "${nc}" -l -p "$2" ;;
      *) echo "ncx.sh: unknown nc flavor" >&2 && exit 2 ;;
    esac
    ;;
  *)
    echo "usage: ncx.sh flavor | send PORT SECS | send-plain PORT SECS | listen PORT" >&2
    exit 64
    ;;
esac
