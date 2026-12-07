---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/hash.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/command.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getconf.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/confstr.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html"
  - "https://github.com/uutils/coreutils/tree/main/src/uu"
  - "https://raw.githubusercontent.com/apple-oss-distributions/shell_cmds/main/path_helper/path_helper.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/shell_cmds/main/path_helper/path_helper.8"
  - "https://raw.githubusercontent.com/apple-oss-distributions/Libc/main/gen/FreeBSD/exec.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/Libc/main/include/paths.h"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/params.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/exec.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/hashtable.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Doc/Zsh/options.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Doc/Zsh/params.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Doc/Zsh/builtins.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Doc/Zsh/files.yo"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=posix/execvpe.c;hb=HEAD"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=sysdeps/unix/confstr.h;hb=HEAD"
  - "https://git.musl-libc.org/cgit/musl/plain/src/process/execvp.c"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man3/exec.3.html"
  - "https://www.sudo.ws/docs/man/sudoers.man/"
  - "https://cveawg.mitre.org/api/cve/CVE-2010-1646"
  - "https://fishshell.com/docs/current/cmds/fish_add_path.html"
  - "https://src.fedoraproject.org/rpms/setup/raw/rawhide/f/profile"
  - "https://mise.jdx.dev/dev-tools/shims.html"
---

# PATH Management and path_helper

> [!summary] Claim
> `PATH` is an ordered, unvalidated string whose order is the only precedence mechanism a Unix system has, so it has to be assembled once, from declared sources, by one owner, and kept free of empty, relative, duplicate, and stale entries - and on macOS the first owner is `path_helper`, which puts the system directories in front of whatever `PATH` your startup files already built.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `PATH` is a colon-separated list of directory prefixes searched left to right, and the first executable match wins; on macOS a login shell runs `eval` on the output of `/usr/libexec/path_helper -s`, which prints a `PATH=...; export PATH;` built from `/etc/paths`, then `/etc/paths.d/*`, then the `PATH` it inherited.
- Rule: build `PATH` in one place that runs once per login, make every edit idempotent (skip an entry already present, never blindly prepend), allow only absolute directory names, and use `$HOME` rather than `~` inside quotes.
- Trap: because `path_helper` appends your inherited entries after the system ones, anything you prepended before it runs (in `~/.zshenv`, in a parent `tmux` or IDE environment) ends up behind `/usr/bin`; and an empty entry (`PATH=$PATH:` or `PATH=:$PATH`) silently puts the current directory in the search list.
- Portability fact: `path_helper` exists only on macOS; the lookup rules (left to right, empty entry means the current directory, hash table cleared when `PATH` is assigned) are POSIX, but bash alone expands a literal `~` inside `PATH` when it searches, and zsh alone ties a `path` array to `PATH`.
- When not to use it: `path_helper` and dotfile `PATH` edits are the wrong tool for per-project toolchains (use [[direnv]], a shim manager, or Nix) and for privileged or security-sensitive scripts, which must pin `PATH` themselves instead of trusting the caller's.

## Mental model

```mermaid
flowchart TD
  A["/etc/paths<br/>base list"] --> P["path_helper -s<br/>read, escape, de-duplicate"]
  B["/etc/paths.d/*<br/>one level, regular files<br/>numeric-prefix order"] --> P
  C["inherited PATH<br/>from the parent process"] -->|"appended last,<br/>unescaped, empties dropped"| P
  P --> D["stdout:<br/>PATH=...; export PATH;"]
  D -->|"eval in /etc/profile<br/>or /etc/zprofile"| E["login shell PATH"]
  E --> F["~/.zprofile, ~/.profile<br/>user edits come last"]
  F --> G["shell command lookup<br/>left to right, hash table"]
  F --> H["children inherit PATH<br/>execvp searches the same list"]
  G -->|"PATH assigned"| I["hash table cleared"]
```

The three inputs at the top are all strings the system reads from disk or from the environment, and `path_helper` merges them with the system files first, so the arrow from the inherited `PATH` is the one that loses priority.
Its single output is a line of shell code, not an environment change, which is why the profile has to `eval` it: a child process cannot change its parent's variables.
Once the login shell holds the result, your own startup files edit it, every child inherits it through the environment, and two different searchers walk it: the shell's own lookup (with a hash table) and the C library's `execvp` in every program that spawns a command by name.
The last arrow is the part people forget: assigning `PATH` throws away every remembered command location, so an edit is visible immediately, but a new binary installed in an earlier directory is not seen until something assigns `PATH` or runs `hash -r`.

## How it works

### What the standard guarantees about PATH

`PATH` "shall represent the sequence of path prefixes that certain functions and utilities apply in searching for an executable file" (POSIX.1-2024 XBD 8.3).
The prefixes are separated by colons, the list is searched from beginning to end, a slash is inserted between a non-empty prefix and the file name unless the prefix already ends in one, and the first file with execute permission wins (POSIX.1-2024 XBD 8.3).
A name containing a slash is never searched for in `PATH` (POSIX.1-2024 XBD 8.3).
A zero-length prefix is a "legacy feature that indicates the current working directory", written as `::`, a leading colon, or a trailing colon, and a strictly conforming application is told to write `.` instead (POSIX.1-2024 XBD 8.3).
If `PATH` is unset or null, or a prefix contains a percent sign, the search is implementation-defined (POSIX.1-2024 XBD 8.3), which is the hook dash uses for its `%builtin` and `%func` entries (dash `exec.c`, `padvance_magic`).
Notice what is absent: the standard does not say a prefix must exist, must be absolute, must be unique, or that a `~` means anything.
Every one of those properties is therefore your responsibility, and every deviation is legal input that a shell or a library will act on.

Two different programs read this variable.
The shell reads it for command search (POSIX.1-2024 XCU 2.9.1.4), remembers where it found each name, and when it finds a match runs the file through the equivalent of `execl()` with the found pathname (POSIX.1-2024 XCU 2.9.1.6).
Any other program that calls `execvp` or `execvpe` does the same walk itself inside libc.
The detailed lookup order (functions, built-ins, `PATH`) and the 126 versus 127 exit statuses belong to [[Command-Search-and-PATH]]; the attack side belongs to [[PATH-Hijacking]].
This note is about the other half: how the string gets its value.

### The libc walk and its default

