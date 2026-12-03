---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "The Open Group, IEEE Std 1003.1-2024 (POSIX.1-2024), Shell Command Language, chapter 2 (sections 2.2.3, 2.3, 2.8.2, 2.9.2, 2.9.3.1, 2.11, 2.12), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "The Open Group, IEEE Std 1003.1-2024, Base Definitions chapter 11, General Terminal Interface (11.1.3 The Controlling Terminal, 11.1.4 Terminal Access Control, 11.2.5 Local Modes), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap11.html"
  - "The Open Group, IEEE Std 1003.1-2024, Base Definitions chapter 3 (3.247 Orphaned Process Group), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap03.html"
  - "The Open Group, IEEE Std 1003.1-2024, setpgid(), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/setpgid.html"
  - "The Open Group, IEEE Std 1003.1-2024, tcsetpgrp(), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/tcsetpgrp.html"
  - "The Open Group, IEEE Std 1003.1-2024, tcsetattr(), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/tcsetattr.html"
  - "The Open Group, IEEE Std 1003.1-2024, waitpid(), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/waitpid.html"
  - "The Open Group, IEEE Std 1003.1-2024, exec family, IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html"
  - "The Open Group, IEEE Std 1003.1-2024, _Exit() and exit(), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/_Exit.html"
  - "The Open Group, IEEE Std 1003.1-2024, fork(), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/fork.html"
  - "The Open Group, IEEE Std 1003.1-2024, kill(), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/kill.html"
  - "The Open Group, IEEE Std 1003.1-2024, sigaction() (SA_NOCLDSTOP, SA_RESTART), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/sigaction.html"
  - "The Open Group, IEEE Std 1003.1-2024, setsid(), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/setsid.html"
  - "The Open Group, IEEE Std 1003.1-2024, posix_spawn(), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/posix_spawn.html"
  - "The Open Group, IEEE Std 1003.1-2024, System Interfaces chapter 2 (2.4.3 signal actions, async-signal-safe function table), IEEE and The Open Group, 2024, https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html"
  - "Free Software Foundation, The GNU C Library Reference Manual for version 2.44, 29.5.2 Initializing the Shell, 29.5.3 Launching Jobs, 29.5.4 Foreground and Background, 29.5.5 Stopped and Terminated Jobs, sourceware.org, 2026, https://sourceware.org/glibc/manual/latest/html_node/Implementing-a-Shell.html"
  - "Linux kernel developers, drivers/tty/tty_jobctrl.c (__tty_check_change, tiocspgrp, session_of_pgrp), Linux kernel source tree master branch, 2026, https://github.com/torvalds/linux/blob/master/drivers/tty/tty_jobctrl.c"
  - "Linux kernel developers, kernel/sys.c (setpgid system call) and kernel/fork.c (copy_mm, dup_mm), Linux kernel source tree master branch, 2026, https://github.com/torvalds/linux/blob/master/kernel/sys.c"
  - "Linux kernel developers, mm/mmap.c (dup_mmap), Linux kernel source tree master branch, 2026, https://github.com/torvalds/linux/blob/master/mm/mmap.c"
  - "GNU C Library developers, sysdeps/unix/sysv/linux/spawni.c and NEWS, GitHub mirror of glibc master, 2026, https://github.com/bminor/glibc/blob/master/sysdeps/unix/sysv/linux/spawni.c"
  - "Free Software Foundation, The GNU C Library Reference Manual for version 2.44, 29.5.2 Initializing the Shell and 29.5.3 Launching Jobs, sourceware.org, 2026, https://sourceware.org/glibc/manual/latest/html_node/Launching-Jobs.html"
  - "Linux kernel developers, Documentation/admin-guide/cgroup-v2.rst at tag v5.13 (no cgroup.kill), Linux kernel source tree, 2021, https://github.com/torvalds/linux/blob/v5.13/Documentation/admin-guide/cgroup-v2.rst"
  - "Linux kernel developers, Documentation/admin-guide/cgroup-v2.rst at tags v5.13 and v5.14 (cgroup.kill, Delegation Containment), Linux kernel source tree, 2021, https://github.com/torvalds/linux/blob/v5.14/Documentation/admin-guide/cgroup-v2.rst"
  - "Linux kernel developers, include/uapi/linux/wait.h and include/uapi/asm-generic/signal.h, Linux kernel source tree master branch, 2026, https://github.com/torvalds/linux/blob/master/include/uapi/linux/wait.h"
  - "GNU C Library developers, sysdeps/unix/sysv/linux/spawni.c (posix_spawn on Linux), glibc source master branch, 2026, https://sourceware.org/git/?p=glibc.git;a=blob;f=sysdeps/unix/sysv/linux/spawni.c"
  - "GNU C Library developers, NEWS (releases 2.24 and 2.35), glibc source master branch, 2026, https://sourceware.org/git/?p=glibc.git;a=blob;f=NEWS"
  - "Michael Kerrisk et al., pipe(7), Linux man-pages project, 2026, https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "Michael Kerrisk et al., execve(2), Linux man-pages project, 2026, https://man7.org/linux/man-pages/man2/execve.2.html"
  - "Michael Kerrisk et al., setpgid(2), Linux man-pages project, 2026, https://man7.org/linux/man-pages/man2/setpgid.2.html"
  - "Apple Inc., macOS 27.3 SDK headers sys/signal.h, sys/wait.h, sys/syslimits.h, sys/spawn.h, spawn.h, and libsystem_kernel.tbd, Xcode SDK, 2026, local file MacOSX.sdk/usr/include"
  - "Michael Kerrisk, The Linux Programming Interface, chapters 20-22, 27, and 34, No Starch Press, 2010, https://man7.org/tlpi/"
  - "W. Richard Stevens and Stephen A. Rago, Advanced Programming in the UNIX Environment, 3rd edition, chapters 9 and 10, Addison-Wesley, 2013, https://www.pearson.com/en-us/subject-catalog/p/advanced-programming-in-the-unix-environment/P200000003314"
---

# Capstone: POSIX-Compatible Unix Shell with Job Control

> [!summary] Scope
> This capstone playbook guides the construction of a Unix shell core in C11 (the lab language; the structure ports directly to Rust or C++) supporting pipeline orchestration, file descriptor redirection, and terminal job control.
> It covers command parsing into a pipeline structure, fork/execvp and posix_spawn execution, pipe setup, and the SIGCHLD-safe job table.
> It details process group management, controlling terminal synchronization via tcsetpgrp, foreground/background job state machines, and asynchronous signal handling for SIGINT, SIGTSTP, and SIGCHLD.

> [!summary] Claim:
> Job control is a contract between three parties: the shell, the kernel's process-group and session bookkeeping, and the terminal driver that decides which process group may read and write the terminal.
> The shell keeps its half by making every pipeline one process group, moving the terminal's foreground group with `tcsetpgrp`, and learning about stops and exits through `waitpid` with `WUNTRACED`.
> Almost every classic bug (the frozen shell, the hung pipeline, the job that ignores Ctrl+C, the zombie, the lost status) is a violation of one ordering rule in that contract, and each rule below ends with a check that fails when the rule is broken.

Lexing, word splitting, and parameter expansion mechanisms are owned by [[Shell-Parsing-Tokenization-and-Expansion-Order]].
Pipeline file descriptor plumbing, subshells, and process substitutions are owned by [[Pipelines-Subshells-Redirection-and-Process-Substitution]].
Process groups, session leadership, and signal routing are owned by [[Signals-Process-Groups-Sessions-and-Job-Control]] and [[TTYs-PTYs-and-Line-Discipline]].
Minimal educational shell prototypes are explored in [[Rebuild-a-Minimal-Shell-With-Job-Control]].
This capstone playbook synthesizes these foundations into a small interactive-capable shell with job control, explicit descriptor lifetime management, and a SIGCHLD-safe job table.
The lab is a teaching core, not a POSIX-conformant shell: it has no expansions, no subshells, no `&&`/`||`, no here-documents, and no file-descriptor-numbered redirections.
The table in Prerequisites lists exactly what it does and does not implement.

## Trigger and Symptoms

Activate this playbook when designing, building, debugging, or verifying an interactive command-line shell, terminal multiplexer runner, or container task supervisor that needs POSIX job control.

Typical failure symptoms that mandate this architecture include:
- A user presses `Ctrl+C` or `Ctrl+Z`, and the parent shell terminates or suspends alongside the child command because the child was never placed in an independent process group.
- A command ignores `Ctrl+C` and `Ctrl+Z` entirely, because the interactive shell ignored those signals and the child inherited `SIG_IGN` across `execve`.
- The shell itself freezes the first time a foreground command finishes, because it called `tcsetpgrp` from a background process group with `SIGTTOU` at its default action.
- A background job (`command &`) stops as soon as it reads the terminal (`SIGTTIN`), or as soon as it writes to the terminal when `stty tostop` is set (`SIGTTOU`).
- A multi-stage pipeline like `cat big.log | grep error | head -n 5` leaves a downstream stage blocked forever in `read()` because some process still holds a copy of the pipe's write end.
- An interactive shell exits or crashes, leaving the line discipline without echo (`ECHO` cleared) or without canonical mode, forcing a blind `stty sane`.
- A background job that exits quickly stays `Running` in the job table forever, or a status is lost, because the `SIGCHLD` handler reaped a child before the shell had recorded it, or reaped the child a foreground `waitpid` was about to collect.
- `setpgid` in the parent intermittently fails with `EACCES` under load, because the child already called `execve` before the parent ran.

## Decision Tree

```mermaid
flowchart TD
    Start["Command line read<br/>(interactive prompt or script)"] --> Lex["Tokenizer<br/>words, quotes, operators"]
    Lex --> Parse["Parser<br/>Pipeline of Commands + background flag"]
    Parse --> IsBuiltin{"Single command and<br/>shell built-in?<br/>cd, exit, jobs, fg, bg"}
    IsBuiltin -->|Yes| ExecBuiltin["Run in the shell process<br/>(a child could not change shell state)"]
    IsBuiltin -->|No| AllocPipes["Create N-1 pipes<br/>block SIGCHLD"]
    AllocPipes --> SpawnLoop["Per stage: fork<br/>(or posix_spawn for a hot path)"]
    SpawnLoop --> Both["Child AND parent both call setpgid<br/>stage 0 pid becomes the pgid"]
    Both --> ChildSetup["Child: terminal handoff if foreground<br/>restore SIG_DFL and the old mask<br/>pipes, then redirections, close all pipe fds<br/>execvp"]
    ChildSetup --> ParentClose["Parent: close pipe ends it no longer needs"]
    ParentClose --> Mode{"Trailing ampersand?"}
    Mode -->|Yes| Bg["Job stays RUNNING in the table<br/>print job id and pgid to stderr<br/>unblock SIGCHLD, return to prompt"]
    Mode -->|No| Fg["tcsetpgrp(tty, pgid)<br/>wait_for_job: waitpid(-pgid, WUNTRACED)"]
    Fg --> Eval{"Every unfinished<br/>process stopped?<br/>or all completed?"}
    Eval -->|Completed| Done["Free job slot"]
    Eval -->|Stopped| Susp["Job STOPPED<br/>save its termios (not in lab)"]
    Done --> Reclaim["tcsetpgrp(tty, shell_pgid)<br/>tcsetattr(TCSADRAIN, shell modes)"]
    Susp --> Reclaim
    Bg --> Prompt["Before each prompt: harvest with WNOHANG<br/>notify Done and Stopped jobs"]
    Reclaim --> Prompt
```

