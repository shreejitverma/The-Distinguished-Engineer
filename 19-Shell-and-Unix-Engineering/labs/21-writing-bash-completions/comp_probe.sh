#!/bin/sh
# comp_probe.sh: start an interactive bash on a pseudo-terminal, type a scenario at it, and report
# what the completion engine did.
# Usage: comp_probe.sh CASE SHELL [ARG...]
# PROBE names the compiled comp_pty; the scratch directory is made under BATS_TEST_TMPDIR.
# Output, one prefixed line each: READY: 1, then LOG: (one line per completion-function call),
# OUT: (one line per command that ran) and SCREEN: (what the terminal showed after the prompt).
# Example: PROBE=./comp_pty comp_probe.sh demo-basic bash
#   READY: 1
#   LOG: args=<demo><bu><demo> point=7 cword=1 type=9 key=9 line=<demo bu> words=<demo bu>
#   OUT: ran 1 args: <build>
#   SCREEN: demo build

set -e

if [ "$#" -lt 2 ]; then
  printf 'usage: %s CASE SHELL [ARG...]\n' "$0" >&2
  exit 2
fi
mode=$1
shift

here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d "${BATS_TEST_TMPDIR:-${PWD}}/probe.XXXXXX")
mkdir "${dir}/home"
: >"${dir}/log"
: >"${dir}/out"
: >"${dir}/zebra.txt"
: >"${dir}/my file"
: >"${dir}/myother"

# The scenario the rcfile sets up (rcase), the status the lazy loader returns, and up to five
# chunks of keys; the probe waits for the shell to go quiet after each chunk.
loader_status=0
rcase=${mode}
case ${mode} in
  loader-124)
    loader_status=124
    rcase=loader
    ;;
  loader-0) rcase=loader ;;
  demo-* | mid-word | path-command | read-e | read-E) rcase=demo ;;
  *) ;;
esac

k1='' k2='' k3='' k4='' k5=''
unset k2 k3 k4 k5
# shellcheck disable=SC2016,SC2089 # the typed keys keep $ and quotes literal: the shell on the terminal expands them
case ${mode} in
  demo-basic)
    k1='demo bu\t'
    k2='\r'
    ;;
  demo-format)
    k1='demo --format ya\t'
    k2='\r'
    ;;
  demo-output)
    k1='demo --out\t'
    k2='zeb\t'
    k3='\r'
    ;;
  demo-double-tab)
    k1='demo --ver'
    k2='\t'
    k3='\t'
    ;;
  mid-word)
    k1='demo --version'
    k2='\e[D\e[D\e[D'
    k3='\t'
    k4='\r'
    ;;
  path-command) k1='./demo --ve\t' ;;
  types)
    k1='demo --ver'
    k2='\t'
    k3='\t'
    k4='\e?'
    k5='\x18m'
    ;;
  types-show-all) k1='demo --ver\t' ;;
  types-insert) k1='demo --ve\e*' ;;
  progcomp-off)
    k1='demo --ve\t'
    k2='\r'
    ;;
  alias-on | alias-off) k1='dalias --ve\t' ;;
  read-e | read-E)
    k1="read -${mode#read-} -p 'IN> ' v"'\r'
    k2='demo --ve\t'
    k3='\r'
    k4='printf "got<%s>\\n" "$v" >>"$PROBE_OUT"\r'
    ;;
  quote-none | quote-filenames | quote-noquote)
    k1='fcmd my\t'
    k2='\r'
    ;;
  nosort-on | nosort-off)
    k1='scmd \t'
    k2='\t'
    ;;
  unfiltered)
    k1='zcmd a\t'
    k2='\r'
    ;;
  default-on | default-off)
    k1='dcmd zeb\t'
    k2='\r'
    ;;
  loader-124 | loader-0)
    k1='lazy xa\t'
    k2='\r'
    k3='lazy xb\t'
    k4='\r'
    ;;
  retry-loop) k1='lazy a\t' ;;
  cmd)
    k1='ccmd cmdal\t'
    k2='\r'
    ;;
  colon-default | colon-removed)
    k1='hcmd host:po\t'
    k2='\r'
    ;;
  empty-initial)
    k1='\t'
    k2='dem\t'
    ;;
  missing-function)
    k1='fcmd a\t'
    k2='\r'
    ;;
  leak)
    k1='fcmd a\t'
    k2='\r'
    k3='printf "IFSLEN%d\\n" "${#IFS}" >>"$PROBE_OUT"\r'
    ;;
  *)
    printf '%s: unknown case %s\n' "$0" "${mode}" >&2
    exit 2
    ;;
esac

status=0
# A bash started as sh runs in POSIX mode, where an interactive shell ignores --rcfile and reads
# the file named by ENV instead; a bash started as bash ignores ENV. Passing both loads the rcfile
# in either mode.
# shellcheck disable=SC2086,SC2090,SC2248 # each ${kN+"k:${kN}"} is either one quoted word or nothing
transcript=$(cd "${dir}" && env -i PATH="${PATH}" HOME="${dir}/home" TERM=xterm INPUTRC=/dev/null \
  ENV="${here}/probe-rc.bash" PROBE_DIR="${here}" PROBE_CASE="${rcase}" PROBE_LOG="${dir}/log" PROBE_OUT="${dir}/out" \
  PROBE_LOADER_STATUS="${loader_status}" \
  "${PROBE}" "k:${k1}" ${k2+"k:${k2}"} ${k3+"k:${k3}"} ${k4+"k:${k4}"} ${k5+"k:${k5}"} \
  -- "$@" --noprofile --rcfile "${here}/probe-rc.bash" -i) || status=$?

printf '%s\n' "${transcript}" | sed -n -e 's/^ready=\(.*\)$/READY: \1/p'
sed -e 's/^/LOG: /' "${dir}/log"
sed -e 's/^/OUT: /' "${dir}/out"
printf '%s\n' "${transcript}" | sed -e '/^ready=/d' -e 's/^/SCREEN: /'
exit "${status}"
