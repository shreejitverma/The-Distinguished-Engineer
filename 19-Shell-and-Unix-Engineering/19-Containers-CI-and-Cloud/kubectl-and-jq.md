---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://raw.githubusercontent.com/jqlang/jq/master/src/main.c"
  - "https://raw.githubusercontent.com/jqlang/jq/master/NEWS.md"
  - "https://jqlang.org/manual/"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/kubectl/pkg/cmd/get/get.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/kubectl/pkg/cmd/wait/wait.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/kubectl/pkg/cmd/diff/diff.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/kubectl/pkg/cmd/exec/exec.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/kubectl/pkg/cmd/auth/cani.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/kubectl/pkg/cmd/util/helpers.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/client-go/util/jsonpath/jsonpath.go"
  - "https://kubernetes.io/docs/reference/kubectl/jsonpath/"
  - "https://kubernetes.io/docs/reference/using-api/api-concepts/"
  - "https://kubernetes.io/docs/reference/kubectl/generated/kubectl_get/"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/cli-runtime/pkg/resource/builder.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/cli-runtime/pkg/printers/jsonpath.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/cli-runtime/pkg/genericclioptions/template_flags.go"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/kubectl/pkg/cmd/wait/condition.go"
  - "https://github.com/jqlang/jq/security/advisories"
  - "https://man7.org/linux/man-pages/man5/proc.5.html"
  - "https://raw.githubusercontent.com/uutils/findutils/main/src/xargs/mod.rs"
---

# kubectl and jq

> [!summary] Claim
> A script that drives `kubectl` and `jq` has three independent channels per process (stdout, stderr, exit status), and it is correct only if it checks both exit statuses, handles both the single-object and `List` output shapes, and never lets cluster data become shell syntax or jq program text.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `kubectl get -o json` prints a `List` (or one bare object when you name one object), `jq` parses the whole document into memory, and the shell receives bytes whose framing (newline, tab, NUL, `@sh` quoting) you chose.
- Rule: capture first (`json=$(kubectl ...) || exit`) or set `pipefail`, then filter with `jq -e` and `--arg`, and frame output so the data cannot forge the framing (`@sh` for `eval`, NUL for `xargs -0`, a sentinel for missing fields).
- Trap: `kubectl ... | jq ...` exits with jq's status, and jq on empty input exits 0, so an unreachable cluster looks like an empty result (measured with a real kubectl v1.37.3 client, see Worked example).
- Portability: `pipefail` is required by POSIX.1-2024 (XCU 2.9.2) but macOS `/bin/dash` and posh rejected it; `--raw-output0` needs jq 1.7 or later; `xargs -0` is POSIX.1-2024, which makes every NUL a delimiter, but BSD `xargs` on macOS dropped an empty element where GNU and BusyBox passed it.
- When not to use it: use kubectl's own selectors and printers (`-l`, `--field-selector`, `-o name`, `-o jsonpath`) when one path is enough, and use a client library once you need watches, retries, typed errors, or more than a screen of jq.

## Mental model

```mermaid
flowchart LR
  A["API server<br/>list with limit=500<br/>and continue tokens"] -->|"HTTPS, JSON"| B["kubectl get<br/>builds List, prints -o json"]
  B -->|"stdout: JSON<br/>stderr: diagnostics"| C["pipe or<br/>command substitution"]
  C -->|"whole document"| D["jq<br/>parse, filter, print"]
  D -->|"stdout framing<br/>newline, NUL, @sh, @tsv"| E["shell consumer<br/>read, eval, xargs -0, for"]
  B -->|"exit status 0 or 1"| F["pipeline status<br/>last command, or pipefail"]
  D -->|"exit status<br/>0, 2, 3, 5, or with -e 1, 4"| F
  F -->|"if, or-list, set -e"| E
```

`kubectl` asks the API server for a collection in pages and, for the generic printers, assembles the pages into one document before it prints anything, so the first byte of stdout means the fetching has stopped, not that it succeeded: a partly failed get can still print valid JSON and exit 1 (see What kubectl hands you).
That document crosses a pipe or a command substitution into `jq`, which reads all of it, runs the filter, and writes values in whatever framing you asked for; the shell consumer then splits that framing back into words.
Separately, each program leaves an exit status, and the shell folds them into one pipeline status that is the last stage's status unless `pipefail` is on.
The failure modes live on the two seams: the status seam (a failed `kubectl` hidden behind a successful `jq`) and the framing seam (data that looks like framing, such as a newline in an annotation).

## How it works

### What kubectl hands you

`kubectl get` has two output paths (kubectl master `pkg/cmd/get/get.go`, `GetOptions.Run`).
The human-readable table printers print object by object.
Every other printer (`json`, `yaml`, `jsonpath`, `go-template`, `name`) goes through `printGeneric`, which first collects every object with `r.IntoSingleItemImplied(&singleItemImplied).Infos()` and then decides the shape (kubectl master `get.go`, `printGeneric`).
Its comment gives the rule: several items are combined into one list, a single item that is itself a list stays as that list, and a single non-list item stays a single item.
For zero or several items, or whenever `singleItemImplied` is false, it builds `kind: List`, `apiVersion: v1`, then re-wraps the items in a new `List` whose `metadata` is replaced by `{"resourceVersion": ...}` from `meta.ListAccessor`, which is the empty string for that coerced list (kubectl master `get.go`, `printGeneric`).
Whether `singleItemImplied` is true is decided by the resource builder (cli-runtime master `pkg/resource/builder.go`): `visitByName` sets it to `len(b.names) == 1`, `visitByResource` sets it when there is exactly one `TYPE/NAME` tuple, a single non-recursive `-f` path sets it, and `visitBySelector` never sets it.
So `kubectl get pod web-0 -o json` prints a bare `Pod`, while `kubectl get pods -o json` prints a `List` even when exactly one pod matches.
A filter such as `.items[].metadata.name` therefore fails on a bare object with `Cannot iterate over null`, which the lab shows against the stub (test "`.items[]` fails on a single object").

Collections are fetched in pages.
`GetOptions` starts with `ChunkSize: cmdutil.DefaultChunkSize`, and `DefaultChunkSize = 500` (kubectl master `pkg/cmd/util/helpers.go`, constant block; `get.go`, `NewGetOptions`).
`Run` passes the size to the builder with `RequestChunksOf(chunkSize)`, except that `--sort-by` forces `chunkSize = 0`, so a sorted get asks for the whole collection in one request (kubectl master `get.go`, `Run`).
The API side is `limit` and `continue`: the server returns up to `limit` items and a `continue` token, and the token expires after a short time (by default 5 minutes) and then yields `410 Gone` (Kubernetes API concepts, "Retrieving large results sets in chunks", as of 2026-11).
Because `printGeneric` materializes everything before printing, a script never sees a page cut off mid-object, but it can see a partial list: when `singleItemImplied` is false and collecting the objects returned an error, `printGeneric` appends the error, still prints the items it did collect, and returns the aggregated error, so kubectl exits 1 after writing valid JSON (kubectl master `get.go`, `printGeneric`).
One forbidden type in `kubectl get pods,secrets -o json` is the common way to hit this; judge success by the exit status, never by the presence of JSON.