## Prerequisites

Building and testing a shell with job control needs a POSIX C toolchain and, for the terminal paths, a real terminal.

### Toolchain and Compiler Flags

```bash
command -v "${CC:-cc}" make python3
```

The lab is compiled with strict standard compliance and warnings as errors:

```bash
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror -pedantic -D_POSIX_C_SOURCE=200809L -o capstone_shell lab_main.c parser.c executor.c
```

`_POSIX_C_SOURCE=200809L` exposes `sigaction`, `waitpid`, `setpgid`, `posix_spawn`, and `nanosleep` under `-std=c11`.
`environ` is not declared by any standard header, so `executor.c` declares `extern char **environ;` itself.
The lab was recorded on darwin-arm64 (macOS 27.3, Apple Silicon) only (as of 2026-11); no Linux run was made for this revision.

### Interfaces the Shell Depends On

- **Controlling terminal descriptor.** The lab uses `STDIN_FILENO` when `isatty(STDIN_FILENO)` is true, as the GNU C Library manual's sample shell does (29.5.2).
  POSIX 11.1.1 notes that a process can also obtain a descriptor for its controlling terminal through the special file `/dev/tty`, which survives redirection of standard input.
- **Terminal foreground group.** `tcgetpgrp` and `tcsetpgrp` read and set the terminal's foreground process group.
  POSIX 11.1.2 and 11.1.3: a terminal may be the controlling terminal of at most one session, and no action other than allocating the controlling terminal or a successful `tcsetpgrp` may make a process group the foreground group.
- **Process group rules.** `setpgid` joins or creates a group within the caller's session and fails with `EACCES` when the target is a child that has successfully executed an `exec` function (POSIX `setpgid`, ERRORS).
- **Job control is mandatory.** The `tcsetpgrp` CHANGE HISTORY records, under Issue 6 (POSIX.1-2001), that text previously conditional on `_POSIX_JOB_CONTROL` is now mandated, and POSIX.1-2024 keeps it, so a modern shell does not feature-test it; it tests `isatty()` and `tcgetpgrp()` instead.

### What the Lab Implements

| Capability | In the lab | Where it lives |
| :--- | :--- | :--- |
| Quotes (`'...'`, `"..."`), backslash, `\|`, `<`, `>`, `>>`, `&`, `#` comment | Yes, with the limits listed in Step 1 | `parser.c` `tokenize` |
| Pipeline of up to 16 simple commands, per-command `<` `>` `>>` | Yes | `parser.c` `parse_pipeline` |
| `fork` plus `execvp` per stage, one process group per job | Yes | `executor.c` `execute_pipeline` |
| `posix_spawnp` with `POSIX_SPAWN_SETPGROUP` and file actions | Yes, one helper, exercised by Test 8 only | `executor.c` `execute_posix_spawn` |
| `SIGCHLD` handler plus a job table with Running, Stopped, Completed | Yes | `executor.c` `handle_sigchld`, `harvest_children` |
| Built-ins `cd`, `exit`, `jobs`, `fg`, `bg` (numeric job id only) | Yes | `executor.c` |
| Terminal handoff with `tcsetpgrp`, `tcsetattr` restore | Written, not exercised by the harness (non-interactive) | `executor.c` |
| Parameter, command, arithmetic expansion, globbing, `$?` | No | owned by [[Shell-Parsing-Tokenization-and-Expansion-Order]] |
| Subshells, `&&`, `\|\|`, `;`, here-documents, `2>&1`, process substitution | No | owned by [[Pipelines-Subshells-Redirection-and-Process-Substitution]] |
| Per-job saved terminal modes, `%1` job specs, `kill`, `wait`, `set -m`, `set -b` | No | listed as extensions in Steps 4 and 6 |

### The Lab Against the GNU C Library Sample Shell

The GNU C Library manual (29.5, Implementing a Job Control Shell, manual for glibc 2.44) ships a complete reference shell.
The lab follows its structure and differs in six places on purpose.
Each difference is a design decision you will face in your own shell.

| Concern | GNU C Library sample | This lab | Consequence |
| :--- | :--- | :--- | :--- |
| Job list | linked list `first_job`, `find_job(pgid)` | fixed array of 32 `Job` slots, `id == 0` means free | No allocation in the table path, so a handler may walk it; a hard cap of 32 jobs. |
| Child status collection | `update_status` and `wait_for_job` both call `waitpid(WAIT_ANY, ..., WUNTRACED)`; `SIGCHLD` is set to `SIG_IGN` in `init_shell` | `SIGCHLD` handler plus `harvest_children`; the foreground wait uses `waitpid(-pgid, ..., WUNTRACED)` with `SIGCHLD` blocked | The lab can learn of background changes asynchronously; the sample only learns at prompt time. The lab's mask discipline in Step 5 exists because it has a handler. |
| Continue reporting | `mark_process_status` handles stop and exit only; `WCONTINUED` is never passed | `harvest_children` passes `WCONTINUED` and `record_status` clears `stopped` on `WIFCONTINUED` | A resumed job is noticed even when the OS raises no `SIGCHLD` for the continue. |
| Terminal modes of a stopped job | per-job `tmodes`, saved after the wait and restored with `TCSADRAIN` before `SIGCONT` | one saved `shell_tmodes`, no per-job copy | The lab cannot resume `vim` or `less` correctly (Step 4). |
| Notification | `do_job_notification` prints completed and stopped jobs once, then frees completed ones | `builtin_jobs` prints state on demand; completed background jobs are never freed | A table of 32 finished background jobs blocks new jobs (Pitfalls). |
| Non-interactive mode | `launch_process` skips `setpgid`, `tcsetpgrp`, and signal resets when `shell_is_interactive` is false | always calls `setpgid`, and resets signals only if interactive | The lab's non-interactive path is a test seam, not script-mode behavior (Pitfalls item 8). |

Use the manual's function names as a map when reading the lab: `init_shell` is `shell_init`, `launch_process` and `launch_job` are the child and parent halves of `execute_pipeline`, `put_job_in_foreground` is the tail of `execute_pipeline` and of `builtin_fg`, `continue_job` is `builtin_bg` plus `builtin_fg`, and `job_is_stopped` and `job_is_completed` are folded into `update_job_state`.

## Commands and Numbers to Know

The reference values below govern shell runtime behavior (as of 2026-11).
Where a value differs between Linux and macOS, both are given, because a shell that hard-codes signal numbers or wait flags is wrong on one of them.

| Item | Linux | macOS | Why it matters |
| :--- | :--- | :--- | :--- |
| `SIGSTOP`, `SIGTSTP`, `SIGCONT`, `SIGCHLD` numbers | 19, 20, 18, 17 (`asm-generic/signal.h`; some architectures such as alpha, mips, sparc differ) | 17, 18, 19, 20 (SDK `sys/signal.h`) | The four numbers are permuted between the two systems; always use the macros and `strsignal`. |
| `SIGTTIN`, `SIGTTOU` numbers | 21, 22 | 21, 22 | Same on both; the signals a background group gets on terminal read and write. |
| `WNOHANG`, `WUNTRACED` | 0x1, 0x2 | 0x1, 0x2 | Non-blocking poll; also report stopped children. |
| `WCONTINUED` | 0x8 (`uapi/linux/wait.h`) | 0x10 (SDK `sys/wait.h`) | Also report children resumed by `SIGCONT`; the value differs, so never write the number. |
| `PIPE_BUF` | 4096 (`pipe(7)`) | 512 (SDK `sys/syslimits.h`) | POSIX requires at least 512; writes up to `PIPE_BUF` are atomic. |
| Default pipe capacity | 16 pages since Linux 2.6.11, 65536 bytes with 4096-byte pages (`pipe(7)`; tunable with `F_SETPIPE_SZ`) | not documented here | A writer blocks when full; do not rely on a capacity, `pipe(7)` says so. |
| Exit status of a command not found, found but not executable | 127, 126 | 127, 126 | POSIX 2.8.2. |
| Exit status after death by signal | greater than 128, implementation-defined which signal | same | POSIX 2.8.2; bash-style shells use 128 plus the signal number, so `SIGPIPE` (13) shows as 141 and `SIGKILL` as 137 on Linux. |
| `SIGCHLD` when a stopped child is continued | POSIX: "may be generated" (sigaction, `SA_NOCLDSTOP`) | the lab recorded `no` (see Verification) | Never rely on `SIGCHLD` to learn about a continue; poll with `WCONTINUED`. |
| `cgroup.kill` | exists from Linux 5.14, absent from the v5.13 documentation | not applicable | A containment primitive that process groups cannot match; see At Scale. |
| `posix_spawn_file_actions_addtcsetpgrp_np` | glibc 2.35 NEWS, GNU extension | not present in the SDK `spawn.h` | The only race-free way to start a foreground job through `posix_spawn` on glibc. |
| Lab constants | `MAX_ARGS` 64, `MAX_COMMANDS` 16, `MAX_JOBS` 32, word buffer 255 bytes | same | `shell.h` and `parser.c`; a command keeps at most 63 words because one `argv` slot holds the terminating `NULL`; Test 11 pins `MAX_COMMANDS` and the 255-byte cut, not `MAX_ARGS` or `MAX_JOBS`. |

## Step-by-Step Execution

Each step implements one layer, ends with a check that can fail, and names the mistake the check catches.

### Step 1: Lexing, Tokenization, and Pipeline Construction

An unambiguous grammar front end comes first.
The lexer converts a line into tokens while handling single quotes, double quotes, backslashes, `|`, `<`, `>`, `>>`, `&`, and comments.
Single quotes preserve every character literally.
Double quotes preserve every character except backquote, `$`, and backslash, and inside double quotes a backslash escapes only `$`, backquote, `"`, `\`, and newline (POSIX 2.2.3).
The lab handles the subset it needs: inside double quotes a backslash escapes only `"` and `\`, and nothing expands.
See [[Shell-Parsing-Tokenization-and-Expansion-Order]] for the full order of expansions.

```c
typedef struct {
    char *argv[MAX_ARGS];
    int argc;
    char *input_file;
    char *output_file;
    int append;
} Command;

typedef struct {
    Command commands[MAX_COMMANDS];
    int num_commands;
    int background;
} Pipeline;
```

The grammar is one flat level (a pipeline of simple commands, each with redirections, plus an optional trailing `&`), so the parser is a single loop; there is no recursion to descend.
Redirection operands go to `input_file` and `output_file` and are kept out of `argv`, so the program sees clean arguments.
The reason to keep the parser this thin is separation of concerns: everything that needs recursion (`$(...)`, `{ ...; }`, `( ... )`) belongs to the expansion and compound-command layers, not to job control.

