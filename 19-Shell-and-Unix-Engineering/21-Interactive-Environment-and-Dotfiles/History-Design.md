---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/fc.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/hist.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/builtin.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/options.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/params.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/configure.ac"
  - "https://github.com/ksh93/ksh/archive/refs/tags/v1.0.10.tar.gz"
  - "https://mbsd.evolvis.org/MirOS/dist/mir/mksh/mksh-R59.tgz"
  - "https://github.com/magicant/yash/releases/download/2.58.1/yash-2.58.1.tar.xz"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "http://gondor.apana.org.au/~herbert/dash/files/dash-0.5.12.tar.gz"
  - "https://man7.org/linux/man-pages/man2/open.2.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=.bash_history"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=command+history+credentials+shell"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/edit/history.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/mksh-R59/histrap.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/mksh-R59/lex.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/mksh-R59/mksh.1"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/history.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/option.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/share/initialization/common"
  - "https://nvd.nist.gov/vuln/detail/CVE-1999-0408"
  - "https://nvd.nist.gov/vuln/detail/CVE-2016-4755"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-25918"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-111079"
---

# History Design

> [!summary] Claim
> A shell's history is three independent design decisions - which lines are recorded, when the in-memory list reaches the file, and how concurrent sessions reconcile - and each shell answers all three differently, so a history setup is a measured configuration of one shell and never a portable idiom.

## TL;DR

- Mechanism: every interactive shell keeps an in-memory list bounded by `HISTSIZE` and persists it to `HISTFILE` by one of three strategies (rewrite at exit, append at exit, write per command), after optional filtering and `!` expansion.
- Rule: decide the three questions explicitly per shell - filter with `HISTCONTROL` or `HIST_IGNORE_SPACE`, persist with `history -a` or `INC_APPEND_HISTORY`, share only through a format-compatible file that all running shells agree on.
- Trap: in bash, `histappend` does not save you when a session types more than `HISTSIZE` lines, and a `HISTFILE` shared with ksh93 or mksh is deleted at startup because the format magic does not match.
- Portability: POSIX specifies only `fc`, `HISTFILE`, and `HISTSIZE`, and leaves the file format and concurrent behavior unspecified (POSIX.1-2024 XCU fc); `HISTCONTROL`, `HISTTIMEFORMAT`, `SHARE_HISTORY`, and `!` expansion are not portable, and dash 0.5.12 has no history file at all.
- When not to use it: shell history is not an audit log and not a secret store, so use `sudo` logging, `auditd`, or an explicit logger for audit, and disable history (`HISTFILE` unset) in agent, CI, and break-glass shells.

## Mental model

```mermaid
flowchart TD
  typed["typed line<br/>(interactive only)"] --> expand["history expansion<br/>bash and zsh: !! and ^a^b<br/>stored text is the expanded text"]
  expand --> filter["filters<br/>bash: HISTCONTROL, HISTIGNORE<br/>zsh: HIST_IGNORE_*, zshaddhistory"]
  filter --> list["in-memory list<br/>bounded by HISTSIZE"]
  list -->|"exit, or history -a,<br/>or per command"| persist{"persist strategy"}
  persist -->|"append<br/>O_APPEND, one write"| file[("HISTFILE")]
  persist -->|"rewrite<br/>temp file + rename"| file
  persist -->|"per command<br/>ksh93: O_APPEND, no lock<br/>mksh, yash: under a lock"| file
  file -->|"history -n, SHARE_HISTORY,<br/>or every command in ksh93, mksh, yash"| other["other running sessions"]
  other -->|"their own persist step"| file
```

A line typed at the prompt first passes through history expansion, which exists only in bash and zsh and rewrites `!!` style references before anything else sees them.
The surviving text is filtered by rules that differ by shell, then added to an in-memory list that is capped at `HISTSIZE`.
The list reaches `HISTFILE` through exactly one of three persistence paths: an `O_APPEND` write of only the new lines, a full rewrite through a temporary file and `rename`, or a per-command write into the shared file, under a lock in mksh and yash and with only `O_APPEND` in ksh93 (ksh93u+m 1.0.10 history.c, `sh_histinit`, which opens with `O_APPEND` and takes no `fcntl` lock; mksh R59 histrap.c, `mksh_lockfd`; yash 2.58.1 history.c, `lock_histfile`).
The arrow back from the file to other sessions is the part that is opt-in in bash and zsh and built in for ksh93, mksh, and yash, and the arrow from other sessions back to the file is where lost updates happen whenever the rewrite path is taken.

## How it works

### The POSIX contract

POSIX standardizes the user-visible part and almost nothing underneath it.
`fc` lists or edits and re-executes commands from "the command history list", which "shall reference commands by number" (POSIX.1-2024 XCU fc, DESCRIPTION).
`HISTFILE` names the history file, and if it is unset the shell "may attempt to access or create a file `.sh_history`" in `$HOME` (POSIX.1-2024 XCU fc, ENVIRONMENT VARIABLES).
`HISTSIZE` limits "the number of previous commands that are accessible", with an unspecified default of at least 128 and a list maximum of at least 128 (POSIX.1-2024 XCU fc, ENVIRONMENT VARIABLES).
An implementation may read both variables only when the history file is first initialized, so changes made later are not guaranteed to take effect.
"If more than one instance of the shell is using the same history file, it is unspecified how updates to the history file from those shells interact" (POSIX.1-2024 XCU fc, ENVIRONMENT VARIABLES).
The `sh` page adds only that an interactive `sh` "shall maintain a list of commands previously entered from the terminal in the file named by the HISTFILE environment variable" and that "the type, size, and internal format of this file are unspecified" (POSIX.1-2024 XCU sh, Command History List).
The rationale records the intent that "when two shells share the same history file, commands that are entered in one shell shall be accessible by the other shell", then immediately gives up on specifying it "because of the difficulties of synchronization over a network" (POSIX.1-2024 XCU fc, RATIONALE).

Three more requirements matter in practice.
`fc` numbering is only a serial number: it may wrap at an implementation-defined limit "no smaller than the value in HISTSIZE or 32767", and `-r` and `-number` address execution order regardless of the serial numbers (POSIX.1-2024 XCU fc, DESCRIPTION and RATIONALE).
With no operands `fc -l` lists the previous 16 commands (POSIX.1-2024 XCU fc, OPERANDS).
`fc` is an intrinsic utility, so it is not found by `PATH` search (POSIX.1-2024 XCU 1.7), which is why a separate `fc` process can never see the history of its parent shell.
Intrinsic utilities other than `kill` are also exempt from the requirement that standard utilities be reachable through the `exec` family, so a system need not ship an `fc` executable at all (POSIX.1-2024 XCU 1.6).

Everything else in this note is implementation behavior: `!` history expansion, `HISTCONTROL`, timestamps, sharing, and every file format are outside POSIX.

### From typed line to list entry

bash runs `pre_process_line` on each line read by an interactive shell (bash-5.3 bashhist.c, `pre_process_line`).
If history expansion is enabled and the line contains the expansion character or the substitution character, `history_expand` rewrites it first.
The shell then adds the expanded text, not the typed text, which is why the file contains `echo one` after the user typed `!!` (measured with the lab: bash 5.3.20 and bash 3.2.57 on macOS, as of 2026-11).
Single quotes inhibit expansion (`history_quotes_inhibit_expansion = 1` in `bash_initialize_history`), and a `!` followed by one of the characters in the no-expand set is left alone (bash-5.3 bashhist.c, `bash_history_no_expand_chars`: space, tab, newline, carriage return, and `=;&|()<>`).
With `shopt -s histverify` the expanded line is loaded back into the editing buffer and not executed, and with `histreedit` a failed expansion is offered for re-editing (bash-5.3 bashhist.c, `pre_process_line`; doc/bashref.texi, shopt).

