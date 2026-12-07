---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/fork.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/execve.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/pipe.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/unlink.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/dup2.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/umask.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/chmod.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/waitpid.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/fsync.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/sigaction.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/getrlimit.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cd.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man2/fork.2.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man2/open.2.html"
  - "https://man7.org/linux/man-pages/man2/write.2.html"
  - "https://man7.org/linux/man-pages/man2/unlink.2.html"
  - "https://man7.org/linux/man-pages/man2/fsync.2.html"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://man7.org/linux/man-pages/man1/ps.1.html"
  - "https://man7.org/linux/man-pages/man5/proc_loadavg.5.html"
  - "https://man7.org/linux/man-pages/man8/lsof.8.html"
  - "https://man7.org/linux/man-pages/man2/vfork.2.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/pipe.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/namei.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/exec.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/redir.c"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-0847"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://dirtypipe.cm4all.com/"
---

# Unix Systems Questions

> [!summary] Claim
> Almost every Unix systems interview question reduces to naming which of five kernel objects (process, file descriptor table, open file description, inode, pipe buffer) is involved and which system call moves data or state between them, and a candidate who can do that from the mechanism, not from folklore, can predict the output before running anything.

Part of [Interview Drills](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

Mechanism: a process owns a descriptor table, each entry points to a shared open file description (offset and status flags), which points to an inode (link count, owner, mode, data), and names in directories are only links to inodes.
Rule: answer by naming the object that holds the state in question; the offset lives in the description, the name lives in the directory, the exit status lives in the zombie, and the environment lives in the process that must be copied into the child.
Trap: the folklore answers ("`rm` deletes the file", "the shell runs `cd` in a child", "`>` and `2>&1` are symmetric", "`kill -9` always works", "a pipe closes when the writer finishes") are each wrong in a specific, testable way, and the lab in this note shows each one failing.
Portability: POSIX fixes the semantics of the descriptor, link, rename, signal and pipe interfaces, while the numbers (pipe capacity, `ARG_MAX`, `PIPE_BUF`, signal numbers) and details such as which pipeline stage runs in the current shell differ by kernel and shell.
When not to use it: do not answer a production incident from the model alone; read the process state (`ps`), the open files (`lsof`) and the system calls (`strace` or `dtruss`) first, because the model tells you where to look and the tools tell you what is true.

## Mental model

```mermaid
flowchart LR
  A["Process A<br/>fd table: 0 1 2 3"] --> D1["Open file description 1<br/>offset, O_APPEND, O_NONBLOCK"]
  B["Process B (forked from A)<br/>copy of the fd table"] --> D1
  C["Process C<br/>its own open() of the same path"] --> D2["Open file description 2<br/>own offset"]
  D1 --> I["Inode<br/>link count, owner, mode, data"]
  D2 --> I
  N["Directory entry<br/>name -> inode"] --> I
  A -- "pipe()" --> P["Pipe buffer<br/>64 KiB on Linux<br/>count of readers and writers"]
  P -- "write end open?" --> E["EOF or SIGPIPE<br/>decided by the counts"]
  B -- "exit" --> Z["Zombie<br/>exit status kept<br/>until the parent waits"]
```

Process A and its forked child B hold different descriptor table entries that point at the same open file description, so a write by one moves the offset the other sees; process C opens the path again and gets a second description with its own offset, even though both end at the same inode.
The directory entry is a separate arrow into the inode, which is why `unlink` can remove the name while the descriptions keep the data alive, and why `rename` can replace a name without touching any open description.
A pipe is a kernel buffer with a count of read ends and write ends, and the two terminal states, end-of-file for the reader and `SIGPIPE` for the writer, are decided purely by those counts, not by whether any process "finished".
A process that exits stays in the table as a zombie holding only its exit status until its parent collects it with `wait`.
The rest of this note walks each arrow, names the system call behind it, and ends with fourteen questions that probe whether you can walk them under pressure.

## How it works

The sections below follow the order an interviewer usually escalates: processes first, then descriptors, then names and files, then pipes, then signals, then limits and diagnosis.
Each mechanism ends with the lab probe that proves it; the probe is `labs/25-unix-systems-questions/unix_probe.sh` (shell) or `sys_probe.c` (C), and a mode name in backticks refers to one of them.
Deep treatments live in sibling notes and are linked rather than repeated.

### Processes: fork, exec, wait, and why `cd` is a builtin

`fork()` creates a child that is "an exact copy of the calling process" except for a list of differences: a unique process ID, a different parent process ID, an empty set of pending signals, and a single thread when the caller was multi-threaded `(POSIX.1-2024 fork)`.
Each of the child's descriptors "shall refer to the same open file description" as the parent's, except descriptors with the new POSIX.1-2024 flag `FD_CLOFORK` `(POSIX.1-2024 fork)`.
On Linux the copy is lazy: `fork` is "implemented using copy-on-write pages, so the only penalty that it incurs is the time and memory required to duplicate the parent's page tables, and to create a unique task structure for the child" `(fork(2), man-pages 6.19)`.
That sentence is the answer to "is `fork` expensive for a 100 GB process": the cost is proportional to the page tables, not to the data, and later writes in either process pay a page copy.
The lab mode `sys_probe cow` shows both sides: a private variable written by the child stays 1 in the parent, while a `MAP_SHARED` anonymous page written by the child reads 2 in the parent.

`execve()` replaces the program image of the calling process and keeps the process ID.
Descriptors stay open unless `FD_CLOEXEC` is set, and the open file description attributes are unchanged; a signal set to be caught is reset to the default action, a signal set to ignore stays ignored (except `SIGCHLD`, where it is unspecified), and the combined argument and environment size is bounded by `{ARG_MAX}` `(POSIX.1-2024 execve)`.
The lab mode `exec-same-pid` runs `exec` and the replacing image reports the same `$$` as the shell it replaced; `spawn-new-pid` runs the same program as an ordinary command and the child reports a different `$$` and a `$PPID` equal to the parent's pid.

The shell puts these two calls together.
A simple external command is `fork`, then in the child apply the redirections, then `execve`, while the parent calls `waitpid`.
POSIX 2.13 says utilities other than special built-ins run "in a separate environment" that starts as a copy (open files, working directory, file creation mask, exported variables) and that "the environment of the shell process shall not be changed by the utility unless explicitly specified by the utility description (for example, cd and umask)" `(POSIX.1-2024 XCU 2.13)`.
That is the whole reason `cd` is a built-in: the working directory belongs to the process, a child cannot reach back into its parent, and the standard says so directly: `cd` "is always provided as a shell regular built-in" and `(cd /tmp)`, `nohup cd` and `find . -exec cd {} \;` "[do] not affect the working directory of the caller's environment" `(POSIX.1-2024 XCU cd, APPLICATION USAGE)`.
The same holds for `umask`, `export`, `exit`, `ulimit` and `exec` itself.
The lab mode `child-isolation` proves the asymmetry in both directions: a subshell `cd`, a separate `sh -c 'cd /'` and a subshell `umask 077` leave the parent unchanged, a variable assigned in a subshell is invisible to the parent, and a child sees an exported variable but not an unexported one.

Subshell environments are copies too: command substitution, parenthesized groups and asynchronous lists run in a "subshell environment" whose changes "shall not affect the shell environment", and "each command of a multi-command pipeline is in a subshell environment; as an extension, however, any or all commands in a pipeline may be executed in the current environment" `(POSIX.1-2024 XCU 2.13)`.
That permission is why `printf hello | read -r v` leaves `v` unchanged in bash, dash, BusyBox ash, mksh, yash, posh and `zsh --emulate sh` but sets it in native zsh and ksh93 (measured in the shell matrix images and on the macOS host, 2026-11); the lab mode `pipeline-subshell` asserts each family.

An asynchronous list is a child the shell does not wait for.
With job control disabled, its standard input is initially `/dev/null` `(POSIX.1-2024 XCU 2.9.3.1)`, and it inherits `SIGINT` and `SIGQUIT` as ignored `(POSIX.1-2024 XCU 2.12)`.
Those two rules answer "why does my background job not read the terminal" and "why does Ctrl-C not stop my `&` job in a script".

Termination is the other half.
A child that exits remains in the process table as a zombie until its parent calls `wait`; `ps` documents the `Z` state as "defunct" and describes zombies as processes "that remain because their parent has not destroyed them" `(ps(1), man-pages 6.19)`.
The only data a zombie holds is its exit status, which is why `kill -9` on a zombie does nothing: there is no running code left to kill.
The lab mode `sys_probe zombie` forks a child that exits 7, polls until the state is `Z`, shows that `kill(pid, 0)` still returns 0 (the pid exists), then calls `waitpid` and shows the exit status 7, the state gone and `kill(pid, 0)` failing with `ESRCH`.
If the parent sets `SIGCHLD` to `SIG_IGN` or `SA_NOCLDWAIT`, termination does not make status available and a `wait` blocks "unless some other condition causes the thread to resume execution (such as an [ECHILD] failure due to no remaining children in the set of waited-for children)" `(POSIX.1-2024 waitpid)`, which is the deliberate way to avoid zombies when you do not need statuses.
Zombie reaping, orphan reparenting and subreapers are covered in [[Zombies-and-Orphans]]; exit-status encoding in [[Exit-Status-and-Wait-Status]]; the cheaper creation calls in [[Posix-Spawn-and-Vfork]].

### Descriptors, open file descriptions, and redirection order

A descriptor is a small integer indexing the process's table.
The offset and the status flags (`O_APPEND`, `O_NONBLOCK`) live in the open file description that the entry points to, so duplicates made by `dup`, `dup2`, `fork` or inheritance share them `(open(2), man-pages 6.19, section on file descriptions)`.
`FD_CLOEXEC` and `FD_CLOFORK` are per-descriptor flags that live in the table entry, not in the description `(POSIX.1-2024 execve, fork)`.
`dup2(old, new)` closes `new` first if it is open and does the close and the copy atomically, which is why redirection never exposes a window with the descriptor closed `(POSIX.1-2024 dup2)`.
The lab mode `dup-offset` proves the sharing: `exec 4>&3` followed by `printf aaa >&3; printf bbb >&4` leaves `aaabbb`, while a second independent open (`exec 4<>file`) has its own offset 0 and the same two writes leave `bbb`.
The C probe `sys_probe fork-offset` proves it across `fork`: a descriptor opened before the fork gives `child-parent`, and a path the child opens again after the fork gives the parent's later write at offset 0 over the child's, `parld-`.
[[File-Descriptors-and-Open-File-Descriptions]] and [[Close-on-Exec-and-Descriptor-Inheritance]] go deeper.

Redirections are processed "from beginning to end" `(POSIX.1-2024 XCU 2.7)`, and `[n]>&word` makes `n` "a copy of the file descriptor denoted by word" at that moment `(POSIX.1-2024 XCU 2.7.6)`.
That is the entire explanation of the classic pair:

- `cmd >f 2>&1`: stdout opens `f`, then stderr becomes a copy of stdout, so both go to `f`.
- `cmd 2>&1 >f`: stderr becomes a copy of the original stdout (the terminal or pipe), then stdout alone moves to `f`.

dash implements this literally: `redirect()` in `src/redir.c` loops over the redirection list in order, calling `openredirect()` and then `dupredirect()` for each node, and `openredirect()` opens an output redirection with `O_WRONLY|O_CREAT|O_TRUNC` (or `O_WRONLY|O_CREAT|O_EXCL` under `noclobber`) `(dash src/redir.c, redirect and openredirect, viewed 2026-11)`.
The lab mode `redir-order` prints `out,err,` in the file and nothing on the terminal for the first form, and `out,` in the file and `err,` on the terminal for the second; the group's own stdout file stands in for the terminal.

The same left-to-right rule and the `O_TRUNC` flag explain the truncation question: the shell opens, and therefore truncates, an output redirection target before it runs the command, so `wc -c <f >f` reads an already empty file and writes `0` into it, and the lab mode `truncate-before-run` prints `wc_count_written_to_input=0` for a five-byte file.
A pipeline adds one more ordering rule: the shell connects each command's stdout to the next command's stdin "before any redirection specified by redirection operators that are part of the command" `(POSIX.1-2024 XCU 2.9.2)`, so `cmd >f | next` writes to `f` and `next` sees an empty stream.

`O_APPEND` is the one case where the offset is not remembered: "the file offset shall be set to the end of the file prior to each write" `(POSIX.1-2024 open)`, and on Linux "the modification of the file offset and the write operation are performed as a single atomic step" `(open(2), man-pages 6.19)`.
The caveat in the same page is that `O_APPEND` "may lead to corrupted files on NFS filesystems if more than one process appends data to a file at once", because NFS cannot append and the client simulates it with a race.
The lab mode `append-vs-offset` interleaves a plain descriptor and a second descriptor on one file: when the second is opened with `>>` the final contents are `111133` (its write of `22` went to the end, then the plain descriptor overwrote it at its own offset 4), and when it is a plain `<>` descriptor the contents are `221133` (its write went to offset 0 over `11`).
Atomic positioning is not atomic records: a `write` may transfer fewer bytes than requested, and "in the event of a partial write, the caller can make another write() call" `(write(2), man-pages 6.19)`, so two appenders stay line-safe only when each record goes out in one `write` that completes.

### Names, inodes, links, and what delete really does

A directory entry maps a name to an inode; the inode holds the link count, owner, mode and data.
`unlink()` "shall remove the directory entry named by path and shall decrement the link count of the file"; only "when the file's link count becomes 0 and no process has a reference to the file via an open file descriptor or a memory mapping" is the space freed, and if processes still hold it, "the link shall be removed before unlink() returns, but the removal of the file contents shall be postponed until there are no such references" `(POSIX.1-2024 unlink)`.
There is no "delete the file" system call; the file is reclaimed as a consequence of the last name and the last reference going away.
The lab mode `unlink-open` opens a file on descriptor 3, removes the name, and shows the name gone while `cat <&3` still prints the payload; the mode `links` shows a link count of 2 after `ln`, 1 after removing the first name, the content intact through the second name, and a symlink to the removed name left dangling (`-L` true, `-e` false).

This is the mechanism behind the standard production question "the disk is full but `du` finds nothing".
A process holds an unlinked file open (typically a rotated log whose writer was never signalled to reopen), so no name leads to the blocks while the filesystem still counts them as used.
`lsof +L1` is documented to "select open files that have been unlinked" `(lsof(8))`, and restarting or signalling the holder (or truncating through its `/proc` descriptor) releases the space.
Measured in the shell matrix (2026-11): after a 200 MiB file held open on descriptor 3 was removed, `df -k` still counted about 204800 KiB more used than before, `du -sk` of its directory read 0, and the space returned when the descriptor closed, identically with macOS `df`, GNU coreutils `df` on Debian and BusyBox `df` on Alpine.
[[Inodes-and-Links]] and [[lsof]] expand it.

`rename()` is the atomic-update primitive: if the new name exists "it shall be removed and old renamed to new", and "a directory entry named new shall remain visible to other threads throughout the renaming operation" `(POSIX.1-2024 rename)`.
A reader therefore sees the complete old inode or the complete new inode, never a mixture, and a reader that already has the old file open keeps the old inode (the old name's last reference goes away only when it closes).
`rename` fails across filesystems with `EXDEV` `(POSIX.1-2024 rename, ERRORS)`, so the temporary file must be created in the destination directory.
The lab mode `rename-vs-truncate` shows the contrast: after `mv new cfg` the inode number of `cfg` equals the inode that `new` had, the descriptor opened before the move still reads `old-contents` while a fresh open of the path reads `new-contents`, and by contrast an in-place truncate (`: >cfg2`) makes the reader that was already open see `<>` (nothing), because it is the same inode.

Atomic visibility is not durability.
`fsync` requests that data "is to be transferred to the storage device", with the nature of the transfer implementation-defined `(POSIX.1-2024 fsync)`.
On Linux "calling fsync() does not necessarily ensure that the entry in the directory containing the file has also reached disk", and "For that an explicit fsync() on a file descriptor for the directory is also needed" `(fsync(2), man-pages 6.19)`.
The crash-safe update is therefore: write a temporary file in the target directory, `fsync` it, `rename` it over the target, then `fsync` the directory.
Since Linux 4.13 write-back errors "will be reported to all file descriptors that might have written the data which triggered the error", and `EIO` from `fsync` "may relate to data written to some other file descriptor on the same file" `(fsync(2), man-pages 6.19)`, so an `fsync` failure must be treated as data loss, not retried as if the data were still safe.
See [[Atomic-Rename-and-fsync]] and [[Atomic-Writes]].

### Permissions on directories, the sticky bit, and `umask`

Removing or creating a name changes the directory, so the permission that matters is the directory's.
In Linux `may_delete_dentry()` calls `inode_permission(idmap, dir, MAY_WRITE | MAY_EXEC)` on the parent directory first, then returns `-EPERM` when the directory is append-only, or when `check_sticky()` fails or the victim is append-only or immutable (an immutable directory is already refused by `inode_permission`) `(Linux fs/namei.c, may_delete_dentry, viewed 2026-11)`.
Nothing in that path requires write permission on the file itself.
The lab mode `dir-perms` removes a mode 444 file from a writable directory (succeeds) and fails to remove a file from a mode 555 directory (when not root); the lab asserts the root variant separately, because root bypasses the mode check.
The sticky bit adds the restricted-deletion rule: `__check_sticky()` allows the removal only if the caller's filesystem uid owns the file, or owns the directory, or has `CAP_FOWNER` `(Linux fs/namei.c, __check_sticky, viewed 2026-11)`.
That is why `/tmp` is mode 1777: everyone can create, but only the owner of a file or of `/tmp` (or a privileged process) can delete it.
The lab mode `sticky-bit` shows `chmod 1777` as `drwxrwxrwt`; the matrix cannot show a second user, so the owner rule is cited from the kernel source rather than proven.
POSIX lists `S_ISVTX` as an XSI bit and permits ignoring it on non-directories `(POSIX.1-2024 chmod)`.

`umask` is a per-process mask that turns off permission bits in the `mode` passed to `open`, `creat`, `mkdir`, `mkfifo` and related calls `(POSIX.1-2024 umask)`; it is inherited by children and cannot be changed from outside, like the working directory.
The lab mode `umask-modes` shows the arithmetic with the usual defaults of 0666 for files and 0777 for directories: `077` gives `-rw-------` and `drwx------`, `022` gives `-rw-r--r--` and `drwxr-xr-x`.
Details of special bits and ACLs live in [[Permissions-umask-and-Special-Bits]] and [[ACLs-and-Extended-Attributes]].

### Pipes: counts, EOF, SIGPIPE, atomicity

`pipe()` returns two descriptors, one read end and one write end, of an in-kernel buffer `(POSIX.1-2024 pipe)`.
The kernel keeps a count of open read ends and write ends.
A `read` returns 0 (end-of-file) only when all write ends are closed, and a `write` with all read ends closed raises `SIGPIPE` and fails with `EPIPE` `(pipe(7), man-pages 6.19)`.
In Linux this is two lines in `anon_pipe_write()`: when `pipe->readers` is zero the function calls `send_sig(SIGPIPE, current, 0)` (unless the caller asked for no signal) and returns `-EPIPE` `(Linux fs/pipe.c, anon_pipe_write, viewed 2026-11)`.
The default action of `SIGPIPE` is to terminate the process `(signal(7), man-pages 6.19)`.
Capacity is "16 pages (i.e., 65,536 bytes in a system with a page size of 4096 bytes)" since Linux 2.6.11, was one page before, and "is lower than 16 pages when the pipe-user-pages-soft limit is exceeded" since Linux 4.5 `(pipe(7), man-pages 6.19)`; applications "should not rely on a particular capacity".
Writes of `{PIPE_BUF}` bytes or fewer "shall not be interleaved with data from other threads performing write operations on the same pipe", while larger writes may be interleaved on arbitrary boundaries `(POSIX.1-2024 write)`; see [[PIPE_BUF-and-Write-Atomicity]].

The most common hang in practice follows directly from the counts: end-of-file arrives only when every copy of the write end is closed, and `fork` copies descriptors.
A background process started inside a pipeline's left side inherits the pipe's write end as its stdout, so the reader waits for the background process even though the writer you care about is gone.
POSIX records the same hazard in the `pipe` rationale: `O_CLOFORK` or `FD_CLOFORK` on the write side "prevents the write side from leaking into other children", but when the parent reads and the child writes "there is no way to prevent the write side being leaked (short of preventing other threads from creating child processes)", so the two processes "should use an alternative method of indicating the end of communications" `(POSIX.1-2024 pipe, rationale)`.
The lab mode `pipe-eof` starts a background `sh` that sleeps one second and then logs `bg-exit`, as part of the left side of a pipeline whose right side logs `eof-seen` after `cat` returns.
With the background job inheriting the pipe the log order is `bg-exit,eof-seen,`; with `>/dev/null` on the background job the order is `eof-seen,bg-exit,`.
The ordering, not a timing measurement, is the assertion, so a slow machine cannot flip it.

The shell's own wait rule matters here: for a foreground pipeline the shell "shall wait for the last command specified in the pipeline to complete, and may also wait for all commands to complete" `(POSIX.1-2024 XCU 2.9.2)`, so whether `a | b` returns when `b` is done or when `a` is done is also unspecified; see [[Pipes-and-FIFOs]] and [[SIGPIPE-and-EPIPE]] for the pipefail and `yes | head` statuses.

Pipes are also kernel attack surface.
CVE-2022-0847 ("Dirty Pipe") is described by NVD as the `flags` member of the new pipe buffer structure lacking initialization in `copy_page_to_iter_pipe` and `push_pipe`, so stale values let "an unprivileged local user ... write to pages in the page cache backed by read only files" and escalate privileges (NVD CVE-2022-0847, published 2022-03-10, CVSS 3.x base score 7.8 as listed by NVD).
The discoverer's write-up names the flag: the missing initialization dates from Linux 4.9 (commit 241699cd72a8), and became exploitable in Linux 5.8 when commit f6dd975583bd made `PIPE_BUF_FLAG_CAN_MERGE` a per-buffer flag, so a page-cache buffer spliced from a read-only file could inherit a stale "can merge" flag and a later `write` to the pipe landed in the cached file page; it was fixed in 5.16.11, 5.15.25 and 5.10.102 (Max Kellermann, "The Dirty Pipe Vulnerability", dirtypipe.cm4all.com).
The interview-relevant lesson is that a pipe buffer is a kernel structure with per-buffer state, and one uninitialized field in it was enough for a local privilege escalation.

### Signals: delivery, kill, uncatchable signals, and states a signal cannot reach

`kill(pid, sig)` sends `sig` to `pid`; with `sig` 0 "error checking is performed but no signal is actually sent", which is the liveness probe; a `pid` of 0 means the caller's process group, `-1` means every process the caller may signal, and another negative value names a process group `(POSIX.1-2024 kill)`.
The caller needs a matching real or effective user ID against the target's real or saved set-user-ID unless it has appropriate privileges `(POSIX.1-2024 kill)`.
The lab mode `kill-zero` shows `kill -0` succeeding on a live `/bin/sleep`, then failing after the process is killed with `SIGKILL` and reaped; the C probe shows the nuance that `kill(pid, 0)` still succeeds on an unreaped zombie, so `kill -0` means "the pid still exists", not "the program is still running".
`SIGKILL` and `SIGSTOP` "cannot be caught, blocked, or ignored" `(signal(7), man-pages 6.19)`, and `sigaction` fails with `EINVAL` when asked to catch or ignore such a signal `(POSIX.1-2024 sigaction, ERRORS)`, so a `trap` for `KILL` cannot work and cleanup must be designed for the case where it never runs.

`kill -9` still does not always remove a process immediately.
A process in `D` state is in "uninterruptible sleep (usually I/O)" `(ps(1), man-pages 6.19)`; by definition a signal does not wake it, so a process blocked on an unresponsive server or a failing device can survive `kill -9` for as long as that I/O does not complete.
The same state explains a high load average with an idle CPU: Linux's load average counts "jobs in the run queue (state R) or waiting for disk I/O (state D)" `(proc_loadavg(5), man-pages 6.19)`, so many processes in `D` raise load without using CPU.
The first diagnostic is therefore the state column, not the CPU graph; see [[ps-and-Process-States]] and [[top-and-Load-Average]].

Signal dispositions, masks and async-signal safety are in [[Signals-Dispositions-Masks-and-Delivery]] and [[Async-Signal-Safety]]; job-control signals in [[Job-Control-Signals]].

### Limits: descriptors and argument size

`RLIMIT_NOFILE` is "a number one greater than the maximum value that the system shall assign to a newly-created descriptor" `(POSIX.1-2024 getrlimit)`, and a call that would exceed it fails with `EMFILE` `(POSIX.1-2024 open, ERRORS)`.
The lab C probe lowers the soft limit to 16, counts the descriptors already open below 16, opens `/dev/null` until failure, and prints `preopen_plus_opened=16` and `errno=EMFILE`: descriptors 0 through 15 are all that exist.
Leaked descriptors are therefore a time bomb: a service that forgets to close, or forgets `FD_CLOEXEC` before spawning, runs fine until the count reaches the limit and then fails on an unrelated `open` or `accept`.

`E2BIG` ("Argument list too long") is raised by `execve`, not by the shell.
On Linux the limit on the argument and environment strings is derived from the stack limit: one quarter of the soft `RLIMIT_STACK`, capped at three quarters of `_STK_LIM` (8 MiB), with a floor of 32 pages, and each single string is also limited to 32 pages (`MAX_ARG_STRLEN`) `(execve(2), man-pages 6.19)`.
`bprm_stack_limits()` in `fs/exec.c` computes it as `min(_STK_LIM / 4 * 3, rlim_stack.rlim_cur / 4)`, raised to at least `ARG_MAX`, and it also reserves room for the argv and envp pointers `(Linux fs/exec.c, bprm_stack_limits, viewed 2026-11)`.
The shell then reports a failure to execute a command it found, which POSIX assigns status 126 for a command that "is found, but it is not an executable utility" `(POSIX.1-2024 XCU 2.8.2)`; running the external `true` (`/bin/true` on Linux, `/usr/bin/true` on macOS) with one 3000000-byte argument gave 126 in bash 3.2 and 5.2, dash, ksh93, mksh, yash and BusyBox ash, but 127 in zsh and 1 in posh 0.14.1 (measured in the shell matrix images and on the macOS host, 2026-11), so a script must not treat 126 as the only signature of `E2BIG`.
The lab C probe builds a 16 MiB argument list from a 60000-byte string repeated, calls `execv`, and sees the child exit through its `E2BIG` branch (status 126 is the probe's own choice for that branch, not a shell's), while a two-argument command succeeds.
The fixes are structural: feed names on stdin with `xargs` or `find -exec ... {} +`, or pass a file name, never grow the limit.
See [[Program-Startup-argv-envp-and-ARG_MAX]] and [[Resource-Limits-and-ulimit]].

### Diagnosing from the model

The model tells you the first question to ask for each symptom:

- Hang at end-of-input: who still holds a write end (`lsof` on the pipe, or the process tree of the writer).
- Disk full with nothing large visible: unlinked open files (`lsof +L1`).
- Process will not die: its state (`D` or `Z`) before any other signal.
- `Too many open files`: the soft `RLIMIT_NOFILE` of that process and its descriptor count (`/proc/PID/fd` on Linux, listed as symbolic links `(proc_pid_fd(5))`).
- `Argument list too long`: the size of argv plus environment, not the command line you typed.
- Output in the wrong place: the order of the redirections, read left to right.

[[strace-for-Incidents]] and [[System-Calls-and-strace]] cover the tracing step.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Linux pipe capacity, default | 65536 bytes (16 pages of 4096) since Linux 2.6.11 | pipe(7), man-pages 6.19 (as of 2026-11) |
| Linux pipe capacity before 2.6.11 | one page (4096 bytes on i386) | pipe(7), man-pages 6.19 |
| Linux pipe capacity when `pipe-user-pages-soft` is exceeded | lower than 16 pages, since Linux 4.5 | pipe(7), man-pages 6.19 |
| macOS pipe buffer | starts at 16 KiB and grows to 64 KiB (65536 bytes measured) | measured in the shell matrix, 2026-10 |
| `getconf PIPE_BUF /` | 512 on macOS, 4096 on Linux | measured in the shell matrix, 2026-10 |
| Atomic pipe write bound | at most `{PIPE_BUF}` bytes | POSIX.1-2024 write |
| Linux argument plus environment limit | min(3/4 of 8 MiB, soft `RLIMIT_STACK` / 4), at least 32 pages | execve(2) man-pages 6.19; Linux fs/exec.c `bprm_stack_limits` (as of 2026-11) |
| Linux limit per single argument string | 32 pages (`MAX_ARG_STRLEN`), 131072 bytes when pages are 4096 bytes | execve(2) man-pages 6.19 (the byte figure is 32 x 4096) |
| Linux maximum number of argument strings | 0x7FFFFFFF | execve(2) man-pages 6.19 |
| Descriptors usable under `RLIMIT_NOFILE` = N | N (numbers 0 to N-1) | POSIX.1-2024 getrlimit; lab `sys_probe emfile` printed `preopen_plus_opened=16` for N = 16 |
| Default file creation mode before `umask` | 0666 files, 0777 directories | lab `umask-modes`: `077` gave `-rw-------` and `drwx------`, `022` gave `-rw-r--r--` and `drwxr-xr-x` |
| Link count after `ln` then `rm` of the first name | 2, then 1 | lab `links` |
| `SIGPIPE` number | 13 on every architecture column listed | signal(7), man-pages 6.19 |
| `SIGSTOP` number | 17 on macOS, 19 on Linux | measured in the shell matrix, 2026-10 |
| Linux load average counts | states R and D | proc_loadavg(5), man-pages 6.19 |
| Shell exit status for a signal death | 128+N in most shells, 256+N in ksh93, 384+N in yash | measured in the shell matrix, 2026-10 |
| Lab capture environment | macOS 27.3 arm64, `/bin/sh` (bash 3.2 in POSIX mode), 2026-11-28 | this job's single bats run |

## Portability

The semantics of descriptors, links, rename, signals and pipes below are fixed by POSIX and by the kernel, not by the shell, so the lab asserts them identically for every shell family.
What varies by shell is which pipeline stage runs in the current environment, how a signal death is encoded, and whether `sh -c 'a; b'` replaces the shell with `b`.

| Shell | Last pipeline stage assigns in current shell (lab `pipeline-subshell`) | `sh -c 'a; b'` execs `b` (matrix) | Signal death status (matrix) |
| --- | --- | --- | --- |
| POSIX sh | either, "any or all commands in a pipeline may be executed in the current environment" (XCU 2.13) | unspecified | greater than 128 (XCU 2.8.2) |
| macOS bash 3.2 (`/bin/sh`) | no; lab printed `unchanged` | no (bash 4.4 and older fork) | 128+N |
| bash 5.2.37 (Debian 13 and Alpine images) | no (non-interactive default) | yes (bash 5.1 and later) | 128+N |
| zsh 5.9 native | yes | yes | 128+N |
| zsh 5.9 `--emulate sh` | no | yes | 128+N |
| dash 0.5.12 | no | no | 128+N |
| ksh93 (u+m 1.0.10, u+ 2012) | yes | yes | 256+N |
| mksh R59 (2020/10/31 Alpine, 2025/04/26 Debian) | no | no | 128+N |
| yash 2.58.1 | no (also under `--posix`) | yes | 384+N |
| posh 0.14.1 | no | no | 128+N |
| BusyBox ash 1.37.0 | no | yes | 128+N |

Cells in the last two columns come from the vault's shell matrix (2026-10) and its documented sources.
The first column was measured with `printf 'hello\n' | read -r v` in every shell of the matrix images and on the macOS host (2026-11), and the lab's `case` arms in `unix_systems.bats` assert the same per-family values.

| Utility behavior | GNU | BSD and macOS | BusyBox | uutils |
| --- | --- | --- | --- | --- |
| `ls -l` link count in field 2 and `ls -i` inode in field 1, used by lab `links` and `rename-vs-truncate` | specified by POSIX `ls` | specified by POSIX `ls`; lab ran on macOS | specified by POSIX `ls`; not run here | specified by POSIX `ls`; not run here |
| `mktemp -d TEMPLATE` for the scratch directory in every lab mode | present | present; lab ran on macOS | present; not run here | not run here |
| `ps -o stat= -p PID` for the zombie probe on non-Linux hosts (Linux reads `/proc/PID/stat`) | procps; not used by the probe | lab ran on macOS and printed `Z` | BusyBox 1.37.0 `ps` rejects `-p` (accepts only `-o` and `-T`), which is why on Linux, Alpine included, the probe reads `/proc` instead and printed `Z` there too (measured in the shell matrix images, 2026-11) | not run here |

Kernel facts differ in the same way: Linux reports `D` for uninterruptible sleep and counts it in load average, while the macOS numbers in the table above were measured, not documented, and `SIGSTOP` is 17 there against 19 on Linux (shell matrix, 2026-10).

## Worked example

[lab](../labs/25-unix-systems-questions/) holds `unix_probe.sh` (shell modes), `sys_probe.c` (C modes) and `unix_systems.bats` (22 tests).
The excerpts below are simplified excerpts of `unix_probe.sh`; the outputs are what the single bats run printed on macOS 27.3 arm64 with `LAB_SHELL=/bin/sh` (bash 3.2.57 in POSIX mode) on 2026-11-28.

Redirection order, mode `redir-order` (simplified excerpt; the group's stdout file stands in for the terminal):

```sh
emit() { echo out; echo err >&2; }
{ emit >"$w/a" 2>&1; } >"$w/a.term"
{ emit 2>&1 >"$w/b"; } >"$w/b.term"
```

```text
stdout_then_dup_file=out,err,
stdout_then_dup_terminal=
dup_then_stdout_file=out,
dup_then_stdout_terminal=err,
```

Shared versus separate offsets, mode `dup-offset`, and `O_APPEND` against a plain descriptor, mode `append-vs-offset` (simplified excerpts):

```sh
exec 3>"$w/dup"; exec 4>&3
printf aaa >&3; printf bbb >&4

exec 3>"$w/ap" 4>>"$w/ap"
printf 1111 >&3; printf 22 >&4; printf 33 >&3
```

```text
dup_shares_offset=aaabbb
second_open_own_offset=bbb
o_append_fd=111133
plain_fd=221133
```

Unlink while open, then link counts, modes `unlink-open` and `links`; rename against in-place truncation, mode `rename-vs-truncate`:

```text
name_after_rm=gone
read_via_open_fd=payload
link_count_after_ln=2
link_count_after_rm=1
hard_link_content=x
symlink_is_link=yes
symlink_target_exists=no
inode_follows_rename=yes
reader_opened_before_rename=old-contents
path_after_rename=new-contents
reader_after_in_place_truncate=<>
```

The leaked write end, mode `pipe-eof` (the case where the background job inherits the write end):

```sh
{
  (echo bg-exit >>"$log") &
  echo hi
} | {
  cat >/dev/null
  echo eof-seen >>"$log"
}
```

```text
leak_order=bg-exit,eof-seen,
close_order=eof-seen,bg-exit,
```

In the close case the background job is `(exec /bin/sh -c JOB ... >/dev/null) &`: it waits for a FIFO release, and the reader sends the release only after it sees EOF, then waits for the job's acknowledgement, so the order is fixed without a sleep.
The `exec` matters: redirecting stdout inside the subshell is not enough everywhere, because mksh R59 keeps a close-on-exec copy of the pipe's write end at fd 14 in its background subshell, and with that copy open the reader never sees EOF (the probe hung until killed; `/proc/PID/fd` showed the copy, measured in the Alpine matrix image, 2026-12-06).
Only an `exec` of a new program drops close-on-exec descriptors, so the lab execs a fresh `sh` for the job; the same trap catches any script that expects a backgrounded shell function or subshell to release a pipe.

Zombie, copy-on-write and fork offsets, from `sys_probe`:

```text
state_before_wait=Z
kill0_before_wait=0
exit_status_from_wait=7
state_after_wait=-
kill0_after_wait=-1 errno=ESRCH
private_after_child_write=1
shared_mapping_after_child_write=2
shared_description=child-parent
separate_description=parld-
rlimit_nofile=16
preopen_plus_opened=16
errno=EMFILE
big_exec_child_status=126
small_exec_child_status=0
sysconf_arg_max_positive=yes
```

Other modes printed:

```text
wc_count_written_to_input=0
readonly_file_in_writable_dir_removed=yes
file_in_readonly_dir_removed=no
euid_is_root=no
mode_f077=-rw-------
mode_d077=drwx------
mode_f022=-rw-r--r--
mode_d022=drwxr-xr-x
mode_shared=drwxrwxrwt
last_stage_assignment=unchanged
cwd_after_subshell_cd_unchanged=yes
cwd_after_child_process_cd_unchanged=yes
subshell_variable_visible=unset
umask_after_subshell_unchanged=yes
exported_seen_by_child=yes
unexported_seen_by_child=unset
exec_keeps_pid=yes
child_pid_differs=yes
child_ppid_is_parent=yes
kill0_while_running=yes
kill0_after_reap=no
```

Run it with `bats labs/25-unix-systems-questions/unix_systems.bats`, and swap the shell with `LAB_SHELL=dash`.
Honest status: a later bats run with `LAB_SHELL=/bin/sh` on the same macOS host passed all 22 tests (2026-11-29), including the corrected `err,` string and the `pipeline-subshell` arm for bash 3.2 in POSIX mode; the other shells in the matrix were not re-run for this note.

## Pitfalls

> [!warning] The leaked write end
> Trigger: a pipeline's left side starts a background process (`cmd &` or a daemon) without redirecting its stdout.
> Symptom: the reader (`while read`, `cat`, a CI log collector) never sees end-of-file after the writer exits, so the pipeline hangs until the background process ends.
> Fix: give every background process an explicit stdout and stderr (`>/dev/null 2>&1` or a log file), and for your own `fork` code close or mark `FD_CLOEXEC` on every descriptor the child does not need; POSIX documents that a parent that reads cannot otherwise guarantee end-of-file `(POSIX.1-2024 pipe, rationale)`.

> [!warning] Truncate-before-run
> Trigger: `sort f >f`, `wc -c <f >f`, `sed ... f >f`, or any command whose output file is also its input.
> Symptom: the file is empty or holds only the result computed from nothing, because the shell opened it with `O_TRUNC` before the command read a byte (lab `truncate-before-run`).
> Fix: write to a temporary file in the same directory and `mv` it over the original, or use the tool's own in-place option where it exists and check how that option itself behaves.

> [!warning] In-place rewrite instead of rename
> Trigger: a config or state file updated with `>` while other processes read it.
> Symptom: a reader that opens during the rewrite sees a truncated or half-written file, and a reader that already has it open sees its data change under it (lab `rename-vs-truncate`, `reader_after_in_place_truncate=<>`).
> Fix: write a temporary file in the destination directory, `fsync` it, `rename` it, `fsync` the directory; a rename across filesystems fails with `EXDEV` and a rename without the directory `fsync` can be lost on a crash `(fsync(2), man-pages 6.19)`.

> [!warning] Deleted but still open
> Trigger: `rm` of a log or database file that a running process holds open.
> Symptom: `df` shows the disk still full, `du` finds nothing, and the space returns only when the holder exits or closes the file (lab `unlink-open`).
> Fix: find holders with `lsof +L1` `(lsof(8))`, signal the service to reopen its log, or truncate rather than delete when the writer cannot be told; build log rotation as rename then signal, never as delete.

> [!warning] Reading `$?` of the wrong thing in a pipeline, and variables lost in the last stage
> Trigger: `echo "$x" | read -r v` or `cmd | while read ...; do total=$((total+1)); done` followed by use of the variable.
> Symptom: the variable is unchanged in bash, dash, BusyBox ash, mksh, yash and posh (lab `pipeline-subshell`) because the stage ran in a subshell, but works in native zsh and ksh93, so the script passes on the author's shell and fails in CI.
> Fix: redirect from a file or here-document into the loop instead of a pipe (`while read ...; done <file`), or capture with command substitution; POSIX allows either behavior, so portable code must not depend on it `(POSIX.1-2024 XCU 2.13)`.

> [!warning] Ctrl-C and stdin of background jobs
> Trigger: a script starts `cmd &` and expects it to read the terminal or to die on Ctrl-C.
> Symptom: with job control off the job's stdin is `/dev/null` and `SIGINT` and `SIGQUIT` are ignored, so it reads end-of-file immediately and survives the interrupt `(POSIX.1-2024 XCU 2.9.3.1, 2.12)`.
> Fix: redirect explicitly (`<&0` is the portable way to hand the job the shell's stdin in a non-interactive shell), and use a `trap` that kills the job on exit; do not rely on the terminal driver.

> [!warning] Shellshock: the environment is attacker input at every exec
> Trigger: a program execs a bash that parses attacker-controlled environment variables (CGI, `ForceCommand`, DHCP clients).
> Symptom: CVE-2014-6271 let "GNU Bash through 4.3 [process] trailing strings after function definitions in the values of environment variables", giving "remote attackers [the ability] to execute arbitrary code via a crafted environment" (NVD, published 2014-09-24, CVSS base score 9.8 as listed).
> Fix: patch, but also treat the environment as input: `exec` inherits it wholesale (lab `child-isolation`: exported variables reach every child), so sanitize it with `env -i` plus an allowlist at privilege boundaries; see [[Environment-Variables-and-Inheritance]].

> [!warning] `kill -9` on a `D` or `Z` process
> Trigger: a process stuck in `D` (waiting on I/O) or a zombie.
> Symptom: `SIGKILL` has no visible effect; a `D` process cannot be woken by a signal while it sleeps, and a zombie has no code to kill, only an exit status waiting for its parent `(ps(1))`.
> Fix: for `D`, fix the I/O (unmount, restore the server, fail the device); for `Z`, make the parent call `wait` (or end the parent so the zombie is reparented and reaped, see [[Zombies-and-Orphans]]); never loop on `kill -9`.

> [!warning] `O_APPEND` on NFS, and appends that are not atomic records
> Trigger: several writers append to one log on NFS, or each record is written with more than one `write` call.
> Symptom: lost or interleaved records, because NFS "does not support appending to a file, so the client kernel has to simulate it, which can't be done without a race condition" `(open(2), man-pages 6.19)`, and a partial `write` can split a record `(write(2), man-pages 6.19)`.
> Fix: one writer per file on NFS, or a log daemon; elsewhere emit each record with a single `write` of a complete line.

> [!warning] Descriptor leak until the limit
> Trigger: a long-running process that opens without closing, or spawns children without `FD_CLOEXEC`.
> Symptom: fine for hours, then `open`, `accept` or `socket` fails with `EMFILE` ("Too many open files") at the soft `RLIMIT_NOFILE` (lab `sys_probe emfile`: limit 16 gives exactly 16 descriptors).
> Fix: count descriptors in a health check, close on every path (RAII or `finally`), set `FD_CLOEXEC` at creation, and raise the soft limit deliberately, not as the first response; see [[Close-on-Exec-and-Descriptor-Inheritance]].

## Security and robustness

- Everything a child inherits is an attack surface: the environment, open descriptors, signal dispositions, the umask and the working directory.
  `execve` keeps open descriptors unless `FD_CLOEXEC` is set `(POSIX.1-2024 execve)`, so a privileged program that forgets the flag leaks a descriptor to an untrusted child.
- Set-user-ID behavior on `execve` is conditional: the effective IDs are not changed when the filesystem is mounted `nosuid`, when the process is traced, or when `no_new_privs` is set `(execve(2), man-pages 6.19)`; the man page adds that the result of `nosuid` varies by kernel, with some kernels refusing execution and some ignoring the bits.
  See [[setuid-and-Interpreted-Scripts]] for why interpreted scripts are a separate hazard.
- `/tmp` safety depends on the sticky bit (kernel `__check_sticky`) and on creating files with `O_CREAT|O_EXCL`, which fails "if the file exists" and whose check and create "shall be atomic" `(POSIX.1-2024 open)`; the portable tool is `mktemp`, and the lab uses `mktemp -d` for every scratch directory.
- Never build a path from a name and then check it before use; the check and the use are separate system calls, and a symlink swap between them is the classic time-of-check race; see [[Path-Resolution-and-Symlink-Races]].
- A failing `fsync` means the data may be gone; do not retry as though the earlier write were still pending `(fsync(2), man-pages 6.19)`.
- Pipes carry kernel state, not just bytes; an uninitialized member of the pipe buffer structure (CVE-2022-0847) was a local privilege escalation, so keep kernels patched.
- Treat `kill -0` as advisory: it answers "does this pid exist and may I signal it", it succeeds on an unreaped zombie, and a stored pid is only safe to signal while you still hold an unreaped child with that pid.
- Do not run with an unbounded descriptor limit or unbounded `fork` rate in a service that handles untrusted input; the limits in the table above are the backstops, not the design.

## The principal's view

The decision is how much of this model you encode in the system rather than in people's heads.
A staff-plus engineer reduces the surface where the model must be applied by hand: log rotation by rename and signal instead of delete, configuration swaps by temporary file and `rename`, subprocesses started through one wrapper that sets `FD_CLOEXEC`, a known environment, a known umask and explicit stdout and stderr, and a supervisor that reaps children and bounds restarts.
The trade-off is that every such wrapper is a place where behavior is fixed for all callers, so it must be small, tested under the actual shells and kernels you ship to (dash and BusyBox in containers, bash 3.2 on macOS, glibc and musl), and versioned like any API.
Use a different tool when the model stops describing the problem.
Use a real language with a process library (structured `waitpid` handling, explicit file modes, `O_CLOEXEC` by default) when correctness depends on exact descriptor and signal behavior, when the script needs concurrent children with per-child status, or when it handles untrusted input across a privilege boundary.
Use a service manager (systemd or a container runtime) when you are re-implementing supervision, restart, cgroup accounting and log capture in shell.
Use a database or a log service when "append from several writers on shared storage" is the requirement, since `O_APPEND` on NFS is not a durable design.
In interviews, the same judgment shows as three habits: state the mechanism before the command, name the portability boundary (kernel, shell, or utility), and say what you would measure before changing anything.

## Interview questions

> [!question] L5: You run `./deploy.sh` and it contains `cd /srv/app`. After the script ends you are still in your old directory.
> Why, and what are the two ways to get the effect you wanted?
>
> > [!success]- Answer
> > The script runs in a child process, and a working directory belongs to the process that owns it.
> > POSIX 2.13 says the environment of the shell is not changed by a utility unless the utility is `cd` or `umask` defined as built-ins, and the `cd` page lists `(cd /tmp)`, `nohup cd` and `find . -exec cd {} \;` as cases with no effect on the caller.
> > Run the script with `.` (or `source`) so the commands execute in the current shell, or make the effect the output of the script (`cd "$(./where.sh)"`) so the caller performs the `cd`.
> > The lab mode `child-isolation` shows a `cd` in a subshell and in a separate `sh -c` leaving the parent's directory unchanged.
> >
> > Follow-up: why can `export FOO=1` in a script not set `FOO` in your login shell, while `FOO=1 ./script` does set it for the script?

> [!question] L5: What do `cmd >out 2>&1` and `cmd 2>&1 >out` each do, and why are they different?
>
> > [!success]- Answer
> > Redirections are processed left to right and `2>&1` copies the current target of descriptor 1 at that moment.
> > In the first form descriptor 1 already points at `out` when it is copied, so both streams go to `out`.
> > In the second form descriptor 2 copies the original stdout (the terminal or a pipe), then only stdout moves to `out`, so errors stay on the terminal or go down the pipe.
> > dash's `redirect()` implements this as an ordered loop over the redirection list.
> > The lab mode `redir-order` prints `out,err,` in the file for the first form, and `out,` in the file with `err,` on the stand-in terminal for the second.
> >
> > Follow-up: how do you send stderr into a pipe while stdout goes to a file, and why does `cmd | tee f 2>&1` not do it?

> [!question] L5: Predict the output of this script in a directory with no other files.
> ```sh
> printf 'data\n' >f
> wc -c <f >f
> cat f
> ```
>
> > [!success]- Answer
> > It prints `0`.
> > The shell processes `<f` and then `>f`, and opening `f` for output truncates it before `wc` starts, so `wc` reads an empty file and writes the count `0` into it.
> > It is not `5`, and it is not an error.
> > The lab mode `truncate-before-run` asserts `wc_count_written_to_input=0`.
> > Some tools detect "input file is output file" and refuse, which is a tool feature, not a shell feature.
> >
> > Follow-up: what is the safe in-place idiom, and what happens to a reader that has the original file open during it?

> [!question] L6: Debug this script, which hangs for 30 seconds after printing `got ready`.
> Why, and what is the fix?
> ```sh
> #!/bin/sh
> { sleep 30 & echo ready; } | while read -r line; do
>   echo "got $line"
> done
> echo finished
> ```
>
> > [!success]- Answer
> > The loop reads until end-of-file, and end-of-file arrives only when every copy of the pipe's write end is closed.
> > The background `sleep` inherited the pipe's write end as its stdout when the left side forked it, so the reader waits for `sleep` to exit even though the writer finished long ago.
> > Fix: `sleep 30 >/dev/null &` (and `2>&1` if stderr should also be detached), or move the background job outside the pipeline.
> > POSIX's `pipe` rationale describes the same leak, and the lab mode `pipe-eof` proves the ordering with a one-second background job: with the leak the log reads `bg-exit,eof-seen,`, without it `eof-seen,bg-exit,`.
> >
> > Follow-up: in C, how do you make sure a spawned child does not inherit the write end, and why is it impossible to guarantee the parent gets end-of-file when the child is the writer?

> [!question] L6: `df` says the filesystem is 100 percent full, but `du -sh /var/log` shows a few megabytes.
> Walk through the mechanism and the fix.
>
> > [!success]- Answer
> > A process holds a deleted file open: `unlink` removed the name and decremented the link count, but POSIX postpones freeing the contents until no process references the file, so the blocks stay allocated with no name leading to them.
> > `du` walks names, so it cannot see them; a filesystem-level counter still counts them.
> > Find the holder with `lsof +L1` (open files with a link count below one), then restart or signal the process so it reopens its log, or truncate the file through the process's descriptor if it cannot be restarted.
> > Prevention is rotation by rename plus a signal, or `copytruncate` when the writer cannot reopen.
> > The lab mode `unlink-open` reads the payload through descriptor 3 after the name is gone.
> >
> > Follow-up: how does the answer change for a file that has a second hard link, and for a file deleted while memory-mapped?

> [!question] L6: Write the crash-safe way to replace `/etc/app.conf`, and say what each step protects against.
>
> > [!success]- Answer
> > 1. Create a temporary file in the same directory (`mktemp` next to the target) so the later `rename` stays on one filesystem; across filesystems it fails with `EXDEV`.
> > 2. Write the complete contents and `fsync` the temporary file so the data is on stable storage before the name changes.
> > 3. `chmod` and `chown` it to match the target, because `rename` carries the temporary file's metadata.
> > 4. `rename` it over the target, which readers see as atomic: they get the whole old inode or the whole new one.
> > 5. `fsync` the directory, because "calling fsync() does not necessarily ensure that the entry in the directory ... has also reached disk".
> > An `fsync` error means the data may be lost, so abort and keep the old file.
> > The lab mode `rename-vs-truncate` shows the inode of the temporary file becoming the target and a pre-existing reader keeping the old contents.
> >
> > Follow-up: what breaks if the temporary file lives in `/tmp` on a different mount, and how does a hard link plus unlink differ from rename for this purpose?

> [!question] L6: A teammate says "a read-only file cannot be deleted".
> Is that true, and who can delete a file in `/tmp`?
>
> > [!success]- Answer
> > Deleting removes a directory entry, so the permission that matters is write plus search (execute) on the directory, not the file's mode; Linux's `may_delete_dentry` checks `MAY_WRITE | MAY_EXEC` on the parent, with no check of the file's own write bit.
> > The lab mode `dir-perms` removes a mode 444 file from a writable directory but fails to remove a writable file from a mode 555 directory (as non-root).
> > `/tmp` is mode 1777 with the sticky bit, and `__check_sticky` allows removal only to the file's owner, the directory's owner, or a process with `CAP_FOWNER`.
> > Append-only and immutable attributes also block removal, with `EPERM`.
> >
> > Follow-up: can you rename a file you cannot delete in a sticky directory, and why does the same ownership rule apply to rename?

> [!question] L6: `rm *.log` in a directory fails with "Argument list too long". Explain the failure and give three fixes with their trade-offs.
>
> > [!success]- Answer
> > The shell expands `*.log` into one argument per file and calls `execve("rm", argv, envp)`; the kernel rejects it with `E2BIG` when argv plus environment exceeds its limit.
> > On Linux the limit is derived from the stack limit (one quarter of the soft `RLIMIT_STACK`, capped at 6 MiB, minimum 32 pages) and each string is capped at 32 pages, so raising `ulimit -s` raises the limit but is a poor first answer.
> > Fixes: `find . -name '*.log' -exec rm {} +` (batches under the limit, portable), `find` with a null-separated list piped to `xargs` with its null-separator option (batches and is newline-safe where both tools support it), or a `for` loop that runs `rm` once per file (no batching and slow, but every `execve` carries one argument).
> > The lab's `sys_probe e2big` execs with a 16 MiB argument list, sees the failure branch, and shows a small list succeeding.
> >
> > Follow-up: does `echo *.log` hit the same limit when `echo` is a shell built-in, and what changes if it is `/bin/echo`?

> [!question] L6: Is `fork()` expensive for a process with 100 GB resident?
> What do `vfork` and `posix_spawn` change?
>
> > [!success]- Answer
> > On Linux `fork` is copy-on-write, so the cost is duplicating page tables and a task structure, not 100 GB of data; later writes to a shared page by either side copy that page.
> > The lab mode `sys_probe cow` shows the semantics: a private variable written by the child is unchanged in the parent, while a shared anonymous mapping is visible to both.
> > The cost still scales with mapped memory (the page-table copy), which is why `vfork` exists: the child "shares all" of the parent's memory and the parent is suspended until the child execs or exits `(vfork(2), man-pages 6.19)`, and `posix_spawn` packages that pattern.
> > In a multi-threaded process the child gets a replica of the calling thread only, and POSIX requires "the child process only executes async-signal-safe operations until such time as one of the exec functions is successful" `(POSIX.1-2024 fork)`.
> >
> > Follow-up: what breaks if another thread held `malloc`'s lock at the moment of `fork`, and how do `pthread_atfork` handlers and `posix_spawn` address it?

> [!question] L7+: Design a small supervisor in shell or C that runs a worker, restarts it on failure, and does not leak descriptors or zombies.
> What are the failure modes you must handle?
>
> > [!success]- Answer
> > Spawn the worker with explicit stdin (`/dev/null`), explicit stdout and stderr, `FD_CLOEXEC` on every descriptor the worker does not need, a known environment and umask, and its own process group so a stop signal reaches the whole tree.
> > Reap with `waitpid`: a zombie holds the exit status until the parent collects it, and the status distinguishes a normal exit from a signal death, which drives the restart policy.
> > Use a `SIGCHLD` handler or a `wait` loop; do not set `SIGCHLD` to ignore if you need statuses, because then `wait` returns `ECHILD` instead of a status.
> > Bound restarts with backoff, because a crash loop that forks without delay exhausts pids and descriptors.
> > Treat `kill -0` as advisory only (it succeeds on a zombie), never store a pid for later signalling unless you still own the unreaped child, and escalate `TERM` to `KILL` knowing that `D`-state workers may not die on the first signal.
> > Descriptor hygiene shows up as `EMFILE`; count `/proc/PID/fd` or equivalent in a health check.
> > In practice, prefer an existing supervisor (systemd or a container runtime) unless there is a reason not to.
> >
> > Follow-up: your supervisor itself is killed with `SIGKILL`; what happens to the workers, and how would you make that safe?

> [!question] L7+: Load average is 80 on an 8-core host while CPU is 95 percent idle.
> What do you check first and why?
>
> > [!success]- Answer
> > On Linux the load average counts processes in state `R` (runnable) and state `D` (uninterruptible sleep, usually I/O) `(proc_loadavg(5))`, so a high load with idle CPUs points to many processes stuck in `D`.
> > List processes by state with `ps`, then identify what they wait on: a hung NFS mount, a saturated or failing disk, a lock in a filesystem, or a frozen cgroup.
> > `kill -9` will not clear them, since the signal is acted on only when the blocked kernel path returns, so the fix is at the I/O layer (restore the server, fail or remove the device, unmount with force where safe).
> > Then add alerting on the count of `D` processes, not on load alone.
> >
> > Follow-up: how would you tell a storage hang from a lock convoy when every blocked process is in `D`?

> [!question] L7+: Four processes append lines to the same log file.
> Under what conditions are the lines intact, and when do they corrupt?
>
> > [!success]- Answer
> > With `O_APPEND` the kernel sets the offset to end-of-file and writes in one atomic step, so concurrent appenders do not overwrite each other on a local filesystem.
> > Lines stay intact only if each line is written with one `write` call that completes without a partial write; a short write or a record split across two calls can interleave with another writer's record.
> > On NFS `O_APPEND` can corrupt the file when more than one process appends, because the client simulates append with a race.
> > Opening with `>` (truncate, no append) gives each writer its own offset, so the lab mode `append-vs-offset` shows the result `221133` where writers overwrite each other.
> > For pipes the bound is `{PIPE_BUF}`: writes of at most that size are not interleaved, larger writes may be.
> > The robust design is a single writer (a log daemon or a pipe to one) and a record framing the reader can verify.
> >
> > Follow-up: what are `PIPE_BUF` on Linux and macOS, and why does `getconf PIPE_BUF` need a path argument?

> [!question] L7+: Explain, at the level NVD gives, why CVE-2022-0847 (Dirty Pipe) let an unprivileged user write to a read-only file, and what the bug says about pipes.
>
> > [!success]- Answer
> > NVD describes it as the `flags` member of the new pipe buffer structure lacking proper initialization in `copy_page_to_iter_pipe` and `push_pipe`, so it could hold stale values.
> > Stale flag values let an unprivileged local user write to pages in the page cache that are backed by read-only files, which is why the result was a write to files the user could only read.
> > The score is 7.8 (NVD, published 2022-03-10), the effect is local privilege escalation, and the lesson is that every field of a kernel buffer structure must be initialized on every path that creates it.
> > The discoverer's write-up gives the mechanism: the stale flag is `PIPE_BUF_FLAG_CAN_MERGE`, so after a pipe is filled and drained (leaving the flag set on every ring slot) and a read-only file is spliced in, a `write` to the pipe merges into the cached file page instead of a new anonymous buffer; the uninitialized field dates from Linux 4.9, became exploitable in 5.8, and was fixed in 5.16.11, 5.15.25 and 5.10.102 (Max Kellermann, dirtypipe.cm4all.com).
> >
> > Follow-up: what review practice would catch a missing initialization like this in a kernel fast path?

> [!question] L7+: Debug this. A script checks whether a worker is alive with `kill -0 "$pid"` and restarts it when the check fails, yet the worker sometimes stays dead for minutes.
> Why?
> ```sh
> pid=$(cat worker.pid)
> if kill -0 "$pid" 2>/dev/null; then
>   echo alive
> else
>   start_worker
> fi
> ```
>
> > [!success]- Answer
> > `kill -0` reports that the pid exists and may be signalled, not that the program is running: an exited worker whose parent has not waited for it is a zombie, and the C probe shows `kill(pid, 0)` returning 0 for a zombie until the parent calls `waitpid`.
> > The monitor therefore says `alive` for a dead worker for as long as the parent fails to reap, and a stale pid file can also point at a pid that was later reused by an unrelated process.
> > Fix: have the process that started the worker supervise it with `wait` (or a `SIGCHLD` handler), or check the state (`ps -o stat=`) and treat `Z` as dead, and prefer a service manager that tracks the child directly rather than a pid file.
> > Do not signal a pid from a file unless you verify what it is (start time, command, or ownership of the descriptor).
> >
> > Follow-up: how does `waitpid` with `WNOHANG` in the monitor change this, and when is it not available to you?

## Related

Prerequisites: [[Script-Design-Drills]]

Next: [[Staff-Bar-for-Shell-and-Unix]]

See also: [[What-Happens-When-You-Press-Enter]], [[Predict-the-Output-Drills]], [[Debug-This-Script-Drills]], [[Processes-fork-exec-and-wait]], [[File-Descriptors-and-Open-File-Descriptions]], [[Pipes-and-FIFOs]], [[PIPE_BUF-and-Write-Atomicity]], [[SIGPIPE-and-EPIPE]], [[Zombies-and-Orphans]], [[Signals-Dispositions-Masks-and-Delivery]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[Resource-Limits-and-ulimit]], [[Inodes-and-Links]], [[Atomic-Rename-and-fsync]], [[Permissions-umask-and-Special-Bits]], [[ps-and-Process-States]], [[top-and-Load-Average]], [[lsof]]

## Further reading

- POSIX.1-2024 `fork`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/fork.html : the list of what the child shares and what it does not, including the new `FD_CLOFORK`.
- POSIX.1-2024 `execve`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/execve.html : what survives exec (descriptors, ignored signals) and what resets.
- POSIX.1-2024 Shell Command Language, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html : redirection order (2.7), pipelines (2.9.2), asynchronous lists (2.9.3.1), signals (2.12) and execution environments (2.13).
- POSIX.1-2024 `cd`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cd.html : the application-usage note on why `cd` cannot be an external command.
- POSIX.1-2024 `unlink`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/unlink.html : the exact rule for when file contents are freed.
- POSIX.1-2024 `rename`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html : the atomic-replacement guarantee and `EXDEV`.
- POSIX.1-2024 `pipe`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/pipe.html : the rationale on leaked write ends and end-of-file.
- POSIX.1-2024 `write`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html : `O_APPEND` and `{PIPE_BUF}` atomicity.
- Linux man-pages `pipe(7)`, https://man7.org/linux/man-pages/man7/pipe.7.html : capacity history and the end-of-file and `SIGPIPE` rules.
- Linux man-pages `execve(2)`, https://man7.org/linux/man-pages/man2/execve.2.html : the argument size limits and the set-user-ID conditions.
- Linux man-pages `fsync(2)`, https://man7.org/linux/man-pages/man2/fsync.2.html : why the directory needs its own `fsync` and how write-back errors are reported.
- Linux `fs/namei.c`, https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/namei.c : `may_delete_dentry` and `__check_sticky`, the rules behind "who can delete".
- Linux `fs/pipe.c`, https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/pipe.c : `anon_pipe_write`, where `SIGPIPE` and `EPIPE` are produced.
- Linux `fs/exec.c`, https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/exec.c : `bprm_stack_limits`, the source of the `E2BIG` limit.
- dash `src/redir.c`, https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/redir.c : a small, readable implementation of ordered redirection.
- NVD CVE-2022-0847, https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-0847 : the authoritative description and score of Dirty Pipe.
- NVD CVE-2014-6271, https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271 : the authoritative description of Shellshock.
