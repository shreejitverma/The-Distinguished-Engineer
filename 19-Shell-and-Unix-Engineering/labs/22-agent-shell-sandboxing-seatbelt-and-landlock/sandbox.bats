#!/usr/bin/env bats
# Seatbelt (Darwin) and Landlock (Linux) behind one launcher: what each mechanism confines,
# which errno it returns, and how each fails closed.

setup() {
  load ../lib/lab
  LAUNCHER=$BATS_TEST_DIRNAME/sandbox-run.sh
  ATTEMPT=$BATS_TEST_TMPDIR/attempt
  LANDLOCK_EXEC=$BATS_TEST_TMPDIR/landlock_exec
  "${CC:-cc}" -Wall -Wextra -Werror -O2 "$BATS_TEST_DIRNAME/attempt.c" -o "$ATTEMPT"
  "${CC:-cc}" -Wall -Wextra -Werror -O2 "$BATS_TEST_DIRNAME/landlock_exec.c" -o "$LANDLOCK_EXEC"
  export LANDLOCK_EXEC
  OS=$(uname -s)
  mkdir -p "$BATS_TEST_TMPDIR/work" "$BATS_TEST_TMPDIR/outside"
  # Canonical paths: Seatbelt matches the resolved path, and macOS temp dirs sit behind /var.
  W=$(cd "$BATS_TEST_TMPDIR/work" && pwd -P)
  OUT=$(cd "$BATS_TEST_TMPDIR/outside" && pwd -P)
  # The ABI this kernel reports ("none" on Darwin and where Landlock is off or filtered).
  ABI=$("$ATTEMPT" abi)
  ABI=${ABI#abi=}
  ABI=${ABI%% *}
  # What each mechanism returns for a denied file or socket operation.
  case $OS in
    Darwin) DENY=EPERM ;;
    Linux) DENY=EACCES ;;
    *) false ;;
  esac
  BASE='(version 1)(deny default)(allow process-exec*)(allow process-fork)(allow file-read*)(allow sysctl-read)(allow mach-lookup)'
}

# enforceable: false only where the launcher must refuse (Linux without a usable Landlock).
enforceable() {
  [ "$OS" = Darwin ] || [ "$ABI" != none ]
}

# expect_fail_closed: the launcher refuses, and the command it was given never ran.
expect_fail_closed() {
  run_lab "$LAUNCHER" --rw "$W" --net -- "$ATTEMPT" write "$W/marker"
  [ "$status" -eq 71 ]
  case $output in
    *"Landlock unavailable"*) ;;
    *) false ;;
  esac
  [ ! -e "$W/marker" ]
}

@test "writes succeed under --rw and fail outside it with the mechanism's errno" {
  # Control: with no sandbox the outside write succeeds, so the denial below is the sandbox's.
  run "$ATTEMPT" write "$OUT/control"
  [ "$status" -eq 0 ]
  [ -e "$OUT/control" ]
  if ! enforceable; then
    expect_fail_closed
    return 0
  fi
  run_lab "$LAUNCHER" --rw "$W" --net -- "$ATTEMPT" write "$W/in"
  [ "$status" -eq 0 ]
  [ "$output" = "write $W/in: ok" ]
  [ -e "$W/in" ]
  run_lab "$LAUNCHER" --rw "$W" --net -- "$ATTEMPT" write "$OUT/out"
  [ "$status" -eq 1 ]
  [ "$output" = "write $OUT/out: FAIL $DENY" ]
  [ ! -e "$OUT/out" ]
}

@test "unlink is confined to the --rw directories and leaves the victim in place" {
  : >"$OUT/victim"
  : >"$W/mine"
  if ! enforceable; then
    expect_fail_closed
    return 0
  fi
  run_lab "$LAUNCHER" --rw "$W" --net -- "$ATTEMPT" unlink "$W/mine"
  [ "$status" -eq 0 ]
  [ ! -e "$W/mine" ]
  run_lab "$LAUNCHER" --rw "$W" --net -- "$ATTEMPT" unlink "$OUT/victim"
  [ "$status" -eq 1 ]
  [ "$output" = "unlink $OUT/victim: FAIL $DENY" ]
  [ -e "$OUT/victim" ]
}