The filter step is `check_add_history`, which applies `HISTCONTROL` and then `HISTIGNORE` (bash-5.3 bashhist.c, `check_add_history`).
`check_history_control` implements `ignorespace` as "the line starts with a space character", `ignoredups` as "equals the previous list entry", and `erasedups` as a scan that removes every older entry equal to the new line (bash-5.3 bashhist.c, `check_history_control` and `hc_erasedups`).
`HISTIGNORE` patterns are anchored at both ends and `&` stands for the previous history line (doc/bashref.texi, HISTIGNORE; bash-5.3 bashhist.c, `history_should_ignore`).
Multi-line commands are handled by `maybe_add_history`: only the first line is tested against the filters, and later lines follow the decision made for the first (bash-5.3 bashhist.c, `maybe_add_history`).
With `cmdhist` (the default) the lines of one compound command are joined into one entry, using `;` as the separator unless `lithist` keeps the embedded newlines (bash-5.3 bashhist.c, `bash_add_history`).

zsh does the same job in `hend`: it runs the `zshaddhistory` hook, reads new entries from the file when `SHARE_HISTORY` is set, then decides whether to save (the internal `save` values are 1 for normal, -1 for kept in memory only until the next line, and -2 for kept internally but marked not to be written) (zsh-5.9 Src/hist.c, `hend`).
`should_ignore_line` implements `HIST_IGNORE_SPACE` (a leading space, or an expanded alias whose body starts with one), `HIST_NO_FUNCTIONS`, and `HIST_NO_STORE` (zsh-5.9 Src/hist.c, `should_ignore_line`).
The hook return value 1 keeps the line temporarily (`HIST_TMPSTORE`) and 2 keeps it but never writes it (`HIST_NOWRITE`) (zsh-5.9 Src/hist.c, `hend`).
Duplicate handling is `HIST_IGNORE_DUPS` and `HIST_IGNORE_ALL_DUPS` at add time and `HIST_SAVE_NO_DUPS` at write time (zsh-5.9 Doc/Zsh/options.yo, History).

ksh93, mksh, yash, and BusyBox ash have no `HISTCONTROL`, `HISTIGNORE`, or `HISTTIMEFORMAT` variable at all (a search of the ksh93u+m 1.0.10, mksh R59, yash 2.58.1, BusyBox 1.37.0 ash, and dash 0.5.12 sources found no occurrence), but two of them filter anyway.
mksh never saves a line whose first character is a space or tab, and never saves a repeat of the previous line, with no option to change either (mksh R59 lex.c, `getsc_line`, which skips `histsave` for a blank-led line and always passes `ignoredups` as true).
yash has a `histspace` option that is off in the binary, but the bundled initialization script that yash runs when there is no `~/.yashrc` turns it on with `set --hist-space`, and `HISTRMDUP` removes repeats only when set (yash 2.58.1 history.c, `add_history`; share/initialization/common).
BusyBox only skips an empty line and a line equal to the previous one (busybox-1.37.0 libbb/lineedit.c, `remember_in_history`).
The lab asserts each case: a space-led line is saved by zsh, ksh93, and BusyBox and dropped by mksh and by yash under its default initialization, and a repeated line is dropped by mksh and BusyBox (measured in the shell matrix: Debian mksh R59 and ksh93u+m 1.0.10, Alpine BusyBox 1.37.0 and yash 2.58.1, as of 2026-11).

### The list and its size

The list is a bounded array.
In bash `HISTSIZE` stifles the list: assigning it calls `stifle_history`, a negative value calls `unstifle_history`, and 0 stores nothing (bash-5.3 variables.c, `sv_histsize`; doc/bashref.texi, HISTSIZE).
Interactive bash sets `HISTSIZE` to 500 and `HISTFILESIZE` to the value of `HISTSIZE` only if they are unset after the startup files ran (bash-5.3 bashhist.c, `load_history`, `HISTSIZE_DEFAULT`).
That second default is the one that bites: `HISTFILESIZE` follows `HISTSIZE`, so lowering `HISTSIZE` in a startup file also shrinks the file at the next save.

zsh keeps a doubly linked ring of events and has two independent limits: `HISTSIZE` for the ring (default 30, `DEFAULT_HISTSIZE` in configure.ac) and `SAVEHIST` for the file (default 0, which means nothing is saved) (zsh-5.9 configure.ac; Doc/Zsh/params.yo; measured on zsh 5.9.2 as `HISTSIZE=30 SAVEHIST=0 HISTFILE` unset).
That is why a bare `zsh -f` or a machine with no `zshrc` silently keeps no history.
A distribution `/etc/zshrc` usually fixes it; the host this note was measured on sets `SAVEHIST=2000`, `HISTSIZE=2000`, `HISTFILE=$HOME/.zsh_history`, and `HIST_IGNORE_DUPS SHARE_HISTORY HIST_FCNTL_LOCK` there (read from `/etc/zshrc` on the measurement host, as of 2026-11).

ksh93 uses `HIST_DFLT` 512 as the default `HISTSIZE` and clamps it at `HIST_MAX`, which is `sizeof(int)*4096` bytes (16384 with a 4-byte `int`), the same constant that decides when the file is large enough to trim (ksh93u+m 1.0.10 src/cmd/ksh93/edit/history.c, `sh_histinit`).
mksh defaults `HISTSIZE` to 2047 (255 when built `MKSH_SMALL`) with a documented maximum of 65535, and ignores a history file larger than 96 MiB (`MKSH_MAXHISTFSIZE`) (mksh R59 histrap.c, `MKSH_DEFHISTSIZE`; mksh.1, HISTSIZE); a non-interactive Debian mksh R59 already reports `HISTSIZE=2047` (measured in the shell matrix, as of 2026-11).
yash defaults to 500 entries with a hard cap of 1000000 (yash 2.58.1 history.c, `DEFAULT_HISTSIZE`, `MAX_HISTSIZE`), and its bundled initialization script raises `HISTSIZE` to 5000 (yash 2.58.1 share/initialization/common).
BusyBox ash's limit is compile time (`MAX_HISTORY`), and `HISTFILESIZE` can lower it when the option is built (busybox-1.37.0 libbb/lineedit.c, `size_from_HISTFILESIZE`).
dash 0.5.12 defaults to 100 when `HISTSIZE` is empty, but only in a build that links libedit (dash-0.5.12 src/histedit.c, `sethistsize`).

### Persistence strategy 1: bash, append or rewrite at exit

bash writes at exit, on `exec`, and when an interactive shell receives `SIGHUP` or `SIGTERM`, so closing a terminal window still saves (bash-5.3 shell.c, `exit_shell`; builtins/exec.def; sig.c, `termsig_handler`).
`SIGKILL` and a crash save nothing, and so does any kill before the handler runs.

The choice between append and rewrite is a single comparison in `maybe_save_shell_history`:

