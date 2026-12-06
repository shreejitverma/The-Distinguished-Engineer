---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://gitlab.alpinelinux.org/alpine/aports/-/raw/3.22-stable/main/busybox/busyboxconfig"
  - "https://gitlab.alpinelinux.org/alpine/aports/-/raw/3.22-stable/main/busybox/APKBUILD"
  - "https://gitlab.alpinelinux.org/alpine/aports/-/raw/3.22-stable/main/busybox/0003-ash-add-built-in-BB_ASH_VERSION-variable.patch"
  - "https://gitlab.alpinelinux.org/alpine/aports/-/raw/3.22-stable/main/busybox/0012-ash-exec-busybox.static.patch"
  - "https://gitlab.alpinelinux.org/alpine/aports/-/raw/master/main/busybox/APKBUILD"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-48174"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/commit/?id=ee5cbe9fd6bc02f31b4d955606288de36c3d4eab"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/commit/?id=776424a8f9158bfe9f53aa55f931af9f73437caf"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://raw.githubusercontent.com/magicant/yash/trunk/doc/_echo.txt"
  - "https://raw.githubusercontent.com/magicant/yash/trunk/doc/syntax.txt"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/src/builtins.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/exec.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/bltins/print.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c?h=v0.5.13"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/?qt=grep&q=pipefail"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/lib/libast/features/lib"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/lib/libast/port/astconf.c"
---

# BusyBox ash

> [!summary] Claim
> BusyBox ash is the Almquist shell, descended through NetBSD and dash, compiled into one binary where builtins, applets, and a set of bash-compatible extras share code, so it is a POSIX-leaning shell whose bash compatibility is partial by construction and fixed at build time.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

Evidence labels used below: "(source)" means read in the BusyBox 1.37.0 tarball and not executed here, "(lab)" means asserted by the lab in this note, "(measured here)" means a one-line probe run on the author's macOS host on 2026-11-28, "(matrix)" means a fact the vault's shell matrix confirmed earlier, and "(measured in the images)" means the lab's probe script run once on 2026-11-29 in the shell matrix's Alpine 3.22 and Debian 13 images.
Facts about other shells are attributed inline to their own manual or source.
The draft could not run BusyBox; at verification the lab's probe script was run once under BusyBox 1.37.0 in both images (Alpine's `sh` and Debian's `busybox ash`), and every BusyBox value in the Worked example and the Portability table matched that run.

## TL;DR

- Mechanism: ash is a tree-walking interpreter in one C file (`shell/ash.c`, 14871 lines in 1.37.0) that parses one complete command at a time, evaluates it with `longjmp`-based exceptions, and forks an external command unless it is the last command of a `-c` string with no trap armed (source).
- Rule: write `#!/bin/sh` scripts to POSIX and treat every bash-looking feature in ash (`[[`, `$'...'`, `read -d`, `local`, `echo -e`) as a partial lookalike that was compiled in only if `CONFIG_ASH_BASH_COMPAT` was set.
- Trap: `[[ ... ]]` in ash is the `test` applet with a flag, fed words that were already field split and globbed, so `[[ -n $unset ]]` is true and a quoted pattern still globs (lab).
- Portability fact: Alpine's `sh` is BusyBox ash 1.37.0 on Alpine 3.22 with bash-compat on, no standalone or nofork mode, and `.` falling back to the current directory (source, Alpine busyboxconfig); Debian's `sh` is dash, and their behaviors diverge in the cases below.
- When not to use it: when the script needs arrays, `[[` semantics, `printf %q`, process substitution that must be exact, or a feature set identical across hosts; ship bash explicitly, or write to POSIX and test under dash and ash.

## Mental model

```mermaid
flowchart TD
  A["argv0 is sh or ash<br/>busybox applet table"] --> B["ash_main<br/>init and procargs"]
  B --> C["login shell: /etc/profile, ~/.profile<br/>interactive: ENV"]
  C --> D["cmdloop, or evalstring for -c<br/>parsecmd then evaltree"]
  D --> E["evalcommand<br/>expand, redirect, find_command"]
  E -->|"builtin, including echo printf test<br/>that reuse applet code"| F["runs in this process"]
  E -->|"shell function"| G["evalfun in this process"]
  E -->|"external command, not last<br/>or any trap is set"| H["forkshell then shellexec"]
  E -->|"last command of a -c string<br/>and no trap"| I["shellexec in place<br/>no fork"]
  H --> J["execve<br/>ENOEXEC re-runs the file as an ash script"]
  I --> J
```

`ash_main` initializes global state, reads the command line, and reads the profile files only for a login shell, then hands control to `cmdloop`, or to `evalstring` when `-c` was given.
Each parsed command reaches `evalcommand`, which expands words, sets up redirections, and asks `find_command` what the name means.
Builtins and functions run inside the current process; an external command normally costs a `fork` followed by `execve`, except that the last command of a `-c` string skips the `fork` unless a trap is armed.
When `execve` fails with `ENOEXEC`, ash re-invokes itself on the file instead of consulting `SHELL`, which is what POSIX requires and what makes shebang-less scripts work.

## How it works

### Lineage and build shape

The header of `shell/ash.c` says the code derives from software contributed to Berkeley by Kenneth Almquist, was re-ported from NetBSD and "debianized" by Herbert Xu in 1997-2005, and carries the BusyBox port (BusyBox 1.37.0 `shell/ash.c`, file header).
The `CONFIG_ASH` help text calls it a derivative of the Debian `dash` shell, which was itself created by porting Almquist's `ash` from NetBSD (BusyBox 1.37.0 `shell/ash.c`, `//config:config ASH`).
The consequence is that ash and dash agree on the core grammar, expansion order, special-builtin rules, and exception model, and differ mostly in what each project added on top.

BusyBox is one binary with an applet table.
The applet lines in `ash.c` register the applet name `ash` always, `sh` when `CONFIG_SH_IS_ASH` is chosen, and `bash` when `CONFIG_BASH_IS_ASH` is chosen (BusyBox 1.37.0 `shell/ash.c`, `//applet:` lines).
`shell/Config.src` notes that selecting `BASH_IS_ASH` "does not switch on any bash compatibility code" and only lets `#!/bin/bash` scripts start.
Alpine 3.22 sets `CONFIG_SH_IS_ASH=y` and `CONFIG_BASH_IS_NONE=y` (Alpine 3.22-stable `main/busybox/busyboxconfig`), which is why `bash` is absent from a stock Alpine image.

Almost every feature is a build-time switch.
`CONFIG_ASH_BASH_COMPAT` gates, by the `BASH_*` macros at the top of `ash.c`: the `function` keyword, `&>file`, `$'...'`, `${var//pat/repl}`, `${var:off:len}`, `[[ ]]`, `source`, `pipefail`, `HOSTNAME`, `EPOCHSECONDS` and `EPOCHREALTIME`, `SHLVL`, `BASH_XTRACEFD`, `read -d`, `wait -n`, and `<(...)` when `/dev/fd` exists (BusyBox 1.37.0 `shell/ash.c`, lines 213-256).
So "ash" names a family of builds: the same source with the switch off is a stricter shell.

### Startup: `ash_main`, `init`, `procargs`

`init` allocates the input buffer, forces a `SIGCHLD` handler even if the signal arrived ignored, and imports the environment (BusyBox 1.37.0 `shell/ash.c`, `init`).
It accepts any environment entry containing `=`: an older filter that called `endofname()` was removed because it broke programs that deliberately pass names such as `test-test` to children, and the code comment records that rationale (source).
POSIX allows both behaviors: "It is unspecified whether environment variables that were passed to the shell when it was invoked, but were not used to initialize shell variables because they had invalid names, are included in the environment passed to execl()" (POSIX.1-2024 XCU 2.9.1.4).
The shell matrix measured the consequence: Alpine's BusyBox re-exports `bad-ident=x`, while Debian's build drops it because Debian patches the filter back in (matrix).
`init` also sets `PPID`, increments `SHLVL` (bash-compat), sets `HOSTNAME` if absent (bash-compat), and keeps `PWD` only if it names the current directory by device and inode.

