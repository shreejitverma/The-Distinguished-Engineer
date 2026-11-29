#!/bin/sh
# patch_manifest.sh - Surgical JSON manifest updates using jq paths and update operators
# Demonstrates path-based mutations, RFC 6901 / RFC 7396 handling, and atomic updates.

set -eu

usage() {
  cat <<'EOF' >&2
Usage: patch_manifest.sh <command> [arguments...]

Commands:
  set-path <file> <path_json> <val_json>
      Update or insert value at the given path array using setpath/2.
  del-paths <file> <paths_matrix_json>
      Remove one or more paths using delpaths/1 (preserving array index alignment).
  to-pointer <path_json>
      Convert jq path array to RFC 6901 JSON Pointer string.
  from-pointer <pointer_string>
      Convert RFC 6901 JSON Pointer string to jq path array.
  merge-patch <target_file> <patch_file>
      Apply RFC 7396 JSON Merge Patch where null removes object keys.
  atomic-set <target_file> <out_file> <path_json> <val_json>
      Validate path depth and atomically write updated document to out_file.
EOF
  exit 1
}

cmd_set_path() {
  file="$1"
  path_json="$2"
  val_json="$3"

  jq -c --argjson p "$path_json" --argjson v "$val_json" 'setpath($p; $v)' "$file"
}

cmd_del_paths() {
  file="$1"
  paths_json="$2"

  jq -c --argjson paths "$paths_json" 'delpaths($paths)' "$file"
}

cmd_to_pointer() {
  path_json="$1"

  jq -r -n --argjson p "$path_json" '
    if ($p | type) != "array" then
      error("Path must be an array")
    elif ($p | length) == 0 then
      ""
    else
      $p | map(tostring | gsub("~"; "~0") | gsub("/"; "~1")) | "/" + join("/")
    end
  '
}

cmd_from_pointer() {
  ptr="$1"

  jq -c -n --arg ptr "$ptr" '
    if $ptr == "" then
      []
    elif ($ptr | startswith("/")) then
      [$ptr | split("/")[1:][] | gsub("~1"; "/") | gsub("~0"; "~") | (. as $s | try tonumber catch $s)]
    else
      error("Invalid RFC 6901 pointer: must start with slash or be empty")
    end
  '
}

cmd_merge_patch() {
  target_file="$1"
  patch_file="$2"

  jq -c -s '
    def json_merge_patch($patch):
      if ($patch | type) == "object" then
        (if type == "object" then . else {} end) as $target
        | reduce ($patch | to_entries[]) as $e ($target;
            if $e.value == null then
              del(.[$e.key])
            else
              .[$e.key] |= json_merge_patch($e.value)
            end
          )
      else
        $patch
      end;
    .[0] as $doc | .[1] as $patch | $doc | json_merge_patch($patch)
  ' "$target_file" "$patch_file"
}

cmd_atomic_set() {
  target_file="$1"
  out_file="$2"
  path_json="$3"
  val_json="$4"

  # Validate path array depth before invocation to prevent stack exhaustion
  depth=$(jq -n --argjson p "$path_json" '$p | length')
  if [ "$depth" -gt 10000 ]; then
    printf 'Error: path depth %d exceeds maximum allowed limit (10000)\n' "$depth" >&2
    exit 2
  fi

  tmp_file="${out_file}.tmp.$$"
  if jq -c --argjson p "$path_json" --argjson v "$val_json" 'setpath($p; $v)' "$target_file" >"$tmp_file"; then
    mv -f "$tmp_file" "$out_file"
  else
    status=$?
    rm -f "$tmp_file"
    return "$status"
  fi
}

[ "$#" -ge 1 ] || usage

cmd="$1"
shift

case "$cmd" in
  set-path)
    [ "$#" -eq 3 ] || usage
    cmd_set_path "$1" "$2" "$3"
    ;;
  del-paths)
    [ "$#" -eq 2 ] || usage
    cmd_del_paths "$1" "$2"
    ;;
  to-pointer)
    [ "$#" -eq 1 ] || usage
    cmd_to_pointer "$1"
    ;;
  from-pointer)
    [ "$#" -eq 1 ] || usage
    cmd_from_pointer "$1"
    ;;
  merge-patch)
    [ "$#" -eq 2 ] || usage
    cmd_merge_patch "$1" "$2"
    ;;
  atomic-set)
    [ "$#" -eq 4 ] || usage
    cmd_atomic_set "$1" "$2" "$3" "$4"
    ;;
  *)
    usage
    ;;
esac
