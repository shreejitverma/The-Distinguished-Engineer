---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/subst.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/redir.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/redir.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/expand.c?h=v0.5.12"
  - "https://man7.org/linux/man-pages/man2/dup.2.html"
  - "https://zsh.sourceforge.io/Doc/Release/Options.html"
  - "https://zsh.sourceforge.io/Doc/Release/Redirection.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2014-7186"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/command.html"
---

# Expansion and Redirection Cheat Sheet

> [!summary] Claim
> A simple command is processed in a fixed order - words are expanded in four stages (substitutions, field splitting, pathname expansion, quote removal), then redirections run left to right as `open(2)`, `dup2(2)` and `close(2)` calls, then prefix assignments are applied - and almost every classic shell bug is a violation of that order or of the rule that only unquoted results of expansions are split and globbed.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

This page summarizes and links the notes that explain each rule; every table row names the lab test or the source that proves it.

## TL;DR

- Mechanism: for each command word the shell does tilde, parameter, command and arithmetic expansion in one beginning-to-end pass, then field splitting, then pathname expansion, then quote removal; redirections are separate, run after the words are expanded, and are applied strictly left to right (POSIX.1-2024 XCU 2.6, 2.7, 2.9.1.1).
- Rule: quote every expansion (`"$v"`, `"$@"`, `"$(cmd)"`) unless you want splitting and globbing, and write `cmd >file 2>&1`, never `cmd 2>&1 >file`, to capture both streams.
- Trap: the same text means different things in different shells - native zsh does not split or glob unquoted parameters, bash outside POSIX mode splits and globs a redirection operand, dash treats `&>file` as `&` followed by `>file`, and native zsh tees `>file | cmd` into the pipe (MULTIOS).
- Portability fact: the POSIX behavior holds in every other shell the lab covers; the divergences are concentrated in zsh (native), bash outside POSIX mode (redirection operands), and in `&>` and `export x=$v` support (measured in the lab and in the shell matrix, as of 2026-11).
- When not to use it: do not build commands by string expansion at all - pass arguments as arrays or `"$@"`, use `printf '%s\n'` and `--`, and move to a real language once quoting depth passes two levels or the data is untrusted.

## Mental model

```mermaid
flowchart TD
    A["Simple command text"] --> B["Sort words into<br/>assignments, redirections, command words<br/>(2.9.1.1 step 1)"]
    B --> C["Expand command words:<br/>tilde, parameter, command substitution,<br/>arithmetic, beginning to end (2.6 step 1)"]
    C --> D["Field splitting<br/>unquoted expansion results only (2.6.5)"]
    D --> E["Pathname expansion<br/>unless set -f (2.6.6)"]
    E --> F["Quote removal<br/>always last (2.6.7)"]
    F --> G["Redirections, left to right:<br/>expand operand, open, dup2, close (2.7)"]
    G --> H["Prefix assignments<br/>expanded, then exported to the command"]
    H --> I["Run: builtin in place,<br/>or fork and execve with fds 0-2 already wired"]
    G -. "open or dup2 fails" .-> J["Command not run, status above 0;<br/>special built-ins make a non-interactive shell exit (2.8.1)"]
```

The shell first sorts the words of a simple command into assignments, redirections and the command name plus arguments, and saves the first two groups for later.
It then expands the command words: step 1 of 2.6 runs the four substitutions in one pass, so a result such as `$HOME` produced by a variable is never rescanned, and only the results that were not inside double quotes are handed to field splitting and then to pathname expansion.
Quote removal runs last and only strips the quote characters that were in the source word, which is why a quote character that arrived inside a variable value survives.
Only after all words exist does the shell walk the redirections from left to right, expanding each operand without field splitting, opening files, and duplicating descriptors with `dup2(2)`, so `2>&1` copies whatever descriptor 1 is at that moment.
A failed redirection stops the command before it runs, and for a special built-in it also ends a non-interactive shell; if everything succeeds the prefix assignments are applied and the command runs.

## How it works

### 1. Where expansion sits in a simple command (POSIX.1-2024 XCU 2.9.1.1)

The specification lists the order: save assignments and redirections, expand the first remaining word and take its first field as the command name (expanding further words if it vanished), expand the rest into arguments, then perform redirections, then expand and apply each assignment (POSIX.1-2024 XCU 2.9.1.1).
Steps 3 and 4 may swap when there is no command name or the command is a special built-in, and it is unspecified whether the expansions for assignments and redirections happen in the current environment or the command's environment (POSIX.1-2024 XCU 2.6).
A consequence you can observe: `echo $((i = 7)) >f$i` creates `f7`, because the arguments are expanded before the redirection operand (lab test "redirections run after the words of the command are expanded").
With no command name, redirections run in a subshell environment unless the `exec` special built-in is used, which is why `>file` alone creates or truncates the file without leaving descriptors open (POSIX.1-2024 XCU 2.9.1.3).

For declaration utilities such as `export`, a word that looks like a variable assignment is expanded as an assignment: tilde after `=` and after each colon, no field splitting, no pathname expansion (POSIX.1-2024 XCU 2.9.1.1).
An implementation may decide that lexically, so `cmd=export; $cmd x=$v` is allowed to split (POSIX.1-2024 XCU 2.9.1.1).
The lab shows posh 0.14.1 failing even the static case, `export x=$v`, which it splits (known divergence, shell matrix, as of 2026-10; re-measured on posh 0.14.1, 2026-11).

### 2. The four word-expansion stages (POSIX.1-2024 XCU 2.6)

| Step | What happens | Produces | Skipped when |
| --- | --- | --- | --- |
| 0 (extension) | Brace expansion `{a,b}`, `{1..3}` may run first | Several words from one | Not in POSIX sh; applies only where field splitting would apply |
| 1 | Tilde, parameter, command, arithmetic, beginning to end | One field per word, except `"$@"` and `"$*"` | Single-quoted text; backslash-escaped `$` |
| 2 | Field splitting at `IFS` | Zero, one or many fields | Quoted results; `IFS` set to the empty string |
| 3 | Pathname expansion | Sorted matches, or the pattern unchanged | `set -f`; no unquoted `*`, `?`, `[` |
| 4 | Quote removal | Final literal bytes | Never skipped, always last |

