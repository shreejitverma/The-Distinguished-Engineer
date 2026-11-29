#!/bin/sh
# lsb-order.sh [--stop] DIR
#
# Read the LSB comment headers (### BEGIN INIT INFO) of every script in DIR and print a
# dependency order as "LEVEL NAME" lines: LEVEL 0 has no dependency inside DIR, and a
# script's level is one more than the deepest script it depends on, so scripts that share
# a level could run in parallel.
# Start mode uses Required-Start and Should-Start; --stop uses Required-Stop and
# Should-Stop and reverses the edges, so a script stops before the providers it needs.
# A "$facility" no script provides (for example $local_fs) is treated as already present.
# A Should edge that closes a cycle is dropped with a note on stderr.
# Exit 0 on success, 2 on a cycle among Required edges, 3 on a missing non-$ facility.
# AWK picks the awk (default awk); the program is POSIX awk.

# Native zsh neither splits unquoted expansions nor tolerates an unmatched glob; sh mode fixes both.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi

mode=start
if [ "${1-}" = --stop ]; then
  mode=stop
  shift
fi
dir=${1-}
if [ -z "$dir" ] || [ ! -d "$dir" ]; then
  echo "Usage: $0 [--stop] DIR" >&2
  exit 1
fi

set --
for f in "$dir"/*; do
  [ -f "$f" ] && set -- "$@" "$f"
done
[ "$#" -gt 0 ] || exit 0

LC_ALL=C
export LC_ALL

# shellcheck disable=SC2016 # the awk program contains $ characters that are not shell expansions
${AWK:-awk} -v mode="$mode" '
function base(path,    n, parts) {
  n = split(path, parts, "/")
  return parts[n]
}
function words(text, out,    n) {
  gsub(/^[ \t]+|[ \t]+$/, "", text)
  if (text == "") return 0
  return split(text, out, /[ \t]+/)
}
function add_edge(from, to) {
  # "from" must be ordered before "to"
  if (from == to) return
  if (!((from SUBSEP to) in edge)) { edge[from, to] = 1 }
}
function longest(s,    t, d, best) {
  # longest path from any root to s over the active edge set
  if (s in depth) return depth[s]
  if (s in visiting) { cycle = 1; return 0 }
  visiting[s] = 1
  best = 0
  for (t in names) {
    if (((t SUBSEP s) in active) && active[t, s] == 1) {
      d = longest(t) + 1
      if (d > best) best = d
    }
  }
  delete visiting[s]
  depth[s] = best
  return best
}
function build(use_soft,    k, parts, from, to) {
  delete active
  delete depth
  delete visiting
  cycle = 0
  for (k in edge) {
    split(k, parts, SUBSEP)
    if (edge[k] == 2 && !use_soft) continue
    active[parts[1], parts[2]] = 1
  }
  for (s in names) longest(s)
  return cycle
}
FNR == 1 { name = base(FILENAME); names[name] = 1; inblock = 0; seen_provides[name] = 0 }
/^### BEGIN INIT INFO/ { inblock = 1; next }
/^### END INIT INFO/ { inblock = 0; next }
inblock && /^# *[A-Za-z-]+:/ {
  line = $0
  sub(/^# */, "", line)
  key = line
  sub(/:.*/, "", key)
  val = line
  sub(/^[^:]*:[ \t]*/, "", val)
  n = words(val, w)
  if (key == "Provides") {
    for (i = 1; i <= n; i++) { prov[w[i]] = prov[w[i]] " " name; seen_provides[name] = 1 }
  } else if (key == "Required-Start" && mode == "start") {
    for (i = 1; i <= n; i++) { nreq++; req_s[nreq] = name; req_f[nreq] = w[i]; req_k[nreq] = 1 }
  } else if (key == "Should-Start" && mode == "start") {
    for (i = 1; i <= n; i++) { nreq++; req_s[nreq] = name; req_f[nreq] = w[i]; req_k[nreq] = 2 }
  } else if (key == "Required-Stop" && mode == "stop") {
    for (i = 1; i <= n; i++) { nreq++; req_s[nreq] = name; req_f[nreq] = w[i]; req_k[nreq] = 1 }
  } else if (key == "Should-Stop" && mode == "stop") {
    for (i = 1; i <= n; i++) { nreq++; req_s[nreq] = name; req_f[nreq] = w[i]; req_k[nreq] = 2 }
  }
}
END {
  # a script without a Provides line provides its own file name
  for (s in names) if (!seen_provides[s]) prov[s] = prov[s] " " s
  missing = 0
  for (r = 1; r <= nreq; r++) {
    s = req_s[r]; f = req_f[r]
    np = split(prov[f], plist, " ")
    if (np == 0) {
      if (substr(f, 1, 1) == "$") continue
      if (req_k[r] == 1) {
        printf "lsb-order: %s needs facility %s that no script provides\n", s, f > "/dev/stderr"
        missing = 1
      }
      continue
    }
    for (p = 1; p <= np; p++) {
      if (plist[p] == s) continue
      # start: the provider runs first; stop: the dependent stops first
      if (mode == "start") from = plist[p]; else from = s
      if (mode == "start") to = s; else to = plist[p]
      if (!((from SUBSEP to) in edge) || req_k[r] == 1) edge[from, to] = req_k[r]
    }
  }
  if (missing) exit 3
  if (build(1)) {
    if (build(0)) { print "lsb-order: dependency cycle among Required edges" > "/dev/stderr"; exit 2 }
    print "lsb-order: dropped Should edges to break a cycle" > "/dev/stderr"
  }
  for (s in names) printf "%d %s\n", depth[s], s | "sort -k1,1n -k2,2"
  close("sort -k1,1n -k2,2")
}
' "$@"
