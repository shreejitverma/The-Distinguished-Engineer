---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://github.com/jqlang/jq"
  - "https://jqlang.org/manual/v1.8/"
  - "https://www.rfc-editor.org/rfc/rfc8259"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2015-8863"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-50246"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-32316"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-33947"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-40164"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-41257"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-43894"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-43896"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/NEWS.md"
  - "https://github.com/jqlang/jq/blob/jq-1.7.1/NEWS.md"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/jv.h"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/jv.c"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/execute.c"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/exec_stack.h"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/main.c"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/bytecode.h"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/opcode_list.h"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/jv_print.c"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/jv_parse.c"
  - "https://github.com/jqlang/jq/blob/jq-1.8.2/src/builtin.jq"
  - "https://github.com/jqlang/jq/wiki/jq-Language-Description"
  - "https://github.com/itchyny/gojq/blob/main/README.md"
  - "https://github.com/itchyny/gojq/blob/main/cli/cli.go"
  - "https://github.com/01mf02/jaq/blob/main/README.md"
  - "https://github.com/01mf02/jaq/blob/main/docs/cli.dj"
  - "https://github.com/01mf02/jaq/blob/main/docs/corelang.dj"
---

# The jq Language

> [!summary] Claim
> The jq language is a pure functional, backtracking stream-processing domain-specific language executed by a stack-based bytecode virtual machine over reference-counted JSON values.

