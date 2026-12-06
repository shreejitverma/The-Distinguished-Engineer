# shellcheck shell=bash
# Shared bats helpers for the shell labs.
# Load from a lab's test file with: load ../lib/lab
#
# LAB_SHELL names the shell under test as a command plus optional arguments,
# for example "dash", "busybox ash", or "zsh --emulate sh"; it defaults to "sh".
# labs/run-matrix.sh sets it once per shell in the matrix.
# It is split on spaces only, so a shell path must not contain a space.

# lab_shell_words: split LAB_SHELL into the array LAB_SHELL_WORDS (no globbing, no quote parsing).
lab_shell_words() {
  IFS=' ' read -r -a LAB_SHELL_WORDS <<<"${LAB_SHELL:-sh}"
}

# run_lab SCRIPT [ARG...]: run a lab script under the shell under test, through bats `run`.
run_lab() {
  lab_shell_words
  run "${LAB_SHELL_WORDS[@]}" "$@"
}

# run_lab_c CODE [NAME [ARG...]]: run inline code under the shell under test, like `sh -c`.
run_lab_c() {
  lab_shell_words
  run "${LAB_SHELL_WORDS[@]}" -c "$@"
}

# lab_poll SECONDS CMD [ARG...]: retry CMD every 0.1 s until it succeeds; fail after SECONDS.
lab_poll() {
  local tries=$(($1 * 10))
  shift
  until "$@"; do
    tries=$((tries - 1))
    [ "$tries" -gt 0 ] || return 1
    sleep 0.1
  done
}

# lab_shell_family: print the family of the shell under test, detected from the shell itself:
# bash, zsh, zsh-sh (zsh emulating sh), yash, busybox, posh, mksh, ksh93, or, when the shell sets
# no identifying variable, the name of the binary the command resolves to (so "sh" that is a
# symlink to dash reports dash, and Debian's "busybox ash" reports busybox).
lab_shell_family() {
  local family path real
  lab_shell_words
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  family=$("${LAB_SHELL_WORDS[@]}" -c '
    if [ -n "${BASH_VERSION-}" ]; then echo bash
    elif [ -n "${ZSH_VERSION-}" ]; then
      if [ "$(emulate)" = sh ]; then echo zsh-sh; else echo zsh; fi
    elif [ -n "${YASH_VERSION-}" ]; then echo yash
    elif [ -n "${BB_ASH_VERSION-}" ]; then echo busybox
    elif [ -n "${POSH_VERSION-}" ]; then echo posh
    else
      case ${KSH_VERSION-} in
        *MIRBSD*) echo mksh ;;
        *93*) echo ksh93 ;;
        "") echo unknown ;;
        *) echo ksh ;;
      esac
    fi' 2>/dev/null) || family=unknown
  if [ "$family" = unknown ]; then
    path=$(command -v "${LAB_SHELL_WORDS[0]}") || path=${LAB_SHELL_WORDS[0]}
    real=$(readlink -f "$path" 2>/dev/null) || real=$path
    family=${real##*/}
  fi
  printf '%s\n' "$family"
}

# lab_shell_version: print the version string the shell under test reports about itself, or "n/a".
lab_shell_version() {
  local version
  lab_shell_words
  # shellcheck disable=SC2016 # these expansions belong to the shell under test
  version=$("${LAB_SHELL_WORDS[@]}" -c '
    printf "%s\n" "${BASH_VERSION:-${ZSH_VERSION:-${YASH_VERSION:-${BB_ASH_VERSION:-${POSH_VERSION:-${KSH_VERSION-}}}}}}"
  ' 2>/dev/null) || version=""
  printf '%s\n' "${version:-n/a}"
}

# lab_dash_version: identify the dash binary under test by its installation metadata.
lab_dash_version() {
  local path real prefix version=${LAB_DASH_VERSION:-}
  if [ -n "$version" ]; then
    printf '%s\n' "$version"
    return
  fi

  lab_shell_words
  path=$(command -v "${LAB_SHELL_WORDS[0]}") || path=${LAB_SHELL_WORDS[0]}
  real=$(readlink -f "$path" 2>/dev/null) || real=$path
  case $real in
    */Cellar/dash-shell/*/bin/dash)
      version=${real%/bin/dash}
      version=${version##*/}
      ;;
    /nix/store/*-dash-*/bin/dash)
      version=${real%/bin/dash}
      version=${version##*/}
      version=${version#*-dash-}
      ;;
    /bin/dash | /usr/bin/dash)
      case $(uname -s) in
        Darwin) version=apple ;;
        Linux)
          if command -v dpkg-query >/dev/null 2>&1; then
            # shellcheck disable=SC2016 # ${Version} is the dpkg-query format field
            version=$(dpkg-query -W -f='${Version}' dash 2>/dev/null) || version=
          elif command -v apk >/dev/null 2>&1; then
            version=$(apk list -I dash 2>/dev/null) || version=
            version=${version%% *}
            version=${version#dash-}
          fi
          ;;
        *) ;;
      esac
      ;;
    *)
      if command -v brew >/dev/null 2>&1 && prefix=$(brew --prefix) && [ "$path" = "$prefix/bin/dash" ]; then
        version=$(brew list --versions dash-shell 2>/dev/null) || version=
        version=${version#dash-shell }
        case $version in *[[:space:]]*) version= ;; *) ;; esac
      fi
      ;;
  esac
  if [ -z "$version" ]; then
    printf 'unknown dash build at "%s": set LAB_DASH_VERSION\n' "$real" >&2
    return 1
  fi
  printf '%s\n' "$version"
}

