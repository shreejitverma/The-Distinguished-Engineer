---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap03.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://man7.org/linux/man-pages/man2/wait.2.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man2/setsid.2.html"
  - "https://man7.org/linux/man-pages/man7/credentials.7.html"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man7/pid_namespaces.7.html"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/builtins.def.in"
  - "https://man7.org/linux/man-pages/man1/bash.1.html"
---

# Shell and Unix Glossary

> [!summary] Claim
> Most shell and Unix arguments are vocabulary arguments, because one English word (builtin, job, subshell, pipe, environment, null, exit code) names two or three different mechanisms, and this page pins each word to the mechanism, the specification text, and the note that proves it.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a glossary term is a handle on one of four layers (kernel objects, the process image, the shell language, the utilities), and most confusion comes from using a word from one layer to talk about another.
- Rule: when two engineers disagree, name the layer first and then the object (for example "process group, kernel layer" rather than "job"), and quote the POSIX term where one exists.
- Trap: the overloaded words `builtin`, `job`, `subshell`, `pipe`, `environment`, `null`, `argument`, and `exit code` each cover several distinct objects, so an unqualified use is usually a bug in the conversation before it is a bug in the code.
- Portability fact: POSIX defines only part of the vocabulary; `[[`, arrays, `local`, process substitution, and `$'...'` are shell-specific words, and even a POSIX word such as "special built-in" is honoured differently by bash in default mode, native zsh, and dash (measured below).
- When not to use it: a glossary is for recall and for settling a definition; it is not the place to learn a mechanism, so follow the link in each row to the note that explains and proves the entry.

## Mental model

```mermaid
flowchart TD
  K["Kernel objects<br/>process, process group, session<br/>file descriptor, open file description<br/>signal, pipe, FIFO, inode"]
  P["Process image<br/>argv, envp, exit status<br/>wait status, resource limits"]
  S["Shell language<br/>token, word, field, parameter<br/>expansion, redirection, command"]
  E["Shell execution environment<br/>traps, options, functions<br/>aliases, variables, cwd, umask"]
  U["Utilities<br/>special built-in, regular built-in<br/>intrinsic utility, external program"]
  K -->|"fork, exec, wait<br/>dup2, pipe, kill"| P
  P -->|"started by the shell<br/>status read back by wait"| E
  S -->|"expanded and run in"| E
  E -->|"command search<br/>2.9.1.4"| U
  U -->|"runs in a copy of E<br/>or in E itself"| K
```

The arrows read as one command's life.
The shell parses text into tokens and words (language layer), expands them into fields and runs the result inside its execution environment (the traps, options, functions, variables, working directory, and umask of XCU 2.13).
Command search then picks a special built-in, a function, an intrinsic or regular built-in, or an external program, and an external program means `fork` and `execve` at the kernel layer, which creates a process with its own `argv`, `envp`, and descriptors.
The child's termination status travels back through `wait` as a wait status and appears in the shell as `$?`, which is the arrow that connects the process layer to the environment.
Whenever someone says "it did not take effect", the glossary question is which box the effect landed in: a copy of the environment (subshell or child) is discarded, the environment itself is not.

## How it works

A glossary is a lookup table, so the mechanism here is the way words are layered and the handful of places where one word spans layers.
Each subsection below fixes one overloaded family; the tables in the next sections then give the individual entries.

### The four layers and who defines the words

POSIX.1-2024 splits the vocabulary across volumes.
XBD chapter 3 defines the objects (process, process group, session, file descriptor, open file description, FIFO, pipe, zombie process), XCU chapter 2 defines the shell language (token, word, name, parameter, expansion, redirection, command, execution environment), and the manual pages of a given kernel define what XBD leaves abstract (Linux `wait(2)`, `credentials(7)`, `pipe(7)`).
An implementation source file shows how one shell realises a term: dash's `src/builtins.def.in` declares each built-in with flags, where `-s` means "posix special builtin", `-a` means "assignment builtin", and `-u` means "posix standard utility" (the header comment of that file).

### Builtin, special built-in, regular built-in, intrinsic utility, reserved word, keyword

These six words name different things.
A reserved word (XCU 2.4) is a token the parser recognises, and only when unquoted and in a position where a command word may start; it is not a command at all.
A built-in utility is "a utility implemented within a shell" (XBD 3.54) and comes in two kinds.
A special built-in differs from a regular built-in in exactly two ways (XCU 2.15): an error in it may abort a non-interactive shell, and a variable assignment preceding it affects the current execution environment.
There are 15 special built-ins in POSIX.1-2024: `break`, `:` (colon), `continue`, `.` (dot), `eval`, `exec`, `exit`, `export`, `readonly`, `return`, `set`, `shift`, `times`, `trap`, and `unset` (the section list of XCU 2.15).
An intrinsic utility (XCU 1.7) is not subject to a `PATH` search; the table lists 16: `alias`, `bg`, `cd`, `command`, `fc`, `fg`, `getopts`, `hash`, `jobs`, `kill`, `read`, `type`, `ulimit`, `umask`, `unalias`, and `wait`.
"Keyword" is a ksh and zsh word for a reserved word, and is not a POSIX term.

Command search order for a name with no slash is (XCU 2.9.1.4): special built-in, then function, then intrinsic utility, then a `PATH` search (which may find a regular built-in associated with the directory searched); between the first two steps the standard lists names such as `local`, `declare`, `source`, and `typeset` whose results are unspecified.
A name with a slash skips all of that and is executed as a non-built-in utility.
Because the order puts special built-ins first, a function cannot shadow `export` or `set` in a POSIX shell, while a function can shadow `echo` (a regular built-in sits after functions in the order).
The order is the standard's; the lab's `assign` and `abort` probes show that bash in default mode and native zsh do not honour the two special-built-in properties, and dash, ksh93u+, bash in POSIX mode, and `zsh --emulate sh` do; in the shell matrix, BusyBox ash, yash, and ksh93u+m honour both, while mksh and posh keep the assignment but carry on after a failing `.`.
The dash source carries the classification as a flag: `describe_command` in `src/exec.c`, which `typecmd` calls for each operand, prints "is a special shell builtin" by testing `entry.u.cmd->flags & BUILTIN_SPECIAL` (dash `src/exec.c`).

### Job, process group, pipeline, session, and "background process"

A pipeline is a language object: a sequence of commands joined by `|` (XCU 2.9.2).
A process group is a kernel object: "a collection of processes that permits the signaling of related processes" with a process group ID, and a newly created process joins its creator's group (XBD 3.280).
A job is the shell's view: "a background job, a foreground job, or a suspended job" (XBD 3.180), created when a list runs while job control is enabled.
With job control on, the shell puts each pipeline in its own process group, so job and process group coincide; Linux `credentials(7)` says the shell creates a new process group for the processes of a single command or pipeline.
With job control off (every non-interactive script, and every lab suite here, because there is no controlling terminal), an asynchronous list stays in the same process group as the shell, because only job control makes the shell create new process groups (XCU 2.11) and a new process otherwise joins its creator's group (XBD 3.280), which is why `kill 0` and terminal signals reach it.
XBD 3.35 calls such a list a "non-job-control background job" only when the shell assigns it a job number, which a shell may but need not do.
A session is a collection of process groups; a process group belongs to exactly one session, a session has at most one controlling terminal, and a terminal is the controlling terminal of at most one session (XBD 3.329, 3.87; `credentials(7)`).
At most one process group per session is the foreground process group, and only it may read from the terminal freely: a background reader gets `SIGTTIN` (`credentials(7)`).

### Subshell, child process, subprocess, command substitution

A child process is created by `fork`, `posix_spawn`, or `posix_spawnp` (XBD 3.64).
A subshell is "a shell execution environment, distinguished from the main or current shell execution environment" (XBD 3.359), a duplicate of the environment that may or may not be a separate process.
XCU 2.13 says command substitution, parenthesised groups, and asynchronous AND-OR lists run in a subshell environment, that each command of a multi-command pipeline is in a subshell environment, and that "as an extension" any or all pipeline commands may run in the current environment.
The extension is real: with `echo data | read v` the variable survives in native zsh and in ksh93u+ 2012, and is lost in bash, dash, and `zsh --emulate sh` (measured here, see Pitfalls); in the shell matrix it also survives in ksh93u+m 1.0.10 and is lost in mksh, yash, posh, and BusyBox ash.
In a subshell `$$` still expands to the invoking shell's process ID (XCU 2.5.2), so `$$` cannot tell a subshell from its parent; `$!` of a background job can.
The lab's `ids` probe shows `$$` unchanged in a subshell and different in a real child process started with `/bin/sh -c`.

### Environment, shell variable, exported variable, parameter

A parameter is denoted by a name, a number, or a special character, and a variable is a parameter denoted by a name (XCU 2.5).
The environment is the array of `name=value` strings handed to a new program at `execve` time (`envp`); the shell builds it from variables that carry the export attribute plus assignments in front of the command (XCU 2.13).
A shell variable that was never exported is not in a child's environment, and an assignment prefix reaches only that one command; the lab's `env` probe counts exactly the exported variable and the prefixed one among three candidates.
"Environment variable" in XBD chapter 8 is the same string seen from the program side.
A name is "a word consisting solely of underscores, digits, and alphabetics from the portable character set" with a non-digit first character (XBD 3.216), so `bad-ident` is a legal environment string for the kernel but not a legal shell variable name; shells differ on whether they pass such strings on (XCU 2.9.1.6 leaves this unspecified).

