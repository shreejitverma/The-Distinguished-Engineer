#!/bin/sh
# env-scrub.sh: the two environment filters Homebrew applies, as POSIX sh.
#
# Usage:
#   env-scrub.sh sensitive NAME...   print "NAME yes|no": would EnvSensitive#sensitive? clear it
#   env-scrub.sh filter              print the environment `bin/brew` would hand to brew.sh, sorted
#
# `sensitive` is the regexp /(cookie|key|token|password|passphrase|auth)/i from
# Library/Homebrew/extend/ENV/sensitive.rb, written as a case over the lowercased name.
# `filter` is the allowlist loop of bin/brew: it resets PATH, keeps a fixed list of names plus every
# HOMEBREW_* name, skips empty values, and under CI keeps GITHUB_* names except those containing TOKEN.
# bin/brew is bash and uses ${!VAR} indirection; this translation reads values through eval after
# checking that the name is a plain identifier.
set -u

mode=${1-}

# value_of NAME: print the value of the variable NAME (empty if unset or if NAME is not an identifier).
value_of() {
  case $1 in
    *[!A-Za-z0-9_]* | [0-9]* | "") return 1 ;;
    *) ;;
  esac
  eval "printf '%s' \"\${$1-}\""
}

# names PREFIX: print the name of every variable in the environment that starts with PREFIX.
names() {
  all_env=$(env) || return 1
  printf '%s\n' "$all_env" | sed -n "s/^\\($1[A-Za-z0-9_]*\\)=.*/\\1/p"
}

case $mode in
  sensitive)
    shift
    for name in ${1+"$@"}; do
      lower=$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')
      case $lower in
        *cookie* | *key* | *token* | *password* | *passphrase* | *auth*) echo "$name yes" ;;
        *) echo "$name no" ;;
      esac
    done
    ;;
  filter)
    # The names are read first: after the PATH reset below, `env` and `sed` are looked up in the new PATH.
    homebrew_names=$(names HOMEBREW_)
    github_names=$(names GITHUB_)
    # bin/brew resets PATH before it reads any value, so the caller's PATH never reaches brew.sh.
    PATH=/usr/bin:/bin:/usr/sbin:/sbin
    set --
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      value=$(value_of "$name")
      [ -n "$value" ] || continue
      set -- ${1+"$@"} "$name=$value"
    done <<LIST
BAT_CONFIG_PATH
BAT_THEME
HOME
SHELL
PATH
TERM
TERMINFO
TERMINFO_DIRS
COLUMNS
DISPLAY
LOGNAME
USER
CI
SSH_AUTH_SOCK
SUDO_ASKPASS
http_proxy
https_proxy
ftp_proxy
no_proxy
all_proxy
HTTPS_PROXY
FTP_PROXY
ALL_PROXY
$homebrew_names
LIST
    if [ -n "${CI-}" ]; then
      while IFS= read -r name; do
        [ -n "$name" ] || continue
        case $name in
          *TOKEN*) continue ;;
          *) ;;
        esac
        value=$(value_of "$name")
        [ -n "$value" ] || continue
        set -- ${1+"$@"} "$name=$value"
      done <<LIST
$github_names
LIST
    fi
    filtered=$(env -i ${1+"$@"} /usr/bin/env) || exit 1
    printf '%s\n' "$filtered" | sort
    ;;
  *)
    echo "env-scrub.sh: unknown mode: ${mode:-<none>}" >&2
    exit 2
    ;;
esac