The specification states the fields-from-one-word rule precisely: a word expands to a single field, "except" for splitting, pathname expansion, brace expansion and the special parameters `@` and `*` (POSIX.1-2024 XCU 2.6).
Command substitution results are never processed for further tilde, parameter, command or arithmetic expansion (POSIX.1-2024 XCU 2.6.3), which the lab shows with `v='$HOME $(echo hi) $((1+1))'; set -- $v` yielding three literal words.
After quote removal the shell still remembers which characters were quoted, which is how `case` and `${x%pattern}` can treat a quoted `*` as a literal (POSIX.1-2024 XCU 2.6.7 note).

Implementations keep the stages as separate passes.
In GNU bash `expand_word_list_internal` calls `brace_expand_word_list`, then `shell_expand_word_list` (which covers tilde, parameter, command, arithmetic and splitting), then `glob_expand_word_list` unless globbing is disabled, in which case it calls `dequote_list` instead (bash-5.3 subst.c, `expand_word_list_internal`).
In dash 0.5.12 the same split is visible as `expandarg`, `ifsbreakup`, `expandmeta` (with `expmeta` doing the directory walk) and `_rmescapes` (dash-0.5.12 src/expand.c).
Native zsh departs from the specification by design: `SH_WORD_SPLIT` and `GLOB_SUBST` are off, so an unquoted `$v` is one word and its `*` is literal; `NOMATCH` is on, so an unmatched pattern is an error; `--emulate sh` turns the first two on and `NOMATCH` off (zsh Options documentation, as of 5.9).

### 3. Field splitting in one paragraph (POSIX.1-2024 XCU 2.6.5)

If `IFS` is unset it behaves as space, tab and newline; if it is set and empty, nothing is split but an unquoted expansion that produced an empty string is still removed.
Whitespace `IFS` characters collapse; every non-whitespace `IFS` character is a terminator, so `a:b:` is two fields and `:` alone is one empty field, and a trailing terminator does not start a new field.
Only bytes that came from an unquoted expansion are examined; literal bytes in the word are never split.
The lab measures the one famous exception: `zsh --emulate sh` returns an extra empty field for a trailing non-whitespace delimiter (`a:b:` gives three fields, `:a::b:` gives five), where POSIX and every other shell the lab ran give two and four.
posh 0.14.1 errs the other way for a value made only of delimiters: with `IFS=:` the value `:` gives no field at all and `::` gives one, where POSIX gives one and two (measured in the shell matrix, 2026-12-02; the lab asserts the `:` case).
Zsh also never splits an arithmetic result, even in `sh` emulation, and neither does posh 0.14.1, while the specification does (lab test "arithmetic results are field split like any other unquoted expansion"; posh measured in the shell matrix, as of 2026-11).

### 4. Pathname expansion (POSIX.1-2024 XCU 2.6.6, 2.14.3)

A pattern with an unquoted `*`, `?` or `[` is matched against directory entries component by component; a `/` must be matched by a literal `/`; a leading `.` must be matched by a literal `.`; matches are sorted by the locale's collation order; a pattern that matches nothing is left unchanged (POSIX.1-2024 XCU 2.14.3).
Unreadable or non-searchable directories are not errors: expansion continues as if nothing matched (POSIX.1-2024 XCU 2.14.3).
`set -f` turns this stage off and nothing else; the lab shows native zsh as the exception, where `-f` means `NO_RCS` and `set -o noglob` is required.

### 5. Parameter expansion forms (POSIX.1-2024 XCU 2.6.2)

| Form | Unset | Set, null | Set, non-null |
| --- | --- | --- | --- |
| `${v:-w}` | `w` | `w` | `$v` |
| `${v-w}` | `w` | empty | `$v` |
| `${v:=w}` | assign `w` | assign `w` | `$v` |
| `${v=w}` | assign `w` | empty | `$v` |
| `${v:?w}` | error, exit | error, exit | `$v` |
| `${v?w}` | error, exit | empty | `$v` |
| `${v:+w}` | empty | empty | `w` |
| `${v+w}` | empty | `w` | `w` |

The word `w` is expanded only when it is needed, and the lab prints the null-versus-unset cells (`defaults:` line below).
`${#v}` is the length in characters; `${v%p}`, `${v%%p}`, `${v#p}` and `${v##p}` remove the smallest or largest suffix or prefix that matches the pattern `p`; quoting characters inside the braces makes them literal, so `${x%%"*"}` removes a literal asterisk while `${x%%*}` removes everything (POSIX.1-2024 XCU 2.6.2, lab test "quoting a character inside a trim pattern makes it literal").
Special parameters and the null-versus-unset rules are covered in [[Special-Parameters]] and [[Null-versus-Unset]].

### 6. Other substitutions

| Syntax | Rule | Trap |
| --- | --- | --- |
| `~`, `~/x` | Leading unquoted tilde becomes `$HOME`; the replacement is treated as quoted (POSIX.1-2024 XCU 2.6.1) | A tilde inside a variable value is never expanded (lab) |
| `$(cmd)` | Runs in a subshell environment; every trailing newline of the output is removed, interior ones stay (POSIX.1-2024 XCU 2.6.3) | `$(printf 'a\n\n\nb\n\n\n')` is `a`, two newlines, `b` (lab `cmdsub:` line) |
| `$((expr))` | Signed long arithmetic; an invalid expression is an expansion error (POSIX.1-2024 XCU 2.6.4) | `m=010; echo $((m + 1))` prints 9 in bash and dash but 11 in zsh, mksh and ksh93 (shell matrix, as of 2026-11); see [[Arithmetic-Expansion]] |
| `$'...'` | Dollar-single-quotes are standardized in POSIX.1-2024 XCU 2.2.4 | dash 0.5.12 and posh 0.14.1 do not support them (shell matrix, as of 2026-10), see [[Dollar-Single-Quotes]] |
| `"$@"` | One field per positional parameter, zero fields when there are none (POSIX.1-2024 XCU 2.6) | See [[Special-Parameters]] for `$*` and `$@` unquoted |

### 7. Redirection operators and the system calls behind them (POSIX.1-2024 XCU 2.7)