# lab_dash_lineage: classify the escape syntax in the version returned by lab_dash_version.
lab_dash_lineage() {
  local version major minor patch
  local release='^([0-9]{1,8})\.([0-9]{1,8})\.([0-9]{1,8})(\.[0-9]+)*'
  version=$(lab_dash_version) || return 1
  if [ "$version" = apple ]; then
    printf 'upstream-old\n'
  elif [[ $version =~ ^0\.5\.12-[0-9]+([+.~a-zA-Z][+.~a-zA-Z0-9]*)?$ ]]; then
    printf 'debian-patch\n'
  elif [[ $version =~ ${release}(-r[0-9]+|_[0-9]+|-[0-9][+.~a-zA-Z0-9]*)?$ ]]; then
    major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[3]}
    if [ "$major" -gt 0 ] || [ "$minor" -gt 5 ] || { [ "$minor" -eq 5 ] && [ "$patch" -ge 13 ]; }; then
      printf 'upstream-new\n'
    else
      printf 'upstream-old\n'
    fi
  else
    printf 'unknown dash build "%s": set LAB_DASH_VERSION\n' "$version" >&2
    return 1
  fi
}

# lab_dash_pipefail: predict support independently of the shell's answer.
# Debian backported pipefail in 0.5.12-7, after Ubuntu's 0.5.12-6ubuntu5.
lab_dash_pipefail() {
  local version lineage
  version=$(lab_dash_version) || return 1
  if [[ $version =~ ^0\.5\.12-([0-9]+)([^0-9].*)?$ ]] && [ "${BASH_REMATCH[1]}" -ge 7 ]; then
    printf 'yes\n'
    return
  fi
  lineage=$(LAB_DASH_VERSION=$version lab_dash_lineage) || return 1
  case $lineage in
    upstream-new) printf 'yes\n' ;;
    upstream-old | debian-patch) printf 'no\n' ;;
    *) return 1 ;;
  esac
}

# lab_awk_flavor [CMD...]: print the implementation behind an awk command (default: awk) as
# gawk, mawk, onetrue, busybox, or unknown. The shell under test never changes which awk runs,
# so awk labs assert per-implementation behavior with this instead of lab_shell_family.
lab_awk_flavor() {
  local out
  [ "$#" -gt 0 ] || set -- awk
  out="$("$@" --version 2>&1 </dev/null) $("$@" -W version 2>&1 </dev/null)" || true
  case $out in
    *"GNU Awk"*) echo gawk ;;
    *mawk*) echo mawk ;;
    *BusyBox*) echo busybox ;;
    *"awk version 20"*) echo onetrue ;;
    *) echo unknown ;;
  esac
}

# lab_awks: print each awk implementation installed here, one command per line
# (for example "awk", "gawk", "original-awk", or "busybox awk"), so a lab can loop over them.
lab_awks() {
  local cmd
  for cmd in awk gawk mawk original-awk nawk; do
    if command -v "$cmd" >/dev/null 2>&1; then
      printf '%s\n' "$cmd"
    fi
  done
  if command -v busybox >/dev/null 2>&1 && busybox awk 'BEGIN { exit 0 }' >/dev/null 2>&1; then
    printf '%s\n' "busybox awk"
  fi
}
