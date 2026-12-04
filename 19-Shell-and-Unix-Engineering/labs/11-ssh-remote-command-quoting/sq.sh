# shellcheck shell=sh
# sq.sh: POSIX single-quote helpers for building a remote command line. Source it: . ./sq.sh
# Each word is wrapped in single quotes and every embedded single quote becomes '\'' (POSIX.1-2024 XCU 2.2.2).

# sq_quote STRING: print STRING as one single-quoted word, with no trailing newline.
sq_quote() {
  sq_rest=$1
  sq_out=
  sq_q=\'
  sq_repl="'\\''"
  while :; do
    case $sq_rest in
      *"$sq_q"*)
        sq_out=$sq_out${sq_rest%%"$sq_q"*}$sq_repl
        sq_rest=${sq_rest#*"$sq_q"}
        ;;
      *) break ;;
    esac
  done
  printf "'%s'" "$sq_out$sq_rest"
}

# sq_cmd WORD...: print each WORD single-quoted and joined by spaces: a command line that
# the next shell splits back into exactly the original words. No trailing newline.
sq_cmd() {
  sq_sep=
  for sq_a in "$@"; do
    printf '%s' "$sq_sep"
    sq_quote "$sq_a"
    sq_sep=' '
  done
}
