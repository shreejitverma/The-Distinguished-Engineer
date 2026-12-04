#!/bin/sh
# gigapipe.sh - a restartable, bounded-memory aggregation pipeline for large TSV event logs.
#
# Usage:
#   gigapipe.sh run [-s SHARDS] [-j JOBS] [-r MAX_REJECTS] -o OUTDIR INPUT...
#   gigapipe.sh verify OUTDIR
#
# A record is: id TAB day TAB user TAB bytes (one per line); an INPUT may be plain or .gz.
# Stages: scan (validate, hash-partition by id) -> per-shard worker (sort, dedupe, group) ->
# reduce (merge the partial groups) -> publish (one rename of the result directory).
# Every stage boundary is a file, so a killed run resumes where it stopped.
# Exit status: 0 ok, 1 usage or refusal, 2 stage failure, 3 accounting mismatch, 4 too many rejects.
#
# Environment: GP_SORT_BUFFER sets sort -S (a tuning knob); GP_FAULT_SHARD=N makes shard N fail
# once per run, so the resume path can be tested.

unset IFS
LC_ALL=C
export LC_ALL
tab=$(printf '\t')
have_lock=
lock=

gp_log() {
  printf 'gigapipe: %s\n' "$1" >&2
}

gp_release_lock() {
  if [ -n "$have_lock" ]; then
    rm -f -- "$lock/pid"
    rmdir "$lock" 2>/dev/null
    have_lock=
  fi
  return 0
}

# gp_die STATUS MESSAGE: report, release the lock, exit. Never call this from a worker.
gp_die() {
  gp_log "$2"
  gp_release_lock
  exit "$1"
}

gp_usage() {
  printf 'usage: gigapipe.sh run [-s SHARDS] [-j JOBS] [-r MAX_REJECTS] -o OUTDIR INPUT...\n' >&2
  printf '       gigapipe.sh verify OUTDIR\n' >&2
  exit 1
}

# gp_uint VALUE: succeed for 1 to 9 decimal digits.
gp_uint() {
  case $1 in
    '' | *[!0-9]*) return 1 ;;
    *) [ "${#1}" -le 9 ] ;;
  esac
}

# Big numbers are compared in awk (doubles, exact below 2^53), never with shell arithmetic:
# some shells use 32-bit integers.
gp_num_eq() {
  awk 'BEGIN { exit !(ARGV[1] + 0 == ARGV[2] + 0) }' "$1" "$2"
}

gp_num_gt() {
  awk 'BEGIN { exit !(ARGV[1] + 0 > ARGV[2] + 0) }' "$1" "$2"
}

# gp_sum KEY FILE...: sum the values of KEY over key=value files.
gp_sum() {
  sum_key=$1
  shift
  awk -F= -v key="$sum_key" '($1 "") == key { sum += $2 } END { printf "%.0f\n", sum }' "$@"
}

gp_sort() {
  if [ -n "${GP_SORT_BUFFER-}" ]; then
    sort -S "$GP_SORT_BUFFER" "$@"
  else
    sort "$@"
  fi
}

gp_acquire_lock() {
  lock=$1.lock
  if ! mkdir "$lock" 2>/dev/null; then
    holder=
    if [ -r "$lock/pid" ]; then
      read -r holder <"$lock/pid" || holder=
    fi
    case $holder in
      '' | *[!0-9]*) gp_die 1 "lock $lock exists and its pid is unreadable; remove it if no run is active" ;;
      *) ;;
    esac
    if kill -0 "$holder" 2>/dev/null; then
      gp_die 1 "another run (pid $holder) holds $lock"
    fi
    gp_log "taking over the stale lock of pid $holder"
    rm -f -- "$lock/pid"
    rmdir "$lock" 2>/dev/null
    mkdir "$lock" 2>/dev/null || gp_die 1 "lost the race for $lock"
  fi
  printf '%s\n' "$$" >"$lock/pid"
  have_lock=1
}

