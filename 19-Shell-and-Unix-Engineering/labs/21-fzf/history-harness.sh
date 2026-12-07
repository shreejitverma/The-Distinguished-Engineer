#!/bin/sh
# history-harness: run bash's real CTRL-R widget from fzf's bash integration against a known history.
# A stand-in fzf on PATH records what the widget feeds it and "selects" the first record,
# so the pipeline that builds the history list is observable without a terminal.
# Usage: history-harness.sh WORKDIR MODE
#   MODE history-perl  widget run with perl on PATH
#   MODE history-awk   widget run with a PATH that has no perl (the awk fallback)
#   MODE defaults      print __fzf_defaults output
#   MODE cmd           print __fzfcmd output with TMUX_PANE and FZF_TMUX set
#   MODE widgets       print the name of each widget function the script defines, one per line
#   MODE script        only write WORKDIR/fzf.bash and print its path
# WORKDIR must exist and be empty enough to write into; the script writes only there.
# The integration script is `fzf --bash` (0.48.0 and later); an older fzf has no --bash and ships the
# same widgets as key-bindings.bash, which is read from the fzf package (Debian and Ubuntu put it
# under /usr/share/doc/fzf/examples). Either way it is left in WORKDIR/fzf.bash.
work=$1
mode=$2
real_fzf=$(command -v fzf) || {
  echo "history-harness: fzf not found" >&2
  exit 127
}
bash_bin=$(command -v bash) || {
  echo "history-harness: bash not found" >&2
  exit 127
}
sh_bin=$(command -v sh)
mkdir "$work/bin" "$work/tools" || exit 1

# packaged_script: print the path of the key-bindings.bash that the fzf package installed.
packaged_script() {
  command -v dpkg-query >/dev/null 2>&1 || return 1
  files=$(dpkg-query -L fzf 2>/dev/null) || return 1
  printf '%s\n' "$files" | grep -m 1 '/key-bindings\.bash$'
}

# The integration script comes from the real binary, with a clean environment, or from its package.
if env -u FZF_DEFAULT_OPTS -u FZF_DEFAULT_OPTS_FILE "$real_fzf" --bash >"$work/fzf.bash" 2>/dev/null; then
  :
else
  packaged=$(packaged_script) || packaged=
  if [ -z "$packaged" ] || [ ! -f "$packaged" ]; then
    echo "history-harness: fzf has no --bash and no packaged key-bindings.bash was found" >&2
    exit 1
  fi
  cat "$packaged" >"$work/fzf.bash" || exit 1
fi
if [ "$mode" = script ]; then
  printf '%s\n' "$work/fzf.bash"
  exit 0
fi
printf 'ls -l\necho hi\nls -l\nprintf a\n' >"$work/hist"

cat >"$work/bin/fzf" <<STUB
#!$sh_bin
cat >"\$STUB_DIR/stdin"
tr '\\000' '\\n' <"\$STUB_DIR/stdin" | head -n 1
STUB
chmod +x "$work/bin/fzf"

# path_of TOOL: print the first executable file named TOOL on PATH.
# `command -v` is not enough here: it prints a bare name for a builtin, and Alpine's mksh builds in cat.
path_of() {
  rest=$PATH:
  while [ -n "$rest" ]; do
    dir=${rest%%:*}
    rest=${rest#*:}
    if [ -f "${dir:-.}/$1" ] && [ -x "${dir:-.}/$1" ]; then
      printf '%s\n' "${dir:-.}/$1"
      return 0
    fi
  done
  return 1
}

# Tools the widget needs when perl is absent; perl is deliberately not among them.
for tool in awk sort mktemp rm cat tr head; do
  tool_path=$(path_of "$tool") || {
    echo "history-harness: $tool not found" >&2
    exit 127
  }
  ln -s "$tool_path" "$work/tools/$tool"
done

case $mode in
  history-perl)
    command -v perl >/dev/null 2>&1 || {
      echo "history-harness: perl not found" >&2
      exit 127
    }
    search_path="$work/bin:$PATH"
    body='history -r; __fzf_history__'
    ;;
  history-awk)
    search_path="$work/bin:$work/tools"
    body='history -r; __fzf_history__'
    ;;
  defaults)
    search_path="$work/bin:$PATH"
    body='__fzf_defaults "--reverse" "-m"'
    ;;
  cmd)
    search_path="$work/bin:$PATH"
    body='TMUX_PANE=%1 FZF_TMUX=1 __fzfcmd; TMUX_PANE=%1 __fzfcmd; __fzfcmd'
    ;;
  widgets)
    search_path="$work/bin:$PATH"
    # shellcheck disable=SC2016 # the loop is code for the bash that sources the script
    body='for f in __fzf_defaults __fzfcmd __fzf_select__ fzf-file-widget __fzf_cd__ __fzf_history__; do
      if declare -F "$f" >/dev/null; then echo "$f"; fi
    done'
    ;;
  *)
    echo "history-harness: unknown mode $mode" >&2
    exit 2
    ;;
esac

PATH=$search_path STUB_DIR=$work HISTFILE=$work/hist FZF_DEFAULT_OPTS='--cycle' FZF_TMUX_HEIGHT=30% \
  "$bash_bin" --norc --noprofile -i -c ". '$work/fzf.bash'; $body" >"$work/out" 2>/dev/null </dev/null
harness_rc=$?
case $mode in
  history-*)
    selected=$(head -n 1 "$work/out")
    records=$(tr '\000\n\t' '|/>' <"$work/stdin")
    printf 'selected=%s\nrecords=%s\n' "$selected" "$records"
    ;;
  *) cat "$work/out" ;;
esac
exit "$harness_rc"