```c
if (history_lines_this_session <= where_history () || force_append_history)
  result = append_history (history_lines_this_session, hf);   /* O_APPEND, one write() */
else
  result = write_history (hf);                                /* whole list replaces the file */
```

`force_append_history` is the `histappend` shell option (bash-5.3 bashhist.c, `maybe_save_shell_history`; builtins/shopt.def).
`where_history()` after `using_history()` is the current length of the list, and the list is capped at `HISTSIZE`.
So bash appends whenever the session typed no more lines than the list holds, with or without `histappend`, and rewrites the whole file from memory only when the session typed more lines than `HISTSIZE`.
The lab measured exactly this boundary on bash 3.2.57 and bash 5.3.20: with `HISTSIZE=3` and four typed commands plus `exit`, the default save replaces the file with the last three lines, and `histappend` keeps the old file but still writes only the last three new lines (`c1` and `c2` are lost in both cases).

The append path (`history_do_write`, bash-5.3 lib/readline/histfile.c) opens the file with `O_WRONLY|O_APPEND` (creating mode 0600), builds all lines in one buffer, and issues one `write(2)`.
POSIX requires that with `O_APPEND` "the file offset shall be set to the end of the file prior to each write and no intervening file modification operation shall occur between changing the file offset and the write operation" (POSIX.1-2024 XSH write), so two shells exiting together interleave whole batches, not bytes.
The rewrite path (`history_do_write` with `overwrite`, and `history_truncate_file`) writes `FILE-NNNNN.tmp` in the same directory (the low five digits of the pid), follows a symlinked `HISTFILE` so the temporary file lands next to the real file, renames it over the target, and restores the old owner with `chown` (bash-5.3 lib/readline/histfile.c, `history_tempfile`, `histfile_restore`).
The rename is atomic, but it replaces the inode, so a second shell that read the old file and appends or rewrites later works from a stale picture: that is the lost-update window.

`HISTFILESIZE` truncation happens when the variable is assigned and again after every save (bash-5.3 variables.c, `sv_histsize`; bashhist.c, `maybe_save_shell_history`).
`history_truncate_file` counts newline characters backward from the end, and with timestamps it keeps each `#EPOCH` line with its entry (bash-5.3 lib/readline/histfile.c, `history_truncate_file`).
The default `HISTFILESIZE` equals `HISTSIZE`, so the typical result of a long session is a file trimmed to the last `HISTSIZE` lines regardless of `histappend`.

Reading is `read_history_range`: the whole file is read into one malloc buffer (the `mmap` path is compiled only under `HISTORY_USE_MMAP`, which the 5.3 tree does not define), and lines are split in place (bash-5.3 lib/readline/histfile.c, `read_history_range`).
The reader recognizes a timestamp line as the history comment character followed by a digit, and treats a file whose first byte pair looks like `#` and a digit as timestamped, which is the only case in which an entry may span several lines (bash-5.3 lib/readline/histfile.c, `HIST_TIMESTAMP_START`, `history_multiline_entries`).
Timestamps are written only when `HISTTIMEFORMAT` is set (`sv_histtimefmt` sets `history_write_timestamps`), and bash older than 4.3 did not save them when the history comment character was unset, a bug fixed in the 4.3 line (bash-5.3 variables.c, `sv_histtimefmt`; CHANGES, bash-4.3-alpha section, item ooo; the lab measured no timestamp lines from macOS bash 3.2.57).

The runtime controls are the `history` builtin options (bash-5.3 builtins/history.def):

- `history -a` appends the lines typed since the last save (`maybe_append_history`, counted by `history_lines_this_session`).
- `history -n` reads the lines of the file past `history_lines_in_file`, that is, past the number of lines this shell already knows about.
- `history -r` appends the whole file to the list and `history -w` rewrites the file from the list.
- `history -c` empties the list, and `history -s` appends an entry through `check_add_history`, so `HISTCONTROL` applies to it.

The well-known recipe `PROMPT_COMMAND='history -a; history -n'` is an approximation of sharing.
`history -n` counts lines, so it silently misreads when another shell has trimmed the file below the count this shell remembers; there is no identity for an entry, only a position.
`history -a; history -c; history -r` avoids the counting but pays a full read of the file at every prompt.

### Persistence strategy 2: zsh, a matrix of options

zsh separates the three moments explicitly (zsh-5.9 Doc/Zsh/options.yo, History):

| Option | When the file is written | Format |
| --- | --- | --- |
| none of the below | at exit, rewrite | plain |
| `APPEND_HISTORY` (default on) | at exit, append only new entries, trim when the file exceeds `SAVEHIST` by 20 percent | plain |
| `INC_APPEND_HISTORY` | after each command is accepted | plain |
| `INC_APPEND_HISTORY_TIME` | after each command finishes, so the elapsed time is right | needs `EXTENDED_HISTORY` to show it |
| `SHARE_HISTORY` | per command, and new lines from other shells are read first | extended format per the 5.9 source |

`EXTENDED_HISTORY` changes the line format to `: START:ELAPSED;COMMAND`, with the start as epoch seconds and the elapsed value in seconds (zsh-5.9 Doc/Zsh/options.yo, EXTENDED_HISTORY; Src/hist.c, `savehistfile`).
Embedded newlines are written as backslash-newline, a command beginning with `:` gets a leading backslash in the plain format, and a trailing run of backslashes is padded with a space so the reader can tell the end (zsh-5.9 Src/hist.c, `savehistfile`, `readhistline`).

`SHARE_HISTORY` is implemented as one locked read-modify-write per command: `hend` takes the lock, reads the file with `HFILE_FAST` (skipped when the file size and mtime equal the last values seen), adds the line, appends it, and unlocks (zsh-5.9 Src/hist.c, `hend`, `readhistfile`, `savehistfile`).
The incremental modes append with `O_CREAT|O_WRONLY|O_APPEND` and mode 0600 (zsh-5.9 Src/hist.c, `savehistfile`).
A full rewrite is `open(O_TRUNC)` in place when `HIST_SAVE_BY_COPY` is off, and by default writes `$HISTFILE.new` with `O_EXCL`, copies mode and owner from the old file, and renames it into place (zsh-5.9 Src/hist.c, `savehistfile`; Doc/Zsh/options.yo, HIST_SAVE_BY_COPY).
It refuses to rewrite a file it cannot chown back to the same owner ("rewriting ... would change its ownership").
The trim trigger is `histfile_linect > savehistsiz + savehistsiz / 5` (zsh-5.9 Src/hist.c, `savehistfile`).

The lock is where zsh differs most from every other shell.
By default it is a lock file: `symlink()` of `$HISTFILE.LOCK` to the string `/pid-NNN/host-NAME`, retried with a randomized doubling sleep starting at 0x10000 microseconds (65536 us, about 66 ms) and a ten second deadline, after which a stale lock is unlinked (zsh-5.9 Src/hist.c, `lockhistfile`, `checklocktime`).
The symlink trick works on filesystems where `O_EXCL` creation was unreliable.
With `HIST_FCNTL_LOCK` the lock is `fcntl(F_SETLKW)` on the whole file, with the same ten second budget (zsh-5.9 Src/hist.c, `flockhistfile`), which the documentation recommends for NFS (zsh-5.9 Doc/Zsh/options.yo, HIST_FCNTL_LOCK).