# scan: validate each record and write it to the shard file chosen by a hash of its id.
gp_scan_awk() {
  GP_WORK=$work GP_SHARDS=$shards GP_IDX=$1 GP_NAME=$2 awk '
    function bad(why) {
      nrej++
      printf "%s\t%d\t%s\t%s\n", name, NR, why, $0 > rej
    }
    BEGIN {
      FS = OFS = "\t"
      work = ENVIRON["GP_WORK"]
      shards = ENVIRON["GP_SHARDS"] + 0
      idx = ENVIRON["GP_IDX"]
      name = ENVIRON["GP_NAME"]
      rej = work "/rej." idx
      printf "" > rej
      for (c = 32; c < 127; c++) ord[sprintf("%c", c)] = c
      for (k = 0; k < shards; k++) fname[k] = work "/s." k "." idx
    }
    {
      total++
      if (NF != 4) { bad("fields"); next }
      if ($1 !~ /^[A-Za-z0-9_-]+$/) { bad("id"); next }
      if ($2 !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) { bad("day"); next }
      if ($3 !~ /^[A-Za-z0-9_.@-]+$/) { bad("user"); next }
      if ($4 !~ /^[0-9]+$/ || length($4) > 12) { bad("bytes"); next }
      h = 5381
      n = length($1)
      for (j = 1; j <= n; j++) h = (h * 33 + ord[substr($1, j, 1)]) % 1000003
      k = h % shards
      cnt[k]++
      print > fname[k]
      valid++
    }
    END {
      out = work "/scan." idx ".stats"
      printf "records_in=%.0f\nvalid=%.0f\nrejected=%.0f\n", total, valid, nrej > out
      for (k = 0; k < shards; k++) printf "shard.%d=%.0f\n", k, cnt[k] > out
      close(out)
    }
  '
}

gp_scan_all() {
  scan_i=0
  for scan_f in "$@"; do
    scan_i=$((scan_i + 1))
    gp_log "scan $scan_i/$# $scan_f"
    scan_k=0
    while [ "$scan_k" -lt "$shards" ]; do
      : >"$work/s.$scan_k.$scan_i"
      scan_k=$((scan_k + 1))
    done
    rm -f -- "$work/reader.failed.$scan_i" "$work/scan.$scan_i.stats"
    # shellcheck disable=SC2094 # gp_scan_awk only uses its second argument as a label
    case $scan_f in
      *.gz) { gzip -dc <"$scan_f" || : >"$work/reader.failed.$scan_i"; } | gp_scan_awk "$scan_i" "$scan_f" ;;
      *) gp_scan_awk "$scan_i" "$scan_f" <"$scan_f" ;;
    esac || gp_die 2 "scan failed on $scan_f"
    [ ! -e "$work/reader.failed.$scan_i" ] || gp_die 2 "cannot decompress $scan_f (truncated or corrupt)"
    [ -f "$work/scan.$scan_i.stats" ] || gp_die 2 "scan of $scan_f wrote no statistics"
  done
  : >"$work/scan.done"
}

# gp_scan_sum KEY: sum KEY over the per-input scan statistics.
gp_scan_sum() {
  ss_key=$1
  set --
  ss_i=1
  while [ "$ss_i" -le "$n_in" ]; do
    set -- "$@" "$work/scan.$ss_i.stats"
    ss_i=$((ss_i + 1))
  done
  gp_sum "$ss_key" "$@"
}

gp_done_sum() {
  ds_key=$1
  set --
  ds_i=0
  while [ "$ds_i" -lt "$shards" ]; do
    set -- "$@" "$work/done.$ds_i"
    ds_i=$((ds_i + 1))
  done
  gp_sum "$ds_key" "$@"
}

# filter: the input is sorted line by line, so an exact repeat is adjacent to its original and
# every record with one id is contiguous. Keep the first of each id; count the rest.
gp_filter_awk() {
  GP_KEPT=$1 GP_CONF=$2 GP_STATS=$3 awk '
    BEGIN {
      FS = OFS = "\t"
      kept = ENVIRON["GP_KEPT"]
      conf = ENVIRON["GP_CONF"]
      printf "" > kept
      printf "" > conf
    }
    {
      nread++
      line = $0 ""
      id = $1 ""
      if (nread > 1 && line == prevline) ndup++
      else if (nread > 1 && id == previd) { nconf++; print > conf }
      else { nkept++; kbytes += $4; print > kept }
      prevline = line
      previd = id
    }
    END {
      st = ENVIRON["GP_STATS"]
      printf "read=%.0f\nduplicates=%.0f\nconflicts=%.0f\nkept=%.0f\nkept_bytes=%.0f\n", nread, ndup, nconf, nkept, kbytes > st
      close(st)
    }
  '
}