| Operator | Meaning | System call shape | Section |
| --- | --- | --- | --- |
| `[n]<word` | Open for reading on `n` (default 0) | `open(O_RDONLY)` then `dup2` onto `n` | 2.7.1 |
| `[n]>word` | Open for writing, truncate; refused by noclobber if the file exists and is regular | `open(O_WRONLY\|O_CREAT\|O_TRUNC)`, or `O_EXCL` under `set -C` | 2.7.2 |
| `[n]>\|word` | Same, ignoring noclobber | `open(O_WRONLY\|O_CREAT\|O_TRUNC)` | 2.7.2 |
| `[n]>>word` | Append | `open(O_WRONLY\|O_CREAT\|O_APPEND)` | 2.7.3 |
| `[n]<>word` | Open read-write, create, no truncation | `open(O_RDWR\|O_CREAT)` | 2.7.7 |
| `[n]<&k`, `[n]>&k` | Make `n` a copy of descriptor `k` | `dup2(k, n)` | 2.7.5, 2.7.6 |
| `[n]<&-`, `[n]>&-` | Close `n`; closing an unopened descriptor is not an error | `close(n)` | 2.7.5, 2.7.6 |
| `[n]<<word`, `<<-` | Here-document on `n` | pipe or temporary file, then `dup2` | 2.7.4 |

The flag sets in the table are the ones dash 0.5.12 passes in `openredirect` (dash-0.5.12 src/redir.c, `openredirect`: `O_RDONLY`, `O_RDWR|O_CREAT`, `O_WRONLY|O_CREAT|O_TRUNC`, `O_WRONLY|O_CREAT|O_APPEND`), and `dupredirect` there ends in `dup2(f, fd)` followed by `close(f)` for file redirections (dash-0.5.12 src/redir.c, `dupredirect`).
`sh_open` opens with mode `0666`, so the process `umask` decides the final permissions (dash-0.5.12 src/redir.c, `sh_open`).
Linux documents `dup2` as closing and reusing the target descriptor atomically, which avoids the race a separate `close` then `dup` would have with a signal handler or another thread (dup(2), as fetched 2026-11-29).

POSIX requires only descriptors 0 to 9 to work in redirections; larger numbers are implementation-defined, and the `{name}>file` form is implementation-defined too (POSIX.1-2024 XCU 2.7).
Bash allocates the `{name}` descriptor at 10 or above with `fcntl(fd, F_DUPFD, SHELL_FD_BASE)`, where `SHELL_FD_BASE` is 10 (bash-5.3 redir.c, `do_redirection_internal`).

The operand rules matter as much as the operator: the word after `<<` and `<<-` gets quote removal, and whether it gets any other expansion is unspecified; the word after every other operator gets tilde, parameter, command and arithmetic expansion and quote removal, with no field splitting listed, and a non-interactive shell must not perform pathname expansion on it (POSIX.1-2024 XCU 2.7).
Bash implements the permitted variants: `redirection_expand` sets `W_NOSPLIT` when `posixly_correct`, and a result that is not exactly one word makes it return `NULL`, which `redirection_error` reports as "ambiguous redirect" (bash-5.3 redir.c, `redirection_expand`); in POSIX mode a non-interactive shell also sets `W_NOGLOB` on the operand (bash-5.3 redir.c, `do_redirection_internal`).
Outside POSIX mode bash therefore splits and globs the operand (the lab measures `>$f` with `f='x y'` failing and `: >*.txt` truncating a single match), and native zsh with MULTIOS globs it too (zsh Redirection documentation: `: > *` truncates every file).

### 8. Order, duplication and descriptor sharing

Redirections are evaluated from beginning to end (POSIX.1-2024 XCU 2.7).
`2>&1` means `dup2(1, 2)` at that moment, so `cmd >file 2>&1` points both descriptors at the file while `cmd 2>&1 >file` copies the old stdout (a terminal or a pipe) onto descriptor 2 and only then repoints descriptor 1; the lab's `dup-first:` line shows `captured=err file=out,`.
A duplicate shares one open file description, so both streams use one offset and append in order; two separate `>file` and `2>file` open the file twice and the second write overwrites the first (lab tests "2>&1 shares one open file description" and "two redirections of one file make two open file descriptions").
Because the shell opens and truncates the target before the command starts, `sort f >f` empties `f` before `sort` can read it (lab test, POSIX.1-2024 XCU 2.7.2).
A redirection on a builtin or compound command must be undone afterwards; dash keeps the old descriptor with `fcntl(from, F_DUPFD, 10)` and marks it close-on-exec (dash-0.5.12 src/redir.c, `savefd`), and bash keeps an undo list built by `add_undo_redirect` (bash-5.3 redir.c).

### 9. noclobber (POSIX.1-2024 XCU 2.7.2)

Under `set -C`, `>` must fail if the target exists and is a regular file or a symbolic link that resolves to one, with the existence check, creation and open done atomically as for `open` with `O_CREAT|O_EXCL`; `>|` and `>>` are not affected, and `/dev/null` is not a regular file so `>/dev/null` still works (lab line `noclobber: refused=yes override=y devnull=ok`).
Bash's `noclobber_open` does `stat`, returns a refusal for a regular file, and otherwise opens with `O_EXCL` when the file did not exist, then re-checks with `fstat` so a file swapped in between is caught (bash-5.3 redir.c, `noclobber_open`).
Dash's `openredirect` does the same dance with `stat64`, `O_CREAT|O_EXCL`, and an `fstat64` check on a non-regular existing file (dash-0.5.12 src/redir.c, `openredirect`).
The specification leaves the file-type check non-atomic, so a misleading diagnostic is possible in a race, and says so (POSIX.1-2024 XCU 2.7.2).

### 10. Here-documents (POSIX.1-2024 XCU 2.7.4)

