#!/bin/sh
# A simplified, executable model of the MSYS2 runtime's POSIX-to-Win32 argument conversion.
# Source read: msys2-runtime msys2-3.6.12, winsup/cygwin/msys2_path_conv.cc
# (convert, find_path_start_and_type, ppl_convert) and spawn.cc (the MSYS2_ARG_CONV_EXCL list).
# The real conversion runs inside msys-2.0.dll when an MSYS2 process starts a native Windows program;
# this model covers only the branches named in the note and is NOT a substitute for that code.
#
# usage: msys_pathconv.sh ARG...   prints each converted argument on its own line
# env:   MSYS_NO_PATHCONV      set (even empty) -> no conversion at all
#        MSYS2_ARG_CONV_EXCL   '*' or ';'-separated prefixes that are passed through unchanged
#        LAB_MSYS_ROOT         where the POSIX root lives in Windows form (default C:/msys64)

root=${LAB_MSYS_ROOT:-C:/msys64}

# is_excluded ARG: does MSYS2_ARG_CONV_EXCL ('*' or ';'-separated prefixes) name this argument?
is_excluded() {
  ex_rest=$MSYS2_ARG_CONV_EXCL
  ex_last=
  while [ -z "$ex_last" ]; do
    case $ex_rest in
      *\;*)
        ex_item=${ex_rest%%\;*}
        ex_rest=${ex_rest#*\;}
        ;;
      *)
        ex_item=$ex_rest
        ex_last=1
        ;;
    esac
    if [ "$ex_item" = '*' ]; then
      return 0
    fi
    if [ -n "$ex_item" ]; then
      case $1 in
        "$ex_item"*) return 0 ;;
        *) ;;
      esac
    fi
  done
  return 1
}

# rooted_win PATH: a POSIX absolute path to Windows form with forward slashes.
# '/dev/null' is special-cased to 'nul' (is_special_posix_path); '/c' and '/c/x' are the
# single-letter drive automount; any other path hangs off the MSYS2 root.
rooted_win() {
  case $1 in
    /dev/null) printf '%s' nul ;;
    /[a-zA-Z] | /[a-zA-Z]/*)
      rw_letter=$(printf '%s' "${1#/}" | cut -c1 | tr '[:lower:]' '[:upper:]')
      rw_rest=${1#/?}
      printf '%s' "$rw_letter:${rw_rest:-/}"
      ;;
    *) printf '%s' "$root$1" ;;
  esac
}

# flip_slashes TEXT: forward slashes to backslashes (what subp_convert does for list members).
flip_slashes() {
  printf '%s' "$1" | tr '/' '\134'
}

# unflip TEXT: backslashes to forward slashes (unc_convert and ewp_convert).
unflip() {
  printf '%s' "$1" | tr '\134' '/'
}

# convert_list LIST: a ':'-separated POSIX path list to a ';'-separated Windows list.
convert_list() {
  cl_rest=$1
  cl_out=
  cl_last=
  while [ -z "$cl_last" ]; do
    case $cl_rest in
      *:*)
        cl_item=${cl_rest%%:*}
        cl_rest=${cl_rest#*:}
        ;;
      *)
        cl_item=$cl_rest
        cl_last=1
        ;;
    esac
    case $cl_item in
      /*)
        cl_win=$(rooted_win "$cl_item")
        cl_item=$(flip_slashes "$cl_win")
        ;;
      *) ;;
    esac
    if [ -z "$cl_out" ]; then
      cl_out=$cl_item
    else
      cl_out="$cl_out;$cl_item"
    fi
  done
  printf '%s' "$cl_out"
}

# convert_value TEXT: classify TEXT like find_path_start_and_type and convert it.
# Prefix forms (NAME=VALUE, -X/path, -a,-b,/path) recurse on the part after the delimiter.
convert_value() {
  cv=$1
  case $cv in
    '') printf '%s' "$cv" ;;
    [a-zA-Z]:\\*) printf '%s' "$cv" ;; # SIMPLE_WINDOWS_PATH
    [a-zA-Z]:/*) printf '%s' "$cv" ;;  # SIMPLE_WINDOWS_PATH or WINDOWS_PATH_LIST, copied as is
    /[a-zA-Z]:*) unflip "${cv#/}" ;;   # ESCAPE_WINDOWS_PATH: drop the slash, backslashes to slashes
    //:*) unflip "$cv" ;;              # URL: copied with backslashes turned to slashes
    ///*) unflip "${cv#/}" ;;          # ESCAPED_PATH: ep_convert drops the first slash
    //*/*) unflip "$cv" ;;             # UNC (another '/' follows): copied with backslashes turned to slashes
    //*) unflip "${cv#/}" ;;           # ESCAPED_PATH (no further '/'): '//c' becomes '/c'
    /..*) printf '%s' "$cv" ;;         # a rooted path whose first element is '..' is left alone
    /*) convert_rooted "$cv" ;;
    ./* | ../* | . | ..) printf '%s' "$cv" ;; # RELATIVE_PATH
    -[a-zA-Z]/*)
      cv_head=${cv%%/*}
      cv_tail=$(convert_value "/${cv#*/}")
      printf '%s' "$cv_head$cv_tail"
      ;;
    -*,*)
      cv_head=${cv%%,*}
      cv_tail=$(convert_value "${cv#*,}")
      printf '%s' "$cv_head,$cv_tail"
      ;;
    *://*) printf '%s' "$cv" ;; # URL
    *=*)
      cv_head=${cv%%=*}
      cv_tail=$(convert_value "${cv#*=}")
      printf '%s' "$cv_head=$cv_tail"
      ;;
    *) printf '%s' "$cv" ;;
  esac
}