# group: the input is sorted by (day, user), so equal keys are adjacent and memory stays constant.
gp_group_awk() {
  GP_OUT=$1 GP_STATS=$2 awk '
    function flush() {
      printf "%s\t%s\t%.0f\t%.0f\n", cday, cuser, n, b > out
      rows++
      n = 0
      b = 0
    }
    BEGIN {
      FS = OFS = "\t"
      out = ENVIRON["GP_OUT"]
      printf "" > out
    }
    {
      key = $2 FS $3
      if (have && key != cur) flush()
      if (!have || key != cur) { cur = key; cday = $2 ""; cuser = $3 ""; have = 1 }
      n++
      b += $4
      tn++
      tb += $4
    }
    END {
      if (have) flush()
      st = ENVIRON["GP_STATS"]
      printf "rows=%.0f\ngroup_count=%.0f\ngroup_bytes=%.0f\n", rows, tn, tb > st
      close(st)
    }
  '
}

gp_shard_worker() {
  w=$1
  if [ -f "$work/done.$w" ]; then
    gp_log "shard $w cached"
    return 0
  fi
  if [ "${GP_FAULT_SHARD-}" = "$w" ]; then
    gp_log "shard $w: injected fault"
    exit 1
  fi
  set --
  wi=1
  while [ "$wi" -le "$n_in" ]; do
    set -- "$@" "$work/s.$w.$wi"
    wi=$((wi + 1))
  done
  gp_sort -o "$work/sorted.$w" "$@" || exit 1
  gp_filter_awk "$work/kept.$w" "$work/conflicts.$w" "$work/filter.$w.stats" <"$work/sorted.$w" || exit 1
  rm -f -- "$work/sorted.$w"
  want=$(gp_scan_sum "shard.$w")
  got=$(gp_sum read "$work/filter.$w.stats")
  if ! gp_num_eq "$want" "$got"; then
    gp_log "shard $w: scan wrote $want records, the sort returned $got"
    : >"$work/acct.$w"
    exit 3
  fi
  gp_sort -t "$tab" -k2,2 -k3,3 -o "$work/grouped.$w" "$work/kept.$w" || exit 1
  rm -f -- "$work/kept.$w"
  gp_group_awk "$work/ptmp.$w" "$work/group.$w.stats" <"$work/grouped.$w" || exit 1
  rm -f -- "$work/grouped.$w"
  kept=$(gp_sum kept "$work/filter.$w.stats")
  kbytes=$(gp_sum kept_bytes "$work/filter.$w.stats")
  gcount=$(gp_sum group_count "$work/group.$w.stats")
  gbytes=$(gp_sum group_bytes "$work/group.$w.stats")
  if ! gp_num_eq "$kept" "$gcount" || ! gp_num_eq "$kbytes" "$gbytes"; then
    gp_log "shard $w: grouping changed the totals ($kept/$kbytes in, $gcount/$gbytes out)"
    : >"$work/acct.$w"
    exit 3
  fi
  mv "$work/ptmp.$w" "$work/p.$w" || exit 1
  cat "$work/filter.$w.stats" "$work/group.$w.stats" >"$work/donetmp.$w" || exit 1
  mv "$work/donetmp.$w" "$work/done.$w" || exit 1
  gp_log "shard $w done"
}