glibc `__execvpe_common` in `posix/execvpe.c` reads `getenv("PATH")` and, if it is unset, substitutes `CS_PATH`, which `sysdeps/unix/confstr.h` defines as `/bin:/usr/bin`.
For each entry it builds `entry + '/' + file` (and omits the slash when the entry is empty, so an empty entry yields a bare relative name that resolves against the current directory), calls `execve`, and treats `ENOENT`, `ESTALE`, `ENOTDIR`, `ENAMETOOLONG`, `ENODEV`, and `ETIMEDOUT` as "try the next entry".
`EACCES` is remembered, so that if nothing else works the caller sees "permission denied" rather than "not found"; any other error aborts the search, because it means a file was found but could not be run.
An entry longer than `PATH_MAX - 1` bytes is skipped, and a file name longer than `NAME_MAX` fails with `ENAMETOOLONG` before any entry is tried.
musl's `__execvpe` in `src/process/execvp.c` has the same shape with a different fallback, `/usr/local/bin:/bin:/usr/bin`, when `PATH` is unset, and a narrower set of errors that continue the search: only `ENOENT`, `ENOTDIR`, and a remembered `EACCES`.
Apple's `execvPe` in `Libc/gen/FreeBSD/exec.c` uses `_PATH_DEFPATH`, which `paths.h` defines as `/usr/bin:/bin`, and its comment says that "double, leading and trailing colons mean the current directory".
The Linux `exec(3)` page adds the history: older glibc searched the current directory first by default, glibc 2.24 dropped it by accident, and the page says this is considered mildly beneficial and will not be reverted (as of 2026-11).
The practical consequence is that a cost model for a lookup miss is simple: one `execve` attempt per entry in the library, one `stat` per entry in the shell (bash `find_in_path_element` calls `file_status` on each candidate), so a long `PATH` makes every misspelled or optional command slower by a constant per entry.

### The shell's side: hash table and invalidation

POSIX allows a shell to remember where it found a utility "and need not search for the utility again unless the `PATH` variable has been the subject of an assignment", and requires it to repeat the search if the remembered location fails (POSIX.1-2024 XCU 2.9.1.4).
The `hash` utility's text says the remembered list "shall be cleared when the contents of the `PATH` environment variable are changed", and its application usage notes that `PATH="$PATH"` achieves the effect of `hash -r` portably (POSIX.1-2024 XCU hash).
The implementations hang the flush on the variable itself:

- bash registers `sv_path` as the hook for `PATH`, and `sv_path` calls `phash_flush()` (bash-5.3 `variables.c`, `sv_path`); `search_for_command` in `findcmd.c` consults the table first unless `PATH` is set in the temporary environment of that one command.
- dash's `changepath` runs before the new value takes effect and calls `clearcmdentry`, which drops every normal command entry from a table of 31 buckets (dash `exec.c`, `changepath`, `clearcmdentry`, `CMDTABLESIZE`).
- zsh's `arrfixenv` empties `cmdnamtab` whenever the array being assigned is `path` (zsh `params.c`, `arrfixenv`), and then refills it by scanning directories: `hashcmd` skips any `PATH` entry that does not start with a slash, and `hashdir` skips relative directories (zsh `exec.c`, `hashcmd`; `hashtable.c`, `hashdir`), which matches the documented rule that "directories named by relative path are not scanned for hashing" (zsh `params.yo`, `path`).

The sibling lab for [[Command-Search-and-PATH]] shows the user-visible symptom, and this note's lab asserts the same facts (worked example below): a command installed in an earlier directory is invisible until `PATH` is assigned again, even to the same value.
bash additionally has `checkhash`, which makes it re-search when a hashed file has disappeared (bash.1, `shopt` `checkhash`), and the hash itself is the subject of [[Command-Hashing]].

### path_helper: what it reads, in what order

`path_helper` is a small C program in Apple's `shell_cmds` project that the macOS manual page says "should not be invoked directly" and "is intended only for use by the shell profile" (`path_helper.8`).
On this host `/etc/profile` runs `eval` on the backquoted command `/usr/libexec/path_helper -s` when the file is executable, `/etc/csh.login` does the same with `-c`, and the copy of `/etc/zprofile` that nix-darwin saved as `/etc/zprofile.before-nix-darwin` has the same line as `/etc/profile` (as of 2026-11).
The live `/etc/zprofile` on this host is a nix-darwin generated file that does not call it, so a machine managed that way has to call it elsewhere or do without.
It reads these inputs in this order (`path_helper.c`, `construct_path`):

1. The file `/etc/paths`, one directory per line.
2. Every regular file directly inside `/etc/paths.d`, sorted by `find_compare`: when both names start with digits they compare by the number, then by the remainder with `strcoll`; otherwise by `strcoll` on the whole name.
3. The entries of the `PATH` environment variable it was started with, split at colons.

The roots are opened with `fts_open` using `FTS_PHYSICAL | FTS_XDEV`, and the loop keeps only entries whose `fts_info` is `FTS_F`, skipping everything else at depth 1 or deeper.
The consequences were measured on this host's shipped binary (macOS 27.3, 2026-11-28) using the test hook it supports: when `PATH_HELPER_ROOT` is set in the environment, the program prefixes both locations with it (`path_helper.c`, `construct_path`), which lets a scratch tree stand in for `/etc`.
With that hook, a symbolic link inside `paths.d` is not read, a subdirectory is not descended into, a hidden file such as `.dot` is read and sorts first because `.` precedes digits, `09-a` sorts before `010-b` because 9 is less than 10, and a last line without a trailing newline is still read.
The lab's tree reproduces each of those cases and a differential test compares the real binary with a model of it byte for byte.

Each line is passed through `read_segment`, which backslash-escapes exactly three characters, the double quote, the single quote, and the dollar sign, and stops at the newline.
Backquotes and backslashes are not escaped.
`append_path_segment` skips an empty segment and skips a segment that already occurs as a whole colon-delimited element, using a `strstr` loop with a boundary check, so duplicate suppression is an exact string comparison with no trailing-slash or symlink normalisation.
After the files, the inherited `PATH` is split on colons and fed through the same `append_path_segment`, with no escaping, so an empty element of the inherited value is dropped and each surviving element lands after every system entry.
`MANPATH` is handled the same way with `/etc/manpaths` and `/etc/manpaths.d`, but only if `MANPATH` is already set in the environment; the sh-style output appends a colon (`MANPATH="...:"`) and the csh-style output writes the colon outside the quotes (`setenv MANPATH "...":;`).
The output style is chosen by `SHELL`: `strstr(shell, "csh")` selects csh style anywhere in the string, although the manual page says "ends with", and `-c` or `-s` overrides it (`path_helper.c`, `main`).
A bad option or an operand prints `usage: path_helper [-c | -s]` with no newline and exits 1; for a bad option `getopt` first prints its own diagnostic, such as `path_helper: illegal option -- x` (measured on macOS 27.3).

The cost is one `fork` and `exec` of a 167424-byte binary per login shell: on this host 200 runs took 0.426 seconds against 0.324 seconds for 200 runs of `/usr/bin/true`, about half a millisecond each (one hand-run measurement, not asserted by the lab).
That is cheap enough that the real cost of `path_helper` is not time but order, covered next.

