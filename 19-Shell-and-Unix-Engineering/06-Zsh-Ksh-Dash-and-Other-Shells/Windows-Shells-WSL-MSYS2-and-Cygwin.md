---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap03.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap07.html"
  - "https://www.msys2.org/docs/filesystem-paths/"
  - "https://www.msys2.org/docs/environments/"
  - "https://www.msys2.org/wiki/How-does-MSYS2-differ-from-Cygwin/"
  - "https://www.msys2.org/wiki/Porting/"
  - "https://github.com/msys2/msys2-runtime/blob/msys2-3.6.12/winsup/cygwin/msys2_path_conv.cc"
  - "https://github.com/msys2/msys2-runtime/blob/msys2-3.6.12/winsup/cygwin/spawn.cc"
  - "https://github.com/msys2/msys2-runtime/blob/msys2-3.6.12/winsup/cygwin/environ.cc"
  - "https://github.com/msys2/msys2-runtime/blob/msys2-3.6.12/winsup/cygwin/path.cc"
  - "https://github.com/msys2/msys2-runtime/blob/msys2-3.6.12/winsup/cygwin/uname.cc"
  - "https://cygwin.com/cygwin-ug-net/highlights.html"
  - "https://cygwin.com/cygwin-ug-net/using.html"
  - "https://cygwin.com/cygwin-ug-net/using-textbinary.html"
  - "https://cygwin.com/cygwin-ug-net/using-specialnames.html"
  - "https://cygwin.com/cygwin-ug-net/using-cygwinenv.html"
  - "https://cygwin.com/cygwin-ug-net/mount.html"
  - "https://cygwin.com/cygwin-ug-net/cygpath.html"
  - "https://learn.microsoft.com/en-us/windows/wsl/compare-versions"
  - "https://learn.microsoft.com/en-us/windows/wsl/wsl-config"
  - "https://learn.microsoft.com/en-us/windows/wsl/filesystems"
  - "https://devblogs.microsoft.com/commandline/share-environment-vars-between-wsl-and-windows/"
  - "https://github.com/microsoft/WSL2-Linux-Kernel/blob/linux-msft-wsl-6.6.y/arch/x86/configs/config-wsl"
  - "https://github.com/torvalds/linux/blob/master/fs/binfmt_script.c"
  - "https://github.com/torvalds/linux/blob/master/include/uapi/linux/binfmts.h"
  - "https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw"
  - "https://git-scm.com/docs/gitattributes"
  - "https://git-scm.com/docs/git-config"
  - "https://learn.microsoft.com/en-us/windows/wsl/about"
  - "https://raw.githubusercontent.com/coreutils/gnulib/master/m4/host-os.m4"
  - "https://ftpmirror.gnu.org/bash/bash-5.2.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://github.com/git-for-windows/msys2-runtime"
---

# Windows Shells: WSL, MSYS2, and Cygwin

> [!summary] Claim
> A Unix shell on Windows is a POSIX userland joined to the NT kernel by one seam (a Linux VM in WSL2, a POSIX-emulation DLL in Cygwin and MSYS2), and nearly every bug you will meet is a mismatch at that seam: paths, line endings, argument vectors, or process creation.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: WSL2 runs a real Linux kernel in a managed Hyper-V VM; Cygwin and MSYS2 run Unix programs on NT through a DLL (`cygwin1.dll`, `msys-2.0.dll`) that emulates POSIX, including `fork`.
- Rule: keep the code you run and the files you touch on the same side of the seam (Linux files for Linux tools in WSL, Windows files for native tools), and write scripts as POSIX `sh` with LF endings enforced by `.gitattributes`.
- Trap: MSYS2 rewrites arguments and environment values that look like POSIX paths when it starts a native Windows program, so `sed -i /pattern/d` can turn into a path; WSL does the opposite and passes arguments to Windows binaries unmodified.
- Portability fact: a carriage return is not a `<blank>` in the POSIX locale (XBD 7.3.1), so every conforming shell keeps it inside the word, and `true^M` is command-not-found (exit 127), not a harmless line ending.
- When not to use it: for production automation that must behave identically on Linux, run the real Linux (CI container, WSL2 with files on ext4), and for Windows-native administration use PowerShell, see [[PowerShell-Pipelines]].

## Mental model

```mermaid
flowchart TB
  NT["Windows NT kernel<br/>Win32 API, NTFS, CreateProcess"]
  subgraph WSL2["WSL2"]
    HV["Hyper-V utility VM<br/>Microsoft-built Linux kernel"]
    LB["bash, dash, zsh<br/>real fork, real syscalls"]
    INTEROP["binfmt_misc entry WSLInterop<br/>runs name.exe on the host"]
  end
  subgraph CYG["Cygwin"]
    CB["bash.exe"]
    CDLL["cygwin1.dll<br/>POSIX API, mount table, emulated fork"]
  end
  subgraph MSYS["MSYS2"]
    MB["bash.exe"]
    MDLL["msys-2.0.dll<br/>Cygwin fork plus path conversion"]
    NATIVE["native tool<br/>python.exe, cmake.exe"]
  end
  LB -->|"syscalls"| HV
  HV -->|"VM boundary"| NT
  LB -->|"exec name.exe"| INTEROP
  INTEROP -->|"args passed unmodified"| NT
  CB --> CDLL
  CDLL -->|"Win32 calls"| NT
  MB --> MDLL
  MDLL -->|"Win32 calls"| NT
  MB -->|"spawn native exe"| MDLL
  MDLL -->|"rewrites argv and env"| NATIVE
  NATIVE --> NT
```

The three stacks differ in where the Unix kernel interface is implemented.
In WSL2 it is implemented by a genuine Linux kernel inside a VM, so shells run unmodified, and the host is reached only through the interop entry, which hands the argument vector to Windows untouched.
In Cygwin and MSYS2 the shell is an ordinary Windows process whose POSIX calls land in a DLL that translates them to Win32, which is why `fork` has to be emulated and why the DLL, not the shell, decides what a path means.
MSYS2 adds one more arrow: when its DLL starts a program that is not itself an MSYS2 program, it rewrites the arguments and environment on the way out, so the same command line can mean two different things depending on the callee.

## How it works

### The architectures

