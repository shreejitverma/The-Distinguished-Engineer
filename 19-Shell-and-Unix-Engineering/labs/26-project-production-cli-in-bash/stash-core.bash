# shellcheck shell=bash
# shellcheck disable=SC2034 # opt_*, cfg_*, and src_* are read through indirect expansion and printf -v
# stash-core.bash: the stash CLI, sourced by the stash launcher after its bash check.
#
# Dialect: bash 3.2 and newer (macOS /bin/bash is 3.2.57).
# No associative arrays, mapfile, case-modification expansions, wait -n, or empty-array expansions under set -u.
# No errexit: every failure is handled where it happens and carries its own exit status.
#
# Exit status contract (also printed by `stash help`):
#   0 success, 1 runtime failure, 2 usage error, 3 key not found, 4 lock timeout,
#   5 bad configuration, 6 key already exists, 128+N death by signal N (HUP, INT, TERM).

set -u
set -o pipefail

readonly STASH_VERSION=1.0.0
readonly E_FAIL=1 E_USAGE=2 E_NOTFOUND=3 E_LOCK=4 E_CONFIG=5 E_EXISTS=6

PROG=${0##*/}
verbosity=1 # 0 errors only, 1 plus warnings, 2 plus info, 3 plus debug
color=auto
opt_store='' opt_lock_timeout='' opt_color=''
cfg_store='' cfg_lock_timeout='' cfg_color=''
store='' lock_timeout='' src_store='' src_lock_timeout='' src_color='' cfg_path='' src_cfg=none
tmp_file='' lock_held=0 child_pid='' got_sig=''

# ---------------------------------------------------------------------------
# Output: stdout carries data, stderr carries diagnostics.

use_color() {
  case $color in
    always) return 0 ;;
    never) return 1 ;;
    *) ;;
  esac
  [ -z "${NO_COLOR-}" ] && [ -t 2 ] && [ "${TERM-}" != dumb ]
}

# log LEVEL TAG MESSAGE: print one diagnostic line on stderr when the verbosity allows it.
log() {
  local lvl=$1 tag=$2 pre='' post='' msg
  shift 2
  [ "$verbosity" -ge "$lvl" ] || return 0
  # Every diagnostic passes through here, so control bytes in user input (ESC, newline, CR, C1) become '?'.
  # Without this a hostile argument could smuggle terminal escapes or forged extra lines into stderr.
  msg=${*//[[:cntrl:]]/?}
  if use_color; then
    case $tag in
      error) pre=$'\033[31m' ;;
      warn) pre=$'\033[33m' ;;
      *) pre=$'\033[2m' ;;
    esac
    post=$'\033[0m'
  fi
  printf '%s: %s%s%s: %s\n' "$PROG" "$pre" "$tag" "$post" "$msg" >&2
}

die() {
  local code=$1
  shift
  log 0 error "$*"
  exit "$code"
}

usage_error() {
  log 0 error "$*"
  printf "Try '%s --help' for usage.\n" "$PROG" >&2
  exit "$E_USAGE"
}

usage() {
  cat <<EOF
Usage: $PROG [GLOBAL OPTIONS] COMMAND [ARGS]

Commands (KEY is 1 to 128 characters of a-z 0-9 . _ -, not starting with . or -):
  set [-n] KEY VALUE    store VALUE under KEY; VALUE - reads standard input; -n fails with status 6 if KEY exists
  get KEY               write the value of KEY to standard output, exactly as stored
  del [-e] KEY          remove KEY; absent is success unless -e is given (then status 3)
  ls [-0] [--format=F]  list keys, sorted bytewise; -0 separates with NUL; F is plain or json
  run [--] CMD [ARG...] run CMD while holding the store lock; exit with its status
  config                print the effective settings and where each came from
  help                  print this text

Global options (before COMMAND):
  -s, --store=DIR         store directory (default: \$XDG_DATA_HOME/stash)
  -t, --lock-timeout=SEC  seconds to wait for the lock (default 10, 0 tries once)
      --color=WHEN        auto, always, or never (auto honors NO_COLOR and a terminal on stderr)
  -v, -vv, -vvv           more diagnostics; -q errors only
  -h, --help              print this text and exit 0
  -V, --version           print the version and exit 0
  --                      end of options

Settings come from, lowest to highest: built-in default, config file, environment, option.
The config file is \$STASH_CONFIG or \$XDG_CONFIG_HOME/stash/config; the environment variables are
STASH_STORE, STASH_LOCK_TIMEOUT, and STASH_COLOR.

Exit status: 0 success, 1 failure, 2 usage error, 3 key not found, 4 lock timeout,
5 bad configuration, 6 key exists, 128+N killed by signal N.
EOF
}

