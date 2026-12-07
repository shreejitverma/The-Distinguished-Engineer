#!/bin/sh
# Classify which Windows-hosted Unix environment a script is running in, and model two small
# translations from the sources the note cites.
#
#   detect_env.sh sysname           what `uname -s` prefix the MSYS2 runtime reports for $MSYSTEM
#                                   (model of get_sysname() in msys2-runtime winsup/cygwin/uname.cc)
#   detect_env.sh classify UNAME_S PROC_VERSION
#                                   cygwin | msys | mingw | wsl2 | linux | other
#   detect_env.sh wslenv VALUE      one line per WSLENV entry: NAME then its flags spelled out
#   detect_env.sh wslmap ROOT PATH  WSL automount path to Windows path (ROOT is wsl.conf automount root)
#
# Detection takes its inputs as arguments so the same code can be tested on any host.

mode=${1:-}

case $mode in
  sysname)
    # MSYSTEM unset or MSYS -> MSYS; CYGWIN -> CYGWIN; any other value containing "32" -> MINGW32;
    # everything else, including the empty string and UCRT64 -> MINGW64.
    if [ -z "${MSYSTEM+set}" ]; then
      echo MSYS
    else
      case $MSYSTEM in
        MSYS) echo MSYS ;;
        CYGWIN) echo CYGWIN ;;
        *32*) echo MINGW32 ;;
        *) echo MINGW64 ;;
      esac
    fi
    ;;
  classify)
    uname_s=${2:?uname -s value}
    proc_version=${3-}
    case $uname_s in
      CYGWIN_NT-*) echo cygwin ;;
      MSYS_NT-*) echo msys ;;
      MINGW32_NT-* | MINGW64_NT-*) echo mingw ;;
      Linux)
        case $proc_version in
          *-microsoft-standard-WSL2*) echo wsl2 ;;
          *) echo linux ;;
        esac
        ;;
      *) echo other ;;
    esac
    ;;
  wslenv)
    value=${2-}
    rest=$value
    while [ -n "$rest" ]; do
      case $rest in
        *:*)
          item=${rest%%:*}
          rest=${rest#*:}
          ;;
        *)
          item=$rest
          rest=
          ;;
      esac
      [ -n "$item" ] || continue
      case $item in
        */*)
          name=${item%%/*}
          flags=${item#*/}
          ;;
        *)
          name=$item
          flags=
          ;;
      esac
      words=
      case $flags in *p*) words="$words path" ;; *) ;; esac
      case $flags in *l*) words="$words list" ;; *) ;; esac
      case $flags in *u*) words="$words wsl-from-win32-only" ;; *) ;; esac
      case $flags in *w*) words="$words win32-from-wsl-only" ;; *) ;; esac
      echo "$name${words:- plain}"
    done
    ;;
  wslmap)
    root=${2:?automount root}
    winpath=${3:?path}
    case $winpath in
      "$root"[a-zA-Z] | "$root"[a-zA-Z]/*)
        tail=${winpath#"$root"}
        letter=$(printf '%s' "$tail" | cut -c1 | tr '[:lower:]' '[:upper:]')
        tail=${tail#?}
        converted=$(printf '%s' "${tail:-/}" | tr '/' '\134')
        printf '%s:%s\n' "$letter" "$converted"
        ;;
      [a-zA-Z]:\\* | [a-zA-Z]:/*)
        letter=$(printf '%s' "$winpath" | cut -c1 | tr '[:upper:]' '[:lower:]')
        tail=${winpath#?:}
        converted=$(printf '%s' "$tail" | tr '\134' '/')
        printf '%s%s%s\n' "$root" "$letter" "$converted"
        ;;
      *) echo unmapped ;;
    esac
    ;;
  *)
    echo "usage: detect_env.sh sysname | classify UNAME_S PROC_VERSION | wslenv VALUE | wslmap ROOT PATH" >&2
    exit 2
    ;;
esac
