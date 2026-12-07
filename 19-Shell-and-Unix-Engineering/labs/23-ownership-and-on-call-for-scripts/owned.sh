#!/bin/sh
# owned.sh - make script ownership machine-checkable and give every failure a destination.
#
#   owned.sh show SCRIPT
#   owned.sh lint --registry FILE [--today YYYY-MM-DD] SCRIPT...
#   owned.sh run --registry FILE --state DIR [--name NAME] SCRIPT [ARG...]
#   owned.sh check --state DIR [--now EPOCH] [--name NAME] SCRIPT
#
# A script declares a stable owner id and its run contract in the comment block directly after
# its shebang.
# A registry file maps owner ids to the mutable parts (page target, ticket queue, status).
# `run` executes the script, records the outcome under DIR, and appends one line to DIR/alerts.log
# when the failure policy says a human must look.
# `check` is the dead-man's switch: it reports when the last success is older than max-age.
#
# Statuses of the wrapper itself: 125 = the wrapper could not do its job or skipped an
# overlapping run, 126 = the script is not an executable file, 2 = usage error.
# Otherwise `run` exits with the script's own status, normalised to 0..255.

# A hostile or stray IFS in the environment would change how the registry rows split (posh imports it).
unset IFS

NL='
'
TAB=$(printf '\t')
CR=$(printf '\r')

usage() {
  cat >&2 <<'USAGE'
usage: owned.sh show SCRIPT
       owned.sh lint --registry FILE [--today YYYY-MM-DD] SCRIPT...
       owned.sh run --registry FILE --state DIR [--name NAME] SCRIPT [ARG...]
       owned.sh check --state DIR [--now EPOCH] [--name NAME] SCRIPT
USAGE
  exit 2
}

fatal() {
  printf 'owned: %s\n' "$1" >&2
  exit 125
}

# to_dec VALUE: set DEC to VALUE as a plain decimal without leading zeros; fail if not digits.
# Arithmetic on "08" aborts bash and dash, so every number read from a file goes through here.
to_dec() {
  DEC=$1
  case $DEC in
    '' | *[!0-9]*)
      DEC=
      return 1
      ;;
    *) ;;
  esac
  while :; do
    case $DEC in
      0?*) DEC=${DEC#0} ;;
      *) break ;;
    esac
  done
  return 0
}

# date_num YYYY-MM-DD: set DNUM to the date as a decimal integer (YYYYMMDD); fail if malformed.
# It checks the month and day ranges only, so 2026-02-31 passes.
date_num() {
  case $1 in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
    *) return 1 ;;
  esac
  dn_y=${1%%-*}
  dn_rest=${1#*-}
  dn_m=${dn_rest%%-*}
  dn_d=${dn_rest#*-}
  case $dn_m in
    0[1-9] | 1[0-2]) ;;
    *) return 1 ;;
  esac
  case $dn_d in
    0[1-9] | [12][0-9] | 3[01]) ;;
    *) return 1 ;;
  esac
  to_dec "$dn_y$dn_m$dn_d"
  DNUM=$DEC
}

# get_now: set NOW to the epoch seconds; OWNED_NOW overrides the clock so tests are deterministic.
get_now() {
  if [ -n "${OWNED_NOW-}" ]; then
    NOW=$OWNED_NOW
  else
    NOW=$(date +%s)
  fi
  to_dec "$NOW" || fatal "cannot determine the current time (got '$NOW')"
  NOW=$DEC
}

# trim STRING: set T to STRING without leading and trailing blanks.
trim() {
  T=$1
  while :; do
    case $T in
      ' '* | "$TAB"*) T=${T#?} ;;
      *) break ;;
    esac
  done
  while :; do
    case $T in
      *' ' | *"$TAB") T=${T%?} ;;
      *) break ;;
    esac
  done
}

# clean STRING: set CL to STRING as one whitespace-free token for the alert spool, or "-" if empty.
clean() {
  if [ -z "$1" ]; then
    CL=-
  else
    CL=$(printf '%s' "$1" | LC_ALL=C tr -s ' \t' '__') || fatal "cannot encode an alert field"
  fi
}