### Null, empty, unset, and "falsy"

POSIX uses "null" for a parameter value of zero length and "unset" for a parameter with no value; "a parameter is set if it has an assigned value (null is a valid value)" (XCU 2.5).
XBD 3.121 defines the empty (null) string as a string whose first byte is a null byte, which is the C-level meaning and a different use of the word again.
The colon forms (`${x:-d}`, `${x:+s}`) treat null like unset; the plain forms (`${x-d}`, `${x+s}`) test only whether the parameter is set (XCU 2.6.2).
The lab prints all seven combinations: `u-=d u:-=d e-=[] e:-=d u+=[] e+=s e:+=[]` for an unset `u` and an empty `e`.

### Argument, operand, option, option-argument, parameter, "arg"

An argument is one string of the `argv` array after the command name (XBD 3.22), and it is one of an option, an option-argument, or an operand.
An operand is the object a utility works on (usually a file); an option changes behaviour; an option-argument belongs to an option (XBD 3.242, 3.244, 3.245).
"Parameter" in shell prose is a different thing (a name that holds a value) and in C prose is a function-signature slot, so mixing "parameter" and "argument" in a security review is how an `--` bug gets described as a quoting bug.

### Exit status, exit code, wait status, return code

The exit status of a command is a small number the shell exposes as `$?`.
XCU 2.8.2 fixes three reserved ranges: 127 when the command is not found, 126 when it is found but is not an executable utility, and a value greater than 128 when it died of a signal, with the exact mapping implementation-defined and values above 255 explicitly permitted.
The wait status is the raw word returned by `wait`; `WEXITSTATUS` extracts the low 8 bits of the argument to `exit` (so `exit(256)` reads as 0), and `WIFSIGNALED` plus `WTERMSIG` extract the signal.
"Exit code" and "return code" are informal; "return" in shell is the special built-in that ends a function or a dot script.
The lab measures the signal mapping for a child killed by `SIGKILL`: 137 (128+9) in bash 5.3, bash 3.2, dash, and zsh, and 265 (256+9) in ksh93u+ 2012; the matrix measured 393 (384+9) for yash (see the Portability table).

### Pipe, FIFO, named pipe, pipeline

A pipe is "an object identical to a FIFO which has no links in the file hierarchy" (XBD 3.261); a FIFO special file is the same object with a name, made by `mkfifo` (XBD 3.138); "named pipe" is the informal name for a FIFO.
A pipeline is the shell construct that connects commands with anonymous pipes, and the ksh93u+m shell connects stages with sockets rather than pipes (matrix fact), which changes the error a writer sees when the reader goes away.
`PIPE_BUF` is the atomicity threshold for `write` to a pipe (at least 512 bytes by POSIX, 4096 on Linux, `pipe(7)`), and the pipe capacity is a separate, larger number (65536 bytes by default on Linux since 2.6.11, `pipe(7)`).

### File descriptor, open file description, file, and inode

A file descriptor is "a per-process unique, non-negative integer used to identify an open file" (XBD 3.141); an open file description is "a record of how a process or group of processes is accessing a file", and "each file descriptor refers to exactly one open file description, but an open file description can be referred to by more than one file descriptor" (XBD 3.241).
The offset and the status flags live in the description, which is why `exec 4<&3` (a duplicate, one description) shares an offset while a second `open` of the same path does not.
The lab's `fd` probe reads one line through each of three descriptors and prints `fd3=one dup_fd4=two open_fd5=one`: the duplicate continued where descriptor 3 stopped, and the independent open started over.
A hard link is a directory entry (XBD 3.104); a symbolic link is a file whose stored string modifies pathname resolution (XBD 3.364).
After removing the original name, the hard link is alive and the symlink dangles but is still a link, which the `links` probe prints as `after_rm_hard=alive soft=dangling soft_entry=still-a-link`.

### Zombie, orphan, reaper

A zombie process is "the remains of a live process after it terminates and before its status information is consumed by its parent process" (XBD 3.426).
Linux `wait(2)` adds the cost: the zombie keeps a process-table slot, and if the table fills no further processes can be created.
An orphan process is a still-running process whose parent has exited; it is re-parented to `init` or to the nearest subreaper set with `prctl` `PR_SET_CHILD_SUBREAPER` (`wait(2)`), which then reaps it.
An orphaned process group is a different, POSIX-defined thing: a process group in which every member's parent is either in the group or outside the group's session (XBD 3.247).
The lab's `zombie` probe starts a child under a parent that then execs `sleep` and never waits, kills the child only after the exec (a shell still running there would reap it), and reads the state letter `Z` for the child; the `orphan` probe records the child's parent pid from inside an asynchronous subshell, lets that subshell exit, and sees a different parent pid.

### Interactive, login, and "terminal"

An interactive shell is a processing mode "suitable for direct user interaction" (XBD 3.175), and a login shell is an unrelated property that shells decide by convention (a leading dash in the name the shell was started under, or a login option such as `-l`), so a non-login interactive shell and a login non-interactive shell both exist.
A terminal is a character special file obeying the general terminal interface (XBD 3.384); a pseudo-terminal is a manager/subsidiary pair that presents the same interface with no hardware behind it (XBD 3.293); "tty", "console", "terminal emulator", and "shell" are four different things that people use for one.

### The glossary

Each entry gives the term, a precise one-line meaning, the source of the meaning, and the note that explains and proves it.
"XBD" is the POSIX.1-2024 Base Definitions, "XCU" is the Shell and Utilities volume, "man" means the Linux man-pages page named, and "(vault)" means no external source states the meaning and the linked note carries the evidence.
Entries are grouped by layer; within a group they run roughly from the most to the least fundamental.

#### Processes and the kernel

| Term | Meaning | Source | Explained in |
|---|---|---|---|
| process | a live process or a zombie process, identified by a process ID | XBD 3.279 | [[Processes-fork-exec-and-wait]] |
| child process | a process created by `fork`, `posix_spawn`, or `posix_spawnp` from a given process | XBD 3.64 | [[Processes-fork-exec-and-wait]] |
| fork / exec / wait | duplicate a process, replace its image, collect its termination status | man `execve(2)`, `wait(2)` | [[Processes-fork-exec-and-wait]] |
| posix_spawn, vfork | creation interfaces that avoid copying the address space of a large parent | XBD 3.64 | [[Posix-Spawn-and-Vfork]] |
| argv, envp | the argument and environment string arrays a program receives at `execve` | man `execve(2)` | [[Program-Startup-argv-envp-and-ARG_MAX]] |
| ARG_MAX | the cap on total bytes of `argv` plus `envp`; on Linux a quarter of the stack limit, with a per-string cap of 32 pages | man `execve(2)` | [[Program-Startup-argv-envp-and-ARG_MAX]] |
| environment (of a process) | the `name=value` strings passed in `envp` | XBD 8.1 | [[Environment-Variables-and-Inheritance]] |
| exit status | the small integer a process hands its parent at exit; the shell shows it as `$?` | XCU 2.8.2 | [[Exit-Status-and-Wait-Status]] |
| wait status | the raw value from `wait` that encodes exit value or terminating signal | man `wait(2)` | [[Exit-Status-and-Wait-Status]] |
| zombie | a terminated process whose status the parent has not yet consumed | XBD 3.426 | [[Zombies-and-Orphans]] |
| orphan process | a running process whose parent exited; re-parented to init or a subreaper | man `wait(2)` | [[Zombies-and-Orphans]] |
| subreaper | an ancestor that adopts orphans in its subtree, set with `prctl` `PR_SET_CHILD_SUBREAPER` | man `wait(2)` | [[Zombies-and-Orphans]] |
| process group | processes that can be signalled together, joined at creation from the creator | XBD 3.280 | [[Sessions-Process-Groups-and-Controlling-Terminals]] |
| process group leader | the process whose process ID equals its process group ID | XBD 3.282 | [[Sessions-Process-Groups-and-Controlling-Terminals]] |
| session | a collection of process groups for job control, created by `setsid` | XBD 3.329 | [[Sessions-Process-Groups-and-Controlling-Terminals]] |
| session leader | the process that created the session; its exit sends `SIGHUP` to the foreground group | XBD 3.330; man `setsid(2)` | [[Sessions-Process-Groups-and-Controlling-Terminals]] |
| controlling terminal | the terminal associated with one session; at most one per session | XBD 3.87 | [[Sessions-Process-Groups-and-Controlling-Terminals]] |
| controlling process | the session leader that established the connection to the controlling terminal | XBD 3.86 | [[Sessions-Process-Groups-and-Controlling-Terminals]] |
| foreground process group | the one group in a session allowed to use the terminal freely | XBD 3.160 | [[fg-bg-jobs-and-the-Foreground-Process-Group]] |
| orphaned process group | a group in which every member's parent is a member or outside the session | XBD 3.247 | [[Sessions-Process-Groups-and-Controlling-Terminals]] |
| signal | an asynchronous notification of an event to a process | XBD 3.336 | [[Signals-Dispositions-Masks-and-Delivery]] |
| disposition | the action a process has chosen for a signal: default, ignore, or handler | man `signal(7)` | [[Signals-Dispositions-Masks-and-Delivery]] |
| signal mask | the set of signals currently blocked from delivery to a thread | man `signal(7)` | [[Signals-Dispositions-Masks-and-Delivery]] |
| async-signal-safe | a function that may be called from a signal handler without undefined behaviour | XBD 3.28 | [[Async-Signal-Safety]] |
| SIGKILL, SIGSTOP | the two signals that cannot be caught, blocked, or ignored | man `signal(7)` | [[Signals-Dispositions-Masks-and-Delivery]] |
| job-control signals | `SIGTSTP`, `SIGSTOP`, `SIGCONT`, `SIGTTIN`, `SIGTTOU` and the shell's use of them | XCU 2.11 | [[Job-Control-Signals]] |
| SIGPIPE / EPIPE | the signal and error a writer gets when the read end of a pipe is closed | man `pipe(7)` | [[SIGPIPE-and-EPIPE]] |
| resource limit | a soft and hard cap on a per-process resource, set with `ulimit` or `setrlimit` | XBD 3.167, 3.344 | [[Resource-Limits-and-ulimit]] |
| daemon | a long-lived background process detached from its starting terminal and session | (vault) | [[Daemonization]] |
| close-on-exec | a descriptor flag that closes the descriptor at `execve` | man `execve(2)` | [[Close-on-Exec-and-Descriptor-Inheritance]] |
| /proc | the Linux pseudo-filesystem exposing per-process kernel state | (vault) | [[The-proc-Filesystem]] |
| PID 1 | the init process of a PID namespace: it adopts orphans, and its death kills every process in that namespace | man `pid_namespaces(7)` | [[PID-1-and-Signal-Forwarding]] |