If any part of the delimiter word is quoted, the delimiter is the quote-removed word and the body is literal; otherwise the body gets parameter, command and arithmetic expansion, a backslash escapes only `$`, backquote, backslash and newline, and a double quote is not special (POSIX.1-2024 XCU 2.7.4).
`<<-` strips leading tabs as the lines are read, so a tab produced by an expansion survives; the closing delimiter is matched against the raw line, so an expansion that would produce the delimiter does not end the document (lab tests).
For delivery, bash writes a document that fits `HEREDOC_PIPESIZE` (default `PIPESIZE`, the pipe capacity the build measures, else `PIPE_BUF`, else 4096; fixed at 4096 on FreeBSD; also checked against `F_GETPIPE_SZ` at run time) into a pipe without forking, uses `/dev/null` for an empty document, and otherwise falls back to a temporary file (bash-5.3 redir.c, `here_document_to_fd`).
Dash writes documents up to `PIPESIZE` (`PIPE_BUF`, else 4096) straight into a pipe and forks a writer child for larger ones (dash-0.5.12 src/redir.c, `openhere`).
The descriptor is therefore a pipe or a file depending on size and shell, and a portable script must not seek on it (POSIX.1-2024 XCU 2.7.4).

### 11. Redirection errors (POSIX.1-2024 XCU 2.8.1)

| Failing construct | Non-interactive shell | Lab result |
| --- | --- | --- |
| Redirection on a special built-in | shall exit | exits in dash, ksh93u+ and ksh93u+m, mksh, posh, BusyBox ash, zsh in `sh` mode, bash in POSIX mode, yash under `posixlycorrect`; continues in native zsh, in bash outside POSIX mode and in yash's default mode |
| Redirection on a compound command, function, or other utility | shall not exit | continues everywhere; status 1 (dash and yash 2) |
| Expansion error, variable assignment error | shall exit | see [[Special-Built-ins-versus-Utilities]] |

## Numbers and limits

| Item | Value | Source or lab |
| --- | --- | --- |
| Descriptors guaranteed usable in redirections | 0 to 9 | POSIX.1-2024 XCU 2.7 |
| Descriptor floor for shell-saved and `{var}` descriptors | 10 | bash-5.3 redir.c `SHELL_FD_BASE`; dash-0.5.12 redir.c `savefd` (`F_DUPFD`, 10) |
| Word-expansion stages | 4 (plus brace expansion as an extension) | POSIX.1-2024 XCU 2.6 |
| Here-document size sent through a pipe without a temp file or fork | bash: build-measured pipe capacity, else `PIPE_BUF`, else 4096 bytes; dash: `PIPE_BUF`, else 4096 bytes | bash-5.3 redir.c `HEREDOC_PIPESIZE`; dash-0.5.12 redir.c `PIPESIZE` |
| `PIPE_BUF` seen by `getconf PIPE_BUF /` | 4096 on Linux, 512 on macOS | measured in the shell matrix, as of 2026-10 |
| Mode used when a redirection creates a file | `0666` before `umask` | dash-0.5.12 redir.c `sh_open` |
| Fields from `v=' x  *.txt  ~ $HOME "q" '` unquoted, with `a.txt` and `b.txt` present | 6 (POSIX shells), 1 (native zsh) | lab `unquoted:` line, run 2026-11-29 |
| Fields from `IFS=:` and `:a::b:` | 4 (POSIX), 5 (`zsh --emulate sh`), 1 (native zsh) | lab test, zsh 5.9.2, as of 2026-11-29 |
| Lines reaching `wc -l` from `both >f 2>&1 \| wc -l` | 0 in most shells, 2 in native zsh | lab test, zsh 5.9.2, as of 2026-11-29 |
| Exit status of a failed non-special redirection | 1 (bash, zsh, ksh93u+, ksh93u+m, mksh, posh, BusyBox ash), 2 (dash, yash) | lab test and shell matrix, run 2026-11-29 |
| `wc -l` output on macOS | leading spaces (`printf 'a\n' \| wc -l` prints them), so the lab strips with `tr -d ' '` | measured on macOS, 2026-11-29 |

## Portability

Cells for mksh, posh and ksh93u+m 1.0.10 (Debian 13), and yash 2.58.1 and BusyBox ash 1.37.0 (Alpine 3.22), were measured in the shell matrix images on 2026-11-29 with the same probes the lab asserts.
All other cells were produced by running the lab on 2026-11-29 with bash 5.3.15 and bash 3.2.57 on macOS, dash, zsh 5.9.2 (native and `--emulate sh`) and ksh93u+ 2012-08-01 (`/bin/ksh`).

Expansion rules:

| Shell | Unquoted `$v` split and globbed | `IFS=:`, `a:b:` fields | Arithmetic result split | `export x=$v` keeps spaces | `set -f` disables globbing |
| --- | --- | --- | --- | --- | --- |
| POSIX sh (spec) | yes | 2 | yes | yes (declaration utility) | yes |
| macOS bash 3.2 (`/bin/bash`, `/bin/sh`) | yes | 2 | yes | yes | yes |
| current bash (5.3) | yes | 2 | yes | yes | yes |
| zsh native | no, one word | 1 (no split) | no | yes | no (`-f` is `NO_RCS`; use `set -o noglob`) |
| zsh `--emulate sh` | yes | 3 (extra empty field) | no | yes | yes |
| dash | yes | 2 | yes | yes | yes |
| ksh93 (93u+ and 93u+m) | yes | 2 | yes | yes | yes |
| mksh | yes | 2 | yes | yes | yes |
| yash | yes | 2 | yes | yes | yes |
| posh | yes | 2 | no (measured) | no, it splits (shell matrix) | yes |
| BusyBox ash | yes | 2 | yes | yes | yes |

Redirection rules:

| Shell | `>$f`, `f='x y'` | `: >*.txt` globs operand | Failed redirect on special built-in exits | `cmd &>f` redirects both | `>f \| cmd` also tees into the pipe |
| --- | --- | --- | --- | --- | --- |
| POSIX sh (spec) | one file `x y` | no (non-interactive) | yes (2.8.1) | not specified | no |
| bash 3.2 and 5.3, default mode | "ambiguous redirect", nothing created | yes; one match truncated, several refused | no | yes | no |
| bash POSIX mode (`/bin/sh` on macOS is 3.2.57; 5.3 via `set -o posix`) | one file `x y` | no | yes | yes (measured on 3.2.57) | no |
| zsh native | one file `x y` | yes, every match truncated (MULTIOS) | no | yes | yes (MULTIOS) |
| zsh `--emulate sh` | one file `x y` | no | yes | yes | no |
| dash | one file `x y` | no | yes | no, it is `&` then `>f` | no |
| ksh93u+ 2012 (`/bin/ksh` on macOS) | one file `x y` | no | yes | no | no |
| ksh93u+m 1.0.10 | one file `x y` | no | yes | yes | no |
| mksh, BusyBox ash | one file `x y` | no | yes | yes | no |
| posh | one file `x y` | no | yes | no | no |
| yash | one file `x y` | no | no by default, yes under `set -o posixlycorrect` | no | no |