`procargs` treats a leading `-` in `argv[0]` as a login shell, parses options, and decides interactivity.
An explicit `-i` wins; otherwise a shell reading stdin with `-s` (implied when there is no script) is interactive only if both stdin and stdout are terminals, and a comment records the deliberate bash-compatible choice that `ash -sc 'echo $-'` is not interactive although dash treats it as interactive (BusyBox 1.37.0 `shell/ash.c`, `procargs`).
`$0` follows POSIX: the first operand after `-c CMD` is `$0`.

Profile files are read by `ash_main` in this order: for a login shell, `/etc/profile` and then `$HOME/.profile`; for an interactive shell, the file named by `ENV` (BusyBox 1.37.0 `shell/ash.c`, `ash_main`).
The `ENV` file is read without a real/effective id check on Linux and with one on other systems (`#ifndef linux` guards the `getuid() == geteuid()` test), a distinction that matters for the security section.
Interactive history defaults to `$HOME/.ash_history` when `HISTFILE` is unset.

### The parse and evaluate loop

`cmdloop` parses one complete command with `parsecmd` and evaluates it with `evaltree` before it parses the next (BusyBox 1.37.0 `shell/ash.c`, `cmdloop`).
A script is therefore executed incrementally: commands before a syntax error run, and a syntax error aborts only from that point.
`evalstring`, used by `eval`, `-c`, and traps, does the same over a string, and it clears the `EV_EXIT` flag for every command except the last one the parser returns (`flags & ~(parser_eof() ? 0 : EV_EXIT)`).
That one expression is what later lets the last command of a `-c` string replace the shell.

The reader keeps a buffer of `IBUFSIZ` bytes, which is 1024 without line editing and `CONFIG_FEATURE_EDITING_MAX_LEN` with it, and Alpine 3.22 sets that to 2048 (BusyBox 1.37.0 `shell/ash.c`, `IBUFSIZ`; Alpine 3.22 `busyboxconfig`).
`preadbuffer` deletes NUL bytes from the input as it scans for the end of the line (source), so a script containing NULs is read as if they were absent rather than rejected.
Aliases are implemented by pushing the alias text back onto the input stack with `pushstring`, and a trailing blank in the alias value re-enables alias checking for the next word, as POSIX 2.3.1 requires.

Errors use C exceptions.
`raise_exception` does a `longjmp` to the handler stored in `exception_handler` after setting `exception_type` to `EXINT`, `EXERROR`, `EXEND`, or `EXEXIT` (BusyBox 1.37.0 `shell/ash.c`, `raise_exception`).
Critical sections bracket themselves with `INT_OFF` and `INT_ON`, which increment and decrement a plain counter `suppress_int`; a `SIGINT` that arrives while the counter is nonzero sets `pending_int` and is raised when the counter drops to zero.
This is cheaper than blocking signals, and it is why the signal handler itself does almost nothing.

### Command search and the fork decision

`find_command` is the single resolver (BusyBox 1.37.0 `shell/ash.c`, `find_command`).
A name containing `/` skips the hash table and `PATH` and is `CMDNORMAL`.
Otherwise it consults a hash table of `CMDTABLESIZE` (31, "should be prime") entries, then builtins, then, if `CONFIG_FEATURE_SH_STANDALONE` is on, the applet table, then `PATH`.
Regular builtins (`BUILTIN_REGULAR`) always win over commands; special builtins win unless `PATH` contains a `%builtin` element at a position after other directories, and a `%func` element makes a directory of autoloaded function files (inherited Almquist features, source only).
`cd` marks hashed entries for re-search by setting `rehash`.
If the search fails and `command_not_found_handle` is a function, it is called (bash-compat, `CONFIG_ASH_BASH_NOT_FOUND_HOOK`).

The special-builtin table is the POSIX list plus ash additions: `.`, `:`, `break`, `continue`, `eval`, `exec`, `exit`, `export`, `readonly`, `return`, `set`, `shift`, `times`, `trap`, `unset`, and also `local` and `source` (BusyBox 1.37.0 `shell/ash.c`, `builtintab`).
Because `local` is marked special, an error from it (for example `local` outside a function, which prints "not in a function") aborts a non-interactive shell instead of just failing the command (source: `evalcommand` re-raises when `spclbltin > 0`).
There is no `disown`, `declare`, `typeset`, `pushd`, `select`, or arrays in the table; there are `let`, `chdir`, `history`, `help`, and `times`.
`sleep` is deliberately not a builtin: the `ASH_SLEEP` option is commented out with a note listing problems, among them that an interruptible `sleep_for_duration` is also interrupted by `SIGCHLD` (BusyBox 1.37.0 `shell/ash.c`, `//config:` comment).

The fork decision is in `evalcommand`.
For a `CMDNORMAL` result the code is:

```c
if (!(flags & EV_EXIT) || may_have_traps) {
        /* No, forking off a child is necessary */
        ...
        jp = makejob(1);
        if (forkshell(jp, cmd, FORK_FG) != 0) { /* parent */ break; }
        /* child */
}
shellexec(argv[0], argv, path, cmdentry.u.index);
```

(BusyBox 1.37.0 `shell/ash.c`, `evalcommand`, quoted in abbreviated form.)
So a command that carries `EV_EXIT` (the last command of a `-c` string, the last command of a subshell, a pipeline stage) is exec'd in place, unless `may_have_traps` is set.
`trapcmd` sets `may_have_traps = 1` whenever a trap action is non-empty and non-`-`, and `clear_traps` resets it in a forked child.
The matrix measured the visible effect: for `sh -c 'cmd1; cmd2'` BusyBox ash, zsh, ksh93, yash, and bash 5.1 and later exec the last command, so `$$` then names that command, while Debian's dash 0.5.12, mksh, posh, and bash 4.4 and older fork it (matrix).
The `evalstring` expression is the one dash added on 2011-07-07 in its commit "Optimize dash -c "command" to avoid a fork", so the mechanism is shared lineage (dash git `ee5cbe9f`, which also passes `EV_EXIT` from `main` for a `-c` string).
Dash's own `evalcommand` has the same test in both tags I read, `if (!(flags & EV_EXIT) || have_traps())`, and `main` passes `sflag ? 0 : EV_EXIT` to `evalstring` in both (dash `src/eval.c` and `src/main.c` at `v0.5.12` and `v0.5.13`), so upstream dash execs the last command, as Homebrew's 0.5.13.6, macOS's `/bin/dash` and Alpine's unpatched 0.5.12-r3 do (measured here and in the Alpine image, 2026-12-06), while Debian's 0.5.12 package forks it (matrix).
The fork is therefore a property of the Debian-patched build, which Ubuntu shares, not of the 0.5.12 release; I did not identify the specific Debian patch, so the lab branches on the build lineage (`lab_dash_lineage`) rather than on the version number.
The lab reproduces it with `$$` against the child's `PPID`, and shows that an `EXIT` trap forces a fork in every family.

`shellexec` maps `errno` to POSIX statuses: `ELOOP`, `ENAMETOOLONG`, `ENOENT`, and `ENOTDIR` give 127, anything else gives 126 (BusyBox 1.37.0 `shell/ash.c`, `shellexec`; POSIX.1-2024 XCU 2.8.2).
`tryexec` implements the `ENOEXEC` rule: it rewrites `argv` so the new process is `ash` run on the file, using the BusyBox binary itself, not `SHELL` and not `/bin/sh`.
Its comment notes that bash applies a NUL-byte heuristic on roughly the first 80 characters and refuses with status 126, which POSIX permits and ash does not implement (source).

