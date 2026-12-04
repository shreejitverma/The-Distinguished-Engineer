---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://git.code.sf.net/p/zsh/code"
  - "https://zsh.sourceforge.io/Doc/Release/Compatibility.html"
  - "https://zsh.sourceforge.io/Doc/Release/Options.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2019-20044"
  - "https://nvd.nist.gov/vuln/detail/CVE-2021-45444"
  - "https://nvd.nist.gov/vuln/detail/CVE-2018-7548"
  - "https://nvd.nist.gov/vuln/detail/CVE-2018-1071"
  - "https://nvd.nist.gov/vuln/detail/CVE-2018-1083"
  - "https://support.apple.com/en-us/102360"
  - "https://zsh.sourceforge.io/FAQ/zshfaq01.html"
  - "https://github.com/zsh-users/zsh/commit/c3ea1e5d52"
  - "https://github.com/zsh-users/zsh/commit/259ac472ea"
  - "https://zsh.sourceforge.io/Doc/Release/Expansion.html"
  - "https://zsh.sourceforge.io/Doc/Release/Invocation.html"
  - "https://zsh.sourceforge.io/Doc/Release/Shell-Builtin-Commands.html"
  - "https://zsh.sourceforge.io/Doc/Release/Parameters-Used-By-The-Shell.html"
  - "https://zsh.sourceforge.io/News/"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/exec.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/options.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/init.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/glob.c"
---

# Zsh versus POSIX

> [!summary] Claim
> Native Zsh departs fundamentally from the POSIX.1-2024 shell command language across word splitting, pathname generation, array indexing, pipeline subshell execution, and redirection multiplexing, prioritizing interactive convenience and safe default evaluation over POSIX conformance unless explicitly invoked or configured in Bourne/POSIX emulation mode.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- **Mechanism**: Native Zsh starts with about forty-five options set differently from its sh emulation (44 differ between `zsh -c` and `zsh --emulate sh -c`, measured on zsh 5.9.2), bypassing `$IFS` field splitting and globbing on unquoted parameter expansions, executing pipeline tails in the parent shell process, multiplexing duplicate file redirections through internal pipes, and indexing arrays from base 1 `(zsh-5.9.2 Src/options.c, optns and emulate; Src/subst.c, paramsubst; Src/exec.c, execcmd_exec)`; zsh 5.9.2 was released 2026-07-12 per the zsh News page, while macOS `/bin/zsh` and the Debian and Alpine packages are still 5.9 (as of 2026-11).
- **Rule**: Never assume a shell script runs identically under `sh` and `zsh`: unquoted expansions like `$var` remain a single argument in native Zsh but split into multiple words in POSIX shells, while unquoted wildcards like `*.txt` abort execution in Zsh if no match exists (`NOMATCH`) but pass as literal text under POSIX `(POSIX.1-2024 XCU 2.6.5, 2.6.6)`.
- **Trap**: Relying on unquoted parameter expansion safety in Zsh creates catastrophic command-injection or argument-splitting bugs when code moves to Linux containers or CI systems running `dash` or `bash` as `/bin/sh` (lab: `wordsplit`, `globsubst`).
- **Portability fact**: Invoking Zsh as `sh` (`ARGV0=sh`), passing `--emulate sh` before options, or executing `emulate -R sh` flips about forty-five options to their sh-emulation defaults (44 to 46 measured on zsh 5.9.2, depending on the starting state), yet residual differences in keyword parsing and non-standard builtins persist (as of 2026-11) `(zsh-5.9.2 Src/init.c, parseopts_setemulate)`.
- **When not to use it**: Do not use native Zsh syntax or shebangs (`#!/bin/zsh`) for core infrastructure scripts, Linux daemon wrappers, or portable open-source libraries that must execute reliably on minimal systems lacking Zsh; use strictly linted POSIX `#!/bin/sh` instead.

## Mental model

```mermaid
flowchart TD
    Inv["Invocation: zsh vs sh / emulate sh"] --> ModeCheck{"argv[0] is 'sh'<br/>or --emulate sh passed?<br/>(Src/init.c parseopts)"}
    ModeCheck -- "Yes" --> EmuSh["emulate('sh', 1, ...)<br/>about 45 options flipped to sh defaults<br/>(Src/options.c)"]
    ModeCheck -- "No" --> NativeZsh["Native Zsh Mode<br/>Interactive defaults retained<br/>(Src/options.c optns)"]

    NativeZsh --> NZ_Param["Unquoted $var<br/>SH_WORD_SPLIT=0<br/>No IFS field splitting<br/>(Src/subst.c paramsubst)"]
    NativeZsh --> NZ_Glob["Unquoted $pattern<br/>GLOBSUBST=0, NOMATCH=1<br/>No globbing; error if unmatched<br/>(Src/glob.c zglob)"]
    NativeZsh --> NZ_Redir["Multiple Redirections<br/>MULTIOS=1<br/>Forks internal tee/cat helper<br/>(Src/exec.c addfd, closemn)"]
    NativeZsh --> NZ_Pipe["Pipeline Tail<br/>Last command runs in current shell<br/>Variables persist in parent<br/>(Src/exec.c execcmd_exec)"]
    NativeZsh --> NZ_Array["Arrays<br/>1-based indexing, KSH_ARRAYS=0<br/>${arr[1]} is first element<br/>(Src/params.c getvalue)"]

    EmuSh --> ES_Param["Unquoted $var<br/>SH_WORD_SPLIT=1<br/>Splits on $IFS whitespace<br/>(POSIX.1-2024 XCU 2.6.5)"]
    EmuSh --> ES_Glob["Unquoted $pattern<br/>GLOBSUBST=1, NOMATCH=0<br/>Expands globs; literal if unmatched<br/>(POSIX.1-2024 XCU 2.6.6)"]
    EmuSh --> ES_Redir["Multiple Redirections<br/>MULTIOS=0<br/>Successive truncate-and-replace<br/>(POSIX.1-2024 XCU 2.7.2)"]
    EmuSh --> ES_Pipe["Pipeline Tail<br/>Last command runs in subshell<br/>Variables lost on exit<br/>(POSIX.1-2024 XCU 2.13)"]
    EmuSh --> ES_Array["Arrays<br/>0-based indexing, KSH_ARRAYS=1<br/>${arr[0]} is first element<br/>(Ksh compatibility)"]
```

The shell architecture branches at startup inside `parseargs()` and `parseopts_setemulate()` in `Src/init.c` based on binary invocation name or command-line options.
When invoked natively as `zsh`, the shell applies standard interactive defaults: unquoted parameter substitutions remain unsplit and unglobbed, unmatched wildcard patterns trigger immediate command aborts via `NOMATCH`, multiple redirections spawn background multiplexers via `MULTIOS`, pipelines retain the environment of their final stage in the parent shell process, and arrays index from base 1.
When invoked as `sh` or configured via `emulate -R sh`, about forty-five option flags defined in `Src/options.c` flip state to emulate POSIX semantics: unquoted substitutions undergo standard `$IFS` field splitting, wildcards expand or fall back to literal strings, multiple redirections follow POSIX truncation semantics, pipeline stages run isolated within subshells, and arrays shift to 0-based indexing.

## How it works

