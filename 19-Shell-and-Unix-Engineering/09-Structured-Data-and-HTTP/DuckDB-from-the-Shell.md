---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/clients/cli/overview.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/clients/cli/arguments.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/clients/cli/output_formats.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/clients/cli/dot_commands.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/clients/cli/safe_mode.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/clients/cli/agent_mode.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/data/csv/overview.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/data/csv/auto_detection.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/data/json/overview.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/data/json/loading_json.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/data/parquet/overview.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/data/multiple_files/overview.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/sql/statements/copy.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/connect/concurrency.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/operations_manual/limits.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/operations_manual/securing_duckdb/overview.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/guides/performance/how_to_tune_workloads.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/guides/performance/environment.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/2.0/core_extensions/httpfs/overview.md"
  - "https://raw.githubusercontent.com/duckdb/duckdb/v2.0.1/tools/shell/shell.cpp"
  - "https://raw.githubusercontent.com/duckdb/duckdb/v2.0.1/tools/shell/shell_command_line_option.cpp"
  - "https://raw.githubusercontent.com/duckdb/duckdb/v2.0.1/tools/shell/shell_renderer.cpp"
  - "https://api.github.com/repos/duckdb/duckdb/git/ref/tags/v2.0.1"
  - "https://raw.githubusercontent.com/duckdb/duckdb/v1.4.0/tools/shell/shell_renderer.cpp"
  - "https://raw.githubusercontent.com/duckdb/duckdb/v1.3.2/tools/shell/shell_renderer.cpp"
  - "https://raw.githubusercontent.com/duckdb/duckdb/v2.0.0/tools/shell/shell_renderer.cpp"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=duckdb&resultsPerPage=40"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap10.html"
  - "https://raw.githubusercontent.com/duckdb/duckdb/v2.0.1/src/main/config.cpp"
  - "https://raw.githubusercontent.com/duckdb/duckdb/v2.0.1/src/common/cgroups.cpp"
  - "https://raw.githubusercontent.com/duckdb/duckdb-web/main/docs/1.5/data/csv/auto_detection.md"
  - "https://sqlite.org/changes.html"
---

# DuckDB from the Shell

> [!summary] Claim
> The `duckdb` command is an in-process analytical SQL engine behind a SQLite-derived shell, so a script that treats it as a text filter must pin the output mode and the agent-mode switch, declare column types instead of trusting the sniffer, pass values through the environment instead of string splicing, and check the exit status, which means different things on the stdin, `-f`, and `-c` paths.

