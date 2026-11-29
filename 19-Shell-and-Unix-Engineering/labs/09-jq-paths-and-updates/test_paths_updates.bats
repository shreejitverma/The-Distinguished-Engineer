#!/usr/bin/env bats
# test_paths_updates.bats - Verification suite for jq paths, update operators, and patch_manifest.sh

setup() {
  load ../lib/lab
  PATCH_SCRIPT="$BATS_TEST_DIRNAME/patch_manifest.sh"
  TMP_DOC="$BATS_TEST_TMPDIR/manifest.json"
  TMP_PATCH="$BATS_TEST_TMPDIR/patch.json"
  TMP_OUT="$BATS_TEST_TMPDIR/out.json"
}

@test "exact path expressions extract paths on null while patterns fail" {
  # Exact path expression succeeds even when root is null
  run_lab_c 'jq -c -n "path(.metadata.labels.env)"'
  [ "$status" -eq 0 ]
  [ "$output" = '["metadata","labels","env"]' ]

  # Pattern path expression on null fails without error suppression
  run_lab_c 'jq -c -n "path(.metadata[].env)" 2>&1'
  [ "$status" -ne 0 ]
  [[ "$output" =~ "Cannot iterate over null" ]]
}

@test "paths(scalars) filters to leaf paths only" {
  cat <<'EOF' >"$TMP_DOC"
{"name":"app","resources":{"cpu":2,"limits":[100,200]}}
EOF

  run_lab_c 'jq -c "[paths(scalars)]" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  [ "$output" = '[["name"],["resources","cpu"],["resources","limits",0],["resources","limits",1]]' ]
}

@test "assignment context binding differs between plain = and update-assignment |=" {
  cat <<'EOF' >"$TMP_DOC"
{"a":{"b":10},"b":20}
EOF

  # Plain assignment = evaluates RHS against root document context
  run_lab_c 'jq -c ".a = .b" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  [ "$output" = '{"a":20,"b":20}' ]

  # Update-assignment |= evaluates RHS against the value at the LHS path
  run_lab_c 'jq -c ".a |= .b" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  [ "$output" = '{"a":10,"b":20}' ]
}

@test "plain assignment multiplies outputs on multiple RHS while |= uses first value" {
  cat <<'EOF' >"$TMP_DOC"
{"a":1,"b":2}
EOF

  # Plain assignment emits one document per RHS output (M = 2 for one LHS path)
  run_lab_c 'jq -c ".a = (10, 20)" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2206 # intentional split on newlines
  lines=($output)
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = '{"a":10,"b":2}' ]
  [ "${lines[1]}" = '{"a":20,"b":2}' ]

  # With N = 2 LHS paths the count stays M = 2 (not N x M = 4) and every path gets the same value
  run_lab_c 'jq -c "(.a, .b) = (10, 20)" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  # shellcheck disable=SC2206 # intentional split on newlines
  lines=($output)
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = '{"a":10,"b":10}' ]
  [ "${lines[1]}" = '{"a":20,"b":20}' ]

  # Update-assignment selects only the first generated value
  run_lab_c 'jq -c ".a |= (10, 20)" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  [ "$output" = '{"a":10,"b":2}' ]
}

@test "update-assignment with empty removes keys identical to del" {
  cat <<'EOF' >"$TMP_DOC"
{"keep":1,"drop":2}
EOF

  run_lab_c 'jq -c ".drop |= empty" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  [ "$output" = '{"keep":1}' ]

  run_lab_c 'jq -c "del(.drop)" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  [ "$output" = '{"keep":1}' ]
}

@test "delpaths preserves index alignment during multiple array deletions" {
  cat <<'EOF' >"$TMP_DOC"
["zero","one","two","three","four","five"]
EOF

  # delpaths removes indices 1 and 3 in one pass based on initial array state
  run_lab "$PATCH_SCRIPT" del-paths "$TMP_DOC" '[[1],[3]]'
  [ "$status" -eq 0 ]
  # In original: [0]="zero", [1]="one", [2]="two", [3]="three", [4]="four", [5]="five"
  # Removing [1] and [3] leaves "zero", "two", "four", "five"
  [ "$output" = '["zero","two","four","five"]' ]
}

@test "array out-of-bounds assignment zero-pads intermediate slots with null" {
  run_lab_c 'jq -c -n ".[3] = \"val\""'
  [ "$status" -eq 0 ]
  [ "$output" = '[null,null,null,"val"]' ]
}

@test "array index limit is enforced at 2^29 elements" {
  # 536870912 is 2^29; assigning to it must trigger Array index too large
  run_lab_c 'jq -n ".[536870912] = 1" 2>&1'
  [ "$status" -ne 0 ]
  [[ "$output" =~ "Array index too large" ]]
}