# set_name DEFAULT: use the explicit name or the script basename as a state key.
set_name() {
  NAME=${NAME:-$1}
  case $NAME in
    *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*)
      sn_rest=$NAME
      NAME=
      while [ -n "$sn_rest" ]; do
        sn_char=${sn_rest%"${sn_rest#?}"}
        sn_rest=${sn_rest#?}
        case $sn_char in
          [abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]) NAME=$NAME$sn_char ;;
          *) NAME=${NAME}_ ;;
        esac
      done
      ;;
    *) ;;
  esac
  [ -n "$NAME" ] || fatal "empty script name"
}

# read_header FILE: parse the comment block that directly follows the shebang.
# Sets HDR (one key=value per line) and HDR_PROBLEMS (one "rule: detail" per line).
# Only lowercase `# key: value` lines count; the block ends at the first non-comment line.
read_header() {
  HDR=
  HDR_PROBLEMS=
  rh_first=1
  rh_crlf=0
  while IFS= read -r rh_line || [ -n "$rh_line" ]; do
    case $rh_line in
      *"$CR")
        if [ "$rh_crlf" -eq 0 ]; then
          rh_crlf=1
          HDR_PROBLEMS=$HDR_PROBLEMS"crlf: the file has CRLF line endings; the shebang line then names an interpreter ending in a carriage return$NL"
        fi
        rh_line=${rh_line%"$CR"}
        ;;
      *) ;;
    esac
    if [ "$rh_first" -eq 1 ]; then
      rh_first=0
      case $rh_line in
        '#!'*) continue ;;
        *) ;;
      esac
    fi
    case $rh_line in
      '#'*) ;;
      *) break ;;
    esac
    trim "${rh_line#'#'}"
    rh_body=$T
    case $rh_body in
      *:*) ;;
      *) continue ;;
    esac
    rh_key=${rh_body%%:*}
    case $rh_key in
      '' | *[!abcdefghijklmnopqrstuvwxyz-]*) continue ;;
      *) ;;
    esac
    trim "${rh_body#*:}"
    rh_val=$T
    case "$NL$HDR" in
      *"$NL$rh_key="*)
        HDR_PROBLEMS=$HDR_PROBLEMS"duplicate-key: $rh_key appears more than once$NL"
        continue
        ;;
      *) ;;
    esac
    HDR=$HDR$rh_key=$rh_val$NL
    case $rh_key in
      owner | severity | runbook | max-age | page-after | review-by) ;;
      *) HDR_PROBLEMS=$HDR_PROBLEMS"unknown-key: $rh_key is not a recognised key$NL" ;;
    esac
  done <"$1"
}

# hget KEY: set HV to the parsed value of KEY (empty if absent).
hget() {
  HV=
  hv_rest=$NL$HDR
  case $hv_rest in
    *"$NL$1="*)
      hv_rest=${hv_rest#*"$NL$1="}
      HV=${hv_rest%%"$NL"*}
      ;;
    *) ;;
  esac
}

# reg_lookup TEAM: set R_STATUS, R_PAGE, R_TICKET from the registry; fail if TEAM has no row.
reg_lookup() {
  R_STATUS=
  R_PAGE=
  R_TICKET=
  R_EXTRA=
  while read -r rl_team rl_status rl_page rl_ticket rl_extra || [ -n "$rl_team" ]; do
    case $rl_team in
      '' | '#'*) continue ;;
      *) ;;
    esac
    if [ "$rl_team" = "$1" ]; then
      R_STATUS=$rl_status
      R_PAGE=$rl_page
      R_TICKET=$rl_ticket
      R_EXTRA=$rl_extra
      return 0
    fi
  done <"$REGISTRY"
  return 1
}

# Check that a registry match can route both kinds of alert.
active_routes() {
  [ "$R_STATUS" = active ] && [ -z "$R_EXTRA" ] \
    && [ -n "$R_PAGE" ] && [ "$R_PAGE" != - ] \
    && [ -n "$R_TICKET" ] && [ "$R_TICKET" != - ]
}

