---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://github.com/junegunn/fzf"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/man/man1/fzf.1"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/CHANGELOG.md"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/README.md"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/shell/key-bindings.bash"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/shell/key-bindings.zsh"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/shell/completion.bash"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/shell/completion.zsh"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/core.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/constants.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/reader.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/matcher.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/options.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/server.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/algo/algo.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/tui/light_unix.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/tui/ttyname_unix.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/util/util_unix.go"
  - "https://github.com/junegunn/fzf/security/advisories/GHSA-w6x2-f5m4-xw82"
  - "https://github.com/junegunn/fzf/security/advisories/GHSA-7rj6-7pqx-v7rm"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap11.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/cache.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/merger.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/terminal.go"
  - "https://raw.githubusercontent.com/junegunn/fzf/master/src/tui/light.go"
  - "https://github.com/junegunn/fzf/releases"
  - "https://tiswww.case.edu/php/chet/bash/NEWS"
---

# fzf

> [!summary] Claim
> fzf is a Unix filter that reads candidate lines on stdin, draws its interface on the controlling terminal instead of stdout, and prints the chosen lines on stdout, so one small binary becomes an interactive selector for any shell pipeline, and the shell integration it generates is a few hundred lines of shell that you load into your interactive shell and therefore have to treat as code you run.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

Versions in this note: the installed binary measured here is fzf 0.74.4; the sources read are the `master` branch, whose `CHANGELOG.md` heads with 0.75.1 (as of 2026-11).
Where the two differ the note says so.

## TL;DR

- Mechanism: stdin is the candidate list, stdout is the selection, and the UI is drawn on `/dev/tty`, so `$(... | fzf)` and pipelines work while the user still types into a real terminal.
- Rule: load the integration with `eval "$(fzf --bash)"` (or `source <(fzf --zsh)`) so the script always matches the binary, and set `FZF_DEFAULT_OPTS` only to strings that survive shell-word splitting.
- Trap: the integration is bash/zsh/fish code that runs inside your line editor and your `FZF_DEFAULT_COMMAND` runs under `$SHELL -c`, so a non-POSIX login shell, a version mismatch, or an unterminated quote in `FZF_DEFAULT_OPTS` breaks every invocation, including the widgets.
- Portability: fzf is a Go binary and works from any shell; its generated integration targets bash, zsh, fish, and Nushell only (the bash script has a separate branch for bash older than 4, such as macOS 3.2), and sourcing the bash script into dash, ksh93, or `/bin/sh` is a parse error.
- Not for: scripts that must run unattended or on hosts without a terminal (use `fzf --filter` only as a convenience, and `grep`, `awk`, or a real ranking library when you need determinism), and not as the history store itself (see [[atuin]] and [[History-Design]]).

## Mental model

```mermaid
flowchart LR
  src["candidate source<br/>stdin, built-in walker,<br/>or FZF_DEFAULT_COMMAND<br/>run by SHELL -c"]
  rd["reader<br/>64 KiB reads,<br/>1024-item chunks"]
  mt["matcher<br/>NumCPU partitions,<br/>score and merge"]
  ui["terminal UI<br/>raw mode on /dev/tty"]
  kb(["keyboard<br/>/dev/tty"])
  out["stdout<br/>selected lines"]
  sh["shell widget<br/>READLINE_LINE or LBUFFER"]
  src --> rd
  rd -->|"EvtReadNew"| mt
  ui -->|"query: EvtSearchNew"| mt
  mt -->|"EvtSearchFin"| ui
  kb --> ui
  ui -->|"accept"| out
  out --> sh
```

The source feeds the reader, which cuts the byte stream into items and packs them into fixed-size chunks.
Every new chunk and every keystroke in the query restarts the matcher, which scores the chunks in parallel and hands a merged, sorted result back to the terminal UI.
The UI is the only component that touches the keyboard and the screen, and it does so through its own file descriptors on the controlling terminal, never through stdin or stdout.
On accept, the selected lines go to stdout, where a pipeline, a command substitution, or a shell widget picks them up and puts them on the command line.

## How it works

### The I/O contract: stdin in, stdout out, terminal on the side

fzf is a filter in the sense of the Unix toolbox: it reads items and writes a subset.
The twist is that a filter whose stdin and stdout are both taken by data has no channel left for a human, so fzf opens one.
It does not read keys from fd 0 and does not paint on fd 1.

- Reading the list.
  `ReadSource` in `src/reader.go` picks the source in a fixed order: an input channel (library use), an initial command, then, if `util.IsTty(os.Stdin)`, either `$FZF_DEFAULT_COMMAND` (run through the shell) or the built-in directory walker, and otherwise `readFromStdin`.
  So "stdin is a terminal" is the only thing that selects the default file listing; `printf ... | fzf` never walks the file system.
- Keyboard and screen.
  `src/tui/light_unix.go` `openTty` opens `/dev/tty` (the constant `DefaultTtyDevice`, defined in `src/tui/light.go`) read-only for input and write-only for output.
  If that open fails (or, when `--tty-default` names another device, that device is not a terminal), it falls back to `ttyname()` in `src/tui/ttyname_unix.go`, which `fstat`s fd 2, scans `/dev/pts/` then `/dev/` for a node with the same `Rdev`, and opens that.
  If every route fails it returns `failed to open /dev/tty`.
  Raw mode is `term.MakeRaw` on the input descriptor, restored on exit.
  This is the mechanism POSIX describes for a program that wants the controlling terminal regardless of redirection: opening `/dev/tty` (POSIX.1-2024 XBD 11.1.1), and the controlling terminal belongs to the session, is inherited across `fork`, and is given up by `setsid` (POSIX.1-2024 XBD 11.1.3).
- Result.
  Selected items are printed to stdout, newline-separated by default and NUL-separated with `--print0`; input can be NUL-separated with `--read0`, which is how an item can contain a newline.
- Exit status.
  `src/constants.go` defines `ExitOk` 0, `ExitNoMatch` 1, `ExitError` 2, `ExitBecome` 126, `ExitInterrupt` 130, matching the `EXIT STATUS` section of the man page.
  130 is the shell convention of 128 plus `SIGINT` (POSIX.1-2024 XCU 2.8.2 says only "greater than 128" and leaves the encoding implementation-defined), reported here by fzf itself for CTRL-C and ESC.
  126 and 127 follow the command-search statuses of XCU 2.8.2, but in fzf they are the `become` action's own "permission denied" and "invalid shell command".