@test "path depth limit MAX_PATH_DEPTH is enforced at 10000" {
  # 10000 elements path succeeds (returns null on empty document)
  run_lab_c 'jq -n "getpath([range(10000)])"'
  [ "$status" -eq 0 ]
  [ "$output" = "null" ]

  # 10001 elements path exceeds MAX_PATH_DEPTH and aborts with Path too deep
  run_lab_c 'jq -n "getpath([range(10001)])" 2>&1'
  [ "$status" -ne 0 ]
  [[ "$output" =~ "Path too deep" ]]
}

@test "array slice assignment and deletion work via setpath and |=" {
  cat <<'EOF' >"$TMP_DOC"
[0,1,2,3,4]
EOF

  # Slice replacement
  run_lab_c 'jq -c ".[1:3] = [8,9,10]" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  [ "$output" = '[0,8,9,10,3,4]' ]

  # Slice deletion via empty
  run_lab_c 'jq -c ".[1:3] |= empty" "'"$TMP_DOC"'"'
  [ "$status" -eq 0 ]
  [ "$output" = '[0,3,4]' ]
}

@test "RFC 6901 JSON pointer round-trip conversion escapes ~ and / properly" {
  # Encoding path ["a/b", "c~d", 0]
  run_lab "$PATCH_SCRIPT" to-pointer '["a/b","c~d",0]'
  [ "$status" -eq 0 ]
  [ "$output" = "/a~1b/c~0d/0" ]

  # Decoding pointer /a~1b/c~0d/0
  run_lab "$PATCH_SCRIPT" from-pointer "/a~1b/c~0d/0"
  [ "$status" -eq 0 ]
  [ "$output" = '["a/b","c~d",0]' ]
}

@test "RFC 7396 JSON Merge Patch removes null fields and replaces primitives" {
  cat <<'EOF' >"$TMP_DOC"
{"title":"Goodbye!","author":{"givenName":"John","familyName":"Doe"},"tags":["old"]}
EOF

  cat <<'EOF' >"$TMP_PATCH"
{"title":"Hello!","author":{"familyName":null},"tags":["new"]}
EOF

  run_lab "$PATCH_SCRIPT" merge-patch "$TMP_DOC" "$TMP_PATCH"
  [ "$status" -eq 0 ]
  [ "$output" = '{"title":"Hello!","author":{"givenName":"John"},"tags":["new"]}' ]
}

@test "atomic-set updates document atomically and rejects deep paths" {
  cat <<'EOF' >"$TMP_DOC"
{"version":1,"config":{"mode":"debug"}}
EOF

  # Valid atomic update
  run_lab "$PATCH_SCRIPT" atomic-set "$TMP_DOC" "$TMP_OUT" '["config","mode"]' '"production"'
  [ "$status" -eq 0 ]
  [ -f "$TMP_OUT" ]
  run_lab_c 'jq -c . "'"$TMP_OUT"'"'
  [ "$status" -eq 0 ]
  [ "$output" = '{"version":1,"config":{"mode":"production"}}' ]

  # Rejection when path array exceeds depth limit
  # shellcheck disable=SC2016
  run_lab_c '
    deep_path=$(jq -c -n "[range(10001)]")
    "'"$PATCH_SCRIPT"'" atomic-set "'"$TMP_DOC"'" "'"$TMP_OUT"'" "$deep_path" "1" 2>&1
  '
  [ "$status" -eq 2 ]
  [[ "$output" =~ "exceeds maximum allowed limit" ]]
}

@test "untrusted keys with special characters are passed safely via argjson" {
  cat <<'EOF' >"$TMP_DOC"
{}
EOF

  # Keys containing single quotes, double quotes, and slashes
  # shellcheck disable=SC2016
  run_lab_c '
    key="weird/\"key\"with_special"
    path_json=$(jq -c -n --arg k "$key" "[\$k]")
    "'"$PATCH_SCRIPT"'" set-path "'"$TMP_DOC"'" "$path_json" "123" | jq -r --arg k "$key" ".[$k]"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "123" ]
}

@test "pick builds its result with setpath so missing array slots are padded with null" {
  # pick needs jq 1.7 or later
  run_lab_c 'jq -c -n "{\"a\":[1,2,3],\"b\":4} | pick(.a[1], .x)"'
  [ "$status" -eq 0 ]
  [ "$output" = '{"a":[null,2],"x":null}' ]
}

@test "negative array index assignment counts from the end and errors out of range" {
  run_lab_c 'jq -c -n "[1,2,3] | .[-1] = 9"'
  [ "$status" -eq 0 ]
  [ "$output" = '[1,2,9]' ]

  run_lab_c 'jq -c -n "[1,2,3] | .[-4] = 9" 2>&1'
  [ "$status" -ne 0 ]
  [[ "$output" =~ "Out of bounds negative array index" ]]
}
