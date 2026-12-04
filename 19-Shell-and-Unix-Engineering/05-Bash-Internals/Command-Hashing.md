---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/hash.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c?h=v0.5.12"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/hashtable.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/params.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/init.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/options.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh/path.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh/xec.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/mksh-R59/exec.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/mksh-R59/main.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/mksh-R59/var.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/path.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/variable.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/exec.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/main.c"
---

# Command Hashing

> [!summary] Claim
> A shell remembers where it found each external command, so a later lookup is one table probe instead of a `stat` per `PATH` directory, and the price is a cache whose invalidation rules (`PATH` assignment, `hash -r`, a failed `execve`) differ per shell and decide which program actually runs.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: bash keeps a chained hash table from command name to full pathname (`hashed_filenames`), fills it in the parent just before `fork` when a `PATH` search succeeds, and passes the stored path straight to `execve(2)` on later uses (`(bash-5.3 findcmd.c, search_for_command)`).
- Rule: POSIX lets a shell remember a location, requires it to forget on any `PATH` assignment, and requires a fresh search when the remembered location fails (`(POSIX.1-2024 XCU 2.9.1.4)`); `PATH="$PATH"` is the portable `hash -r`.
- Trap: default bash does not honor the last rule, so a deleted remembered file gives `No such file or directory` and status 127 instead of a search, and a newer copy earlier in `PATH` stays invisible until you flush (measured here, see the lab).
- Portability: dash, BusyBox ash, zsh, mksh and yash re-search a vanished file, ksh93 walks `PATH` on every command, posh keeps no table and has no `hash` utility, and the output format of bare `hash` is unspecified and different in every shell.
- Do not use it: as a performance tool (a missing `PATH` directory costs about a microsecond, a fork and exec a few milliseconds, measured here), as a place to pin trust (it stores a name, not an inode), or as parseable output.

## Mental model

```mermaid
flowchart TD
  W["command word<br/>no slash"] --> F{"function, builtin<br/>or keyword?"}
  F -- yes --> X["run inside the shell<br/>table never consulted"]
  F -- no --> T{"PATH set in this<br/>command's temp env?"}
  T -- yes --> S
  T -- no --> H{"phash_search<br/>hit?"}
  H -- hit --> C{"posix mode<br/>or checkhash?"}
  C -- no --> E["fork then execve<br/>the stored pathname"]
  C -- yes --> ST{"stat and access<br/>still succeed?"}
  ST -- yes --> E
  ST -- no --> RM["phash_remove"]
  RM --> S
  H -- miss --> S["scan PATH<br/>one stat per directory"]
  S --> I["phash_insert<br/>entry + times_found = 1"]
  I --> E
  E -- ENOENT --> R["status 127<br/>No such file or directory"]
  FL["PATH assigned<br/>or hash -r"] -.-> FLUSH["phash_flush<br/>drop every entry"]
```

A command word with no slash that is not a function, builtin or keyword goes to `search_for_command`.
If `PATH` is set only in that command's temporary environment, the table is skipped in both directions: nothing is read and nothing is stored.
Otherwise `phash_search` probes the table, and a hit goes to `fork` and `execve` with the stored pathname, with an extra `stat` and `access` check only in POSIX mode or under `shopt -s checkhash`.
A miss scans `PATH`, one `stat` per directory, inserts the winner with a hit count of 1, and executes it.
The dotted arrow is the invalidation: assigning `PATH` (to anything, including its current value) or running `hash -r` empties the whole table, never a single entry.
When the stored file has vanished and no check is enabled, the `execve` itself fails, and that failure is the only feedback, which is why default bash reports 127 instead of searching again.

## How it works

### What POSIX requires, and what it leaves open