With `CONFIG_FEATURE_SH_STANDALONE` ash would `execve` the BusyBox binary for applet names, and with `CONFIG_FEATURE_SH_NOFORK` it would call an applet's `main` in-process; the in-source comment on the nofork path states a known bug: variables set for that command would need a fork or save and restore around `run_nofork_applet` (BusyBox 1.37.0 `shell/ash.c`, `evalcommand`).
Alpine 3.22 builds with both off, so on Alpine every external command, applet or not, is an ordinary `fork` and `execve` (Alpine 3.22 `busyboxconfig`).
The Alpine package also carries a patch that, after a failed `execve` of the configured BusyBox path, retries `/bin/busybox.static` and `/bin/busybox`, relevant only in standalone builds (Alpine 3.22 `0012-ash-exec-busybox.static.patch`).
By contrast `echo`, `printf`, and `test`/`[`/`[[` are builtins in every build with `CONFIG_ASH_ECHO`, `CONFIG_ASH_PRINTF`, and `CONFIG_ASH_TEST`, and they call `echo_main`, `printf_main`, and `test_main`, the same code as the applets (source), so builtin and `/bin/echo` agree.

### Pipelines, subshells, here-documents

`evalpipe` creates a job, and for every stage calls `forkshell`, with `pipe()` between stages; the parent only waits (BusyBox 1.37.0 `shell/ash.c`, `evalpipe`).
There is no "last stage in the current shell" optimization, so `echo x | read v` leaves `v` unset in the parent, as in dash and bash and unlike zsh and ksh93 (lab, matrix).
The job status comes from `getstatus`: the exit status of the last process, or with `pipefail` the last non-zero status scanning right to left, and a signal death becomes 128 plus the signal number (BusyBox 1.37.0 `shell/ash.c`, `getstatus`).
POSIX.1-2024 now standardizes `pipefail` and requires the setting at the moment the pipeline begins (POSIX.1-2024 XCU 2.9.2), while ash reads the flag when it computes the status; because every stage is a separate process this only matters for the `set -o pipefail` stage itself, which runs in a child.

A here-document is a pipe.
`openhere` writes the text into a pipe directly when it is at most `PIPE_BUF` bytes and otherwise forks a child writer that ignores `SIGINT`, `SIGQUIT`, `SIGHUP`, and `SIGTSTP`, so no temporary file exists and there is no `/tmp` race (BusyBox 1.37.0 `shell/ash.c`, `openhere`).
The `PIPE_BUF` in that comparison is the system value, with a fallback `#define` of 4096; `getconf PIPE_BUF /` printed 4096 on Linux and 512 on macOS in the matrix.

### Signals, traps, and `wait`

`setsignal` computes the desired disposition from the trap table and the shell mode (BusyBox 1.37.0 `shell/ash.c`, `setsignal`).
For the root shell: `SIGINT` is caught when interactive, when `-c` is used, or when reading a script file (so the shell can run `EXIT` traps and report the right status); `SIGQUIT` is always ignored; `SIGTERM` is ignored when interactive; and `SIGTSTP` and `SIGTTOU` are ignored under job control.
A signal that was ignored on entry is recorded as `S_HARD_IGN` and is never changed, which is the POSIX rule that signals ignored on entry to a non-interactive shell cannot be trapped or reset (POSIX.1-2024 XCU 2.15, `trap`).
Handlers are installed with `sa_flags = 0` (no `SA_RESTART`) and a full signal mask, and `SIGCHLD` is always caught so `got_sigchld` can drive reaping.
`signal_handler` only records the signal; the trap command runs later from `dotrap` at a safe point in `evaltree`, which is the same deferred model as in dash and bash.
The shell matrix measured four visible consequences on Alpine's ash, all with no controlling terminal:
- `set -m` prints "can't access tty; job control turned off", so job-control behavior cannot be asserted through `set -m` there;
- a background job started without job control has `SIGINT` and `SIGQUIT` ignored (`SigIgn` 0x6), as POSIX requires, where posh leaves both at their default;
- a signal mask inherited from the parent is passed on to children, where dash, ksh93, and mksh unblock it at startup;
- a death by signal reports 128 plus the signal number (matrix).

`trap` with no operands prints `trap -- 'action' NAME` using short names, and the pseudo-signal `ERR` is accepted unconditionally, not only under bash-compat (BusyBox 1.37.0 `shell/ash.c`, `trapcmd`).
The `ERR` trap fires from `evaltree` when a command fails and `checkexit` is set, guarded by `in_trap_ERR` so it cannot recurse, and it runs before `set -e` exits.
The `EXIT` trap is `trap[0]`, run by `exitshell` after saving `exitstatus`.
`clear_traps` runs in every forked child and resets non-empty traps to default, while a trap set to the empty string stays ignored, as POSIX.1-2024 XCU 2.15 (`trap`) describes for subshells.

`waitcmd` supports `wait`, `wait PID...`, `wait %JOB`, and, with bash-compat, `wait -n`.
With no operands and `-n` it returns 127 when there is nothing to wait for.
A bare `wait` keeps every job's status, so a later `wait PID` still returns it, unlike bash and yash, which forget every job, and mksh and posh, which forget only the jobs the bare `wait` itself reaped (matrix).
A trapped signal received during `wait` makes it return 128 plus the signal number (`pending_sig`), after which the trap runs; `shell/ash_doc.txt` records past bugs in exactly this area (bug 1280 on interactive `wait` and `^C`, bug 1984 on traps not firing).

### Variables, expansion, and the bash-compat extras

Variables live in a hash table of `VTABSIZE` (39) buckets; special variables are a static `varinit` table with change callbacks, such as `changepath` for `PATH` (source).
`IFS` defaults to space, tab, newline from `defifsvar`, and when the environment carries no `PATH` the `varinit` entry gives it the initial value `bb_PATH_root_path`, which is `PATH=/sbin:/usr/sbin:/bin:/usr/bin` plus any `BB_ADDITIONAL_PATH` (BusyBox 1.37.0 `shell/ash.c`, `varinit`; `libbb/messages.c` and `include/libbb.h`).
That is a startup value, not a search fallback: after `unset PATH` a bare `ls` fails with status 127, and only `command -p` searches the shorter `bb_default_path`, `/bin:/usr/bin` (source, `commandcmd`; measured in the Alpine image: `env -i /bin/sh -c 'echo $PATH'` printed the root path, and `unset PATH; ls` returned 127).
`RANDOM`, `EPOCHSECONDS`, `EPOCHREALTIME`, `LINENO`, and `FUNCNAME` are dynamic.
Three expansion facts were measured in the matrix on both images: `${#x}` counts characters, not bytes, in a UTF-8 locale and bytes under `LC_ALL=C`; a tilde stays a literal `~` when `HOME` is unset, which POSIX.1-2024 XCU 2.6.1 leaves unspecified, where bash and ksh93u+m use the passwd entry; and `x="1+2"; echo $((x))` evaluates the value as an expression and prints 3, where dash 0.5.12 reports `Illegal number`.
`BB_ASH_VERSION` is not upstream: it exists only where a distribution applies a patch, and Alpine's patch adds it as a build option (`CONFIG_ASH_VERSION_VAR`) so `/etc/profile` and the default `ENV` can detect ash (Alpine 3.22 `0003-ash-add-built-in-BB_ASH_VERSION-variable.patch`).