#### Files, descriptors, and pipes

| Term | Meaning | Source | Explained in |
|---|---|---|---|
| file descriptor | a per-process small non-negative integer naming an open file; 0, 1, 2 are stdin, stdout, stderr | XBD 3.141 | [[File-Descriptors-and-Open-File-Descriptions]] |
| open file description | the kernel record holding offset and status flags, shared by duplicated descriptors | XBD 3.241 | [[File-Descriptors-and-Open-File-Descriptions]] |
| descriptor duplication | `n>&m` and `n<&m`, which make `n` another name for the description of `m` | XCU 2.7.5, 2.7.6 | [[Descriptor-Duplication-and-Closing]] |
| standard streams | descriptors 0, 1, and 2 by convention: input, output, diagnostics | XBD 3.141 | [[File-Descriptors-and-Open-File-Descriptions]] |
| /dev/fd, /dev/stdin | names that reopen a process's descriptors as paths | (vault) | [[dev-fd-and-dev-stdin]] |
| pipe | an unnamed FIFO with no link in the file hierarchy | XBD 3.261 | [[Pipes-and-FIFOs]] |
| FIFO (named pipe) | a file type whose data is read first-in first-out, created by `mkfifo` | XBD 3.138 | [[Pipes-and-FIFOs]] |
| PIPE_BUF | the largest write to a pipe that is guaranteed atomic; at least 512, 4096 on Linux | man `pipe(7)` | [[PIPE_BUF-and-Write-Atomicity]] |
| pipe capacity | the kernel buffer of a pipe, 65536 bytes by default on Linux, distinct from `PIPE_BUF` | man `pipe(7)` | [[Pipes-and-FIFOs]] |
| filename | 1 to `NAME_MAX` bytes with no NUL and no slash | XBD 3.146 | [[Hostile-Filenames]] |
| pathname | filenames separated by slashes, with optional leading and trailing slashes | XBD 3.254 | [[Path-Resolution-and-Symlink-Races]] |
| inode | the filesystem object a directory entry names; carries owner, mode, link count, and data location | (vault) | [[Inodes-and-Links]] |
| hard link | a directory entry associating a name with a file; several may name one file | XBD 3.104, 3.168 | [[Inodes-and-Links]] |
| symbolic link | a file whose stored string alters pathname resolution | XBD 3.364 | [[Inodes-and-Links]] |
| regular file | a randomly accessible byte sequence with no structure imposed by the system | XBD 3.310 | [[Inodes-and-Links]] |
| sparse file | a file with holes that read as zeros and occupy no blocks | (vault) | [[Sparse-Files-and-Holes]] |
| umask | the mask removed from the mode of newly created files | XCU 2.13 | [[Permissions-umask-and-Special-Bits]] |
| setuid / setgid bit | mode bits that make a program run with its owner's or group's identity | (vault) | [[Permissions-umask-and-Special-Bits]] |
| ACL, xattr | access control lists and extended attributes layered on the mode bits | (vault) | [[ACLs-and-Extended-Attributes]] |
| mount, mount namespace | an attachment of a filesystem into the tree, and a per-namespace view of them | XBD 3.210 | [[Mounts-and-Mount-Namespaces]] |
| atomic rename | `rename(2)` replaces the target as one step, the basis of safe file replacement | (vault) | [[Atomic-Rename-and-fsync]] |
| advisory lock | a `flock` or `fcntl` lock that cooperating processes honour and others ignore | (vault) | [[File-Locking-Semantics]] |
| FHS | the Filesystem Hierarchy Standard layout of `/usr`, `/var`, `/etc`, `/opt` | (vault) | [[Filesystem-Hierarchy-Standard]] |
| inotify / fswatch | change-notification interfaces on Linux and macOS | (vault) | [[inotify-and-fswatch]] |

#### Terminals and job control

| Term | Meaning | Source | Explained in |
|---|---|---|---|
| terminal | a character special file obeying the general terminal interface | XBD 3.384 | [[TTY-Line-Discipline]] |
| pseudo-terminal (pty) | a manager and subsidiary device pair that behaves like a terminal | XBD 3.293 | [[Pseudo-Terminals]] |
| line discipline | the kernel layer between the terminal driver and readers, doing echo, editing, and signal keys | (vault) | [[TTY-Line-Discipline]] |
| canonical mode | line-buffered input with kernel line editing; raw mode returns bytes as typed | (vault) | [[Canonical-and-Raw-Mode]] |
| termios, stty | the terminal attribute structure and the utility that edits it | (vault) | [[termios-and-stty]] |
| job | a background job, a foreground job, or a suspended job, in the shell's view | XBD 3.180 | [[fg-bg-jobs-and-the-Foreground-Process-Group]] |
| job control | the facility to stop and later resume processes, shared by terminal driver and shell | XBD 3.181; XCU 2.11 | [[Job-Control-Signals]] |
| background job | a job the shell is not waiting for; job-control or non-job-control | XBD 3.35 | [[Background-Jobs-and-wait]] |
| TERM, terminfo | the terminal type name and the database of its capabilities | (vault) | [[terminfo-and-tput]] |
| escape sequence | an in-band control string such as an ECMA-48 CSI sequence | (vault) | [[Escape-Sequences-ECMA-48-and-xterm]] |
| terminal escape injection | attacker-controlled bytes that carry control sequences into a victim's terminal | (vault) | [[Terminal-Escape-Injection]] |
| readline, inputrc | the line-editing library bash uses and its key-binding file | (vault) | [[Readline-and-inputrc]] |
| terminal multiplexer | tmux or screen: a pty server that owns sessions and detaches them from clients | (vault) | [[Terminal-Multiplexers-tmux-and-screen]] |
| expect | a tool that drives an interactive program through a pty | (vault) | [[expect-and-Automating-Interactive-Programs]] |

#### The shell language (POSIX)