Zsh was written by Paul Falstad while a student at Princeton (zsh FAQ 1.1) as a shell for interactive use that draws on `ksh`, `csh`, and `tcsh`.
Because interactive terminal productivity conflicts with historic Bourne shell edge cases, Zsh intentionally broke backwards compatibility with POSIX in several foundational execution paths.

### 1. Parameter Expansion and Word Splitting

Under POSIX.1-2024 XCU 2.6.5 (Field Splitting), the shell must scan the results of unquoted parameter expansions, command substitutions, and arithmetic expansions for characters present in `$IFS`.
When IFS characters are encountered, POSIX divides the string into distinct argument fields.
In contrast, native Zsh disables `SH_WORD_SPLIT` by default.
Inside `Src/subst.c`, the function `paramsubst()` extracts variable contents directly into an internal data node without triggering delimiter tokenization unless the option `SH_WORD_SPLIT` is active or the caller specifies explicit parameter flags like `${=var}` or `${(s: :)var}`.
Consequently, an unquoted scalar variable containing internal whitespace such as `files="a.txt b.txt"` passes to `rm $files` as a single 11-byte argument in native Zsh, whereas POSIX shells split it into two distinct arguments `a.txt` and `b.txt`.

Command substitutions `$(cmd)` undergo whitespace splitting even in native Zsh, but scalar variables do not (measured on zsh 5.9.2: `f=$(echo "a b"); set -- $f` gives `$#` of 1, while `set -- $(echo a b)` splits).
This design eliminates the standard shell requirement to quote every variable expansion (`"$var"`), but it introduces severe portability failures when scripts written on macOS (where zsh is the default shell for newly created user accounts starting with macOS 10.15 Catalina, per Apple Support "Use zsh as the default shell on Mac") execute on Linux systems under `dash` or `bash`.

### 2. Pathname Expansion, Globsubst, and Nomatch

POSIX.1-2024 XCU 2.6.6 (Pathname Expansion) dictates that any unquoted word containing `*`, `?`, or `[` shall be scanned as a wildcard pattern.
If the pattern fails to match any existing directory entry, POSIX mandates that "the pattern string shall be left unchanged" (XCU 2.14.3), so the command receives it as a literal string.
Native Zsh modifies this pipeline in two fundamental ways:
First, native Zsh leaves `GLOBSUBST` disabled.
A variable containing wildcard characters (such as `p="*.c"`) does not undergo pathname expansion upon evaluation (`echo $p` outputs literal `*.c`).
In POSIX shells, `echo $p` scans the current directory and prints all matching file paths.
Second, native Zsh enables `NOMATCH` by default.
In `Src/glob.c`, the function `zglob()` scans the directory tree.
If no matches are found and `NOMATCH` is enabled, `zglob()` calls `zerr("no matches found: %s", ...)`: Zsh bypasses command execution entirely, writes `zsh: no matches found: <pattern>` to file descriptor 2, and sets the termination status to 1; a non-interactive `zsh -c` script stops at that point (measured on zsh 5.9.2: `zsh -c 'echo x*; echo after'` prints only the error and exits 1).
In POSIX shells, commands like `curl https://example.com?page=1` or `git checkout HEAD^` pass the unquoted tokens directly to the executable.
In native Zsh, the `curl` command fails immediately with `zsh: no matches found` because `?` is an active globbing operator.
The `HEAD^` form fails the same way only when `EXTENDED_GLOB` is set, because `^`, `~`, and `#` become pattern characters only under that option (zsh Options manual, `EXTENDED_GLOB`); with default options `zsh -c 'echo HEAD^'` prints `HEAD^` (measured on zsh 5.9.2), but many interactive configurations enable `EXTENDED_GLOB`.

### 3. Multiple Redirections and Multios

POSIX.1-2024 XCU 2.7.2 (Redirecting Output) specifies that redirections are evaluated strictly in left-to-right lexical order.
When multiple output redirections are applied to the same file descriptor (such as `cmd > file1.out > file2.out`), POSIX requires the shell to open and truncate `file1.out`, immediately open and truncate `file2.out`, and bind file descriptor 1 to `file2.out`.
As a result, `file1.out` is left with a length of 0 bytes, while `file2.out` receives the full output stream.
Native Zsh enables `MULTIOS` by default.
When Zsh detects multiple redirections for a single descriptor in `Src/exec.c`, the function `addfd()` records them in a `struct multio` and `closemn()` then creates an internal pipe and forks a helper process that copies the stream to every target, which the Options manual describes as performing "implicit tees or cats".
Both `file1.out` and `file2.out` receive identical copies of the stdout byte stream.
Similarly, multiple input redirections (`cmd < file1.in < file2.in`) concatenate the input files using the same helper acting as an internal `cat`.
(`spawnpipes()` in the same file is unrelated: it opens the pipes for process substitution `>(...)` and `<(...)`.)
While convenient in interactive use, `MULTIOS` breaks standard Unix idioms where `> file > /dev/null` was intended to touch a file while discarding console output, and it leaves background worker processes active until the parent stream closes.

### 4. Pipeline Execution and the Current Shell Environment

POSIX.1-2024 XCU 2.13 (Shell Execution Environment) specifies:
"each command of a multi-command pipeline is in a subshell environment; as an extension, however, any or all commands in a pipeline may be executed in the current environment."
In traditional Bourne, `dash`, `mksh`, `posh`, `yash`, BusyBox `ash`, and default `bash`, all pipeline stages are forked into child subshell processes (measured in the shell matrix).
Any side effects performed inside a pipeline stage, such as variable assignments, `cd` calls, or `read` invocations, occur within the child process and vanish when that stage exits:

```sh
printf 'payload\n' | read -r line
# In POSIX sh, $line is empty here because read executed in a child subshell
```

Native Zsh adopts the AT&T `ksh93` model: the last stage of a pipeline executes directly in the parent shell process (`lastpipe` behavior), as ksh93u+m 1.0.10 also does in the shell matrix.
Inside `Src/exec.c`, `execcmd_exec()` forks immediately for a background command or a non-final pipeline stage; for the final stage it does not fork up front, so a builtin or compound command runs in the current shell (an external command still forks to `exec`).
Instead of calling `fork(2)`, Zsh connects the upstream pipeline descriptor to stdin and executes the builtin in the current process space.
Consequently, `printf 'payload\n' | read -r line` binds `$line` in the parent shell, and its value remains accessible to subsequent commands.
When running under `zsh --emulate sh`, Zsh forks the last pipeline stage into a child subshell, restoring the common POSIX behavior and leaving the parent variable unset.
This is keyed to the emulation mode itself, not to a settable option: the fork condition in `execcmd_exec()` includes `last1 == 2 && input && EMULATION(EMULATE_SH)`.

### 5. Array Representation and Subscript Indexing

POSIX specifies no array data structures; the POSIX shell supports only positional parameters (`$1`, `$2`, ..., `$@`, `$*`).
Modern shells like `ksh93` and `bash` implemented zero-indexed arrays (`${arr[0]}`).
Native Zsh implements arrays as first-class heap structures in `Src/params.c`, but indexes them from base 1 (`KSH_ARRAYS` disabled).
In native Zsh:
- `arr=(alpha beta gamma)`
- `${arr[1]}` returns `alpha`.
- `${arr[0]}` returns the empty string.
- `${arr[-1]}` returns `gamma` (negative subscripts index backwards from the array end).
- `$arr` without subscripts expands to all array elements as distinct words.