The lab's limits, all enforced silently by the code; Test 11 pins every one except `MAX_ARGS`, `MAX_JOBS`, and the missing operators:
- A `#` ends a word in the middle (`echo a#b` yields the single argument `a`), which differs from POSIX, where `#` starts a comment only when it begins a token (POSIX 2.3: a `#` that follows a character of a word is appended to that word).
- A word is cut at 255 bytes, and the remainder becomes the next word.
- `MAX_ARGS` is 64, so a command keeps at most 63 words (`parse_pipeline` stops at `MAX_ARGS - 1` to leave room for the `NULL`) and drops the rest; `MAX_COMMANDS` is 16 and a 17-stage pipeline makes `parse_pipeline` return `-1`; `MAX_JOBS` is 32.
- An unterminated quote is accepted silently and runs to the end of the line; a real shell should reject it or ask for more input.
- There is no `2>`, `&>`, here-document, `;`, or `&&`.

`parse_pipeline` allocates with `strdup` as it goes and sets `num_commands` only on success.
`free_pipeline` therefore walks all `MAX_COMMANDS` slots rather than `num_commands`; walking only the counted slots leaks every word of a failed parse (this revision fixed that).

**Verification:**

```bash
cd code/11-Arena-and-Capstones/capstone_unix_shell && bash run.sh | grep -E '^\[TEST (1|11)\]'
```

Expected (darwin-arm64):

```text
[TEST 1] Tokenizer & single-pass pipeline parser: PASS
[TEST 11] Documented tokenizer and parser limits: PASS
```

Test 1 parses `cat < input.txt | grep -E "foo bar" | wc -l >> output.txt &` and asserts three commands, the quoted argument `foo bar`, the redirection targets, `append == 1`, and `background == 1`.
Test 11 fails if the `#`, 255-byte, unterminated-quote, unspaced or quoted operator, or 17-stage behavior changes; it does not exercise `MAX_ARGS` or `MAX_JOBS`.

### Step 2: Pipes and File Descriptor Redirection

A pipeline of $N$ commands needs exactly $N - 1$ anonymous pipes.
POSIX 2.9.2: the standard input and output of a command are assigned by the pipeline before any redirection that is part of the command.
So the child applies the pipe ends first and then the explicit redirections, and a redirection overrides the pipe:

1. If $i > 0$, `dup2(pipefds[i-1][0], STDIN_FILENO)`.
2. If the command has `<`, open the file and `dup2` it onto `STDIN_FILENO`.
3. If $i < N - 1$, `dup2(pipefds[i][1], STDOUT_FILENO)`.
4. If the command has `>` or `>>`, open the file with `O_WRONLY | O_CREAT | (append ? O_APPEND : O_TRUNC)` and `dup2` it onto `STDOUT_FILENO`.

```c
/* In the child */
if (i > 0) dup2(pipefds[i - 1][0], STDIN_FILENO);
if (cmd->input_file) {
    int in_fd = open(cmd->input_file, O_RDONLY);
    if (in_fd < 0) { perror("open input"); _exit(1); }
    dup2(in_fd, STDIN_FILENO);
    close(in_fd);
}
if (i < num_pipes) dup2(pipefds[i][1], STDOUT_FILENO);
if (cmd->output_file) {
    int flags = O_WRONLY | O_CREAT | (cmd->append ? O_APPEND : O_TRUNC);
    int out_fd = open(cmd->output_file, flags, 0666);
    if (out_fd < 0) { perror("open output"); _exit(1); }
    dup2(out_fd, STDOUT_FILENO);
    close(out_fd);
}
for (int p = 0; p < num_pipes; p++) { close(pipefds[p][0]); close(pipefds[p][1]); }
```

The consequence is visible: `echo hi > f1 | cat > f2` writes `hi` into `f1`, and `cat` reads an empty pipe and creates an empty `f2`.
The first version of this lab used `else if` and let the pipe win, silently ignoring the redirection; Test 9 now pins the POSIX behavior.

The lab creates all $N - 1$ pipes before the first `fork()`, so every child inherits every end and must close all of them after its `dup2` calls, as above.
The parent closes a pipe's two ends as soon as the stage that reads it has been forked:

```c
/* In the parent, after forking stage i */
if (i > 0) { close(pipefds[i - 1][0]); close(pipefds[i - 1][1]); }
```

Each child holds its own references, so this drops only the parent's.
After the last iteration the parent holds no pipe ends.
`dup2` clears `FD_CLOEXEC` on the new descriptor, so standard descriptors survive `execve`.
`pipe2` with `O_CLOEXEC` is an alternative on systems that have it (it appears in the POSIX.1-2024 async-signal-safe table); the lab uses plain `pipe()` so it also builds where `pipe2` is missing, which is why explicit closes are mandatory here.

> [!important] The Pipe Leak Deadlock
> A reader sees end-of-file only when every write end of the pipe is closed, in every process that inherited it.
> If the parent shell, or an intermediate child, leaks one write descriptor, the downstream reader blocks in `read()` until the leaking process exits, which for the long-lived shell means never.

Two more facts bound the design.
A write to a pipe whose read ends are all closed raises `SIGPIPE`, and if the process ignores that signal the write fails with `EPIPE` (`pipe(7)`).
Writes of at most `PIPE_BUF` bytes are atomic; the value is 4096 on Linux and 512 on macOS (see the numbers table).

**Verification:**

```bash
cd code/11-Arena-and-Capstones/capstone_unix_shell && bash run.sh | grep -E '^\[TEST (3|4|7|9)\]'
```

Expected (darwin-arm64):

```text
[TEST 3] Multi-stage pipeline orchestration: PASS
[TEST 4] File descriptor redirection (<, >, >>): PASS
[TEST 7] Pipe descriptor closing & deadlock prevention: PASS
[TEST 9] Explicit redirection overrides the pipe end: PASS
```

Test 7 runs `cat test_in.txt | cat | wc -l > test_out.txt` over 100 lines and asserts `wc` counted 100.
If the parent's `close` calls are removed, the harness hangs rather than fails, and it hangs at Test 3 (`cat | sort`, the first pipeline `lab_main.c` runs, where `sort` waits for EOF), so Test 7 is never reached; a hang is the failure signal, so put a timeout on the harness when you do the leak drill.
Test 9 fails if the pipe overrides the redirection: `test_r1.txt` would be empty.

### Step 3: Process Groups and the setpgid Race

Job control requires every process of a pipeline to be in one process group that is distinct from the shell's.
The first stage becomes the group leader, and its pid is the group id for the rest.
The group must exist, with the right members, before the shell hands over the terminal, signals the group with `kill(-pgid, ...)`, or waits with `waitpid(-pgid, ...)`.

There are two opposing hazards after `fork()`:
- If only the child calls `setpgid`, the parent may run first and act on a group that does not exist yet (`kill(-pgid, ...)` has no group to find; POSIX lets `tcsetpgrp` fail with `EPERM` when the value matches no group in the session).
- If only the parent calls `setpgid`, the child may already have called `execve`, and POSIX specifies `EACCES` for a `setpgid` on a child that has successfully executed an exec function.

The Linux kernel implements that rule literally: `setpgid` returns `-EACCES` when the target is a child of the caller and `PF_FORKNOEXEC` is no longer set, that is, after it has exec'd (`kernel/sys.c`, master branch, 2026).
The same function returns `-EPERM` for a session leader, for a child in a different session, and for a target group that does not exist in the caller's session.

The standard cure, prescribed by the GNU C Library manual (29.5.3), is that both sides call `setpgid`, and whichever runs first wins:

```c
/* In the child */
pid_t child_pid = getpid();
if (pgid == 0) pgid = child_pid;
setpgid(0, pgid);

/* In the parent, right after fork() */
if (pgid == 0) { pgid = pid; job->pgid = pgid; }
setpgid(pid, pgid);
```

The second call is redundant and harmless.
If the parent's call fails with `EACCES`, ignore it: the child can only have exec'd after its own `setpgid` ran.
Because the parent calls `setpgid` for stage $i$ before it forks stage $i+1$, the group already exists when later stages join it.

How the terminal handoff behaves while the group is half-built differs by kernel.
POSIX allows `tcsetpgrp` to fail with `EPERM` if the pgid matches no process group of the session.
On Linux (`drivers/tty/tty_jobctrl.c`, master, 2026) `tiocspgrp` checks the group's session through `session_of_pgrp`, which falls back to the process whose pid equals the id when no process has that group id yet.
A `tcsetpgrp(fd, child_pid)` issued before the child's `setpgid` therefore succeeds on Linux and makes a not-yet-populated group the foreground group.
A portable shell must not depend on either outcome, which is another reason both sides call `setpgid` and why the child also performs the handoff in Step 4.
`tiocspgrp` returns `-ESRCH` when no pid object exists for the number and `-EPERM` when the group belongs to a different session.
The behavior of macOS in this window was not verified here.

The lab asserts the property in Test 5 in two ways: a bare fork, and the real executor on `sleep 5 | sleep 5 &`, checking that both stages report `getpgid()` equal to the first stage's pid and different from the shell's group.
The bare-fork half keeps the child alive on a pipe until the parent has called `getpgid()` on it, so the check observes a live process and does not depend on how any kernel answers `getpgid()` for an already exited child.

**Verification:**

```bash
cd code/11-Arena-and-Capstones/capstone_unix_shell && bash run.sh | grep -E '^\[TEST 5\]'
```

Expected (darwin-arm64):

```text
[TEST 5] Process group isolation & setpgid race immunity: PASS
```

The harness runs non-interactively (`shell_init(0)`), so no `tcsetpgrp` call is made by it; the terminal paths need a real terminal.

### Step 4: Terminal Synchronization and the SIGTTOU Trap

A terminal has one foreground process group at a time.
Only that group may read the terminal without being stopped, and terminal-generated signals go only to it: INTR sends `SIGINT`, QUIT sends `SIGQUIT`, SUSP sends `SIGTSTP` when `ISIG` is set (POSIX 11.1.9 Special Characters and 11.2.5 Local Modes).
The rules for everyone else are in POSIX 11.1.4:

| Operation by a process in a background group | Result |
| :--- | :--- |
| `read()` from the controlling terminal | `SIGTTIN` to its group, default action stop |
| `read()` with `SIGTTIN` ignored or blocked, or the group orphaned | `read()` returns `-1` with `EIO`, no signal |
| `write()` with `TOSTOP` clear | allowed |
| `write()` with `TOSTOP` set | `SIGTTOU` to its group, default action stop |
| `write()` with `TOSTOP` set and `SIGTTOU` ignored or blocked | allowed |
| `write()` with `TOSTOP` set, group orphaned, `SIGTTOU` not ignored or blocked | `-1` with `EIO`, no signal |
| `tcsetattr`, `tcsetpgrp`, `tcflush`, `tcdrain`, `tcflow`, `tcsendbreak`, `tcsetwinsize` | treated like a write with `TOSTOP` set, whatever `TOSTOP` really is |

