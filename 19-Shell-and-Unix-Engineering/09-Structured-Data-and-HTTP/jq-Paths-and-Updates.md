---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://github.com/jqlang/jq/blob/master/src/jv_aux.c"
  - "https://github.com/jqlang/jq/blob/master/src/execute.c"
  - "https://github.com/jqlang/jq/blob/master/src/builtin.jq"
  - "https://github.com/jqlang/jq/blob/master/src/parser.y"
  - "https://github.com/jqlang/jq/blob/master/src/jv.c"
  - "https://www.rfc-editor.org/rfc/rfc6901"
  - "https://www.rfc-editor.org/rfc/rfc7396"
  - "https://nvd.nist.gov/vuln/detail/CVE-2024-23337"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-33947"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/"
  - "https://github.com/jqlang/jq/blob/master/NEWS.md"
  - "https://github.com/jqlang/jq/blob/master/src/jv.h"
  - "https://github.com/jqlang/jq/blob/master/src/jv_parse.c"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/jv_aux.c"
  - "https://github.com/jqlang/jq/blob/jq-1.6/src/builtin.jq"
  - "https://github.com/jqlang/jq/blob/jq-1.5/builtin.c"
  - "https://github.com/jqlang/jq/releases/tag/jq-1.8.2"
  - "https://github.com/itchyny/gojq/blob/main/README.md"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/jv.c"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/jv.h"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/builtin.jq"
  - "https://github.com/01mf02/jaq/blob/main/README.md"
---

# jq Paths and Updates

> [!summary] Claim
> In jq, paths are first-class array representations of document locations that decouple structural traversal from data mutation, enabling purely functional, non-destructive updates via the update-assignment operator `|=` and low-level path primitives.

