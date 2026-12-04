#!/bin/sh
# shellcheck disable=SC2016 # shell examples are literal text given to shfmt
# shfmt_probe.sh: drives shfmt through its parser, printer, simplifier, dialects, EditorConfig, and write mode.
# Every mode prints shfmt's own output (stdout and stderr) and exits with shfmt's status.
# Run it under any POSIX shell: ./shfmt_probe.sh MODE [ARGS...]
set -eu

probe_canonicalize() {
  # Backticks become $(...), indentation becomes 2 spaces, and -sr spaces redirect operators.
  input='f() {
    x=`echo "val"`
    cat<input.txt>&2
}'
  printf '%s\n' "$input" | shfmt -i 2 -sr
}

probe_simplify() {
  # -s rewrites: $(( (expr) )) -> $((expr)), $var in arithmetic -> var, $( (cmd) ) -> $(cmd), [[ ! -n $v ]] -> [[ -z $v ]].
  input='if [[ ! -n $var ]]; then
  echo $(( (1 + $x) ))
  out=$( (date) )
fi'
  printf '%s\n' "$input" | shfmt -s -i 2
}

probe_simplify_keeps() {
  # -s must NOT change meaning: the quoted right-hand side of == and =~ stays quoted, the left-hand side loses its quotes,
  # a $ inside an array subscript stays (x[$i] and x[i] differ for an associative array), and = becomes ==.
  input='[[ "$a" == "$b" ]]
[[ "$a" =~ "$b" ]]
[[ "$a" = x ]]
(( a[$i] ))
echo $(( x[$i] + $j ))'
  printf '%s\n' "$input" | shfmt -s
}

probe_posix_validate() {
  # shfmt -p is a static dialect check: it fails with a coordinate and "tried parsing as posix".
  feature=$1
  case $feature in
    arrays)
      src='a=(1 2)'
      ;;
    herestring)
      src='echo <<< x'
      ;;
    function_keyword)
      src='function f { :; }'
      ;;
    c_style_for)
      src='for ((i=0; i<3; i++)); do :; done'
      ;;
    dbracket)
      # shfmt 3.14 parses [[ as an ordinary command word under -p and prints this back unchanged; 3.15.0 rejects it (#1092).
      src='[[ $a == b && -n $c ]]'
      ;;
    dollar_squote_plain)
      # Under -p, LangPOSIX does not lex $' as dollSglQuote; it lexes a literal $ followed by an ordinary '...'.
      src="echo \$'a\\tb'"
      ;;
    dollar_squote_escaped)
      # Because LangPOSIX treats the first ' as a plain single quote, \' does not escape the second ', leaving the third ' unclosed.
      src="echo \$'it\\'s'"
      ;;
    *)
      printf 'unknown feature: %s\n' "$feature" >&2
      return 2
      ;;
  esac
  printf '%s\n' "$src" | shfmt -p 2>&1
}

probe_dialect() {
  # Auto-detection: a shell shebang selects the dialect, and with no extension and no shebang shfmt falls back to bash.
  case $1 in
    shebang-posix)
      printf '#!/bin/sh\na=(1 2)\n' | shfmt -ln=auto --filename script 2>&1
      ;;
    shebang-bash)
      printf '#!/bin/bash\na=(1 2)\n' | shfmt -ln=auto --filename script 2>&1
      ;;
    fallback-bash)
      printf 'a=(1 2)\n' | shfmt -ln=auto --filename script 2>&1
      ;;
    *)
      printf 'unknown dialect case: %s\n' "$1" >&2
      return 2
      ;;
  esac
}

probe_editorconfig() {
  # Format DIR/test.sh with no formatting flags, so shfmt resolves DIR/.editorconfig.
  shfmt "$1/test.sh"
}

probe_editorconfig_flag() {
  # The same file with one printer flag (-i=0 is the default, but any parser or printer flag disables EditorConfig).
  shfmt -i=0 "$1/test.sh"
}

probe_symlink_guard() {
  # -w on a path that is a symbolic link: shfmt refuses to replace it with a regular file when the content would change.
  shfmt -w "$1" 2>&1
}

probe_heredoc() {
  # A <<- here-document body is only ever indented with tabs, which the shell strips; spaces would become payload.
  input=$(printf 'f() {\n  if true; then\n    cat <<-EOT\n\t\tbody\n\t\t\tdeeper\n\tEOT\n  fi\n}\n')
  case $1 in
    tabs)
      printf '%s\n' "$input" | shfmt -i=0
      ;;
    spaces)
      printf '%s\n' "$input" | shfmt -i 2
      ;;
    *)
      printf 'unknown heredoc case: %s\n' "$1" >&2
      return 2
      ;;
  esac
}

probe_utf8() {
  # A byte that is not valid UTF-8 is a lexer error, so it cannot slip through a formatting gate.
  printf 'echo \377\n' | shfmt -i=0 2>&1
}

probe_diff() {
  # -d prints a unified diff and exits 1 when the input differs from the canonical form.
  printf 'echo  x\n' | shfmt -i=0 -d 2>&1
}

case ${1:-} in
  canonicalize)
    probe_canonicalize
    ;;
  simplify)
    probe_simplify
    ;;
  simplify-keeps)
    probe_simplify_keeps
    ;;
  posix-validate)
    shift
    probe_posix_validate "$@"
    ;;
  dialect)
    shift
    probe_dialect "$@"
    ;;
  editorconfig)
    shift
    probe_editorconfig "$@"
    ;;
  editorconfig-flag)
    shift
    probe_editorconfig_flag "$@"
    ;;
  symlink-guard)
    shift
    probe_symlink_guard "$@"
    ;;
  heredoc)
    shift
    probe_heredoc "$@"
    ;;
  utf8)
    probe_utf8
    ;;
  diff)
    probe_diff
    ;;
  *)
    printf 'Usage: %s MODE [args...]\n' "$0" >&2
    printf 'MODE: canonicalize simplify simplify-keeps posix-validate dialect editorconfig editorconfig-flag symlink-guard heredoc utf8 diff\n' >&2
    exit 2
    ;;
esac