Part of [Structured Data and HTTP](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: jq compiles a declarative expression into bytecode executed by a stack-based virtual machine (`jq_next` in `src/execute.c`), where every expression is a generator mapping an input stream to zero, one, or more output values.
- Rule: Always inject external shell values using `--arg` or `--argjson` rather than string interpolation, ensuring strict separation between untrusted input and executable filter code.
- Trap: Numerical literals exceeding IEEE 754 double precision (`2^53 - 1`, or 9,007,199,254,740,991) preserve their literal string on pass-through formatting and in comparisons between two parsed literals (jq 1.8.2 `jvp_number_cmp` uses `decNumberCompare`), but silently lose precision during any arithmetic.
- Portability fact: Standard C jq (jqlang) exits with code 3 on filter compilation syntax errors, code 2 on invalid options or system I/O failures, and code 5 on runtime errors or JSON syntax errors, whereas `--exit-status` (`-e`) returns 1 on false/null and 4 on an empty stream.
- When not to use it: Transition to a typed general-purpose language (Go, Python with `orjson`, or Rust with `serde_json`) when pipelines exceed 100 lines, require multi-document relational joins, perform high-throughput network aggregation, or demand strict schema validation.

## Mental model

```mermaid
flowchart TD
    subgraph Host["Shell Host Environment"]
        stdin["Standard Input Stream<br/>(File descriptor 0)"]
        cli["CLI Arguments<br/>(--arg, --argjson, flags)"]
    end

    subgraph Parser["Lexing and Parsing (src/jv_parse.c, src/parser.y)"]
        tokenizer["Streaming Tokenizer<br/>(jv_parser_next)"]
        ast["Abstract Syntax Tree<br/>(block compiler)"]
    end

    subgraph VM["Bytecode Engine (src/execute.c)"]
        bytecode["Bytecode Instruction Vector<br/>(FORK, DUP, CALL_BUILTIN, RET)"]
        stack["Unified Execution Stack<br/>(Data values, Frames, Forkpoints)"]
        engine["Backtracking Dispatch Loop<br/>(jq_next)"]
    end

    subgraph Memory["Value Representation (src/jv.c)"]
        jv_struct["jv tagged union<br/>(16 bytes, kind_flags, size, u.ptr or u.number)"]
        cow["Copy-on-Write Optimization<br/>(jvp_refcnt_unshared)"]
    end

    subgraph Output["Output Formatter (src/jv_print.c, src/main.c)"]
        stdout["Standard Output Stream<br/>(Formatted JSON, -c compact, -r raw)"]
        exit_code["Process Exit Status<br/>(0, 1, 2, 3, 4, 5)"]
    end

    stdin --> tokenizer
    tokenizer --> jv_struct
    cli --> ast
    ast --> bytecode
    bytecode --> engine
    engine <--> stack
    engine <--> memory_engine["Linear Ownership Memory Engine"]
    memory_engine <--> jv_struct
    jv_struct <--> cow
    engine --> stdout
    engine --> exit_code
```

The shell feeds raw byte streams into file descriptor 0, where jq processes input sequentially through an incremental streaming tokenizer (`jv_parser`, fed one buffer at a time through `jv_parser_set_buf` in `src/jv.h`) that constructs 16-byte `jv` handles passed by value, whose string, array, object, and literal-number payloads live in reference-counted heap blocks.
Concurrently, the filter expression supplied on the command line or via `-f` is parsed into an abstract syntax tree and compiled into bytecode instructions containing opcodes such as `LOADK`, `FORK`, `CALL_BUILTIN`, and `RET` (all listed in `src/opcode_list.h`).
The bytecode execution engine (`jq_next`) manages a single unified contiguous memory buffer that multiplexes operand data values, call frames, and backtracking choice points (`struct forkpoint`).
When an expression yields multiple values (such as the comma operator `,` or array iterator `.[]`), the engine records a forkpoint containing saved stack offsets and pushes intermediate results; upon downstream completion or explicit `empty` backtracking, the engine restores the previous stack frame and resumes evaluation along alternate branches.
All data mutations evaluate through copy-on-write reference counting (`jvp_refcnt_unshared`), modifying heap buffers in place when unshared and cloning when references exceed one.
Validated results stream to standard output formatted according to CLI switches (`-c`, `-r`, `-S`), terminating with specific POSIX process exit statuses depending on filter compilation, runtime execution, and boolean evaluation.

## How it works

### Core architecture: Pure functional generator streams

The central abstraction of jq is the filter.
Unlike imperative scripting languages where functions accept arguments and return a single value, every jq expression denotes a mathematical mapping from a single JSON input value to a lazy stream of zero, one, or more JSON output values:

```
Filter : JSON -> Stream<JSON>
```

In jq, literals are filters that discard their input and produce a single constant: `42` maps any input value to `42`.
The identity filter `.` outputs its exact input.
The array and object value generator `.[]` takes an array or object and produces every constituent element as an independent output stream item.
The comma operator `,` combines two filters by feeding the identical input value to both expressions and concatenating their resulting output streams: `(1, 2)` produces `1` followed by `2`.
The pipeline operator `|` composes filters sequentially: `A | B` passes each value emitted by filter `A` as the distinct input value to filter `B`.
If `A` produces M outputs and `B` produces N outputs for each input, `A | B` produces M x N outputs in depth-first order.

Backtracking enables stream pruning and conditional searching.
The built-in expression `empty` produces zero outputs: it immediately halts the current execution branch and forces the engine to backtrack to the most recent choice point.
The conditional construct `if C then T else E end` evaluates condition `C`: if `C` yields any truthy value, `T` runs against the original input; if `C` yields `false` or `null`, `E` runs.
Because `select(F)` is defined in `src/builtin.jq` (jq 1.8.2) as `def select(f): if f then . else empty end;`, filtering an array via `.[] | select(.active)` works by letting active items pass through unchanged while inactive items backtrack and vanish from the output stream.

### Memory layout and `jv`: The 16-byte reference-counted value

Every JSON entity in jq is encapsulated within the `jv` data structure declared in `src/jv.h`.
On 64-bit architectures, `sizeof(jv)` is exactly 16 bytes:

```c
typedef struct {
  unsigned char kind_flags;
  unsigned char pad_;
  unsigned short offset;  /* array offsets */
  int size;
  union {
    struct jv_refcnt* ptr;
    double number;
  } u;
} jv;
```

The lowest four bits of `kind_flags` (`KIND_MASK 0xF` in `src/jv.c`) encode the primitive kind (`JV_KIND_INVALID`, `JV_KIND_NULL`, `JV_KIND_FALSE`, `JV_KIND_TRUE`, `JV_KIND_NUMBER`, `JV_KIND_STRING`, `JV_KIND_ARRAY`, `JV_KIND_OBJECT`).
The upper bits encode the payload subtype and allocation metadata (`JVP_MAKE_PFLAGS`, `JVP_PAYLOAD_ALLOCATED = 0x80`).
For primitive types (`null`, booleans), no heap allocation occurs; the flag word completely specifies the state.
For computed numbers, the 64-bit union `u.number` directly stores an IEEE 754 double-precision floating-point value; a number parsed from a literal instead carries `JVP_FLAGS_NUMBER_LITERAL` and `u.ptr` points to a reference-counted `jvp_literal_number` holding the decNumber, a cached double, and the literal text.
For heap-allocated types (`string`, `array`, `object`), `u.ptr` points to an allocated memory block preceded by an internal reference count header:

```c
typedef struct jv_refcnt {
  int count;
} jv_refcnt;
```

Memory management follows a strict linear ownership discipline.
Every API function in `libjq` with signature `jv jv_verb(jv a, jv b)` consumes ownership of its input arguments, decrementing their reference counts, and returns a newly created, owned `jv` with an initial reference count of 1.
The sole exception is `jv_copy(jv x)`, which increments the reference count of heap-backed values (or copies immediate fields) and returns a new handle.
When `jvp_refcnt_dec` drives `count` to zero, `jv_free` releases the block through `jv_mem_free` (a `free(3)` wrapper) and pushes the children onto an explicit pending worklist instead of recursing, a change jq 1.8.2 made to avoid stack overflow when freeing deeply nested values (jq 1.8.2 `NEWS.md`).

This linear ownership model powers copy-on-write (CoW) mutation.
When modifying an array element (`jv_array_set`) or object key (`jv_object_set`), jq checks `jvp_refcnt_unshared(jv_refcnt* c)`.
If `count == 1`, the caller holds the exclusive reference to the structure; jq mutates the underlying heap buffer directly in place without allocating new memory.
If `count > 1`, jq allocates an unshared clone, decrements the shared reference count, and mutates the clone.

### The bytecode virtual machine: Execution engine and backtracking

The jq compiler (`src/compile.c`) translates high-level expressions into bytecode executed by `jq_next` in `src/execute.c`.
The bytecode VM uses a single dynamic memory stack (`jq->stk`), reallocated via `stack_reallocate` in `src/exec_stack.h`, which hosts three interleaved structural entities:
1. Data values (`jv` handles).
2. Call frames (`struct frame`), maintaining local variables (`frame_local_var`), closures, and return addresses.
3. Backtrack points (`struct forkpoint`), which record saved execution state.

A `struct forkpoint` captures the precise machine state required to rewind execution:

```c
struct forkpoint {
  stack_ptr saved_data_stack;
  stack_ptr saved_curr_frame;
  int path_len, subexp_nest;
  jv value_at_path;
  uint16_t* return_address;
};
```

When the VM encounters a choice point (compiled as the `FORK` opcode), it calls `stack_save(jq, pc - 1, stack_get_pos(jq))` and then `pc++` to skip the branch offset (`case FORK` in `jq_next`, jq 1.8.2).
The VM records the current data stack pointer, call frame, path length, and return address, then proceeds down the primary instruction branch.
When a branch completes or evaluates `empty`, the VM executes the `BACKTRACK` opcode and branches to `do_backtrack:`.
In `do_backtrack:`, the runtime invokes `stack_restore(jq)`.
`stack_restore` walks backward down the unified stack, popping and freeing intermediate data values with `jv_free(stack_pop(jq))` and popping abandoned call frames with `frame_pop(jq)` until it reaches the topmost `struct forkpoint`.
It restores the stack pointers and jumps to `return_address`.
At the forkpoint, the opcode is re-dispatched through the backtracking table:

```c
#define ON_BACKTRACK(op) ((op) + NUM_OPCODES)
```

For instance, `ON_BACKTRACK(FORK)` reads the 16-bit branch offset that the forward pass skipped, adds it to the program counter to reach the alternative branch, and resumes forward execution (if an error is being raised, it keeps unwinding with `goto do_backtrack` instead).
When all choice points on the stack are exhausted (`jq->fork_top == 0`), `stack_restore` returns `NULL` (`0`), and `jq_next` yields `jv_invalid()`, signaling end-of-stream to the host caller, or returns the pending error if one was raised.

### Function parameter evaluation: The generator closure trap

Function definition semantics in jq diverge fundamentally from traditional programming languages.
Consider a custom function declaration:

```jq
def emit_pair(x): x, x;
```

In jq, parameters are not evaluated eagerly to values before function entry.
Instead, function arguments are passed as unevaluated expression thunks (closures).
Every syntactic reference to parameter `x` within the function body executes the underlying filter thunk anew against the current context.
Consequently, evaluating `emit_pair(1, 2)` does not bind `x` to a single evaluated sequence; rather, the first reference to `x` executes generator `(1, 2)`, yielding `1` and `2`, and the second reference executes generator `(1, 2)` again, yielding `1` and `2`.
The total output sequence is `1`, `2`, `1`, `2`.

To bind an argument to a materialized value, jq provides lexical variable binding syntax using the dollar sign prefix in the parameter signature:

```jq
def emit_pair_val($x): $x, $x;
```

When defined with `$x`, jq evaluates the argument expression once upon entry, binds the materialized output value to local variable `$x`, and executes the function body.
If the argument filter produces multiple outputs, jq iterates the function body once for each bound element: evaluating `emit_pair_val(1, 2)` runs the body with `$x = 1` (yielding `1, 1`), then backtracks and runs the body with `$x = 2` (yielding `2, 2`).
The resulting output sequence is `1`, `1`, `2`, `2`.
Failing to recognize call-by-closure semantics causes quadratic and exponential re-computation when nested functions re-evaluate heavy generator expressions.

### Numeric precision and IEEE 754 boundaries

In strict compliance with RFC 8259 Section 6, JSON does not specify an implementation limit on numeric magnitude or precision.
However, standard C jq implements numbers internally using IEEE 754 double-precision floating-point representation (`double`).
An IEEE 754 binary64 float allocates 53 bits for the significand (including the implicit leading bit), 11 bits for the exponent, and 1 sign bit.
Consequently, the maximum exact integer representation boundary is:

MAX_SAFE_INTEGER = 2^53 - 1 = 9,007,199,254,740,991

When jq parses input JSON texts, the tokenizer in `src/jv_parse.c` invokes `jv_number_with_literal(const char*)` to store both the parsed `double` and the original ASCII string representation.
If a document contains a 64-bit integer (such as a Twitter snowflake ID or a database 64-bit primary key `9007199254740993`) and passes through unmodified (`jq '.'`), jq serializes the retained ASCII literal, preserving formatting; `{id: .id}`, `[.id]`, and `.id | tostring` also keep the literal (measured with jq 1.8.2).
However, the moment arithmetic touches the field (such as `.id + 0`), jq discards the literal string and computes on the underlying `double`.
Comparison is the exception: when both operands are parsed literals, `jvp_number_cmp` in `src/jv.c` compares their decNumbers with `decNumberCompare`, so `9007199254740993 == 9007199254740992` is `false` in jq 1.8.2 (measured), while a comparison against a computed value falls back to the doubles.
Because 9,007,199,254,740,993 requires 54 bits of precision, the least significant bit is rounded off to the nearest even representable float, silently yielding 9,007,199,254,740,992 (lab test 8).

### Process lifecycle and exit status mapping

When invoked from the shell, `src/main.c` configures standard I/O streams and initializes the jq runtime.
POSIX.1-2024 XCU 2.8.2 (Exit Status for Commands) defines how the shell reports a utility's exit status.
In jq, process exit codes are governed by the following internal enumeration (verbatim from `src/main.c`, jq 1.8.2):

```c
enum {
    JQ_OK              =  0,
    JQ_OK_NULL_KIND    = -1, /* exit 0 if --exit-status is not set*/
    JQ_ERROR_SYSTEM    =  2,
    JQ_ERROR_COMPILE   =  3,
    JQ_OK_NO_OUTPUT    = -4, /* exit 0 if --exit-status is not set*/
    JQ_ERROR_UNKNOWN   =  5,
};
```

By default, without the `-e` / `--exit-status` flag:
- If execution produces any output (even `null` or `false`), jq exits with `0`.
- If execution produces no output (`empty`), jq exits with `0`.
- If an invalid command-line flag is passed or an input file cannot be opened via `fopen(3)`, jq exits with `2` (measured with jq 1.8.2: `jq --bogus` and `jq . /nonexistent`).
- If the jq filter contains a syntax error or compilation failure, jq exits with `3` (lab test 5).
- If an unhandled runtime error occurs (via `error/1`) or the input document is malformed JSON, jq exits with `5` (lab test 5 for malformed input; measured for `error("x")`, with or without `-e`).

When `--exit-status` (`-e`) is enabled, jq alters its exit logic to evaluate the final emitted value:
- If the last output value is `false` or `null`, jq maps `abs(JQ_OK_NULL_KIND)` and exits with `1` (lab test 4; measured: `1, false` exits 1 while `false, 1` exits 0).
- If the filter produces zero outputs (`empty`), jq maps `abs(JQ_OK_NO_OUTPUT)` and exits with `4` (lab test 4).
- If at least one valid, non-null, non-false result was produced, jq exits with `0`.

## Numbers and limits

The following table documents verified architectural and operational limits for standard C jq 1.8.2 (as of 2026-11).

| Metric / Boundary | Value | Source / Determination | Impact on Pipeline Architecture |
| :--- | :--- | :--- | :--- |
| `sizeof(jv)` | 16 bytes | `src/jv.h` (verified on 64-bit systems) | Value struct fits into two 64-bit CPU registers, minimizing memory copying overhead. |
| Maximum safe integer | 2^53 - 1 (9,007,199,254,740,991) | IEEE 754 binary64 significand limit; RFC 8259 Section 6 | Integers exceeding 53 bits silently lose precision during arithmetic or mutation. |
| Numeric literal length cap | 999,999,999 digits (`DEC_MAX_DIGITS`) | `src/jv.c` (`jvp_literal_number_new`), jq 1.8.2 `NEWS.md`, CVE-2026-43894 (as of 2026-11) | Rejects oversized numeric literals; CVE-2026-43894 was a signed-int overflow in the decNumber `D2U()` macro on a 2,147,483,646-digit literal that bypassed a heap-allocation size check. |
| Maximum C built-in arguments | 4 (`MAX_CFUNCTION_ARGS`), counting the input | `src/bytecode.h` (jq 1.8.2; it was 10 in jq 1.7.1) | Native C functions bound via `CALL_BUILTIN` take the input plus at most 3 arguments (`fptr.a1` to `fptr.a4`). |
| Object hash table initial capacity | 8 buckets | `src/jv.c` (`jv_object` calls `jvp_object_new(8)`) | `jvp_object_rehash` doubles the table (`size * 2`) when no free slot remains; the hash seed is randomized per process since jq 1.8.2 (CVE-2026-40164). |
| Maximum print recursion depth | 10,000 (`MAX_PRINT_DEPTH`) | `src/jv_print.c` (increased from 256 in jq 1.8.2 per its `NEWS.md`) | Prevents deep JSON structures from blowing the C execution stack during serialization. |
| Exit code: Success | 0 | `src/main.c` (`JQ_OK`) | Standard POSIX zero exit indicating successful execution. |
| Exit code: False/Null with `-e` | 1 | `src/main.c` (`abs(JQ_OK_NULL_KIND)`) | Distinguishes truthy payload from `false` or `null` return values under `set -e`. |
| Exit code: System / CLI error | 2 | `src/main.c` (`JQ_ERROR_SYSTEM`) | Emitted when file path is invalid, permission denied, or CLI flag is unrecognized. |
| Exit code: Filter syntax error | 3 | `src/main.c` (`JQ_ERROR_COMPILE`) | Returned when the jq program fails lexical analysis or grammar compilation. |
| Exit code: Empty stream with `-e` | 4 | `src/main.c` (`abs(JQ_OK_NO_OUTPUT)`) | Emitted under `-e` when filter terminates with `empty` or generates 0 outputs. |
| Exit code: Runtime / Parse error | 5 | `src/main.c` (`JQ_ERROR_UNKNOWN`) | Emitted on malformed input JSON or unhandled `error("msg")` execution. |
| Slurp memory overhead ratio | ~1.4x to ~21x raw JSON size, depending on record shape | Measured with jq 1.8.2 on macOS arm64 via `/usr/bin/time -l` (as of 2026-11): 23.4 MB of small NDJSON records peaked at 483 MB RSS; 24.3 MB of records with 2 KB strings peaked at 35 MB | `jq -s` deserializes entire input into heap `jv` tree, exhausting RAM on multi-GB inputs; many small objects cost far more than a few large strings. |

## Portability

The table below contrasts how command shells and alternative JSON processors interact with jq invocation, argument escaping, and exit statuses.
The exit status is produced by jq itself, so every shell reports the same value: the `-e`, `if`, and `set -e` cells were measured with jq 1.8.2 under the macOS host shells (`/bin/sh`, `dash`, `bash` 3.2 and 5.x, `zsh`, `ksh93u+`), where `jq -e -n empty` returned 4, `if` took the `else` branch, and `set -e` aborted the shell with status 4; the `--arg` and 2^53 cells are lab tests 3 and 8; the dialect cells were measured in the shell matrix containers (Debian and Alpine) unless a source is named (as of 2026-11).

| Implementation / Shell | `-e` Exit 4 Handling | `--arg` Injection Safety | Arithmetic Past 2^53 - 1 | Exit Status Under `set -e` | Dialect Compatibility Notes |
| :--- | :--- | :--- | :--- | :--- | :--- |
| POSIX sh (`dash`, `posix`) | Returns 4; `if` takes `else` | Safe; passes via argv array | Rounds off to even float | Aborts shell unless guarded | Baseline; single-quote the program so `$` reaches jq unexpanded; `set -o pipefail` (new in POSIX.1-2024 XCU 2.9.2) is accepted by Debian `dash` 0.5.12-12 but rejected by Alpine `dash`. |
| macOS `bash` 3.2.57 | Returns 4; `if` takes `else` | Safe; passes via argv array | Rounds off to even float | Aborts shell unless guarded | `/bin/sh --version` reports bash 3.2.57 on macOS; `$'...'` still works as `/bin/sh` and under `bash --posix` (measured on the host). |
| Current GNU `bash` 5.2+ | Returns 4; `if` takes `else` | Safe; passes via argv array | Rounds off to even float | Aborts shell unless guarded | Supports `${PIPESTATUS[@]}` to capture upstream curl/jq exit codes. |
| `zsh` (native mode) | Returns 4; `if` takes `else` | Safe; passes via argv array | Rounds off to even float | Aborts shell unless guarded | Word splitting disabled by default; `x="a b"; set -- $x` yields 1 argument (measured on the host). |
| `zsh` (`--emulate sh`) | Returns 4; `if` takes `else` | Safe; passes via argv array | Rounds off to even float | Aborts shell unless guarded | Re-enables field splitting; the same `set -- $x` yields 2 arguments (measured on the host). |
| `ksh93` (`ksh93u+m`) | Returns 4; `if` takes `else` | Safe; passes via argv array | Rounds off to even float | Aborts shell unless guarded | `ksh93u+m` 1.0.10 connects a pipeline stage's stdout with a socket, not a pipe (`readlink /proc/self/fd/1 \| cat` prints `socket:[...]` on Debian); `set -o pipefail` accepted. |
| `mksh` (MirBSD ksh) | Returns 4; `if` takes `else` | Safe; passes via argv array | Rounds off to even float | Aborts shell unless guarded | Pipeline stages are real pipes and `set -o pipefail` is accepted on Debian and Alpine. |
| `yash` (POSIX mode) | Returns 4; `if` takes `else` | Safe; passes via argv array | Rounds off to even float | Aborts shell unless guarded | Present only in the Alpine image; real pipes; `set -o pipefail` accepted. |
| `BusyBox` `ash` | Returns 4; `if` takes `else` | Safe; passes via argv array | Rounds off to even float | Aborts shell unless guarded | Common in Alpine containers as `/bin/sh`; real pipes; `set -o pipefail` accepted. |
| `gojq` (Go port) | Exits 4 on empty with `-e` (`exitCodeNoValueErr` in `cli/cli.go`) | Safe; identical syntax | **Exact precision** (bigint) for `+`, `-`, `*`, `%`, and exact `/` | Aborts shell unless guarded | Implements arbitrary-precision integers, but `floor`, `round`, and other math functions convert to floats; parses YAML with `--yaml-input` (gojq README). |
| `jaq` (Rust port) | Exits 4 on empty with `-e` (jaq `docs/cli.dj`) | Safe; identical syntax | Exact: integer literals are stored losslessly at arbitrary size (jaq `docs/corelang.dj`, v3.2.0 as of 2026-11) | Aborts shell unless guarded | Rust clone with its own interpreter rather than a port of the jq VM; its README credits faster startup, noting jq 1.7 narrowed the gap. |

## Worked example

The worked example below demonstrates robust log processing using the lab script at [lab](../labs/09-jq-language/).
The script filters incoming event streams, enforces type conversion, substitutes default values for optional fields using `//`, prevents filter injection using `--arg`, and serializes structured records to clean Tab-Separated Values (TSV).

```sh
#!/bin/sh
# jq_filter.sh - filter and extract structured fields safely from JSON input
# Demonstrates generator streaming, variable binding, alternative operators,
# and safe parameter injection using jq.

set -eu

if [ "$#" -lt 2 ]; then
  printf 'Usage: %s <min_severity> <environment> [json_file]\n' "$0" >&2
  exit 2
fi

min_sev="$1"
target_env="$2"
input_file="${3:--}"

# Use --arg for safe lexical string binding without shell interpolation hazards.
# Filter unrolls items with .events[], guards against missing fields with //,
# and outputs TSV formatted records.
jq -r \
  --arg sev "$min_sev" \
  --arg env "$target_env" '
  .events[]
  | select(.env == $env and (.severity >= ($sev | tonumber)))
  | [
      .id,
      .env,
      (.service // "unknown"),
      .severity,
      ((.tags // []) | join(","))
    ]
  | @tsv
' "$input_file"
```

Given an input payload containing mixed event records:

```json
{
  "events": [
    {"id": "ev-101", "env": "prod", "service": "auth", "severity": 4, "tags": ["auth", "p0"]},
    {"id": "ev-102", "env": "staging", "service": "billing", "severity": 5, "tags": ["billing"]},
    {"id": "ev-103", "env": "prod", "severity": 2, "tags": ["cache"]},
    {"id": "ev-104", "env": "prod", "service": "api", "severity": 4}
  ]
}
```

Running the lab test suite via `bats labs/09-jq-language/test_jq_language.bats` executes the script and asserts the exact captured output:

```
1..8
ok 1 jq_filter requires minimum severity and environment arguments
ok 2 jq_filter extracts matching events in TSV format with defaults
ok 3 safe parameter binding via --arg prevents filter injection
ok 4 jq -e exit status distinguishes success, false/null, and empty streams
ok 5 jq compile and parse errors return distinct non-zero exit codes
ok 6 generator cartesian product evaluates across binary operators
ok 7 boolean coercion treats only false and null as falsy
ok 8 64-bit integer arithmetic loses precision past 2^53 - 1
```

Executing `jq_filter.sh 3 prod events.json` produces the following exact tab-delimited stream:

```
ev-101	prod	auth	4	auth,p0
ev-104	prod	api	4	
```

Notice that `ev-103` is filtered out because its severity (2) is below the threshold (3).
For `ev-104`, `.service` is present (`api`), while the missing `.tags` array defaults to `[]`, joining to an empty string in the final tab-separated column; the `"unknown"` default would only fire for `ev-103`, which lacks `.service` but is already filtered out by severity.

## Pitfalls

> [!warning] Silent 64-bit integer corruption on IDs and timestamps
> - Trigger: Performing math on numerical identifiers exceeding 2^53 - 1 (e.g., Snowflake IDs, Discord message IDs, 64-bit database primary keys, 64-bit nanosecond epoch timestamps), or comparing them against computed values; pass-through, object reconstruction, and literal-to-literal comparison keep the digits in jq 1.8.2 (measured).
> - Symptom: IDs change their final digits (e.g., `9007199254740993` transforms into `9007199254740992`), causing foreign key mismatches, cache misses, and silent database corruption.
> - Fix: Treat 64-bit identifiers as strings throughout upstream APIs; if parsing raw JSON numbers is unavoidable, use `gojq` (which implements arbitrary-precision integers) or `jaq` (which stores integer literals losslessly at arbitrary size), or rewrite the pipeline in a language with native 64-bit integer JSON deserialization (such as Go `json.Decoder.UseNumber()` or Rust `serde_json`).

> [!warning] Arbitrary filter injection via shell string interpolation
> - Trigger: Concatenating untrusted shell variables directly into the jq program argument: `jq ".users[] | select(.name == \"$USER_INPUT\")"`.
> - Symptom: An attacker supplying `test" or true or .name == "` bypasses authorization checks; inputs with syntax errors crash the pipeline with compile error exit code 3.
> - Fix: Never interpolate shell variables into filter strings; always bind external parameters via `--arg name "$var"` or `--argjson data "$json"` and reference the bound lexical variable as `$name`.

> [!warning] Boolean coercion trap on empty containers and zero
> - Trigger: Using `if .field then ...` expecting JavaScript or Python truthiness rules where `0`, `""`, `[]`, and `{}` are falsy.
> - Symptom: In jq, only `false` and `null` are falsy; the integer `0`, empty string `""`, empty array `[]`, and empty object `{}` all evaluate to truthy.
> - Fix: Write explicit guards: `if (.count != 0 and .count != null) then ...` or `if (.items | length > 0) then ...`.

> [!warning] Combinatorial explosion from unparenthesized generator expressions
> - Trigger: Applying binary operators across expressions that yield multiple generator outputs: `(.[].a) * (.[].b)`.
> - Symptom: The virtual machine computes the full Cartesian product across both streams; an array with 10,000 items triggers 10,000 x 10,000 = 100,000,000 operations, consuming 100% CPU and stalling the pipeline.
> - Fix: Bind stream items to intermediate variables using `as $var | ...` or collect streams into arrays `[...]` before applying binary aggregations.

> [!warning] Generator re-evaluation in custom function definitions
> - Trigger: Defining helper functions with bare argument identifiers: `def f(x): x + x;` and calling `f(.items[])`.
> - Symptom: Because bare function arguments in jq are call-by-closure thunks, `x` is evaluated twice from scratch; if `x` is a complex filter or network stream, execution time doubles or multiplies exponentially with each syntactic invocation.
> - Fix: Define function arguments with a leading dollar sign: `def f($x): $x + $x;` to force eager value evaluation upon function entry.

> [!warning] Out-of-memory crash via indiscriminate `--slurp`
> - Trigger: Invoking `jq -s .` on multi-gigabyte log streams or continuous event feeds.
> - Symptom: jq deserializes the entire stream into an in-memory array of `jv` nodes, consuming roughly 1.4x to 21x the raw file size in resident memory (measured with jq 1.8.2; small records cost the most) until the kernel OOM killer terminates the process via `SIGKILL`.
> - Fix: Process stream items sequentially using standard pipeline filters without `-s`, or use `jq --stream` for incremental low-memory parsing as documented in [[jq-Streaming-Large-Inputs]].

> [!warning] Pipeline failure under `set -e` due to `-e` exit status misinterpretation
> - Trigger: Running `jq -e '.active' config.json` in a script operating under `set -e`.
> - Symptom: When `.active` evaluates to `false` or `null`, jq terminates with exit status 1, causing the shell script to abort immediately despite the JSON query completing successfully.
> - Fix: Differentiate query errors from falsy outputs by capturing the exit status explicitly: `status=0; res=$(jq -e '.' file) || status=$?; if [ "$status" -eq 1 ]; then ...`.

> [!warning] Heap buffer overflows and memory corruption on untrusted input
> - Trigger: Processing adversarially crafted payloads on unpatched jq binaries vulnerable to CVE-2015-8863 (off-by-one heap overflow in `tokenadd` on a long number), CVE-2023-50246 (heap overflow in `jvp_literal_number_literal`, jq 1.7, fixed in 1.7.1), CVE-2026-32316 (integer overflow in `jvp_string_append` past 2^31 bytes), or CVE-2026-41257 (signed-int overflow in `stack_reallocate` once the VM stack passes about 1 GiB), per their NVD records.
> - Symptom: Process segmentation fault, heap corruption, or potential remote code execution in automated data pipelines.
> - Fix: Upgrade jq to version 1.8.2 or later (as of 2026-11; NVD lists the 2026 CVEs as affecting 1.8.1 and earlier), run data parsers in unprivileged sandboxes with memory limits (`ulimit -v`), and validate payload structure before ingestion.

## Security and robustness

From a security perspective, jq is a Turing-complete domain-specific language that must be defended against untrusted input, resource exhaustion, and code injection.

### Defense against injection attacks

The most prevalent vulnerability in shell-based JSON processing is injection.
When shell scripts construct jq filters via string interpolation:

```sh
# VULNERABLE: Direct parameter interpolation
jq ".records[] | select(.tenant == \"$TENANT_ID\")"
```

If `TENANT_ID` originates from an HTTP request header or query parameter, an attacker can supply malicious payloads such as `x") | del(.secrets) | select(."` to alter filter logic or dump restricted fields.
The only secure pattern is explicit parameter binding:

```sh
# SECURE: Typed argument binding
jq --arg tenant "$TENANT_ID" '.records[] | select(.tenant == $tenant)'
```

Parameters passed via `--arg` are ingested through `argv` arrays and bound as constant string `jv` records.
Parameters passed via `--argjson` are parsed through `jv_parse` and bound as structured JSON values.
Both options ensure that untrusted data is completely separated from the bytecode instruction stream.

### Algorithmic complexity and denial of service

1. Regular expression backtracking: The built-in `test/1` and `match/1` filters rely on the Oniguruma regular expression engine.
Adversarial regular expressions or payloads can trigger catastrophic polynomial or exponential backtracking, freezing the jq process.
Always enforce bounded pattern matching or validate regexes before evaluation.

2. Hash collision denial of service: Through jq 1.8.1, jq hashed object keys with MurmurHash3 under a hardcoded, public seed (`0x432A9843`, per NVD CVE-2026-40164).
An attacker submitting JSON objects with thousands of colliding keys could degrade each key lookup from O(1) to O(N), and building such an object to O(N^2).
CVE-2026-40164 was mitigated in jq 1.8.2 by randomizing the hash seed once per process (`jvp_hash_seed_init` in `src/jv.c` reads `arc4random`, `getentropy`, or `/dev/urandom`).

3. Stack exhaustion via recursive nesting: Deeply nested JSON structures or unbounded recursive function calls (`def walk: .[] | walk;`) can exhaust the C execution stack.
The fixes for CVE-2026-33947 (`jv_setpath`, `jv_getpath`, `jv_delpaths`) and CVE-2026-43896 (`jv_object_merge_recursive`, reached through `*` on two objects) introduced hard recursion depth limits across path lookups and object mergers in jq 1.8.2 (jq 1.8.2 `NEWS.md`).
In production pipelines, wrap jq executions with memory limits (`ulimit -v 524288`) and execution timeouts (`timeout 10s jq ...`).

## The principal's view

At staff and principal engineering levels, jq occupies a distinct niche in the enterprise computing landscape.
It is the universal standard for command-line JSON inspection, ad hoc querying, configuration templating, and lightweight CI/CD glue code.
Its streaming filter model and native JSON integration eliminate thousands of lines of fragile `awk`, `sed`, and `cut` scripts.

However, a principal engineer must recognize the exact operational boundary where jq transitions from a high-leverage tool to technical debt:

```
[Ad Hoc / Shell Glue]  ------------------->  [Production Microservice / ETL]
Tool: jq                                      Tool: Go / Rust / Python (orjson)
- Single-pass filtering                       - Multi-step relational joins
- Configuration extraction                    - Strict schema validation
- Shell pipeline integration                  - Concurrency and pooling
- Programs < 100 lines                        - Rich error reporting & telemetry
- Ephemeral executions                        - Persistent high-throughput services
```

The trade-offs govern this boundary:

1. Process spawning overhead: Every jq invocation incurs `fork(2)` and `execve(2)` system calls, dynamic library linking, memory allocation, and JSON text re-parsing.
A shell loop invoking `jq` 100,000 times inside a `while read` loop takes minutes (measured at about 4.6 ms per `jq -n 1` on an Apple Silicon Mac with jq 1.8.2, so about 7.5 minutes for 100,000 calls); a single process handling the same stream takes under a second (measured: one `jq -c` process over `seq 100000` took 0.11 s, and a single Go or Python binary avoids the per-record spawn the same way).

2. Lack of type safety and static analysis: jq programs lack static type checking.
Typing errors, misspelled field names, and missing keys fail silently by evaluating to `null` rather than raising compile-time errors.
In financial transactions, access control checks, or health data processing, silent null propagation introduces unacceptable risks.

3. Serialization overhead: Chaining multiple jq processes via Unix pipes (`jq '...' | jq '...'`) serializes data to ASCII JSON text only to immediately re-parse it in the next stage.
When throughput demands exceed 100 MB/s, multi-stage pipelines should be consolidated into a single jq filter or migrated to streaming binary parsers.

Rule of thumb: If a jq filter exceeds 100 lines, requires external module imports, or implements stateful multi-entity joins, freeze development and implement the requirement in a compiled, strongly typed language.

## Interview questions

> [!question] L5: How does jq differentiate between a missing field and a field explicitly set to null, and how should a pipeline safely handle defaults?
>
> > [!success]- Answer
> > In jq, indexing a missing object key yields `null`, making it indistinguishable from an existing key whose value is explicitly `null` when using simple dot navigation.
> > To verify key existence independently of value, use the built-in `has("key")` function, which inspects the object hash table and returns a boolean.
> > For default value substitution, the alternative operator `//` returns the left operand unless it evaluates to `false` or `null`, in which case it evaluates and returns the right operand.
> > Caution is required because `//` treats `false` as a trigger for substitution; if `false` is a legitimate value, use `if has("key") then .key else "default" end`.
> >
> > Follow-up: What does `{"a": false} | .a // true` evaluate to, and why?

> [!question] L5: Explain the security difference between passing parameters to jq using shell variable interpolation versus using `--arg` and `--argjson`.
>
> > [!success]- Answer
> > Interpolating shell variables directly into the jq program string allows arbitrary filter injection if the variable contains unescaped quotes or jq operators.
> > Attackers can manipulate query logic, bypass access controls, or trigger compilation failures by injecting syntax characters.
> > The `--arg` and `--argjson` switches pass values out-of-band through the `argv` array directly into the jq runtime environment.
> > The runtime binds these values as immutable typed variables in the filter scope, completely preventing code injection regardless of variable contents.
> >
> > Follow-up: How do `--rawfile` and `--slurpfile` differ from `--arg` and `--argjson`?

> [!question] L6: Predict the output: Given the command `jq -c -n '[ (1, 2) * (10, 20) ]'`, what is printed, and what internal VM mechanism produces that output?
>
> > [!success]- Answer
> > The command outputs `[10,20,20,40]`.
> > In jq, binary operators evaluate across the Cartesian product of generator expressions.
> > The left expression `(1, 2)` produces a stream of two outputs, and the right expression `(10, 20)` produces a stream of two outputs.
> > The bytecode engine executes the multiplication by backtracking across both generator streams, evaluating 1 x 10, 1 x 20, 2 x 10, and 2 x 20 in depth-first order.
> > The outer square brackets `[...]` collect all yielded outputs into a single array.
> >
> > Follow-up: What does `[(1, empty) * (10, 20)]` output, and why?

> [!question] L6: Debug this script: The following script exits unexpectedly with status 1 on valid configurations. Why does this occur, and how do you fix it?
> ```sh
> #!/bin/sh
> set -e
> is_maintenance=$(jq -e '.maintenance_mode' config.json)
> echo "Maintenance mode setting: $is_maintenance"
> ```
>
> > [!success]- Answer
> > The `-e` / `--exit-status` flag instructs jq to exit with status 1 whenever the last emitted value is `false` or `null`.
> > When `maintenance_mode` is legitimately set to `false`, jq writes `false` to stdout but exits with status code 1.
> > Because the shell script runs under `set -e`, the non-zero exit code causes the shell to abort immediately before printing the echo message.
> > To fix this, remove the `-e` flag from jq if boolean values are expected output, or guard the command substitution and inspect `$?` explicitly.
> >
> > Follow-up: What exit code does jq return when `-e` is active and the filter produces `empty`?

> [!question] L6: Describe how the jq memory allocator (`src/jv.c`) implements copy-on-write mutation, and explain the role of reference count inspection.
>
> > [!success]- Answer
> > All complex heap-allocated JSON values in jq (`string`, `array`, `object`) are preceded by an internal `jv_refcnt` header tracking active references.
> > When a mutation function such as `jv_array_set` or `jv_object_set` is called, it inspects `jvp_refcnt_unshared(c)`, which checks if `count == 1`.
> > If the reference count is 1, the current context owns the exclusive reference, allowing jq to mutate the existing heap buffer in place without memory allocation.
> > If the reference count exceeds 1, other expressions share the value; jq allocates an unshared clone, decrements the original reference count, and applies mutations to the new copy.
> > This ensures purely functional immutability semantics while achieving imperative performance and cache locality.
> >
> > Follow-up: Why must `jv` functions strictly consume their arguments rather than borrowing them?

> [!question] L7: Explain how jq executes backtracking internally within `src/execute.c`, focusing on the unified execution stack and `struct forkpoint`.
>
> > [!success]- Answer
> > The jq virtual machine maintains a single dynamic stack buffer that multiplexes data values, function call frames, and backtracking forkpoints.
> > When branching instructions like `FORK` execute, `stack_save` pushes a `struct forkpoint` recording data stack offsets, frame pointers, and return addresses.
> > When an expression terminates or yields `empty`, the engine branches to `do_backtrack:` and calls `stack_restore`.
> > `stack_restore` walks down the stack, freeing intermediate `jv` data values and popping abandoned call frames until it encounters the topmost `struct forkpoint`.
> > It restores machine registers to the forkpoint snapshot and dispatches the instruction via the `ON_BACKTRACK` opcode mapping to execute alternate branches.
> >
> > Follow-up: How does jq implement `try EXP catch HANDLER` on top of this backtracking infrastructure?

> [!question] L7: Why does jq silently corrupt 64-bit integer IDs past 2^53 - 1, why does `jq '.'` appear to work while `jq '.id + 0'` fails, and how must distributed systems architect around this?
>
> > [!success]- Answer
> > JSON specifications (RFC 8259) allow arbitrary-precision numbers, but C jq internally stores numbers using IEEE 754 double-precision floats (`double`).
> > IEEE 754 floats allocate 53 bits for the significand, capping exact consecutive integer representation at 2^53 - 1 (9,007,199,254,740,991).
> > During initial parsing, jq retains the original string representation alongside the float in `jv_number_with_literal`, allowing unmodified pass-through formatting (`jq '.'`) to output the original digits.
> > However, any arithmetic discards the cached string literal and performs floating-point math, rounding the least significant bits; comparisons between two parsed literals are exact in jq 1.8.2 because `jvp_number_cmp` uses `decNumberCompare`, but a comparison against a computed value uses the doubles.
> > Distributed systems must serialize all 64-bit identifiers (Snowflake IDs, database primary keys) as JSON strings at API boundaries to prevent client-side floating-point truncation.
> >
> > Follow-up: How does the Go port `gojq` handle this problem differently from C jq?

> [!question] L7: Analyze the architectural trade-offs between processing multi-gigabyte JSON feeds using `jq` vs `jq --stream` vs piping into a Go or Rust worker.
>
> > [!success]- Answer
> > Standard `jq` without streaming buffers entire documents into memory trees, consuming about 1.4x to 21x the raw file size depending on record shape (measured with `jq -s` on jq 1.8.2) and causing OOM crashes on multi-GB files.
> > `jq --stream` converts the parser into an incremental tokenizer emitting path-value pairs `[path, value]`, keeping memory footprint constant (O(depth)) at the cost of significantly more verbose filters and higher CPU consumption.
> > Both jq modes suffer from single-threaded CPU execution and process boundary serialization bottlenecks.
> > A compiled Go or Rust worker utilizing streaming parsers (`simd-json`, `serde_json`) processes records concurrently with zero-copy deserialization and strict compile-time schema validation, and is typically much faster per core, but the gain depends on record shape and must be measured on the actual feed.
> >
> > Follow-up: When is `jq --stream` preferable to rewriting the pipeline in Go?

## Related

Prerequisites: [[Structured-Data-Wrangling-Jq-Yq-and-Coreutils]]

Next: [[jq-Paths-and-Updates]]

See also: [[Structured-Data-Wrangling-Jq-Yq-and-Coreutils]], [[jq-Streaming-Large-Inputs]], [[yq-Variants-and-YAML-Hazards]], [[When-to-Stop-Using-Text-Tools]]

API Engineering goes deeper in [[20-API-Engineering/README|API Engineering]]: [[20-API-Engineering/04-REST-and-Resource-Modeling/README|REST and Resource Modeling]], [[20-API-Engineering/23-History-and-Primary-Sources/README|History and Primary Sources]]; start with [[Partial-Updates-JSON-Merge-Patch-RFC-7396-vs-JSON-Patch-RFC-6902]].

## Further reading

- [jqlang/jq GitHub Repository](https://github.com/jqlang/jq) - Official primary source code containing virtual machine implementation (`src/execute.c`), memory allocator (`src/jv.c`), and standard library definitions (`src/builtin.jq`).
- [jq 1.8 Manual](https://jqlang.org/manual/v1.8/) - Complete official language reference covering built-in filters, generator operators, and command-line invocation syntax.
- [RFC 8259: The JavaScript Object Notation (JSON) Data Interchange Format](https://www.rfc-editor.org/rfc/rfc8259) - Official IETF specification detailing grammar, UTF-8 requirements, and numerical interoperability limits.
- [POSIX.1-2024 Base Definitions Chapter 12: Utility Conventions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html) - Defines standard command-line argument syntax, option parsing, and utility behavior.
- [POSIX.1-2024 Shell & Utilities Chapter 2: Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html) - Specifies pipeline execution, command substitution, and process exit status propagation.
- [jq wiki: jq Language Description](https://github.com/jqlang/jq/wiki/jq-Language-Description) - Community wiki description of stream generators, backtracking execution, and functional semantics (the original link pointed at the wiki root; authorship of individual pages is not attributed here).