Under `zsh --emulate sh` or when `KSH_ARRAYS` is set (the Options manual marks it `<K> <S>`; measured on zsh 5.9.2):
- `${arr[0]}` returns `alpha`.
- `${arr[1]}` returns `beta`.
- `$arr` expands only to the first element (`${arr[0]}`), matching Korn shell semantics.
- Positional parameters remain 1-based across all shells as required by POSIX (`$1` is always the first argument).

### 6. Special Built-Ins and Environment Scoping

POSIX.1-2024 XCU 2.15 categorizes fifteen commands as special built-in utilities: `break`, `:`, `continue`, `.`, `eval`, `exec`, `exit`, `export`, `readonly`, `return`, `set`, `shift`, `times`, `trap`, and `unset`.
POSIX imposes two mandatory constraints on special built-ins:
First, under POSIX.1-2024 XCU 2.9.1, variable assignments preceding a special built-in command persist in the current shell environment after the command finishes execution (`VAR=value :` permanently sets `VAR=value`).
Second, errors encountered during the execution of a special built-in (such as `. /nonexistent_file` or `shift 99`) require a non-interactive shell to terminate immediately with a non-zero exit status (the XCU 2.8.1 table: "Special built-in utility error", non-interactive shell "shall exit").
Native Zsh leaves `POSIX_BUILTINS` disabled.
Preceding variable assignments remain transient and disappear once the special built-in completes (`VAR=value :; echo $VAR` produces empty output).
Furthermore, errors in special built-ins print a diagnostic message to stderr but do not terminate a non-interactive script.
Enabling `emulate sh` activates `POSIX_BUILTINS`, enforcing environment persistence and fatal script termination for errors such as `. /nonexistent_file` (exit status 1).
The coverage is not complete: under `zsh --emulate sh -c 'shift 99; echo still'` zsh 5.9.2 prints `shift count must be <= $#` and then `still` (measured), where XCU 2.8.1 requires the shell to exit.

### 7. Null Command Handling with Redirections

POSIX.1-2024 XCU 2.9.1 defines the behavior of a simple command consisting solely of redirections with no command word (such as `> output.txt`).
POSIX requires the shell to open and configure the redirected files without invoking any external executable or builtin, acting as an implicit `:` no-op.
Native Zsh inspects the options `SH_NULLCMD` and `CSH_NULLCMD`.
When `SH_NULLCMD` is disabled, native Zsh executes the program specified by the variable `$NULLCMD` (which defaults to `cat`, looked up in `$PATH`; measured on zsh 5.9.2).
Running `> output.txt` in an interactive native Zsh terminal causes Zsh to execute `cat > output.txt`, hanging the terminal as `cat` awaits stdin.
Similarly, running `< input.txt` executes `$READNULLCMD` (defaulting to `more`; measured on zsh 5.9.2), displaying the file contents.
Under `zsh --emulate sh`, `SH_NULLCMD` is forced on, ensuring that bare redirections execute the `:` no-op without invoking external utilities.

### 8. Function Scope, Traps, and the `$0` Parameter

Under POSIX.1-2024 XCU 2.5.2 (Special Parameters), parameter `0` expands to the name of the shell or shell script, and XCU 2.9.5 (Function Definition Command) explicitly states:
"The special parameter 0 shall be unchanged."
Native Zsh enables `FUNCTION_ARGZERO` by default.
Inside any shell function, `$0` is rewritten to the name of the currently executing function; ksh93u+m, by contrast, keeps the script name inside a POSIX-style `name()` function (measured in the shell matrix).
While useful for logging and debugging, scripts porting from `bash` or `dash` that use `$0` inside a helper function to resolve the parent script path fail unexpectedly.
Under `zsh --emulate sh`, `NO_FUNCTION_ARGZERO` is enabled, preserving the script path in `$0`.

Signal traps also diverge.
POSIX defines string-based trap evaluation via the `trap` builtin (`trap 'cleanup' EXIT`), which executes within the global shell scope.
Native Zsh supports special trap functions (`TRAPEXIT() { ... }`, `TRAPINT() { ... }`).
Furthermore, native Zsh offers `LOCAL_TRAPS`, allowing functions to install temporary signal handlers that automatically restore the caller's signal dispositions upon return.
In POSIX shells, any trap installed inside a function permanently overwrites the global shell trap table.

### 9. Arithmetic Evaluation, Octals, and Floating-Point

POSIX.1-2024 XCU 2.6.4 (Arithmetic Expansion) states "Only signed long integer arithmetic is required", and as an extension allows a wider signed integer type or "a real-floating type instead of signed long as long as it does not affect the results in cases where there is no overflow".
POSIX requires the ISO C decimal, octal, and hexadecimal constants to be recognized, so an integer constant with a leading zero is octal (`010` evaluates to decimal 8).
Native Zsh implements a full IEEE 754 double-precision floating-point arithmetic engine in `Src/math.c`.
Expressions such as `$(( 1.5 * 2 ))` evaluate natively to `3.`, and Zsh supports trigonometric and mathematical functions via the `zsh/mathfunc` module.
Furthermore, native Zsh disables `OCTAL_ZEROES` by default.
Constants with leading zeros are treated as standard base-10 decimals (`$(( 010 ))` evaluates to 10); ksh93u+m 1.0.10 and mksh R59 also print `11` for the lab's `010+1` (measured in the shell matrix).
Under `zsh --emulate sh`, `OCTAL_ZEROES` is enabled, restoring POSIX octal interpretation (`$(( 010 ))` evaluates to 8, and `$(( 08 ))` triggers a numeric syntax error).
Floating-point arithmetic remains functional under Zsh sh-emulation (`$(( 1.5 * 2 ))` prints `3.`), an extension beyond the signed long arithmetic POSIX requires.

### 10. Path Lookup via `=cmd` and the Equal Token Trap

Native Zsh enables `EQUALS` by default.
In `Src/subst.c`, any unquoted word beginning with an equals sign followed by an identifier (`=command`) undergoes path expansion: Zsh searches `$PATH` and replaces the token with the absolute binary path (such as `/bin/ls`).
This feature introduces a notorious syntax trap with the `test` and `[` builtins.
When a developer writes:

```sh
[ "alpha" == "alpha" ]
```

The POSIX standard specifies `=` for string equality, but `bash` and modern utilities accept `==` as an extension.
In native Zsh, the unquoted token `==` is parsed as `=<string>` with the string being `=`.
Zsh attempts to search `$PATH` for an executable named `=`, fails to find it, prints `zsh: = not found`, and aborts execution with status 1 before the `[` command can execute.
In `zsh --emulate sh`, `EQUALS` is disabled (`NO_EQUALS`), allowing `==` to pass through as a literal argument.

### 11. Echo Builtin and Escape Sequences

POSIX.1-2024 (echo) notes that handling of `-n` or backslash escape sequences (`\n`, `\t`, `\c`) is implementation-defined, and explicitly recommends `printf` for portable scripts.
Native Zsh leaves `BSD_ECHO` disabled by default.
The Zsh `echo` builtin expands System V backslash escape sequences natively (`echo "hello\nworld"` outputs two lines) while simultaneously recognizing the `-n` flag to suppress trailing newlines.
Under `zsh --emulate sh`, `BSD_ECHO` is enabled: `echo` treats backslash sequences as literal characters unless the `-e` flag is supplied.

