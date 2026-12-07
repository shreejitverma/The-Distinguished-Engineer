---
type: concept
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/system.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/printf.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/env.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/V_10_0_P1/ssh.c"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://www.rfc-editor.org/rfc/rfc8259.txt"
  - "https://docs.python.org/3/library/shlex.html"
  - "https://raw.githubusercontent.com/python/cpython/3.13/Lib/shlex.py"
  - "https://docs.python.org/3/library/subprocess.html"
  - "https://nodejs.org/api/child_process.html"
  - "https://kubernetes.io/docs/reference/kubectl/generated/kubectl_exec/"
  - "https://docs.docker.com/reference/cli/docker/container/exec/"
  - "https://docs.docker.com/reference/dockerfile/"
  - "https://www.sudo.ws/docs/man/sudo.man/"
  - "https://nvd.nist.gov/vuln/detail/CVE-2024-24576"
  - "https://nvd.nist.gov/vuln/detail/CVE-2024-27980"
  - "https://nvd.nist.gov/vuln/detail/CVE-2017-1000117"
  - "https://nvd.nist.gov/vuln/detail/CVE-2025-54795"
  - "https://nodejs.org/api/deprecations.html"
---

# Quoting Across Tool Boundaries

> [!summary] Claim
> A command line is text that is parsed again by every tool that takes a string instead of an argument vector, so data needs one level of quoting per such boundary, and the robust design is to send data through a channel nothing parses (positional arguments after `sh -c SCRIPT NAME`, stdin, a file, or an environment variable) instead of quoting it at all.

