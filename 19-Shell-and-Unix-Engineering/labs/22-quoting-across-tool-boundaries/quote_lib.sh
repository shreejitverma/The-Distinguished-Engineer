# shellcheck shell=sh
# Portable single-quote quoting, sourced by quote.sh and hop.sh.
# Written for POSIX sh: no arrays, no printf %q, no $'...', no ${var@Q}.

# sh_quote STRING: print STRING in single quotes, with no trailing newline.
# Every single quote inside STRING is written as '\'' (close, escaped quote, reopen),
# the one sequence that works in every POSIX shell (POSIX.1-2024 XCU 2.2.2 and 2.2.1).
sh_quote() {
  _sq_rest=$1
  _sq_out=
  while :; do
    case $_sq_rest in
      *\'*)
        _sq_out=$_sq_out${_sq_rest%%\'*}"'\\''"
        _sq_rest=${_sq_rest#*\'}
        ;;
      *)
        _sq_out=$_sq_out$_sq_rest
        break
        ;;
    esac
  done
  printf "'%s'" "$_sq_out"
}

# sh_quote_words ARG...: print each ARG quoted, separated by single spaces, no trailing newline.
sh_quote_words() {
  _sq_sep=
  for _sq_arg in "$@"; do
    printf '%s' "$_sq_sep"
    sh_quote "$_sq_arg"
    _sq_sep=' '
  done
}