`local` saves the previous variable or the option set (`local -`) on a stack; a `local VAR` without a value unsets `VAR` for the function (BusyBox 1.37.0 `shell/ash.c`, `mklocal`, "local VAR unsets VAR", source).
`$'...'` is decoded by `decode_dollar_squote`, which handles only `\n \r \b \t \f \a \v \x \\` and octal; `\'` and `\"` lose the backslash, and every other escape, including `\e`, `\E`, and `\cX`, keeps its backslash (source; matrix agrees).
POSIX.1-2024 XCU 2.2.4 requires `\e` and `\cX`, so ash is behind the current standard here.
The scan takes at most two hex digits after `\x` and at most three octal digits in total, counting the leading one, and a `\x` with no hex digit after it keeps both characters (source, `decode_dollar_squote`, which pushes back the character that ends each scan).
A decoded NUL is skipped, with a code comment "like bash", but the octal scan stops at the first non-octal character, so `a$'b\0c'd` is `abcd` in ash while bash, ksh93, yash, and mksh print `abd` (source, lab, matrix).
POSIX.1-2024 XCU 2.2.4 allows exactly two outcomes for a `\xXX` or `\ddd` escape that yields a null byte: the byte is kept in the result, as in native zsh, or that byte and everything up to the terminating single quote is evaluated and discarded, as in bash.
ash does neither, because it drops the NUL and keeps the characters after it, so this is a deviation from the standard rather than a permitted choice.
`$'\x4142'` stops after `41` and yields `A42`, where mksh and ksh93 read more digits as one code point (matrix); the standard says the result is unspecified when more than two hex digits follow `\x`, so both are conforming.
Inside a double-quoted `${v:-word}` ash keeps `$'a\nb'` literal, where mksh expands it and bash does outside POSIX mode (matrix).
dash gained `$'...'` after 0.5.12: its git history adds "parser: Add dollar single quote" on 2024-06-10, so Debian's 0.5.12 `sh` keeps a literal dollar (dash git `776424a8`, matrix).
`echo` is `echo_main`: with `FEATURE_FANCY_ECHO` it accepts `-n`, `-e`, and `-E`, and unlike dash it does not interpret backslash escapes unless `-e` is given (BusyBox 1.37.0 `coreutils/echo.c`).
A leading word is an option only if every character after the hyphen is `n`, `e`, or `E`; otherwise the word and everything after it are printed, so `echo -ne x` is an option word and `echo -nq` prints `-nq`.
The defaults elsewhere differ and are documented per shell: yash defaults `ECHO_STYLE` to `SYSV`, so escapes are always on and `-e` is printed as an operand; mksh enables escapes by default and accepts `-e`, but turns them off when its `posix` or `sh` option is set or for a direct builtin call; posh enables escapes and recognizes only `-n` (yash `doc/_echo.txt`; mksh `mksh.1`; posh 0.14.1 `src/builtins.c`, `posh_builtin_echo`).
`read` accepts `-p -u -r -t -n -s -d`; `-t` takes fractional seconds when `CONFIG_FEATURE_SH_READ_FRAC` is on, which it is on Alpine, and with bash-compat a `read` with no variable names assigns `REPLY` (BusyBox 1.37.0 `shell/ash.c`, `readcmd`; `shell/shell_common.c`).
There are no array variables, no `printf -v` (the applet code in `coreutils/printf.c` has no `-v` handling), no case-conversion expansions such as `${var^^}`, and no `mapfile` (source: no match in `ash.c` or `printf.c`).

`[[` is registered in `builtintab` as `testcmd` (source).
`test_main` sets a `bash_test2` flag when `argv[0]` is `[[`, which enables `==` and `=` as `fnmatch` pattern matches, `=~` via `regcomp(..., REG_EXTENDED)`, and `&&` and `||` in place of `-a` and `-o` (BusyBox 1.37.0 `coreutils/test.c`).
The parser sets a `double_brackets_flag` between a `[[` word and a `]]` word, which makes `&&` and `||` arrive as literal arguments instead of ending the command, and `check_operator` then accepts `&&` and `||` but treats `-a` and `-o` as plain operands inside `[[` (BusyBox 1.37.0 `shell/ash.c`, `simplecmd`; `coreutils/test.c`).
The shell, however, expands the words of that command as it would for any command: the header comment of `ash.c` and a TODO in `test.c` both list the gaps, namely no suppression of field splitting and globbing, no quote sensitivity inside patterns, and `<`, `>`, `(`, `)` needing quotes because they are parsed as redirections and grouping (source).
POSIX.1-2024 XCU 2.4 only says `[[` and `]]` may be recognized as reserved words with unspecified results, so none of this violates the standard.

Arithmetic is `math.c`, a two-stack evaluator.
Values are `long long` when `CONFIG_FEATURE_SH_MATH_64` is on (Alpine: yes), `**` is supported, `base#digits` literals up to base 64 are supported with `CONFIG_FEATURE_SH_MATH_BASE`, and variables are looked up recursively, so `a="1+2"; echo $((a))` evaluates the value as an expression (BusyBox 1.37.0 `shell/math.h`, `shell/math.c`; matrix for the recursive evaluation).
The `?:` operator is lazy in 1.37.0 (`evaluation_disabled`), division by zero returns the error string "divide by zero", and the guard `right_side_val == -1 && (rez << 1) == 0` stops `INT_MIN / -1` from trapping on some CPUs.
Literals with a leading zero are octal, and `strto_arith_t` deliberately wraps rather than rejects a too-large decimal, with a comment claiming bash compatibility for `$((99999999999999999999))` (source, not run).

### Interactive layer

Line editing comes from BusyBox `libbb` (`read_line_input`), not readline, and is compiled only when `CONFIG_FEATURE_EDITING` is on; history is saved to `$HISTFILE` or `$HOME/.ash_history` (source).
`TMOUT` triggers auto-logout when `CONFIG_ASH_IDLE_TIMEOUT` is on, and `MAIL` or `MAILPATH` is checked when `CONFIG_ASH_MAIL` is on, both defaults on Alpine.
`set -o` knows only `errexit noglob ignoreeof monitor noexec xtrace verbose noclobber allexport notify nounset errtrace vi` and, under bash-compat, `pipefail`; there is no `emacs`, `posix`, or privileged `-p` mode (BusyBox 1.37.0 `shell/ash.c`, `optletters_optnames`).

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| `ash.c` size | 14871 lines | BusyBox 1.37.0 tarball, counted with `wc -l` here, 2026-11-28 |
| Variable hash buckets `VTABSIZE` | 39 | BusyBox 1.37.0 `shell/ash.c`, "Hash table sizes" |
| Alias hash buckets `ATABSIZE` | 39 | same |
| Command hash buckets `CMDTABLESIZE` | 31, "should be prime" | same |
| Input buffer `IBUFSIZ` | 1024 without line editing; `FEATURE_EDITING_MAX_LEN` with it, 2048 on Alpine 3.22 | `shell/ash.c`; Alpine 3.22 `busyboxconfig` |
| Here-document inline write limit | `PIPE_BUF`; larger bodies use a forked writer | `shell/ash.c`, `openhere`; `PIPE_BUF` is 4096 on Linux and 512 on macOS via `getconf PIPE_BUF /` (matrix) |
| Initial `PATH` when the environment has none | `/sbin:/usr/sbin:/bin:/usr/bin`; after `unset PATH` nothing is searched (127), and `command -p` uses `/bin:/usr/bin` | `include/libbb.h`, `BB_PATH_ROOT_PATH` (plus any `BB_ADDITIONAL_PATH`); `shell/ash.c`, `varinit`; measured in the Alpine image, 2026-11-29 |
| Exit status for not found, not executable | 127, 126 | `shell/ash.c`, `shellexec`; POSIX.1-2024 XCU 2.8.2 |
| Exit status after a fatal signal | 128 plus the signal number | `shell/ash.c`, `getstatus`; other shells use 256 plus N (ksh93) or 384 plus N (yash) (matrix) |
| Arithmetic width | `long long` (64 bit) with `FEATURE_SH_MATH_64`, on in Alpine 3.22 | `shell/math.h`; Alpine 3.22 `busyboxconfig` |
| Arithmetic bases | 2 to 64 with `FEATURE_SH_MATH_BASE` | `shell/math.c`, `strto_arith_t` |
| `read -t` fraction | up to 3 digits kept, with `FEATURE_SH_READ_FRAC` | `shell/shell_common.c` |
| Packaged version | BusyBox 1.37.0, package release 20, on Alpine 3.22 | Alpine 3.22 `APKBUILD`, as of 2026-11 |
| Newer package | BusyBox 1.38.0, release 8, on Alpine `master` | Alpine `master` `APKBUILD`, as of 2026-11 |
| Kconfig label | "ash (80 kb)" is the label text in `//config:config ASH`; it is not a measurement made here | `shell/ash.c` |
| Lab result under dash 0.5.13.5 | 10 of 10 passed on the one permitted run of the revised lab | lab, 2026-11-29 |