| Term | Meaning | Source | Explained in |
|---|---|---|---|
| shell | a program that interprets sequences of text input as commands | XBD 3.333 | [[Shell-Landscape-What-Runs-Where]] |
| shell script | a file containing shell commands | XBD 3.335 | [[Shell-Grammar]] |
| token | a sequence of characters the shell treats as one unit: an operator or a word | XBD 3.399 | [[Token-Recognition]] |
| word | a token that is not an operator | XBD 3.420 | [[Token-Recognition]] |
| control operator | `&`, `&&`, `(`, `)`, `;`, `;;`, `;&`, newline, `\|`, `\|\|` | XBD 3.85 | [[Shell-Grammar]] |
| reserved word | a word with special grammatical meaning, recognised only unquoted in command position | XCU 2.4 | [[Shell-Grammar]] |
| name | a word of underscores, digits, and portable alphabetics not starting with a digit | XBD 3.216 | [[Special-Parameters]] |
| parameter | a name, number, or special character that holds a value | XCU 2.5 | [[Parameter-Expansion]] |
| variable | a parameter denoted by a name | XCU 2.5 | [[Parameter-Expansion]] |
| positional parameter | a parameter denoted by a positive decimal integer; `$0` is not one | XCU 2.5.1 | [[Special-Parameters]] |
| special parameter | one of `*`, `@`, `#`, `?`, `-`, `$`, `!`, `0` | XBD 3.350; XCU 2.5.2 | [[Special-Parameters]] |
| `"$@"` | one field per positional parameter, and zero fields when there are none | XCU 2.5.2 | [[Special-Parameters]] |
| `"$*"` | all positional parameters joined by the first character of `IFS` | XCU 2.5.2 | [[Special-Parameters]] |
| set, unset, null | a parameter is set when assigned (null is a valid value); null means zero length | XCU 2.5 | [[Null-versus-Unset]] |
| simple command | optional assignments and redirections around a command name and arguments | XCU 2.9.1 | [[Simple-Commands-and-Assignment-Prefixes]] |
| assignment prefix | `name=value` words before a command, scoped to that command (except special built-ins) | XCU 2.9.1.2 | [[Simple-Commands-and-Assignment-Prefixes]] |
| pipeline | one or more commands joined by `\|`; status is the last command's | XCU 2.9.2 | [[Pipelines-and-And-Or-Lists]] |
| AND-OR list | pipelines joined by `&&` and `\|\|` with equal precedence | XCU 2.9.3 | [[Pipelines-and-And-Or-Lists]] |
| list | AND-OR lists separated by `;`, `&`, or newline | XCU 2.9.3 | [[Pipelines-and-And-Or-Lists]] |
| asynchronous list | a list ended by `&`, run in a subshell environment without waiting | XCU 2.9.3.1 | [[Background-Jobs-and-wait]] |
| compound command | `if`, `for`, `while`, `until`, `case`, a brace group, or a parenthesised group | XCU 2.9.4 | [[Compound-Commands]] |
| function | a named compound command stored in the shell and run in the current environment | XCU 2.9.5 | [[Functions-and-Scope]] |
| alias | a lexical text substitution done at token recognition | XCU 2.3.1 | [[Aliases]] |
| quoting | backslash, single quotes, and double quotes, which remove special meaning | XCU 2.2 | [[Quoting-Backslash-Single-and-Double]] |
| dollar-single-quotes | `$'...'`, quoting with C-style escape processing, specified in XCU 2.2.4 of POSIX.1-2024 | XCU 2.2.4 | [[Dollar-Single-Quotes]] |
| word expansion | tilde, parameter, command substitution, arithmetic, then field splitting, pathname expansion, quote removal | XCU 2.6 | [[Expansion-Order]] |
| tilde expansion | a leading unquoted `~` replaced by a home directory | XCU 2.6.1 | [[Tilde-Expansion]] |
| parameter expansion | `$name` and `${...}` forms, including defaults, lengths, and trimming | XCU 2.6.2 | [[Parameter-Expansion]] |
| command substitution | `$(...)` replaced by the output with trailing newlines removed, run in a subshell | XCU 2.6.3 | [[Command-Substitution]] |
| arithmetic expansion | `$((...))` replaced by an integer result | XCU 2.6.4 | [[Arithmetic-Expansion]] |
| field splitting | breaking the results of unquoted expansions into fields at `IFS` characters | XCU 2.6.5 | [[Field-Splitting-and-IFS]] |
| IFS | the variable naming the field separators; unset means space, tab, newline | XCU 2.6.5 | [[Field-Splitting-and-IFS]] |
| pathname expansion (glob) | replacing a pattern word with matching filenames, skipped by `set -f` | XCU 2.6.6 | [[Pathname-Expansion]] |
| quote removal | the last expansion step, deleting unquoted quoting characters | XCU 2.6.7 | [[Quote-Removal]] |
| field | what remains of a word after expansion; the concept of a word no longer applies | XBD 3.420 | [[Field-Splitting-and-IFS]] |
| redirection | `<`, `>`, `>>`, `<&`, `>&`, `<>`, here-documents, applied left to right | XCU 2.7 | [[Redirection-Order-and-Semantics]] |
| here-document | inline input after `<<`, with optional expansion and tab stripping | XCU 2.7.4 | [[Here-Documents]] |
| pattern | shell pattern matching notation used by `case`, globbing, and `${x#pat}` | XCU 2.14 | [[Pathname-Expansion]] |
| shell execution environment | open files, cwd, umask, traps, variables, functions, options, jobs, aliases | XCU 2.13 | [[Subshells-and-the-Execution-Environment]] |
| subshell | a duplicate of the execution environment whose changes do not propagate back | XBD 3.359; XCU 2.13 | [[Subshells-and-the-Execution-Environment]] |
| special built-in | a built-in whose errors may abort the shell and whose assignment prefixes persist | XCU 2.15 | [[Special-Built-ins-versus-Utilities]] |
| regular built-in | a built-in without those two special properties | XBD 3.307 | [[Special-Built-ins-versus-Utilities]] |
| intrinsic utility | a utility exempt from the `PATH` search, 16 in the standard table | XCU 1.7 | [[Command-Search-and-PATH]] |
| utility | a program, excluding special built-ins, that can be called by name from a shell | XBD 3.410 | [[Command-Search-and-PATH]] |
| command search | special built-in, function, intrinsic utility, then `PATH` | XCU 2.9.1.4 | [[Command-Search-and-PATH]] |
| 126 / 127 | found but not executable / not found | XCU 2.8.2 | [[Exit-Code-Contracts]] |
| status greater than 128 | the command died of a signal; the exact value is implementation-defined | XCU 2.8.2 | [[Signals-Exit-Codes-and-Limits]] |
| errexit (`set -e`) | exit on certain failures, with a long list of exempt contexts | XCU 2.15 `set` | [[errexit-Semantics-and-Exceptions]] |
| trap | a registered action for a signal or the pseudo-signal `EXIT` | XCU 2.15 `trap` | [[Traps-and-EXIT]] |
| `eval` | concatenate arguments and run the result as shell input | XCU 2.15 `eval` | [[The-eval-Builtin]] |
| `exec` | replace the shell with a program, or apply redirections to the current shell | XCU 2.15 `exec` | [[The-exec-Builtin]] |
| dot (`.`), source | run a file's commands in the current environment | XCU 2.15 `dot` | [[Special-Built-ins-versus-Utilities]] |
| `read` | read one line from stdin into variables, splitting by `IFS` | (vault) | [[The-read-Builtin]] |
| `getopts` | parse short options into a variable and `OPTIND` | (vault) | [[The-getopts-Builtin]] |
| `set` options | `-e`, `-u`, `-f`, `-m`, `-x` and `-o` names, and `set --` for positionals | XCU 2.15 `set` | [[The-set-Builtin-and-Shell-Options]] |
| `test` / `[` | the conditional utility; arguments are parsed by count | (vault) | [[The-test-Builtin]] |
| `printf` vs `echo` | `printf` has a portable format language and `echo` does not have portable escapes | (vault) | [[printf-versus-echo]] |
| interactive shell | a processing mode suitable for direct user interaction | XBD 3.175 | [[Startup-File-Decision-Table]] |
| login shell | the shell started as a session's first process or with a login flag | (vault) | [[Startup-File-Decision-Table]] |
| POSIX 2024 changes | what POSIX.1-2024 added or clarified relative to the 2018 edition, including `$'...'` in XCU 2.2.4 | XCU 2.2.4 |  [[POSIX-2024-Changes]] |
| reading the standard | how to find and read XCU, XBD, XSH, and the rationale | (vault) | [[Reading-the-POSIX-Standard]] |

#### Bash

| Term | Meaning | Source | Explained in |
|---|---|---|---|
| bashism | a bash feature used in a script that claims `#!/bin/sh` | (vault) | [[Dash-and-Bashisms]] |
| POSIX mode | bash behaviour switch (`set -o posix`, or invoked as `sh`) that follows the standard more closely | (vault) | [[Bash-POSIX-Mode]] |
| indexed array | a bash variable with integer subscripts | (vault) | [[Indexed-Arrays]] |
| associative array | a bash 4+ variable with string keys, declared with `declare -A` | (vault) | [[Associative-Arrays]] |
| nameref | a variable that refers to another variable by name | (vault) | [[Namerefs-and-Dynamic-Scope]] |
| double bracket | `[[ ... ]]`, a reserved word with pattern and regex matching and no word splitting inside | XCU 2.4 (optional reserved word) | [[Double-Bracket-Conditional]] |
| brace expansion | `{a,b}` and `{1..3}` expanded before all other expansions | (vault) | [[Brace-Expansion]] |
| extended glob | `?(...)`, `*(...)`, `+(...)`, `@(...)`, `!(...)` pattern operators | (vault) | [[Extended-Globbing]] |
| process substitution | `<(cmd)` and `>(cmd)` replaced by a path to a pipe or `/dev/fd` entry | (vault) | [[Process-Substitution]] |
| coprocess | a background command with a two-way pipe to the shell | (vault) | [[Coprocesses]] |
| `pipefail` | an option making a pipeline's status the last non-zero stage status | (vault) | [[pipefail-and-PIPESTATUS]] |
| `PIPESTATUS` | a bash array of the statuses of the last pipeline's stages | (vault) | [[pipefail-and-PIPESTATUS]] |
| `mapfile` / `readarray` | read lines into an indexed array | (vault) | [[mapfile-and-readarray]] |
| `shopt` | the bash option builtin for non-`set` options such as `extglob` and `nullglob` | (vault) | [[Shell-Options-shopt]] |
| `BASH_REMATCH` | the array holding captures of the last `[[ =~ ]]` match | (vault) | [[Bash-Regex-and-BASH_REMATCH]] |
| ERR / DEBUG trap | bash pseudo-signal traps run on a failing command or before each command | (vault) | [[ERR-and-DEBUG-Traps]] |
| `inherit_errexit`, errtrace | options that carry `-e` into command substitutions and the ERR trap into functions | (vault) | [[inherit_errexit-and-errtrace]] |
| parameter transformation | `${x@Q}`, `${x@U}` and kin | (vault) | [[Bash-Parameter-Transformations]] |
| `printf -v`, `%q` | assign formatted output to a variable, and shell-quote a string | (vault) | [[printf-v-and-printf-q]] |
| `PS4`, `BASH_XTRACEFD` | the trace prefix and the descriptor that receives `set -x` output | (vault) | [[xtrace-PS4-and-BASH_XTRACEFD]] |
| `wait -n` / `-p` | wait for any one job, and report which one finished | (vault) | [[wait-n-and-wait-p]] |
| loadable builtin | a builtin compiled as a shared object and loaded with `enable -f` | (vault) | [[Loadable-Builtins]] |
| bash 3.2 | the last GPLv2 bash, shipped as `/bin/bash` on macOS | (vault) | [[Bash-3-2-on-macOS]] |
| startup files | the files bash reads depending on login, interactive, and `sh` invocation modes | (vault) | [[Bash-Startup-Files-and-Modes]] |
| introspection variables | `BASH_SOURCE`, `FUNCNAME`, `BASH_COMMAND`, `LINENO` and kin | (vault) | [[Bash-Introspection-Variables]] |