# ---------------------------------------------------------------------------
# Cleanup and signals.

cleanup() {
  [ -z "$tmp_file" ] || rm -f -- "$tmp_file"
  tmp_file=''
  lock_release
}

# die_by_signal SIG: clean up, then terminate by the same signal so the parent sees a signal death.
# If the signal was ignored on entry the kill is a no-op, and the conventional 128+N status is used instead.
die_by_signal() {
  local sig=$1 num
  case $sig in
    HUP) num=1 ;;
    INT) num=2 ;;
    TERM) num=15 ;;
    *) num=1 ;;
  esac
  cleanup
  trap - EXIT "$sig"
  kill -s "$sig" "$$"
  exit $((128 + num))
}

# on_signal SIG: trap action. A bash waiting for a foreground command runs no trap until it finishes
# (POSIX.1-2024 XCU 2.12), so every long child runs in the background under run_child, whose wait returns at once.
# A background child of a shell without job control starts with SIGINT and SIGQUIT ignored (same section),
# so an INT is forwarded as TERM: forwarding INT would be a no-op and the wait would never end.
on_signal() {
  local fwd=$1
  if [ -n "$child_pid" ]; then
    got_sig=$1
    [ "$fwd" != INT ] || fwd=TERM
    kill -s "$fwd" "$child_pid" 2>/dev/null || :
  else
    die_by_signal "$1"
  fi
}

# run_child CMD [ARG...]: run CMD in the background with the caller's standard input, wait for it,
# and return its status. A trapped signal is forwarded to CMD and then ends this process by that signal.
# Window: a signal landing between the fork and the assignment of child_pid cleans up without signaling CMD.
run_child() {
  local rc=0
  "$@" <&0 &
  child_pid=$!
  wait "$child_pid" || rc=$?
  if [ -n "$got_sig" ]; then
    wait "$child_pid" 2>/dev/null || :
    child_pid=''
    die_by_signal "$got_sig"
  fi
  child_pid=''
  return "$rc"
}

# ingest FILE: copy standard input into FILE; exec makes the background process cat itself, so a signal reaches cat.
ingest() {
  exec cat >"$1"
}

# ---------------------------------------------------------------------------
# Configuration: default < config file < environment < option.