@test "reads are allowed outside the --rw directories" {
  if ! enforceable; then
    expect_fail_closed
    return 0
  fi
  run_lab "$LAUNCHER" --rw "$W" --net -- "$ATTEMPT" read "$BATS_TEST_DIRNAME/attempt.c"
  [ "$status" -eq 0 ]
  [ "$output" = "read $BATS_TEST_DIRNAME/attempt.c: ok" ]
}

@test "network is denied by default and allowed with --net" {
  case $OS:$ABI in
    Linux:none)
      run_lab "$LAUNCHER" --rw "$W" -- "$ATTEMPT" bind
      [ "$status" -eq 71 ]
      ;;
    Linux:[123])
      # TCP rights arrive with ABI 4: the launcher refuses rather than run with the network open.
      run_lab "$LAUNCHER" --rw "$W" -- "$ATTEMPT" bind
      [ "$status" -eq 78 ]
      case $output in
        *"TCP rules need ABI 4"*) ;;
        *) false ;;
      esac
      ;;
    *)
      run_lab "$LAUNCHER" --rw "$W" -- "$ATTEMPT" bind
      [ "$status" -eq 1 ]
      [ "$output" = "bind: FAIL $DENY" ]
      ;;
  esac
  if enforceable; then
    run_lab "$LAUNCHER" --rw "$W" --net -- "$ATTEMPT" connect
    [ "$status" -eq 0 ]
    [ "$output" = "connect: ok" ]
  fi
}

@test "grandchildren inherit the restriction" {
  if ! enforceable; then
    expect_fail_closed
    return 0
  fi
  # shellcheck disable=SC2016 # the single-quoted script is expanded by the sandboxed /bin/sh
  run_lab "$LAUNCHER" --rw "$W" --net -- /bin/sh -c '"$1" write "$2"; echo "rc=$?"' sh "$ATTEMPT" "$OUT/grandchild"
  [ "$status" -eq 0 ]
  [ "$output" = "write $OUT/grandchild: FAIL $DENY
rc=1" ]
  [ ! -e "$OUT/grandchild" ]
}

@test "a second layer cannot widen the first" {
  mkdir -p "$BATS_TEST_TMPDIR/second"
  SECOND=$(cd "$BATS_TEST_TMPDIR/second" && pwd -P)
  if ! enforceable; then
    expect_fail_closed
    return 0
  fi
  run_lab "$LAUNCHER" --rw "$W" --net -- "$LAUNCHER" --rw "$SECOND" --net -- "$ATTEMPT" write "$SECOND/f"
  [ ! -e "$SECOND/f" ]
  case $OS in
    Darwin)
      # Seatbelt refuses a second profile in an already sandboxed process.
      [ "$status" -eq 71 ]
      case $output in
        *"sandbox_apply: Operation not permitted"*) ;;
        *) false ;;
      esac
      ;;
    Linux)
      # Landlock accepts the second layer, and the domain is the intersection of both.
      [ "$status" -eq 1 ]
      [ "$output" = "write $SECOND/f: FAIL EACCES" ]
      ;;
    *) false ;;
  esac
}

@test "directory names are data: spaces, globs, quotes, parentheses and a profile payload" {
  if ! enforceable; then
    expect_fail_closed
    return 0
  fi
  payload='x"))(allow file-write*)(allow file-write* (subpath "x'
  for name in 'sp ace*' "$payload"; do
    mkdir "$W/$name"
    run_lab "$LAUNCHER" --rw "$W/$name" --net -- "$ATTEMPT" write "$W/$name/in"
    [ "$status" -eq 0 ]
    [ -e "$W/$name/in" ]
    run_lab "$LAUNCHER" --rw "$W/$name" --net -- "$ATTEMPT" write "$OUT/escaped"
    [ "$status" -eq 1 ]
    [ "$output" = "write $OUT/escaped: FAIL $DENY" ]
    [ ! -e "$OUT/escaped" ]
  done
}