#### Other shells and shell history

| Term | Meaning | Source | Explained in |
|---|---|---|---|
| dash | the Debian Almquist shell, small and fast, the `sh` on Debian | dash `src/builtins.def.in` | [[Dash-and-Bashisms]] |
| BusyBox ash | the ash derivative inside BusyBox, the `sh` on Alpine | (vault) | [[BusyBox-ash]] |
| posh, yash | strict POSIX shells used to find non-portable constructs | (vault) | [[Strict-POSIX-Shells-posh-and-yash]] |
| mksh | the MirBSD Korn shell | (vault) | [[mksh]] |
| ksh93 | the AT&T Korn shell 93 line, with `ksh93u+m` as the maintained fork | (vault) | [[ksh93-Features]] |
| zsh native vs emulation | zsh with its own rules, versus `emulate sh` or `ksh` which adopt another shell's | (vault) | [[Zsh-Emulation-Modes]] |
| zsh expansion flags | `${(f)x}` style parameter flags | (vault) | [[Zsh-Expansion-Flags]] |
| zsh glob qualifiers | `*(.)`, `*(om[1])` file-attribute filters | (vault) | [[Zsh-Glob-Qualifiers]] |
| fish, nushell, Elvish, PowerShell | non-POSIX shells with different data models | (vault) | [[Shell-Landscape-What-Runs-Where]] |
| Oils / YSH | a bash-compatible shell and its new language | (vault) | [[Oils-and-YSH]] |
| Bourne shell | the original Bourne shell, which started the command language lineage that POSIX standardised | (vault) | [[Bourne-Shell]] |
| csh | the C shell, whose interactive features were adopted and whose scripting was criticised | (vault) | [[C-Shell-and-Its-Critique]] |
| pipe (history) | the McIlroy construct that made the filter model work | (vault) | [[McIlroy-and-Pipes]] |
| rc, es | the Plan 9 shell and its functional descendant | (vault) | [[rc-and-es]] |
| choosing a shell | the decision of target shell for a script, a login shell, or a system `sh` | (vault) | [[Choosing-a-Shell]] |
| Windows shells | WSL, MSYS2, and Cygwin and how each maps paths and processes | (vault) | [[Windows-Shells-WSL-MSYS2-and-Cygwin]] |

#### Text tools, userland, and data

| Term | Meaning | Source | Explained in |
|---|---|---|---|
| userland | the utilities above the kernel; four families: GNU, BSD (macOS), BusyBox, uutils | (vault) | [[Four-Userlands-GNU-BSD-BusyBox-uutils]] |
| BRE / ERE / PCRE | POSIX basic and extended regex and the Perl-compatible dialect | (vault) | [[BRE-ERE-and-PCRE]] |
| leftmost-longest | the POSIX rule for choosing among matches, unlike backtracking engines | (vault) | [[POSIX-Leftmost-Longest-Matching]] |
| ReDoS | exponential regex time on backtracking engines under crafted input | (vault) | [[ReDoS]] |
| locale, `LC_ALL` | the settings that decide collation, character classes, and encoding | (vault) | [[Locale-and-LC_ALL]] |
| hold space | sed's second buffer, next to the pattern space | (vault) | [[sed-Pattern-and-Hold-Space]] |
| awk record, field | an `RS`-delimited input unit and its `FS`-delimited pieces | (vault) | [[awk-Language]] |
| `xargs` batching | building argument lists up to a size bound and running the command per batch | (vault) | [[xargs-and-Argument-Batching]] |
| `-print0` | NUL-terminated names, the only separator a filename cannot contain | (vault) | [[find-print0-and-exec-Plus]] |
| stdio buffering | full buffering when stdout is not a terminal, which reorders and delays output | (vault) | [[stdio-Buffering-and-stdbuf]] |
| stable sort | a sort that keeps the input order of equal keys | (vault) | [[sort-Keys-and-Stability]] |
| jq path | a sequence of keys and indexes addressing a value in a JSON document | (vault) | [[jq-Paths-and-Updates]] |
| idempotent install | an installation that can be rerun with the same end state | (vault) | [[install-and-Atomic-Deployment]] |
| `mktemp` | create a unique temporary file or directory safely | (vault) | [[mktemp]] |
| `flock` | advisory-lock a file around a command | (vault) | [[flock]] |
| `timeout` | run a command with a time limit and a distinct exit status | (vault) | [[timeout]] |
| `nohup`, `setsid` | detach a command from its terminal's hangup and session | (vault) | [[nohup-and-setsid]] |
| checksum | a digest used to detect corruption or tampering | (vault) | [[Checksums-and-Integrity]] |
| userland portability trap | a flag or behaviour that differs across GNU, BSD, and BusyBox utilities | (vault) | [[Userland-Portability-Traps]] |

#### Robustness, concurrency, security, and operations

| Term | Meaning | Source | Explained in |
|---|---|---|---|
| strict mode | `set -euo pipefail` as a bundle, with documented exceptions and holes | (vault) | [[Unofficial-Strict-Mode-Critique]] |
| idempotent script | a script whose repeated run reaches the same end state | (vault) | [[Idempotent-Scripts]] |
| atomic write | write to a temporary name in the same directory then rename | (vault) | [[Atomic-Writes]] |
| stale lock | a lock held by a process that no longer exists | (vault) | [[Locking-and-Stale-Locks]] |
| graceful shutdown | handling `SIGTERM` by finishing or draining work before exit | (vault) | [[Graceful-Shutdown]] |
| signal propagation | forwarding a signal from a parent script to its children | (vault) | [[Signal-Propagation-to-Children]] |
| bounded job pool | at most N concurrent background jobs, started and reaped explicitly | (vault) | [[Bounded-Job-Pools]] |
| output interleaving | the mixing of two writers' output when writes exceed the atomic size | (vault) | [[Output-Interleaving-and-Append-Atomicity]] |
| missed run | a scheduled run skipped because the machine or the scheduler was down | (vault) | [[Overlap-Prevention-and-Missed-Runs]] |
| cron, systemd timer, launchd | the three common schedulers on Unix, Linux, and macOS | (vault) | [[cron]] |
| command injection | attacker text reaching a shell parse as code | (vault) | [[Command-Injection]] |
| argument injection | attacker text reaching a program's options; `--` ends option parsing | (vault) | [[Argument-Injection-and-Double-Dash]] |
| PATH hijacking | getting a program run by placing it earlier in `PATH` | (vault) | [[PATH-Hijacking]] |
| Shellshock | CVE-2014-6271: bash through 4.3 processed trailing strings after function definitions in environment variable values | NVD CVE-2014-6271 | [[Shellshock]] |
| xz backdoor | CVE-2024-3094: malicious code in the upstream xz tarballs from 5.6.0, injected through the liblzma build process | NVD CVE-2024-3094 | [[xz-Utils-Backdoor]] |
| TOCTOU | check-then-use races on a path, closed by operating on descriptors | (vault) | [[Path-Resolution-and-Symlink-Races]] |
| privilege drop | giving up elevated identity in the right order | (vault) | [[Dropping-Privileges]] |
| restricted shell | a shell mode that limits `cd`, `PATH` changes, and redirections | (vault) | [[Restricted-Shells]] |
| supply-chain pinning | fixing a dependency by digest, not by name | (vault) | [[Supply-Chain-Pinning-and-Verification]] |
| ShellCheck | the static analyser for shell, and `SCnnnn` its warning codes | (vault) | [[ShellCheck-Warning-Families]] |
| bats | the Bash Automated Testing System | (vault) | [[bats-core]] |
| shfmt | the shell formatter | (vault) | [[shfmt]] |
| golden output test | a test that compares output to a stored expected file | (vault) | [[Golden-Output-Tests]] |
| characterization test | a test that records the current behaviour of legacy code before changing it | (vault) | [[Characterization-Tests-for-Legacy-Scripts]] |
| fork avoidance | doing work in builtins and single passes to avoid process creation | (vault) | [[Fork-Avoidance]] |
| runbook | an operational procedure kept as tested code | (vault) | [[Runbooks-as-Tested-Scripts]] |
| load average | the exponentially damped count of runnable and uninterruptible tasks | (vault) | [[top-and-Load-Average]] |
| container entrypoint | the script that is PID 1 of a container, and what that implies for signals | (vault) | [[Entrypoint-Script-Patterns]] |
| agent shell | a shell session driven by an AI agent, with its own quoting and sandboxing issues | (vault) | [[How-Agents-Execute-Shell]] |

