---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://people.eecs.berkeley.edu/~brewer/cs262/unix.pdf"
  - "https://web.archive.org/web/2020/https://www.bell-labs.com/usr/dmr/www/cacm.html"
  - "https://web.archive.org/web/2020/https://www.bell-labs.com/usr/dmr/www/hist.html"
  - "https://web.archive.org/web/2020/https://www.bell-labs.com/usr/dmr/www/retro.html"
  - "https://web.archive.org/web/2020/https://www.bell-labs.com/usr/dmr/www/1stEdman.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://crates.io/crates/coreutils"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/fork.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/pipe.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/dup2.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/waitpid.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/lseek.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/link.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/unlink.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap04.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/sys_stat.h.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/pwd.h.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/redir.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/file.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/exec.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pipe.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/read_write.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/namei.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/binfmt_script.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/ext2/ext2.h"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/fork.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/include/linux/pipe_fs_i.h"
  - "https://man7.org/linux/man-pages/man2/fork.2.html"
  - "https://man7.org/linux/man-pages/man2/open.2.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
---

# The UNIX Time-Sharing System Paper

> [!summary] Claim
> In eleven pages Ritchie and Thompson specified the contract every shell still implements: small-integer descriptors, `fork` plus `exec` plus `wait` as the only way to run a program, and a shell that is an ordinary user program which rewires descriptors 0 and 1 in the child before `exec`.