## Portability

Cells marked "measured here" come from one-line probes on macOS on 2026-11-28; cells marked "measured in the images" come from one run of the lab's probe script in the matrix's Alpine 3.22 and Debian 13 images on 2026-11-29 (yash only in the Alpine image, whose Debian counterpart has none on `PATH`); a hyphen means the cited source does not say.

| Shell | `$'A\x41\102'` and `$'\e'` | `echo 'a\tb'` | Last command of `-c` string | `[[ abc == "$p" ]]` with `p='a*'`, then `[[ -n $u ]]` | `echo x then read v` as a pipeline |
|---|---|---|---|---|---|
| POSIX sh (XCU 2.2.4, 2.4, 2.9.2) | decoding and `\e` required | - | - | `[[` may be a reserved word, results unspecified | the shell waits for the last command; where it runs is not stated |
| macOS bash 3.2.57 as `sh` | decoded, `\e` is 1 char (measured here) | tab decoded, length 3; `echo -e` prints the `-e`, length 6 (measured here) | forks (measured here) | 1 then 1 (measured here) | `v` unset (measured here) |
| bash 5.3.15 | decoded, `\e` is 1 char (measured here) | literal, length 4 (measured here) | execs (measured here) | 1 then 1 (measured here) | `v` unset (measured here) |
| zsh 5.9.2 native | decoded, `\e` is 1 char (measured here) | tab decoded, length 3 (measured here) | execs (measured here) | 1 then 1 (measured here) | `v` is `x` (measured here) |
| zsh 5.9.2 `--emulate sh` | decoded, `\e` is 1 char (measured here) | literal, length 4 (measured here) | execs (measured here) | 1 then 1 (measured here) | `v` unset (measured here) |
| dash 0.5.13.5 (Homebrew) | decoded, `\e` is 1 char (measured here) | tab decoded, length 3 (measured here) | execs (measured here) | `[[` not found, 127 (measured here) | `v` unset (measured here) |
| dash 0.5.12 (Debian, matrix) | literal `$` before a quoted word (matrix, measured in the images) | tab decoded, length 3; `echo -e` prints the `-e`, length 6 (measured in the images) | forks (matrix, measured in the images) | `[[` not found, 127 for both (measured in the images) | `v` unset (measured in the images) |
| ksh93u+ 2012 (macOS `/bin/ksh`) | `\e` is 1 char (measured here) | literal, length 4 (measured here) | execs (measured here) | 1 then 1 (measured here) | `v` is `x` (measured here) |
| ksh93u+m 1.0.10 (Debian) | decodes, `\e` is 1 char (matrix, measured in the images) | literal, length 4; `echo -e` gives 3 (measured in the images); `B_echo` in `print.c` at tag `v1.0.10` decodes outside the `ucb` universe, so this build acts as `ucb`; the cause is the build-time feature test `tst cross` in libast `features/lib` at the same tag, which sets the default universe `_UNIV_DEFAULT` to `ucb` when `/bin/cat -s /dev/null/foo` prints an error and `/bin/echo` leaves `\t` undecoded, and `astconf.c` returns that default for `UNIVERSE` (the same test commands run in the Debian image give `ucb`, measured in the images, though the package build host itself was not inspected) | execs (matrix, measured in the images) | 1 then 1 (measured in the images) | `v` is `x` (measured in the images) |
| mksh | decodes (matrix, measured in the images) | tab decoded, length 3; `echo -e` also 3 (mksh man page, measured in the images) | forks (matrix, measured in the images) | 1 then 1 (measured in the images) | `v` unset (mksh man page, measured in the images) |
| yash | decodes, no `\u` (matrix, measured in the images) | tab decoded, length 3; `echo -e` prints the `-e`, length 6 (yash `ECHO_STYLE` default, measured in the images) | execs (matrix, measured in the images) | 1 then 1: yash has a `[[` command (measured in the Alpine image) | `v` unset (yash manual, measured in the images) |
| posh | literal `$` before a quoted word (matrix, measured in the images) | tab decoded, length 3; `echo -e` prints the `-e`, length 6 (posh `builtins.c`, measured in the images) | forks (matrix, measured in the images) | 127 for both (measured in the images) | `v` unset (posh `exec.c` forks every stage, measured in the images) |
| BusyBox ash 1.37.0 | decodes `\x41\102`; `\e` stays 2 chars (source, matrix, measured in the images) | literal, length 4; `echo -e` gives 3 (source, measured in the images) | execs unless a trap is set (source, matrix, measured in the images) | `0` then `0` (source, measured in the images) | `v` unset (source, measured in the images) |

The lab expects a fork only from the Debian-patched dash lineage (`lab_dash_lineage` prints `debian-patch`), and an exec from every upstream build.
Alpine's dash 0.5.12-r3 shows why the version number is not the predictor: it lacks dollar-single-quote like Debian's 0.5.12, yet it replaces itself with the last command.
The `[[` probe clears the command search path so the standalone BusyBox `[[` applet cannot stand in for shell syntax.

Dollar-single-quote details, as the lab's `squote-nul` probe reports them (the length of `a$'b\0c'd`):

| Shell | Length | Value | Evidence |
|---|---|---|---|
| BusyBox ash 1.37.0 | 4 | `abcd` | source, matrix, measured in the images |
| bash 5.3.15, dash 0.5.13.5, ksh93u+ 2012, zsh `--emulate sh` | 3 | `abd` | measured here |
| yash, mksh, ksh93u+m | 3 | `abd` | matrix, measured in the images |
| zsh 5.9.2 native | 5 | the NUL stays in the value | measured here |
| dash 0.5.12, posh | 7 | `a$b\0cd`, because the dollar stays literal | matrix for the missing feature, measured in the images |

Utilities that ash shares or differs from:

| Item | GNU or Linux | BSD or macOS | BusyBox | Note |
|---|---|---|---|---|
| `echo`, `printf`, `test` inside ash | not used by ash | not used by ash | builtin calls `echo_main`, `printf_main`, `test_main`, the applet code (source) | builtin and `/bin/echo` agree on a BusyBox system |
| `getconf PIPE_BUF /` | 4096 on Linux (matrix) | 512 on macOS (matrix) | not measured | governs the here-document inline limit |
| `awk` paragraph mode with `RS = ""` | gawk follows POSIX (matrix) | one-true-awk follows POSIX (matrix) | BusyBox awk follows POSIX (matrix) | Debian's default mawk does not; branch on the awk implementation, not on the shell |
| uutils coreutils | not measured | not measured | not measured | no evidence gathered for this note |