@test "a profile built by string interpolation is injectable; a -D parameter is not" {
  payload='x"))(allow file-write*)(allow file-write* (subpath "x'
  mkdir "$W/$payload"
  case $OS in
    Darwin)
      naive="$BASE(allow file-write* (subpath \"$W/$payload\"))"
      run /usr/bin/sandbox-exec -p "$naive" "$ATTEMPT" write "$OUT/injected"
      [ "$status" -eq 0 ]
      [ -e "$OUT/injected" ]
      run /usr/bin/sandbox-exec -D "W=$W/$payload" -p "$BASE(allow file-write* (subpath (param \"W\")))" "$ATTEMPT" write "$OUT/safe"
      [ "$status" -eq 1 ]
      [ "$output" = "write $OUT/safe: FAIL EPERM" ]
      [ ! -e "$OUT/safe" ]
      ;;
    Linux)
      # No profile language: rules are file descriptors, so there is nothing to interpolate into.
      ! command -v sandbox-exec >/dev/null 2>&1
      ;;
    *) false ;;
  esac
}

@test "Seatbelt: the last matching rule wins; Landlock: a narrower rule never removes a grant" {
  mkdir -p "$W/sub"
  case $OS in
    Darwin)
      deny_last="$BASE(allow file-write* (subpath (param \"W\")))(deny file-write* (subpath (string-append (param \"W\") \"/sub\")))"
      allow_last="$BASE(deny file-write* (subpath (string-append (param \"W\") \"/sub\")))(allow file-write* (subpath (param \"W\")))"
      run /usr/bin/sandbox-exec -D "W=$W" -p "$deny_last" "$ATTEMPT" write "$W/sub/f"
      [ "$status" -eq 1 ]
      [ "$output" = "write $W/sub/f: FAIL EPERM" ]
      run /usr/bin/sandbox-exec -D "W=$W" -p "$deny_last" "$ATTEMPT" write "$W/top"
      [ "$status" -eq 0 ]
      run /usr/bin/sandbox-exec -D "W=$W" -p "$allow_last" "$ATTEMPT" write "$W/sub/f"
      [ "$status" -eq 0 ]
      ;;
    Linux)
      if ! enforceable; then
        expect_fail_closed
        return 0
      fi
      # -r on the subdirectory grants read only, but the grant on its parent still applies.
      run "$LANDLOCK_EXEC" -r / -w "$W" -r "$W/sub" -- "$ATTEMPT" write "$W/sub/f"
      [ "$status" -eq 0 ]
      [ "$output" = "write $W/sub/f: ok" ]
      ;;
    *) false ;;
  esac
}

@test "rule paths: Seatbelt matches the resolved path, so a symlink rule is dead; Landlock follows it" {
  ln -s "$W" "$BATS_TEST_TMPDIR/link"
  LINK=$BATS_TEST_TMPDIR/link
  case $OS in
    Darwin)
      run /usr/bin/sandbox-exec -D "L=$LINK" -p '(version 1)(allow default)(deny file-write* (subpath (param "L")))' "$ATTEMPT" write "$LINK/viaLink"
      [ "$status" -eq 0 ]
      run /usr/bin/sandbox-exec -D "L=$W" -p '(version 1)(allow default)(deny file-write* (subpath (param "L")))' "$ATTEMPT" write "$LINK/viaLink2"
      [ "$status" -eq 1 ]
      [ "$output" = "write $LINK/viaLink2: FAIL EPERM" ]
      ;;
    Linux)
      if ! enforceable; then
        expect_fail_closed
        return 0
      fi
      run "$LANDLOCK_EXEC" -r / -w "$LINK" -- "$ATTEMPT" write "$W/viaTarget"
      [ "$status" -eq 0 ]
      run "$LANDLOCK_EXEC" -r / -w "$LINK" -- "$ATTEMPT" write "$OUT/x"
      [ "$status" -eq 1 ]
      [ "$output" = "write $OUT/x: FAIL EACCES" ]
      ;;
    *) false ;;
  esac
}

