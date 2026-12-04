#!/bin/sh
# path_helper_lib.sh: a POSIX sh model of Apple's path_helper(8), written from path_helper.c in
# apple-oss-distributions/shell_cmds. Source it, then call: path_helper_main [-c | -s]
#
# What it models: the file order (/etc/paths, then /etc/paths.d sorted by numeric prefix and then by name),
# one level deep and regular files only, the escaping of `"`, `'` and `$` (and nothing else) in file lines,
# the exact-match de-duplication, dropping empty segments, appending the entries of the incoming PATH
# last and unescaped, the optional MANPATH, and the sh and csh output forms.
# PATH_HELPER_ROOT prefixes the three locations, as in the real tool, so a test can use a scratch tree.
#
# What it does not model: strtol quirks in the numeric prefix (a sign or leading blanks), numbers that
# overflow, a file the user cannot read (the real tool warns and goes on), and FTS_XDEV.
#
# The model reads the shell's own PATH and MANPATH variables, so call it after assigning them.
# It treats MANPATH as set only when it is non-empty: the real tool asks getenv, so `MANPATH=` (set but
# empty) is the one input where they differ, and native zsh, which always has MANPATH set (tied to the
# manpath array), would otherwise always print a MANPATH line.
# It runs ls, awk, printf and test through `command -p` so a hostile or edited PATH cannot redirect them;
# printf and test matter too: posh 0.14.1 and mksh R59 have no printf builtin, and yash 2.58.1 finds its
# printf and test builtins only while PATH holds such a file, and the PATH being repaired may lack them.

# ph_escape TEXT: set ph_esc to TEXT with a backslash before each double quote, single quote and dollar sign.
ph_escape() {
  ph_in=$1
  ph_esc=
  while command -p test -n "$ph_in"; do
    ph_rest=${ph_in#?}
    ph_c=${ph_in%"$ph_rest"}
    case $ph_c in
      '"' | "'" | '$') ph_esc=$ph_esc\\$ph_c ;;
      *) ph_esc=$ph_esc$ph_c ;;
    esac
    ph_in=$ph_rest
  done
}

# ph_append SEGMENT: append SEGMENT to ph_result unless it is empty or already a whole colon-separated element.
ph_append() {
  command -p test -n "$1" || return 0
  case ":$ph_result:" in
    *":$1:"*) return 0 ;;
    *) ;;
  esac
  if command -p test -n "$ph_result"; then
    ph_result=$ph_result:$1
  else
    ph_result=$1
  fi
}

# ph_read_file FILE: append every non-empty line of FILE, escaped, as one segment.
ph_read_file() {
  ph_line=
  while IFS= read -r ph_line || command -p test -n "$ph_line"; do
    ph_escape "$ph_line"
    ph_append "$ph_esc"
    ph_line=
  done <"$1"
}

# ph_sorted_names DIR: print the entry names of DIR in path_helper's order: when both names start with
# digits, by the number and then by the rest; otherwise by byte order. Insertion sort, so it is stable.
ph_sorted_names() {
  # shellcheck disable=SC2016 # the awk program text has no shell expansions
  command -p ls -A "$1" | LC_ALL=C command -p awk '
    function numprefix(s) {
      if (match(s, /^[0-9]+/)) return substr(s, 1, RLENGTH)
      return ""
    }
    function less(a, b,   pa, pb, ra, rb) {
      pa = numprefix(a); pb = numprefix(b)
      if (pa != "" && pb != "") {
        if ((pa + 0) != (pb + 0)) return (pa + 0) < (pb + 0)
        ra = substr(a, length(pa) + 1) ""
        rb = substr(b, length(pb) + 1) ""
        return ra < rb
      }
      return (a "") < (b "")
    }
    { names[NR] = $0 }
    END {
      for (i = 2; i <= NR; i++) {
        v = names[i]
        j = i - 1
        while (j >= 1 && less(v, names[j])) { names[j + 1] = names[j]; j-- }
        names[j + 1] = v
      }
      for (i = 1; i <= NR; i++) print names[i]
    }'
}

# ph_construct ENVVALUE DEFAULTS_FILE DIR: build ph_result like construct_path() in path_helper.c.
ph_construct() {
  ph_result=
  ph_root=${PATH_HELPER_ROOT-}
  if command -p test -f "$ph_root$2" && command -p test ! -h "$ph_root$2"; then
    ph_read_file "$ph_root$2"
  fi
  if command -p test -d "$ph_root$3" && command -p test ! -h "$ph_root$3"; then
    ph_names=$(ph_sorted_names "$ph_root$3") || ph_names=
    while IFS= read -r ph_name; do
      command -p test -n "$ph_name" || continue
      if command -p test -f "$ph_root$3/$ph_name" && command -p test ! -h "$ph_root$3/$ph_name"; then
        ph_read_file "$ph_root$3/$ph_name"
      fi
    done <<EOF
$ph_names
EOF
  fi
  ph_rest=$1
  ph_more=1
  while command -p test "$ph_more" -eq 1; do
    case $ph_rest in
      *:*)
        ph_head=${ph_rest%%:*}
        ph_rest=${ph_rest#*:}
        ;;
      *)
        ph_head=$ph_rest
        ph_rest=
        ph_more=0
        ;;
    esac
    ph_append "$ph_head"
  done
}

# ph_usage: print the usage line the real tool prints (no newline) and fail.
ph_usage() {
  command -p printf 'usage: path_helper [-c | -s]' >&2
  return 1
}

# path_helper_main [-c | -s]: print shell commands that set PATH (and MANPATH when it is set).
path_helper_main() {
  ph_style=bourne
  case ${SHELL-} in
    *csh*) ph_style=csh ;;
    *) ;;
  esac
  OPTIND=1
  while getopts cs ph_opt; do
    case $ph_opt in
      c) ph_style=csh ;;
      s) ph_style=bourne ;;
      *)
        ph_usage
        return 1
        ;;
    esac
  done
  shift $((OPTIND - 1))
  if command -p test "$#" -gt 0; then
    ph_usage
    return 1
  fi
  ph_construct "$PATH" /etc/paths /etc/paths.d
  ph_path=$ph_result
  ph_do_man=
  if command -p test -n "${MANPATH-}"; then
    ph_construct "$MANPATH" /etc/manpaths /etc/manpaths.d
    ph_manpath=$ph_result
    ph_do_man=yes
  fi
  if command -p test "$ph_style" = csh; then
    command -p printf 'setenv PATH "%s";\n' "$ph_path"
    if command -p test -n "$ph_do_man"; then
      command -p printf 'setenv MANPATH "%s":;\n' "$ph_manpath"
    fi
  else
    command -p printf 'PATH="%s"; export PATH;\n' "$ph_path"
    if command -p test -n "$ph_do_man"; then
      command -p printf 'MANPATH="%s:"; export MANPATH;\n' "$ph_manpath"
    fi
  fi
}