## Worked example

The lab is in [lab](../labs/06-busybox-ash/).
It has a probe script and a bats file with 10 tests; the first excerpt below is a simplified excerpt of `ash-probe.sh`, the second of `busybox-ash.bats`.

```sh
#!/bin/sh
mode=${1-}
case $mode in
  squote-esc)
    v=$'\e'
    printf '%s\n' "${#v}"
    ;;
  squote-nul)
    v=a$'b\0c'd
    printf '%s\n' "${#v}"
    ;;
  dbracket-n)
    unset u
    (
      PATH=/dev/null
      eval '[[ -n $u ]]'
    ) 2>/dev/null
    printf '%s\n' "$?"
    ;;
  pipe-read)
    unset v
    echo x | read -r v
    printf '%s\n' "${v-unset}"
    ;;
esac
```

```sh
# last command of a -c string: compare $$ with the PPID the child sees
run_lab_c 'echo $$; /bin/sh -c "echo \$PPID"'
# ash replaces itself, so the two numbers differ; with a trap armed they are equal
run_lab_c 'trap : EXIT; echo $$; /bin/sh -c "echo \$PPID"'
```

Run it with `LAB_SHELL="busybox ash" bats labs/06-busybox-ash/busybox-ash.bats`, or under Alpine's `sh`.
Values for BusyBox ash 1.37.0, derived from the source reading, encoded as the lab's `busybox` arms, and captured from one run of `ash-probe.sh` under Alpine 3.22's `sh` and Debian 13's `busybox ash` on 2026-11-29, which printed exactly these lines in both images:

```text
squote       AAB
squote-esc   2
squote-nul   4
echo-len     4
dbracket-q   0
dbracket-n   0
pipe-read    unset
```

For comparison, one-line probes of the same constructs on this machine (measured here, 2026-11-28 and 2026-11-29) printed `squote AAB`, `squote-esc 1`, `squote-nul 3`, `echo-len 3`, `dbracket-q 127`, `dbracket-n 127`, and `pipe-read unset` under dash 0.5.13.5, and `squote AAB`, `squote-esc 1`, `squote-nul 3`, `echo-len 4`, `dbracket-q 1`, `dbracket-n 1`, and `pipe-read unset` under bash 5.3.15.
The one lab run permitted for this revision used `LAB_SHELL=dash` (0.5.13.5) and printed `ok` for all 10 tests (TAP, 2026-11-29).
That run exercises the dash arms, which choose their expectation by detecting `$'...'` support, and does not exercise any BusyBox arm.
The same probe run in the images also gave `echo -e` length 3 under BusyBox, and the `$$` test printed two different numbers without a trap (both images) and two equal numbers with `trap : EXIT` (Alpine image), as the two excerpted bats tests require.
That run corrected two arms of the bats file: ksh93u+m 1.0.10 leaves `echo 'a\tb'` literal (length 4, not 3), and yash runs `[[` (status 1 for both probes, not 127).
Every other family's arm rests on the shell matrix, the shell's own manual or source, or a one-line probe, as the Portability table labels each cell.

## Pitfalls

> [!warning] `[[ ]]` is `test` with extra operators, not a keyword
> Trigger: a script with `#!/bin/sh` that runs on Alpine uses `[[ -n $var ]]`, `[[ $x == "$literal" ]]`, or `[[ $a < $b ]]`.
> Symptom: `[[ -n $unset ]]` is true because the empty expansion vanishes and `-n` alone is a one-argument test; a quoted pattern such as `"a*"` still globs; `<` is parsed as a redirection from a file named by the next word (source, lab for the first two).
> Fix: use `[ ... ]` with quoted operands and `case` for patterns, or put `#!/bin/bash` and install bash; never rely on `[[` in `sh` scripts.
> Source: the header comment of `ash.c` (BASH_TEST2 notes) and the TODO in `coreutils/test.c`.

> [!warning] `echo` and `$'...'` differ from the shell you tested on
> Trigger: porting a script from dash, where `echo 'a\tb'` prints a tab, or from bash, where `$'\e[31m'` produces an escape byte.
> Symptom: on ash `echo 'a\tb'` prints a backslash and a `t`, and `$'\e[31m'` yields the four characters backslash, `e`, `[`, `31m`, so colored output shows garbage (lab, source).
> The same family of gaps shows in `$'a\0b'`, which keeps the character after the NUL, in `$'\x4142'`, which stops at two digits, and in `"${v:-$'a\nb'}"`, which stays literal (matrix).
> Fix: use `printf '\033[31m'` and `printf '%s\n'`, which behave the same everywhere; POSIX.1-2024 XCU 2.2.4 requires `\e` in `$'...'` but ash 1.37.0 does not implement it.

> [!warning] "dash" is two different shells by version
> Trigger: a test that passes on a developer machine with a current dash (Homebrew 0.5.13.5) and fails in a Debian 13 container whose `sh` is dash 0.5.12, or the reverse.
> Symptom: `$'...'` works in 0.5.13.5 and leaves a literal dollar in 0.5.12; the last command of a `-c` string execs in 0.5.13.5 and forks in 0.5.12 (matrix, measured here); dash git dates `$'...'` to 2024-06-10 and `pipefail` to 2024-04-05, both after the 0.5.12 tag.
> Fix: test under the exact dash that ships in the target image, and never use `$'...'` in a script that must run under Debian 13's `sh`; use `printf`.

> [!warning] The last command replaces the shell
> Trigger: a supervisor, test, or monitoring script that records `$$` from `sh -c 'setup; app'` and later signals or inspects that pid.
> Symptom: the pid names `app`, not the shell, so `ps` shows the application name and a signal reaches the application directly; under dash 0.5.12 the same script left a shell parent between them (matrix), and under dash 0.5.13.5 it does not (measured here).
> Fix: do not depend on the shell staying alive; if a cleanup must run after the command, set an `EXIT` trap, which makes ash fork (lab).

> [!warning] `.` and `source` search the current directory on Alpine
> Trigger: `. config.sh` with no slash, run from a directory the attacker or another user can write to, on an image whose BusyBox was built with `CONFIG_ASH_BASH_SOURCE_CURDIR=y`, as Alpine 3.22's is.
> Symptom: if the name is not found on `PATH`, `find_dot_file` returns the bare name and ash reads `./config.sh`; a build without the option prints "not found" (source, Alpine config).
> Fix: always write `. ./config.sh` or an absolute path; the option's own help text says it "is not compliant with standards".

> [!warning] Invalid environment names pass through
> Trigger: a container or CI system injects variables such as `my-var=1` or `CI.TOKEN=x`.
> Symptom: Alpine's ash keeps them and re-exports them to children, while Debian's `busybox` and dash drop them, so a program sees a variable on one image and not the other (matrix); POSIX.1-2024 XCU 2.9.1.4 leaves this unspecified.
> Fix: never rely on a non-identifier environment name surviving a shell hop; pass such data in a file or a valid name.

> [!warning] `local` is special and unsets
> Trigger: `local x` where `x` is already set, or `local` outside a function.
> Symptom: ash unsets the outer value inside the function when no value is given, and, because `local` is a special builtin in the table, the "not in a function" error aborts a non-interactive script (source, not lab-tested here).
> Fix: always write `local x=value`, and keep `local` inside functions; for strict POSIX scripts avoid `local` and use a subshell or a name prefix.