The exit save is guarded by `isset(RCS) && interact` (zsh-5.9 Src/builtin.c, `zexit`), so `zsh -f` (which sets `NO_RCS`) never saves; the lab measured that `zsh -f -i` with `HISTFILE` and `SAVEHIST` set writes nothing while `zsh -d -i` does.

### Persistence strategy 3: ksh93, mksh, yash, the file is the list

These shells treat the file as the shared list from the first command.

ksh93u+m opens `HISTFILE` (default `$HOME/.sh_history`) with `O_APPEND|O_RDWR|O_CREAT` and mode 0600 and writes each command as it is entered (ksh93u+m 1.0.10 history.c, `sh_histinit`, `hist_write`).
The format starts with the two bytes `HIST_UNDO` (octal 201) and a version byte, then NUL-terminated commands on even byte boundaries; the sequence `HIST_UNDO 0` after a command cancels it, and a six-byte `HIST_CMDNO` record is written every half buffer so a reader can seek to the tail instead of scanning from the start (history.c header comment, `hist_write`).
If the file's first byte is not `HIST_UNDO`, `sh_histinit` does `unlink(cp)` and reopens an empty file (history.c, `hist_check` and the `retry:` label).
Trimming is deliberately polite: `hist_trim` runs only if the file is larger than `HIST_MAX` and has not been modified for `HIST_RECENT` (600) seconds, and every shell touches the file every `HIST_RECENT - 30` seconds so a live shell prevents a stranger from trimming under it (history.c, `hist_clean`, `hist_touch`, `sh_histinit`).
Root with an unusable `HISTFILE` gets no temporary-file fallback (history.c, comment "don't allow root a history_file in /tmp"), matching the POSIX rationale about superuser shells (POSIX.1-2024 XCU fc, RATIONALE).

mksh uses a binary file whose first two bytes are `0xAB 0xCD` (`HMAGIC1`, `HMAGIC2`), opened with `O_RDWR|O_CREAT|O_APPEND` and mode 0600 (mksh R59 histrap.c, `hist_persist_init`).
There is no default `HISTFILE`, and the manual says so: "If HISTFILE is unset or empty, no history file is used", which is "different from AT&T ksh" (mksh R59 mksh.1, HISTFILE).
Every command goes through `writehistfile`, which locks the file, compares its size with the last size seen, reads and merges the bytes other shells appended, then appends its own entry (mksh R59 histrap.c, `writehistfile`).
At startup the file is mapped, validated by the magic bytes, and loaded; if it has more lines than `HISTSIZE` it is rewritten through a `HISTFILE.PID` temporary file and copied back into the original descriptor with `ftruncate`, which keeps the inode (mksh R59 histrap.c, `hist_persist_init`, `hist_persist_back`).
A file with the wrong magic is unlinked: the code path is `hist_init_fail`, which "nuke[s] the bogus file then retr[ies], at most once".
The manual is blunt about the trim: "truncating the on-disc file to HISTSIZE lines has always been broken and prone to history file corruption when multiple shells are accessing the file" (mksh R59 mksh.1, BUGS).

yash writes a text file whose first line is `#$# yash history v0 rN`, where `N` is a revision bumped each time the file is refreshed (rewritten), followed by lines of the form `NNN:TTT COMMAND` (hexadecimal number and time), plus `c`, `d`, and `p` records for cancellation, deletion, and shell pid bookkeeping (yash 2.58.1 history.c, FORMAT OF THE HISTORY FILE).
The whole file is locked with `fcntl(F_SETLKW)` for every read or write (history.c, `lock_histfile`).
Each yash records its pid in the file and writes a negative pid record at exit, and renumbering the entries is done only when no other live pid is listed (history.c, `maybe_init_history`, `finalize_history`).
A refresh, which rewrites the file with a new revision, also runs when the file holds more than twice the entries it needs (history.c, `maybe_refresh_file`).
`open_histfile` refuses a file that is not a regular file or has any group or other permission bit, in which case history is silently disabled for the session (yash 2.58.1 history.c, `open_histfile`); a plain file with mode 0644 was left untouched and the session's commands were never saved (measured in the shell matrix on Alpine yash 2.58.1, as of 2026-11).
A file without the signature is imported as plain lines and rewritten in yash's format (history.c, `maybe_init_history`, `read_history_raw`), so yash is the one shell here that adopts a foreign file instead of deleting it; with mode 0600, `old1` and `old2` came back as `1 old1` and `2 old2` under a new `#$# yash history v0 r0` header (measured in the shell matrix, as of 2026-11).
The bundled initialization script sets `HISTFILE` to `${XDG_STATE_HOME:-~/.local/state}/yash/history` unless `~/.yash_history` exists (yash 2.58.1 share/initialization/common).