gp_run_shards() {
  rs_k=0
  while [ "$rs_k" -lt "$shards" ]; do
    rs_b=0
    while [ "$rs_b" -lt "$njobs" ] && [ "$rs_k" -lt "$shards" ]; do
      gp_shard_worker "$rs_k" &
      rs_k=$((rs_k + 1))
      rs_b=$((rs_b + 1))
    done
    wait
  done
  rs_k=0
  while [ "$rs_k" -lt "$shards" ]; do
    [ ! -e "$work/acct.$rs_k" ] || gp_die 3 "shard $rs_k failed its accounting check"
    rs_k=$((rs_k + 1))
  done
  rs_k=0
  while [ "$rs_k" -lt "$shards" ]; do
    [ -f "$work/done.$rs_k" ] || gp_die 2 "shard $rs_k did not finish; rerun the same command to resume"
    rs_k=$((rs_k + 1))
  done
}

gp_reduce_awk() {
  GP_DU=$1 GP_DD=$2 GP_STATS=$3 awk '
    function flushday() {
      printf "%s\t%.0f\t%.0f\t%.0f\n", dday, dusers, dn, db > dd
      days++
      dusers = 0
      dn = 0
      db = 0
    }
    function flushkey() {
      printf "%s\t%s\t%.0f\t%.0f\n", cday, cuser, n, b > du
      rows++
      if (dopen && cday != dday) flushday()
      dopen = 1
      dday = cday
      dusers++
      dn += n
      db += b
      n = 0
      b = 0
    }
    BEGIN {
      FS = OFS = "\t"
      du = ENVIRON["GP_DU"]
      dd = ENVIRON["GP_DD"]
      printf "" > du
      printf "" > dd
    }
    {
      key = $1 FS $2
      if (have && key != cur) flushkey()
      if (!have || key != cur) { cur = key; cday = $1 ""; cuser = $2 ""; have = 1 }
      n += $3
      b += $4
      tn += $3
      tb += $4
    }
    END {
      if (have) flushkey()
      if (dopen) flushday()
      st = ENVIRON["GP_STATS"]
      printf "user_days=%.0f\ndays=%.0f\nreduce_count=%.0f\nreduce_bytes=%.0f\n", rows, days, tn, tb > st
      ok = (tb <= 9007199254740992) ? 1 : 0
      printf "in_range=%d\n", ok > st
      close(st)
    }
  '
}

gp_reduce() {
  set --
  ri=0
  while [ "$ri" -lt "$shards" ]; do
    set -- "$@" "$work/p.$ri"
    ri=$((ri + 1))
  done
  gp_sort -m -t "$tab" -k1,1 -k2,2 -o "$work/merged" "$@" || gp_die 2 "merging the partial groups failed"
  rm -rf -- "$work/result"
  mkdir "$work/result" || gp_die 2 "cannot create $work/result"
  gp_reduce_awk "$work/result/daily_user.tsv" "$work/result/daily.tsv" "$work/reduce.stats" <"$work/merged" || gp_die 2 "reduce failed"
  rm -f -- "$work/merged"
  : >"$work/result/rejected.tsv"
  ri=1
  while [ "$ri" -le "$n_in" ]; do
    cat "$work/rej.$ri" >>"$work/result/rejected.tsv" || gp_die 2 "cannot collect the rejected records"
    ri=$((ri + 1))
  done
  set --
  ri=0
  while [ "$ri" -lt "$shards" ]; do
    set -- "$@" "$work/conflicts.$ri"
    ri=$((ri + 1))
  done
  gp_sort -o "$work/result/conflicts.tsv" "$@" || gp_die 2 "cannot collect the conflicting records"
}