# convert_rooted TEXT: TEXT starts with a single '/'.
# The first ':' or ';' decides: ';' or ':' not followed by '/', ':' or '.' means a Windows-style
# list (left alone); ':' followed by one of those means a POSIX list (converted element by element).
# A rooted path ends at the first space, and the remainder is copied untouched.
convert_rooted() {
  cr_in=$1
  cr_head=${cr_in%%[:;]*}
  if [ "$cr_head" != "$cr_in" ]; then
    cr_tail=${cr_in#"$cr_head"}
    case $cr_tail in
      :/* | :: | :.*)
        convert_list "$cr_in"
        return
        ;;
      *)
        printf '%s' "$cr_in"
        return
        ;;
    esac
  fi
  case $cr_in in
    *' '*)
      cr_path=${cr_in%% *}
      cr_remainder=${cr_in#"$cr_path"}
      cr_win=$(rooted_win "$cr_path")
      printf '%s%s' "$cr_win" "$cr_remainder"
      ;;
    *) rooted_win "$cr_in" ;;
  esac
}

# should_skip ARG: the early 'leave it alone' rules of find_path_start_and_type.
should_skip() {
  case $1 in
    '~'* | :*) return 0 ;;
    *'`'* | *\'* | *\** | *\?* | *\[* | *\]*) return 0 ;;
    */\~*) return 0 ;;
    *::*) return 0 ;;
    *:./* | *:../*) return 0 ;;
    *@@*) return 0 ;;
    *) return 1 ;;
  esac
}

# needs_conversion ARG: convert() only starts when a '/' or '\' appears before any whitespace.
needs_conversion() {
  case $1 in
    *[/\\]*) ;;
    *) return 1 ;;
  esac
  nc_slash=${1%%/*}
  nc_back=${1%%\\*}
  if [ "${#nc_back}" -lt "${#nc_slash}" ]; then
    nc_slash=$nc_back
  fi
  case $nc_slash in
    *[[:space:]]*) return 1 ;;
    *) return 0 ;;
  esac
}

convert_arg() {
  if [ -n "${MSYS_NO_PATHCONV+set}" ]; then
    printf '%s\n' "$1"
    return
  fi
  if [ -n "${MSYS2_ARG_CONV_EXCL+set}" ] && is_excluded "$1"; then
    printf '%s\n' "$1"
    return
  fi
  if ! needs_conversion "$1" || should_skip "$1"; then
    printf '%s\n' "$1"
    return
  fi
  ca_out=$(convert_value "$1")
  printf '%s\n' "$ca_out"
}

for arg in "$@"; do
  convert_arg "$arg"
done