### 12. Background Job Scheduling Priority

POSIX does not ask the shell to change the priority of an asynchronous list, so a background process created via `&` keeps the nice value it inherits from the parent shell through `fork(2)`.
Native Zsh enables `BGNICE` by default.
Inside `Src/exec.c`, `execcmd_fork()` checks `(how & Z_ASYNC) && isset(BGNICE)` in the forked child and calls `nice(5)` to lower the process priority by five levels.
While beneficial for interactive desktop responsiveness, this automatic renicing degrades the performance of batch computational scripts executed in parallel via background workers.
Under `zsh --emulate sh`, `NO_BG_NICE` is set, leaving background process priority unchanged.

### 13. The Emulation Implementation Mechanics

Zsh implements shell emulation through a centralized state machine in `Src/options.c`.
The global table `optns[]` contains metadata flags for every option:
- `OPT_EMULATE`: the option is relevant to emulation and is reset even by a non-full `emulate`.
- `OPT_SPECIAL`: the option is protected against bulk reset.
- `OPT_BOURNE`: enabled by default in `sh` and `ksh` emulations (`OPT_KSH|OPT_SH`).
- `OPT_ALL`: enabled across all modes (`OPT_CSH|OPT_KSH|OPT_SH|OPT_ZSH`).

When Zsh is invoked as `sh`, or when `emulate -R sh` is executed, the function `emulate()` in `Src/options.c` calls `installemulation()`:

```c
/* Simplified excerpt from zsh Src/options.c (master, checked 2026-11) */
void
emulate(const char *zsh_name, int fully, int *new_emulation, char *new_opts)
{
    char ch = *zsh_name;
    if (ch == 'r')
        ch = zsh_name[1];
    if (ch == 'c')
        *new_emulation = EMULATE_CSH;
    else if (ch == 'k')
        *new_emulation = EMULATE_KSH;
    else if (ch == 's' || ch == 'b')
        *new_emulation = EMULATE_SH;
    else
        *new_emulation = EMULATE_ZSH;

    if (fully)
        *new_emulation |= EMULATE_FULLY;
    installemulation(*new_emulation, new_opts);
}
```

The helper `setemulate()` scans the option hash table and applies default states:

```c
/* Simplified excerpt from zsh Src/options.c (master, checked 2026-11) */
static void
setemulate(HashNode hn, int fully)
{
    Optname on = (Optname) hn;
    if (!(on->node.flags & OPT_ALIAS) &&
        ((fully && !(on->node.flags & OPT_SPECIAL)) ||
         (on->node.flags & OPT_EMULATE)))
        setemulate_opts[on->optno] = defset(on, setemulate_emulation);
}
```

The macro `defset(X, my_emulation)` checks bitwise whether the option is associated with the requested emulation mode.
In addition to flipping options, invoking zsh as `sh` modifies startup initialization in `Src/init.c` (zsh Invocation and Compatibility manual chapters); a runtime `emulate sh` changes only options:
- Special parameters like `status`, `argv`, `path`, and `prompt` are demoted to normal variables.
- Standard startup files (`.zshrc`, `.zshenv`) are ignored; login shells source `/etc/profile` and `$HOME/.profile`, and `$ENV` is sourced after the profile scripts if it is set on invocation.
- Shell functions can isolate emulation settings using `emulate -L sh`, which automatically enables `LOCAL_OPTIONS`, `LOCAL_PATTERNS`, and `LOCAL_TRAPS` (zsh builtins manual, `emulate`) and restores the caller's options upon function return.

## Numbers and limits

The following table provides verified operational limits, priority deltas, option counts, and architectural bounds governing Zsh and POSIX execution (as of 2026-11).

| Metric / Boundary | Native Zsh Default | Zsh (`--emulate sh`) | POSIX Standard | Source / Authority |
|---|---|---|---|---|
| Array Base Index | 1 | 0 (`KSH_ARRAYS`) | N/A (no arrays) | `Src/params.c, getvalue` |
| Background Nice Delta (`BGNICE`) | +5 | 0 | 0 (inherited) | `Src/exec.c, execcmd_fork` (`nice(5)`) |
| Options Toggled by Emulation | 0 | 44 (`--emulate sh`) to 46 (`emulate -R sh`) | N/A | Measured with `set -o` diffs on zsh 5.9.2 |
| Signal Exit Status Offset | 128 + N (143 for `SIGTERM`) | 128 + N | Greater than 128, signal identified in an implementation-defined manner | Measured on zsh 5.9.2; `POSIX.1-2024 XCU 2.8.2` |
| Parameter Substitution Rules | 25 ordered rules | 25 rules | 4 ordered steps over 7 expansions | zsh Expansion manual, "Rules"; `POSIX.1-2024 XCU 2.6` |
| Arithmetic Numeric Type | IEEE 754 Float + Int64 | IEEE 754 Float + Int64 | `signed long` required; wider integer or real-floating allowed | `Src/math.c` vs `POSIX.1-2024 XCU 2.6.4` |
| Trailing Newline Stripping in `$(...)` | All trailing `\n` stripped | All trailing `\n` stripped | All trailing `\n` stripped | `POSIX.1-2024 XCU 2.6.3` |
| Unmatched Glob Exit Status | 1 (`NOMATCH`) | 0 (passes literal) | 0 (passes literal) | Measured in lab (`nomatch`) |
| Special Builtin Error Script Exit | Continues execution | Terminates script (not for `shift`) | Terminates script | `POSIX.1-2024 XCU 2.8.1, 2.15`; measured on zsh 5.9.2 |
| Special Builtin Preceding Assignment | Transient (cleared) | Persistent (retained) | Persistent (retained) | `POSIX.1-2024 XCU 2.9.1` |
| macOS Atomic `PIPE_BUF` | 512 bytes | 512 bytes | $\ge$ 512 bytes | Measured via `getconf PIPE_BUF /` on macOS (as of 2026-11) |
| Linux Atomic `PIPE_BUF` | 4096 bytes | 4096 bytes | $\ge$ 512 bytes | Measured via `getconf PIPE_BUF /` in Debian and Alpine containers |

## Portability

The table below contrasts runtime behavior across POSIX `sh`, macOS `bash` 3.2, current `bash` 5.3, native `zsh`, `zsh --emulate sh`, `dash`, `ksh93` (ksh93u+m 1.0.10), `mksh`, `yash`, `posh`, and `BusyBox ash`.
Every cell represents behavior verified through the shell matrix or cited primary documentation.