> [!warning] Detecting ash by `BB_ASH_VERSION`
> Trigger: `[ -n "${BB_ASH_VERSION-}" ]` to enable ash-only code in a shared script.
> Symptom: true on Alpine, whose patch defines it, false on Debian's `busybox` and on upstream builds, so the branch is silently skipped (Alpine 3.22 `0003-ash-add-built-in-BB_ASH_VERSION-variable.patch`).
> Fix: detect the behavior (`command -v` or a one-line feature probe) rather than a vendor variable.

> [!warning] Piping into `read` or `while read` loses variables
> Trigger: `cmd | read v` or `cmd | while read l; do total=...; done` followed by use of the variable.
> Symptom: the variable is unset or unchanged in the parent, because every pipeline stage is forked (lab, source); zsh and ksh93 keep it, which hides the bug when testing there.
> Fix: read from a here-document, a file, or a FIFO, or run the whole consumer inside the same subshell.

> [!warning] Counting on `FEATURE_SH_NOFORK` semantics in a custom build
> Trigger: building BusyBox with `CONFIG_FEATURE_SH_NOFORK=y` for speed and then setting variables for a command: `VAR=1 applet`.
> Symptom: the in-source comment says that when variables are set the shell would have to fork or save and restore them around `run_nofork_applet`, and marks it a bug; Alpine builds with the option off, so stock images are unaffected (source).
> Fix: leave `NOFORK` off unless the scripts are known not to use prefix assignments with applets.

## Security and robustness

- Privilege: the applet table marks ash `BB_SUID_DROP` (BusyBox 1.37.0 `shell/ash.c`, `//applet:` lines).
  When `CONFIG_FEATURE_SUID` is on, which it is on Alpine 3.22, `run_applet_no_and_exit` calls `check_suid` before the applet's `main`, and for a `BB_SUID_DROP` applet run by a non-root real uid, `check_suid` calls `setgid(rgid)` and `setuid(ruid)` (BusyBox 1.37.0 `libbb/appletlib.c`, `check_suid`; Alpine 3.22 `busyboxconfig`).
  So a setuid-root BusyBox does not run ash with its elevated identity; ash has no bash-style `-p` privileged option and needs none.
- `ENV`: for an interactive shell on Linux the file named by `ENV` is read with no real/effective id comparison (source), so an interactive shell run with a hostile `ENV` executes it, while non-interactive scripts do not read it.
  POSIX.1-2024 XCU 2.5.3 says `ENV` "shall be ignored if the user's real and effective user IDs or real and effective group IDs are different", so the Linux build omits a check the standard requires (BusyBox 1.37.0 `shell/ash.c`, `ash_main`, the `#ifndef linux` guard).
  The omission is mostly masked in practice: a setuid BusyBox has already dropped to the real ids before `ash_main` runs, so the ids are equal, and the remaining exposure is a shell started with a hostile `ENV` by a user who controls it anyway, or `sudo` configurations that preserve `ENV`.
  That is a reason never to start an interactive shell under `sudo` with the caller's environment.
- `.` fallback: see the pitfall above; `CONFIG_ASH_BASH_SOURCE_CURDIR` is "default n" upstream with the comment "do not encourage non-standard behavior", and Alpine turns it on.
- `ENOEXEC` fallback: ash runs any file `execve` rejects as a shell script with no NUL heuristic, so executing a foreign binary the kernel cannot load makes ash interpret its bytes as commands, with NULs deleted; bash and POSIX's note describe a heuristic that returns 126 instead (source).
- Memory safety: ash is C with its own stack allocator and `longjmp` exceptions, and an arithmetic or expansion bug can be a memory error.
  NVD records CVE-2022-48174 as "a stack overflow vulnerability in ash.c:6030" with a CVSS 3.1 base score of 9.8 and CWE-787; its text says "busybox before 1.35" while its CPE configuration lists versions through 1.36.1, so take the affected range from the NVD record and your distribution's advisory, not from this note.
  The line number refers to the tree the reporter used, and no mapping to the 1.37.0 source is claimed.
- Here-documents use pipes, not temporary files, so no `/tmp` name race exists for them in ash itself (source, `openhere`).
- Signal safety: handlers record and defer, trap commands run later from `dotrap`, and `INT_OFF` brackets critical sections such as hash-table updates in `find_command`, so an interrupt raised there waits until `INT_ON` (source).
- Robustness: `evaltree` runs pending traps, then the `ERR` trap, then exits for `set -e` (source); test the exact `set -e` cases a script depends on under ash and dash instead of assuming bash behavior.

## The principal's view

