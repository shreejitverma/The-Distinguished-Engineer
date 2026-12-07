#!/bin/sh
# fzf-probe: exercise fzf's filter mode, the part of fzf that does not depend on a terminal or a shell.
# Every line is computed from a real fzf run; nothing is a constant.
# Usage: fzf-probe.sh
command -v fzf >/dev/null 2>&1 || {
  echo "fzf-probe: fzf not found" >&2
  exit 127
}
unset FZF_DEFAULT_OPTS FZF_DEFAULT_OPTS_FILE FZF_DEFAULT_COMMAND

# show LABEL TEXT: print LABEL=<the lines of TEXT joined by commas>.
# Each fzf run is captured in a variable first, so no pipeline hides a stage's status in the middle.
show() {
  joined=$(printf '%s\n' "$2" | paste -s -d, -)
  printf '%s=%s\n' "$1" "${joined}"
}

files='main.c
main.h
util.c
README
src/main.c'

# 1. Ranking is by score, not by input order: the input lists the worse match first.
r=$(printf 'fuzzy-blurry-finder\nfuzzyfinder\n' | fzf -f ff)
show rank_ff "${r}"
r=$(printf 'foo-bar\nfoobar\n' | fzf -f foob)
show rank_foob "${r}"

# 2. Exit status: 0 a match, 1 no match, 2 an error.
printf 'a\n' | fzf -f a >/dev/null
s_match=$?
printf 'a\n' | fzf -f zzz >/dev/null
s_none=$?
printf 'a\n' | fzf --no-such-flag >/dev/null 2>&1
s_err=$?
printf 'status=%s,%s,%s\n' "${s_match}" "${s_none}" "${s_err}"

# 3. Extended-search syntax, with --no-sort so the output keeps input order.
r=$(printf '%s\n' "${files}" | fzf -f '.c$' --no-sort)
show suffix "${r}"
r=$(printf '%s\n' "${files}" | fzf -f '^main' --no-sort)
show prefix "${r}"
r=$(printf '%s\n' "${files}" | fzf -f '!main' --no-sort)
show negate "${r}"
r=$(printf '%s\n' "${files}" | fzf -f "'ain" --no-sort)
show exact "${r}"
r=$(printf '%s\n' "${files}" | fzf -f '^main | ^util' --no-sort)
show or "${r}"
# The file list cannot tell '.c$' and "'ain" from a fuzzy match, so these inputs can:
# a fuzzy '.c' also matches a.c.h, and a fuzzy 'ain' also matches a-i-n.
r=$(printf 'a.c.h\na.c\n' | fzf -f '.c$' --no-sort)
show suffix_strict "${r}"
r=$(printf 'a-i-n\nmain\n' | fzf -f "'ain" --no-sort)
show exact_strict "${r}"
r=$(printf 'a-i-n\nmain\n' | fzf -f 'ain' --no-sort)
show fuzzy_ain "${r}"

# 4. Smart case: an all-lowercase query ignores case, a query with an uppercase letter does not.
r=$(printf '%s\n' "${files}" | fzf -f readme)
show smart_lower "${r}"
printf '%s\n' "${files}" | fzf -f Readme >/dev/null
printf 'smart_upper_status=%s\n' "$?"

# 5. Fields: --nth limits what is searched, --accept-nth limits what is printed.
r=$(printf 'alice 30\nbob 25\n' | fzf -f 25 --nth=2)
show nth_hit "${r}"
printf 'alice 30\nbob 25\n' | fzf -f bob --nth=2 >/dev/null
printf 'nth_miss_status=%s\n' "$?"
# --accept-nth is an unknown option (status 2) before 0.60.0; the status is kept because show hides it.
accepted=$(printf 'a:1\nb:2\n' | fzf -f b -d: --with-nth=1 --accept-nth=2 2>/dev/null)
accept_status=$?
show accept_nth "${accepted}"
printf 'accept_nth_status=%s\n' "${accept_status}"

# 6. NUL-delimited records: an item may contain a newline (shown here as / and |).
# NUL-delimited output cannot live in a variable, so tr stays in the pipeline; the records are the check.
r=$(printf 'a\nb\0c\0' | { fzf --read0 --print0 --no-sort -f '' || true; } | tr '\0\n' '|/')
show read0 "${r}"

# 7. FZF_DEFAULT_OPTS is split with shell-words rules; the command line wins over it.
r=$(printf 'one\ntwo\n' | FZF_DEFAULT_OPTS="--filter='o n'" fzf)
show env_quoted "${r}"
r=$(printf 'one\ntwo\n' | FZF_DEFAULT_OPTS='--filter=zzz' fzf -f one)
show env_overridden "${r}"
# The same broken value with a complete command line: from 0.47.0 the error still wins,
# before it the unparsable FZF_DEFAULT_OPTS was dropped without a word and the command line ran.
dropped=$(printf 'one\n' | FZF_DEFAULT_OPTS='--filter="o n' fzf -f one 2>&1)
dropped_status=$?
if [ "${dropped_status}" -ne 0 ]; then
  bad=$(printf 'one\n' | FZF_DEFAULT_OPTS='--filter="o n' fzf 2>&1)
  printf 'env_unterminated_status=%s\n' "$?"
  printf 'env_unterminated_message=%s\n' "${bad}"
fi
printf 'env_unterminated_cli_status=%s\n' "${dropped_status}"
printf 'env_unterminated_cli_output=%s\n' "${dropped}"

# 8. --select-1 and --exit-0 open /dev/tty in NewTerminal, then decide before starting any UI.
r=$(printf 'abc\nabd\n' | fzf -q abc -1 -0)
show select1 "${r}"
printf 'abc\nabd\n' | fzf -q zzz -0 >/dev/null
printf 'exit0_status=%s\n' "$?"