The kernel's check is short enough to quote in spirit.
In `__tty_check_change` (`drivers/tty/tty_jobctrl.c`, master, 2026) a caller whose process group is not the terminal's foreground group is "ignored" if the signal is blocked or its handler is `SIG_IGN`.
If it is ignored, the call proceeds, except that an ignored `SIGTTIN` returns `-EIO`.
Otherwise, if the group is orphaned, the call returns `-EIO`.
Otherwise the kernel sends the signal to the whole group and returns `-ERESTARTSYS`, so the call restarts when the group is continued.

The shell hands the terminal over and takes it back:

```c
/* Give the terminal to the foreground job */
if (g_ctx.is_interactive && !pipeline->background) tcsetpgrp(g_ctx.terminal_fd, pgid);

/* Take it back when the job finishes or stops */
if (g_ctx.is_interactive) {
    tcsetpgrp(g_ctx.terminal_fd, g_ctx.shell_pgid);
    tcsetattr(g_ctx.terminal_fd, TCSADRAIN, &g_ctx.shell_tmodes);
}
```

#### Defeating the SIGTTOU Trap

When a foreground job finishes, the foreground group is the job's, so the shell is in a background group at the moment it calls `tcsetpgrp` to reclaim the terminal.
By the table above, that call would send `SIGTTOU` to the shell's own group and stop it, on every command, unless `SIGTTOU` is ignored or blocked.
POSIX `tcsetpgrp` says the call is allowed and no signal is sent in that case.
So an interactive shell ignores the job-control signals at initialization, as the GNU C Library manual's `init_shell` does.
The manual's version also sets `SIGCHLD` to `SIG_IGN`, because its sample shell handles child status synchronously; the lab instead installs a `SIGCHLD` handler (Step 5), so its `shell_init` is:

```c
while (tcgetpgrp(g_ctx.terminal_fd) != (g_ctx.shell_pgid = getpgrp())) kill(-g_ctx.shell_pgid, SIGTTIN);
signal(SIGINT, SIG_IGN);  signal(SIGQUIT, SIG_IGN);  signal(SIGTSTP, SIG_IGN);
signal(SIGTTIN, SIG_IGN); signal(SIGTTOU, SIG_IGN);
g_ctx.shell_pgid = getpid();
setpgid(g_ctx.shell_pgid, g_ctx.shell_pgid);
tcsetpgrp(g_ctx.terminal_fd, g_ctx.shell_pgid);
tcgetattr(g_ctx.terminal_fd, &g_ctx.shell_tmodes);
```

The first loop is POSIX 2.11: if the shell's group is not the terminal's foreground group (it was started in the background by another job-control shell), the shell stops itself with `SIGTTIN` and re-checks when continued, and only a foreground shell may take over.
The loop must run before `SIGTTIN` is ignored, or it would spin.
`signal(SIG_IGN)` is as safe as `sigaction` here, but a production shell uses `sigaction` for everything with a handler, because the handler-reset and restart semantics of `signal()` differ between systems.

Ignored signals survive `execve`; caught ones reset to default; the signal mask survives too (POSIX `exec`; `execve(2)`).
So each child must, before `execvp`, restore `SIG_DFL` for `SIGINT`, `SIGQUIT`, `SIGTSTP`, `SIGTTIN`, `SIGTTOU`, and `SIGCHLD`, and restore the shell's saved signal mask (the lab's child does `sigprocmask(SIG_SETMASK, &prev, NULL)` first thing).
Skipping the first makes `Ctrl+C` and `Ctrl+Z` no-ops for the command; skipping the second makes the program start with `SIGCHLD` blocked, which breaks any program that waits for children by signal.
POSIX also says that if `SIGCHLD` is ignored across an exec it is unspecified whether it stays ignored, which is another reason to set it to `SIG_DFL` explicitly.

The ordering inside the child matters.
The GNU C Library manual's `launch_process` (29.5.3) calls `setpgid`, then (for a foreground job) `tcsetpgrp` while `SIGTTOU` is still ignored from the shell, and only then sets the six signals back to `SIG_DFL`; the lab keeps that order.
At that instant the child's group may still be a background group, so restoring `SIG_DFL` first would let the `tcsetpgrp` stop the child.
The child performs the handoff itself so a foreground program that reads the terminal at once is never briefly a background reader, and the parent repeats it so correctness never depends on which side runs first.

The shell saves its terminal modes once (`tcgetattr` into `shell_tmodes`) and restores them with `tcsetattr(TCSADRAIN)` after each foreground job.
`TCSADRAIN` applies the change after all queued output has been transmitted; `TCSAFLUSH` also discards unread input; `TCSANOW` applies it immediately (POSIX `tcsetattr`).
The shell's own saved modes are the fix for a job that leaves the terminal in raw mode.
A job that is merely stopped (an editor) should resume with its own modes, not the shell's: POSIX 2.11 says an interactive shell saves the terminal settings when a foreground job is suspended and `fg` restores them before it sends `SIGCONT`.
The GNU C Library sample does this with a per-job `tmodes`; the lab restores the shell's modes only and does not save per-job modes, so it cannot resume a curses program correctly.

POSIX `tcsetpgrp` also lists `EINTR` (added in Issue 8), `EIO` for an orphaned caller that is not ignoring `SIGTTOU`, `ENOTTY` when the descriptor is not the caller's controlling terminal, and `EPERM` for a group outside the session.
Check the return value of the handoffs in a real shell and treat `ENOTTY` as "not interactive", not as a crash.

**Verification:**

The harness cannot reach this code, so verify by construction and by hand.
Construction check (works anywhere): confirm the ignore list and the child ordering by reading the source:

```bash
cd code/11-Arena-and-Capstones/capstone_unix_shell && grep -n 'SIG_IGN\|SIG_DFL\|tcsetpgrp' executor.c
```