# ---------------------------------------------------------------- show

cmd_show() {
  [ $# -eq 1 ] || usage
  [ -f "$1" ] && [ -r "$1" ] || fatal "$1: not a readable file"
  read_header "$1"
  if [ -z "$HDR" ]; then
    printf '%s: no ownership header\n' "$1" >&2
    exit 1
  fi
  printf '%s' "$HDR"
}

# ---------------------------------------------------------------- lint

NFINDINGS=0

finding() {
  NFINDINGS=$((NFINDINGS + 1))
  printf '%s: %s\n' "$1" "$2"
}

lint_registry() {
  lr_line=0
  # shellcheck disable=SC2094 # finding only prints the registry path; nothing writes the file
  while read -r lr_team lr_status lr_page lr_ticket lr_rest || [ -n "$lr_team" ]; do
    lr_line=$((lr_line + 1))
    case $lr_team in
      '' | '#'*) continue ;;
      *) ;;
    esac
    if [ -z "$lr_ticket" ] || [ -n "$lr_rest" ]; then
      finding "$REGISTRY" "bad-row: line $lr_line needs exactly 4 fields: team status page-target ticket-target"
      continue
    fi
    case $lr_status in
      active)
        if [ "$lr_page" = - ] || [ "$lr_ticket" = - ]; then
          finding "$REGISTRY" "bad-row: line $lr_line needs page and ticket targets for an active team"
        fi
        ;;
      disbanded) ;;
      *) finding "$REGISTRY" "bad-row: line $lr_line status must be active or disbanded, got $lr_status" ;;
    esac
  done <"$REGISTRY"
  if ! reg_lookup _fallback || ! active_routes; then
    finding "$REGISTRY" "no-fallback: no usable active _fallback row, so an alert for an unowned script has nowhere to go"
  fi
}

lint_file() {
  lf_file=$1
  if [ ! -f "$lf_file" ] || [ ! -r "$lf_file" ]; then
    finding "$lf_file" "unreadable: not a readable file"
    return
  fi
  read_header "$lf_file"
  while IFS= read -r lf_problem; do
    [ -n "$lf_problem" ] || continue
    finding "$lf_file" "$lf_problem"
  done <<EOF
$HDR_PROBLEMS
EOF
  if [ -z "$HDR" ]; then
    finding "$lf_file" "no-header: no '# key: value' lines directly after the shebang"
    return
  fi
  for lf_key in owner severity runbook max-age review-by; do
    hget "$lf_key"
    if [ -z "$HV" ]; then
      finding "$lf_file" "missing-key: $lf_key is absent or empty"
    fi
  done
  hget owner
  lf_v=$HV
  if [ -n "$lf_v" ]; then
    case $lf_v in
      [!abcdefghijklmnopqrstuvwxyz0123456789]* | *[!abcdefghijklmnopqrstuvwxyz0123456789_-]*)
        finding "$lf_file" "bad-value: owner must be a lowercase id of letters, digits, _ and -, starting with a letter or digit"
        ;;
      *)
        if ! reg_lookup "$lf_v"; then
          finding "$lf_file" "unknown-owner: $lf_v has no row in the registry"
        elif [ "$R_STATUS" != active ]; then
          finding "$lf_file" "inactive-owner: $lf_v is $R_STATUS in the registry"
        fi
        ;;
    esac
  fi
  hget severity
  lf_v=$HV
  case $lf_v in
    '' | page | ticket) ;;
    *) finding "$lf_file" "bad-value: severity must be page or ticket, got $lf_v" ;;
  esac
  hget runbook
  lf_v=$HV
  case $lf_v in
    '') ;;
    https://?*)
      case $lf_v in
        *' '* | *"$TAB"*) finding "$lf_file" "bad-value: runbook must not contain whitespace" ;;
        *) ;;
      esac
      ;;
    *) finding "$lf_file" "bad-value: runbook must be an https:// URL, got $lf_v" ;;
  esac
  hget max-age
  lf_v=$HV
  if [ -n "$lf_v" ]; then
    if ! to_dec "$lf_v" || [ "$DEC" -lt 1 ]; then
      finding "$lf_file" "bad-value: max-age must be a positive integer number of seconds, got $lf_v"
    fi
  fi
  hget page-after
  lf_v=$HV
  if [ -n "$lf_v" ]; then
    if ! to_dec "$lf_v" || [ "$DEC" -lt 1 ]; then
      finding "$lf_file" "bad-value: page-after must be a positive integer, got $lf_v"
    fi
  fi
  hget review-by
  lf_v=$HV
  if [ -n "$lf_v" ]; then
    if ! date_num "$lf_v"; then
      finding "$lf_file" "bad-value: review-by must be a date YYYY-MM-DD, got $lf_v"
    elif [ "$DNUM" -lt "$TODAY_NUM" ]; then
      finding "$lf_file" "expired-review: review-by $lf_v is before $TODAY; the owner must re-attest"
    fi
  fi
}

