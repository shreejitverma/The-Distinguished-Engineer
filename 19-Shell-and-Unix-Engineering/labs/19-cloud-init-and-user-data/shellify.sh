#!/bin/sh
# shellify: a model of cloudinit.util.shellify(), which turns the runcmd and bootcmd lists
# into one shell script (cloud-init 26.2 cloudinit/util.py).
# Input on stdin, one item per line:
#   str:TEXT          a YAML string item, written to the script unchanged
#   list:ARG<TAB>ARG  a YAML list item, every argument wrapped in single quotes
#   null:             a YAML null item (a comment in the YAML), skipped
# Output: the generated script, which starts with "#!/bin/sh" and has no "set -e".
set -eu

tab=$(printf '\t')

# quote ARG: set QUOTED to ARG in single quotes, each embedded ' written as '\''.
quote() {
  _rest=$1
  _out=
  while :; do
    case $_rest in
      *"'"*)
        _out=$_out${_rest%%"'"*}"'\\''"
        _rest=${_rest#*"'"}
        ;;
      *) break ;;
    esac
  done
  QUOTED="'$_out$_rest'"
}

printf '#!/bin/sh\n'
while IFS= read -r line || [ -n "$line" ]; do
  case $line in
    str:*) printf '%s\n' "${line#str:}" ;;
    list:*)
      rest=${line#list:}
      words=
      while :; do
        case $rest in
          *"$tab"*)
            arg=${rest%%"$tab"*}
            rest=${rest#*"$tab"}
            more=1
            ;;
          *)
            arg=$rest
            more=0
            ;;
        esac
        quote "$arg"
        words=${words:+$words }$QUOTED
        [ "$more" -eq 1 ] || break
      done
      printf '%s\n' "$words"
      ;;
    null:*) ;;
    *)
      echo "shellify: bad item: $line" >&2
      exit 2
      ;;
  esac
done