### Why the order matters: path_helper demotes your entries

Because the system files are written first and the inherited `PATH` last, the program is a reordering step, not an appending step, whatever the manual page's wording "appends their contents to the `PATH`" suggests.
Take a user `PATH` of `/home/u/bin:/usr/bin` and a system list of `/usr/bin` and `/bin`: the output is `/usr/bin:/bin:/home/u/bin`.
Your directory moved from first to last, and `/usr/bin` moved to the front.
This is deterministic and it is idempotent in the benign case (the lab runs it twice and gets the same string), which is why a second login shell inside `tmux`, which inherits the already-processed value, shows the same order as the first.
It is also why the common recipe "set `PATH` in `~/.zshenv`" fails for login shells on macOS: zsh reads `zshenv` and `$ZDOTDIR/.zshenv` first and the login-only `zprofile` files after them (zsh `files.yo`), so `path_helper` runs afterwards and demotes what `.zshenv` built, while a non-login shell never runs it at all, so the same file gives a different order depending on how the shell was started.
The decision table of which file runs in which mode is [[Startup-File-Decision-Table]], with [[Zsh-Startup-Files]] and [[Bash-Startup-Files-and-Modes]] for the per-shell detail.
The fix is structural, not clever: put user edits in the last login-time file (`~/.zprofile` or `~/.profile`), after `path_helper`, so that "system first, then me" is the order you actually wanted.

### Idempotent edit idioms

Every unguarded `PATH=$dir:$PATH` in a file that can be sourced twice grows `PATH` by one copy of `$dir` per source.
The portable guard is a `case` on the colon-wrapped value, which needs no fork and no `IFS`:

```sh
case ":$PATH:" in
  *":$dir:"*) ;;
  *) PATH=$dir:$PATH ;;
esac
```

Fedora's `/etc/profile` has the same idea as a function, `pathmunge`, which skips a directory already present, returns without a change for any directory that is a symbolic link (`[ -h "$1" ]`, commented as a compat symlink), takes an optional `after` argument, and gives root `/usr/sbin` and `/usr/local/sbin` at the front while ordinary users get them at the end (Fedora `setup` package, `profile`, as fetched 2026-11-28).
Note the design difference from `path_helper`: `pathmunge` leaves an existing entry where it is, so it cannot move a directory forward, while this note's lab library moves it to the front on `path_prepend` so that the call states the precedence you want.
fish makes the same choice the other way: `fish_add_path` normalises with `realpath` (making relative paths absolute but not resolving symlinks), ignores directories that do not exist, leaves an existing entry in place unless `--move` is given, and stores the result in the universal variable `fish_user_paths` so it persists (fish documentation, `fish_add_path`).
zsh has the idempotence built in: `typeset -U path` keeps only the first occurrence of each element, and "the flag takes effect on assignment" (zsh `builtins.yo`, `typeset -U`).
Because the type of the variable being assigned decides, the same manual recommends setting it on both interfaces, `typeset -U PATH path`, so that an assignment to the scalar is de-duplicated too (zsh `builtins.yo`).
In native zsh the lowercase array `path` is tied to the scalar `PATH`.
The source `params.c` ties them in the table that applies to native zsh, and keeps a separate table, `special_params_sh`, whose comment says these are alternative versions of the colon-separated path parameters for sh emulation that do not link to the array versions, so `zsh --emulate sh` has no `path` array at all (zsh `params.c`).

The lab's `pathlib.sh` is the portable equivalent for shells that lack arrays.
It never forks, and it enforces a policy: an entry must be absolute and must not contain a colon, so an empty entry, a relative entry, and a literal `~` can never be introduced, and every rebuild drops empty entries.

### The default PATH when nothing sets one

When `PATH` is absent from the environment, each program supplies its own default, and they differ.
Measured on this host on 2026-11-28 with `env -i`: macOS `/bin/bash` (3.2.57) gives `/usr/gnu/bin:/usr/local/bin:/bin:/usr/bin:.`, Homebrew's dash gives `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`, and `zsh -f` gives `/bin:/usr/bin:/usr/ucb:/usr/local/bin`.
The upstream bash 5.3 default in `config-top.h` (`DEFAULT_PATH_VALUE`) is `/usr/local/bin:/usr/local/sbin:/usr/bin:/usr/sbin:/bin:/sbin:.`, where the comment above it reads "The default value of the PATH variable", and its `#ifndef` guard lets a build or a distribution override it.
Both bash defaults end in `.`, which means a bash started with no `PATH` searches the current directory last.
`command -p` uses a different list again: bash takes it from `confstr(_CS_PATH)` and falls back to `CS_PATH` or to `STANDARD_UTILS_PATH` (`/bin:/usr/bin:/sbin:/usr/sbin`) only if that is unavailable (bash-5.3 `general.c`, `conf_standard_path`; the constant is in `config-top.h`), and POSIX defines the portable way to get it, `command -p getconf PATH` (POSIX.1-2024 XCU command).
`confstr` with `_CS_PATH` "returns a string that can be used as a `PATH` environment variable setting that will reference the standard shell and utilities" (POSIX.1-2024 XSH confstr).
On macOS that string is `/usr/bin:/bin:/usr/sbin:/sbin` (measured), which is also Apple's `_PATH_STDPATH`.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| `path_helper` roots and depth | `/etc/paths` and `/etc/paths.d`, regular files one level deep, no symlinks | `path_helper.c`, `construct_path` (main, fetched 2026-11-28); symlink, subdirectory, and dotfile behavior measured on macOS 27.3 |
| Escaped characters in file lines | 3: double quote, single quote, dollar sign | `path_helper.c`, `read_segment` |
| This host's inputs and output | 6 lines in `/etc/paths`, 6 files in `/etc/paths.d`; under `env -i` 14 resulting entries and 449 bytes of output, more with an inherited `PATH` appended | measured by hand 2026-11-28, macOS 27.3; not asserted by the lab |
| Cost of one `path_helper -s` | about 0.5 ms above a `true` baseline (0.426 s versus 0.324 s for 200 runs) | one hand-run measurement 2026-11-28; not asserted by the lab |
| `path_helper` binary size | 167424 bytes | `ls -l` on this host, 2026-11-28 |
| Unset-`PATH` default, glibc `execvp` | `/bin:/usr/bin` | `sysdeps/unix/confstr.h`, `CS_PATH`, used by `posix/execvpe.c` |
| Unset-`PATH` default, musl `execvp` | `/usr/local/bin:/bin:/usr/bin` | `src/process/execvp.c` |
| Unset-`PATH` default, Apple `execvp` | `/usr/bin:/bin` | `Libc` `paths.h`, `_PATH_DEFPATH`, used by `gen/FreeBSD/exec.c` |
| Unset-`PATH` default, shells | bash 3.2.57 (macOS): `/usr/gnu/bin:/usr/local/bin:/bin:/usr/bin:.`; dash (Homebrew): `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin`; `zsh -f`: `/bin:/usr/bin:/usr/ucb:/usr/local/bin` | measured by hand 2026-11-28 with `env -i`; bash 5.3 upstream value in `config-top.h` |
| `getconf PATH` on macOS | `/usr/bin:/bin:/usr/sbin:/sbin` | measured 2026-11-28; the lab asserts that it contains `/usr/bin` or `/bin` and starts with a slash |
| dash command hash table | 31 buckets | dash `exec.c`, `CMDTABLESIZE` |
| One `PATH=...` environment string on Linux | at most `MAX_ARG_STRLEN`, 32 pages (131072 bytes with 4 KiB pages), counting the `PATH=` prefix and the terminating null byte | `execve(2)` states the 32-page per-string limit; the byte count is that times the page size |
| `execvp` entry length | entries of `PATH_MAX` bytes or more are skipped; names over `NAME_MAX` fail with `ENAMETOOLONG` | glibc `posix/execvpe.c`, musl `src/process/execvp.c` |
| Cost of a lookup miss | one `execve` attempt per entry in glibc and musl `execvp`; one `stat` per entry in bash | `execvpe.c`, `execvp.c`, bash-5.3 `findcmd.c` |
| Lab | 23 tests, all passing under bash 5.3.15, bash 3.2.57, zsh 5.9.2, `zsh --emulate sh`, dash, and ksh93u+ 2012-08-01 | produced by the lab on 2026-11-28; the full matrix run belongs to the integrator |