# xdg_dir VARNAME RELATIVE: the base directory named by VARNAME if it is an absolute path, else $HOME/RELATIVE.
# The XDG Base Directory Specification says a relative value is invalid and must be ignored.
xdg_dir() {
  local v=${!1-}
  case $v in
    /*)
      printf '%s\n' "$v"
      return 0
      ;;
    *) ;;
  esac
  [ -n "${HOME-}" ] || return 1
  printf '%s\n' "$HOME/$2"
}

trim() {
  local s=$1
  s=${s#"${s%%[![:space:]]*}"}
  s=${s%"${s##*[![:space:]]}"}
  printf '%s' "$s"
}

# check_value NAME VALUE ORIGIN: die with a usage error (flag, env) or a config error (file) if VALUE is invalid.
check_value() {
  local name=$1 value=$2 origin=$3 code=$E_USAGE why=''
  [ "$origin" != config ] || code=$E_CONFIG
  case $name in
    store)
      case $value in
        /*) ;;
        *) why='must be an absolute path' ;;
      esac
      ;;
    lock_timeout)
      case $value in
        '' | *[!0-9]*) why='must be a whole number of seconds' ;;
        *)
          [ "${#value}" -le 4 ] || why='must be at most 9999 seconds'
          ;;
      esac
      ;;
    color)
      case $value in
        auto | always | never) ;;
        *) why='must be auto, always, or never' ;;
      esac
      ;;
    *) why='unknown setting' ;;
  esac
  [ -z "$why" ] || die "$code" "invalid $name from $origin: $value $why"
}

# load_config FILE: parse key=value lines. The file is data, never sourced: nothing in it is expanded or executed.
load_config() {
  local file=$1 line key val lineno=0
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno + 1))
    line=$(trim "$line")
    case $line in
      '' | '#'*) continue ;;
      *=*) ;;
      *) die "$E_CONFIG" "$file:$lineno: expected key=value" ;;
    esac
    key=$(trim "${line%%=*}")
    val=$(trim "${line#*=}")
    case $key in
      store) cfg_store=$val ;;
      lock_timeout) cfg_lock_timeout=$val ;;
      color) cfg_color=$val ;;
      *) die "$E_CONFIG" "$file:$lineno: unknown key: $key" ;;
    esac
  done <"$file"
}

# resolve_setting NAME ENVVAR DEFAULT: set NAME and src_NAME from option, then environment, then config, then DEFAULT.
resolve_setting() {
  local name=$1 envname=$2 default=$3 optv cfgv
  optv=opt_$name
  cfgv=cfg_$name
  if [ -n "${!optv}" ]; then
    check_value "$name" "${!optv}" flag
    printf -v "$name" '%s' "${!optv}"
    printf -v "src_$name" '%s' flag
  elif [ -n "${!envname-}" ]; then
    check_value "$name" "${!envname}" env
    printf -v "$name" '%s' "${!envname}"
    printf -v "src_$name" '%s' env
  elif [ -n "${!cfgv}" ]; then
    check_value "$name" "${!cfgv}" config
    printf -v "$name" '%s' "${!cfgv}"
    printf -v "src_$name" '%s' config
  else
    printf -v "$name" '%s' "$default"
    printf -v "src_$name" '%s' default
  fi
}

settings_init() {
  local default_store='' base
  if [ -n "${STASH_CONFIG-}" ]; then
    if [ ! -r "$STASH_CONFIG" ] || [ ! -f "$STASH_CONFIG" ]; then
      die "$E_CONFIG" "STASH_CONFIG is not a readable file: $STASH_CONFIG"
    fi
    cfg_path=$STASH_CONFIG
    src_cfg='env'
  elif base=$(xdg_dir XDG_CONFIG_HOME .config) && [ -f "$base/stash/config" ] && [ -r "$base/stash/config" ]; then
    cfg_path=$base/stash/config
    src_cfg=default
  fi
  [ -z "$cfg_path" ] || load_config "$cfg_path"
  if base=$(xdg_dir XDG_DATA_HOME .local/share); then
    default_store=$base/stash
  fi
  resolve_setting store STASH_STORE "$default_store"
  resolve_setting lock_timeout STASH_LOCK_TIMEOUT 10
  resolve_setting color STASH_COLOR auto
  [ -n "$store" ] || usage_error 'no store: pass --store, set STASH_STORE, or set HOME'
  while [ "${store%/}" != "$store" ]; do store=${store%/}; done
  [ -n "$store" ] || usage_error 'the store must not be the root directory'
  log 3 debug "store=$store ($src_store) lock_timeout=$lock_timeout ($src_lock_timeout)"
}

# ---------------------------------------------------------------------------
# Store layout: $store/data/KEY (values), $store/tmp/ (staging, same filesystem so rename is atomic), $store/lock/.

# valid_key KEY: 1 to 128 characters from a-z, 0-9, '.', '_' and '-', not starting with '.' or '-'.
# Lowercase only: on a case-insensitive filesystem (the macOS default) the keys B and b would be one file.
# The alphabet is spelled out: a range such as a-z is locale-dependent in some bracket-expression implementations.
valid_key() {
  local k=$1
  if [ -z "$k" ] || [ "${#k}" -gt 128 ]; then
    return 1
  fi
  case $k in
    [.-]*) return 1 ;;
    *[!abcdefghijklmnopqrstuvwxyz0123456789._-]*) return 1 ;;
    *) return 0 ;;
  esac
}

need_key() {
  valid_key "$1" || usage_error "invalid key: $1"
}

ensure_store() {
  # The store holds secrets by design: create it private.
  (umask 077 && mkdir -p -- "$store/data" "$store/tmp") 2>/dev/null \
    || die "$E_FAIL" "cannot create the store at $store"
}

# ---------------------------------------------------------------------------
# The lock: a directory created by mkdir(2), which is atomic and fails with EEXIST if it exists.
# The owner's pid is recorded inside. A lock whose owner no longer exists is stolen by renaming it away first.
# Residual race (shared by every pid-file lock): between reading the pid and the rename, a new owner may appear.

lock_owner() {
  local owner=''
  if [ -f "$store/lock/pid" ]; then
    read -r owner <"$store/lock/pid" || :
  fi
  printf '%s' "$owner"
}

lock_acquire() {
  local waited=0 owner
  while :; do
    if mkdir -- "$store/lock" 2>/dev/null; then
      if printf '%s\n' "$$" >"$store/lock/pid"; then
        lock_held=1
        log 2 info 'lock acquired'
        return 0
      fi
      rmdir -- "$store/lock" 2>/dev/null || :
      die "$E_FAIL" "cannot write the lock owner in $store"
    fi
    owner=$(lock_owner)
    case $owner in
      '' | *[!0-9]*) ;;
      *)
        if ! kill -0 "$owner" 2>/dev/null \
          && mv -- "$store/lock" "$store/lock.stale.$$" 2>/dev/null; then
          rm -rf -- "${store:?}/lock.stale.$$"
          log 1 warn "removed stale lock of dead pid $owner"
          continue
        fi
        ;;
    esac
    if [ "$waited" -ge "$lock_timeout" ]; then
      die "$E_LOCK" "lock held by pid ${owner:-unknown} after ${waited}s"
    fi
    log 2 info "waiting for the lock held by pid ${owner:-unknown}"
    sleep 1
    waited=$((waited + 1))
  done
}

lock_release() {
  local owner
  [ "$lock_held" -eq 1 ] || return 0
  lock_held=0
  # Release only a lock that still names us: after a steal it may belong to someone else.
  owner=$(lock_owner)
  if [ "$owner" = "$$" ]; then
    rm -f -- "$store/lock/pid"
    rmdir -- "$store/lock" 2>/dev/null || :
  fi
}

# ---------------------------------------------------------------------------
# Commands.

cmd_set() {
  local if_absent=0 key value target
  while [ "$#" -gt 0 ]; do
    case $1 in
      -n | --if-absent) if_absent=1 ;;
      --)
        shift
        break
        ;;
      -?*) usage_error "set: unknown option: $1" ;;
      *) break ;;
    esac
    shift
  done
  [ "$#" -eq 2 ] || usage_error 'set: expected KEY VALUE (VALUE - reads standard input)'
  key=$1
  value=$2
  need_key "$key"
  ensure_store
  target=$store/data/$key
  [ ! -d "$target" ] || die "$E_FAIL" "store is damaged: $key is a directory"
  tmp_file=$(mktemp "$store/tmp/set.XXXXXX") || die "$E_FAIL" 'cannot create a temporary file'
  if [ "$value" = - ]; then
    run_child ingest "$tmp_file" || die "$E_FAIL" 'cannot read standard input'
  else
    printf '%s' "$value" >"$tmp_file" || die "$E_FAIL" 'cannot write the temporary file'
  fi
  if [ "$if_absent" -eq 1 ]; then
    # link(2) fails with EEXIST if the name exists, and it publishes a complete file in one step.
    if ln -- "$tmp_file" "$target" 2>/dev/null; then
      log 2 info "created $key"
    elif [ -e "$target" ]; then
      die "$E_EXISTS" "key exists: $key"
    else
      die "$E_FAIL" "cannot create $key"
    fi
  else
    # rename(2) replaces the name in one step: a reader sees the whole old value or the whole new one.
    mv -f -- "$tmp_file" "$target" || die "$E_FAIL" "cannot store $key"
    tmp_file='' # the name is free again: a later cleanup must not delete another process's new file
    log 2 info "stored $key"
  fi
}

cmd_get() {
  local file
  [ "${1-}" != -- ] || shift
  [ "$#" -eq 1 ] || usage_error 'get: expected KEY'
  need_key "$1"
  file=$store/data/$1
  [ -f "$file" ] || die "$E_NOTFOUND" "no such key: $1"
  cat -- "$file"
}

cmd_del() {
  local must=0 file
  while [ "$#" -gt 0 ]; do
    case $1 in
      -e | --must-exist) must=1 ;;
      --)
        shift
        break
        ;;
      -?*) usage_error "del: unknown option: $1" ;;
      *) break ;;
    esac
    shift
  done
  [ "$#" -eq 1 ] || usage_error 'del: expected KEY'
  need_key "$1"
  file=$store/data/$1
  if rm -- "$file" 2>/dev/null; then
    log 2 info "deleted $1"
    return 0
  fi
  [ ! -e "$file" ] || die "$E_FAIL" "cannot remove $1"
  log 2 info "absent $1"
  [ "$must" -eq 0 ] || return "$E_NOTFOUND"
  return 0
}

list_keys() {
  local f
  for f in "$store/data"/*; do
    [ -f "$f" ] || continue
    printf '%s\n' "${f##*/}"
  done | LC_ALL=C sort
}