| Shell Engine | Unquoted `$v` Split | Unquoted `$v` Glob | Unmatched Glob (`NOMATCH`) | Multi-Redirect `> a > b` | Lastpipe In Parent | Special Assign Persists | Dot Nonexistent Exits | Float Arithmetic |
|---|---|---|---|---|---|---|---|---|
| POSIX Standard | Yes (XCU 2.6.5) | Yes (XCU 2.6.6) | Literal pattern (XCU 2.14.3) | `b` only (`a` truncated) | Allowed (Subshell norm, XCU 2.13) | Yes (XCU 2.9.1) | Yes (Fatal, XCU 2.8.1) | Optional (real-floating allowed, XCU 2.6.4) |
| Native Zsh (5.9) | No | No | Error (status 1) | Duplicate (`MULTIOS` tee) | Yes (Current shell) | No (Transient) | No (Continues) | Yes (IEEE 754) |
| Zsh (`--emulate sh`) | Yes | Yes | Literal pattern | `b` only (`a` truncated) | No (Subshell) | Yes (Persistent) | Yes (Fatal) | Yes (IEEE 754) |
| macOS Bash (3.2) | Yes | Yes | Literal pattern | `b` only (`a` truncated) | No (Subshell) | No (Yes in posix mode) | No (Yes in posix mode) | No (Error) |
| Current Bash (5.3) | Yes | Yes | Literal pattern | `b` only (`a` truncated) | No (Yes if `lastpipe`) | No (Yes in posix mode) | No (Yes in posix mode) | No (Error) |
| Dash (0.5.12) | Yes | Yes | Literal pattern | `b` only (`a` truncated) | No (Subshell) | Yes (Persistent) | Yes (Fatal) | No (Error) |
| ksh93 (93u+m) | Yes | Yes | Literal pattern | `b` only (`a` truncated) | Yes (Current shell) | Yes (Persistent) | Yes (Fatal) | Yes (prints `3`) |
| Mksh (R59) | Yes | Yes | Literal pattern | `b` only (`a` truncated) | No (Subshell) | Yes (Persistent) | Yes (Fatal) | No (Error) |
| Yash (2.58) | Yes | Yes | Literal pattern | `b` only (`a` truncated) | No (Subshell) | Yes (Persistent) | Yes (Fatal) | Yes (prints `3`) |
| Posh (0.14) | Yes | Yes | Literal pattern | `b` only (`a` truncated) | No (Subshell) | Yes (Persistent) | Yes (Fatal) | No (Error) |
| BusyBox Ash (1.37) | Yes | Yes | Literal pattern | `b` only (`a` truncated) | No (Subshell) | Yes (Persistent) | Yes (Fatal) | No (Error) |

## Worked example

The following script, located in the repository under [lab](../labs/06-zsh-versus-posix/), probes the primary architectural divergence axes between native Zsh and POSIX sh.

```sh
#!/bin/sh
# zsh_posix_divergence.sh: Probe architectural divergences between native Zsh and POSIX sh.
# Probes word splitting, glob substitution, nomatch, multios, lastpipe,
# special builtin assignment scope, functionargzero, and arithmetic octal evaluation.

set -e

mode="${1:-all}"
tmpdir="${2:-}"

if [ -z "$tmpdir" ]; then
  tmpdir=$(mktemp -d 2>/dev/null || mktemp -d -t 'zsh_posix_lab')
  trap 'rm -rf "$tmpdir"' EXIT INT TERM
fi

probe_wordsplit() {
  v="alpha beta gamma"
  # shellcheck disable=SC2086,SC2248 # intentional unquoted expansion to test field splitting
  set -- $v
  printf 'wordsplit: count=%d args=<%s>\n' "$#" "$*"
}

probe_globsubst() {
  mkdir -p "$tmpdir/globtest"
  touch "$tmpdir/globtest/file1" "$tmpdir/globtest/file2"
  pattern="$tmpdir/globtest/file*"
  # shellcheck disable=SC2086,SC2248 # intentional unquoted expansion to test pathname expansion
  set -- $pattern
  printf 'globsubst: count=%d\n' "$#"
  rm -rf "$tmpdir/globtest"
}

probe_nomatch() {
  # Evaluated in a subshell because native zsh aborts the command on nomatch
  probe_rc=0
  # shellcheck disable=SC2034 # discarded output from eval probe
  res=$(eval 'set -- "$tmpdir"/nonexistent_glob_target_*' 2>/dev/null) || probe_rc=$?
  if [ "$probe_rc" -ne 0 ]; then
    printf 'nomatch: error (status=%d)\n' "$probe_rc"
  else
    printf 'nomatch: literal\n'
  fi
}

probe_multios() {
  f1="$tmpdir/multi1.out"
  f2="$tmpdir/multi2.out"
  rm -f "$f1" "$f2"
  # In native zsh MULTIOS duplicates stdout; in POSIX sh the second redirection replaces the first
  eval 'printf "%s\n" "payload" > "$f1" > "$f2"'
  s1=$(wc -c <"$f1" | tr -d ' ')
  s2=$(wc -c <"$f2" | tr -d ' ')
  printf 'multios: file1_bytes=%s file2_bytes=%s\n' "$s1" "$s2"
  rm -f "$f1" "$f2"
}

probe_lastpipe() {
  line=""
  # shellcheck disable=SC2030,SC2031 # intentional test of lastpipe subshell execution
  printf '%s\n' "stream_data" | read -r line
  # shellcheck disable=SC2031 # intentional test of lastpipe subshell execution
  if [ -n "$line" ]; then
    printf 'lastpipe: current_shell (%s)\n' "$line"
  else
    printf 'lastpipe: subshell (empty)\n'
  fi
}

probe_special() {
  ASSIGN_TEST=""
  ASSIGN_TEST="retained" :
  if [ "$ASSIGN_TEST" = "retained" ]; then
    printf 'special_builtin: persistent\n'
  else
    printf 'special_builtin: transient\n'
  fi
}

probe_funczero() {
  inner_func() {
    printf '%s\n' "$0"
  }
  zval=$(inner_func)
  case $zval in
    inner_func) printf 'funczero: function_name (%s)\n' "$zval" ;;
    *) printf 'funczero: script_name (%s)\n' "${zval##*/}" ;;
  esac
}

probe_arithoctal() {
  m="010"
  val=$((m + 1))
  printf 'arith_octal: 010+1=%d\n' "$val"
}

case $mode in
  wordsplit) probe_wordsplit ;;
  globsubst) probe_globsubst ;;
  nomatch) probe_nomatch ;;
  multios) probe_multios ;;
  lastpipe) probe_lastpipe ;;
  special) probe_special ;;
  funczero) probe_funczero ;;
  arithoctal) probe_arithoctal ;;
  all)
    probe_wordsplit
    probe_globsubst
    probe_nomatch
    probe_multios
    probe_lastpipe
    probe_special
    probe_funczero
    probe_arithoctal
    ;;
  *)
    printf 'unknown mode: %s\n' "$mode" >&2
    exit 1
    ;;
esac
```

Executing this probe under native `zsh` outputs:

```
wordsplit: count=1 args=<alpha beta gamma>
globsubst: count=1
nomatch: error (status=1)
multios: file1_bytes=8 file2_bytes=8
lastpipe: current_shell (stream_data)
special_builtin: transient
funczero: function_name (inner_func)
arith_octal: 010+1=11
```

Executing the identical script under `zsh --emulate sh` (or `dash`) outputs:

```
wordsplit: count=3 args=<alpha beta gamma>
globsubst: count=2
nomatch: literal
multios: file1_bytes=0 file2_bytes=8
lastpipe: subshell (empty)
special_builtin: persistent
funczero: script_name (zsh_posix_divergence.sh)
arith_octal: 010+1=9
```

## Pitfalls