Part of [Structured Data and HTTP](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: each `duckdb` process starts a whole engine, applies argv in order, reads statements from `-c`, `-f`, or stdin, scans files itself (`FROM 'x.csv'`, `read_csv('/dev/stdin')`, globs) with a vectorized multi-threaded reader, and prints through one output mode on stdout, with errors on stderr.
- Rule: write `duckdb -csv` or `-json` (or `-list` with explicit separators) and `-no-agent`, give `read_csv` explicit `columns`, pass values with `getenv()`, and read the exit status; for bulk work make one invocation do the whole job.
- Trap: with no mode flag a piped stdout still gets a box-drawing table, an agent variable such as `AI_AGENT` or `CLAUDECODE` silently switches the default to a Markdown table (v2.0), the sniffer samples 20,480 rows so a bad value later in the file passes `count(*)` and fails `max()`, and `.mode csv` ends rows with CRLF while `-csv` ends them with LF.
- Portability: the shell builds argv, environment, and pipelines, so the lab asserts the same DuckDB behavior across shells except for the `SIGPIPE` status encoding and `ksh93u+m` on Linux, whose `socketpair(2)` pipelines cannot be reopened via `/dev/stdin` or `/dev/stdout` (this note measured Homebrew v2.0.1 on macOS aarch64, and the docs report musl builds more than 5x slower on compute-heavy work).
- Not for: several processes writing one database file, untrusted SQL, a per-record loop that starts `duckdb` thousands of times, or data small enough that `awk`, [[Miller]], or [[jq-Language]] already finish in one pass.

## Mental model

```mermaid
flowchart LR
  sh["Shell<br/>argv, environment, stdin"] -->|"-c, -f, stdin,<br/>-init, ~/.duckdbrc"| cli["duckdb CLI<br/>tools/shell/shell.cpp"]
  cli -->|"dot-commands"| dot["CLI state<br/>.mode .output .read .shell"]
  cli -->|"SQL text"| eng["Engine<br/>parse, bind, plan,<br/>vectorized threads"]
  eng --> rd["Readers<br/>read_csv sniffer,<br/>read_json, read_parquet"]
  rd --> fs[("Files, globs,<br/>/dev/stdin, httpfs")]
  eng --> db[("Database file<br/>process lock, WAL")]
  eng -->|"rows"| rn["Renderer<br/>duckbox, csv, json,<br/>agent markdown"]
  rn -->|"stdout"| next["Next pipeline stage"]
  cli -->|"errors and notices"| err["stderr"]
  cli -->|"exit status 0, 1, or .exit N"| sh
```

The shell hands the CLI an argv, an environment, and a stdin; the CLI first decides whether it is in agent mode, then runs the init file, then walks argv in order, then (unless `-c` or `-s` ended the run) reads stdin.
Dot-commands change only CLI state, while SQL goes to the engine, which pulls bytes through the readers from files, globs, `/dev/stdin`, or a remote file system, or touches the single-file database under a process-wide lock.
The renderer turns result chunks into bytes for stdout in whichever mode is active, and everything that is not data (parse errors, the `-init` notice, the agent-mode banner) goes to stderr, with a status of 0, 1, or the number given to `.exit`.

## How it works

### Two programs under one name

DuckDB is an engine linked into a client, and the `duckdb` executable is that engine plus a shell derived from the SQLite CLI (docs `clients/cli/overview`, as of 2026-11).
The shell source is `tools/shell/` in the repository (the tag `v2.0.1` resolves to commit `8d78114e90a5`, and `duckdb -version` on the measured binary printed `v2.0.1 (Cyanoptera) 8d78114e90`).
Everything that begins with a dot is the shell, not SQL; SQL goes to the engine, which is why `.mode csv` and `COPY ... TO` are two separate CSV writers with different line endings and `NULL` rules.
Citations below are to `tools/shell/` at `v2.0.1` as fetched for this note.

### Startup: agent detection, init file, then argv in order

The shell calls `DetectAgentMode` before it renders anything (`shell.cpp`, `ShellState::DetectAgentMode`).
Precedence is: `-agent` or `-no-agent` on the command line, then `DUCKDB_AGENT_MODE` (`1`, `on`, `true`, `yes` or `0`, `off`, `false`, `no`; `auto` or empty leaves it to detection), then auto-detection.
Auto-detection is on only when no output-mode flag (`-csv`, `-json`, ...) was given, stdout is not a terminal, and one of these variables is set and non-empty: `AI_AGENT`, `AGENT`, `CLAUDECODE`, `CODEX_CI`, `CODEX_SANDBOX`, `CODEX_THREAD_ID`, `CURSOR_AGENT`, `GEMINI_CLI`, `COPILOT_AGENT`, `COPILOT_CLI`, `COPILOT_AGENT_SESSION_ID` (`shell.cpp`, `AGENT_ENVIRONMENT_MARKERS` and `DetectAgentEnvironment`).
Agent mode forces the Markdown renderer and caps output at 1000 rows, 10,000 bytes, and 500 characters per cell (`AGENT_MAX_ROWS`, `AGENT_MAX_BYTES`, `AGENT_MAX_CELL_WIDTH`), prints a one-line banner on stderr, and emits errors as JSON on stderr (docs `clients/cli/agent_mode`).
The lab shows the cheap contract: with `AI_AGENT` set and a pipe on stdout, `select 1 as a` prints the three lines `| a:INTEGER |`, `|---|`, `| 1 |`, and `-csv`, `-no-agent`, or `DUCKDB_AGENT_MODE=0` each turn it off.

Next the init file runs: `~/.duckdbrc` by default or the `-init FILE` argument, and `-no-init` skips it.
The init script always runs before any `-cmd`, `-c`, or `-s` regardless of where `-init` sits on the command line (docs `clients/cli/arguments`).
The `-- Loading resources from FILE` notice is written to stderr, wrapped in ANSI color escapes even when stderr is not a terminal; the lab proves the result goes to stdout and the notice to stderr.
The CLI also reads and writes `~/.duckdb_history` and the extension directory `~/.duckdb/extensions`, so a missing or read-only `HOME` breaks `INSTALL` and extension autoload (`Can't find the home directory`) but not a local `read_csv` (docs `clients/cli/overview`; lab).

Then argv is processed left to right, so `duckdb -csv -c 'SELECT 42 AS hello' -json -c 'SELECT 84 AS world'` prints CSV for the first query and JSON for the second (docs `clients/cli/arguments`).
The first non-option argument is the database path (`:memory:` or none gives a transient in-memory database).
After argv, stdin is read unless `-c` or `-s` ran (`RunCommand<true>` clears `readStdin`) or `-no-stdin` was given; `-cmd` runs a command and still reads stdin (lab: `-c` leaves piped stdin unread, `-cmd` does not).

### Three input paths, three error policies

`GetBailOnError(InputMode)` returns the explicit `.bail` setting if there is one, and otherwise bails only for `InputMode::FILE` and `InputMode::DUCKDB_RC` (`shell.cpp`, `ShellState::GetBailOnError`).
Stdin is read in `InputMode::STANDARD` (`shell.cpp`, the `ProcessInput(InputMode::STANDARD)` calls in `main`), so a failing statement is reported and the script keeps going, and the process still exits 1 at the end.
`-f FILE` and `.read FILE` are `FILE` mode and stop at the first failing statement, and `-c` and `-s` always bail unless `.bail` was set explicitly (`shell_command_line_option.cpp`, `RunCommand`: "Always bail if -c or -s fail").
Within one `-c` string of several statements, the statements before the failing one run and print, the ones after do not, and a later `-c` is skipped.
The lab asserts exactly this matrix on `select 1 as a; selec 2; select 3 as c`: stdin prints `a`, `1`, `c`, `3`; `-bail`, `-f`, `.read`, and `-c` print only `a`, `1`; every one of them exits 1.
The exit status is a simple 0, 1, or the number passed to `.exit` (lab: `.exit 3` gives 3); POSIX.1-2024 XCU 2.8.2 requires the shell to assign a status greater than 128 to a command terminated by a signal, which is what you see when the reader of your pipe goes away.

A failing query can still have written to stdout.
In CSV mode the header is emitted before the first chunk is converted, so `max(v)` over a file with a late bad value printed `m` and then failed with status 1; the lab asserts the header line followed by status 1 for both the file and stdin case.
Do not treat "stdout is non-empty" as success.

### Output rendering

The default mode is `duckbox`, an ASCII-art box with types in the header and `NULL` shown as `NULL`, and it is chosen even when stdout is a pipe, which is the opposite of `sqlite3` 3.53.0 and later, where only interactive sessions get Unicode boxes and batch sessions keep the legacy list format (sqlite.org release notes for 3.53.0; docs `clients/cli/output_formats`; lab: a piped `select 1 as a, null as b` begins with the bytes `e2 94 8c`, U+250C).
Machine-readable modes are `csv`, `json`, `jsonlines`, `list`, `tabs`, `markdown`, `html`, `quote`, `line`, `ascii`, `insert`, `tcl`, and `latex`, and `-tabs`, `-tcl`, `-insert`, and `-latex` exist only as `.mode` (the option table in `shell_command_line_option.cpp` at v2.0.1 has no such flags, and the measured binary rejected `-tabs` with `Unrecognized option`).
Four details decide whether the bytes round-trip.

CSV line endings differ by how you selected the mode.
The `-csv` flag runs `ToggleCSVMode`, which sets only the column separator, so rows end with LF (`shell_command_line_option.cpp`, `ToggleCSVMode`).
`.mode csv`, whether typed, sent through `-cmd`, or put in the init file, goes through `SetOutputMode`, which sets `rowSeparator = SEP_CrLf` (`shell.cpp`, `ShellState::SetOutputMode`, the `csv` branch).
The lab measures `610a310a` for `-csv` and `610d0a310d0a` for `-cmd '.mode csv'`, and an init file containing `.mode csv` yields CRLF output.

`NULL` is lossy in shell CSV.
`-csv` prints SQL `NULL` as the four letters `NULL`, which is indistinguishable from the string, and an empty string prints as an empty field; `-nullvalue ''` makes `NULL` empty and then the two collide.
`COPY (...) TO '/dev/stdout' (FORMAT csv, HEADER)` writes `NULL` as an empty field and an empty string as `""`, so it is the lossless route (lab: `1,NULL,` versus `1,,""`).

`-json` and `-jsonlines` are typed by the DuckDB type, not by the look of the value.
A `DOUBLE` is a JSON number, but a `DECIMAL` (the type of the literal `1.5`), a `HUGEINT`, and a `DATE` are JSON strings: the lab prints `{"f":"1.5","g":1.5,"h":"12345678901234567890123","i":"2024-01-02","c":null}`.
A consumer that does arithmetic on `.f` in [[jq-Language]] gets a string error, so cast in SQL (`f::double`) before printing.

Delimited modes do not quote.
`list` and `tabs` print an embedded newline raw, so one row becomes several lines (lab: `d`, `l1`, `l2`), and `csv` quotes it (`"l1` newline `l2"`).
For a framing that cannot collide with text, use `-list` with explicit separators built by `printf` (`us=$(printf '\037')`, `rs=$(printf '\036')`), which the lab shows as `611f621e311f321e`.
`-ascii` is documented as "columns/rows delimited by 0x1F and 0x1E" and `.show` reports `colseparator: "\037"`, but on the measured v2.0.1 build the output used newlines for both: `ModeAsciiRenderer` sets `col_sep = "\n"` and `row_sep = "\n"` in its constructor (`shell_renderer.cpp`, `ModeAsciiRenderer`), so use explicit `-list -separator ... -newline ...` instead (re-measured on v2.0.1: `od -c` of `duckdb -ascii` output showed only newline separators, never `0x1F` or `0x1E`; the same two assignments are in `shell_renderer.cpp` at v1.3.2, v1.4.0, v2.0.0, and v2.0.1, so the behavior is not new in 2.0).

### Reading files: replacement scans, the sniffer, and why `count(*)` lies

`FROM 'x.csv'` and `FROM 'x.parquet'` are replacement scans by extension; `read_csv`, `read_json`, `read_ndjson`, and `read_parquet` are the explicit forms that take options.
Paths and globs (`*`, `**`, `?`, `[abc]`) are expanded by DuckDB, not by your shell, because they sit inside a quoted SQL string; a pattern that matches nothing is an error, and `FROM 'g/*.nope'` printed `Catalog Error: Table with name g/*.nope does not exist!` with status 1 (docs `data/multiple_files/overview`; lab).
A virtual `filename` column is available since 1.3.0 (docs `data/csv/overview`), and mismatched schemas across a glob are an error with `union_by_name = true` as the fix (lab: `Schema mismatch between globbed files`).
The sniffer reads `files_to_sniff` files (default 10) when a glob has many (docs `data/csv/overview`).

For CSV, auto-detection runs when `auto_detect` is true, and an explicit option does not turn it off, it only fixes that one property (docs `data/csv/overview`).
The sniffer tries delimiters `,`, `|`, `;`, tab, quotes `"` and `'`, and escapes `"`, `'`, `\`, and picks the dialect with a consistent column count and the most columns (docs `data/csv/auto_detection`).
Then it types each column over a sample of `sample_size` rows, 20,480 by default, with this candidate order: NULL, BOOLEAN, TIME, DATE, TIMESTAMP, TIMESTAMPTZ, BIGINT, HUGEINT, BIGNUM, DOUBLE, VARCHAR (docs `data/csv/auto_detection`).
On a regular file the sampler jumps to several places; on a file it cannot seek in, such as a `.gz` or stdin, it samples only the beginning (docs `data/csv/auto_detection`).
Header detection compares the first row's types with the rest and, when every column is VARCHAR, assumes there is a header.

Three consequences are measured by the lab.
A column of zero-padded numbers (`00501`, `02134`) is sniffed as VARCHAR, so the usual leading-zero loss does not happen by default, but forcing `columns = {'zip': 'INTEGER', ...}` silently produces `501` and `2134`.
A file of 30,000 integers followed by the word `oops` sniffs as BIGINT; `select count(*)` returns 30001 and exits 0 because the column is never converted (projection pushdown), while `select max(v)` fails with `Conversion Error: ... Could not convert string "oops" to 'BIGINT'` and the message lists `sample_size=-1`, an explicit `types`, and `nullstr` as the fixes.
The same failure occurs through `read_csv('/dev/stdin')`, and `sample_size = -1` makes the column VARCHAR.
The parser rejects a line longer than `max_line_size`, 2,000,000 bytes by default, with `Maximum line size of 2000000 bytes exceeded` and prints the whole offending line in the message (lab: a 3,000,000-byte line).

`sniff_csv('file')` runs the sniffer alone and returns a `Prompt` column holding a ready `read_csv(..., auto_detect=false, ...)` call, so the idiom for a recurring feed is to sniff once, then paste the explicit call into the script (docs `data/csv/auto_detection`).
`ignore_errors`, `store_rejects` (tables `reject_scans` and `reject_errors`), `null_padding`, and `strict_mode` are the recovery switches (docs `data/csv/overview`); each trades a loud failure for a silent change, so log the reject table when you use them.
Sibling notes cover CSV dialect itself ([[CSV-Quoting-and-Edge-Cases]]) and the field-oriented alternatives ([[Miller]], [[xsv-and-qsv]]).

### JSON: schema inference over a sample, then unnest

`read_json` infers a schema from `sample_size` objects (20,480) and `maximum_sample_files` (32), reads files up to `maximum_object_size` (16,777,216 bytes) per object, and accepts four layouts through `format`: `auto`, `unstructured`, `newline_delimited`, and `array` (docs `data/json/loading_json`).
A struct with more than 200 fields (`map_inference_threshold`) is inferred as a MAP, and fields that appear in fewer than 10 percent of sampled objects (`field_appearance_threshold` 0.1) push the type toward MAP as well.
A response body on stdin works like a file: `read_json('/dev/stdin')` plus `unnest(items)` turns a paginated API body into rows, and a JSON `null` owner becomes SQL `NULL` (lab: `1,ann,2`, `2,bob,0`, `3,NULL,1`).
This is where DuckDB replaces `jq` pipelines that flatten arrays, at the cost of a typed schema; see [[jq-Paths-and-Updates]] for the path-oriented side and [[curl-in-Depth]] for how the body got there.

Four behaviors differ from `jq`.
A duplicate key in an object is an error (`Object {"a":1,"a":2} has duplicate key "a"`), where `jq` keeps the last.
An integer too large for BIGINT is inferred as HUGEINT (measured: `12345678901234567890` gave `HUGEINT`), and a column that is only `null` is typed `"NULL"`.
With `format = 'newline_delimited'`, `ignore_errors = true` keeps a row of NULLs in place of each malformed line, so `count(*)` stays 3 for a three-line file with one bad line while `count(a)` is 2 (lab); without it the run fails with `Malformed JSON ... in line 3`.
JSON path extraction with `->` and `->>` is 0-based for JSON arrays but DuckDB `LIST` and `ARRAY` are 1-based (docs `data/json/overview`).

### stdin, stdout, and file descriptors

The docs' idiom for pipes is `read_csv('/dev/stdin')` and `COPY ... TO '/dev/stdout'` (docs `clients/cli/overview`); POSIX.1-2024 XBD 10.1 requires only `/dev/console`, `/dev/null`, and `/dev/tty`, so `/dev/stdin` and `/dev/fd/N` are a Linux, macOS, and BSD convention, not a portable one.
On Linux `/dev/stdin` and `/dev/stdout` resolve through `/proc/self/fd/0` and `/proc/self/fd/1`, and the kernel refuses `open(2)` on a `/proc/self/fd/N` link when the descriptor is a socket (`ENXIO`, or `EEXIST` under `O_CREAT`); because `ksh93u+m` 1.0.10 builds shell pipelines with `socketpair(2)` instead of `pipe(2)`, `read_csv('/dev/stdin')` and `COPY ... TO '/dev/stdout'` fail on a `ksh93u+m` `|` pipeline on Linux while succeeding on a real `pipe(2)` stream or a redirected file.
What matters once the path opens is whether the descriptor is seekable.
A pipe is read once: a self-join of `/dev/stdin` after `cat file |` returned 0 rows with status 0, while the same query with `< file` returned 4, because each scan reopened and re-read the regular file (lab: `0` versus `4`).
Parquet needs the footer first, so `cat p.parquet | duckdb -c "select * from read_parquet('/dev/stdin')"` fails with `Reading parquet files from a FIFO stream is not supported`, but `read_parquet('/dev/stdin') < p.parquet` and `read_csv('/dev/fd/3')` with `3< file` work (lab).
Writing is easier: `COPY (...) TO '/dev/stdout' (FORMAT parquet)` emits a file starting with `PAR1`, and `USE_TMP_FILE` is `auto`, which writes `target.tmp` only when the target file already exists, so a device or an absent path is written directly (docs `sql/statements/copy`).
A process substitution path works when it is passed as an argument: on the measured macOS build, `read_csv('/dev/fd/63')` from bash 3.2 `<(cat file)` and `read_csv('/dev/fd/11')` from zsh both returned the row count (one-off probe, not in the lab), though it is still a pipe and so read once; the same path saved in an assignment (`p=<(cat file)`) is closed before `duckdb` runs and fails with `No files found that match the pattern "/dev/fd/63"`.

### The database file and locks

A persistent database is one file plus a `.wal`, opened with a process-wide lock, and a clean exit checkpoints and removes the WAL (docs `clients/cli/overview`, `connect/concurrency`).
The concurrency model is one read-write process or many read-only processes (`access_mode = READ_ONLY`), with MVCC and optimistic concurrency inside the single writer process; writing from several processes needs the Quack client-server protocol (first released in 1.5.3 and polished in 2.0) or the DuckLake format with a PostgreSQL catalog (docs `connect/concurrency`, as of 2026-11; neither was run here).
The lab shows the lock from two sides: while a writer holds the file, a second writer and even a `-readonly` open fail with `IO Error: Could not set lock on file ...: Conflicting lock is held in .../duckdb (PID n) by user u`; while a read-only holder is alive, a second read-only open succeeds and a writer is refused.
A mistyped database name creates a real file (12,288 bytes after `select 1`, measured), not a zero-byte one as in `sqlite3` (see [[sqlite3-from-the-Shell]]), and `-readonly` on a missing path fails with `database does not exist` and creates nothing.
Do not put a read-write database on NFS or SMB (docs `guides/performance/environment`).

### Resources: threads, memory, spill

By default DuckDB uses all cores (12 on the measured machine) and a `memory_limit` of 80 percent of RAM, which applies to the buffer manager only; larger-than-memory sorts, joins, aggregates, and windows spill to a temp directory capped at 90 percent of free disk (docs `operations_manual/limits`, `guides/performance/environment`).
The docs give 125 MB per thread as a floor and 1 to 4 GB per thread as a target, and say Linux musl builds are more than 5x slower on compute-heavy work (docs `guides/performance/environment`), which matters on Alpine.
For imports and exports larger than memory, `SET preserve_insertion_order = false` lowers memory use (docs `guides/performance/how_to_tune_workloads`).
On Linux the defaults already honor the container: `threads` takes `SLURM_CPUS_ON_NODE` or the cgroup CPU quota (`cpu.max`, or `cpu.cfs_quota_us` on cgroup v1), and the memory base is the smaller of physical RAM and the cgroup `memory.max` (or `memory.limit_in_bytes`) (`src/main/config.cpp`, `DBConfig::GetSystemMaxThreads` and `DBConfig::GetSystemAvailableMemory`, and `src/common/cgroups.cpp` at v2.0.1).
Still set `threads` and `memory_limit` explicitly in CI, because a container started without a CPU or memory limit sees the whole host, and macOS and other non-Linux builds have no cgroup detection at all.

### Passing values from the shell

There is no `$1` binding on the command line, so the choices are: the environment (`getenv('V')`, available only in the CLI and disabled by `-safe` and by `enable_external_access = false`), `SET VARIABLE` with `getvariable()`, or writing the SQL to a file with a quoted here-document and passing data as a file.
`getenv` results are values, not SQL text: the lab shows the value `x' union select 'owned` splices into a query as a second row, and the same value read through `getenv('V')` matches nothing.
`read_csv(getenv('F'))` works, so a file name can travel the same way, as `typed_report.sh` below does.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| CSV sniffer sample | 20,480 rows (`sample_size`); `-1` reads the whole file | docs `data/csv/auto_detection`, as of 2026-11 |
| CSV files sniffed for a glob | 10 (`files_to_sniff`); `-1` for all | docs `data/csv/overview`, as of 2026-11 |
| CSV `max_line_size` | 2,000,000 bytes | docs `data/csv/overview`; lab asserts the error text |
| JSON sample and object size | 20,480 objects, 32 files, 16,777,216 bytes per object | docs `data/json/loading_json`, as of 2026-11 |
| Agent-mode caps | 1000 rows, 10,000 bytes, 500 characters per cell | `shell.cpp` `AGENT_MAX_ROWS`, `AGENT_MAX_BYTES`, `AGENT_MAX_CELL_WIDTH` at v2.0.1 |
| Default memory limit | 80 percent of RAM (buffer manager only); 28.7 GiB reported on the 36 GiB (`hw.memsize` 38,654,705,664 bytes) measured host | docs `operations_manual/limits`; `current_setting('memory_limit')` here |
| Temp directory cap | 90 percent of free disk | docs `operations_manual/limits`, as of 2026-11 |
| Memory per thread | floor 125 MB, target 1 to 4 GB | docs `guides/performance/environment`, as of 2026-11 |
| Row group size | 122,880 rows; a query needs k times that many rows to use k threads | docs `guides/performance/how_to_tune_workloads`, as of 2026-11 |
| String and BLOB size | 4 GB each | docs `operations_manual/limits`, as of 2026-11 |
| Process start, `select 1`, 20 runs | `duckdb` 0.599 s (30 ms each); `sqlite3` 0.142 s (7 ms each) | measured here once, macOS aarch64, v2.0.1 and Apple `sqlite3`, not repeated |
| Group-by over 3,000,000 rows (46,257,850 bytes) | `duckdb` on a file 0.097 s wall; `duckdb` from `cat` 0.254 s; `awk` (one true awk 20200816) 2.259 s; `sqlite3` import plus query 3.703 s | measured here once on 12 threads; same top-3 keys from all four; not repeated, expect variance |
| Reader hung up after one row of 100,000,000 | `duckdb` exits on `SIGPIPE` in 0.037 s | measured here once; lab asserts the exact status per shell family (141 for bash, dash, zsh, mksh, posh, BusyBox ash; 269 for ksh93; 397 for yash) |
| Database file after `create table t as select 1` | 274,432 bytes | measured here, v2.0.1 |
| Empty database created by `select 1` | 12,288 bytes | measured here, v2.0.1; lab asserts only that it is non-empty |
| Exit statuses | 0, 1, or the `.exit` argument; 141 when killed by `SIGPIPE` under bash, dash, zsh, mksh, posh, BusyBox ash, and 269 or 397 under ksh93 or yash, which encode a signal death as 256 + 13 or 384 + 13 | `shell.cpp`; lab |
| musl versus glibc builds | musl more than 5x slower on compute-heavy work | docs `guides/performance/environment`, as of 2026-11 |

The three timings are single runs on one machine and show an order of magnitude, not a benchmark; the speed gap comes from the engine reading the file in parallel without a per-row interpreter, and it shrinks on small inputs where the 30 ms process start dominates.

## Portability

The shell never changes what `duckdb` does; it changes how argv, the environment, and the pipeline reach it.
The lab was run once, under macOS `/bin/bash` 3.2.57 as `LAB_SHELL=bash`, with Homebrew DuckDB v2.0.1 (aarch64) on 2026-11-28: 33 of 33 tests passed, and ShellCheck with `quote-safe-variables` and `check-extra-masked-returns` was clean.
Apart from the `SIGPIPE` test, probed in the Debian and Alpine images as noted per row, every other column is the matrix's job.

| Environment | What the lab asserts | Status |
|---|---|---|
| POSIX sh | quoted here-document and `printf` octal escapes only; `/dev/stdin` and `/dev/fd/N` are not in POSIX.1-2024 XBD 10.1 | scripts use portable constructs only |
| macOS bash 3.2 | all 33 tests, including the `SIGPIPE` arm (status 141) | passed 2026-11-28 |
| bash 5.3 | same tests | passed in the Alpine image (bash 3.2, 4.4, 5.1, 5.2, 5.3) and on the macOS host (5.3.15), 2026-12-06 |
| zsh native and `--emulate sh` | same tests; `SIGPIPE` arm expects 141 (a one-off probe under native zsh in the Debian image, with the Linux v2.0.1 build, printed 141) | passed in both images and on the macOS host, 2026-12-06 |
| dash | same tests; no `$'...'` in 0.5.12, so the lab builds `0x1F` and `0x1E` with `printf` (shell matrix) | passed in both images and on the macOS host (Homebrew dash 0.5.13.6), 2026-12-06 |
| ksh93 | `SIGPIPE` arm asserts 269 (256 + 13), polling for the status file because ksh93 does not wait for the left side of a pipeline; on Linux, `ksh93u+m` 1.0.10 joins `\|` stages with `socketpair(2)`, so `open(2)` on `/dev/stdin` and `/dev/stdout` fails on a `\|` pipeline and the lab asserts both that error and the `pipe(2)` equivalent | passed on macOS (`ksh93u+` 2012) and in the Debian image (`ksh93u+m` 1.0.10), 2026-12-06 |
| mksh, yash, posh, BusyBox ash | same tests; `SIGPIPE` arm asserts 141 for mksh, posh, and BusyBox ash and 397 for yash (384 + 13, probed on Alpine; yash is not in the Debian image); posh does not treat `export` as a declaration utility, so `typed_report.sh` assigns and exports on separate lines; yash `<(cmd)` is process redirection, not substitution (shell matrix) | passed in the images that carry each shell, 2026-12-06 |
| GNU, BSD and macOS, BusyBox, uutils utilities | payloads use `awk -v`, `printf`, `head -c`, `od -An -tx1`, `tr -d`, `grep -c`; the shell under test never changes which `awk` or `od` runs, so utility differences (mawk, one true awk, BusyBox awk) are matrix findings | passed with GNU and BusyBox userlands in the images, macOS utilities on the host, and the Ubuntu 24.04 CI replica, 2026-12-06 |
| `duckdb` binary | Homebrew v2.0.1 on macOS aarch64 and the v2.0.1 builds in the matrix images (glibc on Debian, musl on Alpine) and the Ubuntu replica for the full lab; the process substitution probe is a single-build observation | other builds untested |

Version differences you should expect: agent mode, `-serve`, `-connect`, `.manual`, `.history`, and the pretty-printing `.schema` are marked new in 2.0 in the docs, and `BIGNUM` joined the CSV type candidates in 2.0 (it is absent from the 1.5 candidate table), so a script written against 1.x output can change behavior on upgrade (docs `clients/cli/agent_mode`, `clients/cli/arguments`, `clients/cli/dot_commands`, and `data/csv/auto_detection` for 2.0 and 1.5).
Pin the version in CI and re-run the lab when it moves.

## Worked example

The [lab](../labs/09-duckdb-from-the-shell/) has four small scripts and one `.bats` file with 33 tests that run only through `run_lab` and `run_lab_c`.
The script a pipeline would actually call is `typed_report.sh`, shown here byte for byte:

```sh
#!/bin/sh
# typed_report.sh FILE: print the three most frequent keys of a CSV with columns id,key,val.
# The path travels in the environment and the types are declared, so no shell value is spliced
# into SQL and a late bad value fails the run instead of silently changing a column type.
set -eu
[ "$#" -eq 1 ] || {
  echo "usage: typed_report.sh FILE" >&2
  exit 2
}
# Pin the format: agent mode would replace -csv rendering when an agent variable is set.
DUCKDB_AGENT_MODE=0
export DUCKDB_AGENT_MODE
DUCK_FILE=$1
export DUCK_FILE
exec "${DUCKDB:-duckdb}" -csv -c "
  SELECT key, count(*) AS n, sum(val) AS s
  FROM read_csv(getenv('DUCK_FILE'), header = true,
                columns = {'id': 'BIGINT', 'key': 'VARCHAR', 'val': 'BIGINT'})
  GROUP BY key ORDER BY n DESC, key LIMIT 3"
```

The test that runs it builds a 20-row file (`i` from 1 to 20, `key` is `k` plus `i % 5`, `val` is `i % 7`) and then a file with a bad value, simplified excerpt:

```bash
printf "id,key,val\n" >r.csv
# ... 20 data rows appended in a loop ...
"$2" r.csv
printf "id,key,val\n1,a,2\n2,b,x\n" >bad.csv
"$2" bad.csv 2>err.txt
echo "bad_rc=$?"
grep -c "Could not convert string \"x\" to .BIGINT." err.txt
```

The asserted output, which is what the lab printed under bash 3.2.57:

```text
key,n,s
k0,4,15
k1,4,13
k2,4,10
key,n,s
bad_rc=1
1
```

The first four lines are the report; the fifth line is the header that the failing run printed before the `Conversion Error` went to stderr; `bad_rc=1` and the single matching line show that the status and message are the failure signal, not stdout.
The same file also asserts the other claims in this note, for example (simplified excerpt) the three input paths and their exit statuses:

```bash
# select 1 as a;  selec 2;  select 3 as c;
duckdb -csv <s.sql   # a 1 c 3, exit 1: stdin keeps going
duckdb -csv -f s.sql # a 1,     exit 1: -f stops
```

Run it with `bats labs/09-duckdb-from-the-shell/duckdb_from_the_shell.bats` (set `LAB_SHELL` to test another shell and `DUCKDB` to test another binary); the suite takes about a minute because two tests hold a database lock for several seconds.

## Pitfalls

> [!warning] Agent mode rewrites your output
> Trigger: a script run from an AI coding tool, a CI step, or a wrapper that exports `AI_AGENT`, `AGENT`, `CLAUDECODE`, `CODEX_*`, `CURSOR_AGENT`, `GEMINI_CLI`, or `COPILOT_*`, with stdout piped and no output-mode flag.
> Symptom: output is a Markdown table with `a:INTEGER` headers, capped at 1000 rows, 10,000 bytes, and 500 characters per cell, and the first stderr line says `duckdb agent mode on: AI_AGENT is set`.
> This was observed while writing this note: `duckdb -c 'select 1'` in a Claude Code shell printed the Markdown form until `DUCKDB_AGENT_MODE=0` was exported.
> Fix: always pass `-csv`, `-json`, or `-list`, and export `DUCKDB_AGENT_MODE=0` in scripts that parse output (flags beat the variable, the variable beats detection).

> [!warning] A piped stdout still gets a box table
> Trigger: `duckdb -c 'select ...' | awk ...` with no mode flag.
> Symptom: the first bytes are `e2 94 8c` (a box corner), columns are padded with spaces and types appear under the header, and `awk -F,` finds one field.
> Fix: name the mode every time; if a user's `~/.duckdbrc` might set one, add `-no-init`.

> [!warning] `.mode csv` is CRLF and `-csv` is LF
> Trigger: setting the mode through `-cmd '.mode csv'`, an init file, or a here-document of dot-commands.
> Symptom: every row ends in `0d 0a`, and a consumer comparing bytes, or a last field matched with `$`, sees a stray carriage return.
> Fix: use the `-csv` flag, or `tr -d '\r'`, or write through `COPY ... TO '/dev/stdout' (FORMAT csv)`, which ends rows with LF (measured `COPY` output had no CR).

> [!warning] CSV `NULL` and JSON decimals
> Trigger: `-csv` over a nullable column, or `-json` over `DECIMAL`, `HUGEINT`, or `DATE`.
> Symptom: `NULL` appears as the text `NULL`, and `1.5` appears as `"1.5"` in JSON, so `jq '.f + 1'` fails.
> Fix: use `COPY ... TO '/dev/stdout'` for CSV that must distinguish empty from `NULL`, and cast to `DOUBLE` or `VARCHAR` deliberately in SQL before `-json`.

> [!warning] The sniffer sees 20,480 rows and `count(*)` hides the rest
> Trigger: a numeric column with a text value after row 20,480, or an `ID` column with leading zeros that someone forced to `INTEGER`.
> Symptom: row counts are right and exit 0, while `max()` or `sum()` fails with `Conversion Error ... Could not convert string "oops" to 'BIGINT'` and has already printed its header; with forced `INTEGER`, `00501` becomes `501` without any error.
> Fix: declare `columns = {...}` for any file you do not own, validate with a cheap full-column aggregate in CI, or set `sample_size = -1` and accept the extra pass.

> [!warning] stdin is consumed once, and Parquet needs a seekable file
> Trigger: `cat f | duckdb -c "... read_csv('/dev/stdin') a JOIN read_csv('/dev/stdin') b"`, or piping Parquet.
> Symptom: the second scan returns 0 rows and exit 0; Parquet from a pipe fails with `Reading parquet files from a FIFO stream is not supported`.
> Fix: write the stream to a file under a private temp directory first (see [[curl-in-Depth]] for `--output`), or read it into a table once with `CREATE TABLE t AS SELECT * FROM read_csv('/dev/stdin')` and query the table; redirect a regular file with `<` when you want re-reads.

> [!warning] `ignore_errors` keeps a NULL row
> Trigger: `read_ndjson('/dev/stdin', ignore_errors = true)` over a stream with a truncated line.
> Symptom: `count(*)` includes the bad line as an all-NULL row, so totals and averages shift and nothing is logged.
> Fix: do not use it for counting; count with `count(a)`, route bad lines to a reject path, or fix the source (a partial last line is the usual cause when a producer is killed; see [[jq-Streaming-Large-Inputs]]).

> [!warning] Exit status differs by input path
> Trigger: moving a working `duckdb < script.sql` into `-f script.sql` or the other way, or relying on `set -e` around a here-document.
> Symptom: stdin runs every statement and reports only at the end, `-f` stops at the first failure, and in both cases earlier statements already committed in autocommit mode.
> Fix: pick `-f` or `-bail` for scripts, wrap multi-statement work in `BEGIN; ... COMMIT;`, and check the status explicitly.

> [!warning] Lock conflicts and the "reader" that cannot read
> Trigger: a long-lived `duckdb db` session, a scheduled job, and a `-readonly` query against the same file.
> Symptom: `IO Error: Could not set lock on file ... Conflicting lock is held in .../duckdb (PID n)`, which also blocks the `-readonly` open while a writer is alive.
> Fix: one writer process, queries through it or through exported Parquet; see the docs on Quack and DuckLake for multi-writer designs, and never put the file on NFS or SMB.

> [!warning] Shell values spliced into SQL
> Trigger: `duckdb -c "select ... where name = '$NAME'"`.
> Symptom: a value like `x' union select 'owned` adds a row (the lab prints `owned`); with file functions available the same hole reads files, which is the shape of CVE-2024-5827 (Vanna) and CVE-2026-77371 (Redash, where a DuckDB data source left `enable_external_access` on).
> Fix: pass values through `getenv()`, build the SQL from a quoted here-document, and run untrusted input only inside a sandbox.

> [!warning] One process per record
> Trigger: `while read f; do duckdb -c "select count(*) from '$f'"; done`.
> Symptom: 30 ms of startup per call (versus 7 ms for `sqlite3`), a box-drawing output stream, and an injection hole in `$f`.
> Fix: one invocation with a glob and the `filename` column: `duckdb -csv -c "select filename, count(*) from read_csv('logs/*.csv') group by 1"`.

> [!warning] A missing HOME fails extension autoload
> Trigger: a container or `env -i` run with no writable home that reads an `https://` path or a first-use extension.
> Symptom: `Extension Autoloading Error` or `IO Error: Can't find the home directory at ...`; local `read_csv` still works.
> Fix: export `HOME` to a writable directory or `SET home_directory`, preinstall extensions, and decide whether autoload is acceptable (see Security).

> [!warning] `-ascii` does not use the ASCII separators on v2.0.1
> Trigger: relying on `-ascii` for `0x1F` and `0x1E` framing because the docs and `.show` say so.
> Symptom: columns and rows are both separated by a newline, so the stream is ambiguous.
> Fix: use `-list -separator "$us" -newline "$rs"` with `printf`-built bytes, and re-test when you upgrade.

## Security and robustness

DuckDB runs SQL with the full privileges of the calling user, and the docs say to treat SQL "like code in Bash or Python" (docs `operations_manual/securing_duckdb/overview`, as of 2026-11).
A SQL string is therefore a program: `read_csv('/etc/passwd', sep=':')`, `read_text`, `COPY ... TO 'file'`, `INSTALL`, and `.shell` are all reachable, and the settings below are defense in depth, not a sandbox.

- `-safe` (or `.safe_mode`) disables `.cd`, `.excel`, `.import`, `.log`, `.once`, `.open`, `.output`, `.read`, `.sh`, `.system`, `getenv`, and sets `enable_external_access` to false, and cannot be turned off in the session (docs `clients/cli/safe_mode`); the lab shows `read_csv` refused with `file system operations are disabled by configuration`, `.shell` refused with status 1, and `getenv is disabled through configuration`, while a plain run executes `.shell touch marker`.
- Order matters and some settings lock themselves: `allowed_directories` and `allowed_paths` cannot change once `enable_external_access` is false, a disabled `LocalFileSystem` cannot be re-enabled and blocks later `LOAD`, so load `httpfs` first; finish with `SET lock_configuration = true`, optionally with `allowed_configs` for `memory_limit` and `threads` (docs `operations_manual/securing_duckdb/overview`).
- Extensions run with the process's privileges; `SET autoload_known_extensions = false`, `SET autoinstall_known_extensions = false`, and `SET allow_community_extensions = false` close the install path.
- Persistent secrets are stored unencrypted with mode 600 under `~/.duckdb/stored_secrets`, and `duckdb -serve` stores its token in a persistent `quack` secret (docs `operations_manual/securing_duckdb/overview`).
- Limit resources with `threads`, `memory_limit`, `max_temp_directory_size`, and `max_execution_time`; never run as root.
- Records worth knowing (NVD, as of 2026-11): CVE-2024-41672, `sniff_csv` read files even with `enable_external_access=false` in versions up to 1.0.0, with the fix (commit `c9b7c98aa0e1`) expected in 1.1.0 per the NVD record; CVE-2025-64429, weaknesses in the block encryption added in 1.4.0, fixed in 1.4.2; CVE-2025-59037, the compromised npm packages `duckdb@1.3.3` and three others on 2025-09-08; CVE-2026-58139, the AWS extension's `load_aws_credentials` bypassing `allow_unredacted_secrets=false`; CVE-2026-77371, Redash's DuckDB runner leaving `enable_external_access` at true; and CVE-2026-138027, an MCP server that exposed unsandboxed DuckDB SQL through a tool annotated read-only.
  The pattern is the same each time: a component that exposes "just a query" to a less-trusted party also exposes the file system, the network, and the secrets.
- A driving agent is the same trust boundary: if an LLM or a prompt-injectable log can choose the SQL, run the CLI with `-safe`, an empty `HOME` containing only what it needs, and a container, and prefer read-only credentials.

Robustness checklist for a script: pin the mode and agent switch, declare types, check the status and stderr, bound the run with `SET max_execution_time` or a `timeout`, write outputs to a temp name and rename on success (the `COPY` temp-file rule only protects an existing target), and keep inputs in a private directory.

## The principal's view

The decision is not "SQL or shell"; it is where the data's types and the failure semantics should live.
A line-oriented pipeline has no types and fails by emitting plausible garbage; `duckdb` gives you types, joins, windows, and multi-core scans, and fails by exiting 1 with a message, provided you declared the types and read the status.
Use it when the input is a few hundred MB to hundreds of GB of CSV, JSON, or Parquet, the job is an aggregate, join, or reshape, and the answer fits on stdout or in one output file; the three-million-row measurement shows the order of magnitude, and the cost is a 30 ms start and a heavy dependency.
Keep `awk`, [[Miller]], or [[jq-Language]] for small, single-pass, record-streaming work where startup and a typed schema are overhead, and [[xsv-and-qsv]] when you need fast field-level CSV operations without SQL.

Trade-offs to state aloud: the sniffer is convenient and wrong at the edges, so production reads declare `columns`; the CLI is a human tool whose default output changes with the terminal, the environment, and the version, so every flag that fixes behavior goes in the script; the single-file database has one writer process, so a shared analytical store needs Parquet plus atomic rename, DuckLake, or Quack rather than hope.
When the pipeline needs retries, parameter binding, structured logging, or unit tests, stop writing `duckdb -c` in shell and use a client library with real parameters (see [[When-to-Stop-Using-Text-Tools]]), and when the same file is written by many hosts or must be queried with sub-millisecond latency, use a server database.
For API-shaped work, pagination, and database access patterns in services, the API Engineering notes linked under Related are the deeper reference; this note covers only the CLI.

## Interview questions

> [!question] L5: Why does `duckdb -c "select 1 as a, null as b" | cat` print a box with `int32` under the header, and what two things would you add to a script that parses the output?
>
> > [!success]- Answer
> > The shell defaults to `duckbox` rendering and does not switch to a machine format when stdout is a pipe.
> > A script names the mode (`-csv`, `-json`, or `-list`) and pins agent mode off with `-no-agent` or `DUCKDB_AGENT_MODE=0`.
> > It may also add `-no-init` so a user's `~/.duckdbrc` cannot change the mode.
> >
> > Follow-up: Which variables turn agent mode on, and does `-csv` still win?

> [!question] L5: How do you pass a shell variable into a DuckDB query without SQL injection?
>
> > [!success]- Answer
> > Export it and read it with `getenv('V')`, or write the SQL in a quoted here-document and pass data as a file.
> > `getenv` returns a value, so `x' union select 'owned` matches nothing, while string interpolation turned it into a second row in the lab.
> > `getenv` is disabled by `-safe` and by `enable_external_access = false`, so a sandboxed run needs the data in a file inside the allowed directory.
> >
> > Follow-up: Why does a prepared statement not fix the interpolation case when the SQL text is still built by the shell?

> [!question] L5: Predict the output of `count(*)` and `max(v)` over a file with a header `v`, the integers 1 to 30000, and then the line `oops`.
>
> For each of `duckdb -csv -c "select count(*) from 'late.csv'"` and `duckdb -csv -c "select max(v) from 'late.csv'"`, give stdout and the exit status.
>
> > [!success]- Answer
> > The first prints `count_star()` and `30001` and exits 0.
> > The second prints the header line `m`, then fails with `Conversion Error ... Could not convert string "oops" to 'BIGINT'` and exits 1.
> > The sniffer typed the column BIGINT from its 20,480-row sample, and `count(*)` never converts `v` because only the needed columns are parsed.
> >
> > Follow-up: Which three options would you try to fix it, and which one costs an extra pass over the file?

> [!question] L6: Debug this script, which should sum the row counts of every CSV in a directory but is slow and sometimes prints garbage.
>
> ```sh
> total=0
> for f in logs/*.csv; do
>   n=$(duckdb -c "select count(*) from '$f'" | awk 'NR==4 {print $2}')
>   total=$((total + n))
> done
> echo "$total"
> ```
>
> > [!success]- Answer
> > Four defects: a process start per file (about 30 ms each), a box-drawing default output that `awk 'NR==4'` parses by position (and Markdown under agent mode), a name spliced into SQL (a quote in `$f` breaks or injects), and no status check.
> > One invocation does it: `duckdb -csv -noheader -c "select count(*) from read_csv('logs/*.csv', union_by_name = true)"`.
> > For per-file counts use the `filename` column and `group by`.
> >
> > Follow-up: What changes if two files have different columns, and what if `logs/` contains no CSV at all?

> [!question] L6: Why does the script `select 1; selec 2; select 3;` print 1 and 3 from stdin but only 1 under `-f`?
>
> Both exit 1, and you must say which form belongs in CI.
>
> > [!success]- Answer
> > `GetBailOnError` bails by default for `FILE` mode (`-f`, `.read`) and the init file, and not for `STANDARD` mode, which is how stdin is read; `-c` and `-s` always bail.
> > Both exit 1, but stdin has already run the third statement, which may have side effects.
> > In CI use `-f` or add `-bail`, wrap changes in a transaction, and check the status.
> >
> > Follow-up: In `-c "a; b; c"` where `b` fails, is `a` rolled back?

> [!question] L6: How do `-csv` and `.mode csv` differ in bytes, and how would you prove it?
>
> > [!success]- Answer
> > `-csv` calls `ToggleCSVMode`, which sets only the column separator, so rows end with LF.
> > `.mode csv` goes through `SetOutputMode`, which sets `SEP_CrLf`, so rows end with CR LF.
> > Pipe each through `od -An -tx1`: `61 0a 31 0a` against `61 0d 0a 31 0d 0a` for `select 1 as a`.
> >
> > Follow-up: Why does `COPY ... TO '/dev/stdout' (FORMAT csv)` also differ in how it writes `NULL`?

> [!question] L6: Why does a cross join of `read_csv('/dev/stdin')` with itself print 0 after `cat f.csv |` but 4 under `< f.csv` for a 2-row file?
>
> > [!success]- Answer
> > A pipe is not seekable and is consumed by the first scan, so the second scan sees end of file and the cross join is empty, with status 0.
> > With `<`, stdin is a regular file, so each scan reads it from the start (the sniffer can also seek).
> > Load stdin once into a table or temp file when you need more than one pass.
> >
> > Follow-up: Why does `read_parquet('/dev/stdin')` fail on a pipe and work on `< file`?

> [!question] L7: Three nightly jobs on different hosts append to one DuckDB file on a shared NFS mount and see sporadic lock errors, so redesign it.
>
> > [!success]- Answer
> > The file has a process-level lock and the docs advise against read-write use on network-attached storage, so the symptoms are expected and the design is wrong, not tuned wrong.
> > Each job writes immutable Parquet files to a private path and renames them into place (atomic on one file system), and a single reader process or a read-only `duckdb` queries the directory with a glob and `union_by_name`.
> > If you need transactional multi-writer semantics, evaluate DuckLake with a PostgreSQL catalog or the Quack server (first released in 1.5.3 and polished in 2.0, per the docs) rather than sharing the file.
> >
> > Follow-up: What would you measure to decide between Parquet plus rename and a server database?

> [!question] L7: What do you require before a chat bot may run `duckdb` on user-supplied SQL against a "read-only" analytics file?
>
> > [!success]- Answer
> > Treat the SQL as code execution: a container or VM with no secrets, no network, a read-only mount of the file, and a timeout.
> > Inside it, `-safe` or the ordered sequence of `enable_external_access = false`, `allowed_directories`, disabled `LocalFileSystem` after loading needed extensions, `lock_configuration = true`, and `threads`, `memory_limit`, `max_execution_time` limits.
> > The docs call the settings defense in depth; the CVE history (`sniff_csv` in 1.0.0, Redash, an MCP tool annotated read-only) shows the file system and secrets leak through "read-only" interfaces.
> >
> > Follow-up: Which of those settings can the user's SQL change back, and why does the order matter?

> [!question] L7: Choose between `duckdb`, `sqlite3`, `awk`, and Python for 40 GB of daily CSV files plus a 40-line JSON config, and argue it.
>
> > [!success]- Answer
> > For the 40 GB scan with group-by and joins, `duckdb` over globbed files (parallel, typed, spills to disk) is the right tool, with declared `columns` and Parquet output for reuse.
> > `sqlite3` needs an import pass that was 3.7 s against 0.1 s on 3 million rows here and has no column-store scan; `awk` is fine for one pass and breaks on quoted CSV.
> > The 40-line config and the control flow belong in the host language, with parameters bound through a client library, because the CLI has no binding and a different exit-status rule per input path.
> >
> > Follow-up: What breaks first if the CSV producer starts writing a new column in the middle of a month?

## Related

Prerequisites: [[sqlite3-from-the-Shell]]

Next: [[curl-in-Depth]]

See also: [[jq-Language]], [[jq-Paths-and-Updates]], [[jq-Streaming-Large-Inputs]], [[CSV-Quoting-and-Edge-Cases]], [[Miller]], [[xsv-and-qsv]], [[HTTP-Retries-and-Timeouts-with-curl]], [[When-to-Stop-Using-Text-Tools]]

API Engineering goes deeper in [[20-API-Engineering/README|API Engineering]]: [[20-API-Engineering/05-Pagination-Filtering-and-Query-Patterns/README|Pagination Filtering and Query Patterns]], [[20-API-Engineering/13-Database-Access-and-Transactions-for-APIs/README|Database Access and Transactions for APIs]]; start with [[Offset-Limit-Pagination-Mechanics-Cost-and-Window-Drift]].

## Further reading

- DuckDB CLI overview (https://duckdb.org/docs/stable/clients/cli/overview): the shell's startup files, non-interactive use, and the `/dev/stdin` and `/dev/stdout` idiom.
- DuckDB CLI arguments (https://duckdb.org/docs/stable/clients/cli/arguments): every flag, argv ordering, and the init-file exception.
- DuckDB agent mode (https://duckdb.org/docs/stable/clients/cli/agent_mode): the activation rules and the limits that change your output.
- DuckDB CSV auto detection (https://duckdb.org/docs/stable/data/csv/auto_detection): the sniffer's dialect, type, and header algorithm and its sampling rules.
- DuckDB loading JSON (https://duckdb.org/docs/stable/data/json/loading_json): formats, schema inference parameters, and the MAP thresholds.
- DuckDB concurrency (https://duckdb.org/docs/stable/connect/concurrency): the one-writer model, optimistic concurrency, and the multi-process options.
- Securing DuckDB (https://duckdb.org/docs/stable/operations_manual/securing_duckdb/overview): the threat model, setting order, and `lock_configuration`.
- DuckDB `tools/shell` at `v2.0.1` (https://github.com/duckdb/duckdb/tree/v2.0.1/tools/shell): `shell.cpp`, `shell_command_line_option.cpp`, and `shell_renderer.cpp` are the ground truth for bail policy, line endings, and agent detection.
- POSIX.1-2024 Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): section 2.8.2 for exit statuses above 128 and section 2.9.2 for pipelines.
- NVD CVE search for DuckDB (https://nvd.nist.gov/vuln/search): the primary record for the CVEs cited above.