BusyBox ash can keep in-memory history without saving it to a file: saving needs `FEATURE_EDITING_SAVEHISTORY`, and only that option's code reads `HISTFILE` or sets its `.ash_history` default.
Alpine's BusyBox 1.37.0 contains the string `HISTFILE` and writes the file; Debian's BusyBox 1.37.0 package contains neither `HISTFILE` nor `.ash_history` and writes no history file at all (both measured in the shell matrix images, 2026-12-06).
The lab reads that build option from the binary under test, then asserts each session's file contents for a saving build and the absence of a file for the other.
The history test reads binary records under the C locale so macOS `tr` can split on NUL without interpreting the format markers as UTF-8.
BusyBox ash has its history builtin only when built with it: the `history` builtin exists under `#if MAX_HISTORY`, and `HISTFILE` defaults to `$HOME/.ash_history` (busybox-1.37.0 shell/ash.c, `historycmd` and the `HISTFILE` default set just before the `cmdloop(1)` call).
Without `FEATURE_EDITING_SAVE_ON_EXIT` each command is appended with one `write` to an `O_APPEND` descriptor, and when the count since the last trim exceeds `4 * max_history` the file is reloaded (merging other shells' lines), written to `FILE.PID.new`, and renamed over the original (busybox-1.37.0 libbb/lineedit.c, `save_history`).
With `SAVE_ON_EXIT` the same reload-and-rename runs once at exit.
There is no lock, so two ash sessions can interleave a reload with another's append.

dash keeps no history file, and neither does posh: Debian posh 0.14.1 has no `fc` and no `history`, and an interactive session leaves no file behind (measured in the shell matrix, as of 2026-11; the posh source was not read).
dash 0.5.12 builds `fc` and a memory-only list only when linked with libedit; with `SMALL` defined (no `--with-libedit`) the `fc` builtin is not compiled (dash-0.5.12 src/builtins.def.in, `#ifndef SMALL`; src/histedit.c; configure.ac, `--with-libedit`), and Debian's dash 0.5.12 is such a build (`command -v fc` fails; measured in the shell matrix, as of 2026-11).
Its history calls are only `H_ENTER`, `H_APPEND`, and `H_SETSIZE`, with no load or save, so there is nothing to persist.

### Kernel facts underneath

Every persistence design above reduces to four kernel primitives.

- `write(2)` with `O_APPEND` is atomic with respect to the offset (POSIX.1-2024 XSH write), so appending one buffer per save is safe between local processes.
- `rename(2)` replaces a name atomically, so a reader sees the old file or the new one, never a half file; but it changes the inode, so shells that hold the old descriptor keep appending to a file nobody will read.
- `fcntl(F_SETLKW)` record locks protect read-modify-write sequences; zsh `HIST_FCNTL_LOCK` and yash use them, mksh uses a lock helper on the descriptor (`mksh_lockfd`), and bash, ksh93, and BusyBox use no lock.
- `O_APPEND` over NFS is not safe: "O_APPEND may lead to corrupted files on NFS filesystems if more than one process appends data to a file at once" because the client kernel has to simulate it (Linux man-pages, open(2)).
  A history file on a network home directory is the case that `HIST_FCNTL_LOCK` and per-host history files exist for.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| POSIX minimum `HISTSIZE` default and list maximum | at least 128 | POSIX.1-2024 XCU fc, ENVIRONMENT VARIABLES |
| `fc` default listing | previous 16 commands | POSIX.1-2024 XCU fc, OPERANDS |
| `fc` number wrap limit | at least `max(HISTSIZE, 32767)` | POSIX.1-2024 XCU fc, DESCRIPTION |
| bash `HISTSIZE` default (interactive) | 500 | bash-5.3 bashhist.c, `HISTSIZE_DEFAULT` (as of 2026-11) |
| bash `HISTFILESIZE` default | equals `HISTSIZE` after startup files | doc/bashref.texi, HISTFILESIZE |
| bash default `HISTFILE` | `~/.bash_history`, or `~/.sh_history` in POSIX mode | bash-5.3 bashhist.c, `bash_default_histfile` |
| bash history file mode | 0600 on creation | bash-5.3 lib/readline/histfile.c, `history_do_write` |
| zsh `HISTSIZE` default | 30 | zsh-5.9 configure.ac, `DEFAULT_HISTSIZE`; measured 30 |
| zsh `SAVEHIST` default | 0 (nothing saved) | measured on zsh 5.9.2 |
| zsh trim trigger | file lines above `SAVEHIST` plus 20 percent | zsh-5.9 Src/hist.c, `savehistfile` |
| zsh lock deadline | 10 s, first backoff 65536 us (about 66 ms), doubling | zsh-5.9 Src/hist.c, `lockhistfile` |
| ksh93u+m default `HISTSIZE` | 512 | ksh93u+m 1.0.10 history.c, `HIST_DFLT` |
| ksh93u+m trim guard | file idle 600 s and larger than `HIST_MAX` (16384 with 4-byte `int`) | history.c, `hist_clean`, `HIST_MAX` |
| mksh `HISTSIZE` default and maximum | 2047, 65535 | mksh R59 histrap.c; mksh.1 |
| mksh file size ignored above | 96 MiB | mksh R59 histrap.c, `MKSH_MAXHISTFSIZE` |
| yash `HISTSIZE` default and cap | 500 (5000 from the bundled init script), 1000000 | yash 2.58.1 history.c; share/initialization/common |
| BusyBox ash trim trigger | more than `4 * max_history` appended lines | busybox-1.37.0 libbb/lineedit.c, `save_history` |
| dash default (libedit builds) | 100 | dash-0.5.12 src/histedit.c, `sethistsize` |

## Portability

| Shell | Writes a history file | Default `HISTFILE` | File format | `HISTCONTROL`, `HISTTIMEFORMAT` | Evidence |
| --- | --- | --- | --- | --- | --- |
| POSIX sh | may | `$HOME/.sh_history` if unset | unspecified | not specified | POSIX.1-2024 XCU fc, sh |
| macOS bash 3.2.57 | at exit | `~/.bash_history` | one command per line | `HISTCONTROL` yes; timestamps not saved | lab (measured 2026-11) |
| bash 5.3 | at exit, append or rewrite | `~/.bash_history` | plain lines, optional `#EPOCH` | both | lab; bash-5.3 source |
| zsh native | needs `SAVEHIST` and `HISTFILE` | none | plain, or `: S:E;cmd` | neither; use `HIST_*` options | lab; zsh-5.9 source |
| zsh `--emulate sh` | same as native (`APPEND_HISTORY` stays on) | none | same | neither | lab (measured 2026-11) |
| dash 0.5.12 | never | none | none | none | dash-0.5.12 source; lab asserts no file |
| ksh93 (u+ 2012 and u+m 1.0.10) | per command | `~/.sh_history` | binary, magic `81 01` | none | lab (u+ 2012 on macOS, u+m 1.0.10 on Debian); ksh93u+m source |
| mksh R59 | per command | none | binary, magic `AB CD` | none, but blank-led lines and repeats are never saved | lab (Debian mksh R59); mksh R59 source |
| yash 2.58.1 | per command | XDG state path from the init script | text, `#$# yash history v0 rN` | none, but the init script sets `histspace` | lab (Alpine yash 2.58.1); yash source |
| posh 0.14.1 | never | none | none | none | lab (Debian posh 0.14.1: no `fc`, no `history`, no file) |
| BusyBox ash 1.37.0 | per command, if built with history | `~/.ash_history` | plain lines | none | lab (Alpine BusyBox 1.37.0); busybox source |

Utilities around history are a smaller matrix.
`fc` must be intrinsic (POSIX.1-2024 XCU 1.7), and macOS ships `/usr/bin/fc` as a four-line `#!/bin/sh` script (a shebang, two comment lines, and one `builtin` line inherited from FreeBSD) that runs `builtin fc` in a fresh shell with no history: run from dash, `/usr/bin/fc -l` printed nothing and exited 0, and `/usr/bin/fc -s` printed `/usr/bin/fc: line 4: fc: no command found` and exited 1 (measured 2026-11).
A Linux image may have no `fc` executable at all, as the Debian matrix image has none (measured in the shell matrix, as of 2026-11); the lab test accepts either a nonzero status or an empty listing and asserts that no external `fc` ever lists the parent's history.
`history` is a builtin in bash, zsh, mksh, yash, and BusyBox when built with history, and a predefined alias for `hist -l` in ksh93; dash, posh, and POSIX do not have it (measured with `command -v history` in the lab).
The ksh93 alias is not uniform: macOS ksh93u+ 2012-08-01 defines it in a non-interactive shell too, while Debian ksh93u+m 1.0.10 defines it only in an interactive shell, so a script that tests `command -v history` sees `no` there (measured in the shell matrix, as of 2026-11).

Differences inside a family that bit the lab: `zsh --emulate sh` rejects `-d` ("bad option") so the session helper starts it with `-i` only, and macOS bash 3.2.57 writes no timestamp lines for `HISTTIMEFORMAT` where bash 5.3 does.
Under `LAB_SHELL` set to `sh` the matrix shell is whatever `sh` is: bash 3.2.57 in POSIX mode on macOS, dash on Debian, BusyBox ash on Alpine.

## Worked example

The [lab](../labs/21-history-design/) runs an interactive shell on a pseudo-terminal with `ptydrive.c` and types a script into it.
Each line is sent after the shell has been quiet for 500 ms, and the shell is killed with its process group if it has not exited within 60 seconds.
The history file is then read back as bytes, so the test sees what is really on disk, not what `history` prints.

Simplified excerpt of the helper in `history.bats` (the real one also selects start-up flags per family):

```bash
session() {
  local lines=$1 flags
  shift
  printf '%s\n' "$lines" >"$BATS_TEST_TMPDIR/script"
  lab_shell_words
  case $family in
    bash) flags=(--norc --noprofile -i) ;;
    zsh) flags=(-d -i) ;;
    zsh-sh | dash | busybox | posh | mksh | ksh93 | yash) flags=(-i) ;;
  esac
  run env -i PATH="$PATH" HOME="$HOME_DIR" TERM=dumb HISTFILE="$HF" SAVEHIST=1000 "$@" \
    "$PTY" 500 60 "$BATS_TEST_TMPDIR/script" "${LAB_SHELL_WORDS[@]}" "${flags[@]}"
}
```

The central test types more lines than `HISTSIZE` and checks what survives:

```bash
printf 'old1\nold2\nold3\n' >"$HF"
session $'echo c1\necho c2\necho c3\necho c4\nexit' HISTSIZE=3 HISTFILESIZE=1000
# bash, default save:           echo c3 / echo c4 / exit                      (old1..old3 lost)
# bash, after shopt -s histappend: old1 old2 old3 / echo c3 / echo c4 / exit  (c1 and c2 lost)
# zsh, default (append):          old1 old2 old3 / echo c3 / echo c4 / exit
# zsh, after unsetopt appendhistory: echo c3 / echo c4 / exit
```

Captured on the measurement host (macOS 26, arm64; bash 5.3.20, bash 3.2.57, zsh 5.9.2, ksh93u+ 2012-08-01, Homebrew dash; one run each, 2026-11):

```text
$ LAB_SHELL=/opt/homebrew/bin/bash bats --tap history.bats
1..9
ok 1 a non-interactive shell has no history file and a family specific default size
ok 2 an interactive session writes its history file at exit, in the shell's own format
ok 3 HISTCONTROL is a bash feature: ignoreboth drops the leading space line and the repeat
ok 4 erasedups removes the older copy anywhere in the list, and only bash does it
ok 5 timestamps in the history file are opt in and use a different syntax in bash and zsh
ok 6 past HISTSIZE, bash rewrites the file unless histappend is set, and both lose commands
ok 7 ksh93 and mksh delete a history file in another format, the others keep or import it
ok 8 fc -s re-executes the previous command from the history list, where fc exists
ok 9 fc is an intrinsic utility: an external fc cannot see the history of the shell
```

The same nine tests passed once each with `LAB_SHELL` set to `/bin/bash` (3.2.57), `zsh`, `zsh --emulate sh`, `/bin/ksh`, and `/opt/homebrew/bin/dash`.
The verifier then ran the lab once each in the matrix containers with `LAB_SHELL` set to Debian `mksh` (R59), `ksh93` (u+m 1.0.10), `posh` (0.14.1), and `sh` (dash 0.5.12), and Alpine `sh` (BusyBox 1.37.0) and `yash` (2.58.1).
That first run exposed lab defects rather than shell behavior (a `grep -c` that counted mksh's NUL-separated file as one line, a 0644 prefilled file that yash correctly refused, a bare `exit` that returned 127 where `fc` is missing, and the ksh93u+m alias difference above) and also showed that mksh and yash drop the space-led line.
After those fixes all nine tests passed once on each of those shells except Debian dash, which was not rerun (its only failure was the `exit` defect), and once more on bash 5.3.20 on macOS (as of 2026-11).

Sample files the sessions produced, as `cat -v` shows them:

```text
bash 5.3, typed `echo one`, ` echo hidden`, `echo two`, `exit`:
echo one
 echo hidden
echo two
exit

zsh 5.9.2 with extendedhistory:
: 1795925012:0;echo one
: 1795925013:0; echo hidden

ksh93u+ 2012-08-01 (octal 201, 001, then NUL separated commands):
M-^A^Aecho one
^@ echo hidden
^@echo two
^@exit
^@
```

bash stores the expanded line: typing `!!` after `echo one` and `^one^two^` afterwards left `echo one`, `echo one`, `echo two` in the file, never the references (bash 5.3.20, one run by hand).

## Pitfalls

> [!warning] HISTSIZE bounds what a session can ever write
> Trigger: a bash session types more lines than `HISTSIZE` (for example `HISTSIZE=3`, then four commands and `exit`).
> Symptom: without `histappend` the whole file is replaced by the last `HISTSIZE` lines of memory and every older line is lost; with `histappend` the old file survives but the early lines of the long session never reach it (bash-5.3 bashhist.c, `maybe_save_shell_history`; measured on bash 3.2.57 and 5.3.20).
> Fix: set `HISTSIZE` far above any session's length, set `histappend`, and run `history -a` from `PROMPT_COMMAND` so lines are written when they happen.

> [!warning] A HISTFILE shared across shells is deleted by ksh93 and mksh
> Trigger: `export HISTFILE=~/.history` in a profile that bash, zsh, ksh, and mksh all read.
> Symptom: the first ksh93 or mksh to start finds no magic bytes, unlinks the file, and begins a fresh one; bash and zsh then read binary data as commands, or lose everything (ksh93u+m 1.0.10 history.c, `hist_check`; mksh R59 histrap.c, `hist_init_fail`; the lab measured the ksh93u+ delete: `old1` gone after one session).
> Fix: one `HISTFILE` per shell, for example `~/.bash_history`, `~/.zsh_history`, `~/.ksh_history`, and never export it from a profile.

> [!warning] zsh without a zshrc keeps nothing, and `-f` never saves
> Trigger: a container, a fresh account, or `zsh -f`.
> Symptom: `HISTSIZE=30`, `SAVEHIST=0`, no `HISTFILE`, so there is no history file; with `-f` the exit save is skipped because it requires `RCS` (zsh-5.9 Src/builtin.c, `zexit`; measured).
> Fix: set `HISTFILE`, `SAVEHIST`, and `HISTSIZE` in `~/.zshrc`, and use `zsh -d` when you need to skip only the global files.

> [!warning] history -n counts lines, not entries
> Trigger: two bash sessions share a file; one of them trims it (via `HISTFILESIZE`) while the other has `PROMPT_COMMAND='history -a; history -n'`.
> Symptom: the second shell's remembered line count is larger than the file, so `history -n` reads nothing or the wrong tail, and new lines from the other shell never appear (bash-5.3 builtins/history.def, `NFLAG` branch, `read_history_range (filename, history_lines_in_file, -1)`).
> Fix: use zsh `SHARE_HISTORY`, or accept loss and use `history -a` alone; do not build a correctness story on `history -n`.

> [!warning] The leading-space convention is off by default
> Trigger: pasting a command with a secret after a leading space, expecting it to be skipped.
> Symptom: bash and zsh save it unless `HISTCONTROL` contains `ignorespace` or `HIST_IGNORE_SPACE` is set; ksh93 and BusyBox builds with file persistence save it, while mksh always drops it and yash drops it only because its default initialization script sets `histspace`, so a user `~/.yashrc` that omits it saves the line (lab: the `echo hidden` line appears in the zsh, ksh93, and BusyBox files and not in the mksh and yash files; mksh R59 lex.c, `getsc_line`; yash 2.58.1 share/initialization/common).
> Fix: do not type secrets as arguments; use `read -s`, a prompt, a file descriptor, or an environment file with mode 0600.
> Note that bash `ignorespace` tests only for a leading space character, not a tab (bash-5.3 bashhist.c, `check_history_control`: `*line == ' '`).

> [!warning] An external fc cannot see history
> Trigger: a script, `xargs`, or `find -exec` runs `fc`; or a macOS user runs `/usr/bin/fc` from another shell.
> Symptom: `fc: no command found` (for `fc -s`) or an empty listing with status 0 (for `fc -l`), because `fc` must be intrinsic and the wrapper executes in a new shell (POSIX.1-2024 XCU 1.7; measured with `/usr/bin/fc` on macOS).
> Fix: call `fc` only in an interactive shell, or read the history file directly if the format is known.

> [!warning] Concurrent rewrites lose updates, and NFS makes appends unsafe
> Trigger: `HIST_SAVE_BY_COPY` or bash's rewrite path while another shell appends, or a history file on NFS.
> Symptom: the later writer's snapshot replaces the earlier writer's lines (rename changes the inode), and on NFS `O_APPEND` may corrupt the file (Linux man-pages, open(2)); the mksh manual lists the same risk for its trim (mksh R59 mksh.1, BUGS).
> Fix: prefer append, `HIST_FCNTL_LOCK` for zsh on NFS, and one history file per host; do not rely on a shared network home for history.

> [!warning] kill -9, a crash, or a closed pty before the handler runs saves nothing
> Trigger: `SIGKILL`, a container that is stopped without a `SIGHUP`, or an OOM kill of an interactive bash with the default exit-time save.
> Symptom: the whole session is missing from the file (bash saves in `exit_shell` and `termsig_handler` only; bash-5.3 shell.c, sig.c).
> Fix: use `history -a` in `PROMPT_COMMAND`, `INC_APPEND_HISTORY` in zsh, or a shell that writes per command.

> [!warning] Timestamp comments are shell specific
> Trigger: switching a shell between bash with `HISTTIMEFORMAT` and zsh or another reader of the same file.
> Symptom: bash writes `#1795925012` lines before each entry, which zsh reads as commands and which a shell with no timestamps shows as junk entries; zsh writes `: 1795925012:0;cmd`, which bash reads as a command named `:` with arguments (formats from bash-5.3 lib/readline/histfile.c and zsh-5.9 Src/hist.c; the lab asserts both syntaxes).
> Fix: one file per shell, as above.

## Security and robustness

History is a plaintext record of everything a user typed, kept for a long time, and it is the least protected file in most home directories.

- Secrets: every command-line argument is saved.
  NVD records the pattern repeatedly: CVE-1999-0408 (Cobalt RaQ made `.bash_history` world readable and reachable from the web server), CVE-2016-4755 (macOS Terminal used weak permissions for `.bash_history` and `.bash_session` files, fixed in OS X 10.12), and CVE-2026-25918 (the `unity-cli` `sign-package` command before 1.8.2 printed its `--email` and `--password` arguments under `--verbose`, "exposing secrets to shell history, CI/CD logs, and log aggregation systems") (NVD, retrieved 2026-11).
- Agents: CVE-2026-111079 describes Goose, whose terminal integration "captures shell command history and sends it verbatim without sanitization" to the configured model provider endpoints (NVD, published 2026-10-22, retrieved 2026-11).
  An agent that reads `HISTFILE` or the terminal scrollback exports every secret the user ever typed.
- Permissions: bash creates the file with mode 0600, zsh with 0600, ksh93 with `S_IRUSR|S_IWUSR`, mksh with 0600, BusyBox with 0600, yash with `S_IRUSR|S_IWUSR`, and yash refuses to use a file that has any group or other permission bit and silently runs without history (sources above).
  A `umask` or `chmod` mistake is therefore a read exposure for bash and zsh and a data-loss exposure for yash.
- Integrity: a history file is user-writable text, so it is evidence of intent and not proof of execution.
  The bash history library has been fixed for a crash on overflows caused by hostile timestamp lines (CHANGES, bash-4.4-beta section, item h).
  bash can also copy each line to syslog, but only when compiled with `SYSLOG_HISTORY`, which `config-top.h` ships commented out (bash-5.3 config-top.h; bashhist.c, `bash_syslog_history`).
- Robustness: bash's temporary-file logic follows a symlinked `HISTFILE` so the rename lands next to the real file, and it restores the original owner with `chown` after the rename, which matters when `sudo` ran the shell (bash-5.3 lib/readline/histfile.c, `history_tempfile`, `history_do_write`).
  Reads and truncations refuse anything that is not a regular file (`S_ISREG` check in `read_history_range` and `history_truncate_file`), so a FIFO or device as `HISTFILE` gives no history.
- Off switches: `unset HISTFILE` (bash and zsh), `set +o history` (bash), `HISTSIZE=0` (bash), and `SAVEHIST=0` (zsh) stop the file from being written.
  A leading space with `ignorespace` is a convenience for the user and never a control against a determined reader.

## The principal's view

The decision is whether history is a personal convenience, a team asset, or a record, and the answer changes the design.

For a personal interactive setup, pick one shell, choose append-per-command, and make the file large: in bash `histappend`, a large `HISTSIZE` and `HISTFILESIZE`, `HISTCONTROL=ignoreboth:erasedups`, and `PROMPT_COMMAND='history -a'`; in zsh `SHARE_HISTORY` or `INC_APPEND_HISTORY_TIME`, `HIST_IGNORE_SPACE`, `HIST_FCNTL_LOCK` on NFS, and `EXTENDED_HISTORY` if you want durations.
The trade-off is that sharing makes every pane's recall pollute every other pane's, and the safest default for scripts you copy is per-session recall with a shared archive.

For a team, do not standardize on a history setting; standardize on what the history must not contain, enforce that in the tools that take secrets (`read -s`, credential helpers, short-lived tokens), and put the setting in the dotfiles manager so it is reproducible ([[Dotfiles-Managers]]).
For an audit trail, history is the wrong tool: use `sudo` I/O logging, `auditd`, or a command logger that writes to a host you do not control, because an attacker with a shell can edit or unset the history.
For agent, CI, and break-glass shells, start with `HISTFILE` unset and an explicit allowlist of what may be recorded, because the failure mode is a model provider or a log aggregator receiving credentials.

When the requirement is to search years of history across machines with context (directory, exit status, duration), stop tuning shell history and use a structured store such as [[atuin]]; when the requirement is fuzzy recall, put [[fzf]] over the file you already have.
A binary or per-shell format is not a reason to avoid ksh93 or mksh, but it is a reason never to share one `HISTFILE` between shells.

## Interview questions

> [!question] L5: What is the difference between `HISTSIZE` and `HISTFILESIZE` in bash, and what is the zsh equivalent?
>
> > [!success]- Answer
> > `HISTSIZE` bounds the in-memory list and `HISTFILESIZE` bounds the number of lines in the file.
> > zsh calls them `HISTSIZE` (the ring) and `SAVEHIST` (the file).
> > bash defaults `HISTFILESIZE` to `HISTSIZE` after the startup files, so lowering one also shrinks the other unless you set both.
> > zsh defaults `SAVEHIST` to 0, which means nothing is saved.
> >
> > Follow-up: what does `HISTSIZE=0` do in bash?

> [!question] L5: Why does `history` in one terminal not show commands from another terminal that is still open?
>
> > [!success]- Answer
> > bash and zsh keep a private in-memory list, and the other shell's lines reach the file only at its exit unless it saves earlier.
> > Even once they are in the file, the first shell does not reread it unless asked (`history -n`, or zsh `SHARE_HISTORY`).
> > ksh93, mksh, and yash read each other's entries because they write and merge per command.
> >
> > Follow-up: which bash option makes the other terminal's exit save append instead of rewrite, and when does it not matter?

> [!question] L5: Predict the output: a bash 5.3 session with `HISTSIZE=3`, `HISTFILESIZE=1000`, no `histappend`, and a `HISTFILE` holding `old1`, `old2`, `old3` types `echo c1`, `echo c2`, `echo c3`, `echo c4`, and `exit`, so what is in the file afterwards?
>
> > [!success]- Answer
> > The file contains exactly `echo c3`, `echo c4`, `exit`.
> > Five lines were typed and the list holds three, so `history_lines_this_session` exceeds `where_history()` and bash takes the rewrite path.
> > The old lines and `echo c1` and `echo c2` are gone.
> > The lab measures this on bash 3.2.57 and 5.3.20.
> >
> > Follow-up: what changes with `shopt -s histappend`, and which lines are still lost?

> [!question] L6: Debug this profile, because users report that their history disappears and that zsh shows binary junk.
>
> ```sh
> # ~/.profile, read by bash, zsh (login), ksh93, and mksh
> export HISTFILE=$HOME/.history
> export HISTSIZE=5000
> ```
>
> > [!success]- Answer
> > One file is shared by shells that use incompatible formats.
> > ksh93 and mksh find the wrong magic bytes at startup and unlink the file; the next bash or zsh reads whatever the last ksh wrote as text.
> > Give each shell its own file in its own startup file, and do not export `HISTFILE`, because child shells inherit it.
> > The lab confirms the ksh93 delete: `old1` is gone after one session.
> >
> > Follow-up: which shell would instead adopt the foreign file, and how?

> [!question] L6: Why is `histappend` alone not enough for "never lose a command" in bash?
>
> > [!success]- Answer
> > The save at exit still depends on `history_lines_this_session` and on the list being capped at `HISTSIZE`, so a long session loses its early lines.
> > A kill before the exit handler runs loses the whole session.
> > Two shells that both trim with `HISTFILESIZE` can still lose updates through the temporary-file rename.
> > The fix is to write as you go: `PROMPT_COMMAND='history -a'`, a large `HISTSIZE`, and an archive of the file.
> >
> > Follow-up: what is the cost of `history -a; history -c; history -r` per prompt?

> [!question] L6: Why is `fc` required to be intrinsic, and what happens on macOS if you run `/usr/bin/fc`?
>
> > [!success]- Answer
> > The history list is state inside the shell process, and an external process cannot read the memory of its parent.
> > POSIX therefore exempts `fc` from `PATH` search (POSIX.1-2024 XCU 1.7).
> > macOS ships `/usr/bin/fc` as a wrapper that runs `builtin fc` in a new shell, which has an empty history, so `/usr/bin/fc -l` lists nothing and `/usr/bin/fc -s` prints `fc: no command found`.
> >
> > Follow-up: which other utilities in the POSIX intrinsic table share this property?

> [!question] L7+: Design the history behavior for 40 tmux panes per developer on laptops and on an NFS home directory.
>
> > [!success]- Answer
> > On laptops use per-command writes: zsh `INC_APPEND_HISTORY_TIME` (accurate durations, no cross-pane recall pollution) or bash `history -a` per prompt, with a large file.
> > On NFS do not share one file: `O_APPEND` can corrupt a file under concurrent NFS appends, so use a per-host file or `HIST_FCNTL_LOCK` in zsh.
> > Add periodic archival to a store that handles concurrency, such as atuin, instead of making the shell file the source of truth.
> > State the trade-off: pane isolation versus global recall.
> >
> > Follow-up: what would you monitor to detect a corrupted history file?

> [!question] L7+: A security team asks you to use shell history as the audit log for production access, so what do you answer?
>
> > [!success]- Answer
> > No: the file is user-writable text, written at exit or per command depending on the shell, and `unset HISTFILE`, `kill -9`, `set +o history`, or a second shell avoids it.
> > bash's syslog path exists only when compiled with `SYSLOG_HISTORY`, which is off in the stock source.
> > Use `sudo` I/O logging, `auditd` with `execve` rules, or a bastion that records the session, and treat shell history as a convenience file with secrets in it.
> >
> > Follow-up: what does the CVE-2026-111079 pattern say about letting tools read history?

> [!question] L7+: Explain why zsh's default history lock is a symlink, and when you would switch it.
>
> > [!success]- Answer
> > The default lock is `symlink()` to `HISTFILE.LOCK`, retried with randomized exponential backoff for ten seconds, because exclusive creation by `symlink` is atomic even on filesystems where `O_EXCL` or `fcntl` locks were unreliable, and it does not need the file to exist.
> > `HIST_FCNTL_LOCK` uses `fcntl(F_SETLKW)` on the whole file, which is faster on modern systems and avoids stale lock files, and the documentation says it avoids corruption on NFS.
> > Switch when the file is on a modern local or NFS filesystem that supports record locks reliably.
> >
> > Follow-up: what does zsh do if the lock is still held after ten seconds?

> [!question] L6: Predict the output: in bash with `HISTCONTROL=erasedups` the user types `echo a`, `echo b`, `echo a`, and `exit`, so what does the file contain, and what would zsh with the same variable set save?
>
> > [!success]- Answer
> > bash saves `echo b`, `echo a`, `exit`, because `erasedups` removes the older `echo a` when the new one is added.
> > zsh ignores `HISTCONTROL` and saves both `echo a` lines; it needs `HIST_IGNORE_ALL_DUPS` to match.
> > The lab asserts both results.
> >
> > Follow-up: what is the difference between `ignoredups` and `erasedups`?

## Related

Prerequisites: [[Writing-zsh-Completions]]

Next: [[fzf]]

See also: [[Startup-File-Decision-Table]], [[atuin]], [[Dotfiles-Managers]], [[Readline-and-inputrc]], [[Aliases]], [[Prompt-Design-and-Performance]], [[Writing-bash-Completions]], [[Nix-home-manager]]

## Further reading

- POSIX.1-2024 XCU `fc`: the whole standard contract for history, including what it leaves unspecified for concurrent shells.
- POSIX.1-2024 XCU `sh`, Command History List: the one paragraph that says the file format is unspecified.
- POSIX.1-2024 XSH `write`: the `O_APPEND` positioning guarantee that append-based persistence depends on.
- bash-5.3 `bashhist.c`, `lib/readline/histfile.c`, `lib/readline/history.c`: the filter, the append-or-rewrite rule, and the temp-file rename.
- bash-5.3 `doc/bashref.texi` (Bash Variables, The Shopt Builtin): the maintained description of `HISTCONTROL`, `HISTSIZE`, `HISTFILESIZE`, `HISTTIMEFORMAT`, and `histappend`.
- zsh-5.9 `Src/hist.c` and `Doc/Zsh/options.yo` (History): the most complete shared-history implementation, including the lock protocol.
- ksh93u+m `src/cmd/ksh93/edit/history.c`: the original per-command shared file and the trim-only-when-idle rule.
- mksh R59 `histrap.c` and `mksh.1`: size-checked merge on every write, and the maintainer's own warning about trimming.
- yash 2.58.1 `history.c`: a revisioned, locked text format that tracks live shell pids.
- Linux man-pages `open(2)`: the NFS caveat for `O_APPEND`.
- NVD CVE-1999-0408, CVE-2016-4755, CVE-2026-25918, CVE-2026-111079: records of history files exposed by permissions, arguments, and tooling.