> [!warning] Unquoted Variable Complacency Across Shells
> Trigger: Omitting double quotes around variable expansions (`rm -rf $target_dir` or `process $filepath`) during local development on macOS where native Zsh is the default shell.
> Symptom: On macOS running native Zsh, a directory path with spaces like `target_dir="/tmp/build output"` remains a single argument, and the command executes safely.
> When the identical script deploys to a Linux production container running Debian `dash` or Alpine BusyBox `ash`, POSIX field splitting divides the argument into `/tmp/build` and `output`, leading to accidental deletion of the wrong directory tree or catastrophic path truncation.
> Fix: Enforce the universal quoting rule: always double-quote parameter expansions (`"$target_dir"`) in every script, regardless of the local workstation shell.

> [!warning] The `NOMATCH` CI Pipeline Failure
> Trigger: Passing unquoted URL query strings or regex tokens containing `?`, `*`, or `[` in scripts executed by Zsh, or Git revisions containing `^` or `~` when `EXTENDED_GLOB` is set (for example, `curl https://api.service.internal/v1?user=test` or, with `EXTENDED_GLOB`, `git diff HEAD^`).
> Symptom: Under POSIX `sh` or `bash`, the shell passes the literal string to `curl` or `git`.
> In native Zsh, pattern evaluation fails to find a matching file in the local filesystem, writes `zsh: no matches found` to stderr, and immediately aborts script execution with status 1.
> Fix: Always quote URL arguments and Git revision specifiers (`"https://..."`, `'HEAD^'`), or disable `NOMATCH` explicitly using `setopt NONOMATCH` or `unsetopt NOMATCH`.

> [!warning] The `MULTIOS` File Descriptor Leak and Multiplexing Surprise
> Trigger: Chaining multiple output redirections to touch a file while discarding output (`cmd > output.log > /dev/null`).
> Symptom: Under POSIX `sh`, `output.log` is opened, truncated to 0 bytes, and stdout is redirected exclusively to `/dev/null`.
> In native Zsh, `MULTIOS` forks an internal helper process (zsh itself running a tee loop, not the `tee` binary), sending the full stdout stream to both `output.log` and `/dev/null`.
> Furthermore, if the pipeline terminates abruptly, the internal multio helper can retain open file descriptors, causing descriptor leaks or holding filesystem locks.
> Fix: Separate the two intents (`: > output.log; cmd > /dev/null`; a bare `> output.log` would run `$NULLCMD` in native Zsh), or explicitly disable the option via `unsetopt MULTIOS`.

> [!warning] The Subshell Pipeline Trap (`lastpipe`)
> Trigger: Populating variables within the final stage of a pipeline (`fetch_metrics | while read -r line; do count=$((count + 1)); done`).
> Symptom: The code functions perfectly when tested interactively or in native Zsh scripts because the last pipeline stage executes in the current shell process.
> When deployed to standard POSIX environments (`dash`, `posh`, default `bash`), the `while` loop runs in a child subshell, and `$count` reverts to its original value upon loop exit, causing silent zero-accounting errors.
> Fix: In portable `sh`, keep the consumer and every use of its variables inside one group (`fetch_metrics | { while read -r line; do count=$((count + 1)); done; printf '%s\n' "$count"; }`) or redirect from a temporary file; process substitution (`done < <(fetch_metrics)`) works only in bash, zsh, and ksh93, not in `dash` or `posh`.

> [!warning] Array Subscript Base Index Off-by-One
> Trigger: Accessing the first element of an array using `${array[0]}` in native Zsh scripts.
> Symptom: In `bash` and `ksh`, `${array[0]}` returns the first element.
> In native Zsh, arrays are 1-indexed by default (`KSH_ARRAYS` off): `${array[0]}` returns an empty string, and the first element resides at `${array[1]}`.
> Code porting between shells misses the first element entirely and shifts every index by one.
> Fix: When writing native Zsh, index from 1; when writing cross-shell scripts, avoid arrays completely or enforce `setopt KSH_ARRAYS`.

> [!warning] Special Builtin Error Termination Bypass
> Trigger: Assuming a script will abort if a special builtin fails (such as `. /etc/config/missing.env` or `shift 100`).
> Symptom: Under POSIX `sh` and `dash`, failure of a special builtin immediately terminates a non-interactive script with a non-zero exit code.
> In native Zsh, `POSIX_BUILTINS` is off by default: Zsh emits a warning on stderr and continues executing subsequent lines, potentially operating on uninitialized configuration.
> Fix: Explicitly check the return code of special builtins (`. /path/to/env || exit 1`), or enable `setopt POSIX_BUILTINS` (which in zsh 5.9.2 still does not make a failed `shift` fatal, as measured).

## Security and robustness

Architectural divergences between Zsh and POSIX introduce distinct security boundaries and attack vectors.

### 1. Privilege Lowering and Saved UID Restoration (CVE-2019-20044)

In standard POSIX environments, when a setuid binary drops privileges, it invokes `setresuid(ruid, ruid, ruid)` to permanently overwrite the real, effective, and saved user IDs.
Prior to version 5.8, Zsh contained a privilege-dropping flaw cataloged as CVE-2019-20044 (NVD, published 2020-02-24).
When Zsh unset the `PRIVILEGED` option (`--no-PRIVILEGED`), it adjusted effective UID and GID to match the real UID, but failed to overwrite the saved UID; the unset path is in `dosetopt()` in `Src/options.c`, which since the fix requires `setresgid()` and `setresuid()`.
An attacker able to execute commands inside a dropped-privilege Zsh instance could run `MODULE_PATH=/dir/with/module zmodload` with a module that calls `setuid()` to restore the saved UID, regaining the original privileges (NVD).
Hardened scripts running setuid must verify credential dropping via POSIX system calls rather than relying on shell option toggling.

### 2. Prompt Injection via PROMPT_SUBST (CVE-2021-45444)

Zsh provides `PROMPT_SUBST`, an option that evaluates parameter expansions, command substitutions, and arithmetic expansions within prompt strings (`PS1`).
Under CVE-2021-45444 (zsh before 5.8.1, NVD published 2022-02-14), the argument of a prompt sequence such as `%F` underwent recursive `PROMPT_SUBST` expansion; the color-argument parsing lives in `parsecolorchar()` in `Src/prompt.c`, and the upstream fix (zsh commit c3ea1e5d52, "security/41") disables `PROMPT_SUBST` and `PROMPT_BANG` while that function expands the `%F` and `%K` arguments.
If an attacker could control a command output rendered inside an interactive prompt (such as a malicious Git branch name or directory name containing backticks or `$()`), Zsh evaluated the untrusted string as code, leading to arbitrary command execution within the user's shell session.
POSIX requires only parameter expansion and exclamation-mark expansion of `PS1`, and leaves it unspecified whether command substitution or arithmetic expansion also applies (XCU 2.5.3), so a strictly portable shell need not evaluate code embedded in a prompt variable.
Defensive Zsh configurations must run zsh 5.8.1 or later and sanitize untrusted terminal strings (for example by quoting with the `${(q)...}` flag or doubling `%` characters) before injecting them into prompt variables.

### 3. Buffer Overflows in Interactive Subsystems (CVE-2018-1071, CVE-2018-1083)