Utilities used by the lab, which differ by implementation:

| Utility | Difference | Handling |
| --- | --- | --- |
| `wc -c`, `wc -l` | macOS `wc -l` pads the number with spaces; GNU wc (Debian 13) and BusyBox wc (Alpine 3.22) print the bare number for piped input (`printf 'a\n' \| wc -l` gives `1`), all measured 2026-11-29 | strip with `tr -d ' '` |
| `ls` | Order follows the locale's collation | `LC_ALL=C ls` where order matters |
| `od -c` | Column layout is implementation-specific | the lab uses `tr` instead |
| `tr`, `cat`, `sort` | Behavior used here is POSIX | no branch needed |
| uutils coreutils | Not exercised by this lab | see [[Userland-Differences-Map]] |

## Worked example

The lab is [lab](../labs/27-expansion-and-redirection-cheat-sheet/): two ledger scripts that print one fact per line, and two bats files that assert every line per shell family.
`expansion-ledger.sh`, verbatim:

```sh
#!/bin/sh
# expansion-ledger: show what each stage of word expansion does to one value.
# Usage: expansion-ledger.sh DIR   (DIR is an empty scratch directory the script fills)
# Prints one "label: N args: <a> <b>" style line per probe.
cd "$1" || exit 2
: >a.txt
: >b.txt

# show ARG...: print the argument count, then each argument between angle brackets.
show() {
  printf '%d args:' "$#"
  if [ "$#" -gt 0 ]; then
    printf ' <%s>' "$@"
  fi
  printf '\n'
}

# shellcheck disable=SC2016,SC2089 # the value holds literal quotes and a literal $HOME on purpose
v=' x  *.txt  ~ $HOME "q" '
e=''

# shellcheck disable=SC2086,SC2090,SC2248 # the point of the probe is the unquoted expansion
{
  printf 'unquoted: '
  show $v
  printf 'quoted: '
  show "$v"
  printf 'empty-unquoted: '
  show $e
  printf 'empty-quoted: '
  show "$e"
}

n=$(printf 'a\n\n\nb\n\n\n')
flat=$(printf '%s' "$n" | tr '\n' /)
printf 'cmdsub: <%s>\n' "$flat"

# The nine cells of the POSIX 2.6.2 table that matter: unset u, null d.
d=''
unset u
printf 'defaults: u:-<%s> u-<%s> d:-<%s> d-<%s> d:+<%s> d+<%s> u+<%s>\n' \
  "${u:-D}" "${u-D}" "${d:-D}" "${d-D}" "${d:+P}" "${d+P}" "${u+P}"

x=7
printf 'arith: %s %s\n' "$((1 + 2))" "$((x * 2))"

```

Run with `bash expansion-ledger.sh DIR` on 2026-11-29 (bash 5.3.15, macOS arm64), the script prints:

```text
unquoted: 6 args: <x> <a.txt> <b.txt> <~> <$HOME> <"q">
quoted: 1 args: < x  *.txt  ~ $HOME "q" >
empty-unquoted: 0 args:
empty-quoted: 1 args: <>
cmdsub: <a///b>
defaults: u:-<D> u-<D> d:-<D> d-<> d:+<> d+<P> u+<>
arith: 3 14
```

Native zsh prints `unquoted: 1 args: < x  *.txt  ~ $HOME "q" >` for the first line and the same for the rest, because it neither splits nor globs the unquoted `$v`; dash printed the same seven lines as bash.

`redirection-ledger.sh`, verbatim:

```sh
#!/bin/sh
# redirection-ledger: show how redirection order, noclobber, <> and quoting behave.
# Usage: redirection-ledger.sh DIR   (DIR is an empty scratch directory the script fills)
# Prints one "label: value" line per probe.
cd "$1" || exit 2

both() {
  echo out
  echo err >&2
}

# join FILE: print the file with newlines turned into commas, so a result fits on one line.
join() {
  tr '\n' , <"$1"
}

# 1. Redirections run left to right: ">file 2>&1" sends both streams to the file.
both >first 2>&1
got=$(join first)
printf 'file-first: %s\n' "$got"

# 2. "2>&1 >file" duplicates the OLD stdout (the command substitution pipe) onto fd 2 first.
cap=$(both 2>&1 >second)
got=$(join second)
printf 'dup-first: captured=%s file=%s\n' "$cap" "$got"

# 3. noclobber: ">" refuses an existing regular file, ">|" overrides, /dev/null is not regular.
set -C
: >guard
if (echo x >guard) 2>/dev/null; then refused=no; else refused=yes; fi
echo y >|guard
if echo z >/dev/null; then devnull=ok; else devnull=refused; fi
set +C
got=$(cat guard)
printf 'noclobber: refused=%s override=%s devnull=%s\n' "$refused" "$got" "$devnull"

# 4. "<>" opens read-write without truncating: the write lands at offset 0.
printf abcdef >rw
{ printf Z >&3; } 3<>rw
got=$(cat rw)
printf 'readwrite: %s\n' "$got"

# 5. A quoted digit is not a file descriptor, and a quoted operator is not an operator.
# The eval strings keep the two tokens adjacent, which a formatter would otherwise change.
eval 'echo \2>quoted-digit'
got=$(cat quoted-digit)
printf 'quoted-digit: file=%s\n' "$got"
qo=$(eval 'echo 2\>quoted-operator')
if [ -e quoted-operator ]; then created=yes; else created=no; fi
printf 'quoted-operator: out=%s created=%s\n' "$qo" "$created"

# 6. Closing a descriptor makes later writes to it fail.
exec 3>closed
exec 3>&-
if (echo x 2>/dev/null >&3) 2>/dev/null; then closed=wrote; else closed=failed; fi
printf 'closed-fd: %s\n' "$closed"

# 7. Here-documents: an unquoted delimiter expands, a quoted one does not.
x=ab
cat >hd-unquoted <<EOT
$x $((2 * 3)) \$x
EOT
cat >hd-quoted <<'EOT'
$x $((2 * 3)) \$x
EOT
got=$(cat hd-unquoted)
printf 'heredoc-unquoted: %s\n' "$got"
got=$(cat hd-quoted)
printf 'heredoc-quoted: %s\n' "$got"

```

