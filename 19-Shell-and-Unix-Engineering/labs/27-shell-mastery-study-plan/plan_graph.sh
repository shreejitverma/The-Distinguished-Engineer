#!/bin/sh
# plan_graph.sh: the Shell Mastery Study Plan as a prerequisite graph over the 27 folders.
#
# Usage:
#   plan_graph.sh nodes                            folder id and note count, one folder per line
#   plan_graph.sh edges [hard|all]                 prerequisite pairs "FIRST THEN", one per line
#   plan_graph.sh order [hard|all]                 a reading order: tsort of the pairs
#   plan_graph.sh check ORDER_FILE [hard|all]      verify that every pair is in order in ORDER_FILE
#   plan_graph.sh verify [hard|all]                order, then check, in a private scratch directory
#   plan_graph.sh levels [hard|all]                "folder level" by longest-path layering
#   plan_graph.sh track NAME                       folders of a track: sde, lowlat, cloud, ai, all
#   plan_graph.sh hours NAME PER_NOTE              total notes and hours of a track
#   plan_graph.sh weeks NAME PER_NOTE PER_WEEK     calendar weeks of a track
# PLAN_EDGES, when set, names a file of "FIRST THEN" pairs that replaces the built-in pairs.

set -u

usage() {
  sed -n '2,13p' "$0" >&2
  exit 2
}

# Folder id and note count, as of 2026-11-29 (folder READMEs of 19-Shell-and-Unix-Engineering).
nodes() {
  cat <<'NODES'
01 18
02 13
03 36
04 24
05 12
06 20
07 19
08 25
09 13
10 11
11 13
12 11
13 15
14 13
15 13
16 9
17 18
18 9
19 12
20 15
21 12
22 6
23 7
24 9
25 8
26 5
27 10
NODES
}

# Hard pairs: a note in the second folder lists a note of the first folder under Prerequisites,
# counted over the vault on 2026-11-29.
hard_edges() {
  cat <<'HARD'
01 02
01 04
03 04
03 07
01 08
03 08
10 08
01 10
03 10
03 13
03 14
01 17
03 17
04 17
HARD
}

# Soft pairs: the author's recommended order from the concept map and the track lists.
soft_edges() {
  cat <<'SOFT'
01 03
01 12
03 06
04 05
04 06
04 21
06 21
07 09
03 11
10 12
02 15
13 15
15 16
08 16
13 18
12 19
13 19
17 19
12 20
16 20
13 22
17 22
13 23
14 23
17 23
03 24
06 24
01 25
03 25
04 25
13 25
05 26
14 26
25 26
23 27
24 27
26 27
SOFT
}

edges() {
  if [ -n "${PLAN_EDGES-}" ]; then
    cat "$PLAN_EDGES"
    return
  fi
  case ${1:-all} in
    hard) hard_edges ;;
    all)
      hard_edges
      soft_edges
      ;;
    *) usage ;;
  esac
}

# topo: tsort when the utility exists. Alpine's BusyBox build omits the tsort applet
# (busybox --list has no tsort), so the stand-in is Kahn's algorithm in awk.
# It prints every node, including every node of a cycle. The exit status is not the
# cycle signal; check is. A "k" prefix keeps ids like 01 from becoming the number 1.
topo() {
  if command -v tsort >/dev/null 2>&1; then
    tsort
    return
  fi
  awk '
    {
      a = "k" $1
      b = "k" $2
      if (!(a in seen)) {
        seen[a] = 1
        nodes[++n] = a
      }
      if (!(b in seen)) {
        seen[b] = 1
        nodes[++n] = b
      }
      if (a != b && !((a, b) in edge)) {
        edge[a, b] = 1
        indeg[b]++
      }
    }
    END {
      qt = 0
      for (i = 1; i <= n; i++) {
        if (indeg[nodes[i]] + 0 == 0) {
          q[++qt] = nodes[i]
        }
      }
      qi = 1
      while (qi <= qt) {
        u = q[qi++]
        print substr(u, 2)
        emitted[u] = 1
        for (i = 1; i <= n; i++) {
          v = nodes[i]
          if (edge[u, v]) {
            indeg[v]--
            if (indeg[v] == 0) {
              q[++qt] = v
            }
          }
        }
      }
      for (i = 1; i <= n; i++) {
        if (!emitted[nodes[i]]) {
          print substr(nodes[i], 2)
        }
      }
    }
  '
}

