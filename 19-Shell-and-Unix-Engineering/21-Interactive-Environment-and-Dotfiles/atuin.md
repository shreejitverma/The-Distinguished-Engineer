---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://github.com/atuinsh/atuin/tree/v18.25.1"
  - "https://api.github.com/repos/atuinsh/atuin/releases/latest"
  - "https://github.com/atuinsh/atuin/tree/v18.25.1/crates/atuin-client/migrations"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin/src/shell/atuin.zsh"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin/src/shell/atuin.bash"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin/src/shell/bash_preexec.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/vendor/bash-preexec/bash-preexec.sh"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin/src/command/client/history.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin/src/command/client/init.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-client/src/database.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-client/src/history.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-client/src/history/builder.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-client/src/settings.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-client/src/record/sqlite_store.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-common/src/db/sqlite/builder.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-common/src/db/sqlite/compactor.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-common/src/encryption/paseto_v4.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-common/src/secrets.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/guide/shell-integration.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/guide/installation.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/guide/excluding-commands.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/guide/delete-history.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/guide/sync.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/guide/import.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/guide/advanced-usage.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/reference/daemon.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/reference/init.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/reference/import.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/configuration/config.md"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/docs/docs/support.md"
  - "https://zsh.sourceforge.io/Doc/Release/Functions.html"
  - "https://www.sqlite.org/wal.html"
  - "https://www.sqlite.org/lang_expr.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://api.github.com/repos/atuinsh/atuin/security-advisories"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=atuin"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin/src/command/client/init/bash.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin/src/command/client/doctor.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin/src/command/client/search/interactive.rs"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-client/migrations/20260723000002_hostname_index.sql"
  - "https://raw.githubusercontent.com/atuinsh/atuin/v18.25.1/crates/atuin-client/migrations/20260723000003_drop_command_index.sql"
  - "https://api.github.com/repos/rcaloras/bash-preexec/issues/115"
  - "https://tiswww.case.edu/php/chet/bash/NEWS"
---

# atuin

> [!summary] Claim
> Atuin replaces the shell's history file with a SQLite database fed by two shell hooks, one `atuin history start` before each command and one `atuin history end` after it, so every command is stored with its exit status, duration, directory, host and session, and the same rows can be searched locally and synced end to end encrypted.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

Versions: the source and docs below are atuin v18.25.1 (released 2026-11-20, as of 2026-11).
The measurements marked "measured here" used atuin 18.21.0 on macOS arm64, because that is the binary installed on the author's machine; where the two differ the note says so.

## TL;DR

- Mechanism: the plugin printed by `atuin init <shell>` registers a preexec hook that runs `atuin history start` and gets back an id, and a precmd hook that runs `atuin history end` in the background with the saved exit status and duration; search is a TUI (`atuin search -i`) over the same SQLite file.
- Rule: load the plugin once, last, from the interactive rc file (`eval "$(atuin init zsh)"` or `eval "$(atuin init bash)"`), keep `HISTFILE` as the backup, and decide your filter policy (`history_filter`, `secrets_filter`, a leading space) before you trust the database.
- Trap: capture is best effort and silent by design: a non-interactive or embedded shell records nothing, a filtered command prints no id and the hook exits 0, every hook error goes to `/dev/null`, a killed shell leaves rows stuck at exit -1 and duration -1, and the local `history.db` is plaintext.
- Portability: plugins exist for zsh, bash, fish, nu, xonsh and powershell only (measured: `atuin init dash` exits 2); zsh has native hooks, bash needs bash-preexec or ble.sh, and bash before 5.0 has no `EPOCHREALTIME`, so atuin times the command itself.
- When not to use it: as an audit log (a user can unset the hook), on a host where a binary must not see every command line, on a home directory over a network filesystem (SQLite WAL), or when `HISTFILE` plus [[fzf]] already gives you the search you use.

## Mental model

```mermaid
flowchart LR
  A["shell reads a line"] --> B["preexec hook<br/>atuin history start"]
  B -->|"filtered: no output"| Z["nothing stored<br/>ATUIN_HISTORY_ID empty"]
  B -->|"saved: prints id"| C["history.db row<br/>exit -1, duration -1"]
  C --> D["command runs"]
  D --> E["precmd hook<br/>reads exit status first"]
  E --> F["atuin history end<br/>in a background subshell"]
  F --> G["row updated<br/>exit, duration"]
  F --> H["records.db<br/>encrypted record"]
  H --> I["sync server<br/>or daemon"]
  J["Ctrl-R or Up arrow"] --> K["atuin search -i<br/>TUI on stderr"]
  C --> K
  G --> K
```

Every line you accept runs through the left column: the preexec hook asks the `atuin` binary to apply the save filters and, if the command passes, to insert a half-complete row and print its id; the shell keeps that id in `ATUIN_HISTORY_ID`.
After the command returns, the precmd hook reads `$?` first, computes the duration, and hands both to `atuin history end` inside `( ... & )`, which completes the row in `history.db` and appends an encrypted record to `records.db`, the store that sync and the daemon work from.
A filtered command takes the "filtered" edge: no id is printed, so the precmd hook finds `ATUIN_HISTORY_ID` empty and returns without calling atuin.
Search is a separate path that only reads: Ctrl-R opens a TUI that queries `history.db` and gives the chosen text back to the shell line editor.

## How it works

### Installation is `eval` of generated code

`atuin init <shell>` prints a plugin to stdout and the rc file evaluates it (`atuin setup` writes the line; docs/reference/init.md).
The `Shell` enum in `init.rs` is `zsh`, `bash`, `fish`, `nu`, `xonsh`, `powershell`, and nothing else: measured here, `atuin init dash` prints `error: invalid value 'dash' for '<SHELL>'` and exits 2.
The zsh plugin is `atuin.zsh` plus `bindkey` lines; the bash plugin is `atuin.bash` plus, unless `ATUIN_NO_BUILTIN_PREEXEC` is set to a non-empty value (an empty value still loads it: `is_none_or(|s| s.is_empty())`), a vendored copy of bash-preexec wrapped in a function (atuin 18.18.0 and later, docs/reference/init.md; `init/bash.rs`, `write_static_init`).
Measured here: `atuin init zsh` is 11,772 bytes (329 lines) and `atuin init bash` is 59,243 bytes (1,395 lines), and the command itself takes about 8 to 10 ms per call, which is paid at every interactive shell start (see [[Prompt-Design-and-Performance]]).
`ATUIN_NOBIND` (any value) and the flags `--disable-ctrl-r` and `--disable-up-arrow` decide which keys the plugin binds; the widgets exist either way.

### The hook protocol in zsh

