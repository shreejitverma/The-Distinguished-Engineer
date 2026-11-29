#!/bin/sh
# execstart-argv.sh: a model of how systemd turns an ExecStart= line into an argv vector.
#
# usage: execstart-argv.sh [-e NAME=VALUE]... 'COMMAND LINE'
#   -e NAME=VALUE   one variable of the unit's environment block, as already unquoted
#                   (what Environment= leaves after systemd.syntax(7) quoting)
#
# Prints "prefix=CHARS" when the executable carries prefix characters (@ - : + ! |), then one
# "[word]" line per resulting argv element. No shell is involved.
#
# The model follows systemd.service(5) "Command lines" and two functions of systemd main
# (config_parse_exec() in src/core/load-fragment.c, which unquotes the line once at load time,
# and replace_env_argv() in src/basic/env-util.c, which substitutes variables at exec time):
#   - a word that is exactly $NAME is replaced by the value split on whitespace, quotes
#     respected and removed, so an unset variable gives zero words;
#   - ${NAME} inside any word is replaced by the exact value (one word); an unset one is empty;
#   - "$$" is one literal "$"; a "$" in any other position stays literal;
#   - the ":" prefix on the executable turns all substitution off;
#   - the whole-line unquoting happens before substitution, so "$NAME" in double quotes still splits.
# Not modelled: specifiers, the "@" argv0 rule, "|" shell wrapping, C escapes other than the few
# listed in tokenize(), and the extended "${NAME:-x}" forms.

LC_ALL=C
export LC_ALL

ENVDATA=

# tokenize STRING: print each word followed by a newline. Quotes may start anywhere in a word,
# are removed, and protect whitespace; a backslash escape is one of \\ \" \' \; \s \t, anything
# else keeps the backslash.
tokenize() {
  t_s=$1
  t_word=
  t_have=0
  t_q=
  while [ -n "$t_s" ]; do
    t_c=${t_s%"${t_s#?}"}
    t_s=${t_s#?}
    if [ "$t_c" = "\\" ] && [ -n "$t_s" ]; then
      t_n=${t_s%"${t_s#?}"}
      t_s=${t_s#?}
      case $t_n in
        \\ | '"' | "'" | ';') t_word=$t_word$t_n ;;
        s) t_word="$t_word " ;;
        t) t_word="$t_word	" ;;
        *) t_word=$t_word$t_c$t_n ;;
      esac
      t_have=1
      continue
    fi
    if [ -n "$t_q" ]; then
      if [ "$t_c" = "$t_q" ]; then t_q=; else t_word=$t_word$t_c; fi
      continue
    fi
    case $t_c in
      '"' | "'")
        t_q=$t_c
        t_have=1
        ;;
      ' ' | '	')
        if [ "$t_have" -eq 1 ]; then
          printf '%s\n' "$t_word"
          t_word=
          t_have=0
        fi
        ;;
      *)
        t_word=$t_word$t_c
        t_have=1
        ;;
    esac
  done
  if [ "$t_have" -eq 1 ]; then printf '%s\n' "$t_word"; fi
}

# valid_name NAME: a valid environment variable name for this model.
valid_name() {
  case $1 in
    '' | [0-9]* | *[!A-Za-z0-9_]*) return 1 ;;
    *) ;;
  esac
  return 0
}

# getvar NAME: set val to the value of NAME in ENVDATA (the last assignment wins);
# return 1 when NAME is not set.
getvar() {
  g_found=1
  val=
  while IFS= read -r g_line; do
    case $g_line in
      "$1="*)
        val=${g_line#*=}
        g_found=0
        ;;
      *) ;;
    esac
  done <<EOF
$ENVDATA
EOF
  return "$g_found"
}

# expand_word WORD: print the argv elements WORD turns into, each as "[element]".
expand_word() {
  e_w=$1
  case $e_w in
    \$\{* | \$\$*) ;;
    '$'*)
      e_name=${e_w#?}
      if valid_name "$e_name" && getvar "$e_name"; then
        tokenize "$val" | while IFS= read -r e_piece; do
          printf '[%s]\n' "$e_piece"
        done
      fi
      return 0
      ;;
    *) ;;
  esac
  e_out=
  e_rest=$e_w
  e_rb='}'
  while [ -n "$e_rest" ]; do
    case $e_rest in
      '$$'*)
        e_out=$e_out'$'
        e_rest=${e_rest#??}
        ;;
      \$\{*)
        e_tail=${e_rest#??}
        case $e_tail in
          *"$e_rb"*)
            e_name=${e_tail%%"$e_rb"*}
            if valid_name "$e_name"; then
              if getvar "$e_name"; then e_out=$e_out$val; fi
              e_rest=${e_tail#*"$e_rb"}
            else
              e_out=$e_out'$'
              e_rest=${e_rest#?}
            fi
            ;;
          *)
            e_out=$e_out'$'
            e_rest=${e_rest#?}
            ;;
        esac
        ;;
      *)
        e_out=$e_out${e_rest%"${e_rest#?}"}
        e_rest=${e_rest#?}
        ;;
    esac
  done
  printf '[%s]\n' "$e_out"
}

while [ "$#" -gt 1 ]; do
  case $1 in
    -e)
      ENVDATA=$ENVDATA$2'
'
      shift 2
      ;;
    *) break ;;
  esac
done
[ "$#" -eq 1 ] || {
  printf 'usage: %s [-e NAME=VALUE]... COMMAND-LINE\n' "$0" >&2
  exit 2
}

# The trailing "x" keeps a final empty word from being stripped with the trailing newline.
words=$(
  tokenize "$1"
  printf x
)
words=${words%x}

printf '%s' "$words" | {
  idx=0
  noexpand=0
  while IFS= read -r w; do
    idx=$((idx + 1))
    if [ "$idx" -eq 1 ]; then
      prefix=
      while :; do
        case $w in
          '@'* | -* | :* | +* | '!'* | '|'*)
            prefix=$prefix${w%"${w#?}"}
            w=${w#?}
            ;;
          *) break ;;
        esac
      done
      case $prefix in
        *:*) noexpand=1 ;;
        *) ;;
      esac
      if [ -n "$prefix" ]; then printf 'prefix=%s\n' "$prefix"; fi
    fi
    if [ "$noexpand" -eq 1 ]; then
      printf '[%s]\n' "$w"
    else
      expand_word "$w"
    fi
  done
}