Run the same way, bash 5.3.15 prints (dash and native zsh printed identical lines):

```text
file-first: out,err,
dup-first: captured=err file=out,
noclobber: refused=yes override=y devnull=ok
readwrite: Zbcdef
quoted-digit: file=2
quoted-operator: out=2>quoted-operator created=no
closed-fd: failed
heredoc-unquoted: ab 6 $x
heredoc-quoted: $x $((2 * 3)) \$x
```

Reading it: the `\2>file` and `2\>file` lines show that quoting a digit or an operator turns it into an ordinary word (POSIX.1-2024 XCU 2.7), and the `readwrite:` line shows `<>` writing at offset 0 without truncating.
The two bats files assert these lines exactly for every shell family, and add per-family arms for the rows of the portability tables.

## Pitfalls

> [!warning] Redirection order: `2>&1 >file`
> Trigger: `cmd 2>&1 >file | grep err`, written to capture both streams into the file.
> Symptom: stdout goes to the file and stderr goes down the pipe (or terminal), because descriptor 2 was duplicated from the old stdout before descriptor 1 was repointed.
> Fix: write `cmd >file 2>&1`; to send only stderr into a pipe, `cmd 2>&1 >/dev/null | grep err` is the deliberate form (lab `dup-first:` line, POSIX.1-2024 XCU 2.7).

> [!warning] Unquoted expansion splits and globs
> Trigger: `rm -rf $dir/*`, `for f in $(ls)`, `cp $src $dst` with spaces or glob characters in the values.
> Symptom: extra or missing arguments; a pattern in the data matches real files; an empty variable makes the path `/*`.
> A Steam for Linux user reported in January 2015 that the client deleted everything owned by their user, and a commenter pointed at `rm -rf "$STEAMROOT/"*` in `steam.sh` as the cause; the issue thread is the primary record, and the commenter's diagnosis is theirs, not Valve's (github.com/ValveSoftware/steam-for-linux, issue 3671).
> Fix: quote every expansion, use `${dir:?}` to abort when it is unset or null, and prefer `find ... -exec` or arrays over word lists (POSIX.1-2024 XCU 2.6.2 `:?`).

> [!warning] Redirection operand split and globbed in bash and zsh
> Trigger: `echo x >$out` or `: >*.log` in a script run by bash outside POSIX mode or by native zsh.
> Symptom: bash fails with "ambiguous redirect" when the value has spaces, or silently truncates the single file a pattern matches; native zsh truncates every match through MULTIOS; POSIX shells create one file with the literal name.
> Fix: quote the operand, `>"$out"`, always; the lab measures all three behaviors (POSIX.1-2024 XCU 2.7; bash-5.3 redir.c `redirection_expand`).

> [!warning] noclobber is not a lock
> Trigger: relying on `set -C` for mutual exclusion or for protecting a file from `>>` or `>|`.
> Symptom: `>>` and `>|` still write, the result for a dangling symbolic link is left to the implementation, and the type check is not atomic with the open, so a diagnostic can be misleading under a race.
> Fix: use `mkdir` or `ln` for locks and `mktemp` for unique files; treat `set -C` as a typo guard only (POSIX.1-2024 XCU 2.7.2).

> [!warning] Native zsh MULTIOS tees into the pipe
> Trigger: `cmd >file 2>&1 | wc -l` in a zsh script that relies on native behavior.
> Symptom: the pipe also receives the output (the lab counts 2 lines in native zsh and 0 elsewhere).
> Fix: `setopt NO_MULTIOS` or use `{ cmd >file 2>&1; } | ...`; see [[Zsh-versus-POSIX]] (zsh Redirection documentation, section Multios).

> [!warning] `&>` is not POSIX and silently backgrounds in dash
> Trigger: `cmd &>log` in a `#!/bin/sh` script.
> Symptom: dash, posh, yash 2.58.1 and ksh93u+ 2012 parse it as `cmd &` followed by `>log`, so the command runs in the background with output on the terminal and an empty `log`; no error appears.
> bash, zsh, mksh, BusyBox ash and ksh93u+m 1.0.10 implement it, so the same script works on Alpine and fails on Debian (shell matrix, as of 2026-11).
> Fix: write `cmd >log 2>&1` (lab test "&> sends both streams to a file only in shells that implement it").

> [!warning] A failed redirection on a special built-in ends the script
> Trigger: `: >/readonly/dir/x`, `export`, `set`, `eval` or `exec` with a bad redirection in a non-interactive script.
> Symptom: a POSIX shell exits without printing the next line; bash outside POSIX mode, native zsh and yash outside `posixlycorrect` keep going, so the same script behaves differently under `sh` and `bash`.
> Fix: test the target first, or run the construct through `command` if you need to survive it, because `command` suppresses the special properties of a special built-in (POSIX.1-2024 XCU 2.8.1, 2.15 and the `command` utility; `command : >/nonexistent/x` survives in dash and in bash POSIX mode, measured 2026-11-29; lab test).

> [!warning] Truncation happens before the command reads
> Trigger: `sort f >f`, `tr a b <f >f`, `sed ... f >f`.
> Symptom: the file is empty because the shell opened it with `O_TRUNC` before the command ran.
> Fix: write to a temporary file in the same directory and `mv` it over, or use the tool's in-place flag (lab test, POSIX.1-2024 XCU 2.7.2).

> [!warning] Here-document delimiter and tab rules
> Trigger: an indented `EOT` line inside a `<<` document, or a closing delimiter produced by a variable.
> Symptom: the document never ends and swallows the rest of the script; with `<<-` only literal tabs are stripped, never spaces, and never tabs produced by an expansion.
> Fix: use `<<-` with real tabs or no indentation, and quote the delimiter (`<<'EOT'`) when the body must stay literal (lab tests).
> The parser's handling of here-documents has also been a security problem: CVE-2014-7186, the `redir_stack` out-of-bounds access in the bash parser, was triggered by crafted here-documents in bash through 4.3 bash43-026 (NVD record).