emit_json() {
  local k sep=''
  printf '['
  while IFS= read -r k; do
    printf '%s"%s"' "$sep" "$k"
    sep=,
  done
  printf ']\n'
}

cmd_ls() {
  local nul=0 format=plain
  while [ "$#" -gt 0 ]; do
    case $1 in
      -0 | --null) nul=1 ;;
      --format=*) format=${1#--format=} ;;
      --)
        shift
        break
        ;;
      -?*) usage_error "ls: unknown option: $1" ;;
      *) break ;;
    esac
    shift
  done
  [ "$#" -eq 0 ] || usage_error 'ls: takes no operands'
  case $format in
    plain | json) ;;
    *) usage_error "ls: unknown format: $format" ;;
  esac
  [ "$nul$format" != 1json ] || usage_error 'ls: -0 cannot be combined with --format=json'
  if [ "$format" = json ]; then
    list_keys | emit_json
  elif [ "$nul" -eq 1 ]; then
    list_keys | tr '\n' '\0'
  else
    list_keys
  fi
}

cmd_run() {
  local rc
  [ "${1-}" != -- ] || shift
  [ "$#" -ge 1 ] || usage_error 'run: expected a command'
  ensure_store
  lock_acquire
  # exec runs only external commands, so a user command named like one of this program's functions
  # still runs, and the background process becomes the command itself, so the forwarded signal reaches it.
  # "command --" also skips functions, but bash 3.2 and 4.4 fork once more for it in the background, and the
  # signal then killed only that intermediate shell and orphaned the command (Alpine matrix, 2026-12-03).
  run_child exec -- "$@"
  rc=$?
  lock_release
  return "$rc"
}