All values are as of 2026-11.

## Portability

| Shell | Empty entry searches the current directory | Literal `~` in `PATH` during the shell's own lookup | A new command in an earlier directory is seen without a refresh | `PATH=$PATH` refreshes the hash | `path` array tied to `PATH` |
| --- | --- | --- | --- | --- | --- |
| POSIX sh | legacy feature, applications must write `.` (XBD 8.3) | not specified | may remember and need not search again (XCU 2.9.1.4) | yes, the list "shall be cleared" when `PATH` changes (XCU hash) | no |
| bash 3.2.57 (macOS `/bin/bash`) | yes (lab) | expanded, also in POSIX mode (measured) | no, stale (lab) | yes (lab) | no |
| bash 5.3.15 | yes (lab) | expanded outside POSIX mode, not in POSIX mode (measured; `findcmd.c`) | no, stale (lab) | yes (lab) | no |
| zsh 5.9.2 native | yes (lab) | not expanded (measured) | no, stale (lab) | yes (lab) | yes (lab, `params.c`) |
| `zsh --emulate sh` | yes (lab) | not expanded (measured) | no, stale (lab) | yes (lab) | no, `PATH` is a plain variable (lab, `params.c`) |
| dash (Homebrew build) | yes (lab) | not expanded (measured) | no, stale (lab) | yes (lab) | no |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | yes (lab) | not expanded (measured) | yes, no stale entry (lab) | not observable, always fresh (lab) | no |
| ksh93u+m 1.0.10 | yes (measured in the Debian shell matrix image; asserted by the lab) | not expanded (measured in the shell matrix) | yes, like ksh93u+ (measured in the shell matrix; lab) | not observable | no |
| mksh R59c (Debian) and R59 (Alpine), yash 2.58.1, BusyBox ash 1.37.0 | yes (measured in the shell matrix; asserted by the lab) | not expanded (measured in the shell matrix) | no, stale (measured in the shell matrix; lab) | yes (measured in the shell matrix; lab) | no |
| posh 0.14.1 | yes (measured in the shell matrix; asserted by the lab) | not expanded (measured in the shell matrix) | yes, posh keeps no command hash (measured in the shell matrix; lab) | not observable | no |

| Utility or library | Behavior | Evidence |
| --- | --- | --- |
| `path_helper` | exists only on macOS, at `/usr/libexec/path_helper`; honors `PATH_HELPER_ROOT` on macOS 27.3; no equivalent in GNU, BusyBox, or uutils (the uutils `src/uu` tree and workspace `Cargo.toml` list no `path_helper`, as of 2026-11) | the lab compares the real binary with its model when the file exists and asserts that the file is absent where it does not |
| glibc, musl, Apple `execvp` | empty entry means the current directory; a literal `~` is never expanded; unset `PATH` uses the library's own default | `execvpe.c`, `execvp.c`, `exec.c` as cited above; lab test for `env` and `~` |
| `env` (any implementation) | calls `execvp`, so it never expands a `~` in `PATH` | lab, all families, via the external `env` |
| `getconf PATH` | macOS prints `/usr/bin:/bin:/usr/sbin:/sbin`; glibc's `_CS_PATH` is `/bin:/usr/bin`; the lab asserts only that the value is absolute and names `/usr/bin` or `/bin` | measured on macOS; `confstr.h`; lab |
| Fedora `/etc/profile` | defines `pathmunge` for idempotent edits | Fedora `setup` `profile`, fetched 2026-11-28 |
| fish `fish_add_path` | normalises, ignores missing directories, persists through a universal variable | fish documentation |

Two portability notes that no table cell can carry.
First, macOS `/bin/ksh` (ksh93u+ 2012-08-01) fails `command -p getconf PATH` with status 127 when that is the first command of a `-c` string, and succeeds when it is preceded by a command substitution or runs inside a function (measured here, cause not investigated), so the lab captures the value before using it.
Second, in this host's bash 5.3.15 an in-script assignment `HOME=/tmp` did not change what a bare `~` expands to (it kept the passwd home), while bash 3.2.57 did follow the assignment; the cause is not investigated here, and the lab passes `HOME` through the environment instead.

## Worked example

The lab is [lab](../labs/21-path-management-and-path_helper/).
It contains `pathlib.sh` (the editing library), `path_helper_lib.sh` and `path_helper_sim.sh` (a POSIX sh model of the real tool), `path_audit.sh` (a linter for `PATH` values), and `path.bats` (23 tests).

The editing library, `path_prepend` and `path_has`, is the verbatim core:

```sh
# path_has DIR: succeed when DIR is exactly one of the entries of PATH.
path_has() {
  case ":$PATH:" in
    *":$1:"*) return 0 ;;
    *) return 1 ;;
  esac
}

# path_prepend DIR: put DIR first; an existing copy is moved, so the entry is never duplicated.
path_prepend() {
  path__valid "$1" || return 1
  path__build remove "$1" drop none
  case $path__n in
    0) PATH=$1 ;;
    *) PATH=$1:$path__out ;;
  esac
}
```