Native Zsh incorporates an extensive completion and path hashing subsystem absent in minimal POSIX shells.
These complex C subsystems have historically introduced memory safety vulnerabilities:
- CVE-2018-1071 (zsh through 5.4.2): A stack-based buffer overflow in `Src/exec.c` within `hashcmd()` allowed local denial of service (NVD).
- CVE-2018-1083 (zsh before 5.4.2-test-1): A buffer overflow in the autocomplete functionality enabled code execution when a user autocompleted a specially crafted directory path (NVD); the fix (zsh commit 259ac472ea, "42519, CVE-2018-1083") adds bounds checks on the `PATH_MAX`-sized path buffer in `gen_matches_files()` in `Src/Zle/compctl.c`.
- CVE-2018-7548 (zsh through 5.4.2): A NULL pointer dereference in `Src/subst.c` when using `${(PA)...}` on an empty array result (NVD).

Production infrastructure and container execution environments benefit significantly from using lightweight, minimal POSIX shells like `dash` or BusyBox `ash`, which omit Zsh's massive interactive code surface.

### 4. Safe Emulation Pattern in Reusable Libraries

When an engineering team maintains shell functions that must operate reliably inside Zsh while preserving POSIX semantics, functions should establish scoped emulation at entry:

```zsh
portable_helper() {
  # Localize options to prevent polluting caller environment
  emulate -L sh
  setopt LOCAL_TRAPS

  # Standard POSIX parameter expansion and field splitting now apply
  var="first second third"
  set -- $var
  printf 'Arg count: %d\n' "$#"
}
```

The flag `-L` instructs `emulate` to turn on `LOCAL_OPTIONS`, `LOCAL_PATTERNS`, and `LOCAL_TRAPS`, so the explicit `setopt LOCAL_TRAPS` above is redundant but harmless.
When `portable_helper` returns, Zsh automatically restores the caller's option table, isolating emulation state.

## The principal's view

The decision between native Zsh and POSIX `sh` is an architectural choice between interactive operator velocity and programmatic infrastructure stability.

Paul Falstad's core insight when designing Zsh was that Bourne shell word splitting and pathname expansion on unquoted variables were historic design mistakes for interactive terminal sessions.
In an interactive shell, an engineer typing `$my_file` almost never wants an embedded space to blow up into separate arguments.
Zsh's default `SH_WORD_SPLIT=0` and `GLOBSUBST=0` represent a safer, more intuitive programming model for humans.

However, that interactive ergonomic advantage becomes a liability in production engineering:
1. **The Principle of Least Surprise**: Production scripts are executed by machines, not humans.
Automated CI runners, deployment containers, and Kubernetes init containers run minimal POSIX shells (`dash` on Ubuntu/Debian, `ash` on Alpine).
A script developed on a macOS laptop under native Zsh that omits double quotes will succeed locally and fail destructively in production.
2. **Attack Surface and Binary Footprint**: A standard POSIX shell like `dash` compiles to about 195 KiB (`/bin/dash` is 199256 bytes in Debian on aarch64, dash 0.5.12) and links only to `libc`.
Native Zsh is an 858 KiB `/bin/zsh` plus about 3 MiB of dynamic modules (`zsh/zle`, `zsh/complete`, `zsh/mathfunc`) in the same Debian image, linking to `libtinfo` and `libcap` (Alpine: `libncursesw` and `libcap`) (measured, as of 2026-11).
Using Zsh for container orchestration or embedded initialization wastes memory and expands the attack surface.
3. **When to migrate**:
   - Write **POSIX `#!/bin/sh`** for system boot scripts, container entrypoints, CI/CD pipelines, and open-source packages requiring universal portability.
     Validate them under `dash`, `shellcheck`, and strict CI matrix runners.
   - Write **native Zsh (`#!/bin/zsh`)** for developer productivity tools, interactive command-line plugins, macOS workstation automation, and complex local build orchestrators leveraging Zsh glob qualifiers (`*(.om[1])`) and line editor widgets.
   - Migrate to **Python, Go, or Rust** the moment a script requires structured data parsing (JSON/YAML), floating-point calculations, complex associative data structures, network sockets, or concurrency beyond simple background worker pools.

## Interview questions

> [!question] L5: Why does `v="a b c"; set -- $v; echo $#` output 1 in native Zsh but 3 in dash and bash?
>
> > [!success]- Answer
> > POSIX.1-2024 XCU 2.6.5 mandates that unquoted parameter expansions undergo field splitting using the delimiters defined in `$IFS`.
> > Native Zsh leaves the option `SH_WORD_SPLIT` disabled by default, evaluating unquoted scalar parameters directly as single arguments without scanning for whitespace delimiters.
> > Under `dash`, `bash`, or `zsh --emulate sh`, `SH_WORD_SPLIT` is active, causing the three space-separated tokens to expand into three distinct positional parameters.
> >
> > Follow-up: How can you force native Zsh to perform field splitting on a specific unquoted variable expansion without modifying global shell options?

> [!question] L6: Predict the output and explain the mechanism:
> ```zsh
> echo "test" > out1.txt > out2.txt
> cat out1.txt
> ```
> How does the output differ between native Zsh and POSIX `sh`?
>
> > [!success]- Answer
> > In native Zsh, `out1.txt` contains `test\n` (5 bytes).
> > Native Zsh enables `MULTIOS` by default, which detects multiple output redirections on file descriptor 1, spawns an internal `pipe(2)` worker, and forks an asynchronous helper process (zsh itself, not the `tee` binary) to write identical byte streams to both `out1.txt` and `out2.txt`.
> > Under POSIX `sh`, `out1.txt` contains 0 bytes.
> > POSIX.1-2024 XCU 2.7.2 evaluates redirections from left to right; the shell opens and truncates `out1.txt`, immediately opens and truncates `out2.txt`, binds descriptor 1 exclusively to `out2.txt`, and leaves `out1.txt` truncated at 0 bytes.
> >
> > Follow-up: What operational risk does `MULTIOS` introduce when a background process terminates abruptly while writing to multiple targets?

> [!question] L6: Why does `printf 'data\n' | read -r line; echo "<$line>"` print `<data>` in native Zsh but `<>` in dash and default bash?
>
> > [!success]- Answer
> > In native Zsh, the final stage of a multi-command pipeline executes in the parent shell process (`lastpipe` behavior) inside `Src/exec.c`.
> > Because `read` runs in the current process space rather than a subshell, the assignment to `line` persists into subsequent commands.
> > Under `dash`, POSIX `sh`, and default `bash`, all pipeline stages execute in isolated child subshells created via `fork(2)`.
> > The variable `line` is populated inside the child process and destroyed upon subshell exit, leaving `line` unassigned in the parent shell.
> >
> > Follow-up: In which POSIX specification section is pipeline execution environment defined, and what latitude does POSIX grant implementations regarding the final stage?

> [!question] L6: Debug this script: An engineer ports a utility from bash to native Zsh:
> ```zsh
> #!/bin/zsh
> items=("apple" "banana" "cherry")
> for i in {0..2}; do
>   echo "Item $i: ${items[$i]}"
> done
> ```
> What does this print in native Zsh, and how do you fix it?
>
> > [!success]- Answer
> > It prints `Item 0: ` (empty string), `Item 1: apple`, and `Item 2: banana`, omitting `cherry` entirely.
> > Native Zsh uses 1-based array indexing by default (`KSH_ARRAYS` off), meaning `${items[0]}` is unassigned and the array elements span indices 1 through 3.
> > To fix it while maintaining native Zsh idioms, iterate over the elements directly (`for x in "${items[@]}"`), or iterate indices from 1 to `${#items}` (`for i in {1..3}`).
> > Alternatively, set `setopt KSH_ARRAYS` at the top of the script to restore 0-based indexing.
> >
> > Follow-up: What does unindexed `$items` expand to in native Zsh versus Korn shell (`ksh93`)?