Part of [Structured Data and HTTP](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: jq compiles path expressions to bytecode tracking arrays of keys and indices, executing updates via internal `_modify` loops over `setpath` and `delpaths`.
- Rule: Always use the update-assignment operator `|=` when transforming a field relative to its existing value, reserving plain assignment `=` solely for setting a target to an expression evaluated against the root document.
- Trap: Assigning to an out-of-bounds array index auto-vivifies sparse arrays by allocating every intermediate index and padding it with `null` (16 bytes per slot), which causes massive heap exhaustion on large indices.
- Portability fact: The deprecated `leaf_paths` filter was removed in jq 1.7 in favor of `paths(scalars)` (jq NEWS, #2666), and jq 1.8.2 (released 2026-06-20) enforces a hard limit of 10,000 components on path arrays (`MAX_PATH_DEPTH`, CVE-2026-33947) (as of 2026-11).
- When not to use it: Do not use jq path updates for stream processing multi-gigabyte files or complex multi-document relational joins; use [[jq-Streaming-Large-Inputs]] or migrate to Python, Go, or DuckDB.

## Mental model

```mermaid
graph TD
    Input["Input Document<br/>(Immutable root jv)"] --> PathGen["Path Resolution<br/>path(expr) / paths(scalars)<br/>Generates array of keys/indices"]
    Input --> Context["Target Extraction<br/>getpath($p)<br/>Extracts target subtree"]
    PathGen --> UpdateEngine["_modify Engine<br/>reduce path(paths) as $p<br/>Evaluates RHS on target value"]
    Context --> UpdateEngine
    UpdateEngine --> Decision{"RHS Filter Output?"}
    Decision -- "Value ($v)" --> SetPath["setpath([0] + $p; $v)<br/>Writes updated value to tree"]
    Decision -- "empty" --> MarkDel["Track Deletion<br/>setpath([1, len]; $p)"]
    MarkDel --> DelPaths["delpaths($dot[1])<br/>Sorts paths, rebuilds each level in one pass"]
    SetPath --> Output["Output Document<br/>Updated root jv emitted"]
    DelPaths --> Output
```

The diagram illustrates how jq implements mutation without in-place side effects on immutable data structures.
When an update-assignment expression executes, jq decomposes the left-hand side into concrete path arrays consisting of object key strings and array integer indices.
The internal `_modify` engine iterates over each resolved path using `reduce`, extracting the subtree at that path using `getpath` and binding it to the current context `.` for the right-hand side filter.
If the right-hand side filter outputs a replacement value, `setpath` constructs an updated document tree preserving unassigned nodes.
If the right-hand side filter outputs nothing (`empty`), the path is pushed onto a deletion list, and `delpaths` sorts the list and removes every marked index against the original positions in a single pass, which prevents array index shifting corruption.
The engine finally returns a new root JSON value (`jv`), leaving the original input unmodified in memory.

## How it works

In jq, JSON data structures are represented as reference-counted C structures known as `jv` (defined in `src/jv.h`).
Paths within these structures are represented as standard JSON arrays containing strings (for object field dereferences), numbers (for array indices), or objects containing `start` and `end` integer keys (for array and string slices).
Because jq is a purely functional stream processing language, no JSON document is ever mutated directly in place unless its reference count is exactly one.
Updates are synthesized through functional path traversal, subtree extraction, transformation, and structural rebuilding.

### 1. Path Expression Compilation and Tracking

The virtual machine evaluates path expressions through dedicated bytecode instructions in `src/execute.c`.
When `path(EXP)` is called, the compiler wraps the target expression between `PATH_BEGIN` and `PATH_END` opcodes.
The `PATH_BEGIN` instruction initializes a tracking array in the execution state `jq->path = jv_array()` and records the current pointer in `jq->value_at_path`.
As the virtual machine executes indexing instructions (`INDEX` and `INDEX_OPT` for operations such as `.foo` or `.[2]`), the helper function `path_append()` records each key or index into `jq->path`.
Crucially, the helper function `path_intact()` verifies that the value being traversed has not been modified by an intervening filter:

```c
/* src/execute.c */
static int path_intact(jq_state *jq, jv curr) {
  if (jq->subexp_nest == 0 && jv_get_kind(jq->path) == JV_KIND_ARRAY) {
    return jv_identical(curr, jv_copy(jq->value_at_path));
  } else {
    jv_free(curr);
    return 1;
  }
}
```

If an author supplies an invalid path expression such as `path(.a | reverse)`, the `PATH_END` instruction finds that the result is not identical to the value reached by the recorded path.
The virtual machine immediately raises a runtime error: `Invalid path expression with result ...` (jq 1.8.2 prints `Invalid path expression with result [2,1]` for input `{"a":[1,2]}`); an index applied to a non-path value fails earlier in `INDEX` with `Invalid path expression near attempt to access element ...` (`src/execute.c`).
If an expression uses an exact path expression (such as `path(.metadata.labels.env)`), the path resolves even if intermediate objects evaluate to `null`.
If an expression uses an iterating generator pattern (such as `path(.metadata[].env)`), traversal iterates over existing elements and raises an error on `null` unless explicitly silenced using the optional traversal operator `?`.

### 2. Assignment Operator Desugaring: Plain `=` vs Update-Assignment `|=`

The jq parser desugars assignment operators in `src/parser.y` (simplified excerpt; the real grammar interleaves other operators between these rules):

```c
/* src/parser.y */
Expr '=' Expr {
  $$ = gen_call("_assign", BLOCK(gen_lambda($1), gen_lambda($3)));
} |
Expr "|=" Expr {
  $$ = gen_call("_modify", BLOCK(gen_lambda($1), gen_lambda($3)));
} |
Expr "+=" Expr {
  $$ = gen_update($1, $3, '+');
}
```

The underlying library implementations are written in jq itself within `src/builtin.jq` (this `_modify`, with its deletion list, dates from jq 1.7, #2133; jq 1.6 called `delpaths([$p])` once per path, which mis-deleted array elements):

```jq
/* src/builtin.jq */
def _assign(paths; $value): reduce path(paths) as $p (.; setpath($p; $value));

def _modify(paths; update):
    reduce path(paths) as $p ([., []];
        . as $dot
      | null
      | label $out
      | ($dot[0] | getpath($p)) as $v
      | (
          (   $v
            | update
            | (., break $out) as $v
            | $dot
            | setpath([0] + $p; $v)
          ),
          (
              $dot
            | setpath([1, (.[1] | length)]; $p)
          )
        )
    ) | . as $dot | $dot[0] | delpaths($dot[1]);
```

This desugaring reveals four foundational design invariants:
1. Context Binding: In plain assignment `.a = .b`, the right-hand side is evaluated with `.` bound to the root document, copying root `.b` into `.a`.
In update-assignment `.a |= .b`, the right-hand side is evaluated with `.` bound to the target value at `.a`, setting `.a` to the value of its own nested field `.a.b`.
2. Output Cardinality: Plain assignment `_assign` passes `$value` into `setpath`.
If the right-hand side produces multiple outputs (such as `.a = (1, 2)`), jq emits one full document per right-hand side output, each with every left-hand side path set to that value: `$value` binds each output in turn and the `reduce` over all paths runs once per binding, so the output count is M, not N x M (measured with jq 1.8.2: `(.x, .y) = (1, 2)` emits two documents).
Conversely, `_modify` wraps the right-hand side evaluation in `(., break $out) as $v`, ensuring that update-assignment consumes only the first output of the right-hand side and discards subsequent backtrack states.
3. Deletion Semantics: If the right-hand side of `|=` evaluates to `empty`, the first branch of the union in `_modify` produces no values.
Execution falls through to the backtrack branch, appending path `$p` to the deletion list `$dot[1]`.
At the completion of the reduction, `delpaths($dot[1])` deletes the selected paths from the document.
Consequently, `.target |= empty` is semantically equivalent to `del(.target)`.
4. Arithmetic Updates: Compound update operators (`+=`, `-=`, `*=`, `/=`, `%=`) are transformed by `gen_update()` into a temporary variable binding: the right-hand side is evaluated against the original input `.` (not the target), each of its outputs is bound to the variable, and `_modify` applies `. op $tmp` to every path, so `{"a":1} | .a += (1, 2)` emits two documents; `//=` goes through the separate `gen_definedor_assign()` (`src/parser.y`).

### 3. C Primitives and Auto-Vivification in `src/jv_aux.c`

The core mutations occur in C within `src/jv_aux.c`:
- `jv_getpath(root, path)`: Traverses the hierarchy recursively.
If an index or key does not exist, it frees intermediate references and returns `jv_null()`.
- `jv_setpath(root, path, value)`: Recursively descends into `root`.
To prevent $O(N^2)$ reallocation during recursive updates, `jv_setpath` temporarily unlinks the target child by setting its slot in `root` to `null` before recursing, dropping the child's reference count to 1 and enabling in-place mutation:

```c
/* src/jv_aux.c */
root = jv_set(root, jv_copy(pathcurr), jv_null());
return jv_set(root, pathcurr, jv_setpath(subroot, pathrest, value));
```

- Auto-Vivification: In `jv_set(t, k, v)`, if the target container `t` is `null`, jq dynamically creates a container based on the type of key `k`.
If `k` is a string, `t` becomes a newly allocated JSON object (`jv_object()`).
If `k` is a number or a slice descriptor object, `t` becomes a newly allocated JSON array (`jv_array()`).
- Sparse Array Expansion: In `src/jv.c:jvp_array_write()`, setting an array index larger than the current array length causes jq to resize the array allocation and fill every intermediate gap with `JV_NULL`; each slot holds a full `jv`, which is 16 bytes (`kind_flags`, `pad_`, `offset`, `size`, and an 8-byte union in `src/jv.h`).
- Array Slice Assignment: If `k` is a slice descriptor `{"start": s, "end": e}`, `parse_slice()` normalizes boundary bounds.
If the replacement value `v` has a length different from `e - s`, `jv_set` shifts subsequent array elements right or left to grow or shrink the array.

### 4. Deletion Pruning and Index Alignment via `delpaths`

Deleting multiple elements from JSON arrays presents an index invalidation problem.
If index 1 and index 3 are deleted sequentially in ascending order, deleting index 1 shifts former index 3 to index 2, causing the second deletion to corrupt an unrelated element.
To resolve this, `jv_delpaths()` in `src/jv_aux.c` sorts the path matrix using `jv_sort()` (ascending) before invoking `delpaths_sorted()`.
The function groups paths by common prefixes at the current depth, recurses into each group, and collects the keys to delete at this level into one list passed to `jv_dels()`.
For an array, `jv_dels()` walks the original array once in ascending order and appends every element whose index is not in the list (negative indices and slices included) to a new array.
Because every index is compared against the original positions and nothing is removed until the new array is built, no deletion can shift the index of another.

### 5. Path-Based Builtins Built on the Same Primitives

Several builtins are thin layers over `path()`, `getpath`, `setpath`, and `delpaths`, so they inherit the same rules (definitions from `src/builtin.jq` at tag `jq-1.8.2`):
- `paths` is `path(recurse)|select(length > 0)` and `paths(f)` is `path(recurse|select(f))|select(length > 0)`, so the root path `[]` is never emitted and `paths(f)` filters on the value at each path; `{"a":{"b":1}} | [paths]` emits `[["a"],["a","b"]]` (measured with jq 1.8.2).
- `del(f)` is `delpaths([path(f)])`, so `del(.a[0], .b)` collects both paths first and deletes them in one pass, with the same index-alignment guarantee as section 4.
- `pick(pathexps)` is `reduce path(pathexps) as $a (null; setpath($a; $in|getpath($a)))` and was added in jq 1.7 (jq NEWS, #2656); because it starts from `null` and uses `setpath`, `{"a":[1,2,3]} | pick(.a[1])` yields `{"a":[null,2]}`, with the same padding rule as sparse array writes (lab test 15).
- Assignment to a negative array index counts from the end when it is in range: `[1,2,3] | .[-1] = 9` is `[1,2,9]`, while `.[-4] = 9` fails with `Out of bounds negative array index` (measured with jq 1.8.2; lab test 16).
- `getpath` returns `null` for a missing key but raises an error when the path descends through a value of the wrong type: `{"a":1} | getpath(["a","b"])` fails with `Cannot index number with string ("b")` (measured with jq 1.8.2).

### 6. Standards Mapping: RFC 6901 and RFC 7396

jq path semantics map directly to Internet Engineering Task Force (IETF) structured data standards:
- RFC 6901 (JSON Pointer): A JSON pointer is a string format referencing document nodes.
A jq path array converts to an RFC 6901 pointer by stringifying elements, escaping `~` to `~0` and `/` to `~1`, and joining tokens with `/`.
- RFC 7396 (JSON Merge Patch): RFC 7396 defines a patching mechanism where providing a key with value `null` removes the key from the target object.
In standard jq, the object addition operator `+` sets the key to `null` rather than deleting it.
A true RFC 7396 merge patch requires recursive descent using `del(.[key])` for null values and `|=` for recursive sub-objects.

## Numbers and limits

| Metric / Parameter | Value | Scope / Location | Source / Verification |
|---|---|---|---|
| `MAX_PATH_DEPTH` | 10,000 components | Path length limit checked in `jv_getpath`, `jv_setpath`, `jv_delpaths` (`src/jv_aux.c:387` at tag `jq-1.8.2`, line 391 on master) | Added in jq 1.8.2 for CVE-2026-33947 (jq NEWS); verified in lab test 9 |
| Max Array Index | 536,870,911 (`2^29 - 1`), so at most 536,870,912 elements | `idx > (INT_MAX >> 2) - jvp_array_offset(j)` in `src/jv.c:1020` | Added in jq 1.8.0 for CVE-2024-23337 (jq NEWS); index 536,870,911 accepted with jq 1.8.2 (measured) |
| Index Overflow Boundary | Index 536,870,912 (`2^29`) | Triggers `Array index too large` runtime error | Measured in lab test 8 (as of 2026-11) |
| Max Integer Limit (Historical) | 2,147,483,647 | Index at the signed 32-bit int limit causing DoS in jq <= 1.7.1 | CVE-2024-23337 NVD record |
| `MAX_PARSING_DEPTH` | 10,000 levels | JSON parser nesting ceiling in `src/jv_parse.c` (256 through jq 1.7.1) | `src/jv_parse.c` at tags `jq-1.7.1` and `jq-1.8.0` (as of 2026-11) |
| `MAX_CMP_DEPTH` | 10,000 levels | Recursion ceiling of `jvp_cmp()`, used by sorting and comparison, in `src/jv_aux.c` | Added in jq 1.8.2 (absent at tag `jq-1.8.1`; CVE-2026-47770 in jq NEWS) |
| Update Cardinality (`\|=`) | 1 output value | Right-hand side output count consumed by `_modify` | `(., break $out)` in `src/builtin.jq:24`; lab test 4 |
| Plain Assignment Outputs (`=`) | M outputs | One document per RHS output, each with all N LHS paths set | `_assign` reduction in `src/builtin.jq:14`; lab test 4 (N = 2) |
| `jv` value size | 16 bytes | The `jv` handle itself; an array container adds a 16-byte `jvp_array` header (refcount, length, allocated length) before its element table | `typedef struct { ... } jv;` in `src/jv.h` and `jvp_array` in `src/jv.c` at tag `jq-1.8.2`; `sizeof(jv)` and the header offset measured by compiling against those sources (both 16) |
| Sparse Array Overhead | 16 bytes per slot | Each padded slot stores a full `JV_NULL` `jv` in the `jvp_array` element table | `jvp_array_write()` in `src/jv.c` and the `jv` layout in `src/jv.h` |

## Portability

The table below documents shell environment interactions when invoking jq path operations, and implementation divergences across jq versions and alternative engines.

| Environment / Tool | Path Argument Handling | Array and Key Splitting | `pipefail` / Status Handling | Path Engine Quirks and Version Divergences |
|---|---|---|---|---|
| POSIX sh (Standard) | Must quote JSON args in single quotes | Requires manual looping; no native arrays | `set -o pipefail` is standard since POSIX.1-2024 (XCU 2.9.2 Pipelines) | Uses external `jq` binary via `fork` / `exec` (POSIX.1-2024 XCU 2.9.1.4 Command Search and Execution) |
| macOS bash 3.2 | Supports `$'...'`, but not `\u` escapes (measured: `A` stays literal) | `IFS` splitting handles unquoted parameters | `set -o pipefail` supported natively (measured) | Frozen at 3.2.57; uses its bundled GNU readline, not libedit (`otool -L /bin/bash` lists neither library) |
| Current bash (5.2+) | Full ANSI C strings and `declare -A` | Array expansion via `"${arr[@]}"` preserved | `set -o pipefail` standard; exit status preserved | Fully compatible with complex jq `--argjson` array injections |
| zsh (Native) | Does not split unquoted expansions | 1-based indexing; words not split by default | `set -o pipefail` supported natively | Passes literal JSON strings intact without word-splitting surprises |
| zsh (`--emulate sh`) | Standard word splitting enabled (measured) | `KSH_ARRAYS` is set, so arrays are 0-based (measured) | `set -o pipefail` supported (measured) | Standard POSIX shell emulation behavior |
| dash (0.5.12) | No `$'...'` ANSI C quoting support (measured: `$'a\tb'` stays literal) | No shell arrays; positional parameters only | Debian 13's dash 0.5.12-12 accepts `set -o pipefail` (measured) | Highly optimized process spawning for shell wrapper scripts |
| BusyBox ash (1.37.0) | Partial `$'...'`: `\x42` is decoded, `A` stays literal (measured on Alpine 3.22) | Positional parameters `${1+"$@"}` | Alpine's 1.37.0 build accepts `set -o pipefail` (measured); other builds depend on configuration | Runs the standard jq binary unchanged |
| ksh93 (93u+m 1.0.10) | Uses sockets for pipelines under default (measured in the shell matrix) | Preserves quotes; strict array expansions | Sockets can yield `ECONNRESET` instead of `EPIPE` | Runs the external jq binary unchanged; socket pipes change write errors, not jq output |
| mksh (R59) | Alpine ships R59 2020/10/31 and Debian R59 2025/04/26 (measured); they differ on async-job signal dispositions | Builtin `cat` on Alpine; tracked alias for `/usr/bin/cat` on Debian (measured with `whence -v cat`) | Supports `set -o pipefail` (measured on both) | Strict syntax parser; rejects malformed shell parameter expansions |
| jq 1.5 | Supports `leaf_paths` (alias of `paths(scalars)`) | Keeps insertion order; `keys_unsorted` exists (`builtin.c` at tag `jq-1.5`) | Exit status 0 on successful filter run | `_modify` was `reduce path(paths) as $p (.; setpath($p; getpath($p) \| update))` with no deletion list (`builtin.c` at tag `jq-1.5`) |
| jq 1.6 | Deprecated `leaf_paths` (1.6 manual: "will be removed in the next major release") | Retains object key insertion order | Exit status 0 on successful filter run | `\|=` consumes the FIRST output value via `label $out` / `break $out`, and `empty` calls `delpaths([$p])` per path (`src/builtin.jq` at tag `jq-1.6`) |
| jq 1.7 / 1.7.1 | `leaf_paths` removed (jq NEWS, #2666) | `paths(f)` already existed (defined in jq 1.5); key order preserved | `--exit-status` (`-e`) sets exit 1 on `false`/`null` | `\|= empty` on arrays fixed (#2133); vulnerable to CVE-2024-23337 signed integer overflow |
| jq 1.8.x (as of 2026-11) | `paths(scalars)` standard | Key order preserved; parser depth 10,000 since 1.8.0 | Exit status standard | 536M array element cap since 1.8.0; `MAX_PATH_DEPTH` (10,000) only since 1.8.2 (jq NEWS) |
| gojq (Go implementation) | Pure Go reimplementation of jq; its README lists the intentional differences (no `$__loc__`, `input_line_number`, `--ascii-output`, or `--seq`) | Does not keep insertion order; sorts object keys by default (gojq README) | Command line compatible; no `-S` (sorts by default) | Arbitrary-precision integers; lacks `keys_unsorted` filter (gojq README) |
| jaq (Rust implementation) | Aims to preserve compatibility with jq in most cases (jaq README); not run in this note | Not run in this note | Command line compatible in intent (jaq README) | Its benchmark table lists `reduce-update`, `kv-update`, `tree-update`, and `tree-paths` against jq 1.8.1 and gojq 0.12.18; it takes no countermeasures against resource exhaustion (jaq README, Security) |

## Worked example

The complete production script and test suite are located in the vault lab directory: [lab](../labs/09-jq-paths-and-updates/).

The shell script `patch_manifest.sh` provides a robust interface for performing atomic JSON manifest updates, converting between jq paths and RFC 6901 JSON pointers, and executing RFC 7396 JSON merge patches:

```sh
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
```

Executing the lab test suite on the macOS host with jq 1.8.2 (2026-11) captures the following output; tests 8 and 9 need jq 1.8.0 and 1.8.2 or later respectively, and test 15 needs jq 1.7 or later; test 13 exercises the wrapper script's own depth guard, while test 9 exercises jq's limit:

```text
$ bats labs/09-jq-paths-and-updates/test_paths_updates.bats
1..16
ok 1 exact path expressions extract paths on null while patterns fail
ok 2 paths(scalars) filters to leaf paths only
ok 3 assignment context binding differs between plain = and update-assignment |=
ok 4 plain assignment multiplies outputs on multiple RHS while |= uses first value
ok 5 update-assignment with empty removes keys identical to del
ok 6 delpaths preserves index alignment during multiple array deletions
ok 7 array out-of-bounds assignment zero-pads intermediate slots with null
ok 8 array index limit is enforced at 2^29 elements
ok 9 path depth limit MAX_PATH_DEPTH is enforced at 10000
ok 10 array slice assignment and deletion work via setpath and |=
ok 11 RFC 6901 JSON pointer round-trip conversion escapes ~ and / properly
ok 12 RFC 7396 JSON Merge Patch removes null fields and replaces primitives
ok 13 atomic-set updates document atomically and rejects deep paths
ok 14 untrusted keys with special characters are passed safely via argjson
ok 15 pick builds its result with setpath so missing array slots are padded with null
ok 16 negative array index assignment counts from the end and errors out of range
```

## Pitfalls

> [!warning] Variable Scope on Left-Hand Side
> Trigger: Writing an assignment filter where a variable prefix appears on the left-hand side, such as `$doc.user.name = "Alice"`.
> Symptom: The program compiles, but jq aborts at run time with `Invalid path expression near attempt to access element "user" of {...}` (measured with jq 1.8.2), because a variable reference is not a path from `.` and cannot serve as a mutable root target for path expressions.
> Fix: Pipe the variable into the path expression so that the target path anchors to the current input context: `$doc | .user.name = "Alice"`.

> [!warning] Context Binding Inversion (`=` vs `|=`)
> Trigger: Using `.metadata = .spec.metadata` under the mistaken assumption that it executes an in-place update like `.metadata |= .spec.metadata`.
> Symptom: In `.a = .b`, the right-hand side evaluates against the root document, whereas in `.a |= .b`, the right-hand side evaluates against `.a`, causing `.a` to become `null` if `.a` does not contain a field named `b`.
> Fix: Use `=` when copying values across disparate branches of the root document; use `|=` when transforming an existing leaf node relative to its current value.

> [!warning] Multi-Value Output Multiplication
> Trigger: Writing `(.itemA, .itemB) = ("val1", "val2")` expecting paired parallel assignment.
> Symptom: jq emits two complete output documents instead of one, one per right-hand side output, each setting both fields to the same value: `{"itemA":"val1","itemB":"val1"}` then `{"itemA":"val2","itemB":"val2"}` (measured with jq 1.8.2); it never pairs paths with values.
> Fix: Use update-assignment `|=` if only single values are desired, or construct a consolidated array or object payload and unpack it via explicit destructuring.

> [!warning] Silent Truncation of RHS Generators in Update-Assignment
> Trigger: Passing a multi-value generating filter on the right-hand side of `|=`, such as `.numbers[] |= (., . * 10)`.
> Symptom: jq silently evaluates only the first produced value and drops all subsequent values without warning due to the `(., break $out)` optimization in `src/builtin.jq`.
> Fix: Explicitly construct an array on the right-hand side and flatten it, or map values across arrays using `map(...)` instead of update-assignment.

> [!warning] Heap Exhaustion via Sparse Array Allocation
> Trigger: Updating an array index far outside its current length, such as `.[100000000] = "probe"` (100 million 16-byte slots, about 1.6 GB).
> Symptom: Memory consumption spikes rapidly, and the process stalls or terminates via the OS Out-Of-Memory (OOM) killer.
> Fix: In `src/jv.c:jvp_array_write()`, jq fills every intermediate unallocated element between the existing length and the target index with `null`.
> Never assign to arbitrary non-contiguous indices; use array concatenation `. + ["probe"]` or validate array bounds before assignment.

> [!warning] Sequential Array Deletion Index Drift
> Trigger: Deleting multiple array elements by calling `del(.[$i])` sequentially in ascending index order in a custom loop.
> Symptom: The wrong array elements are removed because each successful deletion shifts all subsequent elements to the left by one position.
> Fix: Pass the complete list of target paths simultaneously to `delpaths/1`, which sorts the paths, groups them by prefix, and removes every marked index of each array in one pass against its original positions.

> [!warning] Stack Exhaustion via Unbounded Path Recursion (CVE-2026-33947)
> Trigger: Invoking `getpath`, `setpath`, or `delpaths` on an untrusted path array of about 65,000 components (about 200 KB of JSON, per NVD) in jq versions <= 1.8.1.
> Symptom: The unbounded recursion exhausts the C call stack, crashing the process immediately with a segmentation fault (`SIGSEGV`) (NVD CVE-2026-33947).
> Fix: Upgrade to jq 1.8.2 (released 2026-06-20) or later where `MAX_PATH_DEPTH` (10,000) is enforced, or validate incoming path arrays in shell wrappers before invoking jq.

> [!warning] Signed Integer Overflow in Array Resizing (CVE-2024-23337)
> Trigger: Assigning a value to array index 2,147,483,647 (`INT_MAX`) in jq versions <= 1.7.1.
> Symptom: A signed integer overflow in `jvp_array_write` (and `jvp_object_rehash`, per jq NEWS) causes a denial of service (NVD CVE-2024-23337).
> Fix: Upgrade to jq 1.8.0 or later, which caps array allocations at 536,870,912 (`2^29`) elements and returns `Array index too large` (`src/jv.c:1020`).

> [!warning] RFC 7396 Merge Patch Null Value Collision
> Trigger: Merging JSON configuration patches using jq's standard addition operator `target + patch`.
> Symptom: Setting `"field": null` in the patch document assigns a literal `null` to the target field instead of deleting the field as required by RFC 7396 Section 2.
> Fix: Implement a recursive merge function that explicitly calls `del(.[key])` when a patch field value is `null`.

> [!warning] Pipe Context Clobbering in Multi-Argument Function Calls
> Trigger: Calling a function where arguments are evaluated after a pipe, such as `.[0] | func(.[1])`.
> Symptom: The argument expression `.[1]` is evaluated with `.` bound to `.[0]`, failing with `Cannot index object with number (1)` if `.[0]` is an object (measured with jq 1.8.2).
> Fix: Bind operands to shell or jq variables before piping: `.[0] as $doc | .[1] as $patch | $doc | func($patch)`.

## Security and robustness

Manipulating structured JSON paths in shell automation introduces several critical security boundaries:

### 1. Command Injection Prevention via Parameter Binding

Shell authors frequently attempt to construct jq filters via string interpolation:

```sh
# INSECURE: Vulnerable to shell escaping bugs and filter syntax injection
jq ".user.profile.\"$FIELD\" = \"$VALUE\"" data.json
```

If `$FIELD` contains characters such as `" | .admin = true | .`, the filter string is rewritten dynamically, allowing attackers to escalate privileges or exfiltrate environment data.
Rule: Never interpolate variables into jq filter strings.
Always bind external variables using jq's built-in parameter passing mechanisms:
- Use `--arg key "value"` for raw string parameters, which jq automatically escapes and treats as literal scalar strings.
- Use `--argjson key "$json_blob"` for structured values, arrays, numbers, and pre-validated path arrays.

When referencing dynamic paths, construct the path array as JSON and pass it directly to `getpath` or `setpath`:

```sh
# SECURE: Complete separation of filter logic and untrusted inputs
PATH_JSON=$(jq -c -n --arg f "$FIELD" '["user", "profile", $f]')
jq --argjson p "$PATH_JSON" --arg val "$VALUE" 'setpath($p; $val)' data.json
```

### 2. Path Traversal and Overwrite Safeguards

When accepting RFC 6901 JSON pointers or path arrays from untrusted clients, an attacker may attempt path traversal (for example, supplying `["..", "system", "enabled"]` or modifying protected metadata).
Unlike filesystem paths, jq paths do not interpret `..` as a directory ascent operator within `setpath`; `..` is simply a string key.
However, attackers can overwrite critical authorization blocks (such as `["roles", 0]`) if path prefixes are not validated.
Production scripts must enforce an allowlist of permitted path prefixes:

```jq
# Validate that the requested path begins with an authorized root container
def assert_authorized_path($path):
  if ($path[0] == "config" or $path[0] == "metadata") then
    $path
  else
    error("Unauthorized path update: \($path)")
  end;
```

### 3. Atomic Replacement and Concurrent Write Protection

Non-atomic file updates in Unix pipelines risk corrupting configuration state.
Executing `jq '.foo = "bar"' manifest.json > manifest.json` truncates `manifest.json` to 0 bytes before `jq` reads it, completely wiping the file.
Executing updates via temporary files on different mount points can result in non-atomic copies if the filesystem fills up.
Rule: Always create a temporary file on the exact same filesystem using `mktemp` in the target directory, execute jq, and perform an atomic POSIX `rename` via `mv -f`:

```sh
tmp_file="$(mktemp "${target_file}.tmp.XXXXXX")"
if jq --argjson p "$path" --argjson v "$val" 'setpath($p; $v)' "$target_file" >"$tmp_file"; then
  mv -f "$tmp_file" "$target_file"
else
  rm -f "$tmp_file"
  exit 1
fi
```

Under POSIX semantics, `rename()` guarantees that a link named by the new path "shall remain visible to other threads throughout the renaming operation and refer either to the file referred to by new or old", so concurrent readers either see the intact original document or the complete updated document, never a partial or truncated payload ([rename](https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html)).

## The principal's view

At staff and distinguished engineering levels, jq path operations must be evaluated against long-term maintenance costs, runtime bounds, and operational observability.

jq excels at surgical, declarative configuration transformations within CI/CD pipelines, container entrypoint scripts, and Kubernetes manifest pre-processing.
In these operational niches, invoking an external Python or Node.js runtime imposes container image bloat, interpreter startup latency, and complex dependency management.
A single 50-line shell script wrapping jq provides zero-dependency, millisecond-level execution across standard Alpine and Debian base images.

However, principal engineers draw a firm architectural boundary:
jq is a structured query tool, not a general-purpose programming language.
When a pipeline exhibits any of the following symptoms, it must be migrated to a compiled or strongly typed language:
1. Deep Business Logic: When a jq filter exceeds 30 lines, requires custom recursive helper functions, or relies on multi-pass accumulator reductions, the lack of compile-time type checking and unit test ergonomics turns the script into technical debt.
2. High-Throughput Stream Processing: Because standard jq parses the entire JSON input into an in-memory boxed `jv` tree, processing multi-hundred-megabyte payloads leads to high memory amplification (measured with jq 1.8.2 on macOS, peak resident set size for `length`: a 41 MB array of 400,000 small objects used 892 MB, about 22x; a 15 MB array of 2,000,000 integers used 312 MB, about 21x; a 26 MB array of 400,000 63-byte strings used 75 MB, about 3x, so the factor depends on how many small values the file holds) and heavy reference-count and allocator churn (jq has no garbage collector; `jv` values are reference counted).
3. Strict Schema Enforcement: jq performs dynamic, untyped manipulations; if a schema regression occurs, jq auto-vivifies nulls or drops fields silently rather than failing at build time.

When selecting tooling:
- Use jq when: Performing in-place manifest updates in shell scripts, extracting targeted metrics, or executing RFC 6901/7396 operations under 50 MB.
- Use `gojq` when: Embedding jq functionality inside Go binaries without CGO dependencies or requiring arbitrary-precision arithmetic.
- Use `jaq` when: Building high-performance CLI transformations where its published benchmarks beat jq for your workload (jaq README, as of 2026-11); it documents no resource-exhaustion limits, so it is not a guard against hostile deep paths or huge inputs.
- Migrate to Python, Go, or DuckDB when: Merging multiple large datasets, requiring relational aggregations, or integrating with enterprise schema registries.

## Interview questions

> [!question] L5: What is the fundamental operational difference between `.a = .b` and `.a |= .b` in jq?
>
> > [!success]- Answer
> > In plain assignment `.a = .b`, the right-hand side expression `.b` is evaluated in the context of the root input document, setting `.a` to the value of the root's `b` field.
> > In update-assignment `.a |= .b`, the right-hand side expression is evaluated in the local context of the subtree located at path `.a`, setting `.a` to the value of its own child `.a.b`.
> > Furthermore, plain assignment evaluates all values emitted by the right-hand side, emitting multiple document outputs if the right-hand side is a generator.
> > Update-assignment consumes only the first output generated by the right-hand side expression and discards subsequent backtrack results.
> >
> > Follow-up: What happens if the right-hand side of an update-assignment `.a |= empty` produces no values?

> [!question] L5: How does jq represent a path internally, and what built-in filter converts a path into concrete leaf components?
>
> > [!success]- Answer
> > A jq path is represented as a standard JSON array containing string keys for object fields, integer numbers for array indices, and objects for slice ranges.
> > The `path(EXP)` built-in compiles the target expression to bytecode, tracking traversed keys and indices in a dynamic array.
> > To extract all terminal leaf paths in a document, the `paths(scalars)` filter recursively traverses the tree and emits only paths pointing to scalar values.
> > The legacy `leaf_paths` filter was deprecated in jq 1.6 and completely removed in jq 1.7 (jq NEWS, #2666).
> >
> > Follow-up: Why does `path(.a.b)` succeed on `null` input while `path(.a[].b)` fails with an error?

> [!question] L6: Predict the output: What does the following jq program print, and why?
> `{"items": [10, 20, 30]} | (.items[] | select(. > 15)) |= empty`
>
> > [!success]- Answer
> > In jq 1.7 and later the program prints `{"items": [10]}` (measured with jq 1.8.2 as `{"items":[10]}`); jq 1.6 deleted one path at a time and could remove the wrong elements, which jq 1.7 fixed (#2133).
> > The left-hand side expression resolves the paths to the array elements that satisfy the predicate `select(. > 15)`, which are indices 1 and 2.
> > The update-assignment operator evaluates the right-hand side filter `empty` for each resolved path.
> > In jq's `_modify` implementation, when an update filter yields no outputs, the path is appended to an internal deletion list.
> > At the end of the update reduction, `delpaths` sorts the marked paths and rebuilds the array in one pass that skips the marked original indices, removing elements 20 and 30 without index shifting corruption.
> >
> > Follow-up: How would the output change if the filter were written as `del(.items[] | select(. > 15))`?

> [!question] L6: Debug this script: Identify the bug that causes this shell script to corrupt an array when removing multiple elements.
>
> ```sh
> #!/bin/sh
> # Script intended to remove indices 1 and 3 from an array
> JSON='["a", "b", "c", "d", "e"]'
> for idx in 1 3; do
>   JSON=$(printf '%s' "$JSON" | jq --argjson i "$idx" 'del(.[$i])')
> done
> printf '%s\n' "$JSON"
> ```
>
> > [!success]- Answer
> > The loop executes sequential deletions in ascending index order, causing index invalidation on subsequent iterations.
> > When index 1 (`"b"`) is deleted on the first iteration, the remaining array becomes `["a", "c", "d", "e"]`.
> > On the second iteration, deleting index 3 removes `"e"` instead of the original index 3 (`"d"`), leaving `["a", "c", "d"]`.
> > To fix this bug, both indices must be passed simultaneously to `delpaths/1` using `jq 'delpaths([[1], [3]])'` (lab test 6 proves the one-pass result), or deleted in strictly descending index order.
> >
> > Follow-up: Why does `delpaths` sort paths internally before performing deletions?

> [!question] L6: How does `setpath` handle sparse array assignments, and what failure mode does this introduce in production?
>
> > [!success]- Answer
> > When `setpath` or array index assignment encounters an index greater than the array's current length, it calls `jvp_array_write` in `src/jv.c`.
> > The engine reallocates the array element buffer and initializes all intermediate unassigned slots to `null`.
> > If an untrusted or erroneous input supplies a large index such as `10000000`, jq attempts to allocate a ten-million-element array of 16-byte `JV_NULL` values (about 160 MB).
> > This leads to severe memory amplification, CPU exhaustion during memory zeroing, and process termination by the operating system OOM killer.
> >
> > Follow-up: What hard limit was introduced in jq 1.8 to mitigate integer overflow during high index allocations (CVE-2024-23337)?

> [!question] L7: Explain the root cause of CVE-2026-33947 in jq and how the maintainers patched it in `src/jv_aux.c`.
>
> > [!success]- Answer
> > In jq versions up to 1.8.1, runtime path functions `jv_setpath`, `jv_getpath`, and `delpaths_sorted` used unbounded C recursion whose depth matched the length of the path array.
> > Although jq had a `MAX_PARSING_DEPTH` (10,000) limit protecting JSON text parsing, programmatically constructed path arrays could bypass parser limits (NVD CVE-2026-33947).
> > An attacker supplying a flat array of about 65,000 integers (about 200 KB) to a trusted filter using `setpath`, `getpath`, or `delpaths` exhausted the C call stack, causing a denial-of-service segmentation fault.
> > The maintainers patched the vulnerability in jq 1.8.2 (commit `fb59f1491058d58bdc3e8dd28f1773d1ac690a1f`) by defining `MAX_PATH_DEPTH (10000)` in `src/jv_aux.c`.
> > `jv_getpath`, `jv_setpath`, and `jv_delpaths` now explicitly check `jv_array_length(path) > MAX_PATH_DEPTH` and immediately return the error `Path too deep` before stack exhaustion can occur (lab test 9).
> >
> > Follow-up: Why does `jv_setpath` temporarily set child slots to `null` before recursing into sub-objects?

> [!question] L7: How does jq's internal memory management (`jv` reference counting) achieve copy-on-write semantics during path updates without $O(N^2)$ buffer copying?
>
> > [!success]- Answer
> > Every `jv` structure contains a reference count pointer tracked via `jvp_refcnt_unshared`.
> > When a node has a reference count of 1, jq is permitted to mutate its internal element table or hash bucket array directly in place.
> > During recursive descent in `jv_setpath`, passing a sub-object down the call stack would normally increment its reference count because the parent still points to it.
> > To avoid forcing a deep copy, `jv_setpath` executes `root = jv_set(root, jv_copy(pathcurr), jv_null())` before descending into the child (`src/jv_aux.c`, commented "To avoid the extra copy we drop the reference from `root` by setting that to null first").
> > This unlinks the child from the parent, dropping the child's reference count to 1 and allowing recursive updates to occur in place without allocating new node buffers.
> >
> > Follow-up: Under what conditions does this optimization fail, forcing jq into $O(N)$ node copying?

> [!question] L7: Design an atomic RFC 7396 JSON Merge Patch engine in pure jq, explaining how it differs from standard object addition (`+`).
>
> > [!success]- Answer
> > Standard object addition in jq (`target + patch`) performs shallow or deep merging, but overwrites keys with `null` if the patch contains explicit `null` values.
> > RFC 7396 stipulates that providing `"key": null` in a patch document must remove that key from the target object entirely.
> > An RFC 7396 engine must inspect incoming patch types recursively: if the patch is a scalar or array, it replaces the target completely.
> > If the patch is an object, the engine reduces over the patch entries: if entry value is `null`, it calls `del(.[key])`; otherwise, it recurses via `.[key] |= json_merge_patch(value)`.
> >
> > Follow-up: How do you handle non-object targets when applying an object patch according to RFC 7396 Section 2?

## Related

Prerequisites: [[jq-Language]]

Next: [[jq-Streaming-Large-Inputs]]

See also: [[Structured-Data-Wrangling-Jq-Yq-and-Coreutils]]

API Engineering goes deeper in [[20-API-Engineering/README|API Engineering]]: [[20-API-Engineering/04-REST-and-Resource-Modeling/README|REST and Resource Modeling]]; start with [[Partial-Updates-JSON-Merge-Patch-RFC-7396-vs-JSON-Patch-RFC-6902]].

## Further reading

- [jqlang/jq GitHub Repository (`src/jv_aux.c`)](https://github.com/jqlang/jq/blob/master/src/jv_aux.c): Primary C source code implementing `jv_setpath`, `jv_getpath`, and `delpaths_sorted` with recursion depth bounds.
- [jqlang/jq Virtual Machine (`src/execute.c`)](https://github.com/jqlang/jq/blob/master/src/execute.c): Bytecode interpreter source code detailing `PATH_BEGIN`, `PATH_END`, and `path_intact` validation logic.
- [jqlang/jq Standard Library (`src/builtin.jq`)](https://github.com/jqlang/jq/blob/master/src/builtin.jq): Native jq definitions of `_modify`, `_assign`, `del`, and recursive `paths` generators.
- [RFC 6901: JavaScript Object Notation (JSON) Pointer](https://www.rfc-editor.org/rfc/rfc6901): The standard specification defining string pointer syntax, token escaping rules, and evaluation algorithms.
- [RFC 7396: JSON Merge Patch](https://www.rfc-editor.org/rfc/rfc7396): The standard specification defining partial update semantics, null-based deletion, and merge algorithms.
- [CVE-2026-33947 Vulnerability Advisory](https://nvd.nist.gov/vuln/detail/CVE-2026-33947): National Vulnerability Database analysis of stack recursion exhaustion in jq runtime path processing.
- [CVE-2024-23337 Vulnerability Advisory](https://nvd.nist.gov/vuln/detail/CVE-2024-23337): Details on signed integer overflow during array allocation and the 536M element cap patch.
- [jq NEWS](https://github.com/jqlang/jq/blob/master/NEWS.md): Release notes recording the `leaf_paths` removal (1.7), the `|= empty` fix (1.7), and the CVE fixes in 1.8.0 and 1.8.2.
- [POSIX.1-2024 Specification (XCU 2.9.2 Pipelines)](https://pubs.opengroup.org/onlinepubs/9799919799/): The Open Group base specifications governing shell pipeline execution and parameter passing.