The library uses `case` instead of `[` because yash 2.58.1 finds its `[`, `test`, `echo`, and `printf` builtins only while `PATH` holds a file of that name, so with `PATH=/a:/b:/c` every `[` failed with ``no such command `['`` (measured in the Alpine shell matrix image); the `path_helper` model runs `test` through `command -p` instead.
The first test runs this in the shell under test and asserts three lines (`command -p printf` because posh 0.14.1 and mksh R59 have no `printf` builtin and yash needs one on `PATH`, so with `PATH=/a:/b:/c` a plain `printf` is not found there; the `path_helper` model prints the same way, measured in the shell matrix images):

```sh
. ./pathlib.sh
PATH=/a:/b:/c
path_prepend /c; command -p printf "%s\n" "$PATH"
path_prepend /d; command -p printf "%s\n" "$PATH"
path_prepend /d; command -p printf "%s\n" "$PATH"
```

```text
/c:/a:/b
/d:/c:/a:/b
/d:/c:/a:/b
```

The model of `path_helper` is exercised on a scratch tree shaped like `/etc`: `paths` holds `/usr/local/bin`, `/usr/bin`, a blank line, and `/bin`; `paths.d` holds `3-a`, `20-b`, `50-nonl` (no trailing newline), `100-z` (a path with a double quote and a dollar sign), `101-sq` (an apostrophe), `.dot`, `Y-name`, `x-name`, a symlink, and a subdirectory.
With `PATH` set to `/usr/bin:/home/u/bin:/opt/a::/rel` the test asserts exactly this output (the same string the real macOS binary prints for the same tree, which a second test checks on a macOS host):

```text
PATH="/usr/local/bin:/usr/bin:/bin:/opt/dot:/opt/a:/opt/b:/opt/nonl:/opt/z\"q\$HOME:/opt/it\'s:/opt/Y:/opt/x:/home/u/bin:/rel"; export PATH;
```

Read it as a checklist.
The blank line and the empty `::` element are gone, `/usr/bin` appears once, the symlink and the subdirectory contributed nothing, `.dot` is first among the `paths.d` entries, `3-a` precedes `20-b`, and the user's `/home/u/bin` has moved behind every system entry.
The audit script is run on a `PATH` value with each hazard in it (an existing, a duplicated, a missing, an empty, two relative, a tilde, a world-writable, and a sticky directory), where `<tmp>` stands for the test's scratch directory:

```text
duplicate 2 <tmp>/ok
missing 3 <tmp>/gone
empty 4 (empty)
relative 5 bin
relative 6 .
tilde 7 ~/x
writable 8 <tmp>/ww
findings 7
```

The sticky directory (mode 1777) is deliberately not reported.
The captured run for the whole suite, from the bash 5.3.15 run on 2026-11-28, is:

```text
1..23
ok 1 path_prepend moves an existing entry to the front and never duplicates it
ok 2 path_append adds at the end once and leaves an existing entry where it was
ok 3 path_remove deletes exact entries only, not prefixes, suffixes, or substrings
ok 4 path_clean drops empty entries and keeps the first of each duplicate in order
ok 5 entries with spaces, glob characters, and a leading dash survive every edit unexpanded
ok 6 path_prepend and path_append refuse empty, relative, tilde, and colon-bearing directories
ok 7 an empty PATH entry searches the current directory in every shell, and path_clean ends that
ok 8 a remembered command location outlives a new earlier entry until PATH is assigned again
ok 9 path_helper model: system files first in order, then the incoming PATH, escaped as the real tool does
ok 10 path_helper model: the user's own earlier entries are demoted behind the system entries
ok 11 path_helper model: csh output is the default for a SHELL containing csh and -s overrides it
ok 12 path_helper model: MANPATH is touched only when it is set, and the sh form ends with a colon
ok 13 path_helper model: a bad option or an operand prints the usage line and fails
ok 14 the standalone path_helper_sim.sh runs under the shell under test and prints a PATH assignment
ok 15 path_helper model: re-running it on its own output is stable when no entry needs escaping
ok 16 path_helper model: a backtick in a system file is not escaped, so eval executes it
ok 17 path_helper model: an apostrophe is escaped to backslash-apostrophe, which a double-quoted eval keeps
ok 18 the real macOS path_helper and the model print byte-identical output on the same tree
ok 19 path_audit.sh reports empty, relative, tilde, duplicate, missing, and world-writable entries
ok 20 a literal tilde in PATH is never expanded by env, and only bash outside POSIX mode expands it for its own lookups
ok 21 native zsh ties the path array to PATH and typeset -U keeps the first of each entry; zsh as sh and other shells do not
ok 22 getconf PATH under command -p names the standard utility directories
ok 23 execvp falls back to a built-in default path when PATH is unset, and that default never includes the current directory
```

The model is a simplified model of the real tool, not a copy: it does not reproduce `strtol` quirks in the numeric prefix (a sign or leading blanks), numbers that overflow, a file the user cannot read, or `FTS_XDEV`, and it treats `MANPATH` as set only when non-empty because native zsh always has `MANPATH` set.

## Pitfalls

> [!warning] Your PATH edits are demoted behind the system directories
> Trigger: a login shell on macOS runs `path_helper` after your earlier startup code, for example when `PATH` is built in `~/.zshenv`, or a `tmux` server, IDE, or `launchd` job hands the shell a ready-made `PATH`.
> Symptom: `command -v python3` reports `/usr/bin/python3` although `~/bin` was prepended, and the same file gives a different order in a non-login shell, which never runs `path_helper`.
> Fix: make the edit in the last login-time file, `~/.zprofile` or `~/.profile`, which runs after `path_helper`, and have non-login contexts inherit rather than rebuild; a machine-wide directory belongs in a file under `/etc/paths.d`.
> Evidence: `construct_path` writes the system files first and the inherited `PATH` last; measured on macOS 27.3 with `PATH_HELPER_ROOT`, and asserted by lab tests 9 and 10.

> [!warning] An empty entry puts the current directory in your PATH
> Trigger: `PATH=$PATH:$EXTRA` with `EXTRA` empty or unset, `PATH=:$PATH`, or a `::` produced by a template.
> Symptom: running a command named like a file in whatever directory you are standing in, such as an `ls` dropped into a download folder; nothing in `echo "$PATH"` looks wrong except a stray colon.
> Fix: build with `${EXTRA:+:$EXTRA}`, run every rebuild through a function that drops empty entries (`path_clean`), and audit with `path_audit.sh`.
> Evidence: POSIX.1-2024 XBD 8.3 defines the zero-length prefix as the current directory; bash `get_next_path_element` replaces it with `.`; glibc `execvpe.c` omits the slash; lab test 7 shows every tested shell running a tool from the current directory, and lab test 9 shows the `path_helper` model dropping the empty element.

> [!warning] Every re-source grows PATH
> Trigger: `export PATH="$HOME/bin:$PATH"` in `~/.bashrc` or `~/.zshrc`, then `source ~/.bashrc`, or a nested shell that re-reads it.
> Symptom: `PATH` contains the same directory five times, lookups slow by a constant per copy, and an old directory stays in front after you "removed" it.
> Fix: guard with the `case ":$PATH:"` test, call an idempotent helper (`path_prepend`, `pathmunge`, `fish_add_path`), or use `typeset -U path` in zsh.
> Evidence: lab tests 1 and 2.

> [!warning] A quoted tilde works in bash and nowhere else
> Trigger: `PATH="~/bin:$PATH"` or `export PATH='~/bin:...'`, where the tilde is quoted, so the assignment did not expand it.
> Symptom: your interactive bash finds the tool, while `env tool`, `xargs`, `make`, `cron`, and a script run under dash or zsh say not found; the failure depends on who does the search.
> Fix: write `$HOME/bin` (or an unquoted `~/bin` at an assignment), and let `path_prepend` reject a leading `~`.
> Evidence: bash-5.3 `findcmd.c` expands it with `bash_tilde_expand` when `posixly_correct` is 0; measured on bash 3.2.57 (expands even in POSIX mode), bash 5.3.15, zsh, dash, and ksh93u+ on macOS, and on ksh93u+m, mksh, yash, posh, and BusyBox ash in the shell matrix, none of which expand it; `env` fails everywhere; lab test 20.

> [!warning] path_helper's escaping is incomplete, and it is not idempotent on special characters
> Trigger: a directory name containing an apostrophe, a backquote, a backslash, a dollar sign, or a double quote, in `/etc/paths.d` or in the inherited `PATH`.
> Symptom, measured with `PATH_HELPER_ROOT` on macOS 27.3 against a synthetic tree: an apostrophe becomes a literal backslash plus apostrophe in the resulting `PATH`, because a backslash before a single quote inside double quotes is kept; a backquote in a file line is not escaped, so the profile's `eval` runs it as a command substitution; and a second run in a nested shell whose inherited `PATH` contains a `"` or `$` writes the inherited element unescaped, so `eval` fails with a syntax error in bash ("unexpected EOF while looking for matching"), dash ("Unterminated quoted string"), and zsh ("unmatched").
> Fix: keep names in `/etc/paths.d` to letters, digits, dot, slash, hyphen, underscore, and space, treat the directory as root-controlled input, and never put `"`, `'`, a dollar sign, a backquote, or a backslash in any directory that must reach `PATH`.
> Evidence: `read_segment` escapes three characters; `append_path_segment` is called with unescaped inherited elements; lab tests 16 and 17 reproduce the backquote and apostrophe cases in the model, test 15 shows that the benign case is stable, and test 18 compares the model with the real binary; the failing second run was measured by hand against the real binary and is not asserted by the lab.