> [!warning] Command substitution eats trailing newlines
> Trigger: `data=$(cat file)` then writing `$data` back, or `IFS=$(printf ' \t\n')`.
> Symptom: every trailing newline is gone, so a file with a final blank line round-trips changed, and an `IFS` built this way loses its newline.
> Fix: append a sentinel (`x=$(cmd; echo .); x=${x%.}`) or read the file with `read` and `printf` (POSIX.1-2024 XCU 2.6.3, lab `cmdsub:` line).

## Security and robustness

- Treat every unquoted expansion as an injection point: it creates new words and, through globbing, new files as arguments; a file named `-rf` becomes an option unless you write `--` or use a path that cannot start with a dash.
- Do not use a `./` prefix as a universal fix: it rewrites an absolute path into a different one; use `--`, or prefix only relative names after checking.
- `eval` and `sh -c "$string"` reparse the whole result, so splitting rules and quote handling apply twice; build commands as arrays (`"$@"`) and pass data as arguments, not as code ([[The-eval-Builtin]], [[Quoting-Across-Tool-Boundaries]]).
- A redirection target is an attacker-controlled path when it comes from input: `>` follows symlinks and truncates, creates files with mode `0666` minus `umask` (dash `sh_open`), and with a predictable name in a shared directory is a classic race; create temporary files with `mktemp` and set `umask 077` first.
- `set -f` before splitting untrusted text, and set `IFS` explicitly (`IFS=`, or save and restore it) around any deliberate split; posh inherits `IFS` from the environment instead of resetting it (known shell-matrix divergence).
- Descriptors above 2 are inherited by child processes unless the shell marks them close-on-exec; dash does that for descriptors it saves (`FD_CLOEXEC` in `savefd`), but a descriptor you open with `exec 3>file` is yours to close before running untrusted children ([[Descriptor-Duplication-and-Closing]]).
- Check for errors you would otherwise ignore: a redirection failure on a utility gives status 1 or 2 and the command did not run, so `cmd >out || exit 1` is meaningful, but `cmd 2>/dev/null` hides the diagnostic that explains why.
- A here-document may be a temporary file on some shells and sizes; never put secrets in one on a shared machine without checking where your shell stores it (bash falls back to a temp file for large documents, bash-5.3 redir.c).

## The principal's view

The decision is how much of this to hold in a script at all.
For a short glue script the right standard is: quote everything, `set -u`, one-line redirection forms, `printf` instead of `echo`, and a ShellCheck-clean tree ([[ShellCheck-Warning-Index]] is the lint-side companion to this page); the cost of that discipline is verbosity and a habit of writing `"$@"` and `>"$f"` everywhere.
For anything that parses untrusted data, builds commands from variables, needs real arrays or maps, or must survive both `bash` and `dash` and `zsh`, the trade-off flips: the portability matrix above is long enough that the cheapest correct choice is a language with argument vectors (Python, Go, Rust) and `subprocess` calls that never touch a shell.
When a shell is required, choose one and pin it with the shebang (`#!/bin/bash` with a version check, or `#!/bin/sh` and stay inside POSIX), and keep non-POSIX syntax (`&>`, `{var}>`, `<<<`, process substitution, brace expansion) out of `#!/bin/sh` files because the same file runs under dash on Debian and bash 3.2 on macOS.
Reviewers should ask three questions of any diff: is every expansion quoted, is every redirection order intentional, and does the script assume a shell option (`MULTIOS`, `SH_WORD_SPLIT`, bash POSIX mode) the target machine may not set.

## Interview questions

> [!question] L5: What does `cmd > out 2>&1` do differently from `cmd 2>&1 > out`?
>
> > [!success]- Answer
> > Redirections run left to right, and `2>&1` means `dup2(1, 2)` at that point.
> > In `> out 2>&1` descriptor 1 is the file first, so descriptor 2 becomes the file as well.
> > In `2>&1 > out` descriptor 2 copies the old stdout (terminal or pipe), then descriptor 1 is repointed to the file.
> >
> > Follow-up: How do you send only stderr through a pipe and discard stdout?

> [!question] L5: Why must you write `"$var"` instead of `$var` in most commands?
>
> > [!success]- Answer
> > The unquoted result of a parameter expansion is field split at `IFS` and then pathname expanded.
> > A value with spaces becomes several arguments, a value with `*` is replaced by matching file names, and an empty value disappears entirely.
> > Double quotes make the result one field and stop both stages.
> >
> > Follow-up: Which common shell does not split or glob an unquoted `$var`, and which option changes that?

> [!question] L5: Predict the output.
>
> ```sh
> f() { echo out; echo err >&2; }
> x=$(f 2>&1 >/dev/null)
> echo "[$x]"
> ```
>
> > [!success]- Answer
> > It prints `[err]`.
> > Inside the command substitution descriptor 1 is the capture pipe, `2>&1` copies it onto descriptor 2, and `>/dev/null` then repoints only descriptor 1.
> > The `out` line goes to `/dev/null` and the `err` line travels through the pipe into `x`.
> >
> > Follow-up: What does `x` hold if the redirections are written in the other order?

> [!question] L6: Debug this script: it is meant to sort a file in place but leaves it empty.
>
> ```sh
> #!/bin/sh
> sort data.txt > data.txt
> ```
>
> > [!success]- Answer
> > The shell performs the redirection before the command starts, and `>` opens the file with `O_TRUNC`, so `sort` reads an already empty file (POSIX.1-2024 XCU 2.7.2).
> > Use `sort -o data.txt data.txt`, or write to a temporary file in the same directory and `mv` it over the original.
> > The lab reproduces the empty result in every shell it covers.
> >
> > Follow-up: Why is `mv` of a same-directory temporary file safer than `cp` back over the original?

> [!question] L6: In which order are `f$i` and `$((i = 7))` evaluated in `echo $((i = 7)) >f$i`?
>
> > [!success]- Answer
> > The command words are expanded first, so the arithmetic assignment sets `i`, and the redirection operand `f$i` is expanded afterwards, giving `f7` (POSIX.1-2024 XCU 2.9.1.1).
> > A script that relies on the reverse order would see an unset variable.
> > Where assignments and redirections run in the command's own environment, visibility of the side effect is unspecified, so do not build designs on it.
> >
> > Follow-up: Which special built-in case may reverse steps 3 and 4?