Three behaviors matter for scripts.

- Nothing found is success.
  When a human-readable `get` wrote nothing, had no errors and `--ignore-not-found` is off, kubectl prints `No resources found` (with the namespace when all resources are namespaced) to stderr and exits 0 (kubectl master `get.go`, `Run`, the `trackingWriter.Written == 0` branch).
  Stdout is empty, status is 0, and a script that treats empty output as an error must look at the output, not the status.
- Errors exit 1.
  `CheckErr` maps ordinary errors to `DefaultErrorExitCode = 1` (kubectl master `pkg/cmd/util/helpers.go`).
  A missing named object is an error (`NotFound`) unless `--ignore-not-found` suppresses it; the flag's help says it has no effect on collection queries that find nothing.
- Specific commands carry information in their status.
  `kubectl diff` exits 0 for no differences, 1 for differences and above 1 for failure, and says external diff programs must follow the same convention (kubectl master `pkg/cmd/diff/diff.go`, `diffLong`).
  `kubectl auth can-i` prints `yes` or `no` and calls `os.Exit(1)` when not allowed (kubectl master `pkg/cmd/auth/cani.go`, the command's `Run`).
  `kubectl exec` surfaces the remote command's status: `CheckErr` has a `utilexec.ExitError` case that exits with `err.ExitStatus()` (kubectl master `helpers.go`, `checkErr`).
  `kubectl wait` exits 1 on timeout or when nothing matches, discussed below.

`kubectl wait` is a small state machine (kubectl master `pkg/cmd/wait/wait.go`, `RunWaitContext`).
`--timeout` defaults to 30 seconds (`NewWaitFlags`); zero means check once, and a negative value is turned into 168 hours (`effectiveTimeout = 168 * time.Hour` in `WaitFlags.ToOptions`).
Several `--for` conditions are ANDed in order, and `--for=create` always runs first, polling every 500 ms until the object exists.
If the selector matches nothing and the condition is not `delete`, it fails with `no matching resources found` (`errNoMatchingResources`), which is why `kubectl apply -f x && kubectl wait --for=condition=Ready pod -l app=x` can fail when the controller has not created the pods yet: wait for the objects to exist first (`--for=create` on a named object, or poll).
`--for=jsonpath='{...}'=value` builds its parser with `AllowMissingKeys(true)`, so a field that is not there yet is "not met", not an error.
The `Ready` condition value is compared after Unicode simple case folding, so `True` and `true` both match (flag help for `--for`; `strings.EqualFold` on both the condition name and its status in kubectl master `pkg/cmd/wait/condition.go`).

#### The client-side JSONPath

`-o jsonpath` is not the JSONPath of RFC 9535; it is a template engine in client-go (`k8s.io/client-go/util/jsonpath`).
Verified properties from `jsonpath.go` and from a real client run:

- Results are written separated by a single space with no trailing newline (`PrintResults` appends `' '` between results).
  `kubectl config view -o jsonpath='{.clusters[*].name}'` printed exactly `c1 c2` with no newline (measured here, five bytes).
  To get one per line use `{range .items[*]}{.metadata.name}{"\n"}{end}`.
- A map or slice result is printed as JSON, a scalar as text (`PrintResults`, the `reflect.Map`, `Array`, `Slice`, `Struct` cases).
- A missing key is an error only when `AllowMissingKeys(false)`; `evalField` returns `"%s is not found"` in that case. kubectl's `--allow-missing-template-keys` defaults to true (flag help; `allowMissingKeys := true` in cli-runtime master `pkg/genericclioptions/template_flags.go`), so `-o jsonpath='{.nosuch}'` printed nothing and exited 0 (measured).
  Passing `--allow-missing-template-keys=false` made it exit 1.
- Regular expressions are not supported; the Kubernetes docs tell you to use `jq` for that (jsonpath reference, "Regular expressions in JSONPath").
- Dots inside a key are escaped with a backslash: `{.metadata.labels.kubernetes\.io/hostname}` (jsonpath reference, function table).

#### The strict-mode leak

With `--allow-missing-template-keys=false`, the error message includes the template and "object given to jsonpath engine was" followed by the whole object, formatted with `%#v` (cli-runtime master `pkg/printers/jsonpath.go`, `JSONPathPrinter.PrintObj`).
Measured with a client-side dry run of a Secret (`kubectl create secret generic s1 --from-literal=password=hunter2-EXAMPLE --dry-run=client -o jsonpath='{.data.nosuch}' --allow-missing-template-keys=false`), the stderr dump contained the Secret's `data` with the base64 value `aHVudGVyMi1FWEFNUExF`.
In CI that stderr lands in the job log.
The fix is to leave strict mode off for Secrets and test for presence with `jq -e`, whose error never prints the object.

### What jq does

jq's `main()` parses options, compiles the program, then loops over inputs (jq master `src/main.c`, `main`).
The exit statuses are enumerated in a small enum: `JQ_OK = 0`, `JQ_ERROR_SYSTEM = 2`, `JQ_ERROR_COMPILE = 3`, `JQ_ERROR_UNKNOWN = 5`, with `JQ_OK_NULL_KIND = -1` and `JQ_OK_NO_OUTPUT = -4` meaning "exit 0 unless `--exit-status`" (jq master `main.c`, the `JQ_OK` enum and the `jq_exit` macros).
With `-e`, `main` calls `jq_exit_with_status`, which is `exit(abs(r))`, turning those into 1 and 4.

| Situation | Exit status | Where it comes from |
| --- | --- | --- |
| Program ran, outputs anything (no `-e`) | 0 | `jq_exit(ret)` maps non-positive to 0 |
| Unreadable input file, usage error, write failure | 2 | `JQ_ERROR_SYSTEM`, `usage(2, 1)`, "writing output failed" |
| Program does not compile | 3 | `JQ_ERROR_COMPILE` |
| Runtime error, or parse error in the input | 5 | `JQ_ERROR_UNKNOWN` in `process` and the input loop |
| `-e`, last output truthy | 0 | `JQ_OK` |
| `-e`, last output `false` or `null` | 1 | `JQ_OK_NULL_KIND` through `abs` |
| `-e`, no output at all | 4 | `JQ_OK_NO_OUTPUT` through `abs` |
| `halt_error(N)` | N | `jq_get_exit_code` in `process` |

Two details matter more than the table.

First, the status describes only the last input.
In the input loop, `ret = process(jq, value, ...)` overwrites `ret` for each input, and a runtime error in an earlier input only prints `jq: error (at <stdin>:N): ...` to stderr and continues (jq master `main.c`, the input loop).
Measured with jq 1.8.2: `printf '1 {"a":2}' | jq .a` printed the error, printed `2`, and exited 0; with the inputs swapped it exited 5.
A script that streams many objects through one jq and checks `$?` can lose an error; the lab asserts both orders.

Second, empty input is success.
With no input, the loop never runs, `ret` stays `JQ_OK_NO_OUTPUT`, and `jq_exit` maps it to 0.
`printf '' | jq '.items[]'` exits 0 with no output, and with `-e` exits 4.
This is exactly what a failed `kubectl` upstream produces, so `-e` is the one-flag defense: it turns "no output" into a failure.
It does not distinguish "kubectl failed" from "the list was empty and the filter selected nothing", so do not use `-e` as your only error check.

jq reads and parses each whole top-level input value before running the filter on it.
Measured here on a 7,756,106-byte `List` of 20,000 synthetic pods, `jq -r '.items[].metadata.name'` took 0.13 s and peaked at 79,036,416 bytes of RSS (10.2 times the input), while `jq --stream` over the same file used 3,178,496 bytes and took 0.52 s.
`--stream` emits `[path, leaf]` events instead of values and is the tool for documents bigger than memory (jq manual, `--stream`).

Output framing is where most scripts break; jq offers these forms (jq manual, "Format strings and escaping", and `--raw-output0`):

- `-r` writes a string result raw followed by a newline; non-string results are still JSON.
  A string that contains a newline becomes two lines, and a string with an embedded NUL writes the NUL byte (measured: `"a\u0000b"` produced bytes `a 00 b 0a`).
- `-j` is `-r` without the newline.
- `--raw-output0` writes a NUL after each output and fails with exit 5 and `Cannot dump a string containing NUL with --raw-output0 option` if a string contains NUL (jq master `main.c`, `process`; added in jq 1.7 per NEWS.md).
  It is the only framing that survives any string content.
- `@sh` quotes a string for a POSIX shell with single quotes, turning `'` into `'\''`; an array becomes space-separated quoted words; `null` becomes the bare word `null`, numbers and booleans print bare, and an object is an error (measured: `object ({"a":1}) can not be escaped for shell`, exit 5).
- `@tsv` separates fields with a tab and writes tab, newline, carriage return and backslash inside a value as the two-character escapes `\t`, `\n`, `\r`, `\\` (manual), so one array is always one line.
  A `null` field becomes an empty field, which is a problem for `read` (see Pitfalls).
- `@base64d` decodes base64; the manual says the result is undefined when the decoded bytes are not UTF-8, so it is for Secret values that are text, not for binary keys.
  For those, decode outside jq.

Arguments cross into the program as typed variables rather than text.
`--arg name value` binds a string, `--argjson name TEXT` binds parsed JSON, `--slurpfile name FILE` binds an array of all JSON values in the file, `--rawfile name FILE` binds the file's bytes as one string, and `--args` or `--jsonargs` make the remaining command-line words positional (`$ARGS.positional`) (jq manual, "Invoking jq"; jq master `main.c`).
Named arguments are also in `$ARGS.named`.
`$ENV` and `env` read the process environment.
`--argfile` was removed in jq 1.7 (NEWS.md, 1.7).
`$n + 1` with `--arg n 5` is a type error (exit 5), while `--argjson n 5` gives 6 (lab test "`--arg` binds a string").

jq's number handling changed in 1.7: number literals keep their decimal text through `.` (so `12345678901234567890123` prints unchanged), comparisons use the exact decimal, and arithmetic converts to an IEEE 754 double (NEWS.md, 1.7; the conversion target became binary64 instead of decimal64 in 1.7.1, NEWS.md, 1.7.1; manual, "Identity").
Measured on 1.8.2: `.id` printed `12345678901234567890123`, `.id + 0` printed `12345678901234568000000`.
The manual states that builds configured with `--disable-decnum` convert on parse, and gives `have_decnum` to detect that.
`have_decnum` is a compile error on Debian's jq 1.7 (the function is not defined) even though `jq -n 12345678901234567890123` still prints the full literal (measured, `vault-shell-matrix:debian`, jq 1.7).
Alpine's jq 1.8.2 defines `have_decnum` and it returns true (measured).
The lab branches on the literal itself, which is the behavior the manual is describing.

`//` returns the right side when the left produces no value other than `false` or `null`.
So `.spec.suspend // "unset"` returns `"unset"` for a CronJob with `suspend: false`, which is the wrong answer.
Test presence with `has("suspend")` or compare to null explicitly (lab test "the `//` operator replaces false").

### The shell side

A pipeline's status is the last command's unless `pipefail` is set (POSIX.1-2024 XCU 2.9.2).
With `pipefail` it is zero if all commands returned zero, otherwise the status of the rightmost command that failed (same section, table).
The standard also specifies that the shell uses the `pipefail` setting in force when the pipeline begins.
`pipefail` is new in POSIX.1-2024 (the fetched page records "Austin Group Defect 789 is applied, adding -o pipefail"), so older shells may lack it; the lab's `capture.sh pipefail` mode probes for it with `(set -o pipefail) 2>/dev/null` and exits 3 when the shell lacks it.

`set -e` does not repair this.
POSIX says the failure of an individual command in a multi-command pipeline, or of the subshell where a command substitution ran, does not cause exit (XCU 2.15, `set -e`, with the worked examples `set -e; (false; echo one) | cat; echo two` printing `two`, and `set -e; echo $(false; echo one) two` running `echo two`).
So under `set -e`, `kubectl ... | jq ...` and `echo "$(kubectl ...)"` both continue after a kubectl failure.
The portable idiom is the explicit capture:

```sh
json=$(kubectl get pods -o json) || fail "kubectl failed"
```

An assignment with no command name completes with the exit status of the last command substitution (XCU 2.9.1.3, "Commands with no Command Name"), so the `||` sees kubectl's status.
It stops being true the moment the assignment has a command name: `export json=$(...)` and `local json=$(...)` are commands, and the status you see is theirs.
Command substitution also strips every trailing newline (XCU 2.6.3), so `$(jq -r ...)` cannot return a value that ends in a newline, and results containing NUL are unspecified.

Each stage of a pipeline is in a subshell environment, "as an extension" the shell may run some in the current environment (XCU 2.13).
Measured by hand here with a counter incremented inside `printf 'a\nb\n' | while read -r x; do n=$((n+1)); done`: bash 3.2.57, bash 5.3.20 and dash left `n` at 0; zsh 5.9 and ksh93u+ (2012) left it at 2.
Keep state out of a piped `while` loop: read into a variable first, or feed the loop from a here-document or a file.

Framing back into words:

- `read -r` reads one logical line; without `-r` a backslash is an escape (read utility, DESCRIPTION).
  Always `IFS= read -r line`.
- `read` with a non-null `IFS` applies a modified field splitting (XCU 2.6.5), in which each IFS white-space character (space, tab, newline when in `IFS`) run is a single delimiter.
  A tab-separated row with an empty middle field therefore collapses and shifts the columns; the lab proves this (test "reading `@tsv` with a tab `IFS` collapses an empty field").
- `read -d ''` makes the line delimiter the null byte (POSIX.1-2024 `read`, `-d delim`), and `xargs -0` takes NUL-delimited input (POSIX.1-2024 `xargs`, which cites Austin Group Defect 243 for `-r` and `-0`).
  The standard says that when adjacent null bytes occur "each null byte shall be treated as a delimiter", so an empty value is an empty argument; macOS BSD `xargs` dropped it, while GNU findutils 4.10.0 and BusyBox 1.37.0 passed it (measured in the shell matrix images).
  These make `jq --raw-output0` usable end to end.
- `eval "set -- $(jq -r '[...] | @sh' ...)"` turns an array into positional parameters that are exactly the data (lab test "`@sh` quotes every value").

## Numbers and limits

| Item | Value | Source |
| --- | --- | --- |
| `kubectl get` page size | 500 items per request; `--chunk-size 0` disables; `--sort-by` forces 0 | kubectl master `cmd/util/helpers.go` `DefaultChunkSize`, `get.go` `Run` (as of 2026-11) |
| Continue token lifetime | 5 minutes by default, then `410 Gone` | Kubernetes API concepts, chunking section (as of 2026-11) |
| Chunking maturity | Stable since Kubernetes 1.29, feature gate removed | Kubernetes API concepts (as of 2026-11) |
| `kubectl wait --timeout` | default 30 s; 0 checks once; negative waits 168 h | kubectl master `wait.go` (as of 2026-11) |
| `kubectl wait --for=create` poll interval | 500 ms | kubectl master `wait.go`, `RunWaitContext` |
| kubectl error exit status | 1 (`DefaultErrorExitCode`) | kubectl master `helpers.go` |
| `kubectl diff` statuses | 0 none, 1 differences, above 1 failure | kubectl master `diff.go`, `diffLong` |
| `jq` exit statuses | 0, 2, 3, 5; with `-e` also 1 and 4; `halt_error(N)` gives N | jq master `main.c`; lab tests, produced here with jq 1.8.2 |
| `jq --indent` range | -1 to 7 | jq master `main.c`, `--indent` handling |
| `jq` maximum printing depth | 10000 (was 256) | jq NEWS.md, 1.8.2 |
| jq on a 7,756,106-byte `List` (20,000 synthetic pods, no managedFields) | 0.13 s and 79,036,416 bytes peak RSS; `--stream` 0.52 s and 3,178,496 bytes | measured here (`/usr/bin/time -l`, three runs agreed within 0.01 s and 33 KB of RSS), macOS arm64, jq 1.8.2; not a benchmark |
| `getconf ARG_MAX` | 1048576 on the macOS host; 2097152 under Debian 13 glibc and 131072 under Alpine musl | measured here and in the shell matrix images (as of 2026-11) |
| `--argjson` with a 1,988,879-byte payload on the macOS host | fails before jq starts with "argument list too long"; `--slurpfile` and stdin handle the same payload | measured here |
| Secret in `--arg` visible to `ps -A -o args=` | yes; `--rawfile` keeps it out | lab test "a secret passed with `--arg`", produced here |

## Portability

The note's own claims are about two programs that are not shells, so most cells below are about the shell and utility around them.
Every cell is either asserted by the lab, measured by hand on this macOS host (marked "hand"), measured by hand in the shell matrix's Debian 13 and Alpine images (marked "matrix images"), or cited.

| Behavior | POSIX sh | macOS bash 3.2.57 | bash 5.3 | zsh (native) | zsh `--emulate sh` | dash | ksh93 | mksh, yash, posh, BusyBox ash |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `set -o pipefail` | required, POSIX.1-2024 XCU 2.9.2 | accepted (hand) | accepted (hand, 5.3.20) | accepted (hand, 5.9) | accepted (matrix images) | macOS `/bin/dash` rejected it with status 2; Homebrew dash 0.5.13.5 and Debian's dash 0.5.12 accepted; Alpine's dash rejected it (hand, matrix images) | ksh93u+ 2012 accepted (hand) | mksh, yash and BusyBox ash accepted; posh 0.14.1 rejected it (matrix images); the lab feature-detects |
| Piped `while` keeps its variables | unspecified, XCU 2.13 | no (hand) | no (hand) | yes (hand) | no (matrix images) | no (hand) | yes, 93u+ 2012 (hand) | no in mksh, yash, posh and BusyBox ash (matrix images) |
| `readarray` / `mapfile` | not in POSIX | absent (hand) | present (hand) | absent as a builtin by that name (hand) | absent (matrix images) | absent (hand) | absent (hand) | absent in mksh, yash, posh and BusyBox ash (matrix images) |
| Unquoted `$var` splits on newline | yes, XCU 2.6.5 | yes (hand) | yes (hand) | no: native zsh does not field split parameter expansions (shell matrix, hand: 1 iteration) | yes (shell matrix) | yes (hand) | yes (hand) | yes in mksh, yash, BusyBox per the spec; posh does not treat `export` as a declaration utility, so `export x=$v` splits (shell matrix) |
| `IFS=$'\t'` | `$'...'` is not POSIX | supported (shell matrix) | supported (shell matrix) | supported, zsh 5.9 (matrix images) | supported (matrix images) | no: dash 0.5.12 and posh 0.14.1 do not support `$'...'` (shell matrix); use `IFS=$(printf '\t')` as `rows.sh` does | supported (shell matrix) | mksh, yash and BusyBox ash support it; BusyBox lacks only `\c`, `\e`, `\E`, `\u`, `\U` (shell matrix) |
| `read` with tab `IFS` collapses an empty field | XCU 2.6.5 | lab proves under macOS `/bin/sh` (test "reading `@tsv`...") | required by XCU 2.6.5; lab not run in this shell | required by XCU 2.6.5; lab not run in this shell | required by XCU 2.6.5; lab not run in this shell | required by XCU 2.6.5; lab not run in this shell | required by XCU 2.6.5; lab not run in this shell | required by XCU 2.6.5; lab not run in these shells |

Utilities:

| Utility | Behavior | Evidence |
| --- | --- | --- |
| jq 1.7 or later | `--raw-output0`, decimal number literals, and the `-e` fixes arrived in 1.7; `--argfile` was removed | jq NEWS.md, section 1.7 |
| jq 1.8.2 | the version measured here | `jq --version` printed `jq-1.8.2` |
| `xargs -0` (BSD, macOS) | an empty NUL-delimited element is dropped (4 arguments instead of 5), which departs from POSIX.1-2024's "each null byte shall be treated as a delimiter" | measured by the lab fixture on this host; the lab accepts either "passed" or "dropped", never "merged" |
| `xargs -0` (GNU findutils 4.10.0, BusyBox 1.37.0) | an empty element is passed as an empty argument (`printf 'a\0\0b\0' \| xargs -0` gave 3 arguments) | measured by hand in the matrix images; uutils findutils skips an empty element (`ByteDelimitedArgumentReader` in `src/xargs/mod.rs` continues when a read is only the delimiter), like BSD |
| `ps -A -o args=` | prints each process's arguments; the lab falls back to `ps -o args=` for BusyBox | lab test "a secret passed with `--arg`" on macOS; BusyBox 1.37.0 `ps -A -o args=` exited 0 and listed arguments in the Alpine image (hand) |
| `getconf ARG_MAX` | 1048576 on macOS, 2097152 on Debian 13 glibc, 131072 on Alpine musl | measured here and in the matrix images |

## Worked example

The lab is [lab](../labs/19-kubectl-and-jq/).
It puts a stub `kubectl` first on `PATH` (`bin/kubectl`), which prints JSON fixtures, can fail, and returns the exit statuses the note cites; it models no API behavior.
`jq` is the real binary.
The tests prove the shell and jq half of every claim; the kubectl half is cited from source above and was spot-checked with a real client where stated.

The three ways to list pod names (`capture.sh`, verbatim from the lab):

```sh
#!/bin/sh
# capture.sh MODE: list pod names three ways and exit with the status of the whole operation.
#   naive     kubectl ... | jq ...                    (status is jq's alone)
#   pipefail  set -o pipefail; same pipeline          (status 3 if the shell has no pipefail)
#   capture   json=$(kubectl ...) || fail; then jq    (portable, no pipefail needed)
# The kubectl on PATH decides what the left side does; the lab puts bin/ first.
# shellcheck disable=SC3040 # pipefail is probed before use and is in POSIX.1-2024 (XCU 2.9.2)
mode=${1:?usage: capture.sh naive|pipefail|capture}
case $mode in
  naive)
    kubectl get pods -o json | jq -r '.items[].metadata.name'
    ;;
  pipefail)
    if ! (set -o pipefail) 2>/dev/null; then
      printf 'no pipefail\n' >&2
      exit 3
    fi
    set -o pipefail
    kubectl get pods -o json | jq -r '.items[].metadata.name'
    ;;
  capture)
    json=$(kubectl get pods -o json) || {
      printf 'capture: kubectl failed\n' >&2
      exit 1
    }
    printf '%s\n' "$json" | jq -r '.items[].metadata.name'
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
```

Expected output, with the stub failing (`KUBECTL_STUB=fail`), run under macOS `/bin/sh` (bash 3.2.57 in POSIX mode) and jq 1.8.2:

```text
$ KUBECTL_STUB=fail sh capture.sh naive; echo "status=$?"
The connection to the server localhost:8080 was refused
status=0
$ KUBECTL_STUB=fail sh capture.sh pipefail; echo "status=$?"
The connection to the server localhost:8080 was refused
status=1
$ KUBECTL_STUB=fail sh capture.sh capture; echo "status=$?"
The connection to the server localhost:8080 was refused
capture: kubectl failed
status=1
```

The same trap with a real client, not the stub (kubectl v1.37.3 client, kubeconfig pointing at `https://127.0.0.1:1` where nothing listens, run once by hand; the output is trimmed to the last two lines):

```text
$ kubectl get pods -o json --request-timeout=2s; echo "status=$?"
The connection to the server 127.0.0.1:1 was refused - did you specify the right host or port?
status=1
$ kubectl get pods -o json --request-timeout=2s 2>/dev/null | jq -r '.items[].metadata.name'; echo "status=$?"
status=0
```

Turning rows into columns (`rows.sh`, verbatim).
Pod `web-1` has no `owner` annotation and pod `job-x` has no `podIP`:

```sh
#!/bin/sh
# rows.sh MODE: print "name|owner|ip" for every pod, reading jq's @tsv output with read.
# Pod web-1 has no owner annotation and pod job-x has no podIP, so two rows contain a missing field.
#   tsv-bad    @tsv with a tab IFS: tab is IFS white space, so an empty field collapses and columns shift
#   tsv-good   same, but every missing field is replaced by "-" in jq before it reaches the shell
mode=${1:?usage: rows.sh tsv-bad|tsv-good}
tab=$(printf '\t')
case $mode in
  tsv-bad)
    expr='.items[] | [.metadata.name, .metadata.annotations.owner, .status.podIP] | @tsv'
    ;;
  tsv-good)
    expr='.items[] | [.metadata.name, (.metadata.annotations.owner // "-"), (.status.podIP // "-")] | @tsv'
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
kubectl get pods -o json | jq -r "$expr" | while IFS=$tab read -r name owner ip; do
  printf '%s|%s|%s\n' "$name" "$owner" "$ip"
done
```

```text
$ sh rows.sh tsv-bad
web-0|team-a|10.0.0.1
web-1|10.0.0.2|
job-x|team-b|
$ sh rows.sh tsv-good
web-0|team-a|10.0.0.1
web-1|-|10.0.0.2
job-x|team-b|-
```

In `tsv-bad`, tab is IFS white space, so the empty `owner` collapsed and `10.0.0.2` landed in the `owner` column.

Keeping hostile data as data (`extract.sh`, verbatim).
The fixture's annotations are `$(touch PWNED)`, `it's "quoted"`, a value with a newline, an empty value, and `x; touch PWNED; y`:

```sh
#!/bin/sh
# extract.sh MODE: get the annotation "note" of the hostile fixture's items into positional parameters or lines.
# Run from a scratch directory: the sh-unsafe mode runs "touch PWNED" there on purpose.
#   sh-safe     eval "set -- $words" with words from jq '[...] | @sh'       values stay data
#   sh-unsafe   eval "set -- $words" with words from jq '[...] | join(" ")' values become code (demonstration only)
#   lines       one "read -r" per line                                      an embedded newline splits one value in two
#   nul         jq --raw-output0 | xargs -0                                 exact values
# The data modes print "N args:" and each value in angle brackets, through showargs.sh.
mode=${1:?usage: extract.sh sh-safe|sh-unsafe|lines|nul}
here=${0%/*}
show=$here/../common/showargs.sh
note='.items[].metadata.annotations.note'
pick='.items[] | select(.metadata.name == "a" or .metadata.name == "e") | .metadata.annotations.note'
KUBECTL_FIXTURE=hostile
export KUBECTL_FIXTURE
case $mode in
  sh-safe)
    json=$(kubectl get pods -o json) || exit 1
    words=$(printf '%s\n' "$json" | jq -r "[$note] | @sh") || exit 1
    eval "set -- $words"
    sh "$show" "$@"
    ;;
  sh-unsafe)
    json=$(kubectl get pods -o json) || exit 1
    words=$(printf '%s\n' "$json" | jq -r "[$pick] | join(\" \")") || exit 1
    eval "set -- $words"
    sh "$show" "$@"
    ;;
  lines)
    n=0
    kubectl get pods -o json | jq -r "$note" | while IFS= read -r line; do
      n=$((n + 1))
      printf 'line %d: <%s>\n' "$n" "$line"
    done
    ;;
  nul)
    kubectl get pods -o json | jq --raw-output0 "$note" | xargs -0 sh "$show"
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
```

```text
$ sh extract.sh sh-safe
5 args: <$(touch PWNED)> <it's "quoted"> <line1
line2> <> <x; touch PWNED; y>
$ ls PWNED
ls: PWNED: No such file or directory
$ sh extract.sh lines
line 1: <$(touch PWNED)>
line 2: <it's "quoted">
line 3: <line1>
line 4: <line2>
line 5: <>
line 6: <x; touch PWNED; y>
$ sh extract.sh nul
4 args: <$(touch PWNED)> <it's "quoted"> <line1
line2> <x; touch PWNED; y>
```

`sh-safe` keeps all five values, including the one with a newline.
`lines` reports six lines for five values.
`nul` keeps the newline value intact but BSD `xargs` on macOS dropped the empty element, although POSIX.1-2024 treats each null byte as a delimiter and GNU and BusyBox `xargs` pass it; the lab accepts either a passed or a dropped empty element.
`sh-unsafe` (not shown) creates `PWNED`, which the lab asserts, in a scratch directory.

Splicing a name into the program text versus `--arg` (`select.sh`, verbatim):

```sh
#!/bin/sh
# select.sh MODE NAME: print the names of pods whose name equals NAME.
#   interp   NAME is spliced into the jq program text      (NAME can rewrite the program)
#   arg      NAME is passed with --arg and read as $name   (NAME is always a string)
mode=${1:?usage: select.sh interp|arg NAME}
name=${2?usage: select.sh interp|arg NAME}
case $mode in
  interp)
    kubectl get pods -o json | jq -r ".items[] | select(.metadata.name == \"$name\") | .metadata.name"
    ;;
  arg)
    kubectl get pods -o json | jq -r --arg name "$name" '.items[] | select(.metadata.name == $name) | .metadata.name'
    ;;
  *)
    printf 'unknown mode %s\n' "$mode" >&2
    exit 64
    ;;
esac
```

```text
$ sh select.sh interp 'x" or true or "'
web-0
web-1
job-x
$ sh select.sh arg 'x" or true or "'
$ sh select.sh arg web-0
web-0
```

The first command's name closed the string and added `or true`, so the filter matched every pod.

Whether `--arg` leaks (`leak.sh arg` prints `visible`, `leak.sh rawfile` prints `hidden` in the lab run on macOS).
The script holds a FIFO open with `exec 3<>`, starts `jq -n --arg s VALUE input` reading it, and looks for the value in `ps -A -o args=`.
It then writes one JSON value to the FIFO, which `input` consumes, so `jq` exits without needing end of file.
Closing the FIFO and waiting for end of file is not enough under yash 2.58.1 (Alpine): for `jq ... <fifo 3>&- &` yash forks a subshell that keeps fd 3 and forks `jq` from there, so a write end stays open in `jq`'s parent and `wait` never returns (measured through `/proc/PID/fd`).

## Pitfalls

> [!warning] A failed kubectl behind a successful jq
> Trigger: `kubectl get ... -o json | jq ...` with no `pipefail`, or `set -e` alone.
> Symptom: the cluster is unreachable, the credential expired, or the namespace is wrong, and the script proceeds as if the list were empty; with a real client the pipeline status was 0 and nothing was printed (see Worked example).
> Fix: capture first with `json=$(kubectl ...) || exit`, or set `pipefail` and add `-e` to jq so "no output" fails; POSIX says `set -e` ignores failures inside a pipeline's earlier stages and inside command substitution (POSIX.1-2024 XCU 2.15, `set -e`).
> No public postmortem is cited here; the evidence is the measured run and the specification text.

> [!warning] `.items[]` on a single object, and the empty list
> Trigger: the same script run once with `kubectl get pod NAME` and once with `kubectl get pods`.
> Symptom: `jq: error: Cannot iterate over null (null)` and exit 5 on the single object (lab test), and a silent empty result on an empty `List`.
> Fix: `(if .kind == "List" then .items[] else . end)` handles both (`shape.sh robust`); decide explicitly what an empty list means, because kubectl itself exits 0 with `No resources found` on stderr for the table printers.

> [!warning] `-r` is not a record format
> Trigger: an annotation, label value, env var value or log line containing a newline.
> Symptom: five values become six lines, and a `while read` loop mis-pairs everything after the split (`extract.sh lines`).
> Fix: `--raw-output0` with `xargs -0` or `read -d ''`, `@sh` with `eval`, or `@json` per record and one jq per record; never `-r` for values you do not control.

> [!warning] `@tsv` with a whitespace `IFS`
> Trigger: `IFS=$(printf '\t') read -r a b c` over rows with a missing field.
> Symptom: tab is IFS white space, so adjacent tabs are one delimiter and the columns shift (`rows.sh tsv-bad`).
> Fix: map missing fields to a sentinel in jq (`// "-"`), as `tsv-good` does, or use a non-whitespace delimiter such as the unit separator via `join`.

> [!warning] `//` treats false as missing
> Trigger: `.spec.suspend // true` and any other boolean default.
> Symptom: an explicit `false` is replaced by the default; the lab shows `"unset"` for `suspend: false`.
> Fix: `if has("suspend") then .suspend else true end`, or compare with `null` explicitly.

> [!warning] Cluster data in jq program text or in `eval`
> Trigger: `jq ".items[] | select(.metadata.name == \"$name\")"`, or `eval "set -- $(jq -r ...)"` without `@sh`.
> Symptom: a value such as `x" or true or "` rewrites the filter (`select.sh interp` returned all three pods), and a value such as `$(touch PWNED)` runs as code (`extract.sh sh-unsafe` created the file).
> Fix: `--arg`, `--argjson`, `--rawfile`, `$ENV`; for shell consumption `@sh`, which the lab shows leaves all five hostile values as data.

> [!warning] Secrets in argv and in error dumps
> Trigger: `jq --arg token "$TOKEN"`, `--argjson` with a large payload, or `-o jsonpath` with `--allow-missing-template-keys=false`.
> Symptom: the value is visible to any local user in the process list while jq runs (`leak.sh arg` printed `visible`); a 1,988,879-byte `--argjson` payload failed with "argument list too long" on macOS where `ARG_MAX` is 1048576; the strict jsonpath error printed the whole Secret object (base64) to stderr, which CI logs capture.
> Fix: pass secrets by file (`--rawfile`, `--slurpfile`) or stdin, keep strict missing-key mode off for Secrets, and decode with `@base64d` only where the value is text.

> [!warning] jq's exit status is the last input's
> Trigger: one jq invocation over many concatenated documents (a stream of objects, `kubectl get -w -o json` output), and a check of `$?`.
> Symptom: an early runtime error is printed and then lost; `printf '1 {"a":2}' | jq .a` exits 0 (jq master `main.c`, the loop assigns `ret` per input).
> Fix: one jq per document, `-e` with a filter that always outputs a verdict, or `try ... catch` that turns errors into an output you test.

> [!warning] `set -e` and the commands whose statuses are answers
> Trigger: `set -e` plus `kubectl diff`, `kubectl auth can-i`, or `grep`.
> Symptom: status 1 means "changes found" or "no", but the script dies (`status.sh diff-naive` exits 1 with no output).
> Fix: `rc=0; kubectl diff -f x || rc=$?` and a `case` on 0, 1, other; note that `KUBECTL_EXTERNAL_DIFF` is split on spaces and arguments that fail `^[a-zA-Z0-9-=]+$` are silently dropped (kubectl master `diff.go`, `getCommand`).

> [!warning] `kubectl wait` before the object exists, and the 30-second default
> Trigger: `kubectl apply -f x.yaml && kubectl wait --for=condition=Ready pod -l app=x` in CI.
> Symptom: `no matching resources found` when the controller has not created the pods yet, or a timeout exit 1 after 30 seconds on a slow image pull.
> Fix: wait for the owner (`kubectl rollout status deploy/x --timeout=300s`) or `--for=create` first, and set `--timeout` from the work, not the default (kubectl master `wait.go`).

> [!warning] `kubectl exec` and the terminal
> Trigger: `echo data | kubectl exec POD -- cmd` without `-i`, or `kubectl exec -it` in a pipeline or CI job.
> Symptom: without `-i` stdin is dropped (`SetupTTY` nils `o.In` when `!o.Stdin`); with `-t` and a non-terminal input kubectl prints `Unable to use a TTY - input is not a terminal or the right kind of file` and continues without a TTY; with a real TTY stdout and stderr are merged (kubectl master `exec.go`, `SetupTTY` and `Run`).
> Fix: `-i` without `-t` in scripts, and treat the remote exit status as the command's (kubectl exits with it).

> [!warning] Piped loops lose state
> Trigger: `kubectl ... | jq ... | while read -r x; do n=$((n+1)); done; echo "$n"`.
> Symptom: `n` is empty or 0 in bash and dash, 2 in zsh and ksh93 (hand-measured).
> Fix: read the output into a variable and loop over a here-document, or finish the counting in jq.

> [!warning] Precision and `@base64d`
> Trigger: arithmetic on integers beyond 2^53, or `@base64d` on binary Secret values.
> Symptom: `.id + 0` printed `12345678901234568000000` for `12345678901234567890123`; `@base64d` output on non-UTF-8 input is undefined (manual).
> Fix: compare or pass such values through unchanged (jq 1.7 or later keeps the literal), or treat them as strings; decode binary with `base64 -d` into a file.

## Security and robustness

- Treat every field read from the cluster as attacker-controlled.
  Anyone who can create an object (a Pod name is constrained, but annotations, labels, env values, ConfigMap data and events are free-form) controls the strings your script handles.
- The three contexts that execute data are jq program text, shell `eval` or an unquoted expansion, and command lines for other tools.
  Use `--arg` and friends for the first, `@sh` or NUL framing for the second, and `--` plus an array for the third.
- Never interpolate into `kubectl` command lines either: `kubectl exec POD -- sh -c "$data"` is a remote shell on whatever the data says.
  Pass data on stdin with `-i` or as positional parameters (`sh -c 'script' sh "$value"`).
- Keep secrets off argv: the lab proves a `--arg` value is visible to `ps -A -o args=` on this macOS host while jq runs and a `--rawfile` value is not; on Linux, `/proc/PID/cmdline` is readable by every user unless `/proc` is mounted with `hidepid=1` or `2` (proc(5), "hidepid"; the default is 0), and in the Debian matrix image uid 1000 read a root process's arguments from it.
  Prefer `kubectl get secret NAME -o json | jq -r '.data["key"] | @base64d'` into a variable over `--arg`, and do not echo it with `set -x`.
- Do not parse untrusted JSON with an old jq.
  The 1.7.1 notes list CVE-2023-50246 (heap buffer overflow in `jvp_literal_number_literal`) and CVE-2023-50268 (stack buffer overflow comparing `nan` with a payload), and the 1.8.2 notes list more than a dozen fixes including NUL truncation in the parser (CVE-2026-33948), limits on path depth and containment depth, a randomized hash seed against collision DoS (CVE-2026-40164), and a decimal-literal length cap (CVE-2026-43894) (jq NEWS.md, as of 2026-11; each id matches a published advisory in the jq repository's GitHub security advisories, for example GHSA-686w-5m7m-54vc for CVE-2023-50246; NVD did not answer when queried).
  Pin and update jq in CI images, and cap input size with `head -c` when the source is not the cluster.
- Bound the work: set `--request-timeout` on kubectl calls so a hung API server cannot hang the job, give `kubectl wait` an explicit `--timeout`, and wrap long scripts in `timeout`.
- Use least privilege: `kubectl auth can-i VERB RESOURCE` (exit 0 for yes, 1 for no) lets a script check before it acts, and `--as` lets a CI job dry-run with a lower-privileged identity.
- RBAC and `--field-selector`/`-l` reduce what leaves the API server; filtering in jq after fetching everything puts all of it in your process memory (about 10 times the JSON size in the measurement above) and in your log if `set -x` is on.

## The principal's view

The decision is where the boundary sits between "shell glue" and "a program".
Shell with `kubectl` and `jq` is the right tool when the logic is a linear pipeline of reads, one or two writes, and failure means abort: CI deploy steps, smoke tests, ad hoc incident queries, entrypoint helpers (see [[Entrypoint-Script-Patterns]] and [[Waiting-for-Dependencies]]).
Its cost is that every seam (status, framing, shape, empty) is a convention you must re-implement correctly each time, and the failures are silent.

Prefer kubectl's own features first.
Server-side selection (`-l`, `--field-selector`, `-n`) cuts data before it crosses the wire.
`-o name` and `-o jsonpath` with `range` cover most one-field lists without a second process, and they cannot produce the "kubectl failed but jq succeeded" status bug because there is no pipe.
`kubectl wait`, `rollout status`, and `diff` encode polling and comparison you would otherwise get wrong.
Use jq when you need joins, conditionals, aggregation, or reshaping that jsonpath cannot express, and when you do, standardize on a small library of helpers: `kget` (capture with status), a shape-normalizing filter, `--arg` only, and one framing per use.

Move to a real language (Go with client-go, or Python with the Kubernetes client) when you need watches with resync, retries with backoff, typed errors (NotFound versus Forbidden versus timeout), pagination control, concurrency, or tests beyond golden files; and when a jq program exceeds a screen.
The trade-off is a build and dependency surface and slower iteration, in exchange for error handling the type system enforces.
In a cluster, prefer a controller or operator for anything that must keep running or react to events: a shell loop around `kubectl get -w` has no resourceVersion bookkeeping, and the API server expects clients to handle `410 Gone` and resume (Kubernetes API concepts, watch section).

Standards worth enforcing in review: every pipeline ending in jq has `pipefail` or an explicit capture, every jq call uses `--arg` for external values and `-e` when absence is failure, no `eval` without `@sh`, no secret in argv, an explicit `--timeout` on waits, and a test that runs the script against a failing kubectl stub, which is cheap and is what this lab does.

## Interview questions

> [!question] L5: What exit status does `kubectl get pods -o json | jq -r '.items[].metadata.name'` return when the API server is unreachable, and why?
> > [!success]- Answer
> > It returns 0.
> > A pipeline's status is the last command's unless `pipefail` is on (POSIX.1-2024 XCU 2.9.2).
> > kubectl exits 1 and prints nothing to stdout, jq reads empty input, never runs the filter, and exits 0.
> > Fix it with `pipefail`, or by capturing kubectl's output with `|| exit` before running jq.
> > Follow-up: Does `set -e` change the answer?

> [!question] L5: Why does `jq --arg n 5 '$n + 1'` fail while `--argjson n 5` works?
> > [!success]- Answer
> > `--arg` always binds a string, so the program adds a string and a number and fails with exit 5.
> > `--argjson` parses its value as JSON, so `5` is a number and the sum is 6.
> > Use `--arg` for names and other strings and `--argjson` for numbers, booleans and structures.
> > Follow-up: How would you pass a 2 MB JSON document into a jq program?

> [!question] L5: How do you list pod names one per line without jq?
> > [!success]- Answer
> > `kubectl get pods -o name` prints `pod/NAME` lines, and `-o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'` prints bare names.
> > JSONPath results are joined by single spaces with no trailing newline, so you must add the newline in the template.
> > Neither involves a pipe, so there is no status to lose.
> > Follow-up: What does `-o jsonpath='{.items[*].metadata.name}'` print when no pod exists, and what is the exit status?

> [!question] L6: Predict the output and status: `printf '1 {"a":2}' | jq .a; echo "status=$?"` and the same with the inputs swapped.
> > [!success]- Answer
> > The first run prints a stderr error for `1`, then `2`, then `status=0`.
> > The second run prints `2`, then a stderr error for `1`, then `status=5`.
> > jq's final status comes from the last input's `process()` call, so an earlier error is lost (jq `main.c`, input loop).
> > Use one jq per document, or make the program total with `try`.
> > Follow-up: What exit status does `jq -e .a` give for the same inputs, in each order?

> [!question] L6: Why is `.items[]` fragile, and what do you write instead?
> > [!success]- Answer
> > `kubectl get TYPE -o json` prints a `List`, but `kubectl get TYPE NAME -o json` prints the bare object, and `.items[]` on the bare object fails with `Cannot iterate over null`.
> > Normalize first: `(if .kind == "List" then .items[] else . end)`.
> > Also decide what an empty list means, because it is a successful, empty result.
> > Follow-up: Why not use `.items[]?` or `(.items // [.])[]`?

> [!question] L6: Debug this script, where some rows come out shifted: `kubectl ... | jq -r '.items[] | [.name, .owner, .ip] | @tsv' | while IFS=$(printf '\t') read -r a b c`
> > [!success]- Answer
> > A missing `owner` becomes an empty field between two tabs.
> > Tab is IFS white space (XCU 2.6.5), so adjacent tabs are one delimiter and `ip` lands in `owner`.
> > Replace missing fields with a sentinel in jq (`.owner // "-"`), or choose a non-whitespace delimiter.
> > The loop also runs in a subshell in bash and dash, so variables set in it are lost.
> > Follow-up: Would `@csv` and `IFS=,` fix it?

> [!question] L7+: Design a safe way to turn every annotation `note` into a bash array or positional parameters, when values can contain quotes, newlines and `$(...)`.
> > [!success]- Answer
> > Use `@sh` and `eval`: `words=$(printf '%s\n' "$json" | jq -r '[.items[].metadata.annotations.note] | @sh') || exit 1; eval "set -- $words"`.
> > `@sh` single-quotes every string and turns `'` into `'\''`, so the evaluated words are exactly the data; `null` becomes the bare word `null`, so map nulls first, and an object is an error.
> > The alternative with no `eval` is `--raw-output0` into `xargs -0` or `read -d ''` (POSIX.1-2024), noting that BSD `xargs` dropped an empty element in the lab, against the standard's rule that every null byte delimits.
> > Test it with values `$(touch PWNED)` and `x; touch PWNED; y` and assert the file is absent.
> > Follow-up: What breaks if a value contains a NUL byte?

> [!question] L7+: Why does a CI job running `kubectl apply -f x && kubectl wait --for=condition=Ready pod -l app=x` fail intermittently with `no matching resources found`, and how do you fix it?
> > [!success]- Answer
> > `wait` lists the selector once the command starts, and if the pods are not created yet the visitor finds nothing, so it returns `errNoMatchingResources` (kubectl `wait.go`, `RunWaitContext`).
> > The Deployment controller creates the pods asynchronously after `apply` returns.
> > Wait on the owner with `kubectl rollout status deployment/x --timeout=...`, or use `--for=create` on a named object first.
> > Set `--timeout` explicitly because the default is 30 seconds, and keep the exit status, which is 1 on timeout.
> > Follow-up: What does `--timeout=-1` do?

> [!question] L7+: How can a CI log end up showing a Secret's base64 data after a failed `kubectl get secret ... -o jsonpath`, and how do you prevent it?
> > [!success]- Answer
> > With `--allow-missing-template-keys=false`, a missing key makes the jsonpath engine fail and print the template and the whole object it was given (measured with a client-side Secret).
> > CI captures stderr, so the base64 `data` lands in the log, where it is trivially decoded.
> > Leave the flag at its default for Secrets and test for the key with `jq -e '.data["k"]'`, which prints no object, or fetch only the key via a field-specific `-o jsonpath` with a following emptiness check.
> > Mask the decoded value in the CI system and never run with `set -x` around secret handling.
> > Follow-up: Which jq flag keeps a secret out of `ps` output, and what is its limit?

## Related

Prerequisites: [[Waiting-for-Dependencies]]

Next: [[Probes-and-Init-Containers]]

See also: [[17-Cloud-AI-Engineering/Volume_05_Kubernetes_and_Platform_Engineering/README|Kubernetes and Platform Engineering]]

## Further reading

- POSIX.1-2024 XCU 2.9.2, Pipelines (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the exit status table with and without `pipefail`.
- POSIX.1-2024 XCU 2.15, `set -e` (same page): the exceptions that make `set -e` miss pipelines and command substitutions.
- POSIX.1-2024 `read` and `xargs` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html): `read -d` and `xargs -0`.
- jq `src/main.c` (https://raw.githubusercontent.com/jqlang/jq/master/src/main.c): the exit-status enum and the per-input `ret` assignment.
- jq manual (https://jqlang.org/manual/): `--exit-status`, `@sh`, `@tsv`, `--arg` family, `//`, and number handling.
- jq `NEWS.md` (https://raw.githubusercontent.com/jqlang/jq/master/NEWS.md): when `--raw-output0`, decimal literals and the `-e` fixes landed, and the CVE list.
- kubectl `get.go` (https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/kubectl/pkg/cmd/get/get.go): `printGeneric`, chunking, and the `No resources found` path.
- kubectl `wait.go` (https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/kubectl/pkg/cmd/wait/wait.go): timeout semantics and `errNoMatchingResources`.
- client-go `jsonpath.go` (https://raw.githubusercontent.com/kubernetes/kubernetes/master/staging/src/k8s.io/client-go/util/jsonpath/jsonpath.go): space-joined results and missing-key behavior.
- Kubernetes API concepts (https://kubernetes.io/docs/reference/using-api/api-concepts/): `limit`, `continue`, and `410 Gone`.
- kubectl JSONPath reference (https://kubernetes.io/docs/reference/kubectl/jsonpath/): the template syntax and its limits.