> [!question] L6: Why does `[ "val" == "val" ]` fail with `zsh: = not found` in native Zsh while succeeding in bash?
>
> > [!success]- Answer
> > Native Zsh enables the `EQUALS` option by default.
> > When the parser encounters an unquoted word starting with an equals sign, `Src/subst.c` attempts to perform command path expansion by searching `$PATH` for an executable matching the text following `=`.
> > In the token `==`, the leading `=` triggers path expansion for a command named `=`.
> > Because no executable named `=` exists in `$PATH`, Zsh emits an error diagnostic and aborts command execution before `[` can evaluate arguments.
> > In `bash`, `EQUALS` does not exist; `==` is passed as a literal string argument to the `[` builtin, which accepts `==` as an extension for `=`.
> >
> > Follow-up: How do you make string equality portable across all POSIX and Zsh shells without quoting flags?

> [!question] L7: Explain how Zsh implements shell emulation internally in `Src/options.c`, and why `emulate -R sh` does not provide 100% bug-for-bug POSIX compliance.
>
> > [!success]- Answer
> > Zsh implements emulation by tagging every option in `optns[]` in `Src/options.c` with the emulations (`OPT_CSH`, `OPT_KSH`, `OPT_SH`, `OPT_ZSH`) in which it defaults on, plus `OPT_EMULATE` and `OPT_SPECIAL` flags; switching from native zsh to sh flips about forty-five of them (44 to 46 measured on zsh 5.9.2).
> > When `emulate('sh', 1, ...)` executes, `installemulation()` scans the option table and overrides non-special options to match Bourne defaults (`SH_WORD_SPLIT`, `GLOBSUBST`, `POSIX_BUILTINS`, `KSH_ARRAYS`, `NO_MULTIOS`, `NO_NOMATCH`).
> > Separately, when the binary is invoked as `sh`, startup in `Src/init.c` sources `/etc/profile` and `$HOME/.profile` for login shells instead of the zsh startup files.
> > However, complete POSIX compliance is impossible because emulation does not alter core lexer and parser grammars compiled into `Src/parse.c`.
> > Certain Zsh reserved keywords, extended parameter flag syntax (`${(...)var}`), floating-point arithmetic evaluation, and non-standard builtin utilities remain active in the binary regardless of emulation state.
> >
> > Follow-up: How does `emulate -L sh` inside a shell function prevent side effects from leaking into the parent environment?

> [!question] L7: Under what conditions does an error in a special built-in command exit a shell script, and how does native Zsh differ from POSIX.1-2024 XCU 2.15?
>
> > [!success]- Answer
> > POSIX.1-2024 XCU 2.8.1 and 2.15 mandate that an error in any special built-in utility (`break`, `:`, `continue`, `.`, `eval`, `exec`, `exit`, `export`, `readonly`, `return`, `set`, `shift`, `times`, `trap`, `unset`) executing in a non-interactive shell must cause the shell to exit immediately with a non-zero status.
> > For example, `. /missing_file` or `shift 99` when `$#` is 0 terminates a POSIX shell script.
> > Native Zsh disables `POSIX_BUILTINS` by default, treating special built-ins like regular built-ins: an error writes a diagnostic to stderr, sets `$?` to non-zero, but permits the non-interactive script to continue executing subsequent commands.
> > Only when `POSIX_BUILTINS` is explicitly enabled (or via `emulate sh`) does Zsh abort the script on special builtin failure, and even then zsh 5.9.2 continues after a failed `shift 99` (measured), so the conformance is partial.
> >
> > Follow-up: How does POSIX treat variable assignments preceding special built-ins compared to regular commands?

> [!question] L7+: Analyze the security and operational failure modes that occurred when macOS transitioned its default login shell from bash 3.2 to Zsh in macOS 10.15 Catalina.
>
> > [!success]- Answer
> > The transition exposed three critical failure modes across enterprise developer environments:
> > First, shell code that runs inside the interactive login shell itself (snippets moved from `.bash_profile` into `.zshrc`, `source`d helper scripts, aliases, and functions) began running under native Zsh.
> > Code relying on unquoted `$FLAGS` word splitting passed combined arguments as single tokens, breaking compiler flags and CLI invocations.
> > A stand-alone script without a shebang was not affected: when `execve(2)` fails with `ENOEXEC`, zsh hands the file to `/bin/sh` (`zexecve()` in `Src/exec.c`; measured on macOS, where such a script reports `BASH_VERSION` 3.2.57 and no `ZSH_VERSION`).
> > Second, developer aliases and Makefile targets using unquoted query parameters (`curl http://...?a=1`), or Git revision symbols (`git reset HEAD^`) in configurations that enable `EXTENDED_GLOB`, crashed due to Zsh's `NOMATCH` option.
> > Third, shell configuration scripts exporting dynamic prompt logic suffered command injection vulnerabilities under `PROMPT_SUBST` (CVE-2021-45444) when formatting untrusted Git branches.
> > The migration demonstrated that shell choice is not an interchangeable user preference, but a foundational runtime interface requiring explicit shebang pinning and defensive coding.
> >
> > Follow-up: What heuristic does `Src/init.c` use to detect emulation mode when Zsh is executed through `su` or a symlink?

## Related

Prerequisites: [[Shell-Landscape-What-Runs-Where]]

Next: [[Zsh-Expansion-Flags]]

See also: [[Zsh-Emulation-Modes]], [[Zsh-Glob-Qualifiers]], [[Field-Splitting-and-IFS]], [[Pathname-Expansion]], [[Bash-POSIX-Mode]], [[Dash-and-Bashisms]], [[Subshells-and-the-Execution-Environment]], [[Special-Built-ins-versus-Utilities]]

Across the vault: [[POSIX-sh-Bash-Zsh-and-Fish-Compared]].

## Further reading

- [POSIX.1-2024 Shell Command Language (XCU 2)](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): The authoritative international standard governing portable shell syntax, field splitting, parameter expansion, and execution environments.
- [Zsh Source Code Repository](https://git.code.sf.net/p/zsh/code): Primary C source code implementing Zsh options, substitution algorithms, and emulation state machines in `Src/options.c` and `Src/subst.c`.
- [Zsh Release Manual: Compatibility Chapter](https://zsh.sourceforge.io/Doc/Release/Compatibility.html): Official maintainer documentation detailing differences between native Zsh, Bourne `sh`, and Korn shell `ksh`.
- [Zsh Release Manual: Options Reference](https://zsh.sourceforge.io/Doc/Release/Options.html): Comprehensive reference cataloging every shell option, default state, and emulation group.
- [NVD CVE-2019-20044 Detail](https://nvd.nist.gov/vuln/detail/CVE-2019-20044): National Vulnerability Database record detailing Zsh privilege dropping failure and saved UID restoration.
- [NVD CVE-2021-45444 Detail](https://nvd.nist.gov/vuln/detail/CVE-2021-45444): National Vulnerability Database record analyzing prompt injection and code execution via `PROMPT_SUBST`.