gp_manifest() {
  mf_records=$(gp_scan_sum records_in)
  mf_rejected=$(gp_scan_sum rejected)
  mf_valid=$(gp_scan_sum valid)
  mf_dups=$(gp_done_sum duplicates)
  mf_conf=$(gp_done_sum conflicts)
  mf_kept=$(gp_done_sum kept)
  mf_bytes=$(gp_done_sum kept_bytes)
  mf_rows=$(gp_sum user_days "$work/reduce.stats")
  mf_days=$(gp_sum days "$work/reduce.stats")
  mf_rcount=$(gp_sum reduce_count "$work/reduce.stats")
  mf_rbytes=$(gp_sum reduce_bytes "$work/reduce.stats")
  mf_range=$(gp_sum in_range "$work/reduce.stats")
  gp_num_eq "$mf_range" 1 || gp_die 3 "a total exceeds 2^53 bytes, so awk doubles are no longer exact"
  gp_num_eq "$mf_kept" "$mf_rcount" || gp_die 3 "reduce count $mf_rcount differs from kept $mf_kept"
  gp_num_eq "$mf_bytes" "$mf_rbytes" || gp_die 3 "reduce bytes $mf_rbytes differ from kept bytes $mf_bytes"
  awk 'BEGIN { exit !(ARGV[1] + 0 == ARGV[2] + ARGV[3]) }' "$mf_records" "$mf_rejected" "$mf_valid" || gp_die 3 "records_in is not rejected + valid"
  awk 'BEGIN { exit !(ARGV[1] + 0 == ARGV[2] + ARGV[3] + ARGV[4]) }' "$mf_valid" "$mf_dups" "$mf_conf" "$mf_kept" || gp_die 3 "valid is not duplicates + conflicts + kept"
  {
    printf 'format=gigapipe-1\n'
    printf 'inputs=%s\n' "$n_in"
    printf 'records_in=%s\n' "$mf_records"
    printf 'rejected=%s\n' "$mf_rejected"
    printf 'valid=%s\n' "$mf_valid"
    printf 'duplicates=%s\n' "$mf_dups"
    printf 'conflicts=%s\n' "$mf_conf"
    printf 'kept=%s\n' "$mf_kept"
    printf 'bytes=%s\n' "$mf_bytes"
    printf 'user_days=%s\n' "$mf_rows"
    printf 'days=%s\n' "$mf_days"
    for mf_f in daily_user.tsv daily.tsv rejected.tsv conflicts.tsv; do
      mf_ck=$(cksum <"$work/result/$mf_f") || gp_die 2 "cksum failed on $mf_f"
      printf 'cksum.%s=%s\n' "$mf_f" "$mf_ck"
    done
  } >"$work/result/MANIFEST" || gp_die 2 "cannot write the MANIFEST"
}