## Numbers and limits

Every number below is sourced and dated, or produced by the lab (stated in the Source column).
The lab figures are from one run on 2026-11-28 on macOS 27.3 (Darwin, arm64) with bash 5.3.15, bash 3.2.57, dash (Homebrew build), zsh 5.9.2, and ksh93u+ 2012-08-01.

| Quantity | Value | Source |
|---|---|---|
| special built-ins in POSIX.1-2024 | 15 | counted from the section list of XCU 2.15 (as of 2026-11) |
| required reserved words | 16: `!`, `{`, `}`, `case`, `do`, `done`, `elif`, `else`, `esac`, `fi`, `for`, `if`, `in`, `then`, `until`, `while` | XCU 2.4 |
| optional reserved words | 6: `[[`, `]]`, `function`, `namespace`, `select`, `time` | XCU 2.4 |
| special parameters | 8: `*`, `@`, `#`, `?`, `-`, `$`, `!`, `0` | XBD 3.350 |
| intrinsic utilities | 16, from `alias` to `wait` | XCU 1.7 |
| control operators | 10 symbols (`&`, `&&`, `(`, `)`, `;`, `;;`, `;&`, newline, `\|`, `\|\|`) plus the end-of-input indicator | XBD 3.85 |
| standard descriptors | 0, 1, 2 | XBD 3.141 |
| command not found | 127 | XCU 2.8.2; lab `status` probe printed `notfound=127` |
| found but not executable | 126 | XCU 2.8.2; lab printed `notexec=126` |
| exit value range seen by `wait` | 0 to 255 (`WEXITSTATUS`, modulo 256 for C programs) | XCU 2.8.2 |
| status of a child killed by `SIGKILL` | 137 in bash, dash, zsh, mksh, posh, BusyBox ash; 265 in ksh93u+ 2012 and ksh93u+m 1.0.10; 393 in yash | lab printed 137 and 265 locally; the other shells from the lab's `status` probe in the shell matrix (as of 2026-11), yash 393 = 384 + 9 |
| `SIGHUP`, `SIGINT`, `SIGQUIT`, `SIGKILL`, `SIGPIPE`, `SIGTERM` | 1, 2, 3, 9, 13, 15 on Linux x86 and ARM | man `signal(7)` |
| `SIGSTOP` | 19 on Linux x86 and ARM; 17 on macOS | man `signal(7)`; macOS value from the shell matrix |
| `SIGRTMIN` | 34 under glibc, 35 under musl | shell matrix (as of 2026-10) |
| `PIPE_BUF` | at least 512 by POSIX; 4096 on Linux | man `pipe(7)` |
| pipe capacity | 65536 bytes default on Linux since 2.6.11; 16 KiB growing to 64 KiB on macOS | man `pipe(7)`; macOS from the shell matrix |
| Linux `ARG_MAX` | a quarter of the soft stack limit, at most 3/4 of 8 MiB, floor of 32 pages | man `execve(2)` |
| Linux per-string limit in `argv` | 32 pages (`MAX_ARG_STRLEN`), 131072 bytes with 4 KiB pages | man `execve(2)` |
| `$$` in a subshell | the parent shell's pid | XCU 2.5.2; lab `ids` printed `subshell_pid_same=yes` |
| zombie state letter | `Z` while the parent lives, gone after it exits | lab `zombie` probe printed `while_parent_lives=Z after_parent_exits=reaped` |

## Portability

The vocabulary is portable where POSIX defines it, and the table shows the places where an implementation's behaviour for a defined word differs.
Cells marked "lab" were produced by the probe in the lab on 2026-11-28 on the macOS host; "matrix" cells are the same probe run in the shell matrix images (Debian 13 for mksh R59c, posh 0.14.1, and ksh93u+m 1.0.10; Alpine 3.22 for BusyBox ash 1.37.0 and yash; as of 2026-11), and mksh gave the same answers on both images; the POSIX sh column cites the specification.
A "2012" tag means ksh93u+ 2012-08-01 (macOS `/bin/ksh`), which differs from ksh93u+m, although the two agree on every row below.

| Behaviour behind the term | POSIX sh | macOS bash 3.2 as `sh` | bash 5.3 default | zsh native | `zsh --emulate sh` | dash | ksh93 | mksh | yash | posh | BusyBox ash |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `x=1 :` leaves `x` set (special built-in assignment prefix) | yes (XCU 2.15) | yes (lab) | no (lab); yes with `set -o posix` (lab, bash 3.2 as `sh`) | no (lab) | yes (lab) | yes (lab) | yes (lab, 2012) | yes (matrix) | yes (matrix) | yes (matrix) | yes (matrix) |
| `v=1 true` leaves `v` set (regular built-in) | no (XCU 2.15) | no (lab) | no (lab) | no (lab) | no (lab) | no (lab) | no (lab, 2012) | no (matrix) | no (matrix) | no (matrix) | no (matrix) |
| a failing `.` in a script ends the shell (special built-in error) | yes (XCU 2.8.1) | yes (lab) | no (lab); yes in POSIX mode (lab, bash 3.2 as `sh`) | no (lab) | yes (lab) | yes (lab) | yes (lab, 2012) | no, prints `after` (matrix) | yes (matrix) | no, prints `after` (matrix) | yes (matrix) |
| a failing `cd` in a script ends the shell (regular built-in error) | no (XCU 2.8.1) | no (lab) | no (lab) | no (lab) | no (lab) | no (lab) | no (lab, 2012) | no (matrix) | no (matrix) | no (matrix) | no (matrix) |
| status of a child killed by `SIGKILL` | greater than 128 (XCU 2.8.2) | 137 (lab) | 137 (lab) | 137 (lab) | 137 (lab) | 137 (lab) | 265 (lab, 2012) | 137 (matrix) | 393 (matrix) | 137 (matrix) | 137 (matrix) |
| unquoted `$x` with `x='a  b'` splits into 2 fields | yes (XCU 2.6.5) | yes (lab) | yes (lab) | no, 1 field (lab) | yes (lab) | yes (lab) | yes (lab, 2012) | yes (matrix) | yes (matrix) | yes (matrix) | yes (matrix) |
| `echo data \| read v` leaves `v` set | allowed either way (XCU 2.13) | no (lab) | no (lab) | yes (lab) | no (lab) | no (lab) | yes (lab, 2012) | no (matrix) | no (matrix) | no (matrix) | no (matrix) |

The `alias` built-in is absent in posh 0.14.1 (matrix), although POSIX lists `alias` among the intrinsic utilities (XCU 1.7), so "intrinsic" is a requirement on a conforming shell and not a guarantee about every shell people call `sh`.
Native zsh and `zsh --emulate sh` differ in more than the rows above; the emulation note is the place for the full list.

| Utility behind a term | GNU | BSD and macOS | BusyBox | uutils |
|---|---|---|---|---|
| `getconf _POSIX_PIPE_BUF` | rejected by glibc 2.41, fixed in glibc 2.43 (matrix) | 512 (matrix) | musl's `getconf` prints 512 (matrix) | not measured |
| `ls -i FILE` prints the inode number first | not measured | yes (lab) | not measured | not measured |
| `mktemp -d TEMPLATE` creates a directory | not measured | yes (lab) | not measured | not measured |
| process state letter from `ps -o stat= -p PID` | not measured | `Z` for a zombie (lab) | not measured; the probe reads `/proc/PID/stat` first on Linux | not measured |

## Worked example

The lab is [lab](../labs/27-shell-and-unix-glossary/): `glossary-probe.sh` computes the fact behind one term per mode (13 modes), and `glossary.bats` asserts each fact per shell family (16 tests).
The excerpt below is a simplified excerpt of `glossary-probe.sh`: `probe_params` and `probe_assign` are verbatim, `probe_fd` and `probe_zombie` omit the scratch-directory setup and the polling loops.

```sh
probe_params() {
  unset u
  e=
  printf 'u-=%s u:-=%s e-=[%s] e:-=%s u+=[%s] e+=%s e:+=[%s] len=%s\n' \
    "${u-d}" "${u:-d}" "${e-d}" "${e:-d}" "${u+s}" "${e+s}" "${e:+s}" "${#e}"
}

probe_assign() {
  unset v
  case ${1-} in
    SPECIAL) v=1 : ;;
    REGULAR) v=1 true ;;
    *) exit 2 ;;
  esac
  printf '%s v=%s\n' "$1" "${v-unset}"
}

probe_fd() {
  # "$d/data" holds the lines one, two, three
  exec 3<"$d/data"
  exec 4<&3
  exec 5<"$d/data"
  read -r a <&3
  read -r b <&4
  read -r c <&5
  printf 'fd3=%s dup_fd4=%s open_fd5=%s\n' "$a" "$b" "$c"
}

probe_zombie() {
  (
    /bin/sleep 30 &
    echo $! >"$d/pid"
    exec /bin/sleep 30
  ) &
  holder=$!
  # poll until "$d/pid" is written and is_sleep "$holder" (the parent has exec'd sleep), then:
  read -r pid <"$d/pid"
  kill "$pid"
  # poll stat_of "$pid" until it reads Z, then end the parent and poll until the zombie is gone
  kill "$holder"
  wait "$holder" 2>/dev/null
}
```