The specification says remembering is optional: "an implementation may remember its location and need not search for the utility again unless the `PATH` variable has been the subject of an assignment", and "if the remembered location fails for a subsequent invocation, the shell shall repeat the search" (`(POSIX.1-2024 XCU 2.9.1.4)`).
Two obligations follow: any assignment to `PATH` invalidates, and a failed remembered location triggers a new search.
The `hash` utility is defined in `(POSIX.1-2024 XCU hash)`.
With no operands it reports the list in an unspecified format, `hash -r` forgets everything, and an operand names a utility to search for and remember.
It is intrinsic (`(POSIX.1-2024 XCU 1.7)` as cited by the `hash` page), so it must be a built-in: run as `nohup hash -r` or `find . -exec hash {} +` it cannot affect the caller, and the lab proves that for each shell.
Built-ins and functions "shall not be reported by hash".
Whether `hash nosuchcommand` is an error is unspecified (Austin Group defect 1460, listed in the `hash` page's change history).
The page also gives `PATH="$PATH"` as the portable equivalent of `hash -r`.
POSIX deliberately says nothing about hit counters, `-p`, `-d`, `-t`, `-l`, `checkhash`, or how a table survives `cd`.
The historical `set -h` survives as an obsolescent (`[OB]`) option of `set` whose whole normative text is "Setting this option may speed up PATH searches" and "This option may be enabled by default", and the rationale explains why: "The normative description is deliberately vague because the way this option works varies between shell implementations" (`(POSIX.1-2024 XCU 2.15, set)`, OPTIONS and rationale).
The same rationale records that earlier versions of the standard specified `-h` as a way to locate and remember utilities invoked by functions as those functions are defined.

### bash 5.3 data structures

The table is `hashed_filenames`, a `HASH_TABLE` created by `phash_create` with `FILENAME_HASH_BUCKETS` (256, "must be power of two") buckets (`(bash-5.3 hashcmd.h)`, `(bash-5.3 hashcmd.c, phash_create)`).
Each entry's `data` is a `PATH_DATA`: the full pathname plus two flag bits, `HASH_RELPATH` (the stored path is relative) and `HASH_CHKDOT` (the file was found after a `.` that is also in `PATH`) (`(bash-5.3 hashcmd.h)`).
The generic container in `(bash-5.3 hashlib.c)` stores `key`, `khash` (the full 32-bit hash, compared before `strcmp`), `next`, and `times_found`, the counter the `hits` column prints.
The hash is a 32-bit FNV-1 variant: offset basis 2166136261, multiply by the prime 16777619 (written as shifts: `i += (i<<1) + (i<<4) + (i<<7) + (i<<8) + (i<<24)`), then XOR the byte (`(bash-5.3 hashlib.c, hash_string)`).
The bucket index is `hash & (nbuckets - 1)`, which is why the bucket count must be a power of two.
New items are pushed on the front of their chain, and a lookup that finds a key increments `times_found` before returning (`(bash-5.3 hashlib.c, hash_search)`).
Growth is checked on insert: when `nentries >= nbuckets * 2` (`HASH_REHASH_FACTOR`) the table is rehashed to `nbuckets * 4` (`HASH_REHASH_MULTIPLIER`) (`(bash-5.3 hashlib.c, hash_insert, hash_grow)`).
`hash_shrink` and `HASH_SHOULDSHRINK` exist in the file but nothing calls them (`grep` over `hashlib.c` finds only the definition and the prototype), and `hash_flush` frees the entries without resizing, so a table that once grew keeps its bucket array for the life of the process.
The table is created lazily and is per process: a child `bash` started by `exec` or by `env` starts empty (measured), while a plain `fork` copies it.

### The lookup, step by step

`execute_simple_command` classifies the word, and an external command reaches `execute_disk_command` (`(bash-5.3 execute_cmd.c, execute_disk_command)`).
Its header comment says it all: "Note that the filename hashing stuff has to take place up here, in the parent."
It calls `search_for_command (pathname, CMDSRCH_HASH|(stdpath ? CMDSRCH_STDPATH : 0))` before it forks, so the entry lands in the parent's table (`(bash-5.3 findcmd.c, search_for_command)`).
Inside `search_for_command` the order is:

1. `find_variable_tempenv ("PATH")`: if `PATH` is in the temporary environment of this very command (`PATH=/x cmd`), `temp_path` is set and the table is neither read nor written.
2. If the name is not an absolute program (no slash), `CMDSRCH_STDPATH` is not set, and `temp_path` is clear, `phash_search` runs.
3. If it hit and either `posixly_correct` or `check_hashed_filenames` is set, `file_status` runs on the stored path; unless it both exists and is executable, `phash_remove` drops the entry and the search continues as a miss.
4. A miss calls `find_user_command_in_path` with `FS_EXEC_PREFERRED|FS_NODIRS`, which walks `PATH` calling `file_status`: one `stat(2)` per directory, then `eaccess(2)` with `X_OK` on a candidate, with `EXECIGNORE` consulted first (`(bash-5.3 findcmd.c, file_status)`).
5. If it found something, hashing is enabled, there is no `temp_path`, and `CMDSRCH_HASH` is set, the result is inserted with `times_found = 1`; the exceptions are a result equal to the bare name (a `.` or empty `PATH` element), which is inserted only if it is an executable file in the current directory, and POSIX mode or `checkhash`, which insert only results with the execute bit.

`phash_search` is not a plain lookup.
For an entry flagged `HASH_CHKDOT` (the file was found after `.` in `PATH`) or `HASH_RELPATH` it first tests whether `./name` is executable and returns that instead.
If it is not, and the stored path itself starts with `.`, it compares `.` with the stored directory by device and inode (`same_file`) and returns NULL when they are the same directory, which forces a fresh search (`(bash-5.3 hashcmd.c, phash_search)`).
That is why a `./tool` that appears later still wins when `PATH` begins with `.` (the lab proves it), while an entry found before any `.` never gets that treatment.
The stored path then goes to `shell_execve`, which calls `execve(2)`; on failure with `ENOENT` it sets the status to `EX_NOTFOUND` (127) and prints `file_error` (`No such file or directory`) (`(bash-5.3 execute_cmd.c, shell_execve)`).
An `ENOEXEC` failure is retried as a script in a new shell, and the manual states that the child "retains" the parent's remembered locations (`(bash-5.3 doc/bash.1)`, the paragraph on shell scripts under COMMAND EXECUTION).

Because the lookup is made where the command is evaluated, any context that forks first loses the entry.
A pipeline stage, a command substitution, a `( )` subshell, and a background command all fork before `execute_disk_command` runs, so the entry goes into the child's copy and dies with it (lab: `contexts` mode).
A `{ ...; }` group with a redirection runs in the shell itself and does populate the table.
The practical consequence is in the loop `for i in ...; do x=$(date); done`: every iteration repeats the `PATH` scan unless `hash date` ran once in the parent first (mechanism from the source plus the `contexts` probe; not benchmarked separately).

### When the table is emptied

`variables.c` keeps a table of variables with side effects, and `{ "PATH", sv_path }` is one of them; `sv_path` calls `phash_flush` (`(bash-5.3 variables.c, sv_path)`).
That runs after every assignment to `PATH`, including `PATH=$PATH` (the lab proves it in every shell it can run).
`hash -r` calls the same function (`(bash-5.3 builtins/hash.def, hash_builtin)`).
A restricted shell also clears the table before making `PATH` read-only (bash 5.0-alpha change log, `CHANGES`).
Nothing flushes on `cd`, on a change in a `PATH` directory's contents, or on `unset -f`.

### The `hash` builtin in detail

`hash [-lr] [-p pathname] [-dt] [name ...]` (`(bash-5.3 builtins/hash.def, hash_builtin)`):

- With no operands and no `-r` it prints the table: a header `hits<TAB>command` and one `%4d<TAB>%s` line per entry, in bucket order, not insertion order (`print_hashed_commands`, `print_hash_info`).
  When the table is empty it prints `hash: hash table empty` on stdout, except in POSIX mode (prints nothing) and with `-l` at compatibility level 51 or later (also nothing; the bash 5.1 change, which compatibility level 50 or lower reverts: `(bash-5.3 COMPAT)` and `(bash-5.3 builtins/hash.def, hash_builtin)`).
- `-r` calls `phash_flush`; `hash -r name` flushes everything and then hashes `name` anew.
- `-d name` calls `phash_remove` and fails with `name: not found` when there is no entry.
- `-p path name` calls `phash_insert (w, pathname, 0, 0)` and nothing else: it does not stat the path, so `hash -p /nonexistent ghost` succeeds, and `ghost` then fails at `execve` with 127 (lab: `pin` mode).
  A name containing a slash is skipped silently with status 0, as is a builtin or a function name.
  If `path` is a directory it is rejected with `Is a directory`.
- `-t name...` goes through `phash_search`, prints the path, and prefixes each name with a tab when several are given; an unknown name prints `not found` and sets status 1.
- `-l` prints `builtin hash -p PATH NAME`, so `eval "$(hash -l)"` rebuilds the table (lab: `reuse` mode).
- Priority when options combine, per the manual: `-t` over `-p`, and both over `-d`.
- `hash name` runs `add_hashed_command`: functions and builtins are skipped, any existing entry is removed first (the 4.2 fix in the change log: a failed `hash name` must not leave the old entry), the full `PATH` search runs, and the result is inserted with `times_found = 0`, so a freshly hashed command shows 0 hits until it runs.
- `set +h` (`hashall`) sets `hashing_enabled = 0`; `hash` then prints `hashing disabled` and fails with 1, `phash_insert` and `phash_search` do nothing, and every command is searched each time (lab: `disabled` mode).

`BASH_CMDS` (bash 4.0 and later) is a dynamic associative array over the same table: reading builds a fresh array from the buckets (`build_hashcmd`), and assigning calls `phash_insert (key, value, 0, 0)` (`assign_hashcmd`) (`(bash-5.3 variables.c)`).
The manual states the asymmetry: "unsetting array elements currently does not remove command names from the hash table" (`(bash-5.3 doc/bash.1)`, `BASH_CMDS`), and the lab asserts it.
In a restricted shell both `hash -p` and a `BASH_CMDS` assignment reject an absolute path, and a bare path argument must itself be found by a `PATH` search and be executable.

### What counts as a hit

`times_found` is incremented inside `hash_search`, so every successful lookup counts: running the command, `type name` (`describe_command` calls `phash_search` and prints `name is hashed (path)`), `hash -t name`, and `command -v name`.
After one run it reads 1, after three runs 3, then `type` makes 4, `hash -t` 5, and `command -v` 6; `hash tool` resets it to 0 (lab: `hits` mode).
So the `hits` column is a count of lookups, not of executions, and anything that inspects the table also changes it.
Two more call sites use `search_for_command` with flags 0, so they read but never fill the table: the `autocd` directory test (`is_dirname`) and the completion stat hook (`bash_command_name_stat_hook`).
`command -p name` is different and surprising: it uses the standard path and skips the table lookup, but still passes `CMDSRCH_HASH`, so the result of the default-path search is inserted (measured: `command -p uname` leaves `/usr/bin/uname` in the table).
A comment above the call in `execute_disk_command` records the same fact: stopping `command -p` from inserting would mean passing `CMDSRCH_STDPATH` without `CMDSRCH_HASH`, which the code does not do.

### The other shells

dash 0.5.12 and BusyBox ash 1.37.0 share one design.
The table is `cmdtable[CMDTABLESIZE]` with `CMDTABLESIZE` 31 ("should be prime"), chained, with the hash `(first byte << 4) + sum of bytes`, masked to 15 bits, modulo 31 (`(dash-0.5.12 src/exec.c, cmdlookup)`, `(busybox-1.37.0 shell/ash.c, cmdlookup)`).
An entry stores `param.index`, the index of the `PATH` element where the command was found, not the pathname; `hash` and `printentry` rebuild the path by walking `PATH` that many steps (`(dash-0.5.12 src/exec.c, printentry)`).
`shellexec` receives that index, skips the earlier `PATH` elements, and tries `execve` on every element from there on, remembering the last error that is not `ENOENT` or `ENOTDIR` for the message (`(dash-0.5.12 src/exec.c, shellexec)`; BusyBox's `shellexec` is the same loop).
That loop is why a vanished file is invisible to the user in dash: the `execve` loop finds the next copy, and the table is not even updated (lab: `stale_entry_kept=yes` after `tool-B` ran).
Every pipeline stage is looked up before its `fork` by `prehash`, called from `evalpipe` (`(dash-0.5.12 src/eval.c, prehash, evalpipe)`), so dash and BusyBox, unlike bash, do populate the parent's table from a pipeline (lab: `contexts` mode, dash measured, BusyBox `prehash` read in source).
`hashcd` runs on `cd` and sets `rehash = 1` on every normal entry, and `find_command` then redoes the search for a relative `PATH` element but skips absolute ones ("if rehash, don't redo absolute path names"); `hash` prints a trailing `*` for such an entry (measured: `PATH=bin:/usr/bin`, `tool`, `cd sub` prints `bin/tool*`, and the next `tool` is `not found`).
`changepath`, called when `PATH` is about to change, ends in `clearcmdentry`, so any `PATH` assignment empties the table (`(dash-0.5.12 src/exec.c, changepath)`, `(busybox-1.37.0 shell/ash.c, changepath)`).

zsh 5.9 calls its table `cmdnamtab`, created with 201 buckets (`(zsh-5.9 Src/hashtable.c, createcmdnamtable)`).
A `Cmdnam` node holds either a full path (flag `HASHED`, from `hash name=path`) or a pointer into the `path` array.
`findcmd` consults it first, but rechecks every relative `PATH` element earlier than the stored one, then tries the stored path, and falls through to a full scan if that is not a command (`(zsh-5.9 Src/exec.c, findcmd)`); it does not repair the entry (lab: `stale_entry_kept=yes` after `tool-B` ran).
`hashcmd` hashes only absolute `PATH` elements, and with `HASH_DIRS` it also hashes every command in each directory up to the one it found (`(zsh-5.9 Src/exec.c, hashcmd)`, `(zsh-5.9 Src/hashtable.c, hashdir)`).
Assigning `path` calls `arrfixenv`, which runs `cmdnamtab->emptytable` (`(zsh-5.9 Src/params.c, arrfixenv)`).
Reading the special parameter `commands`, as in `${#commands}`, fills the table from the entire `PATH` (`fillcmdnamtable`): 3243 entries on the machine that produced this note.
The option `HASH_CMDS` controls the lookup; `HASH_DIRS` is declared on in every emulation, but startup ties it to interactivity (`opts[HASHDIRS] = opts[INTERACTIVE]` unless set explicitly, `(zsh-5.9 Src/init.c)`), so it is on in `zsh -f -i` and off in a non-interactive `zsh -c` (measured on zsh 5.9.2); check it before depending on directory-wide hashing in a script.

ksh93 calls its entries tracked aliases.
`path_settrackedalias` records a pointer to the `PATH` component, `path_gettrackedalias` returns it unless the shell is in the default-path, `xargs`, or `exec` states, and `path_search` consults it only when the low bit of `flag` is clear (`(ksh93u+m 1.0.10 sh/path.c, path_search, path_gettrackedalias)`).
The execution path in `sh_exec` calls `path_search(com0,NULL,1)`, and flag 1 skips the tracked alias, so every external command walks `PATH` again and re-records the alias (`(ksh93u+m 1.0.10 sh/xec.c)`; measured on ksh93u+ 2012 and, in the shell matrix, on ksh93u+m 1.0.10: a copy added earlier in `PATH` wins immediately).
`hash` is an alias for `alias -t --` (observed: macOS ksh93u+ 2012 answers `type hash` with `hash is an alias for 'alias -t --'`).
mksh makes `hash` an alias for `\builtin alias -t` (`(mksh-R59 main.c)`), keeps entries in `taliases`, and tracks every command only when `set -o trackall` is on, which the shell sets for non-interactive use and leaves off when interactive (`(mksh-R59 main.c)`, the `FTALKING` branch; in the shell matrix Debian's mksh R59 2025/04/26 reports `trackall on` under `mksh -c` and `off` under `mksh -ic`).
`findcom` checks the remembered file with `ksh_access (X_OK)` on each use and clears the entry if it fails, then searches again (`(mksh-R59 exec.c, findcom)`); assigning `PATH` calls `flushcom (true)` (`(mksh-R59 var.c)`).
yash keeps `cmdhash`, and `get_command_path` returns an entry only if its path starts with `/` and `is_executable_regular` still holds, otherwise it searches again (`(yash-2.58.1 path.c, get_command_path)`).
Assigning `PATH` calls `clear_cmdhash` (`(yash-2.58.1 variable.c)`), and the `hashondef` option hashes the commands in a function body when the function is defined, the behavior the old `set -h` had.
posh 0.14.1 has no `hash` utility (`hash: not found`, status 127, measured in the shell matrix).
Its behavior is that of a shell with no table: in the shell matrix an earlier `PATH` copy wins on the very next run with no flush, and a deleted file falls through to the next copy, so the lab asserts "no `hash`, earlier copy visible" for it and both hold.
The mechanism is a call to `search()` on every command: `findcom` builds a throwaway `temp` entry for a command found on `PATH`, `search` walks each `PATH` element with `search_access`, and nothing is stored, because the startup list that would pre-seed tracked aliases (`alias -tU ...`) sits after a list terminator and never runs (`(posh-0.14.1 exec.c, findcom, search)`, `(posh-0.14.1 main.c, initcoms)`); see also [[Command-Search-and-PATH]].

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| bash initial bucket count | 256 (power of two required) | `(bash-5.3 hashcmd.h)`, `FILENAME_HASH_BUCKETS` |
| bash growth rule | rehash to 4x buckets when entries >= 2x buckets; never shrinks | `(bash-5.3 hashlib.c)`, `HASH_REHASH_FACTOR`, `HASH_REHASH_MULTIPLIER`; no caller of `hash_shrink` |
| bash hash function | 32-bit FNV-1, offset 2166136261, prime 16777619 (2^24 + 403) | `(bash-5.3 hashlib.c, hash_string)` |
| bash library default buckets | 128, does not apply to this table | `(bash-5.3 hashlib.h)`, `DEFAULT_HASH_BUCKETS` |
| dash and BusyBox ash buckets | 31, fixed | `(dash-0.5.12 src/exec.c)`, `(busybox-1.37.0 shell/ash.c)`, `CMDTABLESIZE` |
| zsh buckets | 201 initial | `(zsh-5.9 Src/hashtable.c, createcmdnamtable)` |
| bash `hits` after run, run x3, `type`, `hash -t`, `command -v`, `hash name` | 1, 3, 4, 5, 6, 0 | lab `hits` mode, bash 5.3.15 on 2026-11-29 |
| cost of one absent `PATH` directory | about 0.8 to 2.2 microseconds | derived from 6 runs, bash 5.3.15, 1000 absent directories, 300 calls of `uname`, macOS 27.3 arm64, 2026-11-29; first 3 runs: hashed 0.72 to 0.97 s, flushed before every call 1.18 to 1.39 s; repeat 3 runs: hashed 0.56 to 0.58 s, flushed 0.79 to 0.82 s; load-sensitive |
| cost of fork plus exec of `uname` | about 1.9 to 3.2 milliseconds | same runs, hashed case divided by 300 |
| zsh entries after `${#commands}` | 3243 | zsh 5.9.2 on the author's machine, measured twice on 2026-11-29; depends on its `PATH` |
| `PATH` directories where hashing matters | tens, not thousands | a typical `PATH` of 10 to 20 entries costs 10 to 40 microseconds per search by the figure above |

The timing rows are scratch measurements, not lab assertions: the lab proves behavior, and a one-second margin cannot make a microsecond assertion stable.
One run of dash with the same loop gave 0.65 s hashed and 1.01 s flushed for 1000 absent directories, in line with bash.
The conclusion the numbers support is narrow: a table probe saves about a microsecond per absent directory, so hashing is a correctness property to understand, not a speedup to engineer around, unless `PATH` is huge or a network file system makes each `stat` expensive.

## Portability

Legend: **run** means the lab asserts the value and I ran it on 2026-11-29 on bash 5.3.15, macOS `/bin/bash` 3.2.57 (default mode, and POSIX mode as `/bin/sh`), dash 0.5.13.5 (Homebrew; the source I read is 0.5.12), zsh 5.9.2 (native and `--emulate sh`), and macOS `/bin/ksh` (ksh93u+ 2012-08-01); for mksh R59, yash 2.58.1, posh 0.14.1, BusyBox ash 1.37.0 and ksh93u+m 1.0.10, **run** means the lab's portable probe modes (`listed`, `shadow`, `stale default`, `contexts`, `temppath`, `child`) were run once in the shell matrix's Debian and Alpine images on 2026-11-29; **src** means I read the cited source and the lab asserts it, but no run covers it; **no table** means the shell keeps nothing to remember.

| Behavior | POSIX sh | macOS bash 3.2 | bash 5.3 | zsh native | zsh `--emulate sh` | dash | ksh93 | mksh | yash | posh | BusyBox ash |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `hash` utility | required, intrinsic | run | run | run | run | run | run (alias `alias -t --`) | run (alias `\builtin alias -t`) | run (`hash_builtin`) | run: absent | run (`hashcmd`) |
| Command remembered after first run | may | run | run | run | run | run | run | run (`trackall` on when not interactive) | run (`get_command_path`) | run: no, searches every time | run |
| `hash -r` forgets | required | run | run | run | run | run | run | run | run | no `hash` | run |
| `PATH=$PATH` forgets | required | run | run | run | run | run | run | run (`flushcom`) | run (`clear_cmdhash`) | no table | run (`changepath`) |
| Earlier `PATH` copy hidden while remembered | allowed | run: hidden | run: hidden | run: hidden | run: hidden | run: hidden | run: visible (searches every time) | run: hidden | run: hidden | run: visible | run: hidden |
| Remembered file deleted | repeat the search | run: 127, search only in POSIX mode | run: 127; search in POSIX mode or with `checkhash` | run: searches | run: searches | run: searches | run: searches | run: searches | run: searches | run: searches | run: searches |
| Old entry still listed afterwards | unspecified | run: kept after 127, replaced in POSIX mode | run: same | run: kept | run: kept | run: kept | run: replaced | run: replaced | run: replaced | no table | run: kept |
| Pipeline stage fills the parent table | unspecified | run: no | run: no | run: no | run: no | run: yes (`prehash`) | run: no | run: no | run: no | no table | run: yes (`prehash`) |
| Subshell or `$(...)` fills the parent table | unspecified | run: no | run: no | run: no | run: no | run: no | 2012 run: yes; 1.0.10 run: no | run: no | run: no | no table | run: no |
| `PATH=x cmd` bypasses the table | implied | run | run | run | run | run | run | run | run | run | run |
| `hash` by an external process leaves the table alone | required | run | run | run | run | run | run | run | run | no table | run |
| `hash -p`, `hits` column, `BASH_CMDS`, `checkhash`, `HASH_CHKDOT` | none | `hash -p` and hits: run; no `BASH_CMDS` (run) | all run | `hash name=path` form | same | none | alias form | alias form | `hash -r name` only | none | none |
| Bare `hash` output | unspecified | `hits<TAB>command` header, then counts | same | `name=path` lines | same | path, `*` suffix after `cd` | `name=path` lines | `name=path` lines (run) | path lines | none | path (run), `*` suffix after `cd` |

`hash` is a builtin and has no GNU, BSD, BusyBox or uutils counterpart that changes the answer.
Some systems still ship a file named `hash` so that POSIX utilities can be called by path: macOS 27.3 has a FreeBSD-derived `/usr/bin/hash` (a generic `#!/bin/sh` wrapper that runs `builtin` on its own lowercased file name with `${1+"$@"}`, so it amounts to `builtin hash "$@"` in a child shell; read in place), which by the POSIX rule can never change the caller's table.
`type` and `command -v` are the portable way to ask what a name resolves to; bash's `type` also prints `is hashed`.
One matrix fact decides which bash row applies: macOS `/bin/sh` is bash 3.2.57 in POSIX mode (shell matrix), so the 127-versus-search difference disappears there, and the lab detects POSIX mode with `[ -o posix ]`, never with the platform.

## Worked example

The lab is [lab](../labs/05-command-hashing/).
`hash-probe.sh` builds scripts named `tool` under a scratch directory, puts them on `PATH` in a chosen order, and prints `KEY=VALUE` lines; `hash.bats` asserts them per shell family.
This is a simplified excerpt of its `shadow` and `stale` modes; the real file adds argument checks, `kv` and `report_listing` helpers, and the bash-only `eval` guards.

```sh
mk() { # DIR LABEL: DIR/tool is a script that prints LABEL
  mkdir -p "$1"
  printf '#!/bin/sh\necho %s\n' "$2" >"$1/tool"
  chmod +x "$1/tool"
}

# shadow: does an earlier PATH copy win once the old location is remembered?
mk "$dir/A" tool-A
mkdir -p "$dir/S"
PATH=$dir/S:$dir/A:/usr/bin:/bin
tool >"$dir/out1"   # finds A and remembers it
hash -r             # or: PATH=$PATH, or nothing
mk "$dir/S" tool-S  # S comes first in PATH
tool >"$dir/out2"   # runs in this shell, so its table is the one that matters

# stale: the remembered file disappears
mk "$dir/A" tool-A
mk "$dir/B" tool-B
PATH=$dir/A:$dir/B:/usr/bin:/bin
tool >"$dir/out1"
rm -f "$dir/A/tool"
tool >"$dir/out2" 2>&1   # B in most shells, status 127 in default bash
```

Output the lab asserts and I captured on 2026-11-29 (`first=tool-A` in every row, left out below):

```text
mode                 bash 5.3 and 3.2 (default)       dash, zsh               ksh93u+ 2012
shadow none          second=tool-A                    second=tool-A           second=tool-S
shadow hashr         second=tool-S                    second=tool-S           second=tool-S
shadow pathassign    second=tool-S                    second=tool-S           second=tool-S
stale default        ran=none status=127 kept=yes     ran=B status=0 kept=yes ran=B status=0 kept=no
stale checkhash      ran=B status=0 kept=no           ran=B status=0 kept=yes ran=B status=0 kept=no
stale posix          ran=B status=0 kept=no           ran=B status=0 kept=yes ran=B status=0 kept=no

contexts             plain group subshell cmdsub pipeline background
  bash, zsh          yes   yes   no       no     no       no
  dash               yes   yes   no       no     yes      no
  ksh93u+ 2012       yes   yes   yes      yes    no       no
```

Here `kept` abbreviates `stale_entry_kept`: whether `hash` still lists the deleted file afterwards.
The bash-only probe adds the counters and the unchecked pin:

```text
$ bash-hash-probe.sh hits    after_1_run=1 after_3_runs=3 after_type=4 after_hash_t=5
                             after_command_v=6 after_hash_name=0 after_run_after_hash_name=1
$ bash-hash-probe.sh chkdot  before_dot_copy=tool-A with_dot_copy=tool-DOT after_dot_copy_removed=tool-A
$ bash-hash-probe.sh pin     pin_status=0 run_status=127 run_message=enoent
$ bash-hash-probe.sh edge    unknown_status=1 builtin_status=0 slash_status=0
```

Seventeen tests pass on the seven local shell configurations (bash 5.3.15, bash 3.2.57 as `bash` and as `sh`, dash 0.5.13.5, ksh93u+ 2012, zsh native and `--emulate sh`); `shellcheck` with the optional checks and `shfmt` were clean.
The arms for mksh, yash, posh, BusyBox, and ksh93u+m were written from their source and then confirmed by one run of the portable probe modes in the shell matrix's Debian and Alpine images on 2026-11-29, which also reproduced the bash and zsh columns above with Debian's bash 5.2.37 and zsh 5.9.

## Pitfalls

> [!warning] A relocated binary gives 127 in bash, not a new search
> Trigger: a script or an interactive session runs `mytool`, an upgrade moves it from `/usr/local/bin` to `/opt/vendor/bin`, and `mytool` runs again in the same bash.
> Symptom: `bash: /usr/local/bin/mytool: No such file or directory`, status 127, while `command -v mytool` after a flush finds the new copy (`shell_execve` prints it from the stored path).
> Fix: `hash -r` after the move, or `shopt -s checkhash`, or POSIX mode; in portable scripts use `PATH=$PATH`, which every shell I could run treats as a flush.
> POSIX asks for the re-search (`(POSIX.1-2024 XCU 2.9.1.4)`), and dash, zsh, mksh and yash do it, so a script that passes under `sh` on Debian can fail under `bash`.

> [!warning] A newer copy earlier in PATH is ignored
> Trigger: `pip install --user` or a package manager adds `~/.local/bin/tool` ahead of `/usr/bin/tool` after the shell already ran `tool`.
> Symptom: the old version keeps running in that shell, `type tool` says `tool is hashed (/usr/bin/tool)`, a fresh shell runs the new one.
> Fix: `hash -r` or `hash -d tool` (bash), `rehash` or `hash -r` (zsh), `PATH=$PATH` anywhere.
> Evidence: the lab's `shadow none` mode; ksh93 and posh are the exceptions because they search every time.

> [!warning] `command -p` and `hash -p` write to the table
> Trigger: `command -p ls` in a script that later expects the table to reflect only `PATH`; or `hash -p /opt/old/tool tool` in a startup file.
> Symptom: `/usr/bin/ls` appears in `hash`, and a pinned path to a deleted file fails with 127 and no search, because `hash -p` never stats it (`(bash-5.3 builtins/hash.def, hash_builtin)`: `phash_insert (w, pathname, 0, 0)`).
> Fix: pin only paths you control and re-verify with `hash -t`; treat `BASH_CMDS[name]=path` the same way, and remember that `unset 'BASH_CMDS[name]'` does not remove the entry.

> [!warning] Hashing in a subshell is lost
> Trigger: `while read f; do x=$(helper "$f"); done` where `helper` is on a long `PATH` and was never run in the parent shell.
> Symptom: every iteration scans `PATH` again, because each `$(...)` forks first and the entry dies with the child (lab: `contexts` mode, `cmdsub=no`).
> Fix: run `hash helper` once before the loop in bash, or resolve once with `helper_bin=$(command -v helper)` and call `"$helper_bin"`; at about a microsecond per absent directory this matters only on very long or remote `PATH`s.

> [!warning] Parsing the output of bare `hash`
> Trigger: a script greps `hash` for a path to learn where a command lives.
> Symptom: bash prints a `hits<TAB>command` header and counts, dash prints bare paths with an optional `*`, zsh prints `name=path`, and bash with an empty table prints `hash: hash table empty` on stdout; running `hash -t` or `type` changes the hit counts the next `hash` shows.
> Fix: POSIX leaves the format unspecified (`(POSIX.1-2024 XCU hash)`); use `command -v name`, and note that it also returns the hashed path rather than the first one on `PATH`.

> [!warning] `hash -r` in a portable script under `set -e`
> Trigger: `hash -r` as the first line of a script that may run under posh, which has no `hash` utility.
> Symptom: `hash: not found`, status 127, and the script exits under `set -e` (posh behavior is recorded in the shell matrix).
> Fix: `PATH=$PATH` (flush by assignment), or guard with `command -v hash >/dev/null 2>&1 && hash -r`.

> [!warning] A dot in PATH changes what a hashed entry means
> Trigger: `PATH=.:/usr/bin` or an empty element, a command first run from `/usr/bin`, and then a file of the same name created in the current directory.
> Symptom: in bash the `HASH_CHKDOT` flag makes the later `./tool` win over the hashed path, which is documented behavior and a trap; in dash a `cd` marks every entry for re-search, so the same script changes meaning with the directory.
> Fix: never keep `.` or an empty element in `PATH` for scripts (see Security and robustness).

Change-log evidence that the table is easy to get wrong: bash 3.2 changed `hash` to print nothing in POSIX mode when the table is empty and to write the message on stdout rather than stderr otherwise; bash 4.0 fixed "the check for the validity of a hashed command pathname that caused unnecessary hash table deletions and additions"; bash 4.2 fixed a command remaining in the table after `hash command` found nothing; bash 5.2 stopped `command -p` from looking in the table (all from the `CHANGES` file in the bash 5.3 tarball).

## Security and robustness

- The table maps a name to a path string, not to a file identity (no inode, no checksum), so replacing the file at that path, or a symlink target, changes what runs without any shell-visible event; only a vanished path is detected, and only by `execve` in default bash.
- `.` or an empty element in `PATH` lets a writable current directory shadow system commands; bash's `HASH_CHKDOT` check makes an existing `./name` win even over a remembered absolute path, and `EXECIGNORE` does not apply to full pathnames already in the table (`(bash-5.3 doc/bash.1)`, `EXECIGNORE`).
- `hash -p`, `BASH_CMDS`, and `set +h` are control points: a restricted shell therefore rejects an absolute path for `hash -p` and for a `BASH_CMDS` assignment and clears the table before it makes `PATH` read-only (`(bash-5.3 builtins/hash.def, hash_builtin)`, `(bash-5.3 variables.c, assign_hashcmd)`, and the 5.0-alpha change-log entry).
- The table is not inherited by `exec`ed programs and is not in the environment, so a child `bash` begins empty (measured); it is copied by `fork`, and an `ENOEXEC` script run gets the parent's entries.
- Scripts that run with elevated privilege should set `PATH` explicitly at the top, which also flushes the table, and call security-relevant tools by absolute path; the table is a convenience cache, not a trust anchor.
- For robustness, assume the shell may or may not search again after a failure, test the operation you need (`command -v`, an explicit `-x` check on a pinned path), and avoid depending on the exit status 127 as a signal that a command is missing, because a stale hash gives the same status and a message that names a path you never typed.

## The principal's view

The decision is whether to rely on, defend against, or ignore the table.
For interactive use, rely on it and keep `hash -r` in muscle memory; a shell that survived a package upgrade is the usual place the stale entry bites.
For shell programs, ignore it: do not call `hash`, do not read its output, and do not count on it for speed, because the measured saving is about a microsecond per absent directory against a few milliseconds for the `fork` and `exec` you cannot avoid.
Defend against it where it can change which binary runs: set `PATH` explicitly, which flushes it, resolve a critical dependency once with `command -v` and call the absolute path, and treat `hash -p` and `BASH_CMDS` as write access to the command namespace.
The trade-off in bash's design is deliberate: skipping the `stat` on every use is a historical optimization, and the cost is the stale-hit failure that POSIX mode and `checkhash` exist to remove at the price of one `stat` and `access` per command.
Choose `checkhash` for long-running interactive shells that outlive upgrades; the extra syscalls are invisible at human speed.
Switch tools when startup latency of a hot loop matters: a loop that forks `date` ten thousand times costs seconds in any shell regardless of hashing, and the fix is a builtin (`printf '%(%s)T'` in bash), `awk`, or a compiled helper, not `hash`.
When writing a shell yourself, store the index of the `PATH` element (dash's choice, which makes fall-through cheap) or the full path (bash, which makes `hash -p` and `BASH_CMDS` possible), validate with `access` on use if you can afford it (mksh, yash), and decide explicitly what a forked child may add to the table; see [[How-to-Write-a-Shell]].

## Interview questions

> [!question] L5: What does a shell do the second time you run the same external command, and why?
>
> > [!success]- Answer
> > It looks the name up in an in-memory table of command locations that it filled the first time, instead of calling `stat` on every `PATH` directory in order.
> > POSIX allows this ("may remember its location") and requires the table to be emptied when `PATH` is assigned (`(POSIX.1-2024 XCU 2.9.1.4)`).
> > The saving is one table probe per command against a `stat` per absent directory, about a microsecond each by the figure measured here.
> >
> > Follow-up: Name two ways to empty it portably.

> [!question] L5: Your shell still runs the old `tool` after you installed a new one in `~/.local/bin`, which is first in `PATH`: why, and what do you type?
>
> > [!success]- Answer
> > The shell remembered the old location from an earlier run, and nothing flushed it.
> > `hash -r` empties the table in bash, dash and zsh, and `PATH="$PATH"` does the same in every shell I ran, because any `PATH` assignment forgets.
> > `type tool` shows `tool is hashed (...)` in bash, which is the confirming symptom.
> >
> > Follow-up: Why does a freshly started shell not have the problem?

> [!question] L5: Why does `hash -r` run as `nohup hash -r` or via `find -exec` do nothing useful?
>
> > [!success]- Answer
> > The table lives in the shell process, and an external process has its own, so it cannot affect the caller.
> > POSIX makes `hash` intrinsic for that reason and names these two examples in the `hash` page's application usage.
> > The lab runs `env sh -c 'hash -r'` and checks the parent's entry survives.
> >
> > Follow-up: Which shell has no table to flush at all?

> [!question] L6: Predict the output of this script under bash and under dash.
>
> ```sh
> d=$(mktemp -d); mkdir "$d/a" "$d/b"
> for x in a b; do printf '#!/bin/sh\necho %s\n' "$x" >"$d/$x/t"; chmod +x "$d/$x/t"; done
> PATH=$d/a:$d/b:/usr/bin:/bin
> t
> rm "$d/a/t"
> t; echo "status=$?"
> ```
>
> > [!success]- Answer
> > Both print `a` first.
> > Bash 5.3 (non-POSIX mode) then prints an error naming `.../a/t: No such file or directory` and `status=127`, because it executes the remembered path and `execve` fails.
> > dash prints `b` and `status=0`: its `shellexec` continues down the later `PATH` entries when `execve` returns `ENOENT`.
> > Under `bash --posix`, `shopt -s checkhash`, or macOS `/bin/sh`, bash prints `b` too, because it stats the remembered file first (`(bash-5.3 findcmd.c, search_for_command)`).
> >
> > Follow-up: What does `hash` show afterwards in dash, and why does that matter?

> [!question] L6: This script installs a tool and then reports the old version, so debug it.
>
> ```bash
> #!/bin/bash
> mytool --check || exit 1
> install -m 0755 build/mytool /usr/local/bin/mytool   # /usr/local/bin precedes /usr/bin in PATH
> mytool --version
> ```
>
> > [!success]- Answer
> > `mytool --check` hashed `/usr/bin/mytool`, and installing a copy earlier in `PATH` does not flush the table, so the second call still runs the old binary.
> > Fix: `hash -r` (or `hash -d mytool`) after `install`, or `PATH=$PATH`, or call `/usr/local/bin/mytool` by absolute path.
> > Do not "fix" it by sleeping or re-running: the table, not timing, is the cause.
> >
> > Follow-up: Would the script behave differently under `#!/bin/sh` on Debian, and why?

> [!question] L6: Why does `tool | cat` hash `tool` in the parent in dash but not in bash?
>
> > [!success]- Answer
> > dash's `evalpipe` calls `prehash` on every stage before it forks, so the lookup happens in the parent (`(dash-0.5.12 src/eval.c, prehash)`).
> > bash forks first and runs `execute_disk_command`, with its `search_for_command` call, in the child, so the entry lands in a table that is discarded.
> > The same is true for bash `$(...)`, `( )` and `&`; only a command evaluated in the shell itself, including `{ ...; } >file`, populates its table.
> >
> > Follow-up: How would you warm the table before a loop of command substitutions?

> [!question] L6: What exactly do `hash -p /bin/echo e` and `hash -p /nonexistent ghost` do in bash, and what can go wrong?
>
> > [!success]- Answer
> > Both call `phash_insert` with the given path and return 0; neither checks that the file exists (`(bash-5.3 builtins/hash.def, hash_builtin)`).
> > `ghost` then fails at `execve` with 127 and `No such file or directory` in default bash, or `command not found` in POSIX mode, where the stored path is stat'ed first and dropped.
> > The hashed name, not the file's name, becomes `argv[0]`, so on Alpine, where `/bin/echo` is a link to BusyBox, `hash -p /bin/echo myecho; myecho pinned` prints `myecho: applet not found` instead of `pinned` (lab).
> > The only validation is yours, with `hash -t` or `test -x`.
> >
> > Follow-up: Which `BASH_CMDS` operation is not the inverse of assignment?

> [!question] L7: dash stores the index of the `PATH` element and bash stores the path string, so compare the designs.
>
> > [!success]- Answer
> > An index makes the entry tiny and lets `shellexec` resume the search from that element on failure, so a vanished file falls through to the next copy at no cost, and `cd` can mark relative entries for re-search with one flag (`hashcd`).
> > A path string supports `hash -p`, `BASH_CMDS`, `hash -l`, relative paths, and `type`'s `is hashed (path)` without re-deriving anything, but it cannot fall through and so needs `checkhash` or POSIX mode to be safe.
> > zsh does both: a pointer into the `path` array, or a full path with the `HASHED` flag, and it rechecks earlier relative elements on each lookup.
> >
> > Follow-up: Which of the two makes the stale-entry case silent, and is silent good?

> [!question] L7: Design the invalidation for the command table of a long-lived shell used as a daemon supervisor.
>
> > [!success]- Answer
> > Flush on every `PATH` assignment (required), keep the table per process and copy it on fork only if lookups in children are expected to pay off, validate the stored file with `access(2)` on use as mksh and yash do or re-search on `ENOENT` as dash does, and never trust a stored path across a privilege change.
> > Count what you cache: a path string without identity cannot detect a replaced file, so a daemon that must not run a swapped binary should resolve once and `execve` by file descriptor or an absolute path under its own control.
> > Expose the table (`hash`, `hits`) as diagnostics only, and make inspecting it free of side effects, unlike bash where `type` and `command -v` increment the counter.
> >
> > Follow-up: What would you do about `.` in `PATH`?

> [!question] L7: Someone proposes `hash` calls at the top of every script to "speed it up". Respond.
>
> > [!success]- Answer
> > Measure first: one absent `PATH` directory costs about a microsecond and a `fork` plus `exec` a few milliseconds on the machine used here, so a normal `PATH` saves tens of microseconds per command, below the noise.
> > It also adds a portability hazard (`hash` is absent in posh and its output differs everywhere) and a staleness hazard (default bash reports 127 for a moved file).
> > The real costs in a hot shell loop are forks, so use builtins, `read`, `printf`, or one `awk` process; keep `hash name` only to pin a command before a loop of `$(...)` forks where `PATH` is long.
> >
> > Follow-up: When would hashing matter measurably, and how would you prove it?

## Related

Prerequisites: [[Variable-Contexts-and-Exported-Functions]]

Next: [[Debugging-Bash-with-lldb]]

See also: [[Command-Search-and-PATH]], [[Command-Execution-in-execute_cmd-c]], [[The-Fork-Decision-and-Exec-Optimization]], [[Subshells-and-the-Execution-Environment]], [[Shell-Options-shopt]], [[The-set-Builtin-and-Shell-Options]], [[Environment-Variables-and-Inheritance]], [[Aliases]], [[How-to-Write-a-Shell]]

## Further reading

- POSIX.1-2024 `hash`: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/hash.html - the utility's contract, its intrinsic status, and the `PATH="$PATH"` equivalence.
- POSIX.1-2024 Shell Command Language, 2.9.1.4 Command Search and Execution: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the one paragraph that permits remembering and demands a repeat search on failure.
- bash 5.3 source: https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz - read `hashcmd.c`, `hashlib.c`, `findcmd.c` (`search_for_command`), `builtins/hash.def`, and `execute_cmd.c` (`execute_disk_command`, `shell_execve`).
- bash manual page (`doc/bash.1` in the tarball) - `hash`, `checkhash`, `BASH_CMDS`, and the command-execution paragraph about scripts keeping remembered locations.
- dash 0.5.12 `src/exec.c` and `src/eval.c`: https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c?h=v0.5.12 - the index-based table, `hashcd`, and `prehash` for pipelines.
- BusyBox 1.37.0 `shell/ash.c` (tarball: https://busybox.net/downloads/busybox-1.37.0.tar.bz2) - the same design inherited from dash, with `CMDTABLESIZE` 31.
- zsh 5.9 `Src/exec.c`, `Src/hashtable.c`, `Src/params.c`: https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c - `findcmd`, `hashcmd`, `hashdir`, and the `path` assignment hook.
- ksh93u+m 1.0.10 `sh/path.c` and `sh/xec.c`: https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh/path.c - tracked aliases and the flag that skips them.
- mksh R59 `exec.c`, `main.c`, `var.c`: https://raw.githubusercontent.com/MirBSD/mksh/mksh-R59/exec.c - `findcom`, `flushcom`, and `trackall`.
- yash 2.58.1 `path.c`: https://raw.githubusercontent.com/magicant/yash/2.58.1/path.c - `get_command_path` revalidation and the `hash` builtin.
