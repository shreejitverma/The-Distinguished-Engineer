#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2312 # literal dollar signs in code strings for the shell under test; inside a test the comparison decides pass or fail
# The dialect contract of stash: it must parse and run on bash 3.2, so it avoids every feature newer than 3.2.
# Each probe states the release that introduced the feature (bash-5.3 NEWS, sections "new features added to bash-X").

setup() {
  load helpers
  stash_setup
}

teardown() {
  stash_teardown
}

@test "the core parses under the bash under test" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  run_lab -n "$CORE"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the core source uses no bash feature newer than 3.2" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  # Comment lines are dropped first: the header names the avoided features.
  run grep -v '^[[:space:]]*#' "$CORE"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/code-only"
  run grep -nE 'declare -[Ann]|local -[Ann]|typeset -[Ann]|mapfile|readarray|wait -n|coproc|;&|;;&|\|&|&>>|\$\{[A-Za-z_@*]+(,,|\^\^|@[QEPAa])|\{[a-z]+\}[<>]' "$BATS_TEST_TMPDIR/code-only"
  [ "$status" -eq 1 ]
}

@test "features newer than 3.2 are absent from old bash and present from the release that added them" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local ver min code rows=0
  ver=$(bash_version_number)
  # Format: minimum version as major*100+minor, a bar, then code that succeeds from that version on.
  # The rows with minimum 302 are features stash relies on: they must work on every bash that stash supports.
  while IFS='|' read -r min code; do
    rows=$((rows + 1))
    run_lab_c "$code" probe </dev/null
    if [ "$ver" -lt "$min" ]; then
      [ "$status" -ne 0 ] || {
        echo "bash $ver should reject: $code" >&2
        false
      }
    else
      [ "$status" -eq 0 ] || {
        echo "bash $ver should accept: $code (status $status): $output" >&2
        false
      }
    fi
  done <<'ROWS'
400|declare -A m && m[a]=1
400|mapfile -t a </dev/null
400|eval 'v=Ab; : "${v,,}"'
400|eval 'case a in a) : ;& b) : ;; esac'
403|/bin/sleep 1 & wait -n
404|set -u; a=(); : "${a[@]}"
302|printf -v v '%s' x; [ "$v" = x ]
302|v=a; v+=b; [ "$v" = ab ]
302|x=1; n=x; set -u; [ "${!n-}" = 1 ]
302|[[ abc =~ ^a.c$ ]]
302|set -o pipefail
ROWS
  [ "$rows" -eq 11 ]
}

@test "under set -u an empty array is an error before 4.4, which is why stash keeps its one temp file in a scalar" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  local ver
  ver=$(bash_version_number)
  run_lab_c 'set -u; a=(); printf "%s\n" "${a[@]}"; echo done' probe
  if [ "$ver" -lt 404 ]; then
    [ "$status" -ne 0 ]
    [[ $output == *unbound* ]]
  else
    [ "$status" -eq 0 ]
    [ "$output" = "$(printf '\ndone')" ]
  fi
  run_lab_c 'set -u; a=(); set -- ${a[@]+"${a[@]}"}; echo "$# done"' probe
  [ "$status" -eq 0 ]
  [ "$output" = '0 done' ]
}

@test "a trap waits for a foreground command, but a background child plus wait returns at once" {
  bash_family
  [ "$IS_BASH" -eq 1 ] || return 0
  # TERM arrives after 1 second. In both probes the child sleeps 3 seconds.
  # Foreground child: the trap cannot run before the child exits (POSIX.1-2024 XCU 2.12), so it runs at 3 seconds or later.
  run_lab_c 'SECONDS=0; trap "t=\$SECONDS" TERM; (/bin/sleep 1; kill -s TERM $$) & /bin/sleep 3; if [ "$t" -ge 3 ]; then echo deferred; else echo "early-$t"; fi' probe
  [ "$status" -eq 0 ]
  [ "$output" = deferred ]
  # Background child plus wait: wait returns with status 143 about 1 second in, and the trap runs right after.
  run_lab_c 'SECONDS=0; trap "t=\$SECONDS" TERM; (/bin/sleep 1; kill -s TERM $$) & /bin/sleep 3 & w=$!; wait "$w"; rc=$?; kill "$w"; if [ "$t" -lt 3 ]; then echo "prompt $rc"; else echo "late-$t $rc"; fi' probe
  [ "$status" -eq 0 ]
  [ "$output" = 'prompt 143' ]
}