WSL has two generations.
WSL1 used a translation layer written by the WSL team; WSL2 includes its own Linux kernel and has "full system call compatibility" (Microsoft, comparing WSL versions, page dated 2024-11-19).
WSL2 is the default, and "Linux distributions run as isolated containers inside of the WSL 2 managed VM" (Microsoft, "What is WSL?").
Microsoft builds the kernel from a stable kernel.org branch; its configuration file sets `CONFIG_LOCALVERSION="-microsoft-standard-WSL2"` and builds in `CONFIG_BINFMT_MISC`, `CONFIG_9P_FS`, and `CONFIG_VSOCKETS` (WSL2-Linux-Kernel `arch/x86/configs/config-wsl`, branch `linux-msft-wsl-6.6.y`).
That string is why `/proc/version` on a stock WSL2 kernel contains `microsoft-standard-WSL2`; a custom kernel set with `kernel=` in `.wslconfig` can change it, so treat it as a heuristic.
The documentation does not say which transport carries the `/mnt/c` mounts, so this note does not claim one.

Cygwin is a POSIX emulation DLL: `cygwin1.dll` provides the POSIX API on top of Win32 and maintains its own view of the file system through a mount table (Cygwin User's Guide, "Mapping path names").
MSYS2 is "in fact based on Cygwin" but aims at building native Windows software: its DLL is `msys-2.0.dll`, it adds automatic path and `\r` conversion, and it changes defaults (MSYS2 wiki, "How does MSYS2 differ from Cygwin?").
The documented differences are:

- automatic path mangling of command-line arguments and environment variables, turn-off-able per argument or variable;
- the reported OS changes with `MSYSTEM`, so mingw-w64 software can build in native mode;
- trailing `\r` is removed from the output of native Windows programs, so that a command substitution such as `bb=$(gcc --print-search-dirs)` works as expected;
- symlinks are replaced with copies by default, native NTFS symlinks being supported with limits;
- no `/cygdrive` prefix, so `/c/` is `C:/`;
- default mounts use `noacl`, which "prevents any permission mangling";
- the system root is `/usr`, not `/`, and DLLs are prefixed `msys-` instead of `cyg`.

MSYS2 environments are selected by `MSYSTEM` (as of 2026-11, from the MSYS2 environments page): `MSYS` (prefix `/usr`, Cygwin C library, always active), `UCRT64` (the recommended default since 2022-10-29), `CLANG64`, `CLANGARM64`, and the legacy `MINGW64`, `MINGW32`, `CLANG32`; the page's changelog records the deprecation of `MINGW64` on 2026-03-15 and the removal of `CLANG32` on 2024-12-18.
Every non-MSYS environment inherits the MSYS tools, so `$PATH` in UCRT64 starts `/ucrt64/bin:/usr/bin`.

### Where the path mapping lives

Cygwin keeps a mount table in `/etc/fstab`, with per-user files in `/etc/fstab.d/USERNAME`.
Paths with backslashes or a drive letter "are always handled as Win32 paths", but the guide calls this usage strongly deprecated because it circumvents the DLL's own path handling.
The default drive prefix is `/cygdrive` (the guide's `mount` examples show `C: on /cygdrive/c`), settable with a `cygdrive` fstab entry; `cygpath -u`, `-w`, and `-m` convert to Unix, Windows, and mixed form (`C:/WINNT`).
MSYS2 drops the prefix: `cygpath -u C:\\foo` prints `/c/foo`, and `cygpath -m /ucrt64/bin` prints `C:/msys64/ucrt64/bin` (MSYS2 docs, "Filesystem Paths").
WSL mounts fixed drives under the automount root, `/mnt/` by default, and `wsl.conf` can move it; the documentation's own example is that `/windir/` would put `C:\` at `/windir/c` (WSL docs, "Advanced settings configuration").
Windows reaches the Linux files through `\\wsl$`, and the `wsl.conf` example in the same page uses `\\wsl.localhost\Ubuntu-20.04\etc\wsl.conf`.

### MSYS2 argument conversion, step by step

The conversion happens in the parent, at spawn time, only when the target is not an MSYS2 program.
In `child_info_spawn::worker` (`spawn.cc`, msys2-runtime msys2-3.6.12) the runtime reads `MSYS2_ARG_CONV_EXCL` with `getenv`, splits it on `;`, and, `if (real_path.iscygexec ())` is false, loops over every argument calling `arg_heuristic_with_exclusions`.
The environment block gets the same treatment for native children: `build_env` in `environ.cc` runs each `KEY=VALUE` string through `arg_heuristic_with_exclusions` with the list from `MSYS2_ENV_CONV_EXCL`, which is why the documentation says the env exclusion "matches the prefix against the following string KEY=VALUE".
Two exceptions inside `build_env`: entries the DLL already knows are path variables (such as `HOME` and `PATH`, the `conv_envvars` table) go through dedicated converters and are never guessed at, and `TZ` is dropped for non-MSYS programs when its value starts with `:` or contains anything but letters, digits, `-`, `+`, and `:`, so `TZ=Europe/Berlin` does not reach a native program.

`arg_heuristic_with_exclusions` (`path.cc`) works like this:

1. An empty argument is returned as an empty string.
2. For each exclusion entry: the entry `*` excludes everything, and a non-empty entry excludes the argument if the argument starts with it (`strstr (arg, exclusions) == arg`).
3. Otherwise it calls `convert` into a buffer of `arglen + 16 * MAX_PATH` bytes, "enough room for at least 16 path elements".
4. If the result equals the input it returns the input unchanged; otherwise it collapses every `;;` into `;` ("Windows doesn't like empty entries in PATH env. variables").

`convert` (`msys2_path_conv.cc`) then decides in this order:

1. It scans for the first `/` or `\`; if whitespace comes before it, or there is neither, the argument is copied unchanged.
2. `find_path_start_and_type` returns "none" and leaves the text alone when `MSYS_NO_PATHCONV` exists in the environment (any value, even empty, because the code only tests that `getenv` is non-null), or when the argument starts with `~` or `:`, or contains a backtick, a single quote, `*`, `?`, `[`, `]`, `/~`, `::` (IPv6), `:./` or `:../` (Git `<rev>:./name`), or `@@`.
3. It classifies the text: `C:\...` and `C:/...` are Windows paths and are copied; `/c:\...` is an "escaped" Windows path (leading slash dropped, backslashes to slashes); `//host/share` (a later `/` after the `//`) is UNC and copied; `//word` with no later `/`, and `///...`, are `ESCAPED_PATH`, and `ep_convert` drops the first slash; `scheme://` is a URL and copied; `./` and `../` are relative and copied.
4. A text starting with a single `/` is scanned for the first `:` or `;`: a `;`, or a `:` not followed by `/`, `:` or `.`, means a Windows-style list and is copied; a `:` followed by one of those means a POSIX path list; no hit means a single rooted path.
5. A rooted path ends at the first space (anything after is copied untouched), is mapped through the mount table by `path_conv`, and is written with forward slashes (`posix_to_win32_path`); `/dev/null` is special-cased to `nul` (`is_special_posix_path`).
6. A POSIX list is split on `:`, each element is converted, backslashes replace forward slashes inside the list (`subp_convert`), and elements are joined with `;`; if the output buffer fills, the runtime prints `Path cut off during conversion: ...`.
7. Prefix forms recurse on the tail: after the first `=` (so `--dir=/foo` and `MYVAR=/foo` work), after `-X` when the next character is `/` (so `-I/usr/include` works), and after a comma in an argument that starts with `-` (so `-Wl,-rpath,/foo` works).

The documented results fall out of those rules: `--dir=/foo` becomes `--dir=C:/msys64/foo` (a single path, forward slashes), and `--dir=/foo:/bla` becomes `--dir=C:\msys64\foo;C:\msys64\bla` (a list, backslashes).
Two consequences follow from the rules and are traced from the source, not run on Windows (the lab models them): `/pattern/d` has no `:`, `;`, space, or skip character, so it is a rooted path and is rewritten to `C:/msys64/pattern/d`; and the `/c` that `cmd` expects is a one-letter rooted path and is read as the drive-C automount (`C:/`).
A leading `//` does two different things (`find_path_start_and_type` in `msys2_path_conv.cc`).
When another `/` follows, the text is UNC and is only copied (with backslashes turned to slashes), so `//pattern/d` stays `//pattern/d`, which is not the `/pattern/d` that `sed` wanted either.
When no other `/` follows, the text is an `ESCAPED_PATH` and loses its first slash, so `cmd //c dir` hands `cmd` the `/c` switch it expects; that slash drop is the usual way to defeat the rewrite for a one-element argument.

For output, MSYS2 does the reverse for `\r` only: it strips trailing carriage returns from native program output.
The documentation says nothing about converting Windows paths printed by a native program back to POSIX form, so such text reaches your script as `C:\...`; use `cygpath -u` when you need to compare it.

### Process creation: fork, spawn, exec

Windows has no copy-on-write clone of an address space, so Cygwin's `fork` is "a non-copy-on-write implementation similar to what was present in early flavors of UNIX" (Cygwin User's Guide, "Highlights").
The documented sequence: the parent creates a suspended child with `CreateProcess`, saves its context with `setjmp`, copies its `.data` and `.bss` into the child, runs the child, waits on a mutex while the child `longjmp`s back, and then copies its stack and heap into the child; the child recreates memory-mapped areas and returns from `fork`.
The guide lists three reasons `fork` is inherently unreliable: DLL base-address collisions (fixed by `rebaseall`), ASLR moving heap, stack, and statically linked DLLs, and "DLL injection by BLODA" (badly behaved applications such as some antivirus products), concluding that "occasional fork failures are inevitable".
The same guide reports that changing the compiler driver to `spawn` instead of `fork` and `exec` "increased compilation speeds by twenty to thirty percent in our tests" (an undated measurement by the Cygwin authors, so a direction, not a number to quote).

The consequence for shell design is that every `$(...)`, every pipeline stage, and every subshell is a `fork` on Cygwin and MSYS2.
A script that is cheap on Linux because it forks in a loop is the slow one here; prefer builtins (`${var%pattern}`, `case`, arithmetic) over `basename`, `sed`, and `expr` in loops.
When the target is a native program there is no `fork`: the DLL calls `CreateProcess`, and the source comment in `spawn.cc` states the underlying constraint: `CreateProcess` takes one long string as the command line, so the runtime has to quote every argument that has whitespace or embedded double quotes.
The callee then splits that string itself, which is why quoting can differ between a Cygwin-linked program and a native one for the same argv.
The Win32 command line limit is 32,767 characters including the terminating null (Microsoft Learn, `CreateProcessW`), far below Linux's `MAX_ARG_STRLEN` of `PAGE_SIZE * 32` bytes per argument (`include/uapi/linux/binfmts.h`), so a long `find ... -exec` or a large `xargs` batch can fail on the native side only.

In WSL2 none of this applies to Linux programs; they use the Linux `fork`.
For Windows programs the interop layer takes over: WSL can run `name.exe` from the Linux command line, with these documented properties (WSL docs, "Working across file systems"): the working directory is kept "for the most part", the process has the permissions of the WSL process, runs as the active Windows user, appears in the Windows Task Manager, and works with pipes, redirects, and backgrounding; "Windows tools must include the file extension, match the file case, and be executable", and "parameters are passed to the Windows binary unmodified", so `notepad.exe "C:\temp\foo.txt"` and `notepad.exe C:\\temp\\foo.txt` both work because the shell's own quoting is the only transformation.
In the other direction, `wsl.exe command` forwards the command to Linux "without modification" and expects Linux-format paths; it uses the current directory, runs as the default user, and keeps the caller's Windows administrative rights.
The interop entry is a `binfmt_misc` registration named `WSLInterop`: root can disable Windows execution for the current session with `echo 0 > /proc/sys/fs/binfmt_misc/WSLInterop`, and it comes back on the next session.
Persistent control is in `/etc/wsl.conf` under `[interop]`: `enabled` (default `true`, "whether WSL will support launching Windows processes") and `appendWindowsPath` (default `true`, whether Windows `PATH` elements are added to `$PATH`).

`WSLENV` carries variables across the seam.
It is a colon-delimited list of names, each with optional `/` flags: `/p` translates a path between WSL and Win32 form, `/l` marks a list of paths (colon-delimited in WSL, semicolon-delimited in Win32), `/u` includes the variable only when running WSL from Win32, and `/w` only when running Win32 from WSL; flags combine (`SOMEVAR/wp`).
It is supported from Windows build 17063, it is case sensitive, and before 17063 only `PATH` crossed (WSL docs and the Windows Command Line blog post on sharing environment variables).
That is the same job MSYS2 does with heuristics, done explicitly: you list what to translate.

### Text, line endings, and the shebang

Windows text mode turns `\n` into `\r\n` on write (Cygwin guide, "Text and Binary modes"), and many Windows tools, Notepad among them historically, write CRLF files.
Cygwin's default: a POSIX path on a mounted file system uses the mount's mode (`binary` by default for Cygwin installs), a path given in DOS form (backslash or colon) is binary, and pipes, sockets and devices are binary; "non-Cygwin shells always pipe and redirect with binary mode".
The guide's own advice is to keep the Cygwin tree and home directory in binary mode with LF line endings and to use `d2u`, `u2d`, `dos2unix`, and `unix2dos` at the boundary.

Why CR breaks scripts is specified, not incidental.
In token recognition (POSIX.1-2024 XCU 2.3) an unquoted `<blank>` delimits a word, and in the POSIX locale `blank` is exactly `<space>` and `<tab>` (XBD 7.3.1, LC_CTYPE); `<carriage-return>` is in class `space` but not `blank`.
So `true<CR>` is the word `true\r`, and the shell reports command not found with exit status 127 (XCU 2.8.2, 2.9.1.4).
Command substitution removes only trailing newlines (XCU 2.6.3), so a CR written by a Windows program survives `$(...)` and breaks the next comparison.

The shebang line is parsed by the kernel, not the shell.
In Linux `load_script` (`fs/binfmt_script.c`) the interpreter path is the text after `#!` up to the first space, tab, or NUL, with trailing spaces and tabs trimmed; the only terminator it knows besides those is the newline.
A CR before the newline is therefore part of the interpreter name: `#!/bin/sh<CR>` asks for the file `/bin/sh\r`, `execve` fails with `ENOENT`, and POSIX does not name this case: XCU 2.8.2 gives 127 for a command that is not found and 126 for one that is found but not executable, and XCU 2.9.1.6 defines only the `ENOEXEC` fallback, so the answer depends on the shell and even on the bash version.
bash 3.2 and 5.3 read the `#!` line, print `bad interpreter`, and return 126, while bash 5.2 prints `cannot execute: required file not found` and returns 127 (`shell_execve` in `execute_cmd.c` of each release); mksh returns 126, posh 0.14.1 returns 1, and dash, zsh, ksh93u+, ksh93u+m, yash, and BusyBox ash return 127 (all measured in the shell matrix images and on the macOS host).
The kernel reads at most `BINPRM_BUF_SIZE` bytes (256, `binfmts.h`) of the line, and it returns `ENOEXEC` when the interpreter path might be truncated.

### File names and attributes across the seam

Cygwin lists the Windows restrictions it works around (guide, "Special filenames"): DOS device names such as `AUX`, `COM1`, `LPT1`, and `PRN` cannot be used by native programs even with an extension, though Cygwin programs can create them; trailing dots and spaces are stripped by native programs; and the characters `"`, `*`, `:`, `<`, `>`, `?`, `|` and control characters 1 to 31 are mapped into the Unicode private-use range by adding `0xf000` to their code point, while the backslash is exempt because Cygwin accepts it as a separator on input.
A file named `a:b` made in Cygwin is therefore stored under a private-use code point and looks wrong to a native Windows tool.
Cygwin also hides `.exe`: `ls a` reports on `a.exe` if only `a.exe` exists, and a script `myprog` wins over `myprog.exe` when both exist.
Windows file names are case-preserving but not case-sensitive by default, and Cygwin is case-insensitive unless the registry value `obcaseinsensitive` is changed and the machine rebooted, with caveats the guide spells out.
WSL exposes the same choice through `wsl.conf` automount options (`case=off`, `dir`, or `force`) and the documentation states that "Windows is case-insensitive and Linux is case-sensitive".
`metadata` in the `[automount]` options adds Linux permission metadata to Windows files, and the `umask`, `fmask` and related options apply only when it is on, which it is not by default.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| WSL2 minimum Windows | Windows 10 version 1903, build 18362 or later; WSL unsupported below build 14393 | WSL docs, comparing versions, page dated 2024-11-19 |
| WSL2 file I/O gain over WSL1 | "up to 20x" unpacking a tarball, "around 2-5x" for `git clone`, `npm install`, `cmake` | same page; Microsoft's initial-version figure, not measured here |
| Cross-OS file speed | faster in WSL1 than WSL2 | same page |
| `[interop]` options | available from build 17763; `[user]` from 18980; `[boot]` (systemd) only on Windows 11 and Server 2022 | WSL docs, `wsl.conf`, as of 2026-11 |
| systemd start timeout | `initTimeout` default 10000 ms | WSL docs, `wsl.conf`, as of 2026-11 |
| `WSLENV` support | from build 17063 | Windows Command Line blog, WSL docs |
| Win32 command line | 32,767 characters including the terminating null | Microsoft Learn, `CreateProcessW`, as of 2026-11 |
| Linux shebang line read | `BINPRM_BUF_SIZE` 256 bytes | `include/uapi/linux/binfmts.h`, Linux master, as of 2026-11 |
| Linux per-argument limit | `MAX_ARG_STRLEN` = `PAGE_SIZE * 32` bytes | same file |
| MSYS2 conversion buffer | `arglen + 16 * MAX_PATH` bytes per argument | `path.cc`, msys2-runtime msys2-3.6.12 |
| Cygwin `spawn` over `fork` | 20 to 30 percent faster compiles | Cygwin guide, "Highlights", undated, Cygwin authors' own test |
| Lab: `read -r` of `abc<CR><LF>` | length 4 (LF file: 3) | lab `crlf_probe.sh read`, captured on the macOS host, 2026-11-28 |
| Lab: `$(cat file)` of the same file | length 4, after `tr -d '\r'` length 3 | lab `crlf_probe.sh subst`, same run |
| Lab: model passes | 34 of 34 tests in Debian 13 ksh93u+m, mksh, posh, dash, bash 5.2.37, zsh, in Alpine 3.22 BusyBox ash, yash, mksh, bash 5.2.37, and in macOS `/bin/bash` 3.2.57 and dash; the earlier 33-test version also passed in bash 5.3.15, zsh 5.9.2, `zsh --emulate sh`, and ksh93u+ 2012-08-01 | shell matrix images and macOS host, single runs, 2026-11-28 |

## Portability

The lab's conversion model and probes are written in portable `sh`; the cells below are what the lab asserts or a cited source states.
The Linux rows were measured once in the shell matrix images (Debian 13 and Alpine 3.22) on 2026-11-28, with the full lab suite passing in each.

| Shell or tool | CR stays in `read` and `$(...)` data | CRLF script run as `sh file` | CRLF shebang executed directly | Lab model output identical |
|---|---|---|---|---|
| POSIX sh (spec) | yes: CR is not `<blank>` (XBD 7.3.1) | 127, command not found (XCU 2.8.2) | 126 or 127, not named by the spec (XCU 2.8.2, 2.9.1.6) | n/a |
| macOS bash 3.2.57 | yes, measured | 127, measured | 126, `bad interpreter`, measured | yes, measured |
| bash 5.3.15 | yes, measured | 127, message `$'true\r': command not found`, measured | 126, `bad interpreter`, measured | yes, measured |
| zsh 5.9.2 native | yes, measured | 127, message `command not found: true^M`, measured | 127, `bad interpreter: /bin/sh^M`, measured | yes, measured |
| zsh `--emulate sh` | yes, measured | 127, measured | 127, measured (lab arm for family `zsh-sh`) | yes, measured |
| dash (Homebrew) | yes, measured | 127, measured | 127, `not found`, measured | yes, measured |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | yes, measured | 127, measured | 127, `not found`, measured | yes, measured |
| bash 5.2.37 (Debian 13, Alpine 3.22) | yes, measured | 127, measured | 127, `cannot execute: required file not found`, measured | yes, measured |
| ksh93u+m 1.0.10 (Debian) | yes, measured | 127, measured | 127, `not found`, measured | yes, measured |
| mksh R59 (Debian and Alpine) | yes, measured | 127, measured | 126, `No such file or directory`, measured | yes, measured |
| yash (Alpine) | yes, measured | 127, measured | 127, `cannot execute command`, measured | yes, measured |
| posh 0.14.1 (Debian) | yes, measured | 127, measured | 1, `No such file or directory`, measured | yes, measured |
| BusyBox 1.37.0 ash (Alpine `sh`) | yes, measured | 127, measured | 127, `not found`, measured | yes, measured |
| GNU, BSD and macOS `tr` | `tr -d '\r'` removes the CR (BSD `tr` on the macOS host, GNU `tr` in the Debian image, and BusyBox `tr` in the Alpine image, all through the lab's `subst` test) | n/a | n/a | n/a |

Two portability notes that are not table cells.
First, the shells differ in the wording of the failure, not in whether it fails: bash 5.3 prints `$'true\r'` with the escape, zsh prints `^M`, dash prints the raw CR to the terminal, so grepping for an error text is fragile.
Second, writing the strip as `${line%$'\r'}` is a bashism; the lab builds the CR with `cr=$(printf '\r')` and writes `${line%"$cr"}`, which every POSIX shell accepts, see [[Dash-and-Bashisms]] and [[Strict-POSIX-Shells-posh-and-yash]].

The platform answers an environment probe gives:

| Probe | Cygwin | MSYS2 `MSYS` env | MSYS2 `UCRT64` and other native envs | WSL2 |
|---|---|---|---|---|
| `uname -s` | `CYGWIN_NT-...` | `MSYS_NT-...` | `MINGW64_NT-...` (`MINGW32_NT-...` if `MSYSTEM` contains `32`) | `Linux` |
| `uname -o` | `Cygwin` (GNU coreutils takes it from gnulib `m4/host-os.m4`, whose default capitalizes the host OS name `cygwin`) | contains `Msys` (MSYS2 Porting page snippet; `msys` through the same `host-os.m4` default) | contains `Msys` (same snippet) | `GNU/Linux` with GNU coreutils (`host-os.m4` maps `linux*`; measured in the Debian image), but `Linux` with BusyBox (measured in the Alpine image) |
| C macros | `__CYGWIN__` | `__CYGWIN__`, `__MSYS__` | `_WIN32`, `__MINGW64__` | Linux macros |

The `uname -s` column for MSYS2 is `get_sysname()` in `uname.cc` (msys2-3.6.12): `MSYSTEM` unset or `MSYS` gives `MSYS`, `CYGWIN` gives `CYGWIN`, any other value containing `32` gives `MINGW32`, and everything else, including the empty string, `UCRT64`, `CLANG64`, and `CLANGARM64`, gives `MINGW64`.
So a script that tests `MINGW64_NT-*` cannot tell UCRT64 from the deprecated MINGW64; test `$MSYSTEM` for that.

## Worked example

[lab](../labs/06-windows-shells-wsl-msys2-and-cygwin/)

The lab has four files: `msys_pathconv.sh` (an executable model of the conversion described above), `detect_env.sh` (the `uname.cc` mapping, environment classification, a `WSLENV` parser, and the WSL automount map), `crlf_probe.sh` (what a CR does to data), and `windows_shells.bats` (34 tests).
It cannot run MSYS2, so the model is a reading of the C source, labelled as such in its header; the documented outputs from the MSYS2 filesystem-paths page are among its assertions, and the traced cases are marked as traced.
The model's `//` branch follows `find_path_start_and_type` (a `//word` with no later `/` loses one slash), and a dedicated test covers `//c` and `//foo`.

Simplified excerpt of the exclusion check (the lab file writes the `case` arms on separate lines; each call re-reads the whole `MSYS2_ARG_CONV_EXCL` string):

```sh
is_excluded() {
  ex_rest=$MSYS2_ARG_CONV_EXCL
  ex_last=
  while [ -z "$ex_last" ]; do
    case $ex_rest in
      *\;*) ex_item=${ex_rest%%\;*}; ex_rest=${ex_rest#*\;} ;;
      *) ex_item=$ex_rest; ex_last=1 ;;
    esac
    if [ "$ex_item" = '*' ]; then return 0; fi
    if [ -n "$ex_item" ]; then
      case $1 in "$ex_item"*) return 0 ;; esac
    fi
  done
  return 1
}
```

Simplified excerpt of the `read` probe:

```sh
printf 'abc\n' >"$1/lf.txt"
printf 'abc\r\n' >"$1/crlf.txt"
read -r lf_line <"$1/lf.txt"
read -r crlf_line <"$1/crlf.txt"
cr=$(printf '\r')
stripped=${crlf_line%"$cr"}
echo "lf=${#lf_line} crlf=${#crlf_line} stripped=${#stripped}"
```

Captured output (dash on the macOS host, 2026-11-28):

```text
$ dash msys_pathconv.sh /foo --dir=/foo --dir=/foo:/bla /pattern/d //pattern/d /c
C:/msys64/foo
--dir=C:/msys64/foo
--dir=C:\msys64\foo;C:\msys64\bla
C:/msys64/pattern/d
//pattern/d
C:/

$ MSYS2_ARG_CONV_EXCL='--dir=' dash msys_pathconv.sh --dir=/foo /foo
--dir=/foo
C:/msys64/foo

$ dash crlf_probe.sh read "$tmpdir"
lf=3 crlf=4 stripped=3

$ MSYSTEM=UCRT64 dash detect_env.sh sysname
MINGW64
$ MSYSTEM=CLANG32 dash detect_env.sh sysname
MINGW32
$ MSYSTEM= dash detect_env.sh sysname
MINGW64
$ env -u MSYSTEM dash detect_env.sh sysname
MSYS
```

The last three lines of the first block show the false positive for `/pattern/d`, the UNC copy of `//pattern/d` (unchanged, so still not what `sed` wanted), and the `cmd /c` trap.
They come from the model of the traced branches, not from running MSYS2.

## Pitfalls

> [!warning] CRLF checkout breaks every script
> Trigger: a repository is checked out with CRLF line endings (for a `text` file with no `eol` attribute Git uses `core.eol`, whose default `native` means CRLF on Windows, per `gitattributes` and `git-config`) and the scripts run under WSL, Cygwin, MSYS2, or a Linux container.
> Symptom: bash 5.3 prints `$'true\r': command not found` (exit 127); a CRLF shebang fails with `bad interpreter: /bin/sh^M` (bash 3.2 and 5.3: 126, zsh 127), while bash 5.2 says `cannot execute: required file not found` (127) and dash says `not found` (127); a multi-line `if` fails with `syntax error: unexpected end of file` in bash, `end of file unexpected (expecting "then")` in dash, and `parse error` in zsh, all measured here.
> Fix: add `*.sh text eol=lf` to `.gitattributes` (the `gitattributes` manual's own example uses exactly this), and make CI run `file` or a `grep -l "$(printf '\r')"` check on scripts.

> [!warning] MSYS2 rewrites arguments that only look like paths
> Trigger: a command is started from an MSYS2 shell (Git for Windows' bash runs on its own fork of the same runtime, the `git-for-windows/msys2-runtime` repository) and the callee is a native Windows program, with an argument like `/pattern/d`, `/c`, or `/foo:/bar`.
> Symptom: the program receives `C:/msys64/pattern/d`, or `cmd` receives `C:/` where it expected the `/c` switch, or a flag value becomes a `;`-separated list; the MSYS2 documentation says the heuristic "converts arguments that look like Unix paths while they are not, or detects lists of Unix paths where there are none".
> Fix: double the leading slash of a one-element switch (`cmd //c`, which the runtime turns back into `/c`; this does not help `//pattern/d`, which has a later `/` and is passed on as `//pattern/d`), set `MSYS2_ARG_CONV_EXCL` to a prefix list (`'--dir=;/c'`) or `*`, or set `MSYS_NO_PATHCONV` for the whole command; the exclusion is read from the caller's environment at spawn time, so set it on the command itself, not inside the callee.

> [!warning] No conversion when the callee is an MSYS2 program
> Trigger: an MSYS2 script passes `/usr/bin/python3` style arguments to a program that is itself an MSYS2 or Cygwin program.
> Symptom: nothing is converted, because the loop in `spawn.cc` only runs when `real_path.iscygexec ()` is false, so a script that works with one Python build (native) can break with another (MSYS2-linked), or the reverse.
> Fix: test with the exact callee you ship; when you need a Windows path, call `cygpath -w` or `-m` explicitly instead of relying on the implicit rewrite.

> [!warning] Working in `/mnt/c` from WSL2
> Trigger: a project sits on the Windows drive and is built with Linux tools in WSL2.
> Symptom: slow `git clone`, `npm install`, and builds, because "performance across OS file systems" is the one thing WSL2 loses to WSL1 (Microsoft's own wording), and `chmod` appearing to do nothing because the permission metadata that the `umask` and `fmask` options need is off unless `metadata` is set.
> Fix: keep the files under the Linux home (`/home/USER/...`); if they must live on the Windows side, set `metadata` for that mount in `wsl.conf` or `/etc/fstab`.

> [!warning] Calling a Windows tool from WSL by its bare name
> Trigger: `ipconfig` or `notepad` is typed without the extension, or with the wrong case.
> Symptom: `command not found`, because "Windows tools must include the file extension, match the file case, and be executable", and batch files and `cmd` builtins such as `dir` are not executables.
> Fix: write `ipconfig.exe`, and run `cmd.exe /C dir` for a `cmd` builtin.

> [!warning] A fork-heavy script is slow or flaky on Cygwin and MSYS2
> Trigger: a loop that runs `$(basename "$f")` or a pipeline per item, thousands of times.
> Symptom: each iteration pays the emulated `fork` (a full copy of data, bss, stack, and heap through a suspended child), and under load or with a hostile antivirus the `fork` can fail outright; the guide concedes that "occasional fork failures are inevitable".
> Fix: replace external commands with parameter expansion, `case`, and arithmetic; for hard failures run `rebaseall` for DLL base collisions and look for injected DLLs ("BLODA").

> [!warning] Detecting MSYS2 environments by `uname -s`
> Trigger: `case $(uname -s) in MINGW64_NT-*)` is used to select a toolchain.
> Symptom: UCRT64, CLANG64, and CLANGARM64 all match, as does the deprecated MINGW64, because `get_sysname()` returns `MINGW64` for every `MSYSTEM` that does not contain `32`.
> Fix: branch on `$MSYSTEM`, and keep `uname` for "is this MSYS2 at all".

> [!warning] A variable named `path` in zsh
> Trigger: a script written for a Windows shell reuses the name `path` as a scratch variable and is run by zsh (native mode).
> Symptom: after `path=...`, every external command fails with `command not found: cut`, because zsh ties the array `path` to `PATH`; measured here while writing the lab's `detect_env.sh`, which had to rename it to `winpath`.
> Fix: use a prefixed name such as `winpath`, and see [[Zsh-versus-POSIX]].

> [!warning] Windows-invalid names created from the POSIX side
> Trigger: Cygwin or MSYS2 creates `prn.txt`, `aux`, or a name with `:` or a trailing dot.
> Symptom: the file exists for Cygwin tools and is invisible or unusable to native Windows programs, and `:` is stored as a private-use code point (code point plus `0xf000`) that looks like a different character.
> Fix: keep portable file names (`A-Za-z0-9._-`, POSIX.1-2024 XBD 3.265) for anything a Windows tool will touch.

## Security and robustness

- The Windows `PATH` is appended to the WSL `$PATH` by default (`appendWindowsPath=true`), so a directory on the Windows side that a lower-privileged process can write to can shadow a Linux command that the shell finds later in the list, and a `.exe` run from WSL runs as the active Windows user with the WSL process's rights.
  Set `appendWindowsPath=false` and `enabled=false` under `[interop]` for sandbox-like distributions, or disable `WSLInterop` for one session as root; the first two take effect after the distribution restarts.
- POSIX mode bits are not a Windows security boundary.
  On MSYS2's default `noacl` mounts the runtime does not map them onto NTFS ACLs, and on WSL drive mounts they exist only with `metadata`; do not rely on `chmod 600` to protect a key on a Windows-visible directory.
- Cygwin `fork` copies the parent's DLL set into the child and needs the original binaries present at their original names; the guide documents a `/var/run/cygfork` hardlink directory to protect `fork` against updates and "when a wrong dll is found in the parent process' current working directory".
  Treat the working directory of a Cygwin or MSYS2 process as a DLL search location and do not run from a directory you do not trust.
- Path conversion is a parser applied to untrusted text: a user-controlled argument that starts with `/` or contains `:` or `;` can change meaning when passed to a native program, and a value that must not change belongs behind `MSYS2_ARG_CONV_EXCL` (an argument after `--` is still converted, because `spawn.cc` runs the heuristic on every argument), with an explicit `cygpath` where a Windows form is wanted.
  Never build a command by string concatenation and rely on the quoting surviving the `CreateProcess` single-string command line.
- Make scripts fail closed on a CR: `case $x in *"$cr"*) ... esac` where `cr=$(printf '\r')`, rather than letting a CRLF value reach a path or comparison.
- No CVE is cited here: none was verified against NVD for this note.

## The principal's view

Choose by what you are shipping, not by what is installed.

- Linux-targeted code (servers, containers, CI that runs on Linux): develop in WSL2, keep the tree on the Linux file system, and treat anything under `/mnt/c` as an interop boundary.
  The trade-off is a VM with its own networking, and file access from Windows tools that crosses the slow path.
- Building native Windows software with autotools or other Unix-shaped build systems: MSYS2, in `UCRT64` unless you have a reason, with the clear rule that the shell is MSYS and the compiler is native, which is exactly the case the argument conversion was built for.
  The downside is that the conversion is a heuristic you must know how to turn off.
- Running existing Unix programs as Windows programs, with a POSIX API: Cygwin.
  The downside is the emulated `fork` and the DLL-per-installation model (`cygwin1.dll` and the installation's mount table).
- Windows administration and anything that touches the registry, services, or Active Directory: PowerShell, [[PowerShell-Pipelines]], not a Unix shell with `.exe` calls.
- Anything that must run unchanged on Linux, macOS, and Windows: write POSIX `sh`, enforce LF with `.gitattributes`, detect the environment once at the top (`$MSYSTEM`, `/proc/version`, `uname -s`), and test on the real shells with the matrix approach in [[Choosing-a-Shell]].
  The alternative is a language runtime that hides the seam (Python, Go, Rust) when the script is doing real logic; a shell script that has grown a Windows branch has usually outgrown shell.

Decide explicitly which side owns each file, each path form, and each line ending; most "Windows shell bugs" are a missing decision.

## Interview questions

> [!question] L5: Why does a script that works on Linux fail on Windows with `$'\r': command not found`, and how do you fix it at the source?
>
> > [!success]- Answer
> > The file has CRLF line endings, and in the POSIX locale only space and tab are `<blank>`, so the CR becomes part of the last word of the line (XBD 7.3.1, XCU 2.3).
> > The word `true\r` is not a command, so the shell exits 127.
> > Convert the file with `dos2unix` or `tr -d '\r'`.
> > Prevent it by marking scripts `*.sh text eol=lf` in `.gitattributes`.
> >
> > Follow-up: Why does `[ "$x" = a ]` fail when `x` came from `$(printf 'a\r')`?

> [!question] L5: What is the difference between WSL1, WSL2, Cygwin, and MSYS2 in one sentence each?
>
> > [!success]- Answer
> > WSL1 translates Linux system calls in a Microsoft-written layer; WSL2 runs a real Linux kernel in a managed VM.
> > Cygwin is a DLL that implements the POSIX API on Win32, including an emulated `fork`.
> > MSYS2 is a Cygwin-derived runtime (`msys-2.0.dll`) aimed at building native Windows software, which rewrites paths and strips `\r` at the boundary to native programs.
> >
> > Follow-up: Which of the four has a copy-on-write `fork`, and why do the others not?

> [!question] L6: Predict the output of the model call below, and explain each line.
>
> ```sh
> MSYS2_ARG_CONV_EXCL='--dir=' sh msys_pathconv.sh --dir=/foo /foo //foo 'hello /foo'
> ```
>
> > [!success]- Answer
> > The output is four lines: `--dir=/foo`, `C:/msys64/foo`, `/foo`, `hello /foo`.
> > The first is excluded by prefix, so it is passed untouched.
> > The second is a rooted path under the MSYS2 root, written with forward slashes.
> > The third begins with `//` and has no later `/`, so it is an `ESCAPED_PATH`, and `ep_convert` drops one slash (the same rule that makes `cmd //c` work).
> > The fourth has whitespace before its first slash, so conversion never starts.
> >
> > Follow-up: What would change if `MSYS2_ARG_CONV_EXCL` were `*` (nothing is converted, measured), and what if it were set to the empty string (nothing is excluded: `/foo` still becomes `C:/msys64/foo`, measured)?

> [!question] L6: Why does `sed -i /pattern/d file` fail from an MSYS2 shell when `sed` is a native Windows build, and what are three fixes?
>
> > [!success]- Answer
> > The MSYS2 runtime converts the `/pattern/d` argument when it starts a non-MSYS program, because it has no `:`, `;`, space, or skip character and is therefore a rooted path.
> > The program receives `C:/msys64/pattern/d`.
> > Fixes: use the MSYS `sed` that is itself an MSYS program (no conversion); set `MSYS2_ARG_CONV_EXCL` or `MSYS_NO_PATHCONV` for the command; or put the script in a file and run `sed -f script.sed`, since file contents are never converted.
> > Doubling the slash does not work here: `//pattern/d` has a later `/`, so it is UNC and reaches `sed` unchanged as `//pattern/d`, a different script.
> >
> > Follow-up: Why does `MSYS_NO_PATHCONV=` (set to the empty string) still disable the conversion?

> [!question] L6: Debug this script, which prints `bad interpreter: /bin/sh^M` from `./deploy.sh` and an `invalid option` error for line 2 from `sh deploy.sh` after a Windows checkout.
>
> ```sh
> #!/bin/sh
> set -eu
> for f in "$@"; do
>   printf '%s\n' "$f"
> done
> ```
>
> > [!success]- Answer
> > The script text is correct; the file has CRLF endings.
> > For `./deploy.sh` the kernel reads the interpreter as `/bin/sh\r` (`load_script` trims only spaces and tabs), so `execve` fails with `ENOENT`.
> > For `sh deploy.sh` the first line is a comment, but `set -eu` followed by CR is the option string `-eu\r`, which every shell rejects (measured: bash `set: -<CR>: invalid option` and dash `Illegal option -<CR>` print the raw carriage return, while zsh prints `bad option: -^M` with a visible caret).
> > Fix the line endings (`dos2unix`, or `*.sh text eol=lf` in `.gitattributes`), not the script body.
> >
> > Follow-up: Why does the failure move from the shebang to line 2 when you run it as `sh deploy.sh`, and what does that say about how teams hide this bug?

> [!question] L6: Why can a Cygwin `fork` fail when nothing is wrong with the script?
>
> > [!success]- Answer
> > The child must have the same address space layout as the parent, but Windows has no native clone.
> > DLL base-address collisions, ASLR placing heap or stack differently, and injected DLLs (BLODA) can each prevent the layout from matching, and the guide states that occasional failures are inevitable.
> > `rebaseall` fixes the first, uninstalling the injector fixes the third, and using `spawn` or fewer forks avoids the problem.
> >
> > Follow-up: What does a shell do differently in a pipeline loop to reduce the number of `fork` calls?

> [!question] L7+: How would you design a build script that must run unchanged under Linux, macOS, WSL2, MSYS2 UCRT64, and Cygwin?
>
> > [!success]- Answer
> > Write POSIX `sh`, force LF in `.gitattributes`, and detect the environment once, preferring `$MSYSTEM` for MSYS2, `/proc/version` for WSL, and `uname -s` for Cygwin versus Linux, with `uname -s` alone insufficient for UCRT64.
> > Convert paths explicitly with `cygpath` when a native tool needs them and set `MSYS2_ARG_CONV_EXCL` per command where the heuristic misfires.
> > Avoid per-item external commands in loops.
> > Run the test suite on each environment in CI, because the seam bugs do not show up on Linux.
> >
> > Follow-up: Where would you stop and move the logic into a real language?

> [!question] L7+: How do you diagnose a team that keeps its repo under `C:\src` while building in WSL2 and complains of slow builds and lost mode bits?
>
> > [!success]- Answer
> > The tree is on the Windows file system mounted at `/mnt/c`, which is the slow path in WSL2 (Microsoft states performance across OS file systems is better in WSL1).
> > Permission bits are only stored when the drive is mounted with `metadata`, and the `umask` and `fmask` options apply only then.
> > Move the tree to the Linux home, access it from Windows through `\\wsl$`, and keep only genuinely shared artifacts on `/mnt/c`.
> > If cross-OS access dominates, WSL1 is the documented exception, with the cost of incomplete system call compatibility.
> >
> > Follow-up: What would change your recommendation, and what would you measure first?

> [!question] L7+: What can a malicious file on the Windows desktop do to a WSL2 distribution under default settings?
>
> > [!success]- Answer
> > With default settings Windows `PATH` entries are appended to `$PATH` and Windows executables run as the active Windows user, so a writable Windows directory that appears in `$PATH` can shadow commands that follow it, and anything the shell launches via interop runs with the user's Windows rights.
> > The controls are `[interop] enabled=false` and `appendWindowsPath=false` in `/etc/wsl.conf` (effective after restart), the per-session `WSLInterop` switch, and removing automount where it is not needed.
> > POSIX permission bits on `/mnt/c` are not a boundary unless `metadata` is on, and even then Windows ACLs govern.
> >
> > Follow-up: Which of these settings breaks developer workflows, and how would you phase them in?

## Related

Prerequisites: [[Elvish]]

Next: [[Choosing-a-Shell]]

See also: [[Shell-Landscape-What-Runs-Where]], [[PowerShell-Pipelines]], [[Dash-and-Bashisms]], [[Strict-POSIX-Shells-posh-and-yash]], [[Zsh-versus-POSIX]], [[Nushell]], [[Oils-and-YSH]]

## Further reading

- POSIX.1-2024 XCU 2.3, 2.6.3, 2.9.1.4, 2.9.1.6: token recognition, command substitution, command search, and non-built-in execution; the spec text behind CR handling and exit statuses 126 and 127.
- POSIX.1-2024 XBD 7.3.1 and 3.265: the `blank` class in the POSIX locale and the portable file name character set.
- MSYS2 documentation, "Filesystem Paths": the user-facing description of `cygpath`, `MSYS2_ARG_CONV_EXCL`, `MSYS2_ENV_CONV_EXCL`, and the heuristic's limits.
- msys2-runtime `winsup/cygwin/msys2_path_conv.cc`, `spawn.cc`, `environ.cc`, `path.cc`, and `uname.cc` (tag msys2-3.6.12): the actual algorithm the model in the lab follows.
- MSYS2 wiki, "How does MSYS2 differ from Cygwin?" and "Porting": the list of runtime changes and the platform identifiers.
- Cygwin User's Guide, "Highlights" and "Using Cygwin": the `fork` implementation, its failure modes, mount table, text and binary modes, and special file names.
- Microsoft Learn, WSL documentation (comparing versions, `wsl.conf`, working across file systems) and the Windows Command Line blog post on `WSLENV`: interop, automount, and environment sharing.
- WSL2-Linux-Kernel `arch/x86/configs/config-wsl` and Linux `fs/binfmt_script.c`: the kernel string that identifies WSL2 and the exact shebang parsing that makes a CR fatal.
- Microsoft Learn, `CreateProcessW`: the single command-line string and its 32,767-character limit.
- gitattributes manual: `text`, `eol`, and the `*.sh text eol=lf` rule.