cmd_config() {
  [ "$#" -eq 0 ] || usage_error 'config: takes no arguments'
  printf '%s\t%s\t%s\n' store "$store" "$src_store"
  printf '%s\t%s\t%s\n' lock_timeout "$lock_timeout" "$src_lock_timeout"
  printf '%s\t%s\t%s\n' color "$color" "$src_color"
  printf '%s\t%s\t%s\n' config_file "${cfg_path:--}" "$src_cfg"
}

# ---------------------------------------------------------------------------
# Entry point.

stash_main() {
  local cmd
  trap cleanup EXIT
  trap 'on_signal HUP' HUP
  trap 'on_signal INT' INT
  trap 'on_signal TERM' TERM
  while [ "$#" -gt 0 ]; do
    case $1 in
      -h | --help)
        usage
        exit 0
        ;;
      -V | --version)
        printf '%s %s\n' "$PROG" "$STASH_VERSION"
        exit 0
        ;;
      -v | -vv | -vvv) verbosity=$((verbosity + ${#1} - 1)) ;;
      -q | --quiet) verbosity=0 ;;
      -s | --store)
        [ "$#" -ge 2 ] || usage_error "option $1 requires an argument"
        opt_store=$2
        shift
        ;;
      --store=*) opt_store=${1#--store=} ;;
      -t | --lock-timeout)
        [ "$#" -ge 2 ] || usage_error "option $1 requires an argument"
        opt_lock_timeout=$2
        shift
        ;;
      --lock-timeout=*) opt_lock_timeout=${1#--lock-timeout=} ;;
      --color=*) opt_color=${1#--color=} ;;
      --)
        shift
        break
        ;;
      -?*) usage_error "unknown option: $1" ;;
      *) break ;;
    esac
    shift
  done
  [ "$#" -gt 0 ] || usage_error 'missing command'
  cmd=$1
  shift
  case $cmd in
    help)
      usage
      return 0
      ;;
    set | get | del | ls | run | config) ;;
    *) usage_error "unknown command: $cmd" ;;
  esac
  # The option may be a relative path: make it absolute so a store named -x can never be read as an option.
  case $opt_store in
    '' | /*) ;;
    *) opt_store=$PWD/$opt_store ;;
  esac
  settings_init
  "cmd_$cmd" "$@"
  exit $?
}
