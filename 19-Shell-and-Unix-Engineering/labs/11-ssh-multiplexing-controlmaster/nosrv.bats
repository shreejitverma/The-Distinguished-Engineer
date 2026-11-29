#!/usr/bin/env bats
# Multiplexing facts that need an ssh client but no server: token expansion, limits, error text.
# shellcheck disable=SC2016 # the single-quoted code belongs to the shell under test

setup() {
  load ../lib/lab
  LABDIR=$BATS_TEST_DIRNAME
}

# sunpath: print sizeof(sun_path) as compiled here.
sunpath() {
  "${CC:-cc}" -Wall -Wextra -Werror -o "$BATS_TEST_TMPDIR/sunpath" "$LABDIR/sunpath.c" || return 1
  "$BATS_TEST_TMPDIR/sunpath"
}

# path_of_length N: print an absolute path of exactly N characters.
path_of_length() {
  awk -v n="$1" 'BEGIN { printf "/"; for (i = 1; i < n; i++) printf "a"; printf "\n" }'
}

@test "ControlPath of sizeof(sun_path) bytes is refused; one byte shorter reaches connect()" {
  size=$(sunpath)
  [ "$size" -ge 100 ]
  long=$(path_of_length "$size")
  [ "${#long}" -eq "$size" ]
  run_lab_c 'ssh -F /dev/null -o ControlPath="$1" -O check h' _ "$long"
  output=${output//$'\r'/}
  [ "$status" -eq 255 ]
  [[ $output == "ControlPath too long ('$long' >= $size bytes)" ]]
  short=$(path_of_length "$((size - 1))")
  run_lab_c 'ssh -F /dev/null -o ControlPath="$1" -O check h' _ "$short"
  output=${output//$'\r'/}
  [ "$status" -eq 255 ]
  # ssh prints at most 100 characters of the path in this message.
  [[ $output == "Control socket connect(${short:0:100}): No such file or directory" ]]
}

@test "-O check against a missing socket fails with status 255 and names the path" {
  run_lab_c 'ssh -F /dev/null -S "$1/missing" -O check h' _ "$BATS_TEST_TMPDIR"
  output=${output//$'\r'/}
  [ "$status" -eq 255 ]
  [[ $output == "Control socket connect($BATS_TEST_TMPDIR/missing): No such file or directory" ]]
}

@test "-O without any ControlPath is a usage error" {
  run_lab_c 'ssh -F /dev/null -O check h' _
  output=${output//$'\r'/}
  [ "$status" -eq 255 ]
  [[ $output == 'No ControlPath specified for "-O" command' ]]
}

@test "%h %p %r and ~ expand inside ControlPath" {
  run_lab_c 'ssh -G -F /dev/null -p 2222 -l bob -o "ControlPath=~/c/%h-%p-%r" example.test 2>/dev/null | awk '"'"'$1 == "controlpath" { print $2 }'"'" _
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/c/example.test-2222-bob" ]
}

# local_host: the %l expansion, which is one of the fields of the %C hash.
local_host() {
  local out
  out=$(ssh -G -F /dev/null -o 'ControlPath=%l' example.test 2>/dev/null) || true
  printf '%s\n' "$out" | awk '$1 == "controlpath" { print $2 }'
}

# sha1_hex: SHA-1 of stdin as 40 hex digits, whichever tool this host has.
sha1_hex() {
  local out
  if command -v sha1sum >/dev/null 2>&1; then
    out=$(sha1sum) || return 1
  else
    out=$(shasum -a 1) || return 1
  fi
  printf '%s\n' "${out%% *}"
}

@test "%C is the SHA-1 of the connection fields, as 40 hex digits" {
  l=$(local_host)
  run_lab_c 'ssh -G -F /dev/null -p 2222 -l bob -o "ControlPath=%C" example.test 2>/dev/null | awk '"'"'$1 == "controlpath" { print $2 }'"'" _
  [ "$status" -eq 0 ]
  got=$output
  [[ $got =~ ^[0-9a-f]{40}$ ]]
  # Older releases hash the plain concatenation; newer sources hash each field with its NUL.
  plain=$(printf '%s' "${l}example.test2222bob" | sha1_hex)
  nul=$(printf '%s\0%s\0%s\0%s\0%s\0' "$l" example.test 2222 bob '' | sha1_hex)
  [ "$got" = "$plain" ] || [ "$got" = "$nul" ]
  # Different port, different socket.
  run_lab_c 'ssh -G -F /dev/null -p 2223 -l bob -o "ControlPath=%C" example.test 2>/dev/null | awk '"'"'$1 == "controlpath" { print $2 }'"'" _
  [ "$status" -eq 0 ]
  [ "$output" != "$got" ]
}

@test "ControlPersist and ControlMaster values parse as documented" {
  run_lab_c 'ssh -G -F /dev/null -o ControlPersist=10m -o ControlMaster=autoask h 2>/dev/null | grep -E "^control(persist|master) " | sort' _
  [ "$status" -eq 0 ]
  [ "$output" = "controlmaster autoask
controlpersist 600" ]
  run_lab_c 'ssh -G -F /dev/null -o ControlPersist=yes h 2>/dev/null | grep "^controlpersist "' _
  [ "$output" = "controlpersist yes" ]
  run_lab_c 'ssh -G -F /dev/null h 2>/dev/null | grep -E "^control(persist|master) " | sort' _
  [ "$output" = "controlmaster false
controlpersist no" ]
}