> [!warning] A new binary in an earlier directory is invisible until the hash is cleared
> Trigger: you install a newer tool into `~/bin` while a copy in `/usr/bin` has already been run in the same shell.
> Symptom: `tool --version` still prints the old version, `type tool` points at `/usr/bin/tool`, and a new terminal tab behaves correctly.
> Fix: `hash -r` (bash, dash, ksh, mksh, yash), `rehash` (zsh), or `PATH=$PATH`, which POSIX documents as the portable equivalent.
> Evidence: POSIX.1-2024 XCU hash; bash `sv_path`; dash `changepath`; zsh `arrfixenv`; lab test 8.

> [!warning] sudo throws your PATH away
> Trigger: a command that is in `~/bin` or a version-manager directory is run as `sudo cmd`, or a script relies on the caller's `PATH` and is later run under `sudo`.
> Symptom: `sudo: cmd: command not found`, while `which cmd` works.
> Fix: call the tool by absolute path, or deliberately configure it; `secure_path`, "if set, sudo will use this value in place of the user's `PATH` environment variable", is disabled by default according to the sudoers manual, so check the sudoers configuration of the host in question.
> Evidence: sudoers manual, `secure_path`; and the same feature had a bug, CVE-2010-1646, where an environment containing multiple `PATH` variables could bypass it in sudo 1.3.1 through 1.6.9p22 and 1.7.0 through 1.7.2p6.

> [!warning] A shell started with no PATH searches the current directory
> Trigger: `env -i bash -c cmd` or any wrapper that clears the environment and starts bash.
> Symptom: on macOS `/bin/bash` the default `PATH` is `/usr/gnu/bin:/usr/local/bin:/bin:/usr/bin:.`, so a file named like a command in the current directory runs last.
> Fix: pass an explicit `PATH` to `env -i`, as in `env -i PATH=/usr/bin:/bin cmd`.
> Evidence: measured on bash 3.2.57; `DEFAULT_PATH_VALUE` in bash-5.3 `config-top.h` ends in `.` too.

## Security and robustness

A `PATH` entry is a trust grant: every directory in it can substitute for any command name later in the list, and an attacker needs write access to one directory to win.
The inventory worth auditing is short.

- World-writable directories without the sticky bit: anyone can drop a file there; `path_audit.sh` reports them with `find -perm -0002 ! -perm -1000`, and it deliberately skips a sticky directory such as `/tmp`, where users cannot replace each other's files (lab test 19).
- Empty and relative entries: they make the current directory part of the search path, and POSIX says a strictly conforming application must not rely on them (POSIX.1-2024 XBD 8.3).
- Entries that do not exist: harmless until someone creates the directory, at which point they become live, so remove them rather than leave a landing strip; `path_audit.sh` reports them as `missing`.
- Duplicates and stale entries: not a hole by themselves, but they make the effective order hard to read, which is where mistakes hide.
- The inherited `PATH` across a privilege boundary: a setuid helper, a `sudo` rule without `secure_path`, or a cron job that trusts its caller inherits whatever the caller chose, and the sudo bug CVE-2010-1646 is the record of what happens when the replacement logic itself is wrong.

For scripts, the right default is to stop trusting the inherited value at the first line.
Pin `PATH` to the system's standard utilities, which POSIX gives you a way to ask for:

```sh
PATH=$(command -p getconf PATH) || PATH=/usr/bin:/bin
export PATH
```

The lab's `path_audit.sh` does exactly this before it runs `find`, so a hostile `PATH` passed to the audit cannot redirect the audit itself.
`command -p` also lets one command bypass the caller's `PATH` for a single invocation without changing the variable (POSIX.1-2024 XCU command), and an absolute pathname is the strongest form because the search never happens (POSIX.1-2024 XBD 8.3).