With no controlling terminal the interactive path cannot start.
A session with no `/dev/tty` and a stdin that is not a terminal is exactly the cron or CI case; the filter mode (`--filter`), `--select-1`, and `--exit-0` decide before any UI exists and so work there, which the lab asserts.

### Reader, chunks, matcher

`src/constants.go` fixes the geometry: `readerBufferSize` is 64 KiB, `chunkSize` is 1024 items, `slab16Size` and `slab32Size` pre-allocate scratch for the matcher, and `coordinatorDelayMax` caps how long the coordinator batches events at 100 ms.
The `core.go` header comment documents the event protocol: the reader emits `EvtReadNew` (restarting the matcher), the terminal emits `EvtSearchNew` on each query change, the matcher answers with `EvtSearchProgress` and `EvtSearchFin`.

`NewMatcher` in `src/matcher.go` uses `runtime.NumCPU()` partitions unless `--threads` overrides it, one scratch slab per partition.
A search is a map over chunks followed by a merge; `src/cache.go` keeps a per-chunk result cache keyed by the query string, and refuses to cache a chunk that is not full or a query whose match count in the chunk exceeds `queryCacheMax` (`chunkSize / 2`, 512), because a low-selectivity result costs more to keep than to recompute.
`mergerCacheMax` (100000) bounds which merged results are retained.
Typing one more character reuses work only through these caches; there is no incremental trie.

### Matching: what "fuzzy" means here

Default matching is a fuzzy subsequence match over the item (or the fields chosen with `--nth`), under the extended-search syntax of the man page: space is AND; `'x` exact; `^x` and `x$` anchors; `!x` negation; `a | b` OR (the lab shows each of these; for `'x` and `x$` it adds inputs where a fuzzy match would differ, so `'ain` keeps `main` but drops `a-i-n`, which plain `ain` keeps).
Smart case is the default: an all-lowercase query ignores case, a query containing an uppercase letter is case-sensitive (the lab asserts that `readme` finds `README` and `Readme` finds nothing).

The scorer lives in `src/algo/algo.go`.
`FuzzyMatchV1` is a forward scan to find the first occurrence followed by a backward scan to shorten it: O(n) in the item length, but it only sees the first occurrence and so can miss the best one.
`FuzzyMatchV2` (the default; `--algo=v2`) is a modified Smith-Waterman dynamic program that finds the highest-scoring placement; the file's comment states O(nm) when a match exists and O(n) when it does not, with n the item length and m the pattern length.
Scores are integers built from these constants (same file): `scoreMatch` 16, `scoreGapStart` -3, `scoreGapExtension` -1, `bonusBoundary` 8 (half of `scoreMatch`), `bonusConsecutive` 4, `bonusFirstCharMultiplier` 2, with extra boundary bonuses after whitespace and after the delimiter set `/,:;|`.
The design comment gives the intent: prefer word-start and camelCase positions, penalize gaps until "the bonus is cancelled when the gap size increases beyond 8 characters", and give consecutive chunks a bonus so `foob` ranks `foobar` above `foo-bar`.
That is observable: `printf 'foo-bar\nfoobar\n' | fzf -f foob` prints `foobar` first, and `ff` ranks `fuzzyfinder` above `fuzzy-blurry-finder` (both asserted by the lab, with the worse match listed first in the input so the order cannot be input order).

The `--scheme` option changes the weights and tiebreak: `default`, `path` (word boundaries at path separators), `history` (no extra bonuses, tiebreak by index so chronology wins).
The man page states fzf picks `path` when stdin is a terminal (the walker or `FZF_DEFAULT_COMMAND` case) and no `reload` or `transform` is bound to `start`; `options.go` implements this in `ParseOptions` step 4 with the comment that it assumes `FZF_DEFAULT_COMMAND` emits file paths, and applies it only when neither `--scheme` nor `--tiebreak` was given.
Ties break by `--tiebreak` (default `length`).

### Where options come from

`ParseOptions` in `src/options.go` applies, in order: the file named by `FZF_DEFAULT_OPTS_FILE`, then the string in `FZF_DEFAULT_OPTS`, then the command line, so later sources override earlier ones.
Both defaults go through `go-shellwords` with `ParseComment` enabled (`parseShellWords`), which is why quoting rules matter and why `# comment` text in the variable is ignored (measured here).
A parse failure returns `$FZF_DEFAULT_OPTS: invalid command line string` and exit status 2 from 0.47.0; earlier releases discarded the parse error (`words, _ := shellwords.Parse(...)` in 0.44.1 `src/options.go`), so a broken value was dropped without a word and only the command line counted, which the lab asserts on Ubuntu 24.04's 0.44.1; this is not limited to interactive use, so an unterminated quote in your profile breaks every fzf call, including the widgets (the lab asserts status 2 and the message).

### Child processes and quoting

Preview, `execute`, `reload`, `transform`, and the reader's `FZF_DEFAULT_COMMAND` run as `$SHELL -c COMMAND`, or `sh -c` when `SHELL` is unset, unless `--with-shell` overrides it; the man page says to keep such commands POSIX.
`NewExecutor` in `src/util/util_unix.go` implements this and builds the quoting function used for placeholders: for a shell whose basename is `fish` it escapes backslash and single quote, otherwise it wraps in single quotes and replaces each `'` with `'\''`.
`{}` and friends are therefore quoted for the shell fzf believes it is talking to, which is correct only while `SHELL` names the shell that will interpret the command; `SHELL` is the user's preferred interpreter, not necessarily conforming (POSIX.1-2024 XBD 8.3 says utilities "may behave differently" if it does not conform to the Shell Command Language).
`ExecCommand` sets `Setpgid` for the reader and previews, and `KillCommand` sends `SIGKILL` to the negative pid, i.e. the whole process group, so a pipeline started by a preview dies with it.
`become(...)` replaces fzf with `execve(2)` of the shell, exiting 127 if the shell cannot be found.

### The shell integration