Expected: five `SIG_IGN` lines in `shell_init`, then in the child a `tcsetpgrp` line before the six `SIG_DFL` lines.
Manual check on a real terminal, with a small REPL driver you write that calls `shell_init(1)` and `execute_pipeline` (the lab's `main` is non-interactive and there is no driver in the lab): `sleep 100` must die on `Ctrl+C` while the shell survives, and the prompt must come back.
These manual checks were not run in this revision.

### Step 5: Asynchronous Signal Handling and the Job State Machine

Each job is a set of processes with a derived state:
- `JOB_RUNNING`: at least one unfinished process is not stopped.
- `JOB_STOPPED`: every process that has not terminated is stopped (by `SIGTSTP`, `SIGSTOP`, `SIGTTIN`, or `SIGTTOU`), and at least one has not terminated.
  Marking the job stopped when only one stage has stopped reports `Stopped` while sibling stages still run; the GNU C Library manual's `job_is_stopped` uses the stricter rule, as does the lab.
- `JOB_COMPLETED`: every process has exited or died from a signal.

The kernel announces child state changes with `SIGCHLD`.
Standard signals do not queue, so several exits or stops can coalesce into one delivery.
The handler therefore must drain, not take one status per signal:

```c
volatile sig_atomic_t g_sigchld_count;

void harvest_children(void) {
    pid_t pid; int status;
    while ((pid = waitpid(-1, &status, WNOHANG | WUNTRACED | WCONTINUED)) > 0) {
        for (int j = 0; j < MAX_JOBS; j++) {
            Job *job = &g_ctx.jobs[j];
            if (job->id == 0) continue;
            record_status(job, pid, status);
            update_job_state(job);
        }
    }
}

void handle_sigchld(int sig) {
    (void)sig;
    int saved_errno = errno;
    g_sigchld_count++;
    harvest_children();
    errno = saved_errno;
}
```

The handler saves and restores `errno`, because the interrupted code may be about to read it.
The only library call it makes is `waitpid`, which is on the POSIX.1-2024 async-signal-safe list; it allocates nothing and uses no `stdio`.
The harvest loop is split out so the same code runs from the prompt path: the GNU C Library manual checks child status with `waitpid(WAIT_ANY, ..., WUNTRACED | WNOHANG)` just before each prompt, because relying on the signal alone loses transitions that the OS chooses not to signal.
Callers outside the handler must block `SIGCHLD` around `harvest_children`, since it mutates the job table.

Two signal-related facts drive the design:
- **`SIGCHLD` on continue is optional.** POSIX `sigaction` says `SIGCHLD` shall be generated when a child stops (unless `SA_NOCLDSTOP`) and "may be generated" when a stopped child is continued.
  The lab's Test 10 counts handler runs over a quiet window after `kill(-pgid, SIGCONT)` and printed `no` on macOS 27.3 (see Verification), while the `WCONTINUED` status still reached `waitpid`.
  A shell that clears its `stopped` flags only inside a `SIGCHLD` handler would leave a resumed job marked Stopped on macOS.
- **`waitpid(-1)` is global.** It reaps any child, including ones the job table does not know (a `posix_spawn`ed helper, a `popen`).
  A shell that spawns internal helpers must either give them their own bookkeeping or accept that the handler consumes their statuses.

#### Defeating the Fork/SIGCHLD Registration Race

Consider a background `true &`.
If the child exits before the parent records its pid in the job table, the handler reaps it, finds no matching pid, and the parent later records a pid that is already gone: the job stays `Running` forever.
The cure is to block `SIGCHLD` before the first `fork`, register every child, and unblock afterward; the lab holds the mask for a foreground job all the way through its wait:

```c
sigset_t chld, prev;
sigemptyset(&chld);
sigaddset(&chld, SIGCHLD);
sigprocmask(SIG_BLOCK, &chld, &prev);        /* before the first fork */

pid_t pid = fork();
if (pid == 0) {
    sigprocmask(SIG_SETMASK, &prev, NULL);   /* the child must not exec with SIGCHLD blocked */
    /* ... */
}
job->processes[i].pid = pid;                 /* register while SIGCHLD cannot be handled */
```

A signal that arrives while blocked stays pending (one instance is kept), and the handler runs once on unblock and drains every change.
Holding the mask through `wait_for_job()` also removes a second race: the handler's `waitpid(-1)` and the foreground `waitpid(-pgid)` compete for the same child, and whichever loses gets `ECHILD`.
With the mask held, only the explicit wait reaps a foreground job.
`wait_for_job` still treats `ECHILD` as "already reaped, so complete", which is right for a job reaped elsewhere but would also hide a bookkeeping bug, so a production shell logs it.
The alternative used by shells that want signals during a foreground wait is `sigsuspend` with the saved mask, with the handler recording statuses into the table and the waiter sleeping until its job changes state.

Lab limits worth knowing before extending it:
- The handler walks `g_ctx.jobs` while mainline code mutates it (`allocate_job`, the `builtin_bg` loops) or reads it (`builtin_jobs`) in places where `SIGCHLD` is not blocked.
  The overlap is benign in the lab's single-job tests but is not proven safe; a production shell blocks `SIGCHLD` around every job-table mutation.
- A field written by the handler and read by mainline needs `volatile sig_atomic_t` or a blocked mask; the lab's wait loops hold the mask, and the tests read through `volatile` casts.
- A finished background job is never freed: `builtin_jobs` prints it as `Done` on every call and `MAX_JOBS` such jobs fill the table.
  POSIX 2.9.3.1 and the glibc `do_job_notification` report a completed job once and then delete it.
- The lab prints the background-job notice `[job] pgid` only when interactive, and to standard error, as POSIX 2.9.3.1 requires; the number POSIX asks for is "the process ID associated with the job", which 2.11 defines as that of the child made process group leader, so the pgid is right.
  It does not announce completions or stops before the prompt, which POSIX 2.11 requires of an interactive shell (immediately when `set -b` is on, otherwise right before the next prompt).

**Verification:**

```bash
cd code/11-Arena-and-Capstones/capstone_unix_shell && bash run.sh | grep -E '^\[(TEST (6|10)|INFO)\]'
```

Expected (darwin-arm64):

```text
[TEST 6] Job control state machine (SIGTSTP/SIGCONT/fg/bg): PASS
[TEST 10] Stopped only when all stages stopped; WCONTINUED clears it: PASS
[INFO] SIGCHLD raised when a stopped job is continued: no
```

Test 10 starts `sh -c 'echo ok > test_s0.txt; sleep 30' | sh -c 'echo ok > test_s1.txt; sleep 30' &`, waits for both marker files (so no stage is stopped before it has started), then asserts:
- after `SIGSTOP` to stage 0 only, the job is still `JOB_RUNNING`;
- after `SIGSTOP` to stage 1, the job is `JOB_STOPPED`;
- after `SIGCONT` to the group, both `stopped` flags clear and the job is `JOB_RUNNING`;
- after `SIGKILL` to the group, the job is `JOB_COMPLETED` with both statuses `WIFSIGNALED` and `WTERMSIG == SIGKILL`.

If `update_job_state` marked a job stopped on the first stopped stage, the first assertion fails.
Its polling helpers harvest explicitly each iteration, so the test does not depend on the OS raising `SIGCHLD` for every transition.
An earlier version of this test sent `SIGSTOP` immediately after `execute_pipeline` and, in scratch probes on macOS 27.3, a child stopped before its exec was not reported by `WCONTINUED` after the `SIGCONT`; that observation came from probes, not from the recorded lab output, so treat it as a lead to confirm, not a documented behavior.

### Step 6: Built-ins, `fg`, and `bg`

Some commands must run in the shell process because they change its own state:
- `cd [dir]` calls `chdir` on the shell.
- `exit [code]` terminates the shell.
- `jobs` prints the job table.
- `fg [job]` brings a stopped or background job to the foreground.
- `bg [job]` resumes a stopped job in the background.

A child cannot do these: its `chdir` would die with it.
The lab runs a built-in only when it is the sole command of the pipeline.
POSIX 2.13 puts each command of a multi-command pipeline in a subshell environment (as an extension, any or all of them may run in the current environment), so `cd /tmp | cat` must not change the shell's directory; the lab treats `cd` as an external program name in that position, which fails to find one.
Job arguments are bare numbers defaulting to job 1; there is no `%1`, `%+`, or `%-` spec and no `kill` or `wait` built-in.

`bg 1` (`builtin_bg`):
1. Find job 1 and require `JOB_STOPPED`.
2. `kill(-job->pgid, SIGCONT)` to the whole group; the negative pid is essential, or only the leader wakes and the rest of the pipeline stays suspended.
3. Mark the job `JOB_RUNNING` and clear every process's `stopped` flag.

`fg 1` (`builtin_fg`):
1. Find the job and give it the terminal with `tcsetpgrp(terminal_fd, job->pgid)`.
2. If it was stopped, send `SIGCONT` to the group and mark it running.
3. Block `SIGCHLD` and run `wait_for_job`, blocking until the job stops or completes.
4. Reclaim the terminal with `tcsetpgrp(terminal_fd, shell_pgid)` and restore the shell's `termios`.
5. Free the slot if the job completed.

The ordering of step 1 before step 2 is POSIX 2.11: with a controlling terminal, `fg` sends `SIGCONT` only after it has set the foreground group, so the resumed job never runs as a background reader.
The lab sends the signal to the pgid directly; POSIX says `fg` and `bg` signal "the process group of the process(es) whose stopped wait status caused the shell to suspend the job", which matters for pipelines that mix current-shell and subshell stages.

**Verification:**

Test 6 exercises `builtin_bg` and `builtin_fg` against a child that stops itself, as listed in Step 5.
It forks a child that calls `raise(SIGTSTP)` then `_exit(42)`, observes `WIFSTOPPED` with `WSTOPSIG == SIGTSTP`, runs `builtin_bg(1)` (asserting the job becomes `JOB_RUNNING`), then `builtin_fg(1)` and asserts `WEXITSTATUS == 42`.
Because the harness is non-interactive, the `tcsetpgrp` lines of `builtin_fg` are skipped; the state machine and signal delivery are what the test proves.

### Step 7: Fast-Path Spawning with posix_spawn

`fork()` duplicates the caller's address space bookkeeping.
On Linux `copy_mm` calls `dup_mm` (both in `kernel/fork.c`), which calls `dup_mmap` (defined in `mm/mmap.c` on master, as of 2026-12), and that copies the VMAs and page tables of the parent, so the cost grows with the size of the mapping even though the pages themselves are copy-on-write.
For a small shell this is negligible; for a very large supervisor it is a measurable per-spawn cost.
This note gives no millisecond figure, because none was measured here; use the `perf-loop` skill to compare `fork` and `posix_spawn` on the real host and heap size.

`posix_spawn` avoids the duplication by different means on each system:
- **Linux, glibc.** `sysdeps/unix/sysv/linux/spawni.c` calls `clone` with `CLONE_VM | CLONE_VFORK | CLONE_CLEAR_SIGHAND` (and `CLONE_INTO_CGROUP` or `CLONE_PIDFD` when requested), on a stack the parent allocated.
  The child shares the parent's memory, `CLONE_VFORK` suspends the parent until the child execs or exits, and the child blocks all signals so no handler runs in the shared address space.
  The glibc 2.24 NEWS lists bugs 10354, 14499, and 14750 (the `vfork`-style rework) as fixed in that release.
- **macOS.** `posix_spawn` is carried out by the kernel; the SDK's `libsystem_kernel.tbd` exports a `___posix_spawn` stub, consistent with that.
  `CLONE_VM` is a Linux flag and plays no part.

The group is set up before the new program starts.
In glibc's child (`spawni.c`), the order is: `POSIX_SPAWN_SETSID`, then `POSIX_SPAWN_SETPGROUP` via `setpgid(0, attr->__pgrp)`, then reset of ids, then the file actions.
POSIX: with `POSIX_SPAWN_SETPGROUP` and a spawn-pgroup of zero the child is in a new group whose id is its own pid; a non-zero value joins that group; if neither `SETPGROUP` nor `SETSID` is set the child inherits the parent's group; setting both is unspecified.

```c
int execute_posix_spawn(const char *path, char *const argv[], const char *infile,
                        const char *outfile, pid_t *out_pid) {
    posix_spawnattr_t attr;
    posix_spawn_file_actions_t actions;
    posix_spawnattr_init(&attr);
    posix_spawn_file_actions_init(&actions);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);
    posix_spawnattr_setpgroup(&attr, 0);
    if (infile)  posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, infile, O_RDONLY, 0);
    if (outfile) posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, outfile,
                                                  O_WRONLY | O_CREAT | O_TRUNC, 0666);
    int ret = posix_spawnp(out_pid, path, &actions, &attr, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    return ret;
}
```

(The lab's version checks the `init` return codes; they are omitted here for width.)
For stage $i > 0$ of a pipeline, pass the leader's pid to `posix_spawnattr_setpgroup` instead of 0.
`POSIX_SPAWN_SETPGROUP` removes the `fork`/`setpgid`/`EACCES` window and nothing more: terminal handoff stays the parent's job.
There is no POSIX file action that calls `tcsetpgrp`, so a foreground child that reads the terminal before the parent's `tcsetpgrp` completes can be stopped by `SIGTTIN`.
On glibc 2.35 and later, `posix_spawn_file_actions_addtcsetpgrp_np` (a GNU extension, per the 2.35 NEWS) performs the handoff in the child after `setpgid`, race-free; `spawni.c` implements it as a `tcsetpgrp(fd, pgrp)` file action using the spawn-pgroup, or the child's own group when that is zero.
The macOS SDK `spawn.h` has no such function (only `addinherit_np`, `addchdir`, `addfchdir` and similar); it does define `POSIX_SPAWN_START_SUSPENDED` (0x80), which would allow a start-suspended, parent-sets-the-terminal, then `SIGCONT` design, but the lab does not try it.
In the lab, `execute_pipeline` always uses `fork`, because the child-side terminal handoff, signal restoration, and descriptor choreography of Steps 2 to 4 are easiest to get right between `fork` and `exec`; `execute_posix_spawn` is exercised only by Test 8.

A multi-threaded shell has a second reason to prefer `posix_spawn`: after `fork`, POSIX requires the child of a multi-threaded process to run only async-signal-safe operations until it execs.
The lab's child calls `execvp` and `perror`, neither of which is on the POSIX.1-2024 async-signal-safe list (`execl`, `execle`, `execv`, `execve` are; `execvp` is not), which is acceptable because the lab is single-threaded.
A threaded shell resolves `PATH` before `fork`, calls `execve`, and reports errors with `write` and `_exit`.

**Verification:**

```bash
cd code/11-Arena-and-Capstones/capstone_unix_shell && bash run.sh | grep -E '^\[TEST 8\]'
```

Expected (darwin-arm64):

```text
[TEST 8] High-performance posix_spawn with spawn attributes: PASS
```

Test 8 spawns `/bin/echo spawn_verified` with `POSIX_SPAWN_SETPGROUP` and a file action that redirects its output to `test_spawn.txt`, waits for it, and asserts exit status 0 and the file contents.
It does not assert the child's process group; the group assignment through `POSIX_SPAWN_SETPGROUP` is not proven by the lab.

### Step 8: The Interactive Loop Contract (Design Checklist)

The lab has no REPL.
A shell that uses this core must provide one, and the contract it must honor is where several of the earlier steps meet:
1. Call `shell_init(1)` once; abort if the shell is not in the foreground group after the `SIGTTIN` loop settles.
2. Before printing each prompt, block `SIGCHLD`, call `harvest_children`, report each job that completed or stopped exactly once, free completed jobs, restore the mask (the GNU C Library `do_job_notification` shape, and the POSIX 2.11 timing when `set -b` is off).
3. Read a line, tokenize, parse, and call `execute_pipeline`; on a syntax error, print a diagnostic to standard error and keep the shell alive.
4. After a foreground job stops, save its terminal modes in the job (not in the lab) and report `Stopped` as a notification.
5. On exit with stopped jobs: POSIX `_Exit`/`exit` says a controlling process that terminates sends `SIGHUP` to the foreground group, and a process group that becomes orphaned while it has a stopped member receives `SIGHUP` then `SIGCONT`.
   An orphaned group (POSIX 3.247) is one in which every member's parent is either in the group or outside the group's session, so a shell exiting while jobs are stopped can strand them unless the kernel's rule fires; decide whether your shell refuses to exit, warns once, or kills its jobs.

**Verification:**

Manual, on a real terminal with the REPL you wrote (not run in this revision): start `sleep 100 &`, `sleep 100`, press `Ctrl+Z`, run `jobs` (expect one Running and one Stopped), `bg`, `fg`, `Ctrl+C`, and confirm that after every command the prompt returns, `stty -a` shows `echo` and `icanon` unchanged, and `ps -o pid,pgid,stat` shows the children in their own group.

## Verification

The complete lab is `code/11-Arena-and-Capstones/capstone_unix_shell/`: `shell.h`, `parser.c`, `executor.c`, `lab_main.c`, and `run.sh`.
`run.sh` compiles with `-Werror`, runs the 11 `assert`-based checks, and removes its scratch files.
The checks run under `shell_init(0)`, so the terminal handoff code is compiled but not exercised.

1. `test_parser()`: tokenization, quote stripping, operators, and pipeline extraction.
2. `test_simple_exec()`: a single command with `>`.
3. `test_pipeline()`: `cat test_in.txt | sort > test_out.txt`.
4. `test_redirections()`: truncate (`>`) then append (`>>`).
5. `test_process_groups()`: a bare fork becomes its own group leader, and a two-stage background pipeline puts both stages in one new group.
6. `test_job_control_state_machine()`: a child stops itself with `SIGTSTP`, `builtin_bg` resumes it, `builtin_fg` waits and sees exit status 42.
7. `test_pipe_deadlock_prevention()`: a 3-stage pipeline over 100 lines ends with a count of 100.
8. `test_posix_spawn_execution()`: `posix_spawnp` with `POSIX_SPAWN_SETPGROUP` and a redirect file action.
9. `test_redirection_overrides_pipe()`: `echo hi > f1 | cat > f2` leaves `hi` in `f1` and an empty `f2`.
10. `test_stopped_rule_and_sigchld_handler()`: the stopped-job rule, `WCONTINUED`, and a `SIGCHLD` handler count greater than zero; it also records whether a `SIGCONT` raises `SIGCHLD`.
11. `test_documented_parser_limits()`: pins `a#b`, the 255-byte cut, the unterminated quote, unspaced operators, quoted operators, and the 17-stage rejection.

Run the harness from `code/`:

```bash
cd code && python3 -m _harness.verify 11-Arena-and-Capstones/capstone_unix_shell/
```

### Recorded Platform Output

The following output was recorded on macOS 27.3 (darwin-arm64, Apple Silicon) with `python3 -m _harness.verify --record` and is copied from `expected/darwin-arm64.txt` (as of 2026-11):

```text
=== CAPSTONE POSIX SHELL LAB: VERIFICATION SUITE ===
[TEST 1] Tokenizer & single-pass pipeline parser: PASS
[TEST 2] Simple command execution & exit propagation: PASS
[TEST 3] Multi-stage pipeline orchestration: PASS
[TEST 4] File descriptor redirection (<, >, >>): PASS
[TEST 5] Process group isolation & setpgid race immunity: PASS
[TEST 6] Job control state machine (SIGTSTP/SIGCONT/fg/bg): PASS
[TEST 7] Pipe descriptor closing & deadlock prevention: PASS
[TEST 8] High-performance posix_spawn with spawn attributes: PASS
[TEST 9] Explicit redirection overrides the pipe end: PASS
[TEST 10] Stopped only when all stages stopped; WCONTINUED clears it: PASS
[INFO] SIGCHLD raised when a stopped job is continued: no
[TEST 11] Documented tokenizer and parser limits: PASS
ALL 11 CAPSTONE SHELL TESTS PASSED.
```

The `[INFO]` line is platform dependent by construction: POSIX allows either answer, so a Linux recording may differ, and Linux needs its own `expected/linux-<arch>.txt` recorded from a Linux run.
No Linux run was made for this revision.
The label `Simple command execution & exit propagation` on Test 2 is historical: the test checks that the command ran and wrote its output, not an exit status.

## Rollback Procedure

A shell under development can leave the host terminal, the process table, and the working directory in a bad state.
Undo in this order.

### 1. Restore a broken line discipline

If the shell crashed while a child had raw mode on or echo off, keystrokes will not render and Enter may not end a line.
Type the command blind and finish it with `Ctrl+J`, because `ICRNL` may be off and Enter then sends a carriage return the line discipline will not translate:

```bash
stty sane
```

If the terminal still misbehaves, `reset` reinitializes it from its terminfo entry and sets sane modes:

```bash
reset
```

### 2. Reap orphaned process groups

If a background pipeline outlives the shell, it holds files, ports, or CPU.
Find the group and signal it as a group (the `--` stops `kill` from parsing the negative number as an option):

```bash
ps -o pid,pgid,stat,command -ax | grep -v grep | grep '<name>'
kill -TERM -- -<PGID>
sleep 0.5
kill -KILL -- -<PGID> 2>/dev/null || true
```

A stopped group needs `SIGCONT` as well, or it will not act on `SIGTERM` until continued: `kill -CONT -- -<PGID>`.

### 3. Remove leaked scratch files

The lab removes its scratch files on success; an assertion failure skips the cleanup, so after an aborted run delete them by hand from the lab directory:

```bash
rm -f capstone_shell test_in.txt test_out.txt test_app.txt test_spawn.txt test_r1.txt test_r2.txt test_s0.txt test_s1.txt
```

### 4. Per-step reversal

| Step that went wrong | Undo |
| :--- | :--- |
| Step 2 pipe leak experiment | restore the parent's `close` calls; kill the hung `wc` by group |
| Step 3 `setpgid` experiment | restore the parent's `setpgid`; `kill -KILL -- -<PGID>` for the strays |
| Step 4 `SIGTTOU` experiment | from another terminal, `kill -CONT <shell pid>` to wake the stopped shell, then `stty sane` |
| Step 5 mask experiment | restore `sigprocmask`; delete leftover `Running` rows by restarting the shell |
| Any step | `git diff` the lab directory against the committed copy and revert the experiment |

## Failure Modes of the Procedure

| Failure mode | Root mechanism | Consequence | Prevention or recovery |
| :--- | :--- | :--- | :--- |
| Pipe write leak deadlock | The parent or an intermediate child keeps a copy of a write end | The reader never sees EOF and blocks in `read()` | Close every unneeded end in the parent right after forking the reader, and all ends in each child after its `dup2` calls. |
| `setpgid` `EACCES` race | Parent calls `setpgid(child, pgid)` after the child has executed `execve` | Parent gets `EACCES`; if the child never set its group it runs in the shell's | Both sides call `setpgid`; the parent ignores `EACCES`. |
| Shell self-suspension via `SIGTTOU` | `tcsetpgrp` or `tcsetattr` from a background group with `SIGTTOU` at default | The shell stops and the terminal appears hung | Ignore or block `SIGTTOU` in the shell before the first handoff; children restore `SIG_DFL` only after their own `tcsetpgrp`. |
| Children ignore Ctrl+C | `SIG_IGN` inherited across `execve` | Commands cannot be interrupted or suspended | Restore `SIG_DFL` for the job-control signals in every child before `execvp`. |
| Children start with `SIGCHLD` blocked | The shell's blocked mask is inherited across `execve` | Programs that wait for children by signal hang | Restore the saved mask in the child before `execvp`. |
| Lost or wrong status | `SIGCHLD` handler reaps a child before it is registered, or steals the foreground child from `waitpid(-pgid)` | Job stays `Running` forever, or the waiter gets `ECHILD` | Block `SIGCHLD` from before the first `fork` until registration is complete and through a foreground wait. |
| Job reported Stopped while a stage runs | Stopped state set when any stage stops | `fg`/`bg` act on a job that is half running | A job is stopped only when every unfinished process is stopped. |
| Redirection ignored in a pipeline | Pipe end applied after, or instead of, the explicit redirection | `a > f \| b` writes to the pipe instead of `f` | Apply pipe ends first, redirections second (POSIX 2.9.2). |
| Terminal left in raw mode | A foreground program changed `termios` and was killed | No echo, no canonical editing | Save modes at startup, restore with `tcsetattr(TCSADRAIN)` after each foreground job. |
| Stopped editor resumes in cooked mode | Only the shell's modes are restored on `fg` | Curses programs draw garbage | Save the job's modes at suspension and restore them before `SIGCONT` (POSIX 2.11). |
| Async-signal-unsafe handler | `malloc`, `printf`, or table walks without a blocked mask in the handler | Intermittent deadlock or corrupt table | Only async-signal-safe calls and preallocated state in the handler. |
| `fork` child in a threaded shell calls unsafe functions | `execvp` and `perror` after `fork` in a multi-threaded process | Deadlock on a lock held by another thread at fork time | Resolve `PATH` first, call `execve`, report with `write`, or use `posix_spawn`. |
| Leaked parser memory | `free_pipeline` frees only counted commands | Leak on every syntax error | Free all `MAX_COMMANDS` slots (fixed in this lab). |
| `SIGCHLD` assumed on continue | Clearing `stopped` only inside the handler | Resumed job shown Stopped on macOS | Poll `waitpid(WCONTINUED)` as well. |

## Pitfalls

> [!warning] Pitfalls:
> 1. **Signal safety.** Never call `printf`, `malloc`, or `free` inside a `SIGCHLD` handler.
>    If the signal lands while the main code is inside `malloc`, the handler can try to take a lock the interrupted code already holds and the process deadlocks.
> 2. **Inherited dispositions.** An interactive shell ignores `SIGINT`, `SIGQUIT`, `SIGTSTP`, `SIGTTIN`, and `SIGTTOU`; children inherit `SIG_IGN` across `execve` unless they reset it, and they inherit the blocked mask too.
> 3. **`tcsetpgrp` on a non-terminal.** The call fails with `ENOTTY` when the descriptor is not the caller's controlling terminal.
>    Gate job-control code on `isatty()`, particularly in test harnesses and CI, where standard input is a pipe or `/dev/null`.
> 4. **Handler versus waiter.** A `SIGCHLD` handler that calls `waitpid(-1)` steals the status a foreground `waitpid(-pgid)` is waiting for, and the waiter then gets `ECHILD`; keep `SIGCHLD` blocked during the wait, as the lab does.
> 5. **Signaling one process instead of the job.** `kill(pid, SIGCONT)` wakes only that process; `kill(-pgid, SIGCONT)` wakes the whole job.
>    `kill(-pgid, ...)` on a group that does not exist yet fails with `ESRCH`, so create the group first.
> 6. **Hard-coded signal numbers and wait flags.** `SIGSTOP` is 19 on Linux and 17 on macOS; `WCONTINUED` is 0x8 and 0x10.
>    Use the macros everywhere, and never put a number in a log parser either.
> 7. **A group with no members cannot be joined.** The Linux `setpgid` requires the target group to have a process in the caller's session (`kernel/sys.c`: no such task gives `-EPERM`).
>    If a short-lived leader (`true | cat`) were reaped before the next stage called `setpgid(pid, pgid)`, the join would fail; keeping `SIGCHLD` blocked during job launch means the shell never reaps in that window.
>    Whether a kernel keeps a zombie leader's group alive was not verified here.
> 8. **Non-interactive mode.** With job control disabled, POSIX 2.9.3.1 and 2.12 require an asynchronous list to get `/dev/null` as standard input and `SIG_IGN` for `SIGINT` and `SIGQUIT`, and the GNU C Library manual (29.5.3) says "a shell not performing job control must keep all of its subprocesses in the same process group as the shell itself".
>    The lab does none of this: it calls `setpgid` for every job even when `shell_init(0)` ran (Test 5 depends on that), and a background job inherits the shell's standard input.
>    Treat the non-interactive path as a test seam, not as script-mode behavior.

## At Scale

The decisions change when the shell stops being one developer's interactive prompt and becomes the spawn path of a build runner, an agent harness, or a supervisor on 1,000 to 50,000 machines.

### 1. Spawn cost and address-space size

On a desktop the shell's mappings are small and `fork` is cheap enough that nobody measures it.
A supervisor with a large mapped footprint pays `dup_mmap` (page-table and VMA copying) on every `fork` on Linux, and the copy write-protects the parent's pages, so the parent takes copy-on-write faults afterward.
Such programs spawn with `posix_spawn` or `vfork`, whose cost does not depend on the parent's size; `execve` and program loading still cost what they cost.
Decision rule: switch the hot spawn path only after profiling shows spawn time proportional to resident size on the target host; otherwise keep `fork`, which keeps the code between `fork` and `exec` available for setup that `posix_spawn` cannot express (arbitrary descriptor choreography, per-child limits, the terminal handoff on systems without `addtcsetpgrp_np`).
Use the `perf-loop` skill to measure; this note supplies no number.

### 2. Process groups versus cgroups

POSIX process groups are a local, 1980s abstraction for terminals:
- A group cannot span machines.
- Any process that is not a session leader can leave its group with `setpgid(0, 0)`, and any process that is not already a group leader can start a new session with `setsid` (POSIX `setsid` fails with `EPERM` only when the caller is already a group leader, or its pid matches another process's group id), with no privilege required.
  After that the shell can no longer reach the process with `kill(-pgid)`.
- Process groups do not limit CPU, memory, I/O, or PID counts.

Production orchestrators therefore bind each job to a Linux cgroup v2.
Writing `1` to `cgroup.kill` (documented from Linux 5.14; the v5.13 documentation does not have it, as of 2026-11) kills every process in the cgroup and its descendants, including ones that double-forked or called `setsid`.
A process cannot leave a cgroup by `fork` or `setsid`; the cgroup-v2 documentation's Delegation Containment section requires write access to `cgroup.procs` of the destination and of the common ancestor to move one, which an orchestrator does not grant a workload.
Decision rule: use process groups for terminal job control on a developer machine; use cgroups (or a container runtime that uses them) for lifecycle and resource containment anywhere else, and keep a process group inside the cgroup only if the workload has a terminal.

### 3. Terminals are virtual

Cloud and CI environments have no serial lines; the terminal is a pseudo-terminal pair.
The shell sees the slave (`/dev/pts/N` on Linux, `/dev/ttysNNN` on macOS); the SSH daemon, terminal emulator, or container runtime holds the master.
The line discipline does the processing: with default modes it maps CR to NL on input (`ICRNL`), NL to CR NL on output (`ONLCR`), buffers canonical input, and generates `SIGINT` for the INTR character when `ISIG` is set.
Testing job control therefore needs a real pseudo-terminal (`posix_openpt`, `grantpt`, `unlockpt`, `ptsname`, and a child that makes the slave its controlling terminal), because `tcsetpgrp` on a pipe fails with `ENOTTY`.
That is why the lab's harness is non-interactive and why the terminal paths in Step 4 are verified by construction and by hand: add a PTY-driven test before trusting them.
A workload started without a terminal (most orchestrated services) never sees `SIGTTIN` or `SIGTTOU`; one started with `docker run -t` does.

### 4. Decision rules for a fleet

- Interactive shells for humans: follow this playbook and the GNU C Library manual's structure; add per-job terminal modes and notifications.
- Non-interactive spawners (build systems, agents): no job control at all; leave children in the spawner's group (the glibc manual, 29.5.2, says "A subshell that runs non-interactively cannot and should not support job control"), manage lifecycle with cgroups or explicit pid tracking, give `&` jobs `/dev/null` input.
- Anything that runs untrusted or long-lived children: use a PID namespace or cgroup, not a process group, as the unit of cleanup.

## Practice Drill

> [!tip] Practice Drill:
> Copy the lab to a scratch directory:
>
> ```bash
> cp -R code/11-Arena-and-Capstones/capstone_unix_shell /tmp/capstone_drill
> cd /tmp/capstone_drill
> ```
>
> Write your prediction before each run, then record what you see.
> The outcomes below are the expected mechanisms; none of these drills were executed in this revision.
> Drills 1, 2, and 4 run under `bash run.sh`; drill 3 needs a real terminal and a small REPL driver you write (the lab's `main` is non-interactive).
>
> 1. **Inject a pipe leak.**
>    In `executor.c`, comment out the parent's `close(pipefds[i - 1][0]); close(pipefds[i - 1][1]);` after each fork.
>    Run `timeout 20 bash run.sh`.
>    Expected: the run hangs at Test 3, the first pipeline in `lab_main.c`, because the parent still holds the write end feeding `sort`; Test 7 is never reached.
>    Confirm with `lsof -p <sort pid>` on macOS or `ls -l /proc/<pid>/fd` on Linux.
> 2. **Remove the parent `setpgid`.**
>    Comment out the parent's `setpgid(pid, pgid)` and add `usleep(50000)` in the child before its `setpgid`.
>    Expected (from reading the code, not run): Test 2 aborts first, because `wait_for_job`'s `waitpid(-pgid)` finds no member of the not-yet-created group, gets `ECHILD`, treats the job as complete, and the test opens `test_out.txt` before `echo` has created it.
>    That is the `ECHILD` shortcut of Step 5 hiding a bookkeeping bug; with Tests 2 to 4 skipped, Test 5 would abort on its `getpgid(...) == bg->pgid` assertion.
> 3. **Remove `SIGTTOU` ignoring.**
>    In a REPL driver that calls `shell_init(1)`, delete `signal(SIGTTOU, SIG_IGN)` and run any foreground command.
>    Expected: the shell stops itself when it calls `tcsetpgrp` to reclaim the terminal, and the terminal looks hung until another terminal sends `SIGCONT` to the shell.
> 4. **Induce the registration race.**
>    In `execute_pipeline`, remove the `sigprocmask` blocks, then run `/bin/true &` thirty times from a small driver (the table holds 32 jobs and never frees a finished background job, so fifty would hit "job table full"), sleep briefly, and call `builtin_jobs(stdout)`.
>    Expected: with the mask every job ends `Done`; without it, some jobs reaped by the handler before registration stay `Running`.
>    The fraction depends on scheduling, so repeat the run.
> 5. **Break the stopped rule.**
>    Change `update_job_state` so any stopped process makes the job stopped.
>    Expected: Test 10 fails on its first `JOB_RUNNING` assertion after stopping only stage 0.
> 6. **Add per-job terminal modes.**
>    Extend `Job` with a `struct termios`, save it when a foreground job stops, and restore it in `builtin_fg` before the `SIGCONT`.
>    Verify with `vim` or `less` on a real terminal; this is the POSIX 2.11 behavior the lab omits.

## Interview Questions

> [!question] L5
> What is the difference between a process ID, a process group ID, and a session ID, and which of them can a shell pipeline be?
>
> > [!success]- Answer
> > A PID names one process.
> > A process group is a set of related processes (such as all stages of `cmd1 | cmd2 | cmd3`) whose group id equals the pid of the group leader; a signal sent to `-PGID` reaches every member.
> > A session is a set of process groups tied to at most one controlling terminal, led by the session leader (typically the login shell, whose pid is the session id).
> > A session has at most one foreground group and any number of background groups.
> > A job-control shell makes each pipeline one process group, so one `kill(-pgid, ...)` or one terminal key press controls the whole pipeline.

> [!question] L5
> Why must a shell restore `SIG_DFL` (and its signal mask) in the child before `execve`?
>
> > [!success]- Answer
> > On `execve`, caught signals reset to the default action, but signals set to `SIG_IGN` stay ignored (except that `SIGCHLD` handling is unspecified), and the signal mask is preserved.
> > An interactive shell ignores `SIGINT`, `SIGQUIT`, `SIGTSTP`, `SIGTTIN`, and `SIGTTOU` so it does not stop itself, and children created by `fork` inherit those dispositions.
> > Without an explicit reset, the new program ignores `Ctrl+C` and `Ctrl+Z`.
> > The blocked mask matters too: a child that inherits `SIGCHLD` blocked from the shell's critical section starts with it blocked.

> [!question] L5
> [Predict the output]
> The lab shell runs `echo hi > test_r1.txt | cat > test_r2.txt`.
> What do the two files contain?
>
> > [!success]- Answer
> > `test_r1.txt` contains `hi` and `test_r2.txt` is created and empty.
> > POSIX 2.9.2 assigns the pipe ends before any redirection that is part of the command, so the explicit `> test_r1.txt` replaces the stage's pipe output.
> > `cat` then reads a pipe whose write end every process closed without writing, sees EOF at once, and writes nothing.
> > The lab pins this in Test 9; an implementation that lets the pipe win would leave `test_r1.txt` empty.

> [!question] L6
> Explain the exact race between `fork()` and `execve()` regarding `setpgid()`, and why both parent and child must call it.
>
> > [!success]- Answer
> > Scheduling after `fork` is non-deterministic.
> > If only the child calls `setpgid(0, pgid)`, the parent may run first and act on a group that does not exist yet: `kill(-pgid, ...)` finds no group, and POSIX allows `tcsetpgrp` to fail with `EPERM` (Linux happens to accept it, because `session_of_pgrp` falls back to the process with that pid).
> > If only the parent calls `setpgid(child, pgid)`, the child may have called `execve` first, and POSIX specifies `EACCES` for `setpgid` on a child that has successfully executed an exec function (Linux tests `PF_FORKNOEXEC`).
> > Calling it on both sides makes the group exist as soon as either runs; the parent ignores `EACCES` because the child can only have exec'd after its own call succeeded.
> > The glibc manual prescribes exactly this, and the same pattern applies to `tcsetpgrp` for foreground jobs.

> [!question] L6
> [Predict the output]
> In a shell with job control, `cat /dev/urandom | head -n 10 > output.txt` finishes.
> What happens to `cat`, and what is the pipeline's exit status?
>
> > [!success]- Answer
> > `head` reads ten lines and exits, so the kernel closes its read end of the pipe.
> > The next `write()` from `cat` to a pipe with no readers raises `SIGPIPE`; its default action terminates `cat`, and if `SIGPIPE` were ignored the `write` would fail with `EPIPE` instead (`pipe(7)`).
> > In shells that encode death by signal as 128 plus the signal number, `cat`'s status is 141 (`SIGPIPE` is 13 on Linux and macOS).
> > The pipeline's status is that of the last command, `head`, which is 0, unless `pipefail` is set, in which case the shell reports the nonzero 141 from `cat` (POSIX 2.9.2).
> > The shell's `wait_for_job` sees both processes complete, reclaims the terminal, and discards the job.

> [!question] L6
> [Debug this]
> An engineer writes a pipeline loop in C:
> ```c
> int pipefds[2];
> pipe(pipefds);
> if (fork() == 0) {
>     dup2(pipefds[1], STDOUT_FILENO);
>     close(pipefds[0]); close(pipefds[1]);
>     execlp("generator", "generator", NULL);
> }
> if (fork() == 0) {
>     dup2(pipefds[0], STDIN_FILENO);
>     close(pipefds[0]); close(pipefds[1]);
>     execlp("consumer", "consumer", NULL);
> }
> wait(NULL); wait(NULL);
> ```
> The program hangs forever after `generator` finishes.
> What is the bug and how do you fix it?
>
> > [!success]- Answer
> > The parent never closed its own copies of `pipefds[0]` and `pipefds[1]`.
> > Both children closed theirs, and when `generator` exits its write end closes, but the parent's copy of `pipefds[1]` keeps the pipe's write side open, so `consumer` never sees EOF and blocks in `read()`.
> > The parent is itself waiting for `consumer`, so the hang is a deadlock of the parent against its own leaked descriptor.
> > Fix: `close(pipefds[0]); close(pipefds[1]);` in the parent after the second `fork` and before `wait`.

> [!question] L7
> Why can `posix_spawn()` be faster than `fork()` plus `execve()` in a large process, and what does `POSIX_SPAWN_SETPGROUP` fix for job control?
>
> > [!success]- Answer
> > `fork` copies the parent's memory bookkeeping: on Linux `dup_mmap` copies the VMAs and page tables, which costs time proportional to the mapped footprint even though the pages are copy-on-write, and write-protecting the parent's pages causes later copy-on-write faults.
> > glibc's `posix_spawn` instead runs the child with `clone(CLONE_VM | CLONE_VFORK | CLONE_CLEAR_SIGHAND)` in the parent's memory until `execve`; on macOS the kernel performs the spawn itself.
> > The size of the saving must be measured on the target host, not assumed.
> > `POSIX_SPAWN_SETPGROUP` puts the child in the requested group before the new program runs, so the parent never races `execve` with `setpgid` and never sees `EACCES`.
> > It does not hand over the terminal: POSIX has no file action for `tcsetpgrp`, so a foreground job needs the parent's `tcsetpgrp`, or on glibc 2.35 and later the `posix_spawn_file_actions_addtcsetpgrp_np` extension.

> [!question] L7
> A shell's `SIGCHLD` handler and its foreground `waitpid` both reap children.
> Describe the race and design a race-free model.
>
> > [!success]- Answer
> > A foreground job's status can be consumed by the synchronous `waitpid` in `wait_for_job` or by the handler's `waitpid(-1, ...)`.
> > If the handler runs first, the later `waitpid(-pgid)` gets `ECHILD` because the child is already reaped; if the shell then does not share state between them, it reports an error or loses the status.
> > A second race lives in registration: a short-lived child can be reaped by the handler before its pid is in the job table.
> > A race-free model: (1) block `SIGCHLD` before the first `fork` and keep it blocked until every child is registered; (2) either hold the block through the foreground `waitpid` (the lab's choice, so only the waiter reaps foreground children), or have the handler write harvested pid and status pairs into a preallocated table and have the waiter `sigsuspend` with the old mask until its job changes state; (3) keep the handler async-signal-safe: save and restore `errno`, call only `waitpid`, write only preallocated state; (4) also harvest with `WNOHANG | WUNTRACED | WCONTINUED` before every prompt, because `SIGCHLD` on continue is optional (POSIX `sigaction`; the lab recorded no signal on macOS).

> [!question] L7
> Your shell works on Linux but a resumed job stays marked `Stopped` on macOS.
> What would you check first?
>
> > [!success]- Answer
> > Whether the `stopped` flags are cleared only inside a `SIGCHLD` handler.
> > POSIX says `SIGCHLD` "may be generated" when a stopped child continues, and the lab's Test 10 recorded that macOS 27.3 raised none after `kill(-pgid, SIGCONT)`, although `waitpid` with `WCONTINUED` still reported the continue.
> > The fix is to poll with `WCONTINUED` before prompts and in `fg`, or to clear the flags when the shell itself sends `SIGCONT` (as `builtin_bg` and `builtin_fg` do), and not to depend on the signal.
> > Also check that the code uses the `WCONTINUED` macro rather than a number (0x8 on Linux, 0x10 on macOS) and the signal macros rather than numbers (`SIGCONT` is 18 on Linux, 19 on macOS).

> [!question] L8+
> Compare POSIX process groups with Linux cgroups v2 for lifecycle control, and say why orchestrators do not build on `tcsetpgrp` and process groups.
>
> > [!success]- Answer
> > Process groups were designed for cooperative job control on terminals.
> > Their containment is porous: any process can leave with `setpgid(0, 0)`, and any process that is not a group leader can start a new session with `setsid`, with no privilege, after which `kill(-pgid)` no longer reaches it.
> > They govern no resources: no CPU, memory, I/O, or PID limits.
> > cgroup v2 is hierarchical and kernel-enforced: a process cannot leave by `fork`, `clone`, or `setsid`; moving one needs write access to the destination's `cgroup.procs` and to that of the common ancestor (Delegation Containment), which an orchestrator does not delegate to the workload.
> > `cgroup.kill` (Linux 5.14 and later) sends `SIGKILL` to every task in the cgroup tree, leaving no orphaned daemons.
> > Most orchestrated workloads have no controlling terminal, so `tcsetpgrp`, `SIGTTIN`, and `SIGTTOU` never arise; one started with a PTY still has them, and a process group still serves as the terminal's signal-delivery unit inside the cgroup.
> > Process groups remain the right unit for interactive job control, which cgroups do not model at all.

> [!question] L8+
> Design the terminal handoff for a shell that must start foreground jobs through `posix_spawn` on both glibc and macOS, with no window in which the job runs as a background reader.
>
> > [!success]- Answer
> > On glibc 2.35 and later, set `POSIX_SPAWN_SETPGROUP` with the leader's pid (0 for the leader) and add `posix_spawn_file_actions_addtcsetpgrp_np` for the terminal descriptor; `spawni.c` runs `setpgid` first, then the file actions in order, then `execve`, all in the child before any user code, so the handoff is race-free and needs no parent action beyond a redundant `tcsetpgrp`.
> > POSIX provides no such action, and the macOS SDK `spawn.h` has none, so there the shell must either keep using `fork` (where the child calls `setpgid` then `tcsetpgrp` with `SIGTTOU` still ignored, then restores `SIG_DFL`, as the glibc manual shows), or use `POSIX_SPAWN_START_SUSPENDED` (present in the macOS SDK), have the parent `tcsetpgrp` and then `SIGCONT` the group.
> > The suspended design was not tried in this lab, so treat it as a lead to test, including how a start-suspended child interacts with `WUNTRACED` and `WCONTINUED` reporting.
> > In every design the parent keeps `SIGTTOU` ignored or blocked around its own handoffs and also calls `tcsetpgrp`, so correctness never depends on which side runs first.

## Further Reading

- The Open Group, IEEE Std 1003.1-2024, Shell Command Language 2.11 Job Control and 2.9.2 Pipelines, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html.
  The normative statement of when a shell creates jobs, sets the foreground group, saves terminal settings, and notifies the user.
- The Open Group, IEEE Std 1003.1-2024, Base Definitions chapter 11, https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap11.html.
  The terminal access control rules (11.1.4) that define `SIGTTIN`, `SIGTTOU`, `TOSTOP`, and orphaned-group behavior.
- Free Software Foundation, The GNU C Library Reference Manual, Implementing a Job Control Shell, https://sourceware.org/glibc/manual/latest/html_node/Implementing-a-Shell.html.
  A complete, short reference shell, including the per-job terminal modes the lab omits.
- Linux kernel source, `drivers/tty/tty_jobctrl.c`, https://github.com/torvalds/linux/blob/master/drivers/tty/tty_jobctrl.c.
  The few dozen lines (`__tty_check_change`, `tiocspgrp`) that implement the terminal access rules.
- glibc source, `sysdeps/unix/sysv/linux/spawni.c`, https://sourceware.org/git/?p=glibc.git;a=blob;f=sysdeps/unix/sysv/linux/spawni.c.
  Shows exactly how `posix_spawn` orders `setsid`, `setpgid`, file actions, and `tcsetpgrp` in the child.
- Michael Kerrisk, The Linux Programming Interface, chapters 20 to 22, 27, and 34, https://man7.org/tlpi/.
  Signals, program execution, and process groups, sessions, and job control at book depth.
- W. Richard Stevens and Stephen A. Rago, Advanced Programming in the UNIX Environment, 3rd edition, chapters 9 and 10.
  Process relationships, orphaned groups, and signal semantics, with portability notes.
- Linux kernel documentation, cgroup v2, https://docs.kernel.org/admin-guide/cgroup-v2.html.
  The containment model that replaces process groups for lifecycle management at scale.

## Related

- Prerequisites: [[Shell-Parsing-Tokenization-and-Expansion-Order]], [[Pipelines-Subshells-Redirection-and-Process-Substitution]], [[Signals-Process-Groups-Sessions-and-Job-Control]], [[TTYs-PTYs-and-Line-Discipline]], [[Rebuild-a-Minimal-Shell-With-Job-Control]]
- See also: [[19-Shell-and-Unix-Engineering/01-Unix-Process-Model/Sessions-Process-Groups-and-Controlling-Terminals|Sessions Process Groups and Controlling Terminals]], [[19-Shell-and-Unix-Engineering/02-Terminals-and-Job-Control/fg-bg-jobs-and-the-Foreground-Process-Group|fg bg jobs and the Foreground Process Group]], [[Staff-and-Principal-Toolchain-Interview-Bar]], [[Cross-Pillar-Debugging-Scenario-Bank]]
- Lab: `code/11-Arena-and-Capstones/capstone_unix_shell/`
