---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/system.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/popen.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/make.html"
  - "https://github.com/torvalds/linux/blob/master/fs/binfmt_script.c"
  - "https://github.com/torvalds/linux/blob/master/fs/exec.c"
  - "https://github.com/torvalds/linux/blob/master/include/uapi/linux/binfmts.h"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man5/shells.5.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/src/exec.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/"
  - "https://sources.debian.org/patches/dash/0.5.12-12/"
  - "https://git.busybox.net/busybox/tree/shell/ash.c"
  - "https://sourceforge.net/p/zsh/code/ci/master/tree/Src/exec.c"
  - "https://zsh.sourceforge.io/Doc/Release/Options.html"
  - "https://zsh.sourceforge.io/Doc/Release/Invocation.html"
  - "https://github.com/MirBSD/mksh/blob/master/exec.c"
  - "https://github.com/MirBSD/mksh/blob/master/Build.sh"
  - "https://github.com/ksh93/ksh/blob/dev/src/cmd/ksh93/sh/path.c"
  - "https://github.com/magicant/yash/blob/trunk/exec.c"
  - "https://magicant.github.io/yash/doc/params.html"
  - "https://sources.debian.org/src/posh/0.14.1/sh.h/"
  - "https://git.musl-libc.org/cgit/musl/tree/src/process/system.c"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=sysdeps/posix/system.c;hb=HEAD"
  - "https://wiki.debian.org/Shell"
  - "https://www.debian.org/doc/debian-policy/ch-files.html"
  - "https://www.debian.org/releases/bookworm/amd64/release-notes/ch-information.en.html"
  - "https://support.apple.com/en-us/102360"
  - "https://www.freebsd.org/releases/14.0R/relnotes/"
  - "https://man.openbsd.org/sh.1"
  - "https://man.netbsd.org/sh.1"
  - "https://docs.docker.com/reference/dockerfile/"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/NEWS"
  - "https://nvd.nist.gov/vuln/detail/CVE-2014-6271"
  - "https://docs.fedoraproject.org/en-US/packaging-guidelines/"
  - "https://github.com/mirror/busybox/blob/master/shell/ash.c"
  - "https://sources.debian.org/patches/dash/0.5.12-12/0007-Don-t-execute-binary-files-if-execve-returned-ENOEXE.diff/"
---

# Shell Landscape What Runs Where

> [!summary] Claim
> Which program interprets a piece of shell text is decided in layers - the kernel reads the `#!` line, the calling shell supplies a fallback when there is none, and each operating system or distribution decides what `/bin/sh` is - so portability is a property of those layers and of the exact shell build, not of syntax alone.

## TL;DR
Mechanism: the kernel parses `#!` itself and passes everything after the interpreter path as one argument, a calling shell takes over only when `execve(2)` fails with `ENOEXEC`, and `system(3)`, `popen(3)`, and `make` recipes always go through whatever `/bin/sh` is on that host.
Rule: write `#!/bin/sh` only for code that stays inside POSIX, and write `#!/usr/bin/env bash` (no flags) when you need bash; put options in the script body.
Trap: `/bin/sh` is dash on Debian and Ubuntu, BusyBox ash on Alpine, bash on RHEL and Fedora, and a bash 3.2.57 shim on macOS (as of 2026-11), so bash-only code in a `#!/bin/sh` script passes on one machine and dies on the next.
Portability fact: even one shell name varies by build - `set -o pipefail` works in dash 0.5.13 and later and in Debian's 0.5.12-12 patch series, fails in the macOS `/bin/dash`, and exists in BusyBox ash only when `CONFIG_ASH_BASH_COMPAT` was compiled in.
When not to use it: once a script needs nested data, concurrency with error propagation, or tests across several shells, move it to a language with types.

## Mental model

```mermaid
flowchart TD
    Exec["execve on a path"] --> Header{"First two bytes<br/>of the file?"}
    Header -- "#! (0x23 0x21)" --> Script["binfmt_script load_script<br/>interpreter path, at most ONE argument,<br/>script path appended"]
    Header -- "ELF or Mach-O" --> Native["Native loader<br/>runs the compiled image"]
    Header -- "no handler claims it" --> Noexec["execve fails with ENOEXEC"]

    Script --> Interp["Interpreter path<br/>for example /bin/sh or /usr/bin/env"]
    Interp --> Which{"What is /bin/sh<br/>on this system?"}

    Which -- "Debian, Ubuntu" --> Dash["dash<br/>Almquist lineage"]
    Which -- "Alpine" --> Busy["BusyBox ash<br/>extras set at build time"]
    Which -- "RHEL, Fedora" --> BashPosix["bash in POSIX mode<br/>when started as sh"]
    Which -- "macOS" --> Mac["/bin/sh executable<br/>re-execs per /private/var/select/sh"]
    Which -- "OpenBSD" --> Ksh["ksh in disguise"]

    Noexec --> Fallback["The CALLING shell catches ENOEXEC<br/>POSIX.1-2024 XCU 2.9.1.4"]
    Fallback --> Which
```

An application calls `execve(2)` on a path, and the kernel offers the file to each registered binary format in turn.
`load_script` claims files that begin with `#!`, extracts the interpreter path and one optional argument, rewrites `argv`, and restarts the exec with the interpreter as the program.
Native images go to the ELF or Mach-O loader, and when no handler claims the file, `execve` fails with `ENOEXEC`.
At that point the kernel is finished and the calling shell decides: POSIX.1-2024 XCU 2.9.1.4 tells it to run the file with a shell, and each implementation picks a different one.
When the interpreter, or the fallback shell, resolves to `/bin/sh`, the distribution decides which concrete shell that is.

## How it works

### Seven places where a shell gets chosen
| Decision point | Who decides | Specification or source |
| :--- | :--- | :--- |
| Login shell | The account's shell field, validated against `/etc/shells` by programs such as `chsh` | shells(5): `/etc/shells` lists "pathnames of valid login shells" |
| Interactive terminal | The login shell, or the terminal program's setting | Debian wiki: bash is the default interactive shell for UID 1000 and above; Apple: zsh is the default login and interactive shell since macOS 10.15 |
| `#!` line | The kernel | `fs/binfmt_script.c` `load_script` |
| No `#!` line | The calling shell, after `ENOEXEC` | POSIX.1-2024 XCU 2.9.1.4 |
| `system()` and `popen()` | The C library, which runs the `sh` utility | POSIX.1-2024 `system()`: `execl(<shell path>, "sh", "-c", "--", command, (char *)0)` |
| `make` recipe line | `make`, as if by `system()`; the `SHELL` environment variable does not affect the `SHELL` macro | POSIX.1-2024 `make` utility (Macros) |
| Docker `RUN`, `CMD`, `ENTRYPOINT` in shell form | The builder; default `["/bin/sh", "-c"]` on Linux, changed by `SHELL`; exec form uses no shell | Dockerfile reference |

Two of these are easy to miss.
The `make` rule means an exported `SHELL=/bin/zsh` in your login environment does not change recipes: POSIX.1-2024 says "The SHELL environment variable shall not affect the value of the SHELL macro", while the effect of setting the `SHELL` macro in a makefile beyond replacing its value is implementation-defined.
The `system()` rule means Python's `os.system`, Node's `child_process.exec`, and every `sh -c` in a build tool inherit the host's `/bin/sh` and its quirks.

### Kernel script execution and the shebang
`execve(2)` hands each binary format handler a `linux_binprm` whose `buf` holds the first `BINPRM_BUF_SIZE` bytes of the file; that constant is 256 (`include/uapi/linux/binfmts.h`, as of 2026-11).
`load_script` in `fs/binfmt_script.c` returns `-ENOEXEC` unless the first two bytes are `#!`, which lets the next handler or the caller's fallback proceed.
It finds the end of the line (the first newline in the buffer, else the end of the buffer), skips blanks after `#!`, takes the interpreter path up to the next blank or NUL, and treats the text after the following blanks, up to the end of the line with trailing blanks trimmed, as one optional argument.
The source comment states the truncation rule: the kernel will not exec a truncated interpreter path (`-ENOEXEC` when the buffer ends before a blank or NUL follows the path), but truncating the arguments is accepted because the interpreter can re-read the script.
The execve(2) manual page gives the user-visible limit: 127 characters after `#!` before Linux 5.1 and 255 since.