> [!question] L6: Why does `IFS=:; v='a:b:'; set -- $v; echo $#` print 2 in dash and bash, and what is different in `zsh --emulate sh`?
>
> > [!success]- Answer
> > In POSIX field splitting a non-whitespace delimiter terminates a field and does not start a new one, so `a:b:` yields `a` and `b` (POSIX.1-2024 XCU 2.6.5).
> > The lab measures `zsh --emulate sh` producing a third, empty field, and native zsh not splitting at all.
> > Scripts that must run under zsh in sh mode should not depend on a trailing delimiter.
> >
> > Follow-up: What does a lone `:` yield in POSIX shells, and why?

> [!question] L6: Why does `cmd &>log` leave `log` empty in a `#!/bin/sh` script on Debian?
>
> > [!success]- Answer
> > Dash does not implement `&>`; it parses the line as `cmd &` followed by the empty command `>log`.
> > The command runs in the background with its output on the terminal and `log` is just created empty.
> > Use `cmd >log 2>&1`, which is POSIX and works everywhere.
> >
> > Follow-up: How would you detect this class of bashism before shipping the script?

> [!question] L7+: A script behaves differently under `bash script` and `sh script` when a redirection on `:` or `export` fails, so explain why and decide how to make it portable?
>
> > [!success]- Answer
> > POSIX requires a non-interactive shell to exit when a redirection on a special built-in fails (POSIX.1-2024 XCU 2.8.1), and dash, ksh93, mksh, posh, BusyBox ash and bash in POSIX mode do; bash outside POSIX mode, native zsh and yash outside `posixlycorrect` continue.
> > Under `sh` on macOS bash runs in POSIX mode, so even the same binary differs between invocation names.
> > Make it explicit: check the precondition before the built-in, or run it as `command cmd ...` when the failure must be survivable (POSIX.1-2024 XCU `command`: the special properties of a special built-in do not occur), and never rely on either outcome implicitly.
> >
> > Follow-up: Which shell option can you test with `[ -o posix ]` to see bash's mode?

> [!question] L7+: Design the redirection and expansion policy for a shared shell library used under bash, dash and zsh.
>
> > [!success]- Answer
> > Pin the interpreter and reject interactive-only constructs: forbid `&>`, `{var}>`, here-strings and unquoted expansions in review, and lint with ShellCheck.
> > Quote every redirection operand so the bash split and glob behavior and zsh MULTIOS cannot matter, and set `setopt NO_MULTIOS` and `emulate sh` when zsh must run it.
> > Pass data by arguments and `"$@"`, create temporary files with `mktemp`, and test the library under each shell in a matrix, as this lab does with per-family arms.
> > The trade-off is giving up convenient idioms for predictability, which is worth it once more than one shell or one trust boundary is involved.
> >
> > Follow-up: When do you stop and rewrite the library in a language with an argument vector?

> [!question] L7+: `exec 3>file; cmd >&3 3>&-` and `cmd 3>&- >&3` look similar, so what does each do and where does the fork-exec boundary fall?
>
> > [!success]- Answer
> > The first duplicates descriptor 3 onto descriptor 1 and then closes 3 in the command; the second closes 3 first, so `>&3` then fails because descriptor 3 is not open, a redirection error and the command is not run.
> > Redirections happen in the process that will exec (or in the shell with an undo record for built-ins), and the kernel only sees the resulting descriptor table at `execve(2)`.
> > This is why order matters and why `dup2(2)` is atomic on the target (dup(2)).
> >
> > Follow-up: How would you prove it with `ls -l /proc/self/fd` on Linux?

## Related

Prerequisites: [[ShellCheck-Warning-Index]]

Next: [[sed-awk-and-jq-Quick-Reference]]

See also: [[Expansion-Order]], [[Redirection-Order-and-Semantics]], [[Field-Splitting-and-IFS]], [[Pathname-Expansion]], [[Parameter-Expansion]], [[Tilde-Expansion]], [[Command-Substitution]], [[Arithmetic-Expansion]], [[Quote-Removal]], [[Quoting-Backslash-Single-and-Double]], [[Here-Documents]], [[Descriptor-Duplication-and-Closing]], [[Special-Built-ins-versus-Utilities]], [[Zsh-versus-POSIX]], [[Shell-Feature-Portability-Map]], [[Userland-Differences-Map]], [[Signals-Exit-Codes-and-Limits]], [[Shell-and-Unix-Glossary]], [[Word-Expansion-in-subst-c]]

## Further reading

- POSIX.1-2024, Shell Command Language, 2.6 Word Expansions and 2.7 Redirection (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative order, operand rules and the 2.8.1 error table that every row above cites.
- GNU bash 5.3 `subst.c` and `redir.c` (https://sources.debian.org/src/bash/5.3-4/): `expand_word_list_internal`, `redirection_expand`, `noclobber_open` and `here_document_to_fd` are the reference implementation of the behaviors measured here.
- dash 0.5.12 `src/expand.c` and `src/redir.c` (https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/src): the small, readable POSIX implementation, useful for seeing `openredirect`, `dupredirect`, `savefd` and `openhere` side by side.
- Linux man-pages `dup(2)` (https://man7.org/linux/man-pages/man2/dup.2.html): the atomic `dup2` guarantee that makes shell redirection safe.
- zsh manual, Options and Redirection (https://zsh.sourceforge.io/Doc/Release/Options.html, https://zsh.sourceforge.io/Doc/Release/Redirection.html): the authoritative description of `SH_WORD_SPLIT`, `GLOB_SUBST`, `NOMATCH` and MULTIOS.
- NVD record for CVE-2014-7186 (https://nvd.nist.gov/vuln/detail/CVE-2014-7186): the primary record of the bash here-document `redir_stack` bug.
- ValveSoftware/steam-for-linux issue 3671 (https://github.com/ValveSoftware/steam-for-linux/issues/3671): the primary thread for the unquoted-expansion deletion incident.