Since 0.48.0 the scripts are embedded in the binary (before it there is no `--bash`: Debian and Ubuntu ship the same widgets as `/usr/share/doc/fzf/examples/key-bindings.bash`, which the lab's harness reads through `dpkg-query -L fzf` when `--bash` fails, as on Ubuntu 24.04's 0.44.1, where the widgets exist but `__fzf_defaults` does not); the `CHANGELOG.md` entry says users are "less likely to have problems caused by using incompatible scripts and binaries".
So `fzf --bash` prints about 29 KB and `fzf --zsh` about 24 KB (measured here, 0.74.4).
It combines `key-bindings` and `completion` in one stream.
The bash script is wrapped in `if [[ $- =~ i ]]; then ... fi`, which is why sourcing it from a non-interactive shell defines nothing.

**Common composition.**
`__fzf_defaults` prints three parts in order: widget defaults (`--height ${FZF_TMUX_HEIGHT:-40%} --min-height 20+ --bind=ctrl-z:ignore` plus per-widget flags such as `--reverse`), the contents of `FZF_DEFAULT_OPTS_FILE`, then `$FZF_DEFAULT_OPTS` and the widget's own `*_OPTS`.
Later wins, so the user's variable overrides the widget defaults and the widget-specific `FZF_CTRL_R_OPTS` overrides both; the child fzf is started with `FZF_DEFAULT_OPTS_FILE=''` because the file has already been inlined.
The lab prints this composition from a real interactive bash.
`__fzfcmd` returns `fzf-tmux ...` only when `TMUX_PANE` is set and `FZF_TMUX` is not 0 or `FZF_TMUX_OPTS` is set, else plain `fzf` (also asserted).