# order: every folder appears, so each gets a "X X" pair, which tsort reads as presence without ordering.
order() {
  if [ -n "${PLAN_EDGES-}" ]; then
    edges "${1:-all}" | topo
  else
    {
      edges "${1:-all}"
      nodes | awk '{ print $1, $1 }'
    } | topo
  fi
}

# check: do not trust tsort's exit status (it differs by implementation); test the order itself.
check() {
  [ -f "${1:-}" ] || usage
  edges "${2:-all}" | awk -v ofile="$1" '
    BEGIN { while ((getline line < ofile) > 0) pos[line] = ++n }
    {
      if (!($1 in pos) || !($2 in pos)) { print "missing " $1 " " $2; bad++ }
      else if ($1 != $2 && pos[$1] > pos[$2]) { print "violation " $1 " " $2; bad++ }
    }
    END {
      if (bad) exit 1
      print "ok " NR " pairs"
    }'
}

verify() {
  dir=$(mktemp -d) || return 1
  order "${1:-all}" >"$dir/order" 2>"$dir/diag"
  check "$dir/order" "${1:-all}"
  rc=$?
  rm -rf "$dir"
  return "$rc"
}

# levels: relax lvl[to] >= lvl[from] + 1 until nothing changes; a cycle never settles.
levels() {
  edges "${1:-all}" | awk '
    function note(k) { if (!(k in lvl)) { lvl[k] = 0; nn++ } }
    { note($1); note($2); a[NR] = $1; b[NR] = $2; m = NR }
    END {
      for (pass = 0; pass <= nn + 1; pass++) {
        changed = 0
        for (i = 1; i <= m; i++) {
          if (a[i] != b[i] && lvl[b[i]] < lvl[a[i]] + 1) { lvl[b[i]] = lvl[a[i]] + 1; changed = 1 }
        }
        if (!changed) break
      }
      if (changed) { print "cycle" > "/dev/stderr"; exit 1 }
      for (k in lvl) print k, lvl[k] | "sort"
    }'
}

# track: sets TRACK_LIST to the space-separated folders of the named track.
track() {
  case ${1:-} in
    sde) TRACK_LIST="01 03 04 07 08 13 14 17 25" ;;
    lowlat) TRACK_LIST="01 02 03 04 07 08 12 13 14 15 16 17 20 25" ;;
    cloud) TRACK_LIST="01 03 10 11 12 13 15 17 18 19 20" ;;
    ai) TRACK_LIST="03 13 17 22" ;;
    all) TRACK_LIST=$(nodes | awk '{ printf "%s ", $1 }') ;;
    *) usage ;;
  esac
}

hours() {
  track "${1:-}"
  nodes | awk -v list="$TRACK_LIST" -v per="${2:-1}" '
    BEGIN { n = split(list, a, " "); for (i = 1; i <= n; i++) want[a[i]] = 1 }
    ($1 in want) { notes += $2; folders++ }
    END { printf "%d folders, %d notes, %.1f hours\n", folders, notes, notes * per }'
}

weeks() {
  track "${1:-}"
  nodes | awk -v list="$TRACK_LIST" -v per="${2:-1}" -v pw="${3:-1}" '
    BEGIN { n = split(list, a, " "); for (i = 1; i <= n; i++) want[a[i]] = 1 }
    ($1 in want) { notes += $2 }
    END {
      w = notes * per / pw
      whole = int(w)
      if (whole < w) whole++
      printf "%d weeks\n", whole
    }'
}

case ${1:-} in
  nodes) nodes ;;
  edges) edges "${2:-all}" ;;
  order) order "${2:-all}" ;;
  check) check "${2:-}" "${3:-all}" ;;
  verify) verify "${2:-all}" ;;
  levels) levels "${2:-all}" ;;
  track)
    track "${2:-}"
    printf '%s\n' "${TRACK_LIST% }"
    ;;
  hours) hours "${2:-}" "${3:-1}" ;;
  weeks) weeks "${2:-}" "${3:-1}" "${4:-1}" ;;
  *) usage ;;
esac