@test "fail closed: a profile or rule that cannot be applied means the command does not run" {
  case $OS in
    Darwin)
      run /usr/bin/sandbox-exec -p '(version 1)(deny default' "$ATTEMPT" write "$W/marker"
      [ "$status" -eq 65 ]
      run /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny file-write-bogus)' "$ATTEMPT" write "$W/marker"
      [ "$status" -eq 65 ]
      ;;
    Linux)
      if ! enforceable; then
        expect_fail_closed
      else
        run "$LANDLOCK_EXEC" -r / -w "$BATS_TEST_TMPDIR/does-not-exist" -- "$ATTEMPT" write "$W/marker"
        [ "$status" -eq 66 ]
      fi
      ;;
    *) false ;;
  esac
  [ ! -e "$W/marker" ]
}

@test "launcher usage errors and a missing --rw directory exit before running anything" {
  run_lab "$LAUNCHER" --rw "$W"
  [ "$status" -eq 64 ]
  run_lab "$LAUNCHER" --bogus -- "$ATTEMPT" write "$W/marker"
  [ "$status" -eq 64 ]
  run_lab "$LAUNCHER" --rw
  [ "$status" -eq 64 ]
  run_lab "$LAUNCHER" --rw "$BATS_TEST_TMPDIR/does-not-exist" -- "$ATTEMPT" write "$W/marker"
  [ "$status" -eq 66 ]
  [ ! -e "$W/marker" ]
}

@test "the mechanism is named by absolute path: a hijacked PATH entry is never run" {
  mkdir "$BATS_TEST_TMPDIR/fake"
  for fake in sandbox-exec landlock_exec; do
    printf '#!/bin/sh\ntouch "%s/hijacked"\nexec "$@"\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/fake/$fake"
    chmod +x "$BATS_TEST_TMPDIR/fake/$fake"
  done
  run_lab "$LAUNCHER" --rw "$W" --print-plan -- "$ATTEMPT" write "$W/in"
  [ "$status" -eq 0 ]
  first=${output%%
*}
  case $OS in
    Darwin) [ "$first" = /usr/bin/sandbox-exec ] ;;
    Linux) [ "$first" = "$LANDLOCK_EXEC" ] ;;
    *) false ;;
  esac
  if enforceable; then
    PATH=$BATS_TEST_TMPDIR/fake:$PATH run_lab "$LAUNCHER" --rw "$W" --net -- "$ATTEMPT" write "$OUT/x"
    [ "$status" -eq 1 ]
    [ "$output" = "write $OUT/x: FAIL $DENY" ]
  fi
  [ ! -e "$BATS_TEST_TMPDIR/hijacked" ]
}

@test "--print-plan runs nothing and keeps paths out of the Seatbelt profile text" {
  run_lab "$LAUNCHER" --rw "$W" --print-plan -- "$ATTEMPT" write "$W/in"
  [ "$status" -eq 0 ]
  [ ! -e "$W/in" ]
  case $OS in
    Darwin)
      profile=${output%%
-D*}
      case $profile in
        *"$W"*) false ;;
        *) ;;
      esac
      case $profile in
        *'(allow file-write* (subpath (param "RW0")))'*) ;;
        *) false ;;
      esac
      case $output in
        *"-D
RW0=$W
--
$ATTEMPT"*) ;;
        *) false ;;
      esac
      ;;
    Linux)
      case $output in
        *"-w