Captured output, one run on 2026-11-28 with bash 5.3.15 on macOS (Darwin 27.3, arm64), each line from `bash glossary-probe.sh MODE` with `TMPDIR` set to a directory under the job directory:

```text
$ bash glossary-probe.sh status
notexec=126 notfound=127 killed=137 plain=3
$ bash glossary-probe.sh params
u-=d u:-=d e-=[] e:-=d u+=[] e+=s e:+=[] len=0
$ bash glossary-probe.sh fields
unquoted=2 quoted=1 at=2 star=1 empty_at=1 colon=3
$ bash glossary-probe.sh assign SPECIAL
SPECIAL v=unset
$ bash glossary-probe.sh assign REGULAR
REGULAR v=unset
$ bash glossary-probe.sh abort SPECIAL
before
after
$ bash glossary-probe.sh abort REGULAR
before
after
$ bash glossary-probe.sh ids
subshell_pid_same=yes child_pid=different
$ bash glossary-probe.sh fd
fd3=one dup_fd4=two open_fd5=one
$ bash glossary-probe.sh links
hard_inode=same
soft=symlink hard=not-symlink after_rm_hard=alive soft=dangling soft_entry=still-a-link
$ bash glossary-probe.sh fifo
fifo=yes regular=no
$ bash glossary-probe.sh env
count=2 names=exported=2 prefix=3 after_prefix=unset
$ bash glossary-probe.sh reserved
quoted_if=127 quoted_true=0 bare_if=0
$ bash glossary-probe.sh zombie
while_parent_lives=Z after_parent_exits=reaped
$ bash glossary-probe.sh orphan
reparented=yes
```

The special-built-in probes differ by shell in the same run.
Under `/bin/sh` (bash 3.2.57 in POSIX mode), dash, `zsh --emulate sh`, and ksh93u+ 2012, `assign SPECIAL` prints `SPECIAL v=1` and `abort SPECIAL` prints only `before`, because the shell exits at the failed `.`.
Under native zsh, `assign SPECIAL` prints `SPECIAL v=unset` and `abort SPECIAL` prints `before` and `after`, as bash 5.3 does.
Run in the shell matrix images, mksh and posh split the two properties: `assign SPECIAL` prints `SPECIAL v=1`, but `abort SPECIAL` prints `before` and `after`, so a missing dot script does not end them; BusyBox ash, yash, and ksh93u+m print only `before`.
All 16 tests of `glossary.bats` passed in each of seven configurations (bash 5.3, bash 3.2, bash 3.2 as `sh`, dash, native zsh, `zsh --emulate sh`, ksh93u+ 2012); the other shells of the matrix ran the probe directly but not the bats suite.

## Pitfalls

> [!warning] "builtin" used for both special and regular built-ins
> Trigger: a script relies on `VAR=x some_builtin` to scope a variable to one command, or on a builtin failure not stopping the script.
> Symptom: with `x=1 :` the variable stays set in dash, ksh93, and bash in POSIX mode, and is gone in bash default mode and native zsh; a failing `.` ends the script in dash and POSIX-mode bash and is ignored in bash default mode (lab, this page), and also in mksh and posh, which do keep the assignment (shell matrix).
> Fix: never depend on either behaviour; assign on its own line and unset it, or run the command in a subshell, and test the script under dash and bash.
> Source: POSIX.1-2024 XCU 2.15 and 2.8.1.