gp_cmd_run() {
  shards=4
  njobs=2
  maxrej=0
  outdir=
  OPTIND=1
  while getopts s:j:r:o: opt; do
    case $opt in
      s) shards=$OPTARG ;;
      j) njobs=$OPTARG ;;
      r) maxrej=$OPTARG ;;
      o) outdir=$OPTARG ;;
      *) gp_usage ;;
    esac
  done
  shift $((OPTIND - 1))
  if [ -z "$outdir" ] || [ "$#" -lt 1 ]; then
    gp_usage
  fi
  if ! gp_uint "$shards" || [ "$shards" -lt 1 ] || [ "$shards" -gt 64 ]; then
    gp_die 1 "-s must be 1 to 64"
  fi
  if ! gp_uint "$njobs" || [ "$njobs" -lt 1 ] || [ "$njobs" -gt 64 ]; then
    gp_die 1 "-j must be 1 to 64"
  fi
  gp_uint "$maxrej" || gp_die 1 "-r must be a non-negative integer"
  for f in "$@"; do
    if [ ! -f "$f" ] || [ ! -r "$f" ]; then
      gp_die 1 "cannot read input $f"
    fi
  done
  case $outdir in
    /*) ;;
    *) outdir=./$outdir ;;
  esac
  [ ! -e "$outdir" ] || gp_die 1 "$outdir already exists; results are published by rename and never overwritten"
  work=$outdir.work
  n_in=$#
  gp_acquire_lock "$outdir"
  mkdir -p "$work/tmp" || gp_die 2 "cannot create $work"
  TMPDIR=$work/tmp
  export TMPDIR
  {
    printf 'format=1\nshards=%s\n' "$shards"
    for f in "$@"; do
      size=$(wc -c <"$f" | tr -d ' ')
      printf 'input=%s\t%s\n' "$size" "$f"
    done
  } >"$work/job.new"
  if [ -f "$work/job" ]; then
    cmp -s "$work/job" "$work/job.new" || gp_die 1 "$work belongs to a different job (inputs or -s changed); remove it to start over"
    rm -f -- "$work/job.new"
  else
    mv "$work/job.new" "$work/job" || gp_die 2 "cannot record the job"
  fi
  if [ -f "$work/scan.done" ]; then
    gp_log "scan cached"
  else
    gp_scan_all "$@"
  fi
  rejected=$(gp_scan_sum rejected)
  if gp_num_gt "$rejected" "$maxrej"; then
    si=1
    while [ "$si" -le "$n_in" ]; do
      awk 'NR <= 3' "$work/rej.$si" >&2
      si=$((si + 1))
    done
    gp_die 4 "$rejected rejected records exceed -r $maxrej; see $work/rej.*"
  fi
  gp_run_shards
  gp_reduce
  gp_manifest
  mv "$work/result" "$outdir" || gp_die 2 "cannot publish $outdir"
  if [ -f "$work/job" ]; then
    rm -rf -- "$work"
  fi
  cat "$outdir/MANIFEST"
  gp_release_lock
}

gp_mget() {
  awk -F= -v key="$1" '($1 "") == key { sub(/^[^=]*=/, ""); print }' "$vdir/MANIFEST"
}

gp_cmd_verify() {
  [ "$#" -eq 1 ] || gp_usage
  vdir=$1
  [ -f "$vdir/MANIFEST" ] || gp_die 1 "no MANIFEST in $vdir"
  bad=0
  for vf in daily_user.tsv daily.tsv rejected.tsv conflicts.tsv; do
    want=$(gp_mget "cksum.$vf")
    got=$(cksum <"$vdir/$vf") || got=unreadable
    if [ "$want" != "$got" ]; then
      gp_log "checksum mismatch: $vf"
      bad=1
    fi
  done
  du_sums=$(awk -F'\t' '{ n++; c += $3; b += $4 } END { printf "%.0f %.0f %.0f\n", n, c, b }' "$vdir/daily_user.tsv")
  dd_sums=$(awk -F'\t' '{ n++; c += $3; b += $4 } END { printf "%.0f %.0f %.0f\n", n, c, b }' "$vdir/daily.tsv")
  m_rows=$(gp_mget user_days)
  m_days=$(gp_mget days)
  m_kept=$(gp_mget kept)
  m_bytes=$(gp_mget bytes)
  m_rej=$(gp_mget rejected)
  m_conf=$(gp_mget conflicts)
  m_in=$(gp_mget records_in)
  m_valid=$(gp_mget valid)
  m_dups=$(gp_mget duplicates)
  want="$m_rows $m_kept $m_bytes"
  [ "$du_sums" = "$want" ] || {
    gp_log "daily_user.tsv holds '$du_sums', the MANIFEST says '$want'"
    bad=1
  }
  want="$m_days $m_kept $m_bytes"
  [ "$dd_sums" = "$want" ] || {
    gp_log "daily.tsv holds '$dd_sums', the MANIFEST says '$want'"
    bad=1
  }
  nrej=$(awk 'END { printf "%.0f\n", NR }' "$vdir/rejected.tsv")
  nconf=$(awk 'END { printf "%.0f\n", NR }' "$vdir/conflicts.tsv")
  [ "$nrej" = "$m_rej" ] || {
    gp_log "rejected.tsv has $nrej lines"
    bad=1
  }
  [ "$nconf" = "$m_conf" ] || {
    gp_log "conflicts.tsv has $nconf lines"
    bad=1
  }
  awk 'BEGIN { exit !(ARGV[1] + 0 == ARGV[2] + ARGV[3]) }' "$m_in" "$m_rej" "$m_valid" || {
    gp_log "records_in is not rejected + valid"
    bad=1
  }
  awk 'BEGIN { exit !(ARGV[1] + 0 == ARGV[2] + ARGV[3] + ARGV[4]) }' "$m_valid" "$m_dups" "$m_conf" "$m_kept" || {
    gp_log "valid is not duplicates + conflicts + kept"
    bad=1
  }
  [ "$bad" -eq 0 ] || gp_die 3 "verification failed for $vdir"
  gp_log "verified $vdir"
}

case ${1-} in
  run)
    shift
    gp_cmd_run "$@"
    ;;
  verify)
    shift
    gp_cmd_verify "$@"
    ;;
  *) gp_usage ;;
esac