The kernel does no shell-style tokenization.
`#!/usr/bin/env bash -e` runs `/usr/bin/env` with `argv[1]` equal to the single string `bash -e`, and GNU `env` fails with `env: 'bash -e': No such file or directory` and status 127; coreutils 9.7 in the Debian 13 image adds a second line, `env: use -[v]S to pass options in shebang lines` (measured in the shell matrix, as of 2026-11).
GNU coreutils added `env -S` (`--split-string`) in release 8.30 (2018-07-01, coreutils `NEWS`: "to pass multiple arguments in scripts (shebang lines)"), so `#!/usr/bin/env -S bash -e` works wherever such an `env` exists; the `/usr/bin/env` on the macOS 27.3 host also accepts `-S` (measured: `env -S 'echo a b'` printed `a b`).
The execve(2) page records that other kernels differ: some terminate the optional argument at the first blank, some split it into several arguments.
Lab test 7 asserts the split: a shebang with `-x  y   z` reaches the interpreter as three arguments on the macOS host and as one string with its inner blanks intact on Linux (the Linux case measured by hand with the lab's `argv-dump.c` on a Linux 7.2 kernel in the Debian 13 image, as of 2026-11).

`load_script` rewrites the argument vector as `interpreter [optional-arg] script-path original-arguments`, discarding the caller's `argv[0]` (`remove_arg_zero`; the manual page adds that there is no way to recover it).
It returns `-ENOENT` if the script path would be unreadable after the exec (typically a `/dev/fd/N` path on a close-on-exec descriptor), then opens the interpreter with `open_exec` and returns it in `bprm->interpreter`.
`exec_binprm` in `fs/exec.c` swaps the interpreter in and loops back into `search_binary_handler`.
That loop is the recursion limit: `for (depth = 0;; depth++) { if (depth > 5) return -ELOOP; ... }`, commented "This allows 5 levels of binfmt rewrites before failing hard".
Counting through the loop resolves the apparent mismatch with execve(2), which says "a limit of four recursions": depth 0 handles the original script, each script interpreter costs one more iteration, and depth 5 is the last that may still be handled, so the original script plus four script-interpreters (five scripts) end in a binary, and a sixth script gets `ELOOP`.
Lab test 9 asserts exactly that on Linux, and asserts that Darwin refuses the second script outright with `ENOEXEC` (measured on macOS 27.3).
The suite's Linux arm was not executed on this revision, but the same chain built by hand with the lab's helpers on a Linux 7.2 kernel ran five scripts and failed the sixth with `ELOOP` (as of 2026-11).

If no handler returns anything but `-ENOEXEC`, `search_binary_handler` returns `-ENOEXEC`, and that is the error the caller sees.
Linux ignores the set-user-ID and set-group-ID bits of a script (execve(2)): credentials are computed from `bprm->file`, and by then `exec_binprm` has replaced the script with its interpreter.
A missing interpreter surfaces as `ENOENT` on the script path, not on the interpreter, which is why containers report `exec /entrypoint.sh: no such file or directory` for a script that exists (lab test 8).

### The ENOEXEC fallback
POSIX.1-2024 XCU 2.9.1.4 (Command Search and Execution) says that if `execl()` fails with `ENOEXEC`, the shell shall run a command equivalent to a shell invoked with the pathname as its first operand, with `$0` possibly set to the command name.
It allows a heuristic check that bypasses the fallback for files that cannot be scripts, in which case the shell writes an error and the command fails with status 126; the normative note suggests "locating a NUL byte prior to a newline byte within a fixed-length prefix".
What "a shell" means is left open, and every implementation answers differently (sources as fetched 2026-11):

| Shell | Mechanism | Binary-file guard |
| :--- | :--- | :--- |
| bash 5.3 | `shell_execve` in `execute_cmd.c` samples `HASH_BANG_BUFSIZ` (128) bytes, then calls `reset_parser`, `initialize_subshell`, builds `args[0] = shell_name`, and longjmps to `subshell_top_level`: the forked child interprets the file in place, with no second `execve`, and stays bash even when started as `sh` | `check_binary_file` on the sample; message `cannot execute binary file`, status 126 |
| dash 0.5.12 | `tryexec` in `src/exec.c`: if `execve` fails with `ENOEXEC` and `cmd != path_bshell`, it rebuilds `argv` as `/bin/sh cmd ...` and repeats, so the script runs under whatever `/bin/sh` is | None upstream; Debian patch 0007 adds `file_is_binary`, which reads at most 128 bytes and rejects the file if a control byte (0 to 8, 16 to 31 except ESC, or DEL) appears before the first newline |
| BusyBox ash 1.37 | `tryexec` in `shell/ash.c`: on `ENOEXEC` it sets `cmd = bb_busybox_exec_path` and retries; the source comment quotes the POSIX rule and says to "just call ourselves" instead of the user's shell or `/bin/sh`; Debian's build sets no `BB_ASH_VERSION`, so the lab identifies the re-executed shell there by `/proc/$$/exe` (`/usr/bin/busybox`, shell matrix) | None found in `tryexec` |
| zsh 5.9 | `zexecve` in `Src/exec.c`: on `ENOEXEC` or `ENOENT` it reads `POUNDBANGLIMIT` (128) bytes; for a `#!` line it runs the interpreter itself; for no `#!` it applies a binary check (the file is binary when the sample holds a NUL and no newline-terminated line containing a lowercase letter, `$`, or a backtick comes before that NUL; the source comment says "This is consistent with FreeBSD sh") and then calls `execve("/bin/sh", ...)` with a hard-coded path | The NUL check; "bad interpreter" and `_exit(126)` for a shebang line that cannot be handled |
| mksh | `scriptexec` in `exec.c`: in full builds (not `MKSH_SMALL`) it reads the file itself and handles a `#!` line; otherwise it runs the shell named by the `EXECSHELL` variable if set (searched in `PATH`), else `MKSH_DEFAULT_EXECSHELL`, which `Build.sh` documents as `"/bin/sh" (do not change)` | Compares the first octets with known magic numbers (ELF, `MZ`, gzip, xz, and others) and fails with 126 |
| posh 0.14.1 | Same `EXECSHELL` mechanism; `sh.h` defaults `EXECSHELL` to `"/bin/sh"` (outside OS/2 and DOS) | Not examined |
| yash | `exec_fall_back_on_sh` in `exec.c`: re-executes itself as `sh - file ...` through `/proc/self/exe` (or `/proc/curproc/file` and similar), or `_PATH_BSHELL` where no such path exists (one of these is chosen at build time), and if that `execve` fails, `sh` on `PATH`; Alpine's yash 2.58.1 binary does not contain `/proc/self/exe` and runs `/bin/sh - file` (BusyBox there, measured in the shell matrix) | Not examined |
| ksh93u+m | `path.c`: on `ENOEXEC` it forks (when spawning) and runs the file with `exscript` in the child, with a reinitialized copy of itself | Not examined |

Two consequences matter in practice.
A shebang-less script may run under bash when launched from bash and under dash when launched from dash, so one file can hit a bashism on one launcher and not on another.
`EXECSHELL` in the environment redirects mksh and posh, and zsh and mksh both parse the `#!` line themselves after a failed `execve`; zsh does so on `ENOENT` as well, to search `PATH` for an interpreter given without a slash.
The lab asserts these choices through an identity tag that the shebang-less script prints, using `/bin/sh` as the oracle for the shells documented to re-exec it (test 6).

### The system shell interface
POSIX.1-2024 specifies that `system()` and `popen()` behave as if a child ran `execl(<shell path>, "sh", "-c", "--", command, (char *)0)`, where the path is "an unspecified pathname for the sh utility".
glibc's `sysdeps/posix/system.c` defines `SHELL_PATH` as `"/bin/sh"` and passes `sh`, `-c`, `--`, then the line to `posix_spawn`.
musl's `src/process/system.c` also uses `posix_spawn(&pid, "/bin/sh", ...)` but passes `"sh", "-c", cmd` without the `--`, a one-argument difference between two libc implementations of the same call (both as of 2026-11).
Everything that funnels through these functions runs under the host's `/bin/sh`.
Docker documents the same for container builds: the shell form of `RUN`, `CMD`, and `ENTRYPOINT` uses `["/bin/sh", "-c"]` on Linux unless a `SHELL` instruction overrides it, and the exec form, a JSON array, invokes no shell at all, so shell variables are not expanded in it.

### What `/bin/sh` is, per system
1. **Debian and Ubuntu:**
   `/bin/sh` is dash (the Debian 13 image in the lab matrix has dash 0.5.12).
   Debian Policy 10.4 (Scripts) lets a script assume that `/bin/sh` implements the POSIX.1-2017 Shell Command Language plus a short list of extras: `echo -n` must not print a newline, `test` supports `-a` and `-o`, `local` works (including `local a b c=delta d`), `kill -signal` and `trap` accept the XSI numeric signals, and `trap` accepts 13.
   Anything else requires naming the shell in the first line and depending on its package, and the policy points at `checkbashisms` and at running the script under `posh` to find violations.
   The Debian wiki "Shell" page calls dash a fast shell compliant with Policy 10.4 and the Single UNIX Specification, says the non-interactive default is `/bin/sh` as a symbolic link, and lists `busybox` as used in the initrd and the installer.
   The same page says bash was the non-interactive default up to and including Lenny, dash has been the `/bin/sh` target since Squeeze, and selecting bash with `dpkg-reconfigure dash` is no longer supported as of Bookworm.
2. **RHEL, CentOS, Fedora, Rocky:**
   `/bin/sh` is bash (the Fedora packaging guidelines add that `/bin/sh` and `/usr/bin/sh` are the same file under the merged-`/usr` layout).
   The bash manual says that invoked as `sh` bash "tries to mimic the startup behavior of historical versions of sh as closely as possible" and enters POSIX mode after reading its startup files (bash(1) manual page, bash 5.3.15, "Invocation").
   POSIX mode changes selected behaviors but keeps extensions such as arrays and `[[ ... ]]`; the macOS bash 3.2.57 started as `sh` reports `posix on` and still accepts both (measured, lab tests 2 and 3).
3. **Alpine and other BusyBox systems:**
   `/bin/sh` is the BusyBox multi-call binary running its ash applet (Alpine 3.22 has ash 1.37.0 in the lab matrix), and there is no bash unless installed.
   BusyBox `shell/ash.c` gates `[[` (`BASH_TEST2`, which also needs the test applet), `set -o pipefail` (`BASH_PIPEFAIL`), and the `EPOCHSECONDS`-style variables (`BASH_EPOCH_VARS`) on `ENABLE_ASH_BASH_COMPAT`, whose Kconfig default is `y`.
   No configuration gives ash indexed arrays (lab test 2 asserts a syntax error).
4. **macOS:**
   zsh is the default login and interactive shell for new accounts since macOS 10.15 (Apple support document), and bash was the default through 10.14.
   `/bin/sh` is a separate 166,576-byte executable; its manual page says it "is implemented by re-execing as either bash, dash, or zsh as determined by the symbolic link located at /private/var/select/sh", which on this host points at `/bin/bash`, version 3.2.57 (measured, as of 2026-11).
   `/bin/dash` and `/bin/ksh` also ship, and `/bin/dash` rejects `set -o pipefail` with status 2 (measured).
   Bash 3.2.57 lacks `declare -A`, `mapfile`, `globstar`, and `$EPOCHSECONDS` (all four measured on the host).
   [[Bash-3-2-on-macOS]] covers working within that version.
5. **BSDs:**
   The FreeBSD 14.0 release notes say the default shell for root is now `sh(1)`.
   OpenBSD's `sh(1)` page says `sh` is "ksh in disguise".
   NetBSD's `sh(1)` says it "is the standard command interpreter for the system" and "a re-implementation and extension of the Bourne shell" that is "not a Korn shell clone".
6. **Commercial Unix:**
   No vendor documentation was fetched for this revision, so no claim about the `/bin/sh` of Solaris, illumos, or AIX is made here; [[ksh93-Features]] covers the Korn family.
7. **Windows:**
   PowerShell, `cmd.exe`, Git Bash on MSYS2, and WSL2 each answer differently; [[Windows-Shells-WSL-MSYS2-and-Cygwin]] and [[PowerShell-Pipelines]] cover them.
8. **Post-POSIX shells:**
   [[Fish]], [[Nushell]], [[Oils-and-YSH]], and [[Elvish]] leave POSIX syntax behind to varying degrees and are never a `/bin/sh` target.

### Build-time variation inside one shell name
dash upstream released 0.5.12 on 2022-12-11 and 0.5.13 on 2025-09-21, and the git log shows `jobs: Implement pipefail option` (Chris Novakovic) on 2024-04-05 and `parser: Add dollar single quote` on 2024-06-22, both between those releases; it continued with 0.5.13.1 through 0.5.13.6 (2026-11-11), several of them fixing `$'...'` handling (as of 2026-11-29).
Debian's `0.5.12-12` is therefore not upstream 0.5.12: its patch series includes `0021 jobs: Implement pipefail option` and `0022 builtin: Align test -nt and -ot with POSIX.1-2024`, while `$'...'` is absent (measured in the shell matrix).
BusyBox is a Kconfig product, so "BusyBox ash" names a family of binaries whose `[[`, `pipefail`, and epoch variables appear or vanish together.
Bash 3.2.57 and bash 5.3 share a name and differ by a decade of features.
The practical rule is to probe for the feature you need instead of keying on the shell's name or version, which is what `landscape-probe.sh` does.

## Numbers and limits

| Metric / parameter | Value | System / shell | Source / verification |
| :--- | :--- | :--- | :--- |
| `BINPRM_BUF_SIZE` | 256 bytes | Linux | `include/uapi/linux/binfmts.h`, master as of 2026-11 |
| Shebang text after `#!` | 255 characters | Linux 5.1 and later | execve(2) manual page |
| Shebang text after `#!` | 127 characters | Linux before 5.1 | execve(2) manual page |
| Shebang optional argument | Rest of line as one argument | Linux | `load_script`; lab test 7 |
| Shebang optional argument | Split on blanks | macOS (Darwin) | Lab test 7, measured on the macOS 27.3 host |
| Script-interpreter chain | Five scripts, then `ELOOP` | Linux | `exec_binprm` `depth > 5`; execve(2) "four recursions"; lab test 9 (suite arm not executed; measured by hand on Linux 7.2) |
| Script as interpreter | `ENOEXEC` for the second script | macOS 27.3 | Lab test 9, measured |
| Script sample for binary check | 128 bytes | bash 5.3 (`HASH_BANG_BUFSIZ`), zsh 5.9 (`POUNDBANGLIMIT`) | `execute_cmd.c`, `Src/exec.c` |
| `env -S` | Since coreutils 8.30 (2018-07-01) | GNU coreutils | `NEWS`; macOS `env -S` measured |
| dash release dates | 0.5.12 on 2022-12-11, 0.5.13 on 2025-09-21, 0.5.13.6 on 2026-11-11 | upstream | git log, as of 2026-11-29 |
| Signal exit status | Greater than 128, value implementation-defined, may exceed 255 | POSIX | XCU 2.8.2 |
| Signal exit status | 128 + N | bash, dash, zsh, BusyBox ash, mksh | Measured in the shell matrix (as of 2026-11) |
| Signal exit status | 256 + N | ksh93 | Measured in the shell matrix (as of 2026-11) |
| Signal exit status | 384 + N | yash | Measured in the shell matrix (as of 2026-11) |
| Default pipe capacity | 65,536 bytes | Linux | Measured in the shell matrix (as of 2026-11) |
| Default pipe capacity | 16,384 bytes, growing to 65,536 | macOS | Measured in the shell matrix (as of 2026-11) |
| `PIPE_BUF` | 4,096 bytes on Linux, 512 on macOS | `getconf PIPE_BUF /` | Matrix and macOS 27.3 host |
| `ARG_MAX` | 1,048,576 bytes | macOS 27.3 | `getconf ARG_MAX`, measured |
| `ARG_MAX` | One quarter of the stack limit | Linux | execve(2) manual page |
| Binary size on disk | `sh` 166,576; `bash` 1,961,872; `dash` 420,992; `zsh` 2,045,440; `ksh` 3,787,616 bytes | macOS 27.3 `/bin` | `ls -l`, measured |
| Process start, `-c :`, 300 starts | dash 1.7 to 1.8 ms, bash 2.0 to 2.1 ms, ksh 2.0 to 2.1 ms, `/bin/sh` 3.1 ms, `zsh -f` 3.2 to 3.3 ms | macOS 27.3, arm64 | Three runs each, range shown, `for` loop in `zsh -f` timed by `/usr/bin/time -p` (as of 2026-11-29) |

The start-up figures come from three runs on one idle laptop, include the loop and `fork` cost, and show only the ordering (dash fastest, the `/bin/sh` shim slower than `/bin/bash` because it re-execs); they were not measured on Linux, and no memory figures are given because none were measured.

## Portability

Cells marked with a lab test number are asserted by `landscape.bats`; the others cite a source or a measurement named in the cell.

| Shell / platform | `/bin/sh` target | Unquoted expansion splits | Indexed arrays `a=(x y)` | `[[ ... ]]` | `set -o pipefail` | `$'...'` | Shebang-less fallback runs under | Signal exit |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **POSIX.1-2024** | `sh` utility | Yes, by `IFS` (XCU 2.6.5) | Not defined | Not defined | Required (XCU 2.9.2) | Defined | "A shell", unspecified (XCU 2.9.1.4) | Greater than 128 (XCU 2.8.2) |
| **dash 0.5.12-12 (Debian 13)** | Itself on Debian | Yes (test 4) | Syntax error (test 2) | Not found, status 127 (test 3) | Yes, Debian patch 0021 (test 5) | No, literal (matrix) | `/bin/sh` (test 6) | 128 + N |
| **dash 0.5.12 upstream; macOS `/bin/dash` (Apple project `dash-16` per `what /bin/dash`; upstream version not determined)** | n/a | Yes | Syntax error | Not found | No: the macOS binary prints `Illegal option -o pipefail` (measured) | No | `/bin/sh` | 128 + N |
| **dash 0.5.13 and later** | n/a | Yes | Syntax error | Not found | Yes: upstream commit 2024-04-05 (homebrew 0.5.13.5 accepts it, measured) | Yes: upstream commit 2024-06-22 (homebrew 0.5.13.5 prints a tab, measured) | `/bin/sh` | 128 + N |
| **BusyBox ash 1.37.0** | Itself on Alpine | Yes (test 4) | Syntax error in every build (test 2) | Only with `CONFIG_ASH_BASH_COMPAT` (test 3) | Only with `CONFIG_ASH_BASH_COMPAT` (test 5) | Yes, but not `\c`, `\e`, `\E`, `\u`, `\U` (matrix) | Itself (test 6) | 128 + N |
| **bash 3.2.57 as `sh` (macOS)** | Shim on macOS | Yes (test 4) | Yes, base 0 (test 2) | Yes (test 3) | Yes (test 5) | Yes | Itself, in the forked child (test 6) | 128 + N |
| **bash 5.x** | `sh` on RHEL, Fedora | Yes (test 4) | Yes, base 0 (test 2) | Yes (test 3) | Yes (test 5) | Yes | Itself, in the forked child (test 6) | 128 + N |
| **zsh 5.9, native** | n/a | No: one word (test 4) | Yes, base 1 (test 2) | Yes (test 3) | Yes (test 5) | Yes | `/bin/sh` (test 6) | 128 + N |
| **zsh 5.9, `--emulate sh`** | n/a | Yes (test 4) | Yes, base 0 because `KSH_ARRAYS` is set (test 2; Options manual) | Yes (test 3) | Yes (test 5) | Yes | `/bin/sh` (test 6) | 128 + N |
| **ksh93 (u+ 2012 and u+m 1.0.10)** | Not asserted here | Yes (test 4) | Yes, base 0 (test 2) | Yes (test 3) | Yes (test 5) | Yes | Itself, in the forked child (test 6) | 256 + N |
| **mksh** | n/a | Yes (test 4) | Yes, base 0 (test 2) | Yes (test 3) | Yes (test 5) | Yes, and reads more than two hex digits after `\x` (matrix) | `/bin/sh` unless `EXECSHELL` is set (test 6) | 128 + N |
| **yash 2.58** | n/a | Yes (test 4) | Yes, base 1 (test 2; yash manual); not in POSIX mode | Yes (test 3); not in POSIX mode | Yes (test 5) | Yes, but no `\u` or `\U` (matrix) | Itself through `/proc/self/exe` in builds that chose it; `/bin/sh` in Alpine's package (test 6) | 384 + N |
| **posh 0.14.1** | n/a | Yes (test 4) | Syntax error (test 2) | Not found (test 3) | No (test 5) | No, literal (matrix) | `/bin/sh` unless `EXECSHELL` is set (test 6) | 128 + N |

Utility implementations (GNU, BSD and macOS, BusyBox, uutils) do not vary with the shell, and the only utility in this note's launch path is `env`: GNU `env -S` since coreutils 8.30, and macOS `env -S` measured; BusyBox and uutils `env` were not examined.
The lab runs only builtins and its own compiled helpers.

## Worked example

The suite in [lab](../labs/06-shell-landscape-what-runs-where/) asserts shell identity, array syntax and index base, `[[ ... ]]`, word splitting, `pipefail`, the shebang-less fallback interpreter, shebang argument handling, the `ENOEXEC` and `ENOENT` results of a bare `execv`, and the interpreter-chain limit.

`labs/06-shell-landscape-what-runs-where/landscape-probe.sh`:

```sh
#!/bin/sh
# landscape-probe.sh: probe shell runtime features and identity across the landscape.
# Usage: landscape-probe.sh <mode> [argument...]

set -e

mode=${1:-identify}

case "$mode" in
  identify)
    # Detect the shell family running this script.
    if [ -n "${BASH_VERSION-}" ]; then
      family="bash"
    elif [ -n "${ZSH_VERSION-}" ]; then
      emulation=$(emulate 2>/dev/null) || emulation=
      if [ "$emulation" = "sh" ]; then
        family="zsh-sh"
      else
        family="zsh"
      fi
    elif [ -n "${YASH_VERSION-}" ]; then
      family="yash"
    elif [ -n "${BB_ASH_VERSION-}" ]; then
      family="busybox"
    elif [ -n "${POSH_VERSION-}" ]; then
      family="posh"
    elif [ -n "${KSH_VERSION-}" ]; then
      case "$KSH_VERSION" in
        *MIRBSD*) family="mksh" ;;
        *93*) family="ksh93" ;;
        *) family="ksh" ;;
      esac
    else
      # Differentiate dash from busybox on systems where variables are not set
      real=$(readlink -f "/proc/$$/exe" 2>/dev/null || true)
      case "$real" in
        *busybox*) family="busybox" ;;
        *) family="dash" ;;
      esac
    fi
    printf 'family: %s\n' "$family"
    ;;
  check-array)
    # Array syntax is parsed inside eval in a command substitution, so a parse error ends
    # only that subshell. The index base is computed from where "beta" sits (indices 1 and
    # 2 only, because index 0 is not valid in every shell that has arrays).
    # shellcheck disable=SC2016 # the expansions belong to the eval string
    if base=$(eval 'arr=(alpha beta)
      if [ "${arr[1]}" = beta ]; then
        echo 0
      elif [ "${arr[2]}" = beta ]; then
        echo 1
      else
        exit 3
      fi' 2>/dev/null); then
      printf 'array: supported base=%s\n' "$base"
    else
      printf 'array: unsupported\n'
      exit 1
    fi
    ;;
  check-dbracket)
    # Both a true and a false test, so a shell that merely accepts the syntax cannot pass; && inside
    # the brackets and an unquoted empty operand need the keyword, so an external [[ command (BusyBox
    # installs one on Alpine, where dash would otherwise find it on PATH) cannot pass either.
    if (eval 'empty=; [[ "alpha" = "alpha" && -z $empty ]] && ! [[ "alpha" = "beta" ]]') 2>/dev/null; then
      printf 'dbracket: supported\n'
    else
      printf 'dbracket: unsupported\n'
      exit 1
    fi
    ;;
  check-wordsplit)
    # Test unquoted parameter expansion field splitting
    words="first second"
    # shellcheck disable=SC2086,SC2248 # intentional unquoted expansion to verify field splitting
    set -- $words
    printf 'wordsplit: %d\n' "$#"
    ;;
  check-pipefail)
    # Supported means the option is accepted and a failing first stage changes the status.
    # The subshell contains the exit that a rejected "set -o" causes in POSIX shells.
    # set +e first: mksh R59 applies errexit inside eval even in an if condition, so the failing
    # pipeline would end the subshell before its status is tested (measured in both matrix images).
    if (
      set +e
      eval 'set -o pipefail; false | true; [ "$?" -ne 0 ]'
    ) 2>/dev/null; then
      printf 'pipefail: supported\n'
    else
      printf 'pipefail: unsupported\n'
      exit 1
    fi
    ;;
  check-enoexec)
    # Test direct execution of a file lacking a shebang
    target=${2:-}
    if [ -z "$target" ] || [ ! -x "$target" ]; then
      printf 'target not executable: %s\n' "$target" >&2
      exit 1
    fi
    shift 2
    "$target" "$@"
    ;;
  *)
    printf 'unknown mode: %s\n' "$mode" >&2
    exit 1
    ;;
esac
```

`labs/06-shell-landscape-what-runs-where/argv-dump.c`:

```c
/* argv-dump.c: print argc and every argument, one per line, to show how a shebang line was split. */
#include <stdio.h>

int main(int argc, char **argv) {
  int i;

  printf("argc=%d\n", argc);
  for (i = 0; i < argc; i++) {
    printf("argv[%d]=%s\n", i, argv[i]);
  }
  return 0;
}
```

`labs/06-shell-landscape-what-runs-where/try-exec.c`:

```c
/* try-exec.c: call execv(2) directly and name the errno, so the kernel's verdict is visible without a shell's own error mapping. */
#include <errno.h>
#include <stdio.h>
#include <unistd.h>

int main(int argc, char **argv) {
  const char *name;

  if (argc < 2) {
    fprintf(stderr, "usage: try-exec PATH [ARG...]\n");
    return 2;
  }
  execv(argv[1], argv + 1);
  switch (errno) {
  case ENOEXEC:
    name = "ENOEXEC";
    break;
  case ELOOP:
    name = "ELOOP";
    break;
  case ENOENT:
    name = "ENOENT";
    break;
  case EACCES:
    name = "EACCES";
    break;
  case EPERM:
    name = "EPERM";
    break;
  default:
    name = "other";
    break;
  }
  printf("execv failed: %s\n", name);
  return 99;
}
```

`labs/06-shell-landscape-what-runs-where/landscape.bats`:

```bats
#!/usr/bin/env bats

setup() {
  load ../lib/lab
  PROBE="$BATS_TEST_DIRNAME/landscape-probe.sh"
}

@test "probe identify reports the detected shell family" {
  run_lab "$PROBE" identify
  [ "$status" -eq 0 ]
  expected=$(lab_shell_family)
  case "$expected" in
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash)
      [ "$output" = "family: $expected" ]
      ;;
    *)
      false
      ;;
  esac
}

@test "indexed array assignment: support and index base conform to shell family" {
  run_lab "$PROBE" check-array
  case $(lab_shell_family) in
    bash | zsh-sh | ksh93 | mksh)
      # zsh --emulate sh sets KSH_ARRAYS, which numbers elements from zero.
      [ "$status" -eq 0 ]
      [ "$output" = "array: supported base=0" ]
      ;;
    zsh | yash)
      # Native zsh and yash number array elements from one, like positional parameters.
      [ "$status" -eq 0 ]
      [ "$output" = "array: supported base=1" ]
      ;;
    dash | posh | busybox)
      [ "$status" -eq 1 ]
      [ "$output" = "array: unsupported" ]
      ;;
    *)
      false
      ;;
  esac
}

@test "double bracket conditional keyword support" {
  run_lab "$PROBE" check-dbracket
  probe_status=$status
  probe_output=$output
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash)
      [ "$probe_status" -eq 0 ]
      [ "$probe_output" = "dbracket: supported" ]
      ;;
    dash | posh)
      [ "$probe_status" -eq 1 ]
      [ "$probe_output" = "dbracket: unsupported" ]
      ;;
    busybox)
      # BusyBox compiles "[[" and "set -o pipefail" in under the same option,
      # CONFIG_ASH_BASH_COMPAT, so the two must agree in any one build.
      run_lab_c '(set -o pipefail) 2>/dev/null'
      if [ "$status" -eq 0 ]; then
        [ "$probe_status" -eq 0 ]
        [ "$probe_output" = "dbracket: supported" ]
      else
        [ "$probe_status" -eq 1 ]
        [ "$probe_output" = "dbracket: unsupported" ]
      fi
      ;;
    *)
      false
      ;;
  esac
}

@test "unquoted expansion field splitting respects POSIX vs native zsh" {
  run_lab "$PROBE" check-wordsplit
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    zsh)
      [ "$output" = "wordsplit: 1" ]
      ;;
    bash | zsh-sh | dash | posh | busybox | ksh93 | mksh | yash)
      [ "$output" = "wordsplit: 2" ]
      ;;
    *)
      false
      ;;
  esac
}

@test "pipefail option availability across shells" {
  run_lab "$PROBE" check-pipefail
  probe_status=$status
  probe_output=$output
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | ksh93 | mksh | yash)
      [ "$probe_status" -eq 0 ]
      [ "$probe_output" = "pipefail: supported" ]
      ;;
    posh)
      [ "$probe_status" -eq 1 ]
      [ "$probe_output" = "pipefail: unsupported" ]
      ;;
    dash | busybox)
      # Build dependent: dash gained pipefail upstream after 0.5.12 (Debian backports it),
      # and BusyBox ash has it only with CONFIG_ASH_BASH_COMPAT. So the probe must agree
      # with whether the shell accepts the option at all, and an accepted option must work.
      run_lab_c '(set -o pipefail) 2>/dev/null'
      if [ "$status" -eq 0 ]; then
        [ "$probe_status" -eq 0 ]
        [ "$probe_output" = "pipefail: supported" ]
      else
        [ "$probe_status" -eq 1 ]
        [ "$probe_output" = "pipefail: unsupported" ]
      fi
      ;;
    *)
      false
      ;;
  esac
}

@test "script without shebang: ENOEXEC fallback runs under the interpreter the family documents" {
  # mksh and posh honor EXECSHELL when it is set, so the test must not inherit one.
  unset EXECSHELL
  # shellcheck disable=SC2016 # the expansions belong to the generated script and to /bin/sh
  tag='${BASH_VERSION+bash}${ZSH_VERSION+zsh}${KSH_VERSION+ksh}${YASH_VERSION+yash}${BB_ASH_VERSION+busybox}${POSH_VERSION+posh}'
  # The identity of /bin/sh is the oracle for shells that re-exec it.
  sh_tag=$(/bin/sh -c "printf '%s' \"$tag\"")
  noshebang="$BATS_TEST_TMPDIR/noshebang.sh"
  # shellcheck disable=SC2016 # expressions inside single quotes belong to the generated script
  printf 'printf "enoexec_ran: %%s\\n" "$1"\nprintf "interp: %%s\\n" "%s"\nprintf "exe: %%s\\n" "$(readlink /proc/$$/exe 2>/dev/null)"\n' "$tag" >"$noshebang"
  chmod +x "$noshebang"
  lab_shell_words
  # shellcheck disable=SC2016 # the expansion belongs to the shell under test
  bb_version=$("${LAB_SHELL_WORDS[@]}" -c 'printf "%s" "${BB_ASH_VERSION-}"' 2>/dev/null) || bb_version=
  run_lab "$PROBE" check-enoexec "$noshebang" "verified-payload"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "enoexec_ran: verified-payload" ]
  case $(lab_shell_family) in
    bash)
      # bash-5.3 execute_cmd.c shell_execve: the forked child interprets the file itself.
      expect=bash
      ;;
    busybox)
      # busybox-1.37.0 ash.c tryexec: re-executes itself, never /bin/sh.
      if [ -n "$bb_version" ]; then
        expect=busybox
      else
        # Debian's build sets no BB_ASH_VERSION, so the re-executed shell is identified by its executable.
        expect=
        [[ ${lines[2]} == "exe: "*/busybox ]]
      fi
      ;;
    ksh93)
      # ksh93 path.c: the forked child runs exscript in-process.
      expect=ksh
      ;;
    yash)
      # yash exec.c exec_fall_back_on_sh: itself through /proc/self/exe when the build chose that path,
      # else the system sh; Alpine's 2.58.1 binary does not contain the path and runs /bin/sh.
      yash_bin=$(command -v "${LAB_SHELL_WORDS[0]}")
      if [ -e /proc/self/exe ] && grep -q /proc/self/exe "$yash_bin"; then
        expect=yash
      else
        expect=$sh_tag
      fi
      ;;
    dash | zsh | zsh-sh | posh | mksh)
      # dash exec.c tryexec, zsh exec.c zexecve, posh and mksh scriptexec: the system shell.
      expect=$sh_tag
      ;;
    *)
      false
      ;;
  esac
  [ "${lines[1]}" = "interp: $expect" ]
}

@test "shebang line: Linux passes the rest of the line as one argument, Darwin splits it on blanks" {
  helper="$BATS_TEST_TMPDIR/argv-dump"
  "${CC:-cc}" -o "$helper" "$BATS_TEST_DIRNAME/argv-dump.c"
  script="$BATS_TEST_TMPDIR/shebang.sh"
  printf '#!%s -x  y   z\nexit 0\n' "$helper" >"$script"
  chmod +x "$script"
  # shellcheck disable=SC2016 # "$1" must expand in the shell under test, not here
  run_lab_c '"$1" extra' lab "$script"
  [ "$status" -eq 0 ]
  case $(uname -s) in
    Linux)
      # argv: interpreter, one string "-x  y   z" (inner blanks kept), script, extra.
      expected=$(printf 'argc=4\nargv[0]=%s\nargv[1]=-x  y   z\nargv[2]=%s\nargv[3]=extra' "$helper" "$script")
      ;;
    Darwin)
      # argv: interpreter, "-x", "y", "z", script, extra.
      expected=$(printf 'argc=6\nargv[0]=%s\nargv[1]=-x\nargv[2]=y\nargv[3]=z\nargv[4]=%s\nargv[5]=extra' "$helper" "$script")
      ;;
    *)
      false
      ;;
  esac
  [ "$output" = "$expected" ]
}

# make_chain COUNT: write COUNT scripts s1..sCOUNT in the test directory, where s1 names the
# compiled argv-dump as its interpreter and s(k) names s(k-1); prints the path of the last one.
make_chain() {
  local prev=$1 i=1 dir=$BATS_TEST_TMPDIR
  while [ "$i" -le "$2" ]; do
    printf '#!%s\n' "$prev" >"$dir/s$i"
    chmod +x "$dir/s$i"
    prev=$dir/s$i
    i=$((i + 1))
  done
  printf '%s' "$prev"
}

@test "execve reports ENOEXEC for a file without a shebang, and ENOENT for a missing interpreter" {
  tryexec="$BATS_TEST_TMPDIR/try-exec"
  "${CC:-cc}" -o "$tryexec" "$BATS_TEST_DIRNAME/try-exec.c"
  printf 'echo not-run\n' >"$BATS_TEST_TMPDIR/noshebang"
  chmod +x "$BATS_TEST_TMPDIR/noshebang"
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c '"$1" "$2"' lab "$tryexec" "$BATS_TEST_TMPDIR/noshebang"
  [ "$status" -eq 99 ]
  [ "$output" = "execv failed: ENOEXEC" ]
  printf '#!%s/no-such-interpreter\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/nointerp"
  chmod +x "$BATS_TEST_TMPDIR/nointerp"
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c '"$1" "$2"' lab "$tryexec" "$BATS_TEST_TMPDIR/nointerp"
  [ "$status" -eq 99 ]
  [ "$output" = "execv failed: ENOENT" ]
}

@test "interpreter chain: Linux allows five scripts then ELOOP, Darwin refuses a script as interpreter" {
  tryexec="$BATS_TEST_TMPDIR/try-exec"
  dump="$BATS_TEST_TMPDIR/argv-dump"
  "${CC:-cc}" -o "$tryexec" "$BATS_TEST_DIRNAME/try-exec.c"
  "${CC:-cc}" -o "$dump" "$BATS_TEST_DIRNAME/argv-dump.c"
  one=$(make_chain "$dump" 1)
  # shellcheck disable=SC2016 # expand the variables in the shell under test
  run_lab_c '"$1" "$2"' lab "$tryexec" "$one"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "argv[0]=$dump" ]
  case $(uname -s) in
    Linux)
      # fs/exec.c exec_binprm allows depth 0..5, so the original script plus four script
      # interpreters (execve(2): "four recursions") run, and a sixth script fails with ELOOP.
      five=$(make_chain "$dump" 5)
      # shellcheck disable=SC2016 # expand the variables in the shell under test
      run_lab_c '"$1" "$2"' lab "$tryexec" "$five"
      [ "$status" -eq 0 ]
      [ "${lines[1]}" = "argv[0]=$dump" ]
      six=$(make_chain "$dump" 6)
      # shellcheck disable=SC2016 # expand the variables in the shell under test
      run_lab_c '"$1" "$2"' lab "$tryexec" "$six"
      [ "$status" -eq 99 ]
      [ "$output" = "execv failed: ELOOP" ]
      ;;
    Darwin)
      # Measured on macOS 27.3: a script whose interpreter is itself a script fails with ENOEXEC.
      two=$(make_chain "$dump" 2)
      # shellcheck disable=SC2016 # expand the variables in the shell under test
      run_lab_c '"$1" "$2"' lab "$tryexec" "$two"
      [ "$status" -eq 99 ]
      [ "$output" = "execv failed: ENOEXEC" ]
      ;;
    *)
      false
      ;;
  esac
}
```

Running the lab once under the macOS system bash 3.2.57 (`LAB_SHELL=/bin/bash`, `CC=/usr/bin/cc`) printed:

```text
1..9
ok 1 probe identify reports the detected shell family
ok 2 indexed array assignment: support and index base conform to shell family
ok 3 double bracket conditional keyword support
ok 4 unquoted expansion field splitting respects POSIX vs native zsh
ok 5 pipefail option availability across shells
ok 6 script without shebang: ENOEXEC fallback runs under the interpreter the family documents
ok 7 shebang line: Linux passes the rest of the line as one argument, Darwin splits it on blanks
ok 8 execve reports ENOEXEC for a file without a shebang, and ENOENT for a missing interpreter
ok 9 interpreter chain: Linux allows five scripts then ELOOP, Darwin refuses a script as interpreter
```

That run was on the macOS 27.3 arm64 host on 2026-11-29; no Linux, BusyBox, mksh, yash, or posh shell was run for this revision, so the per-family arms for those shells and the Linux arms of tests 7 and 9 follow the cited sources and await the shell matrix; the kernel behavior behind the Linux arms (one-string shebang argument, five scripts then `ELOOP`) was reproduced by hand with the lab's two C helpers in the Debian 13 image.
Earlier hand runs of the probe modes (not the suite) gave `array: unsupported`, `dbracket: unsupported`, and `pipefail: unsupported` for the macOS `/bin/dash`; the same modes with `pipefail: supported` for homebrew dash 0.5.13.5; and `array: supported base=0`, `dbracket: supported`, `pipefail: supported` for `/bin/ksh` and for `zsh --emulate sh`.

## Pitfalls

> [!warning] The shebang multi-argument trap
> **Trigger:** A shebang such as `#!/usr/bin/env bash -e` or `#!/bin/sh -eu -x` written on macOS.
> **Symptom:** On Linux the script fails at once with `env: 'bash -e': No such file or directory` (recent GNU coreutils add `env: use -[v]S to pass options in shebang lines`) and status 127, because the whole rest of the line is one argument (`fs/binfmt_script.c`, execve(2)).
> macOS splits the line on blanks, so the same script worked on the developer machine (lab test 7).
> **Fix:** Use `#!/usr/bin/env -S bash -e` where `env` supports `-S` (GNU coreutils 8.30 or later, macOS), or write `#!/usr/bin/env bash` and put `set -e` in the script body, which works everywhere.

> [!warning] Bashisms under a `/bin/sh` shebang
> **Trigger:** A `#!/bin/sh` script using `[[ ... ]]`, `array=(a b)`, or `source file`, tested only on macOS or RHEL where `/bin/sh` is bash.
> **Symptom:** On Debian the array line is a syntax error and `[[` fails with status 127 (`not found`); on Alpine the array line is a syntax error while `[[` may work, because BusyBox ash includes it only when built with `CONFIG_ASH_BASH_COMPAT`.
> The same script passes on one container base image and fails on the next.
> **Fix:** Declare `#!/usr/bin/env bash` when you need bash, or restrict a `/bin/sh` script to Debian Policy 10.4's POSIX-plus-extras list and gate it with `shellcheck -s sh` and `checkbashisms` in CI.

> [!warning] A dash upgrade changed the meaning of `[^0-9]`
> **Trigger:** A `case` pattern or `[ ... ]` glob in a `#!/bin/sh` script on Debian that uses `^` for negation, such as `[^0-9]`.
> **Symptom:** The Debian 12 (bookworm) release notes, section 5.2.8, say dash "has switched to treating the circumflex (`^`) as a literal character", so `[^0-9]` now means "0 to 9 and `^`" and the negated branch silently stops matching.
> **Fix:** POSIX negates a bracket expression with `!`; write `[!0-9]`.

> [!warning] `pipefail` depends on the build, not just the shell name
> **Trigger:** `set -o pipefail` in a `#!/bin/sh` script, or in a CI step run by `sh -c`, on a dash or BusyBox base.
> **Symptom:** In a dash without the option, `set` fails and a non-interactive POSIX shell exits, so the script dies on its first lines (`Illegal option -o pipefail`, status 2 on the macOS `/bin/dash`, measured); in one that has it, a pipeline failure now changes the exit status and previously green scripts turn red.
> POSIX.1-2024 requires the option (XCU 2.9.2), so this is an implementation lagging the standard: dash added it upstream on 2024-04-05, after 0.5.12, and Debian's 0.5.12-12 carries it as patch 0021.
> BusyBox ash has it only when built with `CONFIG_ASH_BASH_COMPAT`.
> **Fix:** Test the capability, not the version: `if (set -o pipefail) 2>/dev/null; then set -o pipefail; fi`, or use bash and say so in the shebang.

> [!warning] Shellshock environment function import (CVE-2014-6271)
> **Trigger:** Untrusted data reaching the environment of a bash process: Apache `mod_cgi` and `mod_cgid` headers, DHCP client options, or OpenSSH `ForceCommand`.
> **Symptom:** NVD (published 2014-09-24) records that GNU Bash through 4.3 processes trailing strings after function definitions in environment variable values, so a crafted value runs arbitrary code with the privileges of the service.
> A CGI script with `#!/bin/bash`, or one on a system whose `/bin/sh` was bash, was exposed.
> A system whose `/bin/sh` is dash was not exposed through `/bin/sh`: on the macOS host, `env 'BASH_FUNC_x%%=() { echo imported; }' /bin/dash -c x` printed `x: not found` and `export -f` is rejected as an illegal option, while the same environment under bash 3.2.57 printed `imported` (measured).
> Any `bash` invoked explicitly was still exposed.
> **Fix:** Patch bash; the fix moved exported functions into `BASH_FUNC_name%%` variables (`variables.c` defines `BASHFUNC_PREFIX` as `"BASH_FUNC_"` and `BASHFUNC_SUFFIX` as `"%%"` in bash-5.3) and stopped executing trailing text.

> [!warning] Missing `/bin/bash` on Alpine
> **Trigger:** A script starting `#!/bin/bash` in an Alpine-based image, which has no bash unless installed.
> **Symptom:** `docker run` or the pod start fails with `exec /entrypoint.sh: no such file or directory` although the script exists and is executable, because the kernel reports the missing interpreter as `ENOENT` for the script path (lab test 8 asserts `ENOENT` for a missing interpreter).
> **Fix:** Use `#!/bin/sh` with POSIX code, or add bash with `RUN apk add --no-cache bash`.

> [!warning] Native zsh does not split unquoted expansions
> **Trigger:** Running a script written for `sh` or bash under native zsh, such as `for f in $file_list; do ...; done`.
> **Symptom:** bash and dash split `$file_list` on whitespace; native zsh does not, so the loop runs once over the whole string and files are silently skipped (lab test 4).
> **Fix:** Quote and use real arrays, or put `emulate -R sh` (or `setopt SH_WORD_SPLIT`) at the top of a script that must run under zsh.
> The sibling note [[Zsh-versus-POSIX]] covers the full option set.

> [!warning] Shebang-less scripts run under different shells, and binaries can be mistaken for scripts
> **Trigger:** An executable file with no `#!` line, started from another script or by `execvp`; or a wrong-architecture binary with the execute bit set.
> **Symptom:** Called from bash it runs under bash, from dash or zsh under `/bin/sh`, from BusyBox ash under BusyBox itself, and mksh and posh obey a stray `EXECSHELL` variable (lab test 6).
> The Debian dash patch 0007 (Adam Borowski, 2017-01-24) records the incident class: dash fed ELF and PE files to the shell after `ENOEXEC`, and they "tend to make dash create a bunch of files with unprintable names, that in turn confuse some tools up to causing data loss".
> **Fix:** Always write the shebang, and do not mark non-scripts executable.

> [!warning] `system()` is not the same call in every libc
> **Trigger:** C or Python code that builds a command string and calls `system()` or `popen()`, run on glibc and on musl.
> **Symptom:** glibc passes `--` before the command line and musl does not (both source files as of 2026-11), so a command string that begins with `-` is a command under glibc and an option under musl; POSIX.1-2024 specifies the `--`.
> **Fix:** Never build the string from untrusted data (see below), and bypass the shell with `posix_spawn` or `execv` where possible.

## Security and robustness

### Attack surface of the system shell
`system(3)`, `popen(3)`, `make`, and every `sh -c` in build tools and containers run through `/bin/sh`, so the properties of that one binary apply to the whole host.
Bash exports functions through ordinary environment variables (CVE-2014-6271 above); dash does not (measured), which is a real, but narrow, reason for a small `/bin/sh`.
No line counts or memory figures are quoted because none were measured.

### Set-user-ID scripts
Linux ignores the set-user-ID and set-group-ID bits on scripts (execve(2)), and the mechanism above (credentials come from the interpreter that replaces the script) means `chmod u+s script` does not make a privileged script.
Privileged work belongs in a compiled helper that sanitizes its environment, or in `sudo` or polkit policy.

### Environment inheritance
A shell inherits `environ` from its parent, and some variables change what it does:
- `PATH`: a `.` or relative entry lets a planted `ls` or `grep` run; scripts that run privileged or from cron set `PATH` explicitly ([[Command-Search-and-PATH]]).
- `IFS`: POSIX.1-2024 XCU 2.5.3 says "The shell shall set IFS to space, tab, newline when it is invoked", yet posh 0.14.1 inherits it from the environment (measured in the matrix), so a hostile `IFS` reaches posh scripts; set `IFS` explicitly in scripts that split unquoted data ([[Field-Splitting-and-IFS]]).
- `ENV`: the `sh` utility page says the file named by `ENV` is read by interactive shells and that `ENV` "shall be ignored if the real and effective user IDs or real and effective group IDs of the process are different"; it is still arbitrary code execution if an attacker controls `ENV` for an interactive shell.
- `EXECSHELL`: mksh and posh pick the interpreter for shebang-less scripts from it (lab test 6).
- `BASH_FUNC_*%%`: imported as functions by bash and ignored by dash (measured above); see [[Environment-Variables-and-Inheritance]].

### Command-string injection
Because `system()` and `popen()` take one string for a shell to re-parse, any untrusted byte in that string is syntax, not data.
The `--` that POSIX specifies only protects against the string being parsed as shell options, not against metacharacters in it.

## The principal's view

The decision is which contract each script has with the platform, and making that contract explicit and tested.

1. **System contract (`/bin/sh`).**
   Use `#!/bin/sh` only for scripts that stay inside POSIX.1-2024 plus Debian Policy 10.4's short extras list, such as init glue, container entrypoints, and small hooks.
   Lint with `shellcheck -s sh` and `checkbashisms`, and run the test suite under at least dash and BusyBox ash, because the failures in this note are build-specific (`pipefail`, `[[`, `$'...'`, `[^...]`) and no single implementation reveals them.
   Where a post-POSIX feature is wanted, detect it (`if (set -o pipefail) 2>/dev/null`) instead of assuming it.
2. **Tooling tier (bash).**
   For CI pipelines and build scripts that want arrays, associative arrays, or process substitution, write `#!/usr/bin/env bash` and require a version; do not rely on macOS bash 3.2.57, and do not assume `/bin/sh` is bash.
   Trade-off: this ties the script to an installed bash, which Alpine and some minimal images lack.
3. **Interactive tier (zsh, fish).**
   Keep interactive configuration out of anything automated; native zsh changes word splitting and array indexing, so scripts must not run under it by accident ([[Zsh-versus-POSIX]]).
4. **Container base images.**
   A base-image change is a `/bin/sh` change; pin the base, and run the same probe suite against the real `/bin/sh` of each image so a new base cannot silently change it.
5. **When to leave the shell.**
   Move to Python, Go, or Rust when the logic needs nested data, JSON beyond a trivial `jq` filter, concurrency with error propagation, or tests and types.
   The trigger that matters is that you can no longer test it across the shells you ship on; [[Choosing-a-Shell]] gives the full rubric.

## Interview questions

> [!question] L5: What happens on Linux when you execute a file that has execute permission but no `#!` line, and which shell interprets it?
>
> > [!success]- Answer
> > No binary format handler claims the file, so `execve(2)` fails with `ENOEXEC`.
> > POSIX.1-2024 XCU 2.9.1.4 then has the calling shell run the file with a shell, optionally rejecting files that look binary with status 126.
> > Which shell is up to the caller: bash interprets the file in its forked child and stays bash, dash and zsh run `/bin/sh`, BusyBox ash and yash re-execute themselves, ksh93 interprets in the child, and mksh and posh run `/bin/sh` unless `EXECSHELL` says otherwise.
> >
> > Follow-up: Why does it matter that the answer depends on the launcher and not on the file?

> [!question] L5: Predict what happens when this script runs under `/bin/sh` on Debian, on Alpine, and on a stock macOS host:
> ```sh
> #!/bin/sh
> items=(alpha beta)
> echo "count: ${#items[@]}"
> ```
>
> > [!success]- Answer
> > Debian's `/bin/sh` is dash, which rejects the `(` after the assignment with a syntax error and exits with status 2 before running `echo`.
> > Alpine's is BusyBox ash, which has no array support in any configuration, so it also stops with a syntax error and a non-zero status.
> > On macOS `/bin/sh` is bash 3.2.57, where the script runs and prints `count: 2`, which is how the bug usually escapes notice.
> >
> > Follow-up: How would you store and iterate a list portably in POSIX `sh`?

> [!question] L5: Why does `#!/usr/bin/env bash -e` work on a Mac and fail on Linux?
>
> > [!success]- Answer
> > Linux passes everything after the interpreter path as a single argument (`fs/binfmt_script.c`), so `env` receives `bash -e` as one word and looks for a program of that name.
> > macOS splits the line on blanks, so `env` there receives `bash` and `-e` separately (lab test 7).
> > Fixes: `#!/usr/bin/env -S bash -e` where `env` supports `-S`, or `#!/usr/bin/env bash` plus `set -e` in the body.
> >
> > Follow-up: What happens to a shebang line longer than the kernel limit, for the interpreter path and for the arguments?

> [!question] L6: Debug this: a script using `set -o pipefail` under `#!/bin/sh` passes on one Debian image and aborts on a macOS laptop and an older Ubuntu: what explains it and how do you make the script safe?
>
> > [!success]- Answer
> > POSIX.1-2024 requires `pipefail`, but shipped dashes lag: upstream dash added it in a 2024-04-05 commit after 0.5.12, Debian's 0.5.12-12 package backports it as patch 0021, and the macOS `/bin/dash` measured here rejects it.
> > In a shell without the option, `set -o pipefail` fails and a non-interactive POSIX shell exits.
> > BusyBox ash has the option only when built with `CONFIG_ASH_BASH_COMPAT`.
> > Guard it with `if (set -o pipefail) 2>/dev/null; then set -o pipefail; fi`, or require bash in the shebang.
> >
> > Follow-up: What does the lab assert for dash and BusyBox, and why can it not simply say "supported"?

> [!question] L6: Predict the output of this script run with `bash`, with `dash`, and with `zsh`, and say what each result tells you about the shell:
> ```sh
> list="a b"
> n=0
> for x in $list; do n=$((n + 1)); done
> echo "$n"
> ```
>
> > [!success]- Answer
> > bash and dash print `2`, because an unquoted parameter expansion is field-split by `IFS` (POSIX.1-2024 XCU 2.6.5).
> > Native zsh prints `1`, because it does not split unquoted expansions unless `SH_WORD_SPLIT` is set; `zsh --emulate sh` prints `2` (lab test 4).
> > The difference is why a script must name its interpreter: the same text has different meaning under different shells.
> >
> > Follow-up: Which one-line change makes the loop correct in every shell?

> [!question] L6: How do native zsh and `zsh --emulate sh` differ from POSIX `sh` and bash in unquoted expansion and array indexing?
>
> > [!success]- Answer
> > Native zsh does not field-split an unquoted `$var`, so `for f in $list` runs once, and its arrays are numbered from 1.
> > `zsh --emulate sh` turns on `SH_WORD_SPLIT` and `KSH_ARRAYS` (the Options manual marks both with the K and S emulation flags), so splitting and base-0 indexing match bash.
> > The lab asserts base 1 for native zsh and base 0 for `zsh-sh`, plus 1 versus 2 words for the split test.
> >
> > Follow-up: Which other shell in the lab numbers arrays from 1, and where does its manual say so?

> [!question] L6: Why is the answer to "what is `/bin/sh`" part of your system's API, and how do you test for it?
>
> > [!success]- Answer
> > `system()`, `popen()`, `make`, container shell forms, and every shebang-less fallback resolve to it, and distributions bind it to dash, BusyBox ash, bash, or on macOS a launcher that re-execs one of three shells.
> > A test must run on the real `/bin/sh` of each deployment image and probe features (`[[`, arrays, `pipefail`, `$'...'`), not versions, because version strings do not identify the build.
> > Debian Policy 10.4 documents the contract Debian scripts may assume: POSIX.1-2017 plus `echo -n`, `test -a/-o`, `local`, and the XSI `kill` and `trap` numerics.
> >
> > Follow-up: What does your CI do when a base image bumps from dash 0.5.12 to 0.5.13?

> [!question] L7: A team will move 2,000 services from a Debian slim base to Alpine: which shell-level failure modes must you audit first?
>
> > [!success]- Answer
> > Entrypoints, healthchecks, and CI scripts with `#!/bin/bash`: Alpine has no bash by default, and the kernel reports the missing interpreter as `ENOENT` on the script, hiding the cause (lab test 8).
> > `/bin/sh` scripts relying on dash-or-bash extensions: arrays never work in BusyBox ash, while `[[`, `pipefail`, and parts of `$'...'` depend on the BusyBox build, with the escapes `\c`, `\e`, `\u` unsupported.
> > Behavior that differs by userland and not by shell: BusyBox and GNU utilities differ in options, which the shell does not hide.
> > Plan the gate as a matrix of the real `/bin/sh` of each base image, run with the same lab-style probes.
> >
> > Follow-up: How would you structure that gate so a new base image cannot silently change `/bin/sh`?

> [!question] L7: How does the Linux kernel stop a chain of scripts that name each other as interpreters, and what does user space see?
>
> > [!success]- Answer
> > `load_script` returns the interpreter in `bprm->interpreter`, and `exec_binprm` loops back through `search_binary_handler`, which lets an interpreter be a script itself (supported since Linux 2.6.28, execve(2)).
> > The loop counts `depth` and returns `-ELOOP` when `depth > 5`, so the original script plus four script interpreters run and the next one fails, and `execve` reports `ELOOP` ("Too many levels of symbolic links").
> > macOS refuses even the second script with `ENOEXEC` (measured), so a chain that works on Linux is not portable.
> >
> > Follow-up: Why can a set-user-ID script not gain privilege through this path?

> [!question] L7: Why did Debian add a binary-file check to dash's `ENOEXEC` fallback, and what does that say about designing the fallback?
>
> > [!success]- Answer
> > The patch description says that executing ELF or PE files as scripts "tend[s] to make dash create a bunch of files with unprintable names", which "confuse[s] some tools up to causing data loss".
> > POSIX allows the shell to skip the fallback when the file "cannot be a script" and suggests a NUL-before-newline heuristic, and the shells diverge: bash and zsh sample 128 bytes, mksh matches magic numbers, Debian's dash patch rejects control bytes before the first newline within 128 bytes.
> > A fallback that runs arbitrary files as shell text needs a guard, and each guard has false positives and negatives, so the safest design is to require a shebang.
> >
> > Follow-up: What is the cost of mksh's magic-number approach compared with a NUL heuristic?

## Related

Prerequisites:
- [[Processes-fork-exec-and-wait]]
- [[Reading-the-POSIX-Standard]]
- [[Program-Startup-argv-envp-and-ARG_MAX]]

Next:
- [[Zsh-versus-POSIX]]

See also:
- [[Dash-and-Bashisms]]
- [[Strict-POSIX-Shells-posh-and-yash]]
- [[BusyBox-ash]]
- [[ksh93-Features]]
- [[mksh]]
- [[Zsh-Emulation-Modes]]
- [[Bash-3-2-on-macOS]]
- [[Bash-POSIX-Mode]]
- [[Fish]]
- [[PowerShell-Pipelines]]
- [[Nushell]]
- [[Oils-and-YSH]]
- [[Elvish]]
- [[Windows-Shells-WSL-MSYS2-and-Cygwin]]
- [[Choosing-a-Shell]]

## Further reading

- [POSIX.1-2024 Shell Command Language (XCU Chapter 2)](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): Defines command search and execution (2.9.1.4, the `ENOEXEC` rule), exit status (2.8.2), shell variables (2.5.3), and field splitting (2.6.5).
- [POSIX.1-2024 sh utility](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html): Defines `ENV` handling and invocation of the shell.
- [POSIX.1-2024 system()](https://pubs.opengroup.org/onlinepubs/9799919799/functions/system.html): The `sh -c --` contract that every C library implements.
- [Linux fs/binfmt_script.c](https://github.com/torvalds/linux/blob/master/fs/binfmt_script.c): How `#!` lines are parsed, truncated, and rewritten into `argv`.
- [Linux fs/exec.c](https://github.com/torvalds/linux/blob/master/fs/exec.c): `exec_binprm` and `search_binary_handler`, where the interpreter-chain limit lives.
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): The documented shebang limits, the single-argument rule, ignored set-user-ID bits on scripts, and `ARG_MAX`.
- [Debian Policy 10.4, Scripts](https://www.debian.org/doc/debian-policy/ch-files.html): The exact list of features a Debian script may assume from `/bin/sh`.
- [Debian dash 0.5.12-12 patch series](https://sources.debian.org/patches/dash/0.5.12-12/): The downstream pipefail and `ENOEXEC` patches, with the rationale for the binary-file check.
- [dash src/exec.c](https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/src/exec.c): `tryexec`, dash's re-exec of `/bin/sh`.
- [BusyBox shell/ash.c](https://git.busybox.net/busybox/tree/shell/ash.c): `tryexec` and the `ENABLE_ASH_BASH_COMPAT` gates on `[[`, `pipefail`, and the epoch variables.
- [GNU bash 5.3 source](https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz): `shell_execve` in `execute_cmd.c` and the `BASH_FUNC_` prefix in `variables.c`.
- [NVD CVE-2014-6271](https://nvd.nist.gov/vuln/detail/CVE-2014-6271): The official record of the bash environment-function flaw.
- [Debian 12 release notes, section 5.2.8](https://www.debian.org/releases/bookworm/amd64/release-notes/ch-information.en.html): The dash change that redefined `[^...]`.