The decision is not "ash or bash" but "what is the contract of `/bin/sh` in each environment we ship to".
Alpine and every BusyBox-based appliance make ash the contract, Debian and Ubuntu make dash the contract (and Debian 13's dash 0.5.12 lacks `$'...'` and the last-command exec that a current dash has), macOS makes bash 3.2 in POSIX mode the contract, and none of the three agrees on `echo`, `$'...'`, `[[`, `local`, or what `.` searches.
A staff-plus engineer therefore fixes the contract in the repository: scripts that start with `#!/bin/sh` must pass ShellCheck in POSIX mode and a test run under dash and BusyBox ash, and anything needing arrays, `[[`, `printf -v`, or process substitution gets `#!/usr/bin/env bash` and a bash install in the image.
The trade-off is image size against dependency honesty: adding bash to an Alpine image costs a few megabytes (not measured here) and removes a class of silent divergence, while keeping pure `sh` keeps the image small and forces discipline that also protects against dash.
Use a different tool when the script is more than a hundred lines of logic, parses structured data, or handles secrets; write it in Python, Go, or Rust and let the shell only launch it.
Do not use ash-specific extras (`local`, `source`, `read -d`, `$EPOCHSECONDS`) in shared scripts unless the build option and version are pinned and recorded, because the switch is a compile-time distribution choice, not a language feature.

## Interview questions

> [!question] L5: What does `[[ -n $unset ]]` return in BusyBox ash, and why?
>
> > [!success]- Answer
> > It returns 0, which is true.
> > ash has no `[[` keyword: `[[` is a builtin that calls the `test` applet code with a bash-test flag.
> > The shell expands `$unset` to nothing and field splitting removes the word, so the command is `[[ -n ]]`.
> > `test_main` treats a single argument as true when it is non-empty, and `-n` is non-empty.
> >
> > Follow-up: how would you write the check so it is correct in ash, dash, and bash?

> [!question] L5: Predict the output of the following under BusyBox ash 1.37.0 and under dash 0.5.12.
> ```
> sh -c 'echo $$; /bin/sh -c "echo \$PPID"'
> ```
>
> > [!success]- Answer
> > Under dash 0.5.12 the two numbers are equal, because dash forks the last command and the child's parent is the shell; Homebrew's dash 0.5.13.5 prints different numbers, like ash (measured here).
> > Under BusyBox ash they differ, because `evalstring` leaves `EV_EXIT` set only for the last command, which `shellexec` runs in place of the shell, so the child's parent is whatever started the shell.
> > Adding `trap : EXIT` before the commands makes ash fork too, because `may_have_traps` is set.
> >
> > Follow-up: why does the last-command optimization have to be disabled when any trap is armed?

> [!question] L5: This script works on Alpine but breaks on Debian, so what are the first three things you check?
> ```
> #!/bin/sh
> echo "start\tdone"
> if [ "$1" == "go" ]; then . lib.sh; fi
> ```
>
> > [!success]- Answer
> > `echo "start\tdone"` prints a tab on dash and a literal backslash-t on ash, so use `printf`.
> > `==` inside `[` is accepted by BusyBox `test` (`coreutils/test.c` has a `"=="` entry with a comment calling it a bashism) and rejected by dash, which printed `[: a: unexpected operator` and status 2 here; use `=`.
> > `. lib.sh` with no slash searches `PATH` and then, on Alpine's build, the current directory, so it may succeed on Alpine where Debian fails, or load the wrong file; use `. ./lib.sh`.
> >
> > Follow-up: which of the three is a security problem rather than a portability problem?

> [!question] L6: How does ash decide whether an external command needs a `fork`?
>
> > [!success]- Answer
> > `evalcommand` forks unless the evaluation flags carry `EV_EXIT` and no trap may exist.
> > `EV_EXIT` is set for the last command of a `-c` string (via `evalstring`), the last command of a subshell, and pipeline stages.
> > `may_have_traps` is set by any `trap` with a non-empty action and cleared in a forked child by `clear_traps`.
> > Builtins and functions never fork there, and with `FEATURE_SH_NOFORK` an applet can also run in process.
> >
> > Follow-up: how would you observe the difference from outside the process, on Linux and on macOS?

> [!question] L6: When a parent calls `execve` on an executable script with no shebang, what happens and who runs the script?
>
> > [!success]- Answer
> > `execve` fails with `ENOEXEC`, and a shell invoked by name falls back as POSIX.1-2024 XCU 2.9.1.4 requires.
> > ash's `tryexec` re-executes the BusyBox binary as `ash` with the file as its operand, never `SHELL` and never `/bin/sh`.
> > POSIX permits a NUL-byte heuristic that returns 126, and ash does not apply one.
> > A parent that calls `execve` directly (a C program, a Python `subprocess` without a shell) gets `ENOEXEC` and no fallback.
> >
> > Follow-up: why is it safer to put a shebang on every executable script?

> [!question] L6: Debug this script, which must sum the sizes read from a pipeline but prints 0 under ash.
> ```
> #!/bin/sh
> total=0
> ls -l | while read -r perm n owner group size rest; do
>   total=$((total + size))
> done
> echo "$total"
> ```
>
> > [!success]- Answer
> > Every stage of an ash pipeline is a forked process, so the `while` loop runs in a child and its `total` never reaches the parent.
> > The parent prints its own `total`, which is still 0.
> > zsh and ksh93 run the last stage in the current shell and would print the sum, which is why the bug hides during local testing.
> > Fix it by feeding the loop from a file or a here-document, for example `ls -l > "$tmp"; while ...; done < "$tmp"`, or by printing the total inside the same subshell.
> >
> > Follow-up: what does `ls -l` output change if a size field contains a locale-dependent group separator?

> [!question] L7: How do you make a fleet of shell scripts safe when Alpine's `sh` is ash and Debian's is dash?
>
> > [!success]- Answer
> > Define the contract: every `#!/bin/sh` script is POSIX, linted with ShellCheck in `sh` mode, and tested in CI under dash, BusyBox ash, and bash in POSIX mode.
> > Anything that needs arrays, `[[`, `printf -v`, `read -a`, or `${var//x/y}` changes its shebang to bash and the image installs bash.
> > Forbid vendor detection by `BB_ASH_VERSION` and detect features directly.
> > Record BusyBox's version and `CONFIG_ASH_BASH_COMPAT`, `CONFIG_ASH_BASH_SOURCE_CURDIR` in the image bill of materials, because they change language behavior.
> >
> > Follow-up: what evidence would make you accept a script using `local` in `sh`?

> [!question] L7+: Review this change for security: a maintenance script on Alpine now does `. helper.sh` instead of `. /opt/tools/helper.sh`.
>
> > [!success]- Answer
> > With `CONFIG_ASH_BASH_SOURCE_CURDIR=y`, which Alpine 3.22 enables, `find_dot_file` returns the bare name when `PATH` has no match and ash reads it from the current directory.
> > If the script is run from a world-writable directory, or `PATH` omits the tools directory, an attacker's file executes with the script's privileges.
> > Even without the option, `PATH` search of a bare name trusts every `PATH` directory, which POSIX defines.
> > Require an absolute path or `./` for sourced files, keep `PATH` explicit, and add a lint rule.
> >
> > Follow-up: does the same weakness exist for ordinary commands, and how does `hash` and `PATH` caching interact?

> [!question] L7+: Why does `sh -c 'a; b'` leave no shell process on ash, where is that configurable, and when does it break a design?
>
> > [!success]- Answer
> > ash passes `EV_EXIT` to the last command of a `-c` string, and `shellexec` replaces the shell image, as `execve` replaces the process, so the pid persists but the program name changes.
> > It is not a configuration switch; the only control is that an armed trap forces a fork.
> > It breaks designs that expect a shell parent to outlive the command for cleanup, to receive `SIGCHLD` or the exit status, or to keep file descriptors open after the application exits, and monitors that match on the original command line.
> > The robust design is an explicit supervisor, such as a small init, or an `EXIT` trap whose purpose is documented.
> >
> > Follow-up: how does bash 5.1 behave, and what changed between 4.4 and 5.1?

## Related

Prerequisites: [[mksh]]

Next: [[Fish]]

See also: [[Shell-Landscape-What-Runs-Where]], [[Dash-and-Bashisms]], [[Strict-POSIX-Shells-posh-and-yash]], [[Choosing-a-Shell]], [[Windows-Shells-WSL-MSYS2-and-Cygwin]], [[Double-Bracket-Conditional]], [[Dollar-Single-Quotes]], [[printf-versus-echo]], [[The-Fork-Decision-and-Exec-Optimization]], [[Traps-and-EXIT]], [[Command-Search-and-PATH]], [[Here-Documents]], [[Background-Jobs-and-wait]], [[BASH_ENV-and-ENV]]

## Further reading

- POSIX.1-2024 Shell Command Language, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html : the normative text for `$'...'` (2.2.4), command search and `ENOEXEC` (2.9.1.4), pipelines and `pipefail` (2.9.2), and exit statuses (2.8.2).
- BusyBox 1.37.0 `shell/ash.c`, https://busybox.net/downloads/busybox-1.37.0.tar.bz2 : the single file that is the implementation, with the `//config:` option text and the in-source comments quoted above.
- BusyBox 1.37.0 `docs/nofork_noexec.txt` in the same tarball: explains the NOFORK and NOEXEC applet tricks and their rules.
- BusyBox 1.37.0 `coreutils/test.c` and `coreutils/echo.c` in the same tarball: the code behind `[`, `[[`, `test`, and `echo` as ash builtins, including the `[[` TODO.
- Alpine 3.22 `main/busybox/busyboxconfig`, https://gitlab.alpinelinux.org/alpine/aports/-/raw/3.22-stable/main/busybox/busyboxconfig : the exact build switches that decide what `sh` means on Alpine.
- Alpine 3.22 `0003-ash-add-built-in-BB_ASH_VERSION-variable.patch`, https://gitlab.alpinelinux.org/alpine/aports/-/raw/3.22-stable/main/busybox/0003-ash-add-built-in-BB_ASH_VERSION-variable.patch : shows that `BB_ASH_VERSION` is a distribution patch, with the rationale.
- dash git commit `ee5cbe9f` "Optimize dash -c "command" to avoid a fork" (2011-07-07) and `776424a8` "parser: Add dollar single quote" (2024-06-10), https://git.kernel.org/pub/scm/utils/dash/dash.git/ : date the two features that split dash 0.5.12 from later dash, and show the `evalstring` expression ash shares.
- yash `doc/_echo.txt` and `doc/syntax.txt`, https://github.com/magicant/yash/tree/trunk/doc : yash's `ECHO_STYLE` defaults and its subshell-per-pipeline-stage rule.
- mksh `mksh.1`, https://github.com/MirBSD/mksh : the `echo` defaults and the statement that every pipeline stage runs in a separate subshell.
- NVD record for CVE-2022-48174, https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-48174 : the authoritative description, score, and affected-version data for the ash stack overflow.