Part of [Shell and AI Agents](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `execve(2)` takes an argument vector, but a shell, `ssh`, `xargs`, `sudo -s`, and `shell=True` take one string and rebuild the vector by parsing it, so each such tool is a boundary where quoting is consumed.
- Rule: quote once per parsing boundary, innermost first, with a tested function (`'` -> `'\''`), and prefer a channel that is never parsed: `sh -c 'script' name "$@"`, `sh -s -- ARG...`, a quoted-delimiter heredoc, a file, or `"$VAR"` references.
- Trap: the quoting cost is multiplicative (each level turns every `'` into `'\''` and so triples the quote count), and the tool that parses is often not the one you think (`ssh` joins your arguments with spaces, so `ssh host ls "my dir"` runs `ls my dir`).
- Portability: only `'...'` with `'\''` is specified everywhere (POSIX.1-2024 XCU 2.2.2); `printf %q` is not in POSIX, differs between bash 3.2.57 and 5.3, and emits `$'...'` for a newline, which dash 0.5.12 and posh cannot read (dash 0.5.13.5 can, measured).
- When not to use it: do not quote through three or more levels or around untrusted data; write a script file or use a language with an argv API (`subprocess.run([...])`, `execve`) and send data as arguments.

## Mental model

```mermaid
flowchart LR
  M["Model output<br/>one command string"] -->|"JSON string escapes<br/>(RFC 8259 s7)"| H["Harness<br/>decodes JSON"]
  H -->|"argv: sh -c -- STRING"| S1["Shell 1<br/>tokenize, expand,<br/>quote removal"]
  S1 -->|"argv, no reparse"| A["env, nice, find -exec<br/>docker exec, kubectl exec"]
  S1 -->|"argv, joined or re-run as text"| R["Reparsing tool<br/>ssh, sudo -s, sh -c,<br/>xargs, su -c, shell=True"]
  R -->|"string -> parse again"| S2["Shell 2<br/>remote or child"]
  S2 -->|"argv"| T["Target program"]
  A -->|"argv"| T
```

The model emits one string, which a JSON layer escapes and the harness decodes losslessly, so the first boundary adds no quoting problem of its own.
The harness hands that string to a shell as the single operand of `-c`, and shell 1 turns it into an argument vector by tokenizing, expanding, and removing quotes.
If the command then runs an argv-preserving tool (`env`, `nice`, `find -exec ... {} +`, `docker exec`, `kubectl exec --`), the vector passes through untouched and no further quoting is needed.
If it runs a reparsing tool (`ssh`, `sudo -s`, `sh -c`, `xargs`), that tool flattens the vector back into text and a second parser consumes another layer of quotes, which is why the quoting must be written for the last parser and then wrapped once for each earlier one.

## How it works

### A boundary is a place where text becomes a vector or a vector becomes text

The kernel interface is a vector.
`execve(2)` receives `argv` and `envp` as arrays of NUL-terminated strings, the terminating null byte counts toward each string's length, and the call fails with `E2BIG` when the total or any one string is too large (execve(2), man7.org, section ERRORS).
A string in `argv` therefore cannot contain a NUL byte, and nothing in the kernel gives characters like space, quote, or `$` any meaning.
All quoting exists only in the programs that convert between a single string and a vector.

The shell is the main converter.
POSIX defines it in layers (POSIX.1-2024 XCU 2.2, 2.3, 2.6):

1. Token recognition (XCU 2.3) finds word boundaries and quoting, and performs no substitutions: "the result token shall contain exactly the characters that appear in the input unmodified, including any embedded or enclosing quotes or substitution operators".
2. Expansions (XCU 2.6) run on the word: tilde, parameter, command substitution, arithmetic, then field splitting (2.6.5), pathname expansion (2.6.6), and finally quote removal (2.6.7).
3. The resulting fields become `argv` of the command.

A quoting function is the inverse of steps 1 and 2: it must produce text whose tokenization and expansion yield exactly the original bytes.

### The three quoting forms and why single quotes are the primitive

POSIX.1-2024 XCU 2.2 lists the characters that must be quoted to represent themselves: `| & ; < > ( ) $` backquote `\ " '` space, tab, newline.
It also lists characters that "might need to be quoted under certain circumstances": `* ? [ ] ^ - ! # ~ = % { , }`.
A quoter that only handles the first list fails on `~` (tilde expansion), `*` (pathname expansion), `#` (comment at word start), and `{a,b}` in shells with brace expansion.

- Single quotes (XCU 2.2.2): "Enclosing characters in single-quotes ('') shall preserve the literal value of each character within the single-quotes. A single-quote cannot occur within single-quotes."
  There is no escape character inside, so the quoter has nothing context-dependent to get wrong.
  A newline inside single quotes is a literal newline.
- Double quotes (XCU 2.2.3): `$`, backquote, and `\` keep special meaning, `"` must be escaped, and the meaning of `\` depends on the next character (only `$`, backquote, `\`, newline, and a special `"` are escapable).
  A double-quote quoter must escape four characters and know the context.
- Backslash (XCU 2.2.1): preserves the next character, with one exception that matters for generators: a backslash followed by a newline is a line continuation and is removed entirely, so a quoter that backslash-escapes every unsafe character cannot represent a newline this way.
  This is why bash and ksh93 `printf %q` fall back to `$'\n'` for control characters, which creates the portability problem below.

To put a single quote inside single-quoted text, close the quote, emit an escaped quote, and reopen: `'` becomes `'\''`.
The lab's `sh_quote` does exactly that and is the reference implementation in this note.
Bash's own `sh_single_quote` (bash-5.3 lib/sh/shquote.c, `sh_single_quote`) allocates `3 + 4 * strlen(string)` bytes: the worst case is four output bytes per input byte (an input `'` becomes the four bytes `'\''`), plus two wrapping quotes and a NUL.
It special-cases a lone `'` as `\'`.

### How real quoters differ

| Quoter | Rule (source) | Output for `it's a` | Newline |
|---|---|---|---|
| lab `sh_quote` | wrap in `'`, replace `'` with `'\''` | `'it'\''s a'` | literal newline inside quotes |
| bash 5.3 `${v@Q}` | `sh_quote_reusable`: empty -> `''`, control characters -> `$'...'`, else single quotes (bash-5.3 lib/sh/shquote.c, `sh_quote_reusable`; subst.c transform `Q`) | `'it'\''s a'` (measured, 5.3.20) | `$'a\nb'` (measured) |
| bash 5.3 `printf %q` | `ansic_quote` if `ansic_shouldquote`, `%#q` -> `sh_single_quote`, else `sh_backslash_quote` (bash-5.3 builtins/printf.def, case `q`) | `it\'s\ a` (measured) | `$'a\nb'` (measured) |
| Python `shlex.quote` | return as is if it matches only `[\w@%+=:,./-]` (ASCII), else `'` + `s.replace("'", "'\"'\"'")` + `'` (CPython 3.13 Lib/shlex.py) | `'it'"'"'s a'` | literal newline inside quotes |
| zsh `${(q)v}`, `(qq)`, `(qqq)`, `(qqqq)` | measured on zsh 5.9.2 | `it\'s\ a`, `'it'\''s a'`, `"it's a"`, `$'it\'s a'` | `a$'\n'b` for `printf %q` (measured) |

`shlex.quote` and the lab quoter differ only in how they re-enter the quote (`'"'"'` versus `'\''`); both are correct for any POSIX shell.
`shlex.quote` leaves strings made only of safe characters unquoted, which is also correct; the safe set excludes `~`, `*`, `#`, `{`, `}`, and `!`.

### Composition: one level per parsing boundary, and the cost

If the data crosses `n` parsers, it must be quoted `n` times, and the quoting applied last (outermost) is consumed first.
Each application turns every `'` in the previous result into `'\''`, which itself contains three quotes, so the quote count `q` and the length `L` follow `q' = 2 + 3q` and `L' = L + 2 + 3q` (the lab computes this with `quote.sh --lengths`).
A lone `'` grows 1 -> 6 -> 23 -> 76 -> 237 characters over four levels, and even `a b` (no quote) becomes `'a b'` and then triples: 5 -> 13 -> 39.
Hand-written nesting beyond two levels is therefore both unreadable and fragile, and every extra level is one more place for a missed character.

### Which tools reparse and which preserve the vector

| Tool | What it does with its operands | Source |
|---|---|---|
| `sh -c STRING [NAME [ARG...]]` | parses `STRING`; `NAME` becomes `$0`, the rest `$1...` | POSIX.1-2024 `sh` |
| `system()` | behaves as `execl(shell, "sh", "-c", "--", command, (char *)0)`; the `--` was added by Austin Group Defect 1440 | POSIX.1-2024 `system()` |
| Python `subprocess` with `shell=True` and a list | the first item is the command string, "any additional items will be treated as additional arguments to the shell itself" | docs.python.org subprocess |
| Node `child_process.spawn` with `shell` | passing `args` with `shell: true` is deprecated (DEP0190): documentation-only since v23.11.0 and v22.15.0, runtime since v24.0.0, because the values "are not escaped, only space-separated" | nodejs.org child_process; nodejs.org deprecations DEP0190 |
| `ssh host CMD ARG...` | the client concatenates the operands with single spaces and sends one string (ssh.c, `sshbuf_putf(command, "%s%s", i ? " " : "", av[i])`); the remote login shell parses it | openssh-portable V_10_0_P1 ssh.c |
| `sudo -s` and `sudo -i` with a command | the command and arguments are joined with spaces "after escaping each character (including white space) with a backslash except for alphanumerics, underscores, hyphens, and dollar signs" | sudo man page |
| `xargs` | reads its own quoting from stdin: blank-delimited words, with `"..."`, `'...'`, and backslash quoting, unless `-0` | POSIX.1-2024 `xargs` |
| `find -exec UTIL ARG... {} +` | each pathname is passed as a separate argument; `{}` inside a longer argument is implementation-defined | POSIX.1-2024 `find` |
| `env`, `nice` | invoke the utility with the remaining operands as its arguments, with no reparse | POSIX.1-2024 `env` ("Optional arguments shall be passed to utility"); lab for both |
| `docker exec CONTAINER CMD ARG...` | no shell: "The command must be an executable. A chained or a quoted command doesn't work", so `docker exec c "echo a && echo b"` looks for a program with that exact name | docs.docker.com |
| `kubectl exec POD -- CMD ARG...` | no shell; the example text says "do not surround your command and its flags/arguments with quotes unless that is how you would execute it normally" | kubernetes.io |
| Dockerfile `RUN`, `CMD`, `ENTRYPOINT` | shell form uses a command shell; exec form is "parsed as a JSON array" so words need double quotes, and `RUN [ "echo", "$HOME" ]` does not expand `$HOME` | docs.docker.com Dockerfile reference |

The practical consequence is that `docker exec c sh -c 'echo a && echo b'` has two parses (your shell, then the container's `sh`), `ssh host docker exec c sh -c '...'` has three (local shell, remote login shell, container `sh`), and each needs its own level.
The ssh-specific details (login shell choice, rc files, `ForceCommand`) belong to [[SSH-Remote-Command-Quoting]].

### Channels that avoid quoting

Each of these puts data where no tokenizer reads it.

1. Positional parameters after the script: `sh -c 'script using "$@"' NAME ARG...`.
   POSIX defines it: `command_name` is "assigned to special parameter 0" and "the positional parameters (`$1`, `$2`, and so on) in sequence from the remaining argument operands" (POSIX.1-2024 `sh`, `-c`).
   The classic bug is forgetting `NAME`, which makes the first data argument `$0` (lab test "the first operand after the script is `$0`").
2. Script on stdin, data in `argv`: `sh -s -- ARG...` with the script piped in (the lab's `hop.sh script` mode).
   posh 0.14.1 rejects `-s` outright, so this channel needs a POSIX `sh` on the receiving side (lab, Debian image).
   There is no size limit from `ARG_MAX` on the script, and the data never meets a parser.
3. An environment variable plus a reference: pass the literal text `"$DATA"` through the reparse, with `DATA` set in the environment.
   The reference is simple text that every shell reads the same way, and the value is never tokenized (lab test "environment").
   Over `ssh` the variable is only delivered if the server accepts it (`AcceptEnv`), so this is a local-boundary technique.
4. A file: write the script or the data to a file with a quoted-delimiter here-document (`<<'EOF'`) or `cat > file`, then run or read the file.
   POSIX XCU 2.7.4: "If any part of word is quoted ... the here-document lines shall not be expanded", and the delimiter is the word after quote removal.
   An unquoted delimiter leaves `$`, backquote, and `\` active in the body.
   The body ends at the first line that is exactly the delimiter, so data that contains such a line breaks the document; pick a delimiter that cannot occur.
5. An argument vector API: `subprocess.run([...])` "will not implicitly choose to call a system shell", so "all characters, including shell metacharacters, can safely be passed to child processes" (docs.python.org subprocess, Security Considerations).

### Why "the first word" is not "the command"

A tool that decides whether a command is acceptable has to parse like the shell, because the shell evaluates expansions before it runs anything.
`echo ok $(touch FLAG)` starts with `echo`, but the substitution runs first and creates the file (lab test "the first word is not the whole command").
A permission check built on a different tokenizer than the shell is a parser differential, and the next note, [[Command-Safety-Guards]], treats it.
NVD records CVE-2025-54795 (published 2025-08-05) as "an error in command parsing" in Claude Code before 1.0.20 that allowed bypassing the confirmation prompt; the record gives no further mechanism, so none is claimed here.

### The JSON layer

An agent's command usually travels inside a JSON tool call.
RFC 8259 section 7 requires that quotation mark, reverse solidus, and the control characters U+0000 through U+001F be escaped inside a JSON string, so a command containing a real newline is written `\n` in JSON and decoded back to a real newline; a decoder returns the exact original string.
Quoting trouble therefore starts after decoding, in the shell, and shows up as a mismatch between what the author intended the shell to see and what the shell's quote rules produce.
The JSON escape of a backslash (`\\`) is unrelated to the shell's backslash and the two must not be conflated when reading a transcript: the transcript shows the encoded form, the shell receives the decoded one.

### Non-POSIX parsers

Windows is the standing counterexample to "argv arrays are safe".
Windows passes one command-line string to the new process and each program splits it itself, and `cmd.exe` interprets batch files with its own metacharacters.
CVE-2024-24576 (NVD, published 2024-04-09, CVSS 3.1 base 10.0) records that the Rust standard library before 1.77.2 "did not properly escape arguments when invoking batch files (with the `bat` and `cmd` extensions) on Windows using the `Command`", although `Command::arg` documents that arguments are passed as-is.
CVE-2024-27980 (NVD, published 2025-01-09) records that "a malicious command line argument can inject arbitrary commands and achieve code execution even if the shell option is not enabled" in Node's `child_process.spawn` and `spawnSync`.
The Python documentation carries the same warning: batch files "may be launched by the operating system in a system shell regardless of the arguments passed", so arguments can be "parsed according to shell rules, but without any escaping added by Python" (docs.python.org subprocess, Security Considerations).
The lesson is that a vector API is only as safe as the callee's own parser.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Quote growth for a lone `'` | 6, 23, 76, 237 characters after 1 to 4 levels (about 3x per level) | lab `quote.sh --lengths 4 "'"`, deterministic, run 2026-11 |
| Quote growth for `a b` | 5, 13, 39 after 1 to 3 levels | lab `quote.sh --lengths 3 'a b'`, run 2026-11 |
| Worst-case output of one `sh_single_quote` | `3 + 4 * strlen` bytes allocated | bash-5.3 lib/sh/shquote.c |
| Linux per-string `execve` limit | `MAX_ARG_STRLEN = PAGE_SIZE * 32`, which is 131072 bytes with 4 KiB pages | include/uapi/linux/binfmts.h (master, as of 2026-11) and execve(2) "limit per string is 32 pages" |
| Linux total `argv` + `envp` | 1/4 of `RLIMIT_STACK` (since 2.6.23), and never more than 3/4 of `_STK_LIM` (8 MiB) | execve(2); about 2 MiB at the usual 8 MiB soft stack limit is derived arithmetic, not measured here |
| macOS `ARG_MAX` | 1048576 | `getconf ARG_MAX`, macOS 27.3 arm64, 2026-11 |
| POSIX `xargs` command-line bound | combined argument and environment size not above `{ARG_MAX}-2048` bytes | POSIX.1-2024 `xargs` |
| A 100000-byte argument through a quoted hop | arrives intact (output is exactly 100010 characters) | lab test, below the Linux per-string limit |
| A script of over 600000 bytes on stdin | runs under `sh -s` | lab test; the same text as one `-c` string would exceed 131072 bytes and is limited by the per-string limit on Linux |
| JSON characters that must be escaped | quotation mark, reverse solidus, U+0000 to U+001F | RFC 8259 section 7 |
| `shlex.quote` safe set | ASCII `[\w@%+=:,./-]` | CPython 3.13 Lib/shlex.py |
| Command length over `ssh` | no limit except the maximum packet size | comment in ssh.c V_10_0_P1 before the join loop |

## Portability

Measured means I ran it on this machine (macOS 27.3 arm64, 2026-11) with the shell named; "lab" means a test in `quoting.bats` asserts it and the integrator's matrix runs it; "not run" means no claim is made here.

| Fact | POSIX or source | bash 3.2.57 | bash 5.3.x | zsh 5.9.2 | dash | ksh93u+ 2012 | mksh, yash, posh, BusyBox ash |
|---|---|---|---|---|---|---|---|
| `printf %q` exists | not in POSIX.1-2024; printf rationale says a future version may add `%q` | yes (measured) | yes (measured, 5.3.20) | yes (measured) | no: `printf: %q: invalid directive` (measured, 0.5.13.5 on macOS and 0.5.12 in the Debian image) | yes (measured) | mksh and posh have no `printf` builtin, so the external one decides: yes with GNU coreutils 9.7 `/usr/bin/printf` (Debian), no with BusyBox `printf` (Alpine); yash 2.58.1 and BusyBox 1.37 ash: no (measured in the shell matrix images, 2026-11) |
| `printf %q` result re-reads as the original for the lab test's 30-string list (quotes, newline, glob, tilde, `$()`, leading `-`, `~root`, `a~`) | none | fails for `~` and `~root` (measured) | passes (measured) | passes, also under `--emulate sh` (measured) | n/a | passes (measured; ksh93u+m 1.0.10 in the Debian image too) | Debian mksh fails `{a,b}` (GNU `printf %q` leaves it unquoted and mksh brace-expands it); Debian posh fails the three strings with a newline or tab (GNU emits `$'\n'`, which posh cannot read); Alpine mksh, yash, BusyBox ash: unsupported (measured in the shell matrix images, 2026-11) |
| `printf %q` of `a` newline `b` | none | `$'a\nb'` (measured) | `$'a\nb'` (measured) | `a$'\n'b` (measured) | n/a | `$'a\nb'` (measured) | GNU coreutils 9.7 `/usr/bin/printf`: `'a'$'\n''b'` (measured, Debian image); others not run |
| `${v@Q}` | bash-5.3 subst.c transform `Q`; introduced in bash-4.4 (bash-5.3 NEWS, bash-4.4 section, item o: "a new `${parameter@spec}` family of operators") | `bad substitution` (measured) | `'it'\''s a'` (measured) | `bad substitution` (measured) | not run | `bad substitution` (measured) | not run |
| Reads `$'...'` | defined in POSIX.1-2024 XCU 2.2.4 | yes (measured) | yes (measured) | yes (measured) | 0.5.12 no (literal `$`), measured by the shell matrix; 0.5.13.5 yes (measured on macOS) | yes (measured) | posh 0.14.1 no, BusyBox 1.37 partial, yash and mksh yes (shell matrix) |
| `'\''` round trip, `-c` operand `$0`, `-s --` operands | required: XCU 2.2.2 and `sh` | lab passes (run as `/bin/sh`, 23 of 23 tests, 2026-11) | lab | lab | lab | lab | lab, except posh 0.14.1, which has no `-s` option (`-s: unknown option`, exit 1) and reads a script from stdin only with no operands (Debian image, 2026-12) |

| Utility fact | Result | Source |
|---|---|---|
| `xargs` reads `'a b' "c d" e\ f` as three arguments | required | POSIX.1-2024 `xargs`; lab; measured with macOS xargs (3 arguments) |
| `xargs -0` splits on NUL only | required | POSIX.1-2024 `xargs`; lab |
| `xargs` with an unterminated quote | macOS xargs prints `xargs: unterminated quote` and exits 1; GNU findutils 4.10.0 prints `xargs: unmatched single quote; by default quotes are special to xargs unless you use the -0 option` and exits 1; BusyBox 1.37 prints `xargs: unmatched single quote` and exits 1 | measured (macOS host, Debian and Alpine matrix images, 2026-11) |
| `find -exec UTIL {} +` keeps file names such as `it's` and `a b` whole | required | POSIX.1-2024 `find`; lab |
| `{}` inside a larger `-exec` argument | "implementation-defined" whether it is replaced; GNU find 4.10.0 and BusyBox 1.37 `find` both replace it (`-exec echo 'X{}Y' \;` prints `Xt/fY`, measured) | POSIX.1-2024 `find`; not exercised in the lab |
| `env`, `nice` pass operands unchanged | yes | lab |
| `env -S` and GNU `xargs -d`, BusyBox, uutils variants | not run | none |

## Worked example

The [lab](../labs/22-quoting-across-tool-boundaries/) has three scripts and `quoting.bats`.
`sh_quote` in `quote_lib.sh` is the quoter, `quote.sh` is its command-line form, and `hop.sh` simulates a boundary the way `ssh` crosses one: it joins the operands with single spaces (or quotes them first) and hands the string to a fresh `$LAB_SHELL -c`.

Simplified excerpt of `quote_lib.sh` (comments and the `sh_quote_words` helper omitted):

```sh
sh_quote() {
  _sq_rest=$1
  _sq_out=
  while :; do
    case $_sq_rest in
      *\'*)
        _sq_out=$_sq_out${_sq_rest%%\'*}"'\\''"
        _sq_rest=${_sq_rest#*\'}
        ;;
      *)
        _sq_out=$_sq_out$_sq_rest
        break
        ;;
    esac
  done
  printf "'%s'" "$_sq_out"
}
```

Simplified excerpt of `hop.sh` (usage text and the error branch omitted):

```sh
case $mode in
  joined)
    cmd=
    sep=
    for arg in "$@"; do
      cmd=$cmd$sep$arg
      sep=' '
    done
    ;;
  quoted)
    cmd=$(sh_quote_words "$@")
    ;;
  script)
    script=${1?script}
    shift
    printf '%s\n' "$script" | eval "${LAB_SHELL:-sh} -s -- \"\$@\""
    exit
    ;;
esac
eval "${LAB_SHELL:-sh} -c \"\$cmd\""
```

Captured output (macOS 27.3, `LAB_SHELL=sh`, which is bash 3.2.57 in POSIX mode, 2026-11), with `S=../common/showargs.sh`:

```text
$ ./hop.sh joined $S 'a b'
2 args: <a> <b>
$ ./hop.sh joined $S 'x; echo INJECTED'
1 args: <x>
INJECTED
$ ./hop.sh quoted $S 'a b' "it's" 'x; echo INJECTED'
3 args: <a b> <it's> <x; echo INJECTED>
$ ./hop.sh script 'p=$1; shift; "$p" "$@"' $S 'a b' "it's" 'x; echo INJECTED'
3 args: <a b> <it's> <x; echo INJECTED>
$ ./quote.sh "it's" 'a b' ''
'it'\''s' 'a b' ''
$ q1=$(./quote.sh 'a b'); q2=$(./quote.sh "$q1"); echo "q1=$q1 q2=$q2"
q1='a b' q2=''\''a b'\'''
$ ./hop.sh joined "$PWD/hop.sh" joined "$PWD/$S" "$q1"      # two hops, one level
2 args: <a> <b>
$ ./hop.sh joined "$PWD/hop.sh" joined "$PWD/$S" "$q2"      # two hops, two levels
1 args: <a b>
$ ./quote.sh --lengths 4 "'"
1 6
2 23
3 76
4 237
```

`bats quoting.bats` under the same shell printed `1..23` and 23 `ok` lines, plus one bats warning (BW01) that the deliberate `a;b` case runs a command that does not exist (status 127).

## Pitfalls

> [!warning] Data interpolated into script text
> Trigger: building `sh -c "grep $pattern $file"`, or `ssh host "rm $path"`, from data.
> Symptom: the data is tokenized as code (lab: `x; echo INJECTED` runs `echo`), or glob and tilde characters expand on the receiving side.
> Fix: pass data as positional parameters (`sh -c 'grep -- "$1" "$2"' sh "$pattern" "$file"`), on stdin, or in a file; if the string must cross, quote it with `sh_quote`.
> Incident class: CVE-2017-1000117 (NVD, published 2017-10-05): "a crafted `ssh://...` URL" in a `.gitmodules` file let `git clone --recurse-submodules` run "any program that exists on the victim's machine"; the NVD text gives no mechanism, so none is claimed here (option-like data is the subject of [[Argument-Injection-and-Double-Dash]]).

> [!warning] Missing `$0` placeholder
> Trigger: `sh -c 'printf "<%s>" "$@"' 'a b' c`, or Python `subprocess.run(["ls", "-l"], shell=True)`.
> Symptom: the first operand becomes `$0` and disappears from `"$@"` (lab: output `<c>`, not `<a b><c>`); with `shell=True` and a list, only the first item is the command and "any additional items will be treated as additional arguments to the shell itself".
> Fix: always write `sh -c 'script' sh "$@"` with a throwaway `NAME`, and give `shell=True` a single string or drop `shell=True`.

> [!warning] `ssh` joins with spaces
> Trigger: `ssh host ls "my dir"` or `ssh host echo "$var"`.
> Symptom: the remote runs `ls my dir`; variables and globs expand on whichever side the quotes allow, and the remote login shell may not be POSIX (fish, tcsh).
> Fix: quote for the remote shell explicitly, or send a script on stdin with `ssh host 'sh -s --' ARG...` where each `ARG` is itself quoted once; details in [[SSH-Remote-Command-Quoting]].

> [!warning] `printf %q` output is bash-dialect text
> Trigger: generating a remote command with `printf %q` (or `${v@Q}`) and sending it to a shell that is not bash.
> Symptom: a newline or control character becomes `$'a\nb'`, which dash 0.5.12 and posh read as a literal `$` followed by a quoted string (shell matrix, 2026-10), so the remote sees `$a\nb`; separately, bash 3.2.57 emits a leading `~` unquoted, so a reader expands it (lab test: failures `<~>` and `<~root>`, measured).
> Fix: use a quoter that emits only `'...'` and `'\''` (the lab's `sh_quote`, Python `shlex.quote`) for any text that crosses to an unknown shell.

> [!warning] Hand-nested quoting
> Trigger: three or more parsing levels (`ssh h docker exec c sh -c '...'`) written by hand or by a model.
> Symptom: a single `'` in the data costs 6, 23, 76, then 237 characters over four levels, and a one-character mistake makes the inner command a different program.
> Fix: build each level with the same quoting function, innermost first, or collapse the levels with a script file (`scp` it, `docker cp` it, or send it on stdin) and pass data as arguments.

> [!warning] Quoted command to a no-shell exec tool
> Trigger: `docker exec c "echo a && echo b"` or `kubectl exec pod -- "ls -t /usr"`.
> Symptom: the tool looks for a program literally named `echo a && echo b`; the docker documentation states "A chained or a quoted command doesn't work", and the kubectl example says not to surround the command in quotes.
> Fix: name the shell explicitly (`docker exec c sh -c 'echo a && echo b'`) when shell syntax is wanted; otherwise pass the vector.

> [!warning] `xargs` parses quotes in file names
> Trigger: `find ... | xargs rm` with a file named `it's` or `a b`.
> Symptom: `xargs` reads quotes and backslashes in its input, so the name splits or the command fails (macOS xargs: `xargs: unterminated quote`, exit 1, measured); POSIX notes the issue and recommends `find -print0` with `xargs -0`.
> Fix: use `-print0 | xargs -0` or `find -exec ... {} +`.

> [!warning] Unquoted heredoc delimiter when writing files
> Trigger: `cat > f <<EOF` with a body that contains `$`, a backquote, or a backslash.
> Symptom: the shell expands them while writing (lab: the body line with a variable, a backquoted command, and an escaped dollar is rewritten to `VALUE yes $x`).
> Fix: quote the delimiter (`<<'EOF'`), and choose a delimiter that cannot appear as a whole line in the body.

> [!warning] A vector API that reparses
> Trigger: passing untrusted arguments to a `.bat` or `.cmd` file from Rust, Node, or Python on Windows.
> Symptom: CVE-2024-24576 (Rust before 1.77.2) and CVE-2024-27980 (Node `spawn` and `spawnSync`): arguments injected commands although no shell was requested.
> Fix: do not run batch files with untrusted arguments, or pass the arguments through a channel the batch file does not parse; see the Python note quoted above about `shell=True` escaping.

> [!warning] Guard and shell disagree on what the command is
> Trigger: an allowlist that matches the first word or splits the string with its own tokenizer.
> Symptom: `echo ok $(touch FLAG)` passes a check for `echo` and creates a file (lab); NVD records CVE-2025-54795, a confirmation-prompt bypass from "an error in command parsing" in Claude Code before 1.0.20.
> Fix: parse with the shell's own grammar or deny anything containing expansion syntax; continue in [[Command-Safety-Guards]].

> [!warning] Huge command strings
> Trigger: `sh -c "$(cat big-script)"` or a generated 200 KB one-liner.
> Symptom: `E2BIG` ("Argument list too long") on Linux once one argument exceeds 131072 bytes (4 KiB pages) or the total exceeds the stack-derived limit; macOS allows larger single arguments up to its 1048576 total (measured: a 600000-byte argument to `/bin/echo` runs, a 1100000-byte one fails with "argument list too long").
> Fix: send the script on stdin (`sh -s`) or write it to a file; the lab runs a script of over 600000 bytes through `sh -s`.

## Security and robustness

- Treat every quoting level as an injection surface: data that reaches a parser as code is arbitrary command execution, and "untrusted" includes file names, branch names, URLs, and text read by the model.
- Never construct commands by concatenating data into script text; if concatenation is unavoidable, route every value through one audited quoter and a round-trip check (`eval "set -- $(quote.sh ARG...)"` must reproduce `ARG...`, which is the property the lab asserts).
- Quoting does not stop option injection: a quoted value like `--upload-pack=cmd` is still read as an option by the callee; use `--` and a `./` prefix for relative file names, never on absolute paths (see [[Argument-Injection-and-Double-Dash]]).
- Env-var and stdin channels keep data out of `argv`, which also keeps it out of any process listing that shows command lines; that is a side benefit, not a guarantee, and not measured here.
- NUL cannot cross `argv` or the environment; binary data goes through stdin or a file, and `$(...)` strips trailing newlines, so a generated quoted string must not depend on trailing whitespace outside the quotes.
- Locale: a quoter written in shell with `${s%%\'*}` treats bytes; an invalid multibyte sequence in a UTF-8 locale can behave differently between shells, so run the round-trip check under `LC_ALL=C` for arbitrary bytes (lab test with byte 0xff).
- Failure handling: check the exit status of the quoting step before using its output, bound command size, and fail closed when a value contains a NUL or exceeds a limit.
- Verify by property, not by example: generate hostile strings (quotes, newline, `$()`, glob, tilde, leading `-`), cross the real boundary, and compare the callee's argument vector with the original; that is exactly what `quoting.bats` does with `showargs.sh`.

## The principal's view

The decision is where the system's string boundaries sit and who owns the quoting at each one.
Prefer interfaces where data is a vector (a tool that takes `argv`, a JSON array of arguments, stdin) and treat every string-that-will-be-parsed as a compiler target with a code generator written once and tested, not as text a person or a model edits.
The trade-off is expressiveness: an argv-only tool API cannot say `a | b`, redirections, or shell loops, so an agent harness that wants both should offer a structured form (`program` plus `args`) for the common case and a script form (the script body in one field and its data in another) for pipelines, rather than one free-form string.
Downside of the script form: the model must still write correct shell, and the harness cannot tell which words are data, so safety rests on the guards and the sandbox ([[Command-Safety-Guards]]).

Use a different tool when more than two parsers are involved or when the data is not under your control.
Write a script file, copy it to the target, and run it with data as arguments, or use a language with an argv API (`subprocess.run([...])`, Go `exec.Command`, `execve`) and keep shell out of the path.
Keep shell for glue where the inputs are fixed strings, and rely on `sh -c 'script' name "$@"` as the only sanctioned way to put variable data into a child shell.
Do not spend engineering time making hand-written multi-level quoting prettier; spend it on removing the levels.

## Interview questions

> [!question] L5: What does `sh -c 'printf "<%s>" "$@"' a b c` print, and why?
>
> > [!success]- Answer
> > It prints `<b><c>` (measured with macOS `/bin/sh`).
> > With `sh -c`, the first operand after the script (`a`) is assigned to `$0`, so only `b` and `c` are in `"$@"` (POSIX.1-2024 `sh`, `-c`).
> > A throwaway name such as `sh` must come first: `sh -c '...' sh a b c` prints `<a><b><c>`.
> >
> > Follow-up: how does the same mistake appear with Python `subprocess.run(["ls", "-l"], shell=True)`?

> [!question] L5: How do you put a single quote inside a single-quoted string in POSIX sh?
>
> > [!success]- Answer
> > You cannot inside the quotes, because POSIX XCU 2.2.2 says a single quote cannot occur within single quotes.
> > Close the quote, add an escaped quote, and reopen: `it's` is written `'it'\''s'`.
> > The sequence works in every shell, unlike `$'it\'s'`, which needs dollar-single-quotes support.
> >
> > Follow-up: what does that do to the length after four levels for a lone `'`?

> [!question] L5: What command does the remote host run for `ssh host ls "my dir"`?
>
> > [!success]- Answer
> > It runs `ls my dir`.
> > The local shell removes the double quotes, `ssh` joins its operands with single spaces into one string (ssh.c does `sshbuf_putf(command, "%s%s", i ? " " : "", av[i])`), and the remote login shell parses that string again, so `my` and `dir` are two arguments.
> > Writing `ssh host ls "'my dir'"` or quoting with a tested function fixes it.
> >
> > Follow-up: why does `ssh host 'sh -s --' ARG` still need `ARG` quoted?

> [!question] L6: Predict the output (lab values): the length of the result after quoting a lone `'` three times with `sh_quote`.
>
> > [!success]- Answer
> > It is 76 characters.
> > Level 1 is `''\'''` (6 characters, 5 quotes), level 2 is 23 (17 quotes), level 3 is 76 (53 quotes).
> > The recurrences are `q' = 2 + 3q` and `L' = L + 2 + 3q`.
> > Each level triples the quote count, so the length grows geometrically.
> >
> > Follow-up: how many levels does `ssh h docker exec c sh -c '...'` need for data typed at the local prompt?

> [!question] L6: Debug this script. It works from bash to a bash host and breaks against a dash host and a fish host.
>
> ```sh
> name="O'Brien
> second line"
> q=$(printf %q "$name")
> ssh host "printf '%s\n' $q"
> ```
>
> > [!success]- Answer
> > `printf %q` is a bash dialect and emits `$'O\'Brien\nsecond line'` because of the newline.
> > dash 0.5.12 and posh do not read `$'...'` (they treat the `$` literally; dash 0.5.13.5 does read it, measured), and a non-POSIX login shell such as fish or tcsh is a separate hazard.
> > Quote with a function that emits only single quotes and `'\''` (the lab's `sh_quote`, or `shlex.quote`), and make the remote shell known by running `sh -s` on the remote, so the dialect is POSIX regardless of the login shell.
> > Better, send the data on stdin: `printf '%s' "$name" | ssh host 'cat > /tmp/name'`, or pass it through `sh -s -- "$name"` with the script on stdin and the value quoted once for the login shell.
> >
> > Follow-up: what would you assert in a test to catch this regression?

> [!question] L6: Why is `find . -name '*.txt' -exec sh -c 'wc -l {}' \;` unsafe, and what is the portable fix?
>
> > [!success]- Answer
> > The `{}` sits inside script text, and POSIX.1-2024 `find` says it is implementation-defined whether `{}` is replaced when it is part of a larger argument.
> > Where it is replaced, a file named `$(cmd)` or `a; cmd` is parsed as code.
> > The fix is to give `{}` as its own operand and read it positionally: `find . -name '*.txt' -exec sh -c 'wc -l "$@"' sh {} +`.
> >
> > Follow-up: why is the `sh` before `{}` required?

> [!question] L6: When is `xargs` the wrong tool for file names, and what is the right form?
>
> > [!success]- Answer
> > `xargs` without `-0` reads quotes and backslashes in its input (POSIX.1-2024), so a name containing `'`, `"`, backslash, or a space is split or rejected (macOS xargs prints `xargs: unterminated quote` for `it's`).
> > Use `find ... -print0 | xargs -0 ...`, or `find ... -exec ... {} +`, which pass names as vector elements.
> >
> > Follow-up: what does POSIX bound the combined `xargs` command line to?

> [!question] L7+: Design the command-execution API of an agent harness so the model can run pipelines without being able to inject through data fields.
>
> > [!success]- Answer
> > Offer two forms.
> > The vector form takes `program` and `args` (a JSON array), is executed with `execve` semantics and no shell, and is the default for anything without shell syntax.
> > The script form takes a script body and a separate `args` array, and runs `sh -c 'body' sh args...` (or sends the body on stdin to `sh -s -- args...`), so data never appears in script text.
> > Reject or flag a script body that contains data copied from tool outputs, run a sandbox below both, and log the decoded vector so a reviewer sees what the shell actually received.
> > The cost is that the model must learn to put data in `args` and refer to it as `"$1"`, which fails safely when it forgets.
> >
> > Follow-up: how do you test that no data field can reach a parser?

> [!question] L7+: Why can a permission check not safely use `shlex.split` on the model's command, and what does it need instead?
>
> > [!success]- Answer
> > The Python documentation describes `shlex` as a lexical analyzer for "simple syntaxes resembling that of the Unix shell", not as the shell grammar.
> > It does not model command substitution, backquotes, here-documents, aliases, brace and tilde expansion, `$'...'`, newlines as separators, or `;`, `&&`, and `|` operators, so `echo ok $(touch FLAG)` looks like two words starting with `echo` while the shell runs `touch`.
> > A guard needs the real shell grammar (or must refuse anything with expansion syntax), and must check the same string the harness will execute; [[Command-Safety-Guards]] covers the design.
> >
> > Follow-up: what mechanism does the NVD record for CVE-2025-54795 give?

> [!question] L7+: A Rust program calls `Command::new("tool.bat").arg(untrusted)` on Windows and an engineer says "arguments are passed as-is". Why is that wrong, and what is the general lesson?
>
> > [!success]- Answer
> > On Windows the process gets one command-line string and `cmd.exe` interprets a batch file with its own metacharacters, so the callee reparses the argument.
> > CVE-2024-24576 (Rust before 1.77.2) and CVE-2024-27980 (Node) are the same class: the library promised as-is arguments, the callee did not honor that.
> > The lesson is that "no shell" describes the caller, and safety requires the callee to treat each argument as data too; otherwise add an explicit escape for the callee's parser or avoid that callee.
> >
> > Follow-up: which POSIX channels keep data away from every parser?

## Related

Prerequisites: [[How-Agents-Execute-Shell]]

Next: [[Command-Safety-Guards]]

See also: [[Quoting-Backslash-Single-and-Double]], [[Dollar-Single-Quotes]], [[Here-Documents]], [[The-eval-Builtin]], [[eval-and-sh-c]], [[SSH-Remote-Command-Quoting]], [[Argument-Injection-and-Double-Dash]], [[xargs-and-Argument-Batching]], [[Designing-Commands-for-Agents]]

## Further reading

- POSIX.1-2024 XCU 2.2 Quoting and 2.7.4 Here-Document (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the definition of the three quoting forms and the quoted-delimiter rule.
- POSIX.1-2024 `sh` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html): `-c`, `command_name`, and `-s` operand semantics.
- POSIX.1-2024 `system()` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/system.html): the exact `execl(shell, "sh", "-c", "--", command)` equivalence.
- POSIX.1-2024 `xargs` and `find` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html): input quoting, `-0`, and `{}` semantics.
- bash-5.3 `lib/sh/shquote.c`, `subst.c`, `builtins/printf.def` (https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz): how `${v@Q}` and `printf %q` choose a form.
- OpenSSH `ssh.c` (https://raw.githubusercontent.com/openssh/openssh-portable/V_10_0_P1/ssh.c): where the client joins the command operands with spaces.
- execve(2) (https://man7.org/linux/man-pages/man2/execve.2.html): argv limits, `E2BIG`, and the per-string cap.
- RFC 8259 section 7 (https://www.rfc-editor.org/rfc/rfc8259.txt): JSON string escaping, the layer before the shell.
- Python `subprocess` Security Considerations and `shlex` (https://docs.python.org/3/library/subprocess.html, https://docs.python.org/3/library/shlex.html): the vector-versus-string guidance and a reference quoter.
- NVD CVE-2024-24576, CVE-2024-27980, CVE-2017-1000117, CVE-2025-54795 (https://nvd.nist.gov/vuln/detail/CVE-2024-24576): primary records of the incidents cited above.
