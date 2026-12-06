#!/bin/sh
# Probes for ssh_config resolution. Nothing here touches the network:
# every mode runs `ssh -G` (print the resolved configuration) or an `ssh -v`
# whose proxy chain ends in a ProxyCommand that exits at once.
#
#   sshcfg.sh get CONFIG KEY HOST [SSH_ARG...]   value(s) of KEY in the `ssh -G` output, or <unset>
#   sshcfg.sh err CONFIG HOST [SSH_ARG...]       stderr of `ssh -G`, same exit status
#   sshcfg.sh run CONFIG HOST [SSH_ARG...]       stderr of a real (failing) connect, same exit status
#   sshcfg.sh implicit CONFIG HOST               the proxy command lines `ssh -v` reports
set -u
# The optional SSH_ARG list is expanded as ${1+"$@"}: under set -u, posh aborts on a bare "$@"
# when there are no positional parameters ("@: parameter not set").

# strip_cr TEXT: print TEXT without carriage returns (ssh ends its fatal and debug lines with CR LF).
strip_cr() {
  tr -d '\r' <<EOF
$1
EOF
}

mode=${1:-}
[ "$#" -ge 3 ] || {
  printf 'usage: sshcfg.sh get|err|run|implicit CONFIG ...\n' >&2
  exit 2
}
shift
config=$1
shift

case $mode in
  get)
    [ "$#" -ge 2 ] || exit 2
    key=$1
    shift
    host=$1
    shift
    out=$(ssh -G -F "$config" ${1+"$@"} "$host" 2>/dev/null) || exit "$?"
    printf '%s\n' "$out" | awk -v k="$key" '
    $1 == k { sub(/^[^ ]+ ?/, ""); print; found = 1 }
    END { if (!found) print "<unset>" }'
    ;;
  err)
    host=$1
    shift
    err=$(ssh -G -F "$config" ${1+"$@"} "$host" 2>&1 >/dev/null)
    rc=$?
    clean=$(strip_cr "$err")
    printf '%s\n' "$clean" | grep -v '^Pseudo-terminal'
    exit "$rc"
    ;;
  run)
    host=$1
    shift
    err=$(ssh -F "$config" -o BatchMode=yes -o ConnectTimeout=10 ${1+"$@"} "$host" true 2>&1 </dev/null)
    rc=$?
    clean=$(strip_cr "$err")
    printf '%s\n' "$clean"
    exit "$rc"
    ;;
  implicit)
    host=$1
    err=$(ssh -v -F "$config" -o BatchMode=yes -o ConnectTimeout=10 "$host" true 2>&1 </dev/null)
    clean=$(strip_cr "$err")
    printf '%s\n' "$clean" | sed -n -e 's/^debug1: \(Setting implicit ProxyCommand.*\)$/\1/p' -e 's/^debug1: \(Executing proxy command.*\)$/\1/p'
    ;;
  *)
    printf 'sshcfg.sh: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac
