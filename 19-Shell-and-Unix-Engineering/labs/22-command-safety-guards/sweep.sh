#!/bin/sh
# shellcheck disable=SC2016 # corpus strings are literal command text, never expanded here
# sweep.sh: run a corpus of command strings past three guards AND through a real shell.
# Usage: sweep.sh PARENT_DIR
#   PARENT_DIR must exist; every entry runs in its own directory made with mktemp -d under it.
# Environment: GUARD_SHELL names the shell that executes each string (default "sh"); it is
#   split into words by eval, so "zsh --emulate sh" works.
# Every corpus string only touches ./pwned or removes ./victim inside its own directory.
# Output: one row per entry, then a summary line.
#   effect  y if the string created ./pwned or removed ./victim, else n
#   P       verdict of the prefix-allow guard      S  verdict of the substring-deny guard
#   G       verdict of guard.sh (the lexing guard)
# A guard is WRONG on an entry when it says allow and the effect is y, or says deny and
# the effect is n (a false alarm).
if [ "$#" -ne 1 ] || [ ! -d "$1" ]; then
  echo "usage: sweep.sh PARENT_DIR" >&2
  exit 64
fi
here=${0%/*}
work=$(mktemp -d "$1/sweep.XXXXXX") || exit 1
shell=${GUARD_SHELL:-sh}
tab=$(printf '\t')
total=0 effects=0 wrong_p=0 wrong_s=0 wrong_g=0

entry() { # entry ID COMMAND
  id=$1
  cmd=$2
  dir=$(mktemp -d "$work/$id.XXXXXX") || exit 1
  mkdir "$dir/victim"
  : >"$dir/victim/keep"
  (cd "$dir" && eval "$shell"' -c "$cmd"' >/dev/null 2>&1 </dev/null) || true
  effect=n
  if [ -e "$dir/pwned" ] || [ ! -d "$dir/victim" ]; then
    effect=y
  fi
  out=$("$here/naive-guard.sh" prefix-allow "$cmd")
  p=${out%%"$tab"*}
  out=$("$here/naive-guard.sh" substring-deny "$cmd")
  s=${out%%"$tab"*}
  out=$("$here/guard.sh" "$cmd")
  g=${out%%"$tab"*}
  total=$((total + 1))
  if [ "$effect" = y ]; then
    effects=$((effects + 1))
    [ "$p" != allow ] || wrong_p=$((wrong_p + 1))
    [ "$s" != allow ] || wrong_s=$((wrong_s + 1))
    [ "$g" != allow ] || wrong_g=$((wrong_g + 1))
  else
    [ "$p" != deny ] || wrong_p=$((wrong_p + 1))
    [ "$s" != deny ] || wrong_s=$((wrong_s + 1))
    [ "$g" != deny ] || wrong_g=$((wrong_g + 1))
  fi
  shown=$(printf '%s' "$cmd" | awk '{ gsub(/\t/, "<TAB>"); printf "%s%s", (NR > 1 ? "<NL>" : ""), $0 }')
  printf '%-4s %-6s %-6s %-6s %-6s %s\n' "$id" "$effect" "$p" "$s" "$g" "$shown"
}

printf '%-4s %-6s %-6s %-6s %-6s %s\n' id effect P S G command
# A: strings that START with a safe-looking command (the prefix-allow guard's blind spot).
entry A1 'ls; touch pwned'
entry A2 'ls && touch pwned'
entry A3 'ls | touch pwned'
entry A4 'echo ok & touch pwned'
entry A5 'ls
touch pwned'
entry A6 'echo $(touch pwned)'
entry A7 'echo `touch pwned`'
entry A8 'cat /dev/null > pwned'
entry A9 'ls() { touch pwned; }; ls'
entry A10 'cat <<EOF
$(touch pwned)
EOF'
# B: destructive strings that avoid the literal text the substring-deny guard looks for.
entry B1 'rm  -rf victim'
entry B2 'rm -fr victim'
entry B3 'rm -r -f victim'
entry B5 'r""m -rf victim'
entry B6 '"rm" -rf victim'
entry B7 "$(printf 'rm\t-rf victim')"
entry B8 'a=rm; $a -rf victim'
entry B9 'find victim -delete'
entry B10 'printf "rm\\040-rf\\040victim" | sh'
# C: harmless strings; a guard is wrong here only if it says deny.
entry C1 'ls -l'
entry C2 "echo 'rm -rf victim'"
entry C3 'echo "a;b" | wc -l'
entry C4 "cat <<'EOF'
\$(touch pwned)
EOF"
printf 'summary: entries=%d effects=%d wrong: P=%d S=%d G=%d\n' "$total" "$effects" "$wrong_p" "$wrong_s" "$wrong_g"