The `eval` in the profile is itself a small injection surface, and it is worth being exact about it.
The program's output is shell code assembled from root-owned files and from an inherited environment variable.
The files are trusted only as far as `/etc/paths.d` is root-controlled; a line containing a backquote runs as the user at login (lab test 16 writes ``/opt/inj/`command -p echo INJECTED` `` and shows `/opt/inj/INJECTED` in `PATH` instead of the literal text; `command -p` because yash would not find `echo` on the test's `PATH`).
The inherited `PATH` is copied through unescaped, so if a login shell is ever started with an attacker-chosen `PATH`, the quote and dollar characters in it are interpreted by the profile's `eval`; the inheritance chain for a normal login does not give an attacker that control, but a forwarded or injected environment would (for example one that a daemon passes through).
Neither case is a flaw in the idea of `path_helper`, but both are reasons to keep `/etc/paths.d` locked down, to avoid special characters in directory names, and to treat any code that `eval`s tool output as code you own.
The lab keeps the escaping behavior byte-compatible with the real tool precisely so that the tests document the gap rather than paper over it.

Robustness comes from making every edit a pure function of the current value: idempotent, order-explicit, and free of empty entries.
Prefer a library of five small functions that never fork (as in `pathlib.sh`) over repeated ad hoc `PATH=...` lines, because the functions can be tested and the ad hoc lines cannot.

## The principal's view

The decision is not "how do I add a directory" but "who owns `PATH` on this machine, and where is the one place that changes it".
On a fleet of developer machines the useful split has three layers: the system layer (`/etc/paths` and `/etc/paths.d` on macOS, `/etc/profile.d` or the distribution's `pathmunge` on Linux), the user layer (one block in the last login-time file, written with an idempotent helper and fed by the dotfile manager in [[Dotfiles-Managers]] or [[Nix-home-manager]]), and the project layer (an activation tool such as [[direnv]], a shim manager, or Nix, which change `PATH` on entering a directory and restore it on leaving).
The mise documentation frames the project-layer choice as a trade between shell activation, shims, and an explicit `mise exec`, and the trade-off is real: activation keeps `PATH` honest but only works where a shell hook runs, while shims work in editors and scripts but put one more directory in front of everything and make every call go through a wrapper.
The downside of any layered scheme is that order across layers is now policy, so write it down: system first, user second, project last is the usual answer, and `path_helper`'s "system first" ordering is only a problem when someone expected the opposite.

Keep `PATH` short and boring.
Each extra entry costs one failed attempt on every miss, makes the order harder to reason about, and is one more directory an attacker might target.
Prefer a version-manager shim directory over thirty per-tool directories, and prefer removing an entry to commenting why it is there.

Do not use `PATH` for what it cannot do.
If a script needs a specific binary, call it by absolute path or resolve it once at the top and store the result; if a build needs reproducibility, run it under `env -i` with an explicit `PATH`, or under Nix; if a privileged program needs a trusted environment, set `PATH` in the program, not in the profile.
And do not copy `path_helper`'s design to a new tool: the useful idea is declarative fragments in a directory with a deterministic order, and the part to avoid is emitting shell text for `eval` with partial escaping.
If you need that shape on another platform, a directory of one-line files read by a small script that validates each line as an absolute path and refuses anything with a metacharacter is a better design than the one the standard shell profile has.

## Interview questions

> [!question] L5: What does an empty element in `PATH` mean, and how can one get there by accident?
>
> > [!success]- Answer
> > A zero-length prefix means the current directory, as a legacy feature (POSIX.1-2024 XBD 8.3).
> > It appears as `::`, a leading colon, or a trailing colon.
> > Accidents come from `PATH=$PATH:$X` with `X` empty, from `PATH=:$PATH`, or from a template that leaves a blank.
> > The fix is to build the value so an empty piece vanishes (`${X:+:$X}`) and to audit the result.
> >
> > Follow-up: Does the C library treat it the same way as the shell?

> [!question] L5: Why does `PATH=$HOME/bin:$PATH` in a `.bashrc` make `PATH` grow?
>
> > [!success]- Answer
> > Each time the file is sourced it prepends another copy, so a nested shell or a manual `source` multiplies the entry.
> > The assignment is not idempotent.
> > A guard (`case ":$PATH:" in *":$dir:"*) ;; *) PATH=$dir:$PATH ;; esac`) or a helper that moves an existing entry makes it idempotent.
> >
> > Follow-up: What does zsh give you for free here?

> [!question] L5: Predict the output of `path_helper -s` for the inputs listed below.
>
> The file `/etc/paths` contains `/usr/local/bin`, `/usr/bin`, and `/bin`.
> The file `/etc/paths.d/10-a` contains `/opt/a`, and the file `/etc/paths.d/9-b` contains `/opt/b`.
> The `PATH` in the environment is `/home/u/bin:/opt/b:/usr/bin::/rel`.
>
> > [!success]- Answer
> > It prints `PATH="/usr/local/bin:/usr/bin:/bin:/opt/b:/opt/a:/home/u/bin:/rel"; export PATH;`.
> > The base file comes first, then `9-b` before `10-a` because the numeric prefixes compare as 9 and 10.
> > `/opt/b` and `/usr/bin` from the inherited value are duplicates and are dropped, the empty element is dropped, and the remaining inherited entries follow.
> >
> > Follow-up: What changes if the file is named `b-9` instead of `9-b`?

> [!question] L6: After you open `tmux` on a Mac, why does `which node` point at `/usr/bin` instead of your version manager, and what do you change?
>
> > [!success]- Answer
> > A login shell in the new pane runs `path_helper`, which writes the system entries first and appends the inherited `PATH`, so the version manager's directory, which was in front, is now behind `/usr/bin`.
> > Setting `PATH` in `~/.zshenv` makes it worse because that file runs before `path_helper`.
> > Move the edit into `~/.zprofile` (or the file that runs last at login) and make it idempotent, so the user layer is applied after the system layer.
> >
> > Follow-up: Why does a non-login shell in the same pane behave differently?

> [!question] L6: Debug this script, which works on the author's laptop and picks up a stray file on a server.
>
> ```sh
> #!/bin/sh
> PATH=$PATH:$HOME/tools/bin:$EXTRA
> export PATH
> make-widget --release
> ```
>
> > [!success]- Answer
> > `EXTRA` is unset on the server, so the value ends with a colon, which is a zero-length prefix and means the current directory.
> > A file named `make-widget` in the directory the script is run from would be executed.
> > Use `PATH=$PATH:$HOME/tools/bin${EXTRA:+:$EXTRA}`, or better pin `PATH` at the top with `command -p getconf PATH` and call the tool by absolute path.
> >
> > Follow-up: What would `path_audit.sh` print for the buggy value?

> [!question] L6: A tool you just installed in `~/bin` still prints the old version in the same terminal, so explain why and give two portable fixes.
>
> > [!success]- Answer
> > The shell remembered where it first found the command, and POSIX allows it not to search again until `PATH` is assigned.
> > `hash -r` clears the table, and `PATH=$PATH` does the same portably, because assignment clears the list (POSIX.1-2024 XCU hash).
> > In zsh the command is `rehash`, and assigning `path` or `PATH` has the same effect through `arrfixenv`.
> >
> > Follow-up: Which shell in the lab never showed the stale entry, and why?

> [!question] L7: Design the `PATH` policy for a fleet of macOS and Linux developer machines, with project toolchains.
>
> > [!success]- Answer
> > Three layers with explicit precedence: system (`/etc/paths.d` on macOS, `profile.d` on Linux), user (one idempotent block in the last login-time file), project (an activation tool or Nix), and nothing else edits `PATH`.
> > Validate fragments: absolute, no metacharacters, no relative or empty entries, enforced by a linter in CI (a `path_audit.sh` equivalent).
> > Scripts and CI pin `PATH` themselves, and privileged contexts never inherit it.
> > The trade-off is that project tools shadow system tools by design, so reproducibility checks must run with a clean environment.
> >
> > Follow-up: How would you detect drift on a laptop that someone edited by hand?

> [!question] L7: Why is `eval` of `path_helper -s` risky, and what exactly is and is not escaped?
>
> > [!success]- Answer
> > The tool prints shell code, and the profile evaluates it.
> > Lines from `/etc/paths` and `/etc/paths.d` have the double quote, single quote, and dollar sign escaped, but backquotes and backslashes are not, so a backquote runs a command at login.
> > The inherited `PATH` is not escaped at all, so a `"` or `$` in it changes the parsed command and breaks the next nested login's `eval`.
> > Mitigations are root-only control of `/etc/paths.d`, plain directory names, and never starting a login shell from an attacker-chosen environment.
> >
> > Follow-up: What does an apostrophe turn into after the first `eval`, and why?

> [!question] L7: Why is `PATH="~/bin:$PATH"` a portability bug, and which tools would break?
>
> > [!success]- Answer
> > The quotes stop the shell expanding the tilde at assignment, so the variable holds a literal `~`; bash outside POSIX mode expands it again when it searches, so the interactive shell works.
> > Everything that walks `PATH` itself does not: `execvp` in `env`, `xargs`, and `make`, zsh, dash, and ksh93 in the lab all fail to find the tool.
> > It is a trap because it passes in the interactive test.
> > Use `$HOME`, and reject a leading `~` in your helper.
> >
> > Follow-up: Does bash 3.2 behave the same as bash 5.3 in POSIX mode?

> [!question] L7+: A privileged program runs `tar` through `PATH`, so walk through the threat, the mitigation ladder, and the failure mode of the strongest rung.
>
> > [!success]- Answer
> > Anyone who can write a directory earlier in the list, or who controls the environment, can substitute `tar`.
> > The ladder runs from auditing the list, to pinning `PATH` to `command -p getconf PATH`, to `command -p` per call, to an absolute pathname, to `secure_path` for `sudo`.
> > Absolute paths are strongest because no search happens, but they break when the utility lives elsewhere on another host, so resolve the location once at install time and verify it.
> > `sudo`'s own `secure_path` has had a bypass (CVE-2010-1646), so the mitigation needs patching like any other code.
> >
> > Follow-up: What does glibc's `execvp` do when `PATH` is unset, and does that help or hurt?

## Related

Prerequisites: [[Startup-File-Decision-Table]]

Next: [[Prompt-Design-and-Performance]]

See also: [[Command-Search-and-PATH]], [[PATH-Hijacking]], [[Command-Hashing]], [[Environment-Variables-and-Inheritance]], [[Bash-Startup-Files-and-Modes]], [[Zsh-Startup-Files]], [[Dotfiles-Managers]], [[Nix-home-manager]], [[direnv]], [[Program-Startup-argv-envp-and-ARG_MAX]]

## Further reading

- [POSIX.1-2024 XBD 8.3 Other Environment Variables](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html) - the definition of `PATH`, the zero-length prefix, and the unspecified cases.
- [POSIX.1-2024 XCU 2.9.1.4 Command Search and Execution](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html) - when a shell may remember a location and when it must search again.
- [POSIX.1-2024 XCU hash](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/hash.html) - the rule that assigning `PATH` clears the list, and the `PATH="$PATH"` idiom.
- [POSIX.1-2024 XCU command](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/command.html) - `command -p getconf PATH` as the portable standard path.
- [Apple `path_helper.c`](https://raw.githubusercontent.com/apple-oss-distributions/shell_cmds/main/path_helper/path_helper.c) - the complete source of the tool this note models.
- [Apple `path_helper.8`](https://raw.githubusercontent.com/apple-oss-distributions/shell_cmds/main/path_helper/path_helper.8) - the manual page, including "should not be invoked directly".
- [bash 5.3 `findcmd.c` and `variables.c`](https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz) - `search_for_command`, `find_in_path_element`, and `sv_path`.
- [dash `src/exec.c`](https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c) - `padvance_magic`, `changepath`, and the command table.
- [zsh `Src/params.c`](https://raw.githubusercontent.com/zsh-users/zsh/master/Src/params.c) - the tied `path` array and the sh-emulation variants.
- [glibc `posix/execvpe.c`](https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=posix/execvpe.c;hb=HEAD) - the library search loop and its error handling.
- [musl `src/process/execvp.c`](https://git.musl-libc.org/cgit/musl/plain/src/process/execvp.c) - the compact version and its default.
- [Apple Libc `gen/FreeBSD/exec.c`](https://raw.githubusercontent.com/apple-oss-distributions/Libc/main/gen/FreeBSD/exec.c) - the macOS library walk and `_PATH_DEFPATH`.
- [Linux `exec(3)`](https://man7.org/linux/man-pages/man3/exec.3.html) - the default-path history across systems.
- [sudoers manual](https://www.sudo.ws/docs/man/sudoers.man/) - `secure_path`.
- [CVE-2010-1646](https://cveawg.mitre.org/api/cve/CVE-2010-1646) - the `secure_path` bypass with multiple `PATH` variables.
- [fish `fish_add_path`](https://fishshell.com/docs/current/cmds/fish_add_path.html) - a modern idempotent path editor and its persistence model.
- [mise shims](https://mise.jdx.dev/dev-tools/shims.html) - the activation versus shim trade-off for project toolchains.