Part of [History and Primary Sources](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the shell reads a line, `fork`s, the child makes descriptor 0 or 1 refer to the file after `<` or `>` (the paper closes the descriptor and calls `open`, relying on the lowest unused number being returned) and calls `exec`; the parent `wait`s unless the line ends in `&` (paper sections 6.1 and 6.5; POSIX.1-2024 XCU 2.7 and XSH 2.6).
- Rule: a command sees only descriptors 0, 1 and 2 and its argument strings; the redirection operands never reach it, so no command needs redirection code, and a pipeline is the same idea with a pipe in place of a file.
- Trap: the paper describes 1974 to 1978 systems, and several sentences are false today: directories cannot be read with `read`, `lseek` on a pipe fails, command search starts in the current directory in the paper but not in POSIX, and a command that reads standard input eats the rest of a script fed on standard input.
- Portability: the model is the same in every shell, but asynchronous-command details differ (zsh 5.9.2 does not give `&` commands `/dev/null` as standard input, posh and an old mksh leave `SIGINT` and `SIGQUIT` at default in background jobs, and a `SIGTERM`-killed job reports 143, 271 or 399 depending on the shell).
- When not to use it: as a design guide for new systems (no locks, no threads, 14-character names, bytes only); use it as the reference for why the shell is shaped this way, and use `posix_spawn` or a real language runtime when you spawn many processes.

## Mental model

```mermaid
flowchart LR
  T["input on fd 0<br/>terminal, file or pipe"] -->|"read until newline"| S["shell (parent)<br/>split words, find redirections, pipes and the ampersand"]
  S -->|"fork"| C["child: still the shell's code<br/>close fd, then open or dup<br/>so fd 0 or 1 is the file"]
  C -->|"exec file args"| P["command image<br/>fds 0, 1, 2 already wired<br/>opened files unaltered"]
  P -->|"exit status"| S
  S -->|"wait, skipped when the line ends in &"| S
```

The shell is the only program that knows file names after `<` and `>`.
It reads one line from descriptor 0, splits it into words, and calls `fork`; parent and child are two copies of the same program sharing every open file.
In the child, the shell closes descriptor 0 or 1 and opens the named file, which the kernel hands back as that same lowest number, then `exec` replaces the shell's code with the command while open files, current directory and parentage survive.
The command writes to descriptor 1 without knowing whether it is a terminal, a file, or a pipe, and when it exits the parent's `wait` returns the status and the loop prompts again; `&` skips only the `wait`.

## How it works

### The two published texts

The paper exists in two printed versions, and numbers differ between them.
It was presented at the Fourth ACM Symposium on Operating Systems Principles at Yorktown Heights on 15 to 17 October 1973, printed in Communications of the ACM 17(7), July 1974, pages 365 to 375, and revised for The Bell System Technical Journal 57(6) part 2, July-August 1978 (the electronic edition's own note, Ritchie's page).
The 1974 text describes the PDP-11/40 and /45 system and says there had been three versions of UNIX; the 1978 text describes the fourth version, on the PDP-11/70 and the Interdata 8/32, and says most differences are in the file system and in updated numbers.
Cite the version you mean: the descriptor count, the protection bits, the i-node layout, the `fork` interface and the kernel size all differ.

| Item | CACM 1974 | BSTJ 1978 |
|---|---|---|
| Installations | about 40 | over 600 |
| Descriptors a program starts with | 0 and 1 | 0, 1 and 2 |
| `fork` | `processid = fork(label)`, child continues at `label` | `processid = fork()`, returns 0 in the child |
| `seek` | `seek(filep, base, offset)` | `lseek(filep, offset, base)` |
| Protection bits | 7 (six rwx bits for owner and others, one set-user-ID) | 10 (nine rwx bits for owner, group, others, one set-user-ID) |
| i-node device addresses | 8, each to an indirect block of 256 addresses | 13: 10 direct, then single, double, triple indirect of 128 addresses |
| Largest file | 1,048,576 bytes | 1,082,201,088 bytes |
| `exec` | `arg1` should equal `file` so a program learns its name | no such sentence |
| `wait` status of an orphan | goes to the grandparent, and so on | not stated |

### Section III: the file system as the user sees it

There are three kinds of file: ordinary, directory, special.
A file is a string of bytes; text is lines ended by newline; "the structure of files is controlled by the programs that use them, not by the system" (paper section 3.1).
A directory entry is a name and a pointer, so "all links to a file have equal status" and a file disappears with its last link; directories always contain `.` and `..`, and links to directories are not allowed so the hierarchy is a rooted tree, because otherwise "it would be quite difficult to detect when the last connection from the root to a directory was severed" (section 3.2).
Names are at most 14 characters, which POSIX still carries as `{_POSIX_NAME_MAX}` 14, the minimum an implementation must accept (POSIX.1-2024 XBD limits.h).
Special files under `/dev` give three advantages: device and file I/O look alike, names have the same syntax, and the same protection applies (section 3.3).
`mount` replaces a leaf of the tree by a whole new subtree, and no link may cross file systems; POSIX keeps the second rule as an option, since `link()` fails with `EXDEV` where "the implementation does not support hard links between file systems" (POSIX.1-2024 XSH link).
Protection is a user ID, three permission triples, and a set-user-ID bit that lets the "carefully written commands" call privileged system entries; the paper's example is `mkdir`, a set-user-ID program owned by the super-user that checks its invoker, creates the directory, and writes `.` and `..` (section 3.5).
Descriptors are small integers; `open(name, flag)` and `create` return one, `read` and `write` move an implicit pointer, and `lseek` moves it from the start, the current position or the end with a possibly negative offset (section 3.6).
`read` may return fewer bytes than asked, a terminal never returns more than one line, and a zero return is end of file; POSIX says the same ("a read() from a file associated with a terminal may return one typed line", POSIX.1-2024 XSH read).
The paper declines to add locks: "locks are neither necessary nor sufficient, in our environment", unnecessary because there are no large single-file databases, insufficient because two editors that each copy the file cannot be saved by a lock (section 3.6).

### Section IV: the implementation of the file system

A directory entry holds a name and an i-number, an index into the i-list stored in a known place on the device; the i-node found there holds owner and group, protection bits, device addresses, size, three times (creation, last use, last modification), the link count, and a type code (BSTJ section IV).
Opening turns a path into an i-number by searching directories; the open file is then a system-table entry holding device, i-number and read/write pointer, indexed by the descriptor.
Linking copies the i-number into a new directory entry and increments the link count; unlinking decrements it and erases the entry, and at zero the blocks and the i-node are freed.
POSIX adds the open-file case the paper does not mention: when the count reaches 0 while a process still has the file open, the contents stay until the last reference closes (POSIX.1-2024 XSH unlink; lab `links` mode shows `nlink=0 read=data`).
Blocks are 512 bytes; the BSTJ i-node has 13 addresses: the first 10 point at the first 10 blocks, the 11th at an indirect block of 128 addresses, the 12th at a double-indirect block, the 13th at a triple-indirect block, so a file may grow to `(10 + 128 + 128^2 + 128^3) * 512` bytes, and bytes below 5,120 take one disk access, below 70,656 two, below 8,459,264 three, and the rest four, up to 1,082,201,088.
Linux's ext2 descendant keeps the idea with 12 direct pointers and three indirect ones in `i_block[EXT2_N_BLOCKS]`, `EXT2_N_BLOCKS` being 15 (linux-6.12 fs/ext2/ext2.h).
Reads and writes look synchronous and unbuffered to the user, but the system keeps a buffer cache, queues blocks to write, and pre-reads the next block when it sees sequential access; the paper's advice is that 512-byte units beat single bytes but the gain "is not immense".
The i-list also allows a consistency check independent of the directory tree, which only has to scan the linear list and verify that free and used space are disjoint and exhaustive; the paper notes the price, that "all directory entries for a file have equal status", so charging a file to a user is ambiguous.
Special files store a device type and subdevice number in the first address word, and the `mount` table maps an (i-number, device) pair to the root of the mounted device while a path is being scanned.

### Section V: processes and images

An image is "a computer execution environment": memory, registers, open files, current directory; a process is the execution of an image.
Text is write-protected and shared, data is private and growable, and the stack grows downward (section V).
Four calls cover the lifecycle.
`fork` splits one process into two with "independent copies of the original memory image" that "share all open files"; the parent gets the child's ID, the child gets 0 in the 1978 text (section 5.1).
`execute(file, arg1 ... argn)` replaces code and data while "open files, current directory, and inter-process relationships are unaltered", and "it resembles a 'jump' machine instruction rather than a subroutine call" because it returns only on failure (section 5.3).
`wait` suspends until a child ends and returns its ID, with an error if there are no descendants (section 5.4).
`exit(status)` destroys the image, closes the files, and notifies the parent through `wait` (section 5.5).
The lab shows each sentence on a modern kernel: `fork-memory` prints `x=1 child-status=42`, `fork-share` leaves `child` then `parent` in one file because the offset is shared, `exec-inherit` leaves `ABC` because the offset survives `exec`, and `wait-status` prints `matched=yes status=7 second=-1 ECHILD`.
A pipe is an inter-process channel read and written with the ordinary calls: "Neither process need know that a pipe, rather than an ordinary file, is involved", and since a pipe is passed by `fork` it "must be set up by a common ancestor" (section 5.2); the pseudo-code shows one `filep`, where POSIX `pipe()` returns two descriptors, the read end and the write end (POSIX.1-2024 XSH pipe).

What changed underneath:
- Descriptor table: the child gets its own table whose entries point at the same open file descriptions, which is why the offset is shared (POSIX.1-2024 XSH fork; linux-6.12 kernel/fork.c, `copy_files`, which calls `dup_fd`, or shares the table with `CLONE_FILES`).
- Cost: Linux `fork` is built on copy-on-write pages, not an image copy (man7 fork(2)); `SYSCALL_DEFINE0(fork)` calls `kernel_clone` (linux-6.12 kernel/fork.c).
- Threads: POSIX.1-2024 says a multi-threaded process's child "shall contain a replica of the calling thread" and must run only async-signal-safe operations until `exec`; the paper has no threads (POSIX.1-2024 XSH fork).
- Close-on-exec: `exec` keeps every descriptor except those with `FD_CLOEXEC` (POSIX.1-2024 XSH exec; linux-6.12 fs/exec.c, `begin_new_exec` calls `do_close_on_exec`); the paper has no such flag, and the lab's `exec-cloexec` mode prints `fd: closed EBADF`.
- Orphans: the 1974 text gives an orphan's exit status to the grandparent; the 1978 text drops the sentence.

### Section VI: the shell

The shell "is a command-line interpreter" and "is itself a command" with no privilege (sections 6 and 6.4).
A command line is words separated by spaces; the first word names a file, sought as given, and if not found the shell prefixes `/bin/` and tries again (section 6).
POSIX replaces that with `PATH` (POSIX.1-2024 XCU 2.9.1.4 and 2.9.1.6) and warns that an empty prefix is a legacy way to name the current directory (POSIX.1-2024 XBD 8.3, PATH).
`tsh`, the lab's shell, does the paper's search and has `-p` for the POSIX one; with a file named `cat` in the current directory, `cat <f` runs that file, which is the trap the paper's rule sets.

Standard I/O (6.1): a program starts with descriptors 0 and 1 open (0, 1 and 2 in 1978), and "the shell is able to change the standard assignments"; an argument prefixed by `>` makes descriptor 1 refer to that file for the command, one prefixed by `<` makes descriptor 0 do so, and the file name "is interpreted completely by the shell and is not passed to the command at all".
Descriptor 2 stays on the terminal so diagnostics are not lost in the output file.
POSIX makes this precise: the redirection "shall not appear in the arguments provided to the command", redirections are evaluated "from beginning to end", and a failure to open makes the redirection fail (POSIX.1-2024 XCU 2.7).

Filters (6.2): "a sequence of commands separated by vertical bars causes the shell to execute all the commands simultaneously" with each standard output delivered to the next standard input.
The paper's example is `ls | pr -2 | opr`, with the clumsier `ls >temp1`, `pr -2 <temp1 >temp2`, `opr <temp2` as the alternative, and the argument that putting every output option in `ls` would be "unwise for efficiency reasons".
A filter is a program that copies its standard input to its standard output with processing.
POSIX: for each command but the last the shell connects standard output to the next standard input "as if by creating a pipe", the pipeline's own plumbing happens "before any redirection specified by redirection operators", and the shell "shall wait for the last command ... and may also wait for all commands" (POSIX.1-2024 XCU 2.9.2).
The lab runs a megabyte through two pipeline stages in `head -c 1048576 /dev/zero | cat`, where Linux pipes hold 65,536 bytes by default (linux-6.12 include/linux/pipe_fs_i.h, `PIPE_DEF_BUFFERS` 16; man7 pipe(7)); the pipeline can only finish if both stages run at once.

Separators and background (6.3): `;` runs commands in order, `&` does not wait and prints the process ID, and parentheses group, as in `(date; ls) >x &`.
POSIX: an `&`-terminated AND-OR list runs asynchronously in a subshell, its exit status is zero, `$!` holds its process ID, and if job control is off its standard input "shall initially be assigned to an open file description that behaves as if /dev/null had been opened for reading only" (POSIX.1-2024 XCU 2.9.3.1; special parameter `!`, XCU 2.5.2).
The pid is printed as `[job] pid` only by an interactive shell with job control; a script must read `$!`.

Command files (6.4): `sh <tryout` runs the lines of `tryout` in order and ends at end of file; the shell "has further capabilities", parameters, filename expansion, conditionals and loops.
The lab's `tryout` test is the paper's example: a file containing `echo assembled`, `mv a.out testprog` and `./testprog` produces `assembled` then `ran testprog`.
Today a file with a `#!` line is run by the kernel (linux-6.12 fs/binfmt_script.c, `load_script`), and POSIX tells the shell to fall back to running a file that fails with `ENOEXEC` as a script (POSIX.1-2024 XCU 2.9.1.6).
POSIX also pins down the part the paper leaves implicit: when the shell reads commands from standard input and starts a command that reads it too, the shell "shall ensure that the standard input file pointer points directly after the command it has read" (POSIX.1-2024 XCU sh, STDIN), so `cat` in a script fed on standard input swallows the following lines; the lab's `eat` test and `tsh`'s byte-at-a-time `read_line` both show it.

The implementation (6.5) is five steps: the shell's `read` returns at a newline; the line is analysed into arguments; `fork`; the child tries `execute`; the parent `wait`s.
Background jobs are then "trivial": "the shell merely refrains from waiting".
Redirection is easy "because, by agreement, the smallest unused file descriptor is assigned when a new file is opened ... it is only necessary to close file 0 (or 1) and open the named file".
The association ends when the child dies, so "the shell need not know the actual names of the files that are its own standard input and output, because it need never reopen them".
The shell never terminates except at end of file on its input, and `sh <comfile` is the same loop running in a child of a shell.

The rule is now written down: "All functions that open one or more file descriptors shall, unless specified otherwise, atomically allocate the lowest numbered available ... file descriptor" (POSIX.1-2024 XSH 2.6, File Descriptor Allocation); Linux implements it in `alloc_fd`, which starts at `files->next_fd` and calls `find_next_fd`, and `__put_unused_fd` lowers `next_fd` when a descriptor is freed (linux-6.12 fs/file.c).
The lab's `lowest` mode closes 0 and 1, then opens three times with a close in between, and prints `0 1 0`.

Real shells have moved on in three ways while keeping the contract.
- `dash` still uses the paper's trick for background jobs: in `forkchild`, for a background job with no job control and the first process of the job, it runs `close(0); sh_open(_PATH_DEVNULL, O_RDONLY, 0);` after ignoring `SIGINT` and `SIGQUIT` (dash git as fetched 2026-11-29, src/jobs.c, `forkchild`).
- `bash` opens the file first and then `dup2`s it onto the target descriptor if the numbers differ (bash-5.3 redir.c, `do_redirection_internal`, which calls `redir_open` then `dup2 (fd, redirector)`), and `dash` does the same through `sh_dup2` (dash src/redir.c, `dupredirect`); the reason is that builtins and functions run inside the shell itself, so redirections must be undone afterwards, which `bash` records with `add_undo_redirect`, a problem the paper's all-commands-are-children model never has.
- `bash` sends an asynchronous command's standard input from `/dev/null` with `async_redirect_stdin`, which opens `/dev/null` and `dup2`s it to 0 (bash-5.3 execute_cmd.c, called from `execute_simple_command`, `execute_disk_command` and `execute_in_subshell`), and its `do_redirection_internal` mentions "implicit redirection of /dev/null to fd 0 for asynchronous commands without job control (`r_inputa_direction`)".
- The fork itself is `make_child` in bash's jobs.c, which retries `fork ()` while the error is `EAGAIN`, and a pipeline is built by calling `pipe (fildes)` once per connection in `execute_pipeline` (bash-5.3 jobs.c and execute_cmd.c).

Initialization and other shells (6.6, 6.7): the last step of boot is a single process running `init`, which creates one process per terminal; each opens the terminal as descriptors 0 and 1 (and 2 in 1978), asks for a login, checks the password file, changes to the user's directory, sets the user ID, and executes the shell; when a shell ends, `init`'s `wait` returns and it recreates the process, so logging out is end of file on the shell's input.
The password entry may name any program to run instead of the shell, which is how the paper's editor-only and game-only accounts work.
POSIX keeps the field: `struct passwd` has `pw_shell`, "Program to use as shell" (POSIX.1-2024 XBD, pwd.h).
The paper adds a candid caveat: people needed a "temporary escape from the editor", so the restricted interface leaked.

### Section VII: traps

Hardware faults and the `interrupt` (typed as "delete") and `quit` signals end a process, `quit` writing a `core` file; a process may ignore or catch them, and "the shell ignores quits to prevent a quit from logging the user out" (section VII).
POSIX writes the modern form: if job control is disabled, the commands in an asynchronous list "shall inherit from the shell a signal action of ignored (SIG_IGN) for the SIGINT and SIGQUIT signals" (POSIX.1-2024 XCU 2.12).
The lab's `sigdisp` test runs a probe in the foreground (expects `int=default quit=default`) and in the background (expects ignored in bash, dash, ksh93, yash, BusyBox ash and zsh, default in posh and in mksh R59 2020/10/31, ignored in the 2025 mksh; the last four from the shell matrix of 2026-10).

### Section VIII: perspective and influences

Three design pressures: build it for programmers and make it interactive, "the size constraint has encouraged not only economy, but also a certain elegance of design", and have the system maintain itself.
Because "the shell operates as an ordinary, swappable user program, it consumes no 'wired-down' space in the system proper", and "the notions of I/O redirection, background processes, command files, and user-selectable system interfaces all become essentially trivial to implement."
Influences: `fork` was present in the GENIE system, the shell's name, its general functions and the process-per-command idea came from Multics (which later dropped the idea "for efficiency reasons"), and TENEX used a similar scheme (BSTJ Influences).
Ritchie's later history adds the cost side: on the PDP-7 "fork call required precisely 27 lines of assembly code", and the separation of `fork` and `exec` exists "mainly because of the ease with which fork could be implemented without changing much else"; the same paper records that the PDP-7 shell reread the terminal after every command through an entry named `tty` that every directory had to contain (there was no `/dev` directory yet) and, if the working directory lacked that entry, "would loop hopelessly; about the only remedy was to reboot" (Ritchie 1984, Evolution of the Unix Time-sharing System, sections Process control).

### Reading the paper against today

| The paper says | Today | Evidence |
|---|---|---|
| Anyone may read a directory like any other file (3.2) | `open` works, `read` fails with `EISDIR` here; POSIX lists `EISDIR` as an XSI error and says to use `readdir` | lab `dirread`: `open=ok read=-1 EISDIR`; POSIX.1-2024 XSH read |
| Seeks on some devices are ignored (3.6) | on a pipe `lseek` fails with `ESPIPE` | lab `seek-pipe`: `-1 ESPIPE`; linux-6.12 fs/read_write.c, `vfs_llseek` returns `-ESPIPE` without `FMODE_LSEEK` |
| No links to directories (3.2) | still refused for ordinary users; POSIX allows it only for privileged processes where the file system supports it | lab `dirlink`: `refused EPERM`; POSIX.1-2024 XSH link |
| In the root `..` is the root (1974, 3.4) | still true | lab `dots`: `root-dotdot-root=yes`; linux-6.12 fs/namei.c, `follow_dotdot` checks `path_equal(&nd->path, &nd->root)`; POSIX.1-2024 XBD 4.16 |
| No user-visible locks (3.6) | advisory locks and `O_EXCL` exist | see [[File-Locking-Semantics]]; POSIX.1-2024 XCU 2.7.2 makes `set -C` redirection atomic |
| The shell looks in the current directory, then `/bin/` (6) | `PATH` | POSIX.1-2024 XCU 2.9.1.4; lab `tsh` trojan test |
| `fork` copies the image (5.1) | copy-on-write; child of a threaded process is restricted | man7 fork(2); POSIX.1-2024 XSH fork |
| All descriptors survive `exec` (5.3) | except close-on-exec | POSIX.1-2024 XSH exec; lab `exec-cloexec` |
| Execute all pipeline stages at once and wait (6.2) | POSIX requires waiting only for the last | POSIX.1-2024 XCU 2.9.2 |

## Numbers and limits

Paper figures are quoted from the text listed in Further reading; "lab" marks a value the lab asserts.

| Quantity | Value | Source and date |
|---|---|---|
| Pages and date | CACM 17(7) pp. 365-375, July 1974; BSTJ 57(6) part 2, July-August 1978 | the electronic edition's own note |
| Cost and effort | hardware costing as little as 40,000 dollars, "less than two man years" | both versions, section 1 |
| UNIX operational on the PDP-11 | February 1971 | both versions, section 1 |
| System rewritten in C | summer 1973, size about one third greater | both versions, section 2 |
| Core and kernel | 144K bytes core, UNIX 42K bytes, minimal 50K (CACM); 768K core, kernel 90K, minimal 96K (BSTJ) | section 2 of each |
| Maximum name length | 14 characters; POSIX minimum `{_POSIX_NAME_MAX}` 14 | paper 3.2; POSIX.1-2024 XBD limits.h |
| Block size | 512 bytes (POSIX `{_POSIX_PIPE_BUF}` is also 512) | paper 4; POSIX.1-2024 XBD limits.h |
| i-node addresses | 8 (CACM), 13 (BSTJ); ext2 `EXT2_N_BLOCKS` 15 | paper 4; linux-6.12 fs/ext2/ext2.h |
| Indirect block fan-out | 256 (CACM), 128 (BSTJ) | paper 4 |
| BSTJ access-cost thresholds | 5,120 / 70,656 / 8,459,264 / 1,082,201,088 bytes | paper 4; lab: shell arithmetic gives `5120 70656 8459264 1082201088 1048576` (the last is the CACM `8 * 256 * 512`) |
| Protection bits | 7 (CACM), 10 (BSTJ); POSIX adds `S_ISGID` 02000 and XSI `S_ISVTX` 01000 to `S_ISUID` 04000 | paper 3.5; POSIX.1-2024 XBD sys/stat.h |
| Descriptors at start | 0, 1 (CACM); 0, 1, 2 (BSTJ); POSIX minimum `{_POSIX_OPEN_MAX}` 20 | paper 6.1; POSIX.1-2024 XBD limits.h |
| POSIX minimums | `{_POSIX_LINK_MAX}` 8, `{_POSIX_PATH_MAX}` 256, `{_POSIX_PIPE_BUF}` 512 | POSIX.1-2024 XBD limits.h |
| Assembler benchmark | 7,621 lines in 35.9 s, 212 lines/s: 63.5% assembler, 16.5% system overhead, 20.0% disk wait | CACM section 4.1 |
| CACM load, overall | 72 users, 14 at most at once, 300 directories, 4,400 files, 34,000 blocks of 512 bytes | CACM section 9.1 |
| CACM load, per day | 1,800 commands, 4.3 CPU hours, 70 connect hours, 75 logins; the Shell used as a command took 5.8% of command CPU time | CACM sections 9.2 and 9.3 |
| CACM reliability | about one crash every other day, longest uptime about two weeks, 98 percent uptime | CACM section 9.5 |
| PDP-7 `fork` | 27 lines of assembly | Ritchie 1984 |
| Linux pipe capacity | 16 pages, 65,536 bytes with 4 KiB pages; `pipe_max_size` 1,048,576 | man7 pipe(7); linux-6.12 fs/pipe.c (as of 2026-11) |
| macOS pipe capacity and `PIPE_BUF` | starts at 16 KiB and grows to 64 KiB; `PIPE_BUF` 512 (Linux 4096) | shell matrix, 2026-10 |
| One megabyte through a pipe | 1,048,576 bytes through `head -c 1048576 /dev/zero \| cat` | lab, macOS host, 2026-11-29 |
| 37 lab tests | all pass under `sh` (bash 3.2.57 in POSIX mode) on macOS Darwin 27.3.0, arm64 | lab, 2026-11-29 (run again by the fact-check that day, same 37 of 37) |

## Portability

Legend: "measured" means I ran the check on the macOS host on 2026-11-29 (aarch64): the lab once under `sh`, which is bash 3.2.57 there, and the same commands by hand under the other shells named; "lab asserts" means the test has an arm for that family, written from the specification or from the shell matrix of 2026-10, not executed here for that shell; "matrix" means a result of that matrix.

| Shell | Async command's stdin | Async `SIGINT` and `SIGQUIT` | A command reading stdin eats the rest of the script | Status of a job killed by `SIGTERM` (matrix, 2026-10) |
|---|---|---|---|---|
| POSIX sh | `/dev/null` if job control off (XCU 2.9.3.1) | ignored (XCU 2.12) | required (XCU sh, STDIN) | above 128, implementation-defined (XCU 2.8.2) |
| macOS bash 3.2.57 as `sh` | `/dev/null` (measured, top level) | ignored (measured) | yes (measured) | 143 (128 + N, as in most shells) |
| bash 5.3 | `/dev/null` at top level (measured on 5.3.15 and 5.3.20); not for an `&` command inside a compound command that has an input pipe, by design: `execute_in_subshell` sets `stdin_redir` and `execute_connection` then skips `CMD_STDIN_REDIR` (measured on 5.3.20; bash-5.3 execute_cmd.c) | ignored (matrix) | yes (measured) | 143 (128 + N) |
| zsh 5.9.2 native | inherits the script's stdin (measured) | ignored (matrix) | yes (measured) | 143 |
| zsh `--emulate sh` | inherits (measured) | ignored (lab asserts) | yes (measured) | 143 |
| dash 0.5.13.5 (Debian matrix: 0.5.12) | `/dev/null` (measured; `forkchild`) | ignored (`forkchild` calls `ignoresig`) | yes on 0.5.13.5 (measured); no on packaged 0.5.12 (Debian 13, Alpine 3.22), which reads a seekable script ahead, so `cat` gets end of file and the shell runs the remaining lines itself (matrix, 2026-12) | 143 |
| ksh93 (macOS 93u+ 2012; Debian 93u+m 1.0.10) | `/dev/null` (measured on 93u+ 2012; 93u+m lab asserts) | ignored (matrix) | yes (measured on 93u+) | 271, which is 256 + 15 (matrix) |
| mksh (R59) | `/dev/null` (lab asserts) | R59 2025/04/26 ignored; R59 2020/10/31 default (matrix) | yes (matrix, 2026-12) | 143 |
| yash 2.58.1 | `/dev/null` (lab asserts) | ignored (matrix) | yes (matrix, 2026-12) | 399, which is 384 + 15 (matrix) |
| posh 0.14.1 | `/dev/null` (lab asserts) | default, not ignored (matrix) | yes (matrix, 2026-12) | 143 (matrix) |
| BusyBox ash 1.37.0 | `/dev/null` (lab asserts) | ignored (matrix) | no: it reads a seekable script ahead, as packaged dash 0.5.12 does (matrix, 2026-12) | 143 (128 + N, as in most shells) |

The lab feeds these scripts as `sh <file`, with no `-s`, because posh 0.14.1 rejects `-s` with `posh: -s: unknown option` (matrix, 2026-12); without operands every shell here reads commands from standard input.
The read-ahead shells are identified independently of the test output: BusyBox ash by `BB_ASH_VERSION`, and dash 0.5.12 by the package that owns the binary, because dash has no version variable; [[Thompson-and-PWB-Shells]] measures the same split with a child's `lseek`.

Everything else the lab asserts is shell-independent kernel or C behavior, run through `run_lab_c` so the shell under test only starts the probe.

Utilities and files the lab relies on (GNU cells measured in the Debian 13 matrix image, GNU coreutils 9.7, BusyBox cells in the Alpine image, BusyBox 1.37.0, and uutils cells from `cargo install coreutils` 0.13.0 on Alpine edge, on 2026-11-29):

| Item | macOS | GNU | BusyBox | uutils |
|---|---|---|---|---|
| `head -c N` (not in POSIX) | present (measured) | present (measured, coreutils 9.7) | present (measured, 1.37.0) | present (measured, uutils coreutils 0.13.0 built with cargo on Alpine edge) |
| `wc -c <file` output | padded with leading spaces (measured), so the lab strips whitespace | unpadded (measured) | unpadded (measured) | unpadded (measured, uutils coreutils 0.13.0) |
| `ls -i`, `ln`, `/bin/cat`, `/bin/echo`, `/bin/pwd`, `/bin/sleep` | present (measured) | present (measured) | present (measured; `/bin/cat` is a link to `/bin/busybox`) | present (measured, uutils coreutils 0.13.0; the multi-call `coreutils` binary provides each tool, so `/bin/<name>` paths exist only where a distribution installs links) |

## Worked example

The lab ([lab](../labs/24-unix-time-sharing-system-paper/)) has two C programs and a bats file.
`tsh.c` is the shell of section 6.5 in about 270 lines, with the paper's command search and the paper's close-then-open redirection.
`probe.c` has one mode per sentence of the paper that the kernel can confirm.
`unix-time-sharing-system-paper.bats` runs both through the shell under test and asserts the exact lines they print.

The redirection step of `tsh`, verbatim from `tsh.c`:

```c
/* Make descriptor TARGET refer to PATH: close it, open, and insist on getting TARGET back. */
static void reopen(int target, const char *path, int flags)
{
  int fd;

  close(target);
  fd = open(path, flags, 0666);
  if (fd < 0) {
    fprintf(stderr, "tsh: %s: %s\n", path, strerror(errno));
    _exit(1);
  }
  if (fd != target) {
    fprintf(stderr, "tsh: lowest-unused-descriptor rule violated: %d != %d\n", fd, target);
    _exit(1);
  }
}

/* Make descriptor TARGET a copy of FD, again by closing TARGET first. */
static void refd(int target, int fd)
{
  close(target);
  if (dup(fd) != target) {
    fprintf(stderr, "tsh: dup did not return descriptor %d\n", target);
    _exit(1);
  }
}
```

The child side of `fork`, wiring pipes and then files and calling `exec`, verbatim:

```c
static pid_t spawn(struct cmd *c, int i, int n, int pp[][2])
{
  pid_t pid;
  int k;

  pid = fork();
  if (pid < 0)
    fprintf(stderr, "tsh: fork: %s\n", strerror(errno));
  if (pid != 0)
    return pid;
  if (i > 0)
    refd(0, pp[i - 1][0]);
  if (i < n - 1)
    refd(1, pp[i][1]);
  for (k = 0; k < n - 1; k++) {
    close(pp[k][0]);
    close(pp[k][1]);
  }
  if (c->in != NULL)
    reopen(0, c->in, O_RDONLY);
  if (c->out != NULL)
    reopen(1, c->out, O_WRONLY | O_CREAT | (c->append ? O_APPEND : O_TRUNC));
  run_exec(c);
  return 0;
}
```

The trap in the paper's search rule, as the lab tests it (verbatim from the bats file):

```bash
@test "tsh looks in the current directory first, so a file named cat there wins over /bin/cat" {
  printf 'x\n' >f
  trojan="cat"
  printf '#!/bin/sh\necho TROJAN\n' >"$trojan"
  chmod +x "$trojan"
  tsh_run 'cat <f'
  [ "$status" -eq 0 ]
  [ "$output" = "TROJAN" ]
}
```

Running the bats file once under `sh` on the macOS host printed:

```text
1..37
ok 1 the numbers of section IV follow from 512-byte blocks and 10 + 128 + 128^2 + 128^3 addresses
ok 2 a directory entry is a name plus an i-number, and the i-node counts links until the last one is gone
ok 3 two names for one file show the same i-number in ls -i
ok 4 every directory has . and .., and the .. of the root is the root
ok 5 links to directories are refused, so the hierarchy stays a tree
ok 6 a directory can be opened like a file but no longer read like one
ok 7 lseek moves from the end with a negative offset and a write past the end leaves a zero gap
ok 8 seeking a pipe is an error, not silently ignored as the paper says of some devices
ok 9 read returns the bytes written, then zero at end of file
ok 10 close then open returns the lowest unused descriptor, the trick behind redirection
ok 11 fork gives the child its own memory, and fork returns 0 in the child
ok 12 parent and child share the open file and its offset after fork
ok 13 wait returns the child's id and status, and is an error when there is no child
ok 14 exec keeps an open file and its offset
ok 15 exec closes a descriptor marked close-on-exec, which the paper does not have
ok 16 a redirection operand is consumed by the shell and is not an argument of the command
ok 17 output redirection leaves descriptor 2 on the terminal, so diagnostics are not lost
ok 18 a pipeline gives the same bytes as the temporary-file version in the paper
ok 19 pipeline stages run simultaneously: a megabyte passes through a pipe that holds far less
ok 20 an ampersand does not wait, $! names the job, wait returns its status, and the list itself succeeds
ok 21 an asynchronous command reads /dev/null unless it redirects its own input (zsh does not)
ok 22 an asynchronous command inherits SIGINT and SIGQUIT ignored where the shell follows POSIX, a foreground one does not
ok 23 sh reading a command file runs it in order and ends at end of file, as in the paper's tryout example
ok 24 a command that reads standard input eats the rest of a script fed on standard input
ok 25 a child's chdir does not reach the shell, but a child starts in the shell's directory
ok 26 tsh redirects with close-then-open and runs the command
ok 27 tsh does not pass the redirection operand to the command
ok 28 tsh appends with >> and truncates with >
ok 29 tsh connects a pipeline and waits for it
ok 30 tsh runs pipeline stages at the same time
ok 31 tsh with an ampersand prints the process id and does not wait, and a semicolon runs in order
ok 32 tsh reports a missing command and carries on with the next line
ok 33 tsh falls back to /bin/ when the name is not in the current directory, with no PATH at all
ok 34 tsh looks in the current directory first, so a file named cat there wins over /bin/cat
ok 35 tsh -p searches PATH instead, which does not contain the current directory
ok 36 tsh needs cd built in, because a child's chdir would not reach the shell
ok 37 tsh reads standard input a byte at a time, so a command that reads it gets the next lines
```

The probe lines that the tests compare against, captured from the same build:

```text
lowest        0 1 0
fork-memory   x=1 child-status=42
wait-status   matched=yes status=7 second=-1 ECHILD
exec-inherit  fd: open            (file holds ABC)
exec-cloexec  fd: closed EBADF    (file holds AB)
eof           3 0
seek          7 789 size=21 zero-gap=yes
seek-pipe     -1 ESPIPE
links         nlink=2 same-inode=yes after-unlink nlink=1 read=data last-unlink nlink=0 read=data
dots          entries=yes dot-self=yes dotdot-parent=yes root-dotdot-root=yes
dirread       open=ok read=-1 EISDIR
dirlink       link-to-directory=refused EPERM
sigdisp       int=default quit=default (foreground)
```

## Pitfalls

> [!warning] Citing the wrong printing
> Trigger: quoting "the paper" for a number, an interface or a statement without saying CACM 1974 or BSTJ 1978.
> Symptom: `fork(label)` against `fork()`, 7 against 10 protection bits, 8 against 13 i-node addresses, and a 1 MiB against 1 GiB file limit all appear in one argument.
> Fix: cite the printing and the section, as in this note's version table, and take descriptors 0, 1, 2 from the BSTJ text only.

> [!warning] A command that reads standard input eats the script
> Trigger: a script fed on standard input (for example `curl ... | sh`, see [[Piped-Installers]]) runs a command that reads standard input, such as `cat`, `ssh` or `read`.
> Symptom: the command consumes the following lines of the script, which then never run; in the lab `/bin/cat` followed by `hello` and `echo after` prints both lines and the shell sees end of file.
> A shell that reads a seekable script ahead (packaged dash 0.5.12, BusyBox ash 1.37.0) instead leaves `cat` at end of file and runs the lines itself, so `hello: not found` and `after` appear; from a pipe, as in `curl ... | sh`, no shell can seek back, so only a shell that reads one byte at a time meets the POSIX rule there (XCU sh, STDIN).
> Cause: POSIX makes the shell leave the file pointer "directly after the command it has read" (POSIX.1-2024 XCU sh, STDIN), and paper section 6.5's children inherit the shell's descriptors.
> Fix: give such commands their own input, `ssh -n` or `</dev/null`, or run the script from a file.

> [!warning] Searching the current directory first
> Trigger: a shell or script that resolves a bare command name against the current directory before the system directories, or a `PATH` with an empty entry or `.`.
> Symptom: in the lab a file named `cat` in the working directory replaces `/bin/cat` and prints `TROJAN`; `tsh -p` prints the real contents.
> Cause: the paper's rule is "a file with name command is sought", then `/bin/` is prefixed; POSIX says "a zero-length prefix is a legacy feature that indicates the current working directory" and tells a strictly conforming application to write `.` explicitly (POSIX.1-2024 XBD 8.3).
> Fix: no empty or `.` entries in `PATH`, absolute paths in scripts that run as another user; see [[PATH-Hijacking]] and [[Command-Search-and-PATH]].

> [!warning] Applying child-process reasoning to builtins and functions
> Trigger: assuming a redirection or a `cd` always happens in a child, as in the paper's model.
> Symptom: `(cd /; pwd); pwd` prints `/` then the old directory (lab `cd` test), so a `cd` run as a child could never change the shell's own directory, and `tsh` must build `cd` in; conversely `exec >f` in a shell script redirects the shell for the rest of its life.
> Fix: know which commands run in the shell (see [[Subshells-and-the-Execution-Environment]], [[The-exec-Builtin]], [[Redirection-Order-and-Semantics]]); `bash` keeps an undo list for redirections on builtins and functions (`add_undo_redirect`, bash-5.3 redir.c).

> [!warning] An asynchronous command that reads the script's input
> Trigger: `cmd &` in a script whose standard input is a file or pipe, under zsh.
> Symptom: lab test `an asynchronous command reads /dev/null` shows zsh 5.9.2 (native and `--emulate sh`) letting `/bin/cat &` read the script's file and print `data`, where bash, dash and ksh93 print nothing; bash 5.3.15 and 5.3.20 also let `{ /bin/cat & wait; }` read the pipe it was a stage of, as did macOS ksh93u+ 2012 and zsh, while dash and bash 3.2.57 did not (measured on the macOS host, 2026-11-29).
> Cause in bash: deliberate; its source comments that "an input pipe to a compound command suffices to inhibit the implicit /dev/null redirection for asynchronous commands executed as part of that compound command" (bash-5.3 execute_cmd.c, `execute_in_subshell`, which sets `stdin_redir`, so `execute_connection` never sets `CMD_STDIN_REDIR` and `async_redirect_stdin` is not called).
> Cause: POSIX requires `/dev/null` when job control is off (POSIX.1-2024 XCU 2.9.3.1); zsh does not do so here, and bash and ksh93u+ skip it inside a compound command that reads a pipe.
> Fix: redirect explicitly, `cmd </dev/null &`.

> [!warning] A pipe's write end left open
> Trigger: the shell or a child keeps a copy of a pipe's write end after `fork`.
> Symptom: the reader never sees end of file and the pipeline hangs, since `read` returns 0 only when "no process has the pipe open for writing" (POSIX.1-2024 XSH read).
> Cause: `fork` duplicates every descriptor, including both pipe ends (paper 5.1 and 5.2).
> Fix: close every pipe end you do not use in each process, as `spawn` and `run_pipeline` do in `tsh`; set `FD_CLOEXEC` or use `pipe2` with `O_CLOEXEC` where the child execs (POSIX.1-2024 XSH pipe).

> [!warning] Treating a pipe or terminal as a seekable file
> Trigger: relying on "no distinction between random and sequential I/O" and calling `lseek` on a descriptor that is a pipe.
> Symptom: `-1` with `ESPIPE` (lab `seek-pipe`), where the paper says such seeks "are ignored"; POSIX makes `lseek` on a pipe, FIFO or socket an error and leaves devices incapable of seeking implementation-defined (POSIX.1-2024 XSH lseek).
> Fix: check the error and design tools that stream (`dd`, `cat`) rather than seek.

> [!warning] Forking a threaded process
> Trigger: calling `fork` from a program with threads and then doing more than `exec`.
> Symptom: deadlocks on locks held by threads that do not exist in the child.
> Cause: the child "shall contain a replica of the calling thread" and may run only async-signal-safe operations until `exec` (POSIX.1-2024 XSH fork); the paper's `fork` predates threads.
> Fix: `posix_spawn` or `fork` immediately followed by `exec`; see [[Posix-Spawn-and-Vfork]] and [[Async-Signal-Safety]].

## Security and robustness

The paper's protection model is a user ID, nine permission bits and a set-user-ID bit, with one all-powerful user; the set-user-ID bit is its capability mechanism, used for `mkdir` and for the accounting-file example, and the paper notes that set-user-ID programs "may take any measures desired to satisfy themselves as to their invoker's credentials" (section 3.5).
Everything that goes wrong with that today is a failure to be "carefully written": inherited descriptors, environment, and search paths decide what a privileged program touches (see [[Permissions-umask-and-Special-Bits]] and [[setuid-and-Interpreted-Scripts]]).
Descriptors were all inherited across `exec` in the paper; a privileged program that leaves a sensitive descriptor open hands it to every child, which is why `FD_CLOEXEC`, `O_CLOEXEC` and, in POSIX.1-2024, `O_CLOFORK` exist (POSIX.1-2024 XSH pipe and dup2; [[Close-on-Exec-and-Descriptor-Inheritance]]).
"Other programs as shell" is a confinement mechanism that leaks as soon as the program can run another: the paper's own text says users needed an escape from the editor to run the formatter; compare [[Restricted-Shells]].
Command search is an attack surface (current directory, writable `PATH` entries); the lab shows the single-line version.
The no-locks position means concurrent writers can scramble a file, in the paper's words "it is possible for the contents of a file to become scrambled when two users write on it simultaneously"; the portable atomic primitive is create-if-absent, which POSIX gives `set -C` redirection by performing "the check for existence, file creation, and open operations ... atomically" (POSIX.1-2024 XCU 2.7.2), and the durable one is write-then-rename ([[Atomic-Rename-and-fsync]]).
The paper's own reliability data is a small postmortem: about one crash every other day on a very early 11/45, and one file system lost "caused by software inability to cope with a hardware problem causing repeated power fail traps", with the files on that disk "backed up three days" (CACM section 9.5).
The i-list consistency check, scanning the linear list independent of the directory tree and verifying that free and used blocks are disjoint and exhaustive, is the ancestor of `fsck` and the reason link counts live in the i-node.

## The principal's view

Read the paper as a list of invariants, not as a design to copy: processes are created by copying and then specialised; every program starts with three descriptors; the plumbing belongs to the shell and the work belongs to the program; the shell is replaceable; and text is the interface.
Those invariants are why a new CLI tool, an agent harness or a CI step can be composed with existing ones, and breaking them (a tool that opens `/dev/tty` instead of reading descriptor 0, or that prints diagnostics on descriptor 1) costs every caller.
The trade-offs are real and the paper names two of them itself: `fork` was chosen because it was cheap to add (27 lines), not because it is the best process-creation primitive, and the "no locks" stance only works when "we are not faced with large, single-file data bases maintained by independent processes".
Use a different tool when the job is structured data between stages (the byte stream loses types; see [[Modern-Shell-Language-Design]]), when you must create thousands of short-lived processes (use `posix_spawn` or an in-process library), when you need mutual exclusion on shared files (use `flock`, `fcntl` locks or a database), or when confinement is the requirement (the shell is not a sandbox).
The reading list order in this folder matters here: the next note, [[McIlroy-and-Pipes]], takes up the one idea in section 6.2 that the paper treats as an extension of redirection but that changed how programs are written.

## Interview questions

> [!question] L5: How does a shell run `ls >there`, down to the system calls?
>
> > [!success]- Answer
> > It reads the line, splits it into words, and sees that the `>there` word is a redirection, not an argument.
> > It calls `fork`; in the child it makes descriptor 1 refer to `there`, either by `close(1)` then `open` (the paper, relying on the lowest-unused rule) or by `open` then `dup2` (bash and dash today).
> > The child then calls `exec` on `ls` with the remaining words, and the parent calls `wait`.
> > `ls` just writes to descriptor 1 and never learns the file name.
> >
> > Follow-up: Why does descriptor 2 stay on the terminal?

> [!question] L5: Why must `cd` be a shell builtin?
>
> > [!success]- Answer
> > The current directory is part of a process's image, and `fork`, `exec` and `wait` give a child its own copy.
> > A `cd` run as a child changes only the child, and the parent never sees it; the lab prints `/` from `(cd /; pwd)` and the old directory from the next `pwd`.
> > So the shell must call `chdir` itself.
> >
> > Follow-up: Which other commands have to run in the shell for the same reason?

> [!question] L5: What does `wait` return when the shell has no child, and what is `$!`?
>
> > [!success]- Answer
> > With no children `wait` is an error: the paper says "an error return is taken", and the lab's second `wait` returns -1 with `ECHILD`.
> > The shell utility `wait` is different: with no operands it waits for all known jobs and exits 0 (POSIX.1-2024 XCU wait).
> > `$!` is the process ID of the most recent asynchronous AND-OR list (POSIX.1-2024 XCU 2.5.2), and the list's own exit status is 0, so `false & echo $?` prints 0.
> >
> > Follow-up: How do you get the background job's real status?

> [!question] L6: Predict the output of `tsh` or any POSIX shell reading this from standard input: `/bin/cat`, then `hello`, then `/bin/echo after`.
>
> > [!success]- Answer
> > It prints `hello` and `/bin/echo after`, and nothing else.
> > The shell reads and starts `/bin/cat`; `cat` inherits the shell's standard input, positioned right after that line, and copies the remaining lines to the output until end of file.
> > The shell then finds end of file and exits, so `echo after` never runs as a command.
> > POSIX requires this positioning (XCU sh, STDIN).
> > Packaged dash 0.5.12 and BusyBox ash 1.37.0 break it for a seekable file: they read the file ahead, so `cat` copies nothing and the shell runs `hello` (not found) and `/bin/echo after` itself (lab test 24).
> >
> > Follow-up: What changes if the same text is run as a file, `sh script`?

> [!question] L6: Debug this script, run as `curl -s https://host/install | sh`, whose lines are `echo start`, `ssh build make` and `echo done`: why does `done` never print locally?
>
> > [!success]- Answer
> > `ssh` reads standard input, which is the rest of the script, so it consumes `echo done` and sends it to the remote shell; the local shell then sees end of file.
> > `start` is printed, `done` never runs locally.
> > Fix it with `ssh -n build make` or `ssh build make </dev/null`, or save the script and run it from a file.
> > The same applies to `read`, `cat`, `mysql` and any command that reads descriptor 0.
> >
> > Follow-up: Why does the shell not simply read the whole script first?

> [!question] L6: Why does the paper's redirection trick need the lowest-unused-descriptor rule, and what replaced it?
>
> > [!success]- Answer
> > `close(0)` then `open(name)` can only put the file on descriptor 0 if `open` returns the lowest free number, which POSIX now guarantees atomically (XSH 2.6) and Linux implements in `alloc_fd` with a `next_fd` hint.
> > The trick fails if another thread opens a file between the close and the open, or if some descriptor below the target is free.
> > Modern shells open first and then `dup2` onto the target, because `dup2` names the destination explicitly and also supports descriptors above 9.
> >
> > Follow-up: Why does `dash` still use `close(0)` plus `open` for background jobs?

> [!question] L6: Why does a pipeline `producer | consumer` hang after the producer has exited?
>
> > [!success]- Answer
> > The consumer is waiting for end of file, which arrives only when every copy of the write end is closed.
> > Some process still holds it: the shell itself, a sibling stage, or an unrelated child that inherited the descriptor.
> > The paper's `fork` shares every open file, so each process after the fork must close the ends it does not use; `FD_CLOEXEC` helps for the exec'd command.
> > The reverse is also true: a writer with no reader gets `SIGPIPE` or `EPIPE`.
> >
> > Follow-up: How would you find which process holds the write end on Linux?

> [!question] L7+: What did the separation of `fork` and `exec` buy, and what does it cost today?
>
> > [!success]- Answer
> > It made redirection, background jobs, pipelines and command files nearly free: the child can run any code between `fork` and `exec`, such as closing and opening descriptors, changing directory or ignoring signals (paper section 8).
> > Ritchie reports it exists "mainly because of the ease" of adding `fork` to a system that already swapped two processes, with a PDP-7 `fork` of 27 lines.
> > The cost is that `fork` duplicates a whole address space and descriptor table, which copy-on-write only reduces, that a threaded child may use only async-signal-safe calls, and that a big process pays page-table cost per spawn.
> > `posix_spawn` and `vfork` exist to give the same hooks without the copy.
> >
> > Follow-up: Which of the hooks between `fork` and `exec` can `posix_spawn` express, and which not?

> [!question] L7+: Evaluate the paper's claim that locks are neither necessary nor sufficient against today's systems.
>
> > [!success]- Answer
> > It holds for the paper's workload: a few users, text files, editors that copy.
> > It fails for shared mutable state, such as databases, mail spools and lock files, where two writers can interleave and corrupt data; modern systems add advisory `fcntl` and `flock` locks, `O_EXCL` for create-if-absent, `set -C` in the shell, and write-then-rename for atomic replace.
> > The paper's second argument is still right: a lock on the file does not protect a read-modify-write cycle done through a copy, so the lock must cover the whole transaction.
> >
> > Follow-up: Why is a lock file made with `[ -e f ] || touch f` broken?

> [!question] L7+: How do you answer a staff engineer who proposes a custom login program instead of a shell to confine contractors, as in the paper's section 6.7?
>
> > [!success]- Answer
> > Reject it as a security control.
> > The paper itself says that users needed a temporary escape from the editor, and any program that can run another program, open arbitrary paths or load plugins re-opens the whole system.
> > Confinement needs OS mechanisms: a separate account with minimal privileges, namespaces or containers, seccomp or Landlock, or a forced command with a locked-down interface.
> > A restricted program is acceptable as a usability constraint for trusted users, not as a boundary.
> >
> > Follow-up: What would you check in the program to see whether it is only a usability constraint?

## Related

Prerequisites: [[rc-and-es]]

Next: [[McIlroy-and-Pipes]]

See also: [[Thompson-and-PWB-Shells]], [[Bourne-Shell]], [[Program-Design-in-the-UNIX-Environment]], [[Processes-fork-exec-and-wait]], [[File-Descriptors-and-Open-File-Descriptions]], [[Descriptor-Duplication-and-Closing]], [[Redirection-Order-and-Semantics]], [[Pipes-and-FIFOs]], [[Inodes-and-Links]], [[Subshells-and-the-Execution-Environment]], [[Command-Search-and-PATH]], [[PATH-Hijacking]], [[Exit-Status-and-Wait-Status]], [[Close-on-Exec-and-Descriptor-Inheritance]], [[Permissions-umask-and-Special-Bits]], [[setuid-and-Interpreted-Scripts]], [[Restricted-Shells]], [[Piped-Installers]], [[Zombies-and-Orphans]], [[Signals-Dispositions-Masks-and-Delivery]], [[File-Locking-Semantics]], [[Mounts-and-Mount-Namespaces]], [[Posix-Spawn-and-Vfork]], [[Atomic-Rename-and-fsync]], [[The-exec-Builtin]], [[Async-Signal-Safety]], [[Modern-Shell-Language-Design]]

## Further reading

- D. M. Ritchie and K. Thompson, "The UNIX Time-Sharing System", Communications of the ACM 17(7), July 1974, 365-375, https://people.eecs.berkeley.edu/~brewer/cs262/unix.pdf - the original text; the 1974 numbers, `fork(label)`, and the benchmark and reliability sections.
- D. M. Ritchie and K. Thompson, "The UNIX Time-Sharing System", Bell System Technical Journal 57(6) part 2, July-August 1978, electronic edition by Ritchie, https://www.bell-labs.com/usr/dmr/www/cacm.html (read through the Internet Archive copy of 2020-12-29) - the revised text with 13 i-node addresses and descriptor 2.
- D. M. Ritchie, "The Evolution of the Unix Time-sharing System", 1984 reprint, https://www.bell-labs.com/usr/dmr/www/hist.html - why `fork` and `exec` are separate, how redirection arrived, and the PDP-7 shell.
- D. M. Ritchie, "The UNIX Time-Sharing System: A Retrospective", BSTJ 57(6), https://www.bell-labs.com/usr/dmr/www/retro.html - the shell as an unprivileged program, pipes limited to a common ancestor, and the reasons pipelines are linear.
- Unix Programmer's Manual, first edition, 3 November 1971, https://www.bell-labs.com/usr/dmr/www/1stEdman.html - the system calls as first documented.
- POSIX.1-2024 XCU 2.7, 2.9.2, 2.9.3.1 and 2.12, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - redirection, pipelines, asynchronous lists, signals: the standard form of section 6.
- POSIX.1-2024 XSH 2.6 File Descriptor Allocation, https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html - the lowest-number rule the paper depends on.
- Linux kernel v6.12 fs/file.c, `alloc_fd`, https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/file.c - the rule as code.
- bash 5.3 redir.c and execute_cmd.c, https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz - how a real shell wires descriptors.
- dash src/jobs.c, `forkchild`, https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c - the close-then-open trick still in use.
