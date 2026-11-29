#!/bin/sh
# fzf-probe: exercise fzf's filter mode, the part of fzf that does not depend on a terminal or a shell.
# Every line is computed from a real fzf run; nothing is a constant.
# Usage: fzf-probe.sh
command -v fzf >/dev/null 2>&1 || {
  echo "fzf-probe: fzf not found" >&2
  exit 127
}
unset FZF_DEFAULT_OPTS FZF_DEFAULT_OPTS_FILE FZF_DEFAULT_COMMAND

# show LABEL: print LABEL=<the lines on stdin joined by commas>.
show() {
  joined=$(paste -s -d, -)
  printf '%s=%s\n' "$1" "${joined}"
}

files='main.c
main.h
util.c
README
src/main.c'

# 1. Ranking is by score, not by input order: the input lists the worse match first.
printf 'fuzzy-blurry-finder\nfuzzyfinder\n' | fzf -f ff | show rank_ff
printf 'foo-bar\nfoobar\n' | fzf -f foob | show rank_foob

# 2. Exit status: 0 a match, 1 no match, 2 an error.
printf 'a\n' | fzf -f a >/dev/null
s_match=$?
printf 'a\n' | fzf -f zzz >/dev/null
s_none=$?
printf 'a\n' | fzf --no-such-flag >/dev/null 2>&1
s_err=$?
printf 'status=%s,%s,%s\n' "${s_match}" "${s_none}" "${s_err}"

# 3. Extended-search syntax, with --no-sort so the output keeps input order.
printf '%s\n' "${files}" | fzf -f '.c$' --no-sort | show suffix
printf '%s\n' "${files}" | fzf -f '^main' --no-sort | show prefix
printf '%s\n' "${files}" | fzf -f '!main' --no-sort | show negate
printf '%s\n' "${files}" | fzf -f "'ain" --no-sort | show exact
printf '%s\n' "${files}" | fzf -f '^main | ^util' --no-sort | show or
# The file list cannot tell '.c$' and "'ain" from a fuzzy match, so these inputs can:
# a fuzzy '.c' also matches a.c.h, and a fuzzy 'ain' also matches a-i-n.
printf 'a.c.h\na.c\n' | fzf -f '.c$' --no-sort | show suffix_strict
printf 'a-i-n\nmain\n' | fzf -f "'ain" --no-sort | show exact_strict
printf 'a-i-n\nmain\n' | fzf -f 'ain' --no-sort | show fuzzy_ain

# 4. Smart case: an all-lowercase query ignores case, a query with an uppercase letter does not.
printf '%s\n' "${files}" | fzf -f readme | show smart_lower
printf '%s\n' "${files}" | fzf -f Readme >/dev/null
printf 'smart_upper_status=%s\n' "$?"

# 5. Fields: --nth limits what is searched, --accept-nth limits what is printed.
printf 'alice 30\nbob 25\n' | fzf -f 25 --nth=2 | show nth_hit
printf 'alice 30\nbob 25\n' | fzf -f bob --nth=2 >/dev/null
printf 'nth_miss_status=%s\n' "$?"
printf 'a:1\nb:2\n' | fzf -f b -d: --with-nth=1 --accept-nth=2 | show accept_nth

# 6. NUL-delimited records: an item may contain a newline (shown here as / and |).
printf 'a\nb\0c\0' | fzf --read0 --print0 --no-sort -f '' | tr '\0\n' '|/' | show read0

# 7. FZF_DEFAULT_OPTS is split with shell-words rules; the command line wins over it.
printf 'one\ntwo\n' | FZF_DEFAULT_OPTS="--filter='o n'" fzf | show env_quoted
printf 'one\ntwo\n' | FZF_DEFAULT_OPTS='--filter=zzz' fzf -f one | show env_overridden
bad=$(printf 'one\n' | FZF_DEFAULT_OPTS='--filter="o n' fzf 2>&1)
printf 'env_unterminated_status=%s\n' "$?"
printf 'env_unterminated_message=%s\n' "${bad}"

# 8. --select-1 and --exit-0 decide before any UI exists, so they work with no terminal.
printf 'abc\nabd\n' | fzf -q abc -1 -0 | show select1
printf 'abc\nabd\n' | fzf -q zzz -0 >/dev/null
printf 'exit0_status=%s\n' "$?"