**bash, CTRL-T and ALT-C.**
For bash 4 and later CTRL-T and CTRL-R are bound with `bind -m MAP -x '"\C-t": fzf-file-widget'` (and `__fzf_history__` for CTRL-R); the `-x` form runs a shell function and exposes the edit buffer as `READLINE_LINE` and the cursor as `READLINE_POINT`, which the function rewrites (`fzf-file-widget` splices the selection in at `READLINE_POINT`).
For bash older than 4 (macOS ships 3.2) the script avoids `bind -x` and binds a macro instead, a long keystroke sequence that wraps a backtick command substitution (`__fzf_select__`) in readline editing commands; `\C-z` and a redraw binding `\C-\e(` are used to shuttle between modes.
The script does not say why the older branch exists, but the reason is that the variables do not exist before bash 4.0: the bash NEWS file lists, among the features added to bash-4.0 since bash-3.2, item bb, "The command assigned to a key sequence with `bind -x` now sets two new variables" for the line and the point (https://tiswww.case.edu/php/chet/bash/NEWS), and the macOS bash 3.2.57 manual page does not mention `READLINE_LINE` (checked here).
CTRL-T runs the built-in walker with `--walker=file,dir,follow,hidden --scheme=path` and `-m`; each selected path is passed through `printf '%q '`, which backslash-escapes shell metacharacters so a file named `a b;rm x` lands on the line as one word.
ALT-C is bound as a macro in every bash version (`"\ec"` types a backtick `__fzf_cd__` and then `\C-m`, so the `cd` runs at once); it runs a directory walk, resolves the choice with `builtin cd -- ... && builtin pwd` after `unset CDPATH`, and emits `builtin cd -- %q`.
`FZF_DEFAULT_COMMAND` is deliberately not used by the widgets: the child gets `FZF_DEFAULT_COMMAND=${FZF_CTRL_T_COMMAND:-}`, so an empty value means "use the walker" (README warning).
Setting `FZF_CTRL_T_COMMAND`, `FZF_CTRL_R_COMMAND`, or `FZF_ALT_C_COMMAND` to the empty string when sourcing disables that binding (the script tests `${VAR-x} != ""`); changing it later has no effect (changelog 0.48.1).

**bash, CTRL-R.**
`__fzf_history__` builds the list from `fc -lnr -2147483648` (every entry, newest first, no numbers).
If `perl` is present, a one-line perl program rewrites each entry into `NUMBER<TAB>COMMAND`, indents continuation lines of a multi-line command with a tab so the record boundary stays unambiguous, and keeps only the newest copy of each command with a `%seen` hash; otherwise an awk program (run through `__fzf_exec_awk`) does the same.
`__fzf_exec_awk` prefers `mawk` only if its `-W version` output parses as mawk 1.3.4 dated 20230302 or later, falls back to `awk`, and runs under `LC_ALL=C`; on Solaris it uses `/usr/xpg4/bin/awk`.
The records are NUL-terminated and fed to `fzf --read0 --scheme=history -n2..,.. --multi` (field 2 onward, the command text, and then `..`, the whole record, so a query can also match the history number: measured here with fzf 0.74.4, `-f 123` over `123<TAB>ls -l` and `456<TAB>echo 123` finds only the second record under `-n2..` and both under `-n2..,..`), with `--bind=ctrl-r:toggle-sort,alt-r:toggle-raw` and `shift-delete` wired to delete entries.
Deletion appends the selected numbers to a `mktemp` file; `__fzf_history_delete` reads it with `sort -rnu` (descending, unique) and calls `history -d` for each, then `history -w` if `histappend` is on.
Descending order matters: deleting offset 10 before offset 3 keeps offset 3 valid, while the opposite order would shift every later number.
On accept the widget sets `READLINE_LINE` and moves `READLINE_POINT` to the end; when `READLINE_POINT` is unset (not called from readline) it echoes the line instead, which is what makes the function testable outside a terminal, and is how the lab drives it with a stand-in `fzf`.

**zsh.**
The zsh script saves and restores the user's option set around itself (`__fzf_key_bindings_options`, `emulate zsh`, `no_aliases`, then an `always` block), so it behaves the same whatever options the user set.
Widgets are registered with `zle -N` and bound in the `emacs`, `vicmd`, and `viins` keymaps; `fzf-file-widget` appends to `LBUFFER`, `fzf-cd-widget` pushes the line, sets `BUFFER="builtin cd -- ${(q)dir}"` and calls `accept-line`, and `fzf-history-widget` reads the associative `history` array (`${(kv)history[@]}`) through perl when available, and `fc -rl 1` through awk otherwise.
Selections are mapped back to history events by number, so a multi-line command is restored exactly instead of being re-parsed from display text.
The file and directory widgets run the child as `$(__fzfcmd) < /dev/tty` so the interface reads the terminal regardless of what the widget's stdin is; the history widget instead pipes the history into fzf's stdin, which works because fzf opens `/dev/tty` itself for the keyboard.

**Completion.**
`**<TAB>` (`FZF_COMPLETION_TRIGGER`, default `**`) triggers fuzzy completion for paths and for commands such as `kill` (README); `_fzf_compgen_path` and `_fzf_compgen_dir` are the override points, and `_fzf_comprun` customizes how fzf is started per command.
The bash completion evaluates the user-provided `FZF_COMPLETION_DIR_OPTS` and `FZF_COMPLETION_PATH_OPTS` with `eval "rest=(...)"`, so those variables are code; keep them in your profile only.
The zsh completion feeds candidates through a FIFO, which was the subject of a security fix in 0.74.5 (see Pitfalls).

### The listen server and fzf-tmux

`--listen` starts an HTTP server (`src/server.go`) on `localhost` with an OS-chosen port by default; `IsLocal` accepts only `localhost`, `127.0.0.1`, or a Unix socket path, and any other address requires `FZF_API_KEY` or fzf refuses to start.
When the variable is set, the request header `x-api-key` is compared with `subtle.ConstantTimeCompare`.
The man page says the key protects "against DNS rebinding and privilege escalation attacks", and the man page describes the server as letting external processes "send actions to perform via POST method", so an unauthenticated listener lets any local process drive your fzf (the action list includes `execute` and `become`).
`fzf-tmux` is a separate bash script that wraps fzf in a tmux pane or popup; it is not part of the Go binary.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Exit statuses | 0 ok, 1 no match, 2 error, 126 and 127 from `become`, 130 interrupt | man page `EXIT STATUS`; `src/constants.go` (master, as of 2026-11) |
| Chunk size | 1024 items per chunk | `src/constants.go` `chunkSize` |
| Reader buffer | 64 KiB | `src/constants.go` `readerBufferSize` |
| Coordinator batching cap | 100 ms | `src/constants.go` `coordinatorDelayMax` |
| Query cache refuses | chunk match count above 512 | `src/constants.go` `queryCacheMax` = `chunkSize / 2` |
| Merger cache bound | 100000 items | `src/constants.go` `mergerCacheMax` |
| Query length | truncated to 1000 characters | `src/constants.go` `maxPatternLength`, used in `terminal.go` |
| Background processes | 30 total, 3 per action | `src/constants.go` `maxBgProcesses`, `maxBgProcessesPerAction` |
| Matcher parallelism | `runtime.NumCPU()` partitions; `--threads` overrides | `src/matcher.go` `NewMatcher` |
| Scoring constants | match 16, gap start -3, gap extension -1, boundary 8, consecutive 4, first-char multiplier 2 | `src/algo/algo.go` |
| Search history default | 1000 entries (`--history-size`) | `src/constants.go` `defaultHistoryMax`; man page |
| `fzf --bash` size | 29042 bytes, 939 lines | measured here, fzf 0.74.4, macOS arm64 |
| `fzf --zsh` size | 24022 bytes, 683 lines | measured here, same build |
| Filter 1,000,000 numeric lines, query `99999` | 0.037 s with 12 cores, 0.051 s with `--threads=1` | measured here, one run each, 2026-11-28; not a benchmark |
| Same input, query `9` (468,559 matches) | 0.997 s with 12 cores, 1.132 s with `--threads=1` | measured here, one run each |
| Startup cost of `eval "$(fzf --bash)"` | about 15.6 ms to produce the script plus about 15 ms for bash to parse and define it | measured here: 50 runs each of `fzf --bash` (15.6 ms), `bash -i` sourcing the script (28.6 ms), and bare `bash -i` (13.7 ms); one machine |

The timing rows are single measurements on one host and show order of magnitude only: a selective query over a million lines is tens of milliseconds, while a query that keeps half the lines is dominated by sorting and writing hundreds of thousands of results, and extra cores help little there.

## Portability

fzf itself is one Go binary and does not care what shell starts it; portability questions are about the integration script, the shell that interprets `FZF_DEFAULT_COMMAND` and previews, and the utilities the scripts call.
"Lab" means the cell is asserted by a test in the lab; "run here" means the lab passed on that shell on the macOS host on 2026-11-28; "not run here" means the lab asserts it but the matrix has not run it yet.

| Shell | Running `fzf` and its filter mode | `fzf --bash` sourced non-interactively defines nothing | Supported integration |
|---|---|---|---|
| POSIX sh (macOS `/bin/sh`, bash 3.2.57 in POSIX mode) | Lab, run here | Lab, run here (a parse error at the `<(` on `__fzf_orig_completion < <(...)`, measured by hand) | none documented; README lists bash, zsh, fish, Nushell |
| macOS bash 3.2 | Lab, run here | Lab, run here | bash script, with the macro-based bindings for bash older than 4 (`BASH_VERSINFO[0] < 4` in `key-bindings.bash`) |
| current bash (5.3.15 here) | Lab, run here | defines nothing because of the `[[ $- =~ i ]]` guard; Lab, run here | full bash support; the lab drives `__fzf_history__` in `bash -i` |
| zsh native | Lab, run here | parse error in zsh (`parse error near |` at line 506 of the generated file, measured by hand); Lab, run here | use `fzf --zsh`, not `fzf --bash` |
| `zsh --emulate sh` | Lab, run here | Lab, run here | `fzf --zsh` sets its own `emulate zsh` and restores options |
| dash | Lab, run here (Homebrew dash; its version was not recorded) | `Syntax error: redirection unexpected` (measured by hand); Lab, run here | none |
| ksh93 | ksh93u+ 2012 (`/bin/ksh`): Lab, run here; ksh93u+m: not run here | ksh93u+ 2012 prints a syntax error at line 42 (measured by hand); Lab, run here; ksh93u+m not run here | none |
| mksh, yash, posh, BusyBox ash | Lab asserts it; not run here | Lab asserts it; not run here | none |

| Utility | Behavior that matters to fzf scripts | Evidence |
|---|---|---|
| awk | the history and completion scripts use `awk`, preferring `mawk` only at 1.3.4 20230302 or later, under `LC_ALL=C` | `__fzf_exec_awk` in `key-bindings.bash` |
| perl | optional; the bash CTRL-R and zsh CTRL-R use it when present, else awk | `command -v perl` branch in the generated script; the lab runs both branches |
| sort, mktemp, rm | `sort -rnu` for history deletion, `mktemp` for the delete list | `__fzf_history_delete`, `__fzf_history__` |
| paste | the lab joins lines with `paste -s -d,` (POSIX options); BusyBox, uutils: not run here | lab only |

Two zsh facts surfaced while writing the lab and are measured: assigning to a variable named `path` in a zsh script rewrites `PATH` (the array is tied to it), and `status` is read-only (it aliases `$?`), so a wrapper that names a variable `status` aborts with `read-only variable: status`.
Both appear in the first draft of the lab's harness script; both only fail under native zsh.

## Worked example

[lab](../labs/21-fzf/)

The lab has two programs.
`fzf-probe.sh` runs fzf's filter mode, which needs no terminal, and prints one `key=value` line per behavior.
`history-harness.sh` sources the integration script that the real fzf prints into a real interactive `bash -i`, puts a stand-in `fzf` first on `PATH`, and calls `__fzf_history__` directly, so the exact bytes the CTRL-R widget feeds fzf can be read back.

Simplified excerpt of `fzf-probe.sh` (the full file is in the lab):

```sh
unset FZF_DEFAULT_OPTS FZF_DEFAULT_OPTS_FILE FZF_DEFAULT_COMMAND

show() {
  joined=$(printf '%s\n' "$2" | paste -s -d, -)
  printf '%s=%s\n' "$1" "${joined}"
}

r=$(printf 'fuzzy-blurry-finder\nfuzzyfinder\n' | fzf -f ff)
show rank_ff "${r}"
r=$(printf 'a\nb\0c\0' | { fzf --read0 --print0 --no-sort -f '' || true; } | tr '\0\n' '|/')
show read0 "${r}"
r=$(printf 'one\ntwo\n' | FZF_DEFAULT_OPTS="--filter='o n'" fzf)
show env_quoted "${r}"
bad=$(printf 'one\n' | FZF_DEFAULT_OPTS='--filter="o n' fzf 2>&1)
printf 'env_unterminated_status=%s\n' "$?"
dropped=$(printf 'one\n' | FZF_DEFAULT_OPTS='--filter="o n' fzf -f one 2>&1)
printf 'env_unterminated_cli_status=%s\n' "$?"
```

Simplified excerpt of the harness core:

```sh
env -u FZF_DEFAULT_OPTS -u FZF_DEFAULT_OPTS_FILE "$real_fzf" --bash >"$work/fzf.bash" 2>/dev/null ||
  cat "$(packaged_script)" >"$work/fzf.bash" # fzf before 0.48: the package's key-bindings.bash
printf 'ls -l\necho hi\nls -l\nprintf a\n' >"$work/hist"
# the stand-in fzf saves its stdin and prints the first NUL-separated record
PATH=$search_path STUB_DIR=$work HISTFILE=$work/hist FZF_DEFAULT_OPTS='--cycle' FZF_TMUX_HEIGHT=30% \
  "$bash_bin" --norc --noprofile -i -c ". '$work/fzf.bash'; history -r; __fzf_history__" \
  >"$work/out" 2>/dev/null </dev/null
```

Captured output of `fzf-probe.sh` (fzf 0.74.4, macOS arm64, 2026-12-06):

```text
rank_ff=fuzzyfinder,fuzzy-blurry-finder
rank_foob=foobar,foo-bar
status=0,1,2
suffix=main.c,util.c,src/main.c
prefix=main.c,main.h
negate=util.c,README
exact=main.c,main.h,src/main.c
or=main.c,main.h,util.c
suffix_strict=a.c
exact_strict=main
fuzzy_ain=a-i-n,main
smart_lower=README
smart_upper_status=1
nth_hit=bob 25
nth_miss_status=1
accept_nth=2
accept_nth_status=0
read0=a/b|c|
env_quoted=one
env_overridden=one
env_unterminated_status=2
env_unterminated_message=$FZF_DEFAULT_OPTS: invalid command line string
env_unterminated_cli_status=2
env_unterminated_cli_output=$FZF_DEFAULT_OPTS: invalid command line string
select1=abc
exit0_status=1
```

`accept_nth=2` needs fzf 0.68.0 or later, and before 0.60.0 `--accept-nth` is an unknown option, so the probe records `accept_nth=` and `accept_nth_status=2` there (Ubuntu 24.04's fzf 0.44.1, CI-host replica).
Releases from 0.60.0, which added `--accept-nth`, up to 0.67.x ignore it in filter mode and print the whole line, so the same probe prints `accept_nth=b:2` in the matrix images (fzf 0.62.0 on Alpine, 0.60 on Debian); the changelog lists "Fixed `--accept-nth` being ignored in filter mode (#4636)" under 0.68.0, and the lab asserts each side of that boundary.

Captured output of the harness, in its four modes (same build):

```text
history-awk   selected=printf a
              records=4>printf a|3>ls -l|2>echo hi|
history-perl  selected=printf a
              records=4>printf a|3>ls -l|2>echo hi|1>ls -l/>|
defaults      --height 30% --min-height 20+ --bind=ctrl-z:ignore --reverse
              --cycle -m
cmd           fzf-tmux -d30% --
              fzf
              fzf
```

In the records, `|` ends a record (the NUL), `>` stands for a tab, and `/` for a newline.
The history file lists `ls -l` twice, so a correct list has it once, as `3>ls -l`.
The `history-perl` row is the bug described under Pitfalls: this build keeps the oldest entry's newline and tab, so `ls -l` appears a second time, as `1>ls -l/>`, and is not removed as a duplicate.
The `awk` path of the same script does not have the bug, which is how the lab proves the perl path, and not the data, is at fault.
The trailing `>` comes from this build's `s/\n/\n\t/gm`, which indents the continuation lines of multi-line entries; Ubuntu 24.04's fzf 0.44.1 key-bindings script has the same stray record without that substitution, so there it reads `1>ls -l/` (CI-host replica, 2026-12), and the lab picks the expected record by which program the script carries.
The lab passed (15 of 15) under bash 5.3, dash, native zsh, `zsh --emulate sh`, macOS `/bin/sh` (bash 3.2.57 in POSIX mode), and ksh93u+ 2012 on this host.
It also passes on the Ubuntu 24.04 CI host (fzf 0.44.1, no `--bash`, the packaged script; CI-host replica, 2026-12-06), and it passed under every shell of the Alpine 3.22 (fzf 0.62.0) and Debian 13 (fzf 0.60) matrix images on 2026-12-05, after one harness fix: Alpine's mksh R59 2020 has `cat` built in, so `command -v cat` printed the bare word `cat` and the tool link for the awk-only `PATH` dangled; the harness now searches `PATH` for a file instead.

## Pitfalls

> [!warning] Sourcing `fzf --bash` from a file other than your interactive bash startup
> Trigger: `eval "$(fzf --bash)"` placed in `~/.profile`, `~/.shrc`, or any file also read by dash, `/bin/sh`, or ksh.
> Symptom: a parse error at startup (`Syntax error: redirection unexpected` in dash, a `>` unexpected error in ksh93u+ 2012, both measured here), or, in a non-interactive bash, silence and no key bindings because the script is guarded by `[[ $- =~ i ]]`.
> Fix: put it in the bash-only interactive file (see [[Startup-File-Decision-Table]]), guarded by `[[ $- == *i* ]]` and `command -v fzf`, and use `fzf --zsh` for zsh.

> [!warning] An unterminated quote in `FZF_DEFAULT_OPTS`
> Trigger: `export FZF_DEFAULT_OPTS="--bind 'ctrl-y:execute(echo {} | pbcopy)"`, a missing closing quote after a refactor.
> Symptom: every fzf call prints `$FZF_DEFAULT_OPTS: invalid command line string` and exits 2, including CTRL-R, so the bug looks like "history search is broken".
> Fix: keep the string small, load long option sets from `FZF_DEFAULT_OPTS_FILE` (a file is read whole and shell-word split the same way), and check with `printf x | FZF_DEFAULT_OPTS= fzf -f x` versus `printf x | fzf -f x`.

> [!warning] Integration script and binary out of step
> Trigger: copying `key-bindings.bash` from a package or an old checkout while upgrading the binary, the pre-0.48 layout.
> Symptom: widgets call options the binary does not know, or miss fixes.
> Fix: generate the script from the binary, as the 0.48.0 changelog entry says is the point of embedding it.
> Evidence of drift in practice: the 0.74.4 script differs from `master` in the history program (next item).

> [!warning] Oldest bash history entry listed twice (fzf 0.74.4)
> Trigger: bash, perl on `PATH`, any history where the oldest command also appears later.
> Symptom: the oldest command appears at the bottom of the picker with a stray blank continuation line and is not deduplicated against its newer copy (the lab sees the extra record `1>ls -l/>`).
> The upstream changelog lists the fix under 0.75.1: "[bash] Fixed CTRL-R showing the oldest history entry with an extra empty line and not removing it as a duplicate (#4962)"; the fix is the added `s/\n\z//` in the perl program.
> 0.75.1 is not yet a tagged release: the newest GitHub release and tag is v0.75.0, published 2026-11-07 (https://github.com/junegunn/fzf/releases, as of 2026-11), and v0.75.0's changelog section does not list the fix, so the fix is on `master` only; the `master` script was read and run and does not show the bug.
> Fix: once a release after v0.75.0 ships, upgrade; until then remove perl from the widget's `PATH` to take the awk branch, which was correct in 0.74.4.

> [!warning] Running `FZF_DEFAULT_COMMAND` and previews under a non-POSIX `SHELL`
> Trigger: login shell is fish or Nushell, `FZF_DEFAULT_COMMAND='find . -type f 2>/dev/null'` or a preview using POSIX syntax.
> Symptom: the command fails, the list is empty, or placeholders are quoted for the wrong shell; fzf chooses its quoting from the basename of `SHELL` (`util_unix.go`), so even a correct command can be mis-quoted if you override the shell inconsistently.
> Fix: keep the commands POSIX and set `--with-shell 'sh -c'`, or give the walker options (`--walker`, `--walker-skip`) instead of a command.

> [!warning] Environment leaking into scripted fzf calls
> Trigger: a script or test that calls `fzf` while the user's `FZF_DEFAULT_OPTS` is exported.
> Symptom: layout flags such as `--height 60%` and `--border` appear in captured output or change behavior; this happened while building the lab (the user's real `--height 60% --layout=reverse --border --info=inline` showed up in a harness line until the harness unset it).
> Fix: scripts call `env -u FZF_DEFAULT_OPTS -u FZF_DEFAULT_OPTS_FILE -u FZF_DEFAULT_COMMAND fzf ...`, as the lab does.

> [!warning] A wrapper script variable named `path` or `status` under zsh
> Trigger: a helper that runs under native zsh and assigns `path=...` or `status=$?`.
> Symptom: `path=` rewrites `PATH` so later commands are not found (exit 127), and `status=` fails with `read-only variable: status`; the lab's first harness draft failed both ways under zsh only.
> Fix: use other names (`search_path`, `rc`), and read [[Field-Splitting-and-IFS]] for the other places zsh differs.

> [!warning] Predictable temporary path in the zsh completion (fixed in 0.74.5)
> Trigger: a multi-user host and fzf 0.74.4 or earlier with the zsh completion; the script created `${TMPDIR:-/tmp}/fzf-complete-fifo-$$`.
> Symptom: another local user pre-creates that path as a symlink to a file the victim can write, and the victim's completion overwrites it (the advisory describes overwriting `~/.bashrc`); a pre-created plain FIFO blocks or leaks the stream.
> Fix: 0.74.5 uses a private `mktemp -d` directory (GHSA-7rj6-7pqx-v7rm, CVE-2026-121717, severity medium, affected `<= 0.74.4`, per the advisory record; changelog 0.74.5); upgrade, and note that the installed binary here (0.74.4) predates it.

> [!warning] `fzf-tmux` evaluated the size argument as shell arithmetic (fixed in 0.74.5)
> Trigger: `fzf-tmux -l'a[$(cmd)]'`, an attached value for `-l` or `-u` that reaches `$(( max - size ))`.
> Symptom: bash arithmetic expansion runs `cmd` as the invoking user, before any tmux interaction (GHSA-w6x2-f5m4-xw82, CVE-2026-121716, severity high, affected `<= 0.74.4`, per the advisory record).
> Fix: upgrade to 0.74.5 or later; do not pass untrusted text as `fzf-tmux` options.
> This is the standard bash arithmetic-injection class: an array subscript inside `$(( ))` is evaluated, so see [[Arithmetic-Expansion]].

## Security and robustness

- The integration scripts and `FZF_COMPLETION_*_OPTS` are code in your interactive shell.
  Pin the binary through your package manager or [[Nix-home-manager]], generate the script from it, and treat an upgrade as a code change; the two GHSA entries above are concrete reasons.
- Selections become shell words: CTRL-T quotes each path with `printf '%q'` (bash) or `${(q)}` (zsh), and the 0.74.4 changelog records the fix for a Nushell CTRL-T that pasted selections unquoted, reported as a security vulnerability.
  Any wrapper of yours that interpolates `$(fzf)` output must quote it, and should prefer `--print0` with `read -r -d ''` (bash) or `xargs -0` so a newline in a name cannot split a record.
- Item text is untrusted data drawn on your terminal.
  The 0.73 changelog notes fzf strips UTF-8-encoded C1 control characters from rendered items "to prevent terminal control-sequence injection"; use `--ansi` only on input you trust, and read [[Terminal-Escape-Injection]] for why.
- `--listen` is a remote-execution surface.
  Without `FZF_API_KEY` the local server is unauthenticated; with a non-local address fzf refuses to start without a key.
  Use a Unix socket or a key, and never bind it to a routable address.
- Previews run the commands you bind against every highlighted item, so `--preview 'cat {}'` on a directory of untrusted files executes `cat` on attacker-chosen names; the placeholders are single-quoted, but the command around them is yours to make safe.
- History widgets read the whole history into a process and draw it, so a secret typed on a command line is shown in the picker; `HISTCONTROL=ignorespace` or [[atuin]]-style filtering is the fix, not fzf.
- Robustness: no controlling terminal means no UI.
  Scripts that call interactive fzf from cron, CI, or a container need a fallback path, and should use `--filter`, `--select-1`, or `--exit-0` only where a non-interactive answer is acceptable.
  Process cleanup is handled for you (reader and previews run in their own process group and are killed with `SIGKILL`), but a command you start with `execute(... &)` is yours to reap.

## The principal's view

The decision is not "install fzf" (everyone should) but how much of your shell you hand to a generated script, and how that is versioned.
A staff-plus engineer treats the integration as a dependency with an upgrade path: the binary is pinned, the script is generated at shell start rather than copied into dotfiles, and a test (like this lab's harness) proves the three or four behaviors you rely on, so an upgrade that changes a widget is caught on a branch.

Trade-offs:

- `eval "$(fzf --bash)"` costs about 30 ms of shell startup on this machine (a fork and exec of fzf plus parsing 29 KB).
  If prompt-to-first-command latency matters, cache the generated script keyed by `fzf --version` and source the cache, at the price of one more thing that can go stale; see [[Prompt-Design-and-Performance]].
- fzf's history search is a viewer over the shell's own history list, deduplicated at display time.
  When you need per-directory context, exit codes, durations, or cross-host sync, the right tool is a history database such as [[atuin]], with [[History-Design]] explaining the shell-side limits; fzf can still be the front end.
- Directory jumping and environment switching have dedicated tools: use [[zoxide]] to learn where you go and fzf to choose among its answers, and [[direnv]] to scope `FZF_DEFAULT_COMMAND` or `FZF_DEFAULT_OPTS` per project instead of exporting a global.
- Use a different tool when the answer must be deterministic and auditable: `fzf --filter` ranking depends on a scoring scheme that changed over releases (the 0.73.0 changelog records a scoring fix that changed the boundary bonus for non-word characters, #4795), so a script that parses its top result is brittle; use `grep -F`, `awk`, or an explicit index.
- Use a different language when you need to select from structured data with types, or ship the picker to users without a terminal; a Go or Python TUI library, or a web UI, owns that case.
  fzf's boundary is a line-oriented text pipeline.

## Interview questions

> [!question] L5: Why does fzf work in `file=$(find . | fzf)` when both its stdin and its stdout are taken?
>
> > [!success]- Answer
> > It never uses fd 0 for keys or fd 1 for drawing.
> > It opens `/dev/tty` itself, read-only for the keyboard and write-only for the screen, and puts the input descriptor in raw mode.
> > If that fails it finds the terminal from fstat of stderr by scanning `/dev/pts/` and `/dev/` for the same device number.
> > The selection goes to stdout, so the command substitution captures only the chosen line.
> >
> > Follow-up: what happens under cron, where there is no controlling terminal?

> [!question] L5: Predict the output of `printf 'foo-bar\nfoobar\n' | fzf -f foob`.
>
> > [!success]- Answer
> > It prints `foobar` and then `foo-bar`.
> > `-f` is filter mode, so no UI starts and the matches are printed ranked by score.
> > Both items contain the pattern as a subsequence, but the match in `foobar` is four consecutive characters, which earns the consecutive-chunk bonus, while `foo-bar` has a gap and a boundary after the hyphen.
> > The input lists the worse match first, so the order cannot be input order.
> >
> > Follow-up: how would you get input order instead?

> [!question] L5: What do exit statuses 0, 1, 2, and 130 mean for fzf, and why does a script need them?
>
> > [!success]- Answer
> > 0 means a selection was made, 1 means no match, 2 means an error such as a bad option, and 130 means the user pressed CTRL-C or ESC.
> > A script that does `choice=$(fzf) || exit` cannot tell "cancelled" from "failed" without the status, and treating 1 and 130 as errors prints noise for a normal cancel.
> > Test the status separately: `choice=$(... | fzf); rc=$?; case $rc in 0) ... ;; 1|130) exit 0 ;; *) exit "$rc" ;; esac`.
> >
> > Follow-up: what does `set -o pipefail` change about checking the status of `cmd | fzf`?

> [!question] L6: How does CTRL-R in bash put the selected command on your line, and why does macOS bash 3.2 need a different mechanism?
>
> > [!success]- Answer
> > For bash 4 and later the key is bound with `bind -x`, which runs a shell function and lets it read and write `READLINE_LINE` and `READLINE_POINT`; the widget sets the line and moves the point to the end.
> > For bash older than 4 the script uses a different binding, a macro (a keystroke sequence that wraps a backtick command substitution in readline editing commands), and the substitution output is typed back in; the reason is that `READLINE_LINE` and `READLINE_POINT` arrived in bash 4.0 (bash NEWS, bash-4.0 item bb), so bash 3.2 has no way for a `bind -x` function to edit the line.
> > That is why the integration branches on `BASH_VERSINFO[0] < 4`.
> >
> > Follow-up: how can you test `__fzf_history__` without a terminal?

> [!question] L6: Debug this: every fzf call exits 2 and prints `$FZF_DEFAULT_OPTS: invalid command line string`, but you changed only one line in your profile.
> `export FZF_DEFAULT_OPTS="--height 40% --bind 'ctrl-y:execute(echo {} | pbcopy)"`
>
> > [!success]- Answer
> > The single quote opened before `ctrl-y` is never closed, so the value handed to fzf has an unterminated quote.
> > fzf splits `FZF_DEFAULT_OPTS` with shell-word rules before it parses any option, and a parse failure is an error for every invocation, including the widgets.
> > Close the quote (`... | pbcopy)'"`), or move the options into a file named by `FZF_DEFAULT_OPTS_FILE`.
> > Prove it with `printf x | FZF_DEFAULT_OPTS= fzf -f x` succeeding and `printf x | fzf -f x` failing.
> >
> > Follow-up: why is the command line allowed to override this variable when the variable is broken?

> [!question] L6: In which order do `FZF_DEFAULT_OPTS_FILE`, `FZF_DEFAULT_OPTS`, the widget's own flags, and `FZF_CTRL_R_OPTS` apply, and why does that order matter?
>
> > [!success]- Answer
> > The binary applies the options file, then `FZF_DEFAULT_OPTS`, then the command line, so later wins.
> > The widgets build one string with `__fzf_defaults`: widget defaults first (`--height`, `--reverse`, and so on), then the file's contents, then `FZF_DEFAULT_OPTS`, then the widget-specific `*_OPTS`, and run the child with `FZF_DEFAULT_OPTS_FILE=''` so the file is not applied twice.
> > Because the user's settings come after the widget's, `--layout=default` in your variable beats the widget's `--reverse`, and `FZF_CTRL_R_OPTS` beats both.
> >
> > Follow-up: where would you put an option that must apply to CTRL-T only?

> [!question] L7+: A security review finds `fzf-tmux -l$USER_INPUT` in an internal tool.
> What is the vulnerability, and what does the fix tell you about the design?
>
> > [!success]- Answer
> > In fzf 0.74.4 and earlier, `fzf-tmux` validated size arguments only in the separate-argument form, and an attached value such as `-l50` reached bash arithmetic expansion, where an operand like `a[$(cmd)]` executes `cmd` as the invoking user (GHSA-w6x2-f5m4-xw82, CVE-2026-121716, fixed in 0.74.5).
> > Arithmetic contexts evaluate array subscripts, so any unvalidated string that enters `$(( ))` is a code-execution sink; validation must happen before arithmetic, not after.
> > A second sink put unvalidated popup geometry into an unquoted tmux command, allowing flag injection such as `-e BASH_ENV=...`.
> > The design lesson is that shell wrappers around a safe binary are part of the attack surface; validate with an allowlist regex on both argument forms.
> >
> > Follow-up: how would you find other instances of the pattern in your own scripts?

> [!question] L7+: A team wants CTRL-R to search a shared, cross-host command history.
> Do you build on fzf's widget?
>
> > [!success]- Answer
> > Not as the store.
> > The widget reads the shell's in-memory history list, deduplicates it at display time, and has no notion of host, directory, exit status, or duration; its deletion edits the local list and, with `histappend`, rewrites the history file.
> > The right split is a history database ([[atuin]] or a team-owned equivalent) with fzf as one possible front end, plus the shell-side constraints in [[History-Design]].
> > Keep fzf for the ephemeral selection, pin its version, and test the widget under the bash versions you actually run, including macOS 3.2.
> >
> > Follow-up: what would you measure to decide whether the 30 ms startup cost of the integration is acceptable?

> [!question] L7+: Why does fzf pick the `path` scoring scheme only when stdin is a terminal, and what breaks when `FZF_DEFAULT_COMMAND` does not print paths?
>
> > [!success]- Answer
> > When stdin is a terminal the source is the built-in walker or `FZF_DEFAULT_COMMAND`, both assumed to emit file paths, so the scheme gets boundary bonuses at path separators and a path-aware tiebreak; otherwise it uses the general scheme.
> > `options.go` says in a comment that this is an assumption and offers two ways out: set `--scheme=default` explicitly, or replace the default command with an equivalent `start:reload` binding.
> > If the command prints something else, such as process names, the path bonuses reward matches after slashes that are not there and the ranking is subtly worse, not broken.
> >
> > Follow-up: why does the `history` scheme set `--tiebreak=index`?

## Related

Prerequisites: [[History-Design]]

Next: [[direnv]]

See also: [[atuin]], [[zoxide]], [[Startup-File-Decision-Table]], [[Prompt-Design-and-Performance]], [[Writing-bash-Completions]], [[Writing-zsh-Completions]], [[Dotfiles-Managers]], [[Nix-home-manager]], [[Field-Splitting-and-IFS]], [[Arithmetic-Expansion]], [[Terminal-Escape-Injection]]

## Further reading

- fzf README, "Setting up shell integration": https://github.com/junegunn/fzf - which shells are supported and how to disable individual bindings.
- fzf manual (`man/man1/fzf.1`): https://raw.githubusercontent.com/junegunn/fzf/master/man/man1/fzf.1 - option semantics, exit status table, environment variables, extended-search mode.
- fzf `CHANGELOG.md`: https://raw.githubusercontent.com/junegunn/fzf/master/CHANGELOG.md - the dated record of scoring changes, the embedded integration (0.48.0), and the security fixes (0.74.5).
- fzf `src/algo/algo.go`: https://raw.githubusercontent.com/junegunn/fzf/master/src/algo/algo.go - the scoring design comment and constants.
- fzf `shell/key-bindings.bash` and `shell/key-bindings.zsh`: https://raw.githubusercontent.com/junegunn/fzf/master/shell/key-bindings.bash - the widget code this note walks through.
- GHSA-w6x2-f5m4-xw82: https://github.com/junegunn/fzf/security/advisories/GHSA-w6x2-f5m4-xw82 - fzf-tmux arithmetic injection.
- GHSA-7rj6-7pqx-v7rm: https://github.com/junegunn/fzf/security/advisories/GHSA-7rj6-7pqx-v7rm - predictable FIFO path in zsh completion.
- POSIX.1-2024 XBD 11.1, General Terminal Interface: https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap11.html - opening `/dev/tty` and the controlling terminal.
- POSIX.1-2024 XCU 2, Shell Command Language: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - exit status of commands (2.8.2) and pipelines (2.9.2).
- POSIX.1-2024 XBD 8.3, Other Environment Variables: https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html - what `SHELL` means.