cmd_lint() {
  REGISTRY=
  TODAY=
  while [ $# -gt 0 ]; do
    case $1 in
      --registry)
        [ $# -ge 2 ] || usage
        REGISTRY=$2
        shift 2
        ;;
      --today)
        [ $# -ge 2 ] || usage
        TODAY=$2
        shift 2
        ;;
      -*) usage ;;
      *) break ;;
    esac
  done
  [ -n "$REGISTRY" ] && [ $# -ge 1 ] || usage
  [ -r "$REGISTRY" ] || fatal "registry not readable: $REGISTRY"
  if [ -z "$TODAY" ]; then
    TODAY=$(date +%Y-%m-%d)
  fi
  date_num "$TODAY" || {
    printf 'owned: --today must be YYYY-MM-DD, got %s\n' "$TODAY" >&2
    exit 2
  }
  TODAY_NUM=$DNUM
  lint_registry
  NFILES=0
  for lc_file in "$@"; do
    NFILES=$((NFILES + 1))
    lint_file "$lc_file"
  done
  printf 'lint: files=%s findings=%s\n' "$NFILES" "$NFINDINGS"
  [ "$NFINDINGS" -eq 0 ]
}

# ---------------------------------------------------------------- run

# resolve_owner: set OWNER, SEVERITY, RUNBOOK, REASON, EVENT, ROUTE, PAGE_AFTER from the header
# and the registry.
# An owner that is missing, unknown, or disbanded routes to the registry's _fallback row.
resolve_owner() {
  hget owner
  OWNER=$HV
  hget severity
  SEVERITY=$HV
  hget runbook
  RUNBOOK=$HV
  REASON=-
  if [ -z "$OWNER" ]; then
    REASON=no-owner
  elif ! reg_lookup "$OWNER"; then
    REASON=unknown-owner
  elif [ "$R_STATUS" != active ]; then
    REASON=inactive-owner
  elif ! active_routes; then
    REASON=invalid-owner-route
  fi
  if [ "$REASON" = - ]; then
    case $SEVERITY in
      ticket)
        EVENT=TICKET
        ROUTE=$R_TICKET
        ;;
      *)
        EVENT=PAGE
        ROUTE=$R_PAGE
        ;;
    esac
  else
    EVENT=PAGE
    ROUTE=$FALLBACK_PAGE
  fi
  PAGE_AFTER=1
  hget page-after
  if to_dec "$HV" && [ "$DEC" -ge 1 ]; then
    PAGE_AFTER=$DEC
  fi
  clean "$OWNER"
  C_OWNER=$CL
  clean "$ROUTE"
  C_ROUTE=$CL
  clean "$RUNBOOK"
  C_RUNBOOK=$CL
  clean "$STATE/$NAME.log"
  C_LOG=$CL
}

# spool LINE: append one line; O_APPEND applies separately to each write.
spool() {
  printf '%s\n' "$1" >>"$STATE/alerts.log" || {
    printf 'owned: cannot append to %s/alerts.log; the alert was NOT delivered: %s\n' "$STATE" "$1" >&2
    return 1
  }
}