zsh has native hook arrays.
The zsh manual says each `precmd_functions` or `preexec_functions` element runs "in the same context and with the same arguments and same initial value of `$?`" as the base function (https://zsh.sourceforge.io/Doc/Release/Functions.html, Hook Functions), and `preexec` receives the typed line as `$1`.
This is the plugin's core, quoted from `atuin.zsh` at v18.25.1 (`_atuin_preexec`, `_atuin_precmd`; the `__atuin_mark_output_*` lines for pty-proxy output capture are omitted here):

```zsh
_atuin_preexec() {
    local id
    id=$(ATUIN_SHELL=zsh atuin history start --hook -- "$1" 2>/dev/null)
    export ATUIN_HISTORY_ID="$id"
    __atuin_preexec_time=${EPOCHREALTIME-}
}

_atuin_precmd() {
    local EXIT="$?" __atuin_precmd_time=${EPOCHREALTIME-}

    [[ -z "${ATUIN_HISTORY_ID:-}" ]] && return 0

    local duration=""
    if [[ -n $__atuin_preexec_time && -n $__atuin_precmd_time ]]; then
        printf -v duration %.0f $(((__atuin_precmd_time - __atuin_preexec_time) * 1000000000))
        ((duration < 0)) && duration=0
    fi

    (atuin history end --hook --exit $EXIT ${duration:+--duration=$duration} -- $ATUIN_HISTORY_ID >/dev/null 2>&1 &)
    export ATUIN_HISTORY_ID=""
}
```

Each detail has a reason:

- `$(...)` in preexec is synchronous, so the id exists before the command runs and a Ctrl-C during the command cannot lose the row (a design inference from the order of calls, not a statement in the docs); the cost is one process spawn on the critical path (measured here: about 13 ms).
- `local EXIT="$?"` is the first statement, because any command run before it replaces `$?` (POSIX.1-2024 XCU 2.5.2 defines `?` as the exit status of the most recent pipeline).
- `EPOCHREALTIME` comes from `zmodload zsh/datetime`, which the plugin loads at the top; without the module zsh has no such parameter (lab test, below).
  zsh does the subtraction in floating point, so the nanosecond count is only good to about the double's resolution near 1.8e9 seconds, roughly 240 ns: measured here, a true 100,073,000 ns interval came out as 100,072,861.
- `( atuin history end ... & )` runs the command in a background process inside a subshell that exits at once, so the interactive shell never owns it as a job; the lab proves that `wait` does not wait for such a grandchild while it does wait for a plain `&` job (the one matrix exception is `ksh93u+m` 1.0.10, which runs `( ... & )` in a virtual subshell without forking so `wait` still sees the job, and Atuin does not target ksh93).
  The status and duration are on the command line, so nothing needs the shell after the subshell forks.
- A line the shell accepts but never executes, such as a `#` comment under `interactive_comments`, fires no preexec; the plugin adds a `zshaddhistory` hook that records it with `--exit 0 --duration=0` (lab test: a comment produces a precmd with no preexec).
- A filtered command makes `history start` print nothing, `id` is empty, and `_atuin_precmd` returns before spawning anything.

Session identity: `ATUIN_SESSION=$(atuin uuid)` is created once and recreated when `ATUIN_SHLVL` differs from `$SHLVL`, so a nested shell gets its own session; `session` is the column the session filter compares.

### The hook protocol in bash

bash has no preexec, so `atuin.bash` registers `__atuin_preexec` and `__atuin_precmd` into the `preexec_functions` and `precmd_functions` arrays that bash-preexec (or ble.sh) provides.
bash-preexec installs a prologue and epilogue into `PROMPT_COMMAND`, and before bash 5.3 it hooks preexec with `trap '__bp_preexec_invoke_exec "$_"' DEBUG`; from bash 5.3 it uses a `PS0` hook instead, and atuin's patch (`bash_preexec.rs`, atuin issue 3456) switches back to the DEBUG trap when `TERM` matches `xterm*`, `vte*` or `gnome*` and `VTE_VERSION` is 7790 through 8400 except 8204 through 8299, that is VTE 0.77.90 through 0.84.0 except 0.82.4 through 0.82.99 (vendor/bash-preexec/bash-preexec.sh `__bp_hook_preexec_into_debug` and `__bp_hook_preexec_into_ps0`).
Three consequences are visible in the sources and the lab:

- The DEBUG trap also fires for the `PROMPT_COMMAND` function itself, so a preexec emulation needs guards (lab: the log shows `debug _pc` before every `prompt` line).
- Subshell commands such as `(exit 7)` fire no DEBUG event in an interactive bash (lab), and bash-preexec leaves `functrace` off by default (`__bp_enable_subshells`); atuin's docs list "subshell commands `(...)`, function definitions, empty for-in-statements" as commands that may be recorded wrongly or not at all (docs/guide/installation.md).
  POSIX states the rule for ordinary traps: on entering a subshell, traps that are not ignored reset to their defaults (POSIX.1-2024 XCU 2.15, `trap`); bash's DEBUG trap is a bash extension, and the lab measures the same outcome for it.
- `__bp_precmd_invoke_cmd` saves `$?` as its first statement and restores it around every `precmd_functions` entry (`__bp_set_ret_value`), which is what makes a chain of precmd hooks see the true status; zsh gives the same guarantee natively (lab).

Duration in bash:

- bash 5.0 and later has `EPOCHREALTIME` with six decimals (the bash NEWS file for 5.0, item c: "expands to the time in seconds since the Unix epoch with microsecond granularity", https://tiswww.case.edu/php/chet/bash/NEWS); the plugin removes every non-digit (the decimal mark depends on the locale), subtracts, and appends `000` to get nanoseconds (`__atuin_precmd`; lab: exact result, and the same for a comma decimal mark).
- With ble.sh the plugin uses `_ble_exec_time_ata`, which excludes atuin's own spawn cost.
- Before bash 5.0 (macOS `/bin/bash` is 3.2.57) there is no `EPOCHREALTIME` (measured: the lab's `hooks-probe.sh epoch` with `/bin/bash` first on `PATH` prints `bash 3 unset`; the bats test asserts whichever branch matches the `bash` on `PATH`), the plugin passes no `--duration`, and `atuin history end` falls back to `now - h.timestamp` taken inside the background process (`handle_end`, `None` branch), so the value includes process start-up and scheduling delay.

`atuin.bash` exports `ATUIN_PREEXEC_BACKEND` as `$SHLVL:` followed by `none`, `blesh-VERSION`, `bash-preexec`, `bash-preexec (old)` or `unknown`, and the docs tell you to look for the `shell.preexec` field of `atuin doctor`, where `none` means the hooks are not installed in that shell session (docs/guide/shell-integration.md).
The two are the same value: `detect_preexec_framework` in `doctor.rs` reads `ATUIN_PREEXEC_BACKEND` for bash and reports the part after the colon only when its `SHLVL` prefix equals the current `SHLVL`, reports nothing when `ATUIN_SESSION` is unset, and reports `built-in` for every other shell.

### What `history start` does

`make_starting_history` in `history.rs` builds the row and `History::should_save` decides whether it is kept (`atuin-client/src/history.rs`):

1. Strip trailing spaces and tabs (setting `strip_trailing_whitespace`, default on), except when an odd number of backslashes precede them.
2. Drop a command that contains a NUL byte.
3. Reject the command if it starts with a space, is empty, matches `history_filter` (a `RegexSet`, unanchored), has a working directory matching `cwd_filter`, or, while `secrets_filter` is on (default), `contains_secret` finds a credential.
4. Otherwise stamp it: UUIDv7 id, timestamp now in nanoseconds, cwd from the process, session and host, `ATUIN_SHELL`, and author fields; exit and duration both start at -1 (`DEFAULT_EXIT` and `DEFAULT_DURATION` in `history/builder.rs`).
5. Insert with `insert or ignore` (`save_raw`) and print the id.

The comment in `handle_start` states the design rule: "Silently ignore database errors to avoid breaking the shell".
An error opening the database does propagate out of `start_history_entry`, but the hook discards stderr (`2>/dev/null`), so the visible result is the same: no id, no row.
A failed insert (the code comment names a full disk or a locked database) is only logged at debug level, and `start_history_entry` still returns `Ok(Some(h.id))`, so the hook gets an id for a row that does not exist and `history end` later takes its "missing row" branch.
With `[daemon] enabled = true`, `start` sends the row to the daemon first and falls back to the local database if the daemon cannot take it.

### What `history end` does

`handle_end` (`history.rs`) loads the row by id and then:

1. Missing row: log a warning and return success.
2. `h.duration > 0`: return success (the comment says this "can occur if someone Ctrl-c a prompt"); a stored duration of 0 or -1 does not seal the row (lab).
3. `store_failed = false` and `exit > 0`: delete the row (the code comment calls it "inserted half complete").
4. Otherwise set `exit` and `duration` (the hook's value, or `now - timestamp`), update `history.db`, push the history record to the record store, and, if `should_sync()` is true, sync inside this same background process and then update the local database from what was downloaded.

So in the non-daemon configuration the network I/O of sync lives in the background process that the precmd hook detached, which is the reason for the `( ... & )` shape.
`success()` treats `duration == -1` as success (`exit == 0 || duration == -1`), so a never-finished row is not counted as a failure.

### Storage

`history.db` rows (migrations in `atuin-client/migrations/`, as of v18.25.1):

| Column | Type | Source |
|--------|------|--------|
| `id` | text primary key (UUIDv7, 32 hex digits without hyphens in the hook output) | `20210422143411_create_history.sql`, `history.rs` |
| `timestamp` | integer, nanoseconds since the epoch | `save_raw` binds `as_nanosecond()`; measured `1795924527533774000` |
| `duration`, `exit` | integer, -1 until `end` runs | `builder.rs` |
| `command`, `cwd`, `session`, `hostname` | text; `hostname` holds `host:user` (measured) | create_history.sql |
| `deleted_at` | integer, set by a soft delete | `20230319185725_deleted_at.sql` |
| `author`, `intent`, `shell`, `author_kind` | text, text, text, integer | `20260224000100`, `20260709214605`, `20260818000000` |

The table was created with `unique(timestamp, cwd, command)`.
The index set changed in 2026: a partial index `idx_history_active_timestamp` on live rows, partial `(session, timestamp)` and `(cwd, timestamp)` indexes, an index on `lower(hostname), timestamp` (the host filter compares lower-cased names because the reported casing of one machine changes), and `idx_history_command` dropped as redundant (migrations `20260723000000` to `20260723000003`).

The connection settings are in `atuin-common/src/db/sqlite/builder.rs`: `journal_mode = WAL`, `synchronous = NORMAL`, `journal_size_limit` 4 MiB, foreign keys on, and `optimize_on_close`.
A compactor task checks the WAL once a minute and, when the file is at least 32 MiB, runs `PRAGMA wal_checkpoint(PASSIVE)` and then `wal_checkpoint(RESTART)` if the passive one was blocked or incomplete, with a 500 ms cap on how long it may wait (`compactor.rs`, `THRESHOLD_BYTES`, `PERIOD`, `MAX_TIMEOUT`).
The SQLite documentation states what NORMAL means in WAL mode: only the checkpoint syncs, and "transactions are no longer durable and might rollback following a power failure or hard reset" (https://www.sqlite.org/wal.html); it also says WAL "does not work over a network filesystem" because all processes must be on one host.
Measured here (18.21.0, umask 022): the directory is mode 0700 and `history.db`, its `-wal` and `-shm` files, `records.db`, `meta.db` and `key` are mode 0600.

`records.db` (`record-migrations/20231127090831_create-store.sql`) is the synced store: `store(id, idx, host, tag, timestamp, version, data blob, cek blob)` with a unique index on `(host, tag, idx)`.
`data` is a PASETO `v4.local` token and `cek` a content-encryption key wrapped under your key with PASERK PIE (`paseto_v4.rs`); the `key` file is base64 text of a MessagePack array of the 32 key bytes (`encode` in `paseto_v4.rs`), so its length depends on the key: 64 bytes in one throwaway install here and 68 in another, and `KEY_FILE_MODE` is `0o600`.
In 18.21.0 the stored `data` begins with the text `v4.local.` (measured: one `echo hello world` record was `data` 555 bytes plus `cek` 216 bytes, and 549 plus 216 in a second throwaway install, where the host and user names differ in length); v18.25.1 writes the decoded bytes with a fixed-length `cek` (`stored_columns` in `record/sqlite_store.rs`; `CEK_LEN` in `paseto_v4.rs`: a 96-byte wrapped key plus a 33-byte key id) and still reads older rows that hold the wire form as TEXT (`stored_data`: "Rows written before it hold the wire form as TEXT and are taken as is"), so the on-disk encoding of the store changed between those releases.
`idx`, `host`, `tag`, `timestamp` and `version` sit outside the encrypted blobs.
`history.db` itself is not encrypted: measured here, `sqlite3` reads the commands directly.

### Search

`atuin search -i` is the TUI; the zsh widget runs it with `3>&1 1>&2 2>&3 3>&-`, which swaps stdout and stderr so the interface draws on the terminal (stderr) while the chosen command comes back on the pipe the widget captures, then places it in `LBUFFER`.
A result that begins with `__atuin_accept__:` means "run it now": the widget strips the prefix and calls `zle accept-line` (`_atuin_search`).
With a query, `Database::search` in `database.rs` turns the mode into SQL:

- `prefix`: `command LIKE 'query%'` (a `*` in the query becomes `%`).
- `fulltext`: each term becomes `LIKE '%term%'`.
- `fuzzy`: each term becomes the characters joined by wildcards, `term.split("").join(glob)`, so `gts` matches `git status` as a subsequence; the rows then get a second ranking pass in memory (`ordering::reorder_fuzzy`).
- Smart case: a term with an uppercase letter switches from `LIKE` to `GLOB` with `*` (case sensitive); a lowercase term uses `LIKE`, which SQLite documents as case-insensitive for ASCII only (https://www.sqlite.org/lang_expr.html), so a lowercase query does not fold non-ASCII letters (follows from the two sources).
- A `/regex/` token adds `command regexp ?`; the fzf-style tokens in the fuzzy-syntax table of `config.md` (`'exact`, `^prefix`, `suffix$`, `!inverse`) become `LIKE` or `GLOB` patterns, `NOT` for the inverse forms, and a `|` token ORs two conditions (`QueryToken` handling in `search`).
- Filter modes `global`, `host`, `session`, `directory`, `workspace`, `session-preload` add a `WHERE` on `session`, `cwd` (or a prefix match for workspace), `lower(hostname)` or the timestamp (docs/guide/advanced-usage.md; `database.rs`).
- Dedup: keep only each command's newest row inside the filtered set, written as a correlated `NOT EXISTS` over `(timestamp, id)` rather than `GROUP BY` so the timestamp-ordered scan can stop at `LIMIT`.

The order matters: filters run first, dedup second.
A `make` you ran in `/a` an hour ago survives the directory filter for `/a` even though a newer `make` in `/b` hides it in global mode; the lab asserts exactly that.
Rows still at exit -1 are returned like any other; of the filters read here, only `only_failed` excludes -1 explicitly (`exit != 0 AND exit != -1`).

`search_mode = "daemon-fuzzy"` (since 18.13, docs/configuration/config.md) serves queries from an in-memory index inside the daemon with tunable recency, frequency and frecency multipliers.

### Daemon and sync

The daemon (`atuin daemon`, docs/reference/daemon.md) exists to speed up database writes, sync in the background, keep a hot in-memory fuzzy index, store captured command output, and do maintenance; the docs add that it "may also work around issues with ZFS/SQLite performance".
It is off by default (`daemon.enabled = false`, `daemon.autostart = false`, `daemon.tcp_port = 8889`, `daemon.sync_frequency = 300` in `settings.rs`).
Sync is end to end encrypted, driven by the key from `atuin key`; `atuin sync -f` forces a full sync; a deletion is itself a record, so deleting 100,000 rows creates 100,000 delete records to sync (docs/guide/delete-history.md).
The server crate ships migrations for Postgres, SQLite and MySQL (repository tree at v18.25.1).

### Import and what stays

`atuin import auto` reads `HISTFILE` or the shell's default file; formats without timestamps get synthetic ones ("the current time plus 1ms for each additional command"), and most importers discard commands with invalid UTF-8 (docs/reference/import.md).
Your old history file "will continue to be updated", so atuin runs beside the shell's own history, not instead of it (docs/guide/import.md); the design of that file is the subject of [[History-Design]].

### Surfaces this note does not cover

v18.25.1 also ships output capture, a pty-proxy, AI agent hooks and threads, a key-value store, scripts and dotfile sync (docs tree).
They build on the same hooks and the same filters; this note covers only the history path.

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| `atuin history start` (synchronous in preexec) | about 12 to 13 ms per call, mean of 30 calls (0.395 s and 0.356 s) | measured here, atuin 18.21.0, macOS arm64, empty database, two runs, 2026-11-28 and 2026-11-29; not in the lab |
| `start` then `end`, both foreground | about 24 ms per pair (0.719 s for 30) | measured here, first run only; in the plugin `end` is detached |
| baseline: `/usr/bin/true` | about 1.7 to 2.7 ms (0.052 s and 0.080 s for 30) | measured here, both runs |
| `atuin init zsh` / `atuin init bash` | 11,772 / 59,243 bytes; about 8 to 10 / 7 to 13 ms per call | measured here, 30 calls each, two runs (sizes identical in both) |
| Row sentinels | exit -1, duration -1 until `end` | `history/builder.rs` |
| Timestamp and duration unit | nanoseconds in a signed 64-bit integer; `end` reports an error past 292 years | `database.rs` `save_raw`; `history.rs` message "command took over 292 years" |
| zsh float duration error | 139 ns on a 100,073,000 ns interval; the lab asserts within 1 microsecond | lab (`hooks-probe.sh duration`) |
| WAL tuning | `synchronous = NORMAL`, `journal_size_limit` 4 MiB, forced checkpoint at 32 MiB, checked every minute, 500 ms cap | `builder.rs`, `compactor.rs` |
| SQLite automatic checkpoint | 1,000 pages | https://www.sqlite.org/wal.html |
| `local_timeout` | 2 s | docs/configuration/config.md |
| `network_connect_timeout`, `network_timeout` | 5 s, 30 s | `settings.rs` defaults |
| `sync_frequency` | 5m in `config.md` and `settings.rs`; `guide/sync.md` says "once per hour" (documentation drift, see Pitfalls) | v18.25.1 |
| update check | at most once per hour; off with `update_check = false` | docs/configuration/config.md |
| default `search_mode`, `filter_mode` | `fuzzy`, `global` (`filter_mode` is unset by default, so `default_filter_mode` takes the first eligible entry of `search.filters`) | `settings.rs` |
| default filter rotation | global, host, session, workspace, directory, session-preload | `settings.rs` `search.filters` |
| `history.db`, `key` permissions | 0600 files in a 0700 directory under umask 022; `key` is 64 to 68 bytes | measured here, 18.21.0, two installs |
| Supported platform tiers | tier 1: Linux x86_64, macOS arm64, Windows x86_64 and WSL-2 x86_64 tested in CI, Linux arm64 and macOS x86_64 build-only; tier 2: Illumos x86_64 build-only; shells zsh, bash, fish tier 1, nu, xonsh, powershell tier 2 | docs/support.md |

Treat the timing rows as two samples on one machine, which differ by up to a factor of two for the `init` calls; the sentence "about 13 ms" is only meaningful as a comparison with the 1.7 ms process-spawn floor.
The per-command cost grows with database size and WAL state, which the empty-database runs do not exercise.

## Portability

| Environment | `atuin init` | Hook facility | Duration source |
|-------------|--------------|---------------|-----------------|
| POSIX sh | none (not in the `Shell` enum, `init.rs`) | `trap` conditions are `EXIT`, `0` and signals only, so no portable preexec or precmd (POSIX.1-2024 XCU 2.15, `trap`) | none |
| macOS bash 3.2.57 | `bash` (docs describe bash below 4 with bash-preexec) | bash-preexec supports bash 3.1 and later (vendored file, version check near the top); measured here with the lab's `hooks-probe.sh bash-debug` and `/bin/bash` 3.2.57 first on `PATH`: the same ten DEBUG and `PROMPT_COMMAND` events as 5.3 | no `EPOCHREALTIME` (measured with `hooks-probe.sh epoch`: `bash 3 unset`), no `--duration`, atuin times it in `end` |
| bash 4.0 to 5.2 | `bash` | DEBUG-trap path in bash-preexec (`__bp_hook_preexec_into_debug`, chosen below 5.3); array `PROMPT_COMMAND` from 5.1 (`__bp_use_array_prompt_command`); no direct measurement here | `EPOCHREALTIME` from 5.0 (bash NEWS for 5.0), digits arithmetic (`atuin.bash` tests `BASH_VERSINFO[0] >= 5`; the lab asserts the variable for the `bash` on `PATH`, 5.3.15 on the host, so 5.0 to 5.2 rest on the plugin's version test) |
| bash 5.3 | `bash` | `PS0` hook by default, DEBUG trap on the listed VTE versions (`bash_preexec.rs`); measured with the DEBUG-trap probe on 5.3.20 and 5.3.15: the same ten events, and 5.3.15 logs one extra `debug` event while exiting | same as above |
| zsh 5.9 (native) | `zsh` | `add-zsh-hook` on `preexec`, `precmd`, `zshaddhistory`; every precmd hook sees the original `$?` (zsh manual, lab) | `EPOCHREALTIME` after `zmodload zsh/datetime`, float math (lab) |
| zsh `--emulate sh` | none: the plugin is zsh syntax (`autoload -U add-zsh-hook`, `zle -N`, `[[ ]]` tests), `atuin.zsh` | not a target | not a target |
| dash, ksh93, mksh, yash, posh, BusyBox ash | none (measured for dash: exit 2 and the possible values; the enum has no other entry) | not a target | not a target |
| `hist-model.sh` (the lab's model) | n/a | runs under every shell in the matrix | n/a |
| GNU, BSD and macOS, BusyBox, uutils utilities | n/a | the model uses `grep -E`, `awk` (`ENVIRON`, `index`, `tolower`) and `mv` only | n/a |

Evidence status for the last two rows: the model ran here under macOS `sh` (bash 3.2 in POSIX mode), dash and zsh, and the full bats file passed only under the host default shell with the macOS one-true-awk 20200816; the rest of the matrix has not been run by the author of this draft, and the independent check on 2026-11-29 re-ran the bats file once on the same host (24 of 24 ok) without running the matrix.
On 2026-12-06 the full bats file passed under every shell of the Debian and Alpine matrix images (each with its own default `awk`, BusyBox `awk` on Alpine) and of the macOS host matrix, and on the Ubuntu 24.04 CI replica.
`hist-model.sh` avoids `awk -v` for data (which processes backslash escapes) and reads data through `ENVIRON` for that reason.

## Worked example

[lab](../labs/21-atuin/) has three files: `hist-model.sh` (a model of the capture protocol and the search rules over a tab-separated file), `hooks-probe.sh` (drives a real interactive zsh and bash to show hook ordering, and checks `EPOCHREALTIME` and the duration arithmetic), and `atuin.bats` (24 tests).
The model is not atuin; it is the smallest program that reproduces the rules the source shows: a half-complete row from `start`, `end` that obeys the `duration > 0` guard and `store_failed`, the save filters, and filter-then-dedup search.

`cmd_end` from `hist-model.sh`, verbatim:

```sh
cmd_end() {
  store=$1
  id=$2
  exit_code=$3
  given=${4-}
  [ -e "$store" ] || : >"$store"
  row=$(ID=$id awk -F '\t' '$1 == ENVIRON["ID"] { print $2 "\t" $3; exit }' "$store")
  # An unknown id is not an error: the hook runs in the background and must stay quiet.
  [ -n "$row" ] || return 0
  started=${row%%"$TAB"*}
  old_duration=${row#*"$TAB"}
  # A row that already has a duration was finished once; a second end must not change it.
  if [ "$old_duration" -gt 0 ]; then
    return 0
  fi
  if [ "${STORE_FAILED-1}" = 0 ] && [ "$exit_code" -gt 0 ]; then
    ID=$id awk -F '\t' '$1 != ENVIRON["ID"] { print }' "$store" >"$store.tmp"
    mv "$store.tmp" "$store"
    return 0
  fi
  if [ -n "$given" ]; then
    duration=$given
  else
    duration=$((${LAB_NOW-1000000000} - started))
  fi
  ID=$id EXIT=$exit_code DURATION=$duration awk -F '\t' -v OFS='\t' '
    $1 == ENVIRON["ID"] { $3 = ENVIRON["DURATION"]; $4 = ENVIRON["EXIT"] }
    { print }' "$store" >"$store.tmp"
  mv "$store.tmp" "$store"
}
```

The zsh probe: the rc file it writes, verbatim.
The first precmd hook runs a command, the second reads `$?`; the feed is `false`, `alias ll=true`, `ll`, `# note`, `(exit 7)`.

```sh
  # The first precmd hook runs a command before the second one reads its status.
  cat >"$1/zd/.zshrc" <<'RC'
autoload -U add-zsh-hook
PROMPT='' RPROMPT=''
setopt interactive_comments
_clobber() { : clobber; }
_pre() { print -r -- "pre $1" >>"$PROBE_LOG"; }
_post() { print -r -- "post $?" >>"$PROBE_LOG"; }
add-zsh-hook preexec _pre
add-zsh-hook precmd _clobber
add-zsh-hook precmd _post
RC
```

The dedup test, verbatim:

```bash
@test "dedup keeps the newest row per command within the filtered set, so the filter runs first" {
  seed s1 h1 /a 'make'
  seed s1 h1 /a 'ls'
  seed s1 h1 /b 'make'
  export LAB_SESSION=s1 LAB_HOST=h1 LAB_CWD=/a
  search fulltext global ''
  output_is 'make' 'ls'
  search fulltext directory ''
  output_is 'ls' 'make'
}
```

Output the probe printed when run on the host (`hooks-probe.sh zsh-hooks DIR`, zsh 5.9.2):

```text
post 0
pre false
post 1
pre alias ll=true
post 0
pre ll
post 0
post 0
pre (exit 7)
post 7
```

Read it as the protocol: the first `post 0` is the precmd before the first prompt; every `post N` carries the real status even though an earlier hook ran `:`; `pre ll` shows the text as typed, not the alias expansion; the two `post 0` lines in a row are the `# note` comment, which has a precmd but no preexec.
Under the host's default `sh` (bash 3.2.57 in POSIX mode) the whole file printed `1..24` and `ok` for all 24 tests, run once on 2026-11-28 and once more on 2026-11-29 with the same result, and the probe output above was reproduced exactly; on 2026-12-06 all 24 tests also passed under every shell of the Debian and Alpine matrix images and of the macOS host matrix.

For comparison, a real session with the actual plugin (atuin 18.21.0, a throwaway `HOME`, `ZDOTDIR` containing only `eval "$(atuin init zsh --disable-up-arrow --disable-ctrl-r)"`, commands fed to `zsh -d -i` through a pipe) left these rows; this transcript is not asserted by the lab:

```text
duration     exit  command    shell
72956        1     false      zsh
1009974003   0     sleep 1    zsh
48876        0     echo hi    zsh
0            0     # note     zsh
865221       7     (exit 7)   zsh
```

Two other fed lines, ` hidden command` (leading space) and `export K=AKIAIOSFODNN7EXAMPLE` (the AWS documentation example key), produced no row; the `sleep 1` duration is 1.01 s, and the `# note` row is the `zshaddhistory` path with duration 0.

The same protocol by hand, with the real binary (atuin 18.21.0, throwaway directories via `HOME`, `XDG_DATA_HOME` and `ATUIN_CONFIG_DIR`; paths and host names shortened):

```text
$ id=$(ATUIN_SESSION=$(atuin uuid) ATUIN_SHELL=zsh atuin history start -- 'echo hello world')
$ echo "$id"
01a2257189af7ea1aebfa74f92dc14c1
$ sqlite3 history.db 'select duration, exit, command from history'      # before end
-1|-1|echo hello world
$ atuin history end --exit 0 --duration 1500000000 -- "$id"
$ sqlite3 history.db 'select duration, exit, command from history'      # after end
1500000000|0|echo hello world
$ atuin history start -- ' leading space'; echo "status=$?"             # no id printed
status=0
```

## Pitfalls

> [!warning] Hooks never installed in the shell you are using
> Trigger: an IDE terminal, an AI coding tool or a container starts `bash -c "..."` or a non-interactive shell, or skips `.bashrc` and `.zshrc`.
> Symptom: commands from that terminal are missing and `atuin doctor` shows `shell.preexec` as `none`, or shows no value at all when the shell never ran the plugin (an inherited `ATUIN_PREEXEC_BACKEND` with another `SHLVL` prefix is ignored, `doctor.rs`).
> Fix: start an interactive shell that sources the rc file (`bash -i`, `zsh -i`, or a wrapper that `exec`s one), and check `echo $-` for an `i` (docs/guide/shell-integration.md).
> To keep a tool out on purpose, guard the `atuin init` line with an environment variable the tool sets (docs/guide/excluding-commands.md).

> [!warning] bash: backend order and the commands bash-preexec cannot see
> Trigger: an external bash-preexec loaded after atuin, a later assignment that replaces `PROMPT_COMMAND` instead of appending, or a one-line subshell or function definition.
> Symptom: rows stuck at exit -1, wrong exit codes, or commands missing; the lab shows no DEBUG event for `(exit 7)` while `PROMPT_COMMAND` still sees status 7.
> Fix: run `atuin init bash` last in `.bashrc`, append to `PROMPT_COMMAND`, prefer ble.sh or the built-in backend, and set `ATUIN_NO_BUILTIN_PREEXEC=1` only when you load your own bash-preexec first (docs/reference/init.md, docs/guide/installation.md).
> Also known: bash-preexec "will stop honoring `ignorespace`", so a space-prefixed command is absent from atuin but can still reach `.bash_history` (docs/guide/installation.md; the vendored bash-preexec strips `ignorespace` from `HISTCONTROL` and rewrites `ignoreboth`; bash-preexec issue 115, "HISTCONTROL ignore* setting should be respected", open since 2021-02-15, as of 2026-11).

> [!warning] Half-complete rows from a killed shell
> Trigger: the terminal is closed, the shell is killed or the machine loses power between `history start` and `history end`.
> Symptom: the row keeps `exit = -1` and `duration = -1` forever, and still shows up in search like any other row (lab: a started-never-ended row is searchable).
> Fix: treat -1 as "unknown" in any query you write (atuin's own `success()` does), and sweep with `atuin search --delete` using a filter you have previewed first (docs/guide/delete-history.md).

> [!warning] A secret is in the database before the filter existed
> Trigger: you paste a token, or add `history_filter` after the fact.
> Symptom: the command is in plaintext `history.db`, in `records.db` as an encrypted record, and on every synced machine.
> Fix: a leading space keeps one command out; `secrets_filter` (default on) drops commands with credential formats it recognises, which the docs call "best-effort"; `atuin history prune` removes old rows that match a new `history_filter`; `atuin search --delete QUERY` deletes by query, always previewed first; rotate the credential, because deletion does not un-leak it (docs/guide/excluding-commands.md, docs/guide/delete-history.md).
> The lab asserts the unanchored `history_filter` semantics: `^ls$` leaves `ls -la` alone, `secret` matches anywhere.

> [!warning] Capture fails silently on a filesystem SQLite cannot use
> Trigger: `db_path` on NFS, a read-only home, or a full disk; a locked database past `local_timeout` (2 s).
> Symptom: no error anywhere, because the hook discards stderr, and the history simply stops growing.
> Fix: keep the data directory on a local disk (SQLite documents that WAL "does not work over a network filesystem"), run `atuin doctor` and call `atuin history start -- test` by hand in a terminal to see the real error, or run the daemon.

> [!warning] Key bindings that take over the shell's own
> Trigger: the plugin binds Ctrl-R and the Up arrow (`^[[A` and `^[OA`) in the emacs, vi-insert and vi-command keymaps, and `--bind-ai-resume` rebinds Ctrl-T.
> Symptom: Up no longer recalls the previous line; Ctrl-T no longer transposes characters.
> Fix: `--disable-up-arrow`, `--disable-ctrl-r` or `ATUIN_NOBIND`, then bind `atuin-search` yourself (docs/reference/init.md).
> In zsh the Up widget only triggers on a single-line buffer, otherwise it runs `up-line` (`_atuin_up_search`).

> [!warning] Reading durations from a bash 3.2 or bash 4 session
> Trigger: macOS `/bin/bash` (3.2.57) or any bash before 5.0.
> Symptom: durations that include process start-up and scheduling delay, because the plugin passes no `--duration` and `atuin history end` computes `now - timestamp` itself.
> Fix: use bash 5 or ble.sh for timing you care about; the lab's `hooks-probe.sh epoch`, run against `/bin/bash` 3.2.57, shows `EPOCHREALTIME` absent there.

> [!warning] Documentation drift: sync interval
> Trigger: reading `guide/sync.md`, which says Atuin syncs "once per hour".
> Symptom: you expect an hour; `settings.rs` and `config.md` both say `sync_frequency` defaults to `5m`.
> Fix: trust the source and set the value explicitly in `config.toml`.

## Security and robustness

- Plaintext at rest: `history.db` is readable with any `sqlite3` client (measured); the 0600 mode protects it from other local users, not from backups, disk images or a process running as you.
- Encrypted in sync: records carry `v4.local` PASETO tokens with a per-record content key wrapped by your key file; the server holds ciphertext, but `host`, `tag`, `idx`, `timestamp` and `version` are not inside the encrypted blobs in the local store, so a store-level observer sees counts and timing.
  `atuin key` prints the key; the docs say the developers never ask for it, and losing it is unrecoverable (docs/guide/sync.md).
- Secret detection is a pattern table: `SECRET_PATTERNS` in `atuin-common/src/secrets.rs` (AWS key ids, GitHub, GitLab, Slack, Stripe, npm, Pulumi and other token formats), chained with a second table, `vendors::VENDOR_PATTERNS`, behind a `RegexSet` prefilter; anything with another shape is stored.
  The lab model implements one of them (`A[KS]IA[0-9A-Z]{16}`) and nothing else.
- Failure is silent by design: hooks run with their output sent to `/dev/null`, so atuin never breaks a prompt, which also means nobody is told when capture stops; verify with `atuin doctor`.
- `eval "$(atuin init zsh)"` executes whatever `atuin` resolves to on `PATH` at every shell start, so PATH order is part of the trust boundary (see [[PATH-Management-and-path_helper]]).
- Network use: unless you sync or enable the update check, atuin makes no requests of its own (docs/configuration/config.md); the update check contacts `api.atuin.sh` at most hourly and `update_check = false` turns it off.
- Selection prefix: the zsh widget treats any result that starts with `__atuin_accept__:` as "accept and run"; a history entry whose own text starts with that string would be read the same way.
  The TUI does not escape it: in v18.25.1 `search/interactive.rs` prepends `ACCEPT_PREFIX` only on the accept path and returns `entry.command` unchanged otherwise, so selecting such an entry for editing runs it instead (read from the source, not run against the binary, because the TUI needs a terminal).
  The entry must already be in your history, so the effect is an unintended re-run, not a first run of foreign text.
- Advisories: the GitHub security-advisories listing for atuinsh/atuin was empty and an NVD keyword search for "atuin" on 2026-11-29 (run twice, 11 results) returned only Linux kernel entries that credit an unrelated "Atuin" vulnerability-discovery engine; no CVE for the shell-history tool was found (that is absence of evidence, not a safety claim).
- Local resource limits: the WAL is bounded by the 32 MiB forced checkpoint and the 4 MiB size hint; the daemon, output capture and threads add their own stores, not covered here.

## The principal's view

The decision is whether a command database with context is worth one more process on the critical path of every command and one more place where secrets collect.
Adopt it when you work across machines, when "what did I run in this directory that exited 0" is a question you ask weekly, and when you will own the policy: `secrets_filter` on, a `history_filter` list reviewed like a firewall rule, a data directory on local disk, and a key held in a password manager.
Pay the costs knowingly: roughly one process spawn (about 13 ms measured here) before every command, an `eval` of a generated plugin at every shell start (see [[Startup-File-Decision-Table]] and [[Prompt-Design-and-Performance]]), and failure modes that are silent.

Use something else when the requirement differs:

- A tamper-evident record of what ran (audit, incident response) needs kernel or system-level auditing, because an interactive hook is trivially bypassed by a non-interactive shell, `env -i`, or `unset`ting the hook.
- A shell-agnostic capture across dash, ksh and BusyBox has no atuin plugin; a wrapper around the terminal (the pty-proxy in v18.25.1 is atuin's own step in that direction) or system auditing fits better.
- If you want only better recall, `HISTFILE` with append-and-share options plus [[fzf]] on Ctrl-R is one fewer moving part; see [[History-Design]].
- Sync on a server you do not run, with a key you must not lose, is a real operational commitment; self-hosting trades that for running Postgres, SQLite or MySQL yourself.
- Keep your dotfiles ([[Dotfiles-Managers]], [[Nix-home-manager]]) in charge of the `eval` line and the `config.toml`; keep `history.db`, `records.db` and `key` out of them.

## Interview questions

> [!question] L5: Which atuin processes run, in what order, and what does each store, when you press Enter on `make test` in zsh with atuin installed?
>
> > [!success]- Answer
> > First the preexec hook runs `atuin history start --hook -- 'make test'` synchronously inside `$(...)`.
> > It applies the save filters, inserts a row with exit -1 and duration -1, and prints a UUIDv7 id that the hook exports as `ATUIN_HISTORY_ID`.
> > Then the command runs.
> > Then the precmd hook reads `$?` first, computes the duration from `EPOCHREALTIME`, and starts `atuin history end` in a background subshell.
> > That process sets exit and duration, updates `history.db`, appends an encrypted record to `records.db`, and syncs if sync is due.
> >
> > Follow-up: What is different if `make test` has a leading space?

> [!question] L5: Why does the plugin write `(atuin history end ... &)` instead of a plain `atuin history end ... &`?
>
> > [!success]- Answer
> > The extra parentheses start the job in a subshell that exits at once, so the interactive shell never registers it as a job.
> > There is no job-table entry to print "Done" for and nothing for `wait` to wait on.
> > The lab shows `wait` returning immediately for the detached grandchild and blocking for a plain background job.
> > The status and duration are already arguments, so the process does not need the shell afterwards.
> >
> > Follow-up: What work does that background process do that you would not want on the prompt path?

> [!question] L5: Predict the output of the hook log described below.
>
> An interactive zsh reads the lines `false`, `alias ll=true`, `ll`, `# note` and `(exit 7)` from stdin.
> It has a `preexec` hook that logs `pre $1`, and two `precmd` hooks in this order: `_clobber`, which runs `:`, and `_post`, which logs `post $?`.
>
> > [!success]- Answer
> > `post 0`, `pre false`, `post 1`, `pre alias ll=true`, `post 0`, `pre ll`, `post 0`, `post 0`, `pre (exit 7)`, `post 7`, one per line.
> > The first `post 0` is the prompt before any command, `pre ll` is the unexpanded text, and the doubled `post 0` is the comment line, which has no preexec.
> > zsh runs each hook with the same initial value of `$?`, so `_clobber` does not disturb `_post`.
> >
> > Follow-up: Which atuin component handles the comment line, and what does it store?

> [!question] L6: Debug this `.bashrc`, after which atuin records almost nothing and `atuin doctor` shows `shell.preexec` as `none`.
>
> > ```bash
> > eval "$(atuin init bash)"
> > export PROMPT_COMMAND='history -a'
> > ```
> >
> > [!success]- Answer
> > The second line replaces `PROMPT_COMMAND` while it still holds the install string that bash-preexec appended so it can finish installing at the first prompt (`__bp_install_after_session_init`), so the hooks never get installed.
> > Append instead (`PROMPT_COMMAND+=...` with the right separator for your bash, or an array entry on bash 5.1 and later), or move your assignment above the `eval`.
> > Also check that the shell is interactive (`echo $-`), that atuin init is last, and whether another bash-preexec or ble.sh was loaded first.
> >
> > Follow-up: What would the symptom be if only precmd were removed and preexec still ran?

> [!question] L6: Why does the search run the filter before the dedup, and what would break if the order were reversed?
>
> > [!success]- Answer
> > Dedup keeps the newest row per command within the already filtered set, via a `NOT EXISTS` over `(timestamp, id)`.
> > With the order reversed, a command run in `/a` and then in `/b` would collapse to the `/b` row globally, and the directory filter for `/a` would find nothing.
> > The lab asserts the difference: the directory view for `/a` is `ls`, `make`, while the global view is `make`, `ls`.
> >
> > Follow-up: Why is the dedup written as `NOT EXISTS` and not `GROUP BY command`?

> [!question] L6: Where does a command's duration come from in zsh, in bash 5, and in macOS bash 3.2, and how accurate is each?
>
> > [!success]- Answer
> > zsh loads `zsh/datetime` and subtracts two floating point `EPOCHREALTIME` values at preexec and precmd, then multiplies by 1e9; the error is a few hundred nanoseconds at most (measured 139 ns here).
> > bash 5 strips the non-digits from two six-decimal `EPOCHREALTIME` strings, subtracts as integers, and appends `000`, exact to the microsecond and locale independent.
> > ble.sh substitutes its own `_ble_exec_time_ata`.
> > bash 3.2 has no `EPOCHREALTIME`, so no `--duration` is passed and `atuin history end` computes `now - timestamp` itself, which includes process start-up and scheduling delay.
> >
> > Follow-up: Which of the three includes the cost of the hook itself?

> [!question] L7+: What do you require before rolling atuin with sync out to 400 laptops?
>
> > [!success]- Answer
> > A secret policy: `secrets_filter` on, a reviewed `history_filter`, a documented leading-space convention, and a plan for deleting leaked rows, knowing deletion creates records that sync and does not un-leak a credential.
> > A key plan: one key per person in a password manager, never shared, because loss is unrecoverable and a shared key defeats the encryption boundary.
> > A hosting decision: Atuin Cloud or a self-hosted server with its own database, backups and patching.
> > A metadata review: `host`, `tag`, `idx` and `timestamp` are outside the encrypted blobs in the local store, so the server learns activity timing.
> > A scope statement: this is a productivity tool, not an audit trail.
> >
> > Follow-up: What do you do about contractors whose machines you do not manage?

> [!question] L7+: How do you respond to a request to use atuin as the audit log of commands run on production hosts?
>
> > [!success]- Answer
> > Decline that use: capture happens in the user's interactive shell through hooks the user controls.
> > `bash -c`, a non-interactive session, `env -i`, an unset hook or a different shell records nothing, and `history.db` is writable by the same user.
> > Failures are silent by design.
> > Use kernel-level auditing (auditd, eBPF process exec events) or a session recorder at the SSH or PAM boundary, and keep atuin for the human's own recall.
> >
> > Follow-up: What would a tamper-evident design have to change about where the record is written?

> [!question] L7+: How do you explain, and reconcile, hundreds of rows with `exit = -1` and `duration = -1`?
>
> > [!success]- Answer
> > `history start` inserts the row before the command runs and `history end` completes it; a killed shell, a closed terminal or a crash between the two leaves the sentinel values.
> > A `history end` that arrives later finds `duration` still non-positive and still completes the row, so late completion is safe; a second end after a positive duration is ignored.
> > For reconciliation: treat -1 as unknown in queries, never as failure (atuin's `success()` does this), and delete rows whose `timestamp` is older than any plausible command and whose duration is still -1, previewing the query first.
> > Do not "fix" them with a guessed duration, because that invents data.
> >
> > Follow-up: How does the daemon change where those half rows live?

## Related

Prerequisites: [[zoxide]]

Next: [[Dotfiles-Managers]]

See also: [[History-Design]], [[fzf]], [[Startup-File-Decision-Table]], [[Prompt-Design-and-Performance]], [[PATH-Management-and-path_helper]], [[Writing-zsh-Completions]], [[Writing-bash-Completions]], [[Nix-home-manager]], [[direnv]]

## Further reading

- atuin v18.25.1 `crates/atuin/src/shell/atuin.zsh` and `atuin.bash`: the exact hook code the plugin evals.
- atuin v18.25.1 `crates/atuin/src/command/client/history.rs`: `make_starting_history`, `handle_start`, `handle_end`, the whole start and end protocol.
- atuin v18.25.1 `crates/atuin-client/src/database.rs`: the search SQL, filter modes and the dedup query.
- atuin v18.25.1 `crates/atuin-common/src/db/sqlite/builder.rs` and `compactor.rs`: WAL, `synchronous = NORMAL`, checkpoint policy.
- atuin v18.25.1 `crates/atuin-common/src/encryption/paseto_v4.rs`: how a record is encrypted and the content key wrapped.
- atuin v18.25.1 `docs/docs/guide/shell-integration.md` and `excluding-commands.md`: when hooks run and what is kept out by default.
- bash-preexec as vendored in atuin (`vendor/bash-preexec/bash-preexec.sh`): the DEBUG trap, `PS0` and `PROMPT_COMMAND` machinery for bash.
- zsh manual, Functions, Hook Functions (https://zsh.sourceforge.io/Doc/Release/Functions.html): `preexec`, `precmd`, `zshaddhistory` and the `$?` guarantee.
- SQLite, Write-Ahead Logging (https://www.sqlite.org/wal.html): durability under `synchronous = NORMAL`, checkpoints and the network-filesystem limit.
- POSIX.1-2024 XCU 2.15 `trap` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): why there is no portable preexec.