> [!warning] "the pipe ate my variable"
> Trigger: `cmd | read v` followed by use of `v`.
> Symptom: `v` is empty in bash, dash, and `zsh --emulate sh`, and set in native zsh and ksh93u+ (lab, this page), empty in mksh, yash, posh, and BusyBox ash and set in ksh93u+m (shell matrix), because POSIX lets the shell run any pipeline command, including the last, in either a subshell or the current environment (XCU 2.13).
> Fix: read from a here-document or a temporary file, or restructure so the consumer does all the work inside the pipeline stage; bash also has `shopt -s lastpipe`, which runs the last command of a pipeline in the current shell environment only "if set, and job control is not active" (bash(1), https://man7.org/linux/man-pages/man1/bash.1.html; `echo data | read v` then kept `v=data` under bash 5.3.15).

> [!warning] Treating `$$` as a process identity inside subshells
> Trigger: logging `$$` from a subshell or function to tell workers apart.
> Symptom: every worker prints the same number, because `$$` expands to the invoking shell's process ID in a subshell (XCU 2.5.2; lab `ids` probe).
> Fix: use `sh -c 'echo $$'` when a real new process is wanted, or record `$!` when the worker is started in the background; bash also has `$BASHPID`, which "expands to the process ID of the current bash process" and differs from `$$` in subshells (bash(1); bash 5.3.15 printed a different value inside `$( ... )`).

> [!warning] Confusing exit status with wait status
> Trigger: comparing `$?` against 9 to detect a `SIGKILL`.
> Symptom: the comparison never matches, because a signalled child shows as 128+N in most shells, 256+N in ksh93, and 384+N in yash (lab, matrix), and the standard only promises "greater than 128" (XCU 2.8.2).
> Fix: treat any value above 128 as signal death and recover the signal number as `$? - 128` only on shells you have measured, or avoid the question by using a program that reports the signal itself.

> [!warning] Zombies accumulating under a long-lived parent
> Trigger: a long-running script or container entrypoint starts background jobs and never waits for them.
> Symptom: `ps` shows `Z` entries that `kill` cannot remove, and with enough of them the kernel process table fills and `fork` fails (man `wait(2)` NOTES; lab `zombie` probe).
> Fix: `wait` for every child, or run a real init such as `tini` as PID 1 so that orphans are reaped (see the PID 1 note).

> [!warning] Mixing "null" and "unset" in `${x:-d}` versus `${x-d}`
> Trigger: a default written with the colon where the empty string is a legitimate value, or without the colon where an empty environment variable should count as missing.
> Symptom: `e=` then `${e:-d}` gives `d` while `${e-d}` gives an empty string; the lab prints both on the same line.
> Fix: choose the form deliberately and write a comment when the empty case matters.

> [!warning] Treating the environment as configuration instead of input
> Trigger: a service or CGI-style wrapper starts bash with a value an attacker influences placed in an environment variable.
> Symptom: CVE-2014-6271 (Shellshock): "GNU Bash through 4.3 processes trailing strings after function definitions in the values of environment variables", which allows code execution through a crafted environment (NVD, published 2014-09-24).
> Fix: treat every inherited variable as untrusted input, pass the child a minimal environment with `env -i` and an explicit list, and update the shell; the vocabulary lesson is that an "environment variable" is data from another process, not a shell variable you control.

> [!warning] A word that is a reserved word in one shell and a command in another
> Trigger: a function or command named `function`, `select`, `time`, `namespace`, or `[[`.
> Symptom: XCU 2.4 lets an implementation treat these six as reserved words with unspecified results, so a program that names a command one of them is not portable; quoting the word (`'if'`) makes a reserved word a command name, which fails with 127 (lab `reserved` probe).
> Fix: do not name functions after reserved words; quote only when you mean the command.

## Security and robustness

- Vocabulary errors become vulnerabilities at the boundaries where words change layers: "argument" versus "parameter" (an option smuggled in as an operand), "word" versus "field" (an unquoted expansion splitting a filename), "environment" versus "variable" (an exported variable reaching a privileged child), and "special built-in" versus "regular built-in" (an assignment prefix that persists and later changes `PATH` or `IFS`).
- The first line of defence for each is the same: quote every expansion, end options with `--`, and build `argv` as an array or with `"$@"` rather than as one string handed to `eval` or `sh -c`.
- A reserved word is not a command, so a variable that holds `if` or `!` cannot be run as one; a variable holding a command name runs it, which is why `$cmd` from input is a command-injection route (see the linked notes under "Related").
- A zombie costs a process-table slot (man `wait(2)`), so a service that starts children without waiting is a slow denial of service on its own host, and a good reason to run an init as PID 1 in a container.
- The probes in this lab create scratch directories with `mktemp -d`, remove only those directories, bound every wait loop, and leave no background process after a normal run; the zombie probe kills both of its `sleep` processes and waits for the parent, and the orphan probe kills its re-parented `sleep`.
- Fake credentials: none are used here; any example secret in the linked notes must carry an obviously invalid placeholder.

## The principal's view

The decision is how much vocabulary to standardise on, and where.
For a team, standardise on the POSIX term wherever one exists ("special built-in", "process group", "open file description") and name the shell when a term is a shell's own ("nameref", "extglob", "zsh glob qualifier"), because a reviewer who must guess which of three meanings a comment intends will approve the wrong thing.
The trade-off is rigidity: POSIX terms are sometimes stiffer than working usage ("job" for a pipeline is friendlier than "process group"), so pick one usage per document and put the other in a parenthesis the first time.
For incident reviews, write the layer next to the word ("kernel: process group; shell: job") the first time a cause is named, since that single habit separates "the signal reached the wrong process group" from "the shell did not forward the signal".
Use a different tool when the question is no longer about a name: a failing behaviour is settled by a lab or a trace (`strace`, `dtruss`, the shell's `set -x`), and a portability question is settled by running the matrix, not by arguing from a definition.
When a glossary term turns out to need a data structure to describe (a job table with states, a tree of process groups), that is the signal to stop writing shell and use a language with types.

## Interview questions

> [!question] L5: What is the difference between a special built-in and a regular built-in, and why does it matter to a script author?
>
> > [!success]- Answer
> > POSIX XCU 2.15 gives two differences.
> > An error in a special built-in may abort a non-interactive shell, and a variable assignment preceding a special built-in affects the current execution environment.
> > There are 15 of them, including `:`, `.`, `eval`, `exec`, `exit`, `export`, `readonly`, `return`, `set`, `shift`, `trap`, and `unset`.
> > It matters because the same `x=1 command` leaves `x` set after `:` in dash and set after nothing in bash default mode, so a script that scopes a variable that way is not portable.
> >
> > Follow-up: where in command search do special built-ins sit relative to functions?

> [!question] L5: Predict the output of `unset u; e=; echo "${u-a}${e-b}${u:-c}${e:-d}"` and say why.
>
> > [!success]- Answer
> > It prints `acd`.
> > `${u-a}` is `a` because `u` is unset; `${e-b}` is the empty string because `e` is set (to null) and the plain form tests only set-ness.
> > `${u:-c}` is `c` and `${e:-d}` is `d`, because the colon forms treat null like unset.
> > Run directly, bash, dash, and zsh each print `acd`.
> >
> > Follow-up: which of `-`, `+`, `=`, `?` have colon variants, and do they all treat null the same way?

> [!question] L5: Why does `printf 'data\n' | read v; echo "$v"` print an empty line in bash and `data` in ksh93?
>
> > [!success]- Answer
> > Each command of a multi-command pipeline is in a subshell environment, "as an extension, however, any or all commands in a pipeline may be executed in the current environment" (XCU 2.13).
> > Bash runs `read` in a subshell so `v` is lost; ksh93 and native zsh run the last stage in the current shell so `v` survives.
> > `zsh --emulate sh` printed an empty line in the lab, so emulation changes this too.
> > The portable fix is to feed `read` from a here-document or a file, not a pipe.
> >
> > Follow-up: what does `shopt -s lastpipe` change in bash and when does it not help?

> [!question] L6: Walk through what happens between typing `./deploy.sh` and the first line running, in glossary terms.
>
> > [!success]- Answer
> > The shell tokenises the line into words and expands them into fields, then finds a command name containing a slash, so command search is skipped (XCU 2.9.1.4).
> > It forks a child process, which sets up redirections and then calls `execve` with the fields as `argv` and the exported variables as `envp`.
> > The kernel reads the `#!` line, replaces the child image with the interpreter, and passes the script path as an argument.
> > The parent shell waits, and the child's termination becomes a wait status, then `$?`.
> > If the file is not executable the status is 126; if it does not exist, 127.
> >
> > Follow-up: which of those steps change if the command is a function or a special built-in?

> [!question] L6: Debug this script: it should stop when `load_config` fails, but it keeps going.
>
> ```sh
> set -e
> load_config || echo "config missing"
> deploy
> ```
>
> > [!success]- Answer
> > The `||` list makes `load_config` a non-final member of an AND-OR list, so `set -e` does not exit on its failure (XCU 2.15 `set`, the exempt contexts), and `echo` then succeeds and the list's status is 0.
> > The script continues to `deploy`.
> > Fix: handle the failure explicitly with `load_config || { echo "config missing" >&2; exit 1; }`, and do not rely on `-e` for control flow.
> > The vocabulary point is "AND-OR list" and "exit status", not "error".
> >
> > Follow-up: which other contexts suppress `set -e` and why did the standard choose them?

> [!question] L6: A process shows state `Z` in `ps`, so who must act, and what does `kill -9` do to it?
>
> > [!success]- Answer
> > A zombie is a terminated process whose status the parent has not consumed (XBD 3.426); it has no running code, so `kill` has nothing to deliver to.
> > The parent must call `wait`, or the parent must exit so that init or a subreaper adopts and reaps it (man `wait(2)`).
> > In a container whose PID 1 is the application, nobody reaps orphans, which is the case for `tini`.
> > The lab's `zombie` probe shows `Z` while the parent lives and nothing after it exits.
> >
> > Follow-up: how does `SA_NOCLDWAIT` or ignoring `SIGCHLD` change this?

> [!question] L7: Why can `$?` after a killed child be 137, 265, or 393, and what should portable code do?
>
> > [!success]- Answer
> > POSIX only requires "greater than 128" and permits values above 255 (XCU 2.8.2), so each shell picks a base: 128+N in most shells, 256+N in ksh93, 384+N in yash.
> > The kernel's wait status is separate: `WIFSIGNALED` and `WTERMSIG` carry the signal and `WEXITSTATUS` carries the low 8 bits of a normal exit.
> > Portable code tests `[ "$status" -gt 128 ]` and logs the number, and never compares against 137.
> > A wrapper that must report the signal precisely should be written in C or use a tool that calls `wait` and prints `WTERMSIG`.
> >
> > Follow-up: how does the shell turn a real `exit 143` into the same number as a `SIGTERM` death, and is that a problem?

> [!question] L7: Define "job" for a design review and show where the shell's meaning and the kernel's meaning part ways.
>
> > [!success]- Answer
> > In the shell a job is a background, foreground, or suspended unit created when a list runs with job control enabled (XBD 3.180); the shell puts a pipeline in its own process group, so job and process group coincide.
> > With job control off, which is every non-interactive script, an asynchronous list stays in the shell's process group, so there is a background job but no separate process group, and a terminal signal sent to the group reaches both the script and its jobs.
> > The kernel knows only processes, process groups, and sessions; a "job table" lives in the shell.
> > A review should therefore say "process group" for signalling and "job" for the shell's bookkeeping.
> >
> > Follow-up: what does a session leader's exit do to a foreground process group?

> [!question] L7: How would you evaluate a proposal to put `export` in a function so the variable is "scoped"?
>
> > [!success]- Answer
> > `export` is a special built-in, so it changes the shell's execution environment (XCU 2.13, 2.15), and a function runs in the current environment, not a subshell.
> > The exported variable persists after the function returns and is passed to every later child, which is the opposite of scoping.
> > Only a subshell, or an assignment prefix on an external command, limits the effect to a copy of the environment.
> > In dash, the `local` built-in is declared in the same table as `export` with the flags `-as` (special, assignment) in `src/builtins.def.in`, which is an implementation choice and not in the standard.
> >
> > Follow-up: what does `local` do in POSIX sh, where it is not defined?

## Related

Prerequisites: [[Shell-Landscape-What-Runs-Where]], [[Reading-the-POSIX-Standard]], [[Processes-fork-exec-and-wait]], [[Special-Built-ins-versus-Utilities]], [[Subshells-and-the-Execution-Environment]]
Next: [[Shell-Feature-Portability-Map]]
See also: [[Userland-Differences-Map]], [[Signals-Exit-Codes-and-Limits]], [[ShellCheck-Warning-Index]], [[Expansion-and-Redirection-Cheat-Sheet]], [[sed-awk-and-jq-Quick-Reference]], [[Incident-One-Liner-Cookbook]], [[Shell-Reading-List]], [[Shell-Mastery-Study-Plan]], [[Staff-Bar-for-Shell-and-Unix]], [[Predict-the-Output-Drills]], [[Debug-This-Script-Drills]]

## Further reading

- POSIX.1-2024 XCU chapter 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative text for tokens, expansions, command search, exit status, the execution environment, and the 15 special built-ins.
- POSIX.1-2024 XBD chapter 3, Definitions (https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap03.html): the defined terms for process, process group, session, file descriptor, open file description, FIFO, zombie, and word.
- POSIX.1-2024 XCU chapter 1, section 1.7 Intrinsic Utilities (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html): the 16 utilities exempt from the `PATH` search.
- Linux man-pages `credentials(7)` (https://man7.org/linux/man-pages/man7/credentials.7.html): the clearest short statement of process groups, sessions, controlling terminals, and foreground jobs.
- Linux man-pages `wait(2)` (https://man7.org/linux/man-pages/man2/wait.2.html): zombies, adoption by init or a subreaper, and what a parent must do.
- Linux man-pages `execve(2)` (https://man7.org/linux/man-pages/man2/execve.2.html): the argument and environment size limits and how they are derived.
- Linux man-pages `pipe(7)` (https://man7.org/linux/man-pages/man7/pipe.7.html): pipe capacity and `PIPE_BUF` atomicity.
- Linux man-pages `signal(7)` (https://man7.org/linux/man-pages/man7/signal.7.html): signal numbers, default actions, and the two uncatchable signals.
- dash `src/builtins.def.in` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/builtins.def.in): one implementation's flag table for special, assignment, and standard-utility built-ins.
- dash `src/exec.c` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c): `find_command` and `typecmd`, the command search and the "special shell builtin" description.