# emit_alert CLASS STATUS FAILURES: spool one alert unless one is already open for this script.
emit_alert() {
  if [ -e "$STATE/$NAME.alerted" ]; then
    return 0
  fi
  spool "ts=$NOW event=$EVENT script=$NAME owner=$C_OWNER route=$C_ROUTE class=$1 status=$2 failures=$3 reason=$REASON runbook=$C_RUNBOOK log=$C_LOG" || return 1
  printf '%s\n' "$NOW" >"$STATE/$NAME.alerted"
}

release_lock() {
  rm -f "${LOCK:?}/started"
  rmdir "${LOCK:?}" 2>/dev/null
}

cmd_run() {
  REGISTRY=
  STATE=
  NAME=
  while [ $# -gt 0 ]; do
    case $1 in
      --registry)
        [ $# -ge 2 ] || usage
        REGISTRY=$2
        shift 2
        ;;
      --state)
        [ $# -ge 2 ] || usage
        STATE=$2
        shift 2
        ;;
      --name)
        [ $# -ge 2 ] || usage
        NAME=$2
        shift 2
        ;;
      -*) usage ;;
      *) break ;;
    esac
  done
  [ -n "$REGISTRY" ] && [ -n "$STATE" ] && [ $# -ge 1 ] || usage
  script=$1
  shift
  [ -r "$REGISTRY" ] || fatal "registry not readable: $REGISTRY"
  [ -d "$STATE" ] || fatal "state directory missing: $STATE"
  if ! reg_lookup _fallback || ! active_routes; then
    fatal "registry has no usable active _fallback row, so an unowned failure could not be routed"
  fi
  FALLBACK_PAGE=$R_PAGE
  set_name "${script##*/}"
  get_now
  HDR=
  if [ -f "$script" ] && [ -r "$script" ]; then
    read_header "$script"
  fi
  resolve_owner
  if [ ! -f "$script" ] || [ ! -x "$script" ]; then
    printf 'owned: %s: not an executable file\n' "$script" >&2
    emit_alert cannot-exec 126 1 || exit 125
    exit 126
  fi
  # A bare name would be searched in PATH; an absolute or relative path is used as given.
  case $script in
    */*) ;;
    *) script=./$script ;;
  esac
  LOCK=$STATE/$NAME.lock
  if ! mkdir "$LOCK" 2>/dev/null; then
    [ -d "$LOCK" ] || fatal "cannot create $LOCK (it exists and is not a directory, or $STATE is not writable)"
    started=
    if [ -r "$LOCK/started" ]; then
      read -r started <"$LOCK/started"
    fi
    hget max-age
    if ! to_dec "$HV"; then
      printf 'owned: %s: previous run holds %s and max-age is unusable, so a stuck run cannot be told from a slow one\n' "$NAME" "$LOCK" >&2
      emit_alert stuck-lock 125 1 || exit 125
      exit 125
    fi
    maxage=$DEC
    if to_dec "$started"; then
      stuck=$((NOW - DEC))
      if [ "$stuck" -gt "$maxage" ]; then
        printf 'owned: %s: a run started %s seconds ago still holds %s (max-age %s)\n' "$NAME" "$stuck" "$LOCK" "$maxage" >&2
        emit_alert stuck-lock 125 1 || exit 125
        exit 125
      fi
    fi
    printf 'owned: %s: previous run still active, skipping this one\n' "$NAME" >&2
    exit 125
  fi
  trap 'release_lock' EXIT
  printf '%s\n' "$NOW" >"$LOCK/started" || fatal "cannot record the lock start time"
  printf '%s\n' "$NOW" >"$STATE/$NAME.last_start" || fatal "cannot record the start stamp"
  LOG=$STATE/$NAME.log
  : >"$LOG" || fatal "cannot write $LOG"
  "$script" "$@" >"$LOG" 2>&1 </dev/null
  child_rc=$?
  # Map ksh93's 256+N and yash's 384+N to the conventional 128+N before exiting.
  while [ "$child_rc" -gt 255 ]; do
    child_rc=$((child_rc - 128))
  done
  get_now
  if [ "$child_rc" -eq 0 ]; then
    printf '%s\n' "$NOW" >"$STATE/$NAME.last_success.tmp.$$" || fatal "cannot record the success stamp"
    mv -f "$STATE/$NAME.last_success.tmp.$$" "$STATE/$NAME.last_success" || fatal "cannot record the success stamp"
    rm -f "${STATE:?}/${NAME:?}.failures" || fatal "cannot clear the failure counter"
    if [ -e "$STATE/$NAME.alerted" ]; then
      spool "ts=$NOW event=RESOLVED script=$NAME owner=$C_OWNER route=$C_ROUTE class=ok status=0" || exit 125
      rm -f "${STATE:?}/${NAME:?}.alerted" || fatal "cannot clear the alert flag"
    fi
    exit 0
  fi
  if [ "$child_rc" -gt 128 ]; then
    class=signal
  else
    class=failed
  fi
  prev=0
  if [ -r "$STATE/$NAME.failures" ]; then
    read -r prev <"$STATE/$NAME.failures"
  fi
  to_dec "$prev" || DEC=0
  failures=$((DEC + 1))
  printf '%s\n' "$failures" >"$STATE/$NAME.failures" || fatal "cannot record the failure counter"
  printf 'owned: %s failed (status=%s class=%s failures=%s owner=%s route=%s) log=%s\n' "$NAME" "$child_rc" "$class" "$failures" "$C_OWNER" "$C_ROUTE" "$LOG" >&2
  if [ "$failures" -ge "$PAGE_AFTER" ]; then
    emit_alert "$class" "$child_rc" "$failures" || {
      printf 'owned: %s: the script exited %s but its alert could not be spooled\n' "$NAME" "$child_rc" >&2
      exit 125
    }
  fi
  exit "$child_rc"
}

# ---------------------------------------------------------------- check

cmd_check() {
  STATE=
  NAME=
  CHECK_NOW=
  while [ $# -gt 0 ]; do
    case $1 in
      --state)
        [ $# -ge 2 ] || usage
        STATE=$2
        shift 2
        ;;
      --name)
        [ $# -ge 2 ] || usage
        NAME=$2
        shift 2
        ;;
      --now)
        [ $# -ge 2 ] || usage
        CHECK_NOW=$2
        shift 2
        ;;
      -*) usage ;;
      *) break ;;
    esac
  done
  [ -n "$STATE" ] && [ $# -eq 1 ] || usage
  script=$1
  [ -f "$script" ] && [ -r "$script" ] || fatal "$script: not a readable file"
  set_name "${script##*/}"
  if [ -n "$CHECK_NOW" ]; then
    OWNED_NOW=$CHECK_NOW
  fi
  get_now
  read_header "$script"
  hget owner
  clean "$HV"
  owner=$CL
  hget max-age
  to_dec "$HV" || fatal "$script: max-age is missing or not a number, so freshness cannot be judged"
  maxage=$DEC
  last=
  if [ -r "$STATE/$NAME.last_success" ]; then
    read -r last <"$STATE/$NAME.last_success"
  fi
  if ! to_dec "$last"; then
    printf 'NEVER script=%s owner=%s max-age=%s\n' "$NAME" "$owner" "$maxage"
    exit 1
  fi
  last=$DEC
  if [ "$last" -gt "$NOW" ]; then
    printf 'SKEW script=%s owner=%s last-success=%s now=%s\n' "$NAME" "$owner" "$last" "$NOW"
    exit 1
  fi
  age=$((NOW - last))
  if [ "$age" -gt "$maxage" ]; then
    printf 'STALE script=%s owner=%s age=%s max-age=%s\n' "$NAME" "$owner" "$age" "$maxage"
    exit 1
  fi
  printf 'OK script=%s owner=%s age=%s max-age=%s\n' "$NAME" "$owner" "$age" "$maxage"
}

[ $# -ge 1 ] || usage
cmd=$1
shift
case $cmd in
  show) cmd_show "$@" ;;
  lint) cmd_lint "$@" ;;
  run) cmd_run "$@" ;;
  check) cmd_check "$@" ;;
  *) usage ;;
esac