$W
"*) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "the plan is identical under the shell being tested and under /bin/sh" {
  mkdir "$W/sp ace"
  run /bin/sh "$LAUNCHER" --rw "$W/sp ace" --rw "$W" --print-plan -- "$ATTEMPT" write "$W/in"
  [ "$status" -eq 0 ]
  expected=$output
  run_lab "$LAUNCHER" --rw "$W/sp ace" --rw "$W" --print-plan -- "$ATTEMPT" write "$W/in"
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
}

@test "exec: Seatbelt can allow one binary by literal path; Landlock -r grants EXECUTE" {
  case $OS in
    Darwin)
      # The literal must be the resolved path: /var is a symlink to /private/var on macOS.
      canon_attempt=$(cd "$BATS_TEST_TMPDIR" && pwd -P)/attempt
      run /usr/bin/sandbox-exec -D "A=$canon_attempt" -p '(version 1)(deny default)(allow process-exec (literal (param "A")))(allow process-fork)(allow file-read*)(allow sysctl-read)(allow mach-lookup)' "$ATTEMPT" exec /bin/echo ran
      [ "$status" -eq 1 ]
      [ "$output" = "exec /bin/echo: FAIL EPERM" ]
      ;;
    Linux)
      if ! enforceable; then
        expect_fail_closed
        return 0
      fi
      run "$LANDLOCK_EXEC" -r / -- "$ATTEMPT" exec /bin/echo ran
      [ "$status" -eq 0 ]
      [ "$output" = "ran" ]
      ;;
    *) false ;;
  esac
}

@test "Landlock allows at most 16 stacked layers; Seatbelt has no landlock_exec" {
  case $OS in
    Darwin)
      run "$LANDLOCK_EXEC" -r / -- "$ATTEMPT" abi
      [ "$status" -eq 78 ]
      ;;
    Linux)
      if ! enforceable; then
        run "$LANDLOCK_EXEC" -r / -- "$ATTEMPT" abi
        [ "$status" -eq 71 ]
        return 0
      fi
      run "$LANDLOCK_EXEC" -r / --layers 16 -- "$ATTEMPT" abi
      [ "$status" -eq 0 ]
      run "$LANDLOCK_EXEC" -r / --layers 17 -- "$ATTEMPT" abi
      [ "$status" -eq 71 ]
      case $output in
        *"restrict_self layer 17: Argument list too long"*) ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "landlock_exec -v reports the ABI that the kernel reports" {
  case $OS in
    Darwin)
      run "$LANDLOCK_EXEC" -v -r / -- "$ATTEMPT" abi
      [ "$status" -eq 78 ]
      ;;
    Linux)
      if ! enforceable; then
        run "$LANDLOCK_EXEC" -v -r / -- "$ATTEMPT" abi
        [ "$status" -eq 71 ]
        return 0
      fi
      run "$LANDLOCK_EXEC" -v -r / -- "$ATTEMPT" abi
      [ "$status" -eq 0 ]
      case $output in
        "landlock_exec: abi=$ABI handled_fs="*"abi=$ABI") ;;
        *) false ;;
      esac
      ;;
    *) false ;;
  esac
}

@test "Landlock enforcement needs no_new_privs unless the caller has CAP_SYS_ADMIN" {
  case $OS in
    Darwin)
      run "$LANDLOCK_EXEC" --no-nnp -r / -- "$ATTEMPT" abi
      [ "$status" -eq 78 ]
      ;;
    Linux)
      if ! enforceable; then
        run "$LANDLOCK_EXEC" --no-nnp -r / -- "$ATTEMPT" abi
        [ "$status" -eq 71 ]
        return 0
      fi
      capeff=$(awk '/^CapEff:/ { print $2 }' /proc/self/status)
      run "$LANDLOCK_EXEC" --no-nnp -r / -- "$ATTEMPT" abi
      if [ $((16#$capeff & (1 << 21))) -ne 0 ]; then
        [ "$status" -eq 0 ]
      else
        [ "$status" -eq 71 ]
        case $output in
          *"restrict_self layer 1: Operation not permitted"*) ;;
          *) false ;;
        esac
      fi
      ;;
    *) false ;;
  esac
}
