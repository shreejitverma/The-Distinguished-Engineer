---
type: concept
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c"
  - "https://man7.org/linux/man-pages/man2/fork.2.html"
  - "https://man7.org/linux/man-pages/man2/vfork.2.html"
  - "https://man7.org/linux/man-pages/man2/clone.2.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man3/posix_spawn.3.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man1/strace.1.html"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/fork.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/pipe.c"
  - "https://www.microsoft.com/en-us/research/uploads/prod/2019/04/fork-hotos19.pdf"
  - "https://raw.githubusercontent.com/iovisor/bcc/master/tools/execsnoop_example.txt"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
---

# Shell Cost Model

> [!summary] Claim
> A shell script's run time is, to first order, the number of processes it creates times the cost of one fork plus exec, because that cost is thousands of times a builtin operation, and every pipe crossing adds a system call per write on top.

Part of [Performance of Shell Programs](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a builtin, a function call, or an expansion runs inside the shell process in well under 10 us; an external command costs a `fork` (or `vfork`), an `execve`, dynamic linking, and a `wait`, which measured 2.4 ms on the reference host (as of 2026-11).
- Rule: count processes, not lines; `$(...)`, `( ... )`, every pipeline stage, and every external command is a process, and a loop multiplies that count by its trip count.
- Trap: a construct that looks free often forks: `x=$(builtin)` costs a fork without an exec (0.83 ms here), and whether `$(cmd)` or `( cmd )` also saves the second fork depends on the shell and version (bash 5.1 added it).
- Portability: POSIX fixes which constructs run in a subshell environment (XCU 2.13) but never how many processes that costs, so the optimizations (exec in place, `$(<file)`, last pipeline stage in the current shell) are implementation facts you must measure per shell.
- When not to use it: the model counts processes and pipe calls only; once the work is dominated by CPU inside one utility, by disk, or by the network, a fork count no longer predicts anything (see [[IO-Bound-versus-CPU-Bound-Stages]]).

## Mental model

```mermaid
flowchart TD
  S["statement in the script"] --> L{"command lookup<br/>function, builtin, or PATH"}
  L -->|"function or builtin"| B["runs in the shell process<br/>about 0.4 to 1.5 us here"]
  L -->|"external utility"| FK["fork or vfork<br/>copy or share the address space"]
  S -->|"command substitution, subshell,<br/>pipeline stage, background job"| FK2["fork only, no exec<br/>for a builtin body"]
  FK --> EX["execve<br/>kernel maps the image, dynamic linker runs"]
  FK2 --> BODY["body runs in the child<br/>last simple command may exec in place"]
  EX --> W["parent wait4 and reap"]
  BODY --> W
  BODY --> PW["pipe write then read<br/>one system call per chunk"]
  EX --> PW
  PW --> W
```

Every statement first goes through command lookup, and only the external-utility arm pays the large cost: a fork, an exec, and a wait.
A function or builtin stays inside the shell process, so it pays only the interpreter's own overhead, which is the 0.4 to 1.5 us band measured here.
Constructs that POSIX defines as running in a subshell environment (command substitution, a parenthesized list, an asynchronous list, every stage of a multi-command pipeline) pay a fork even when the body is a builtin, and they pay the exec as well when the body is an external utility unless the shell execs the last simple command in place.
Data leaves a process through a pipe only by `write(2)` and enters the next one by `read(2)`, so the cost per byte is a system call per chunk divided by the chunk size, which is why 1-byte writes ran at 2.9 MB/s and 64 KiB writes at about 800 MB/s in the lab.
Whatever the path, the parent must reap the child with `wait`, so the total is the sum over every box the script's control flow touches, multiplied by trip counts.

## How it works

### The cost model

The model has five terms and one rule.

```text
T  ~  n_op   * c_op       builtin, function, expansion, arithmetic step
    + n_fork * c_fork     every process created: fork or vfork, plus exit and wait
    + n_exec * c_exec     every execve of an external program (image load, dynamic linking)
    + n_io   * c_call     every read or write system call on a pipe or file
    + n_byte * c_byte     bytes copied through the kernel
```

The rule is that `c_fork`, `c_exec`, and `c_call` are each larger than `c_op` by two to four orders of magnitude, so the first thing to count is `n_fork` and `n_exec`, and only after those are zero or bounded does `n_op` matter.
The reference-host values are in `## Numbers and limits`; they are a measurement of one macOS machine, not a constant of nature, and the Linux cost structure differs in the specific ways named below.

### Command lookup: the part that happens before any process exists

POSIX defines the order for a command name with no slash (POSIX.1-2024 XCU 2.9.1.4).
A special built-in is found first, then a function, then an intrinsic utility, and otherwise the shell searches `PATH`.
When a utility is found by that search and is also implemented as a built-in associated with the directory found, the built-in runs.
The same section lets the shell remember the location: "an implementation may remember its location and need not search for the utility again unless the PATH variable has been the subject of an assignment".
That permission is the command hash table, and it is a cost-model fact because the first search stats each `PATH` directory in turn, while a hashed command skips straight to `execve`.

Implementations differ in where the work sits.
dash's `find_command` calls `stat64` on each candidate `PATH` entry until one is executable and records the entry index in its command table; `shellexec` then skips directly to that index and calls `execve` through `tryexec` (dash git, `src/exec.c`, `find_command` and `shellexec`, fetched 2026-11-28).
bash does the search and hashing in the parent, before it forks: `execute_disk_command` calls `search_for_command (pathname, CMDSRCH_HASH|...)`, and the comment above that function says "the filename hashing stuff has to take place up here, in the parent" (bash-5.3 `execute_cmd.c`, `execute_disk_command`).
Doing it in the parent is what makes the result persist across iterations, so the search cost is paid once per name per `PATH` value, not once per call.
A failed lookup is the expensive case: nothing is cached, and bash additionally looks for a shell function named `command_not_found_handle` (`NOTFOUND_HOOK` in `execute_cmd.c`), which is a user function and so can fork again.

### An external command: fork, exec, wait

bash creates every child with `fork()` in `make_child` (bash-5.3 `jobs.c`, `make_child`); the call sits in a loop `while ((pid = fork ()) < 0 && errno == EAGAIN && forksleep < FORKSLEEP_MAX)` that sleeps 1, 2, 4, 8 seconds and retries before giving up (`FORKSLEEP_MAX` is 16 in `jobs.h`).
A grep of the bash 5.3 tree for `vfork` and `posix_spawn` finds neither, so bash pays the full `fork` cost on every external command.
dash does the opposite: `vforkexec` in `src/jobs.c` calls `vfork()` for every external command that is not exec'd in place, sets a `vforked` flag so the child does not disturb the parent's shell state, and the child calls `shellexec` immediately (dash git, `src/jobs.c`, `vforkexec`; `src/eval.c`, `evalcommand`).

What the kernel does differs by call, and that is the whole reason `vfork` and `posix_spawn` exist.
On Linux, `fork(2)` is implemented with copy-on-write pages, so "the only penalty that it incurs is the time and memory required to duplicate the parent's page tables, and to create a unique task structure for the child" (fork(2) NOTES).
In the kernel source this is `copy_mm`: with `CLONE_VM` it takes a reference on the existing `mm_struct`, otherwise it calls `dup_mm`, which calls `dup_mmap` (Linux `kernel/fork.c`, `copy_mm`, `dup_mm`, fetched 2026-11-28).
`vfork(2)` is "a special case of clone(2)" that creates a process "without copying the page tables of the parent process" and suspends the calling thread "until the child terminates ... or makes a call to execve(2)"; the child "shares all memory with its parent, including the stack" (vfork(2), Linux description).
In the kernel that suspension is `CLONE_VFORK`, which sets `vfork_done` and calls `wait_for_vfork_done` (`kernel/fork.c`, `kernel_clone`).
glibc's `posix_spawn` uses `clone(2)` with `CLONE_VM` and `CLONE_VFORK` since glibc 2.24 (posix_spawn(3) VERSIONS), so it gets the vfork cost profile without the vfork hazards.
The consequence for a shell is size dependence: a parent with a large resident set pays more per `fork` on Linux.
Baumann et al. measured exactly this on Ubuntu 16.04.3: fork plus exec time grows with the parent's size, while "posix_spawn() takes the same time (around 0.5 ms) regardless of the parent's size or memory layout" (HotOS 2019, Figure 1 and surrounding text).

macOS differs, and the lab measures the difference instead of assuming it: with 256 MiB of touched ballast in the parent, `fork` took 733.5 us against 679.9 us with none (1.08x), and `posix_spawn` 1678.4 us against 1508.2 us, so on this host neither call followed resident size.
Taken instead as the fastest single creation, which load cannot inflate, `fork` from a parent with 1024 MiB touched cost between 0.6x and 3.5x of `fork` with 64 MiB across several runs on 2026-12-06, nowhere near the 16x a proportional cost would give; the spread itself comes from the two kinds of core in Apple silicon, because the same bare `fork` measured 0.5 ms as its fastest creation in one run and 1.8 ms an hour later, so a ratio between two runs can be off by that factor even when every sample is uncontended.
The lab's Darwin arm therefore asserts only that 1024 MiB costs less than six times 64 MiB, and both arms allow `posix_spawn` a factor of four before calling it size-dependent.
On Linux the same harness, run once by hand in the shell matrix's Debian container (Linux 7.2.12 under OrbStack, arm64, gcc 14.2.0, 2026-11-28), showed the growth plainly: `fork` took 78.1 us with no ballast and 2553.8 us with 256 MiB touched (about 33x), while `posix_spawn` stayed within noise (168.6 to 231.9 us without ballast, 179.2 to 395.4 us with it, over three runs); the lab's Linux arm asserts at least 1.5x for `fork`, comparing the fastest single creation of each kind over three runs of 50.

Then comes `execve(2)`.
For a dynamically linked ELF program "the interpreter named in the PT_INTERP segment is used to load the needed shared objects" (execve(2)), so a tiny `/bin/true` still pays image mapping and dynamic linking.
For a script it is worse: the kernel runs the `#!` interpreter with the script path as an argument (execve(2), "Interpreter scripts"), so a shell script called from a shell loop is a fork, an exec of the interpreter, the interpreter's own startup, and a parse of the script, before the first useful command.
On the reference host the C harness measured `fork` alone at 667.3 us and `fork` plus `execve` of the harness itself (a small native binary) at 2495.2 us in the same run, so the exec half is about 1.8 ms, larger than the fork half.

The shell then waits.
`make_child` blocks `SIGCHLD`, `SIGINT`, and `SIGTERM` around the fork and registers the child in the job table, and `wait_for` reaps it (bash-5.3 `jobs.c`, `make_child`, `wait_for`).
Before forking, `execute_disk_command` calls `maybe_make_export_env`, which, when `array_needs_making` is set, flushes and rebuilds the whole exported environment array from the variable table (`variables.c`, `maybe_make_export_env`).
That rebuild is O(variables + functions), so a script that exports hundreds of variables, or defines thousands of functions that bash exports, makes every changed-environment `fork` slower, and `execve` then copies the whole block into the new image (see [[Program-Startup-argv-envp-and-ARG_MAX]]).

### Fork without exec: subshell, command substitution, pipeline stage, background job

POSIX requires these to run in a subshell environment (POSIX.1-2024 XCU 2.13).
The text says command substitution, commands grouped with parentheses, and asynchronous AND-OR lists "shall be executed in a subshell environment".
It adds that each command of a multi-command pipeline is in a subshell environment, and that "as an extension, however, any or all commands in a pipeline may be executed in the current environment".
A subshell environment is a duplicate of the shell environment (variables, functions, traps reset to default, open files), and the only portable way to build a duplicate is `fork`; changes in it never reach the parent, which is also what makes the isolation a feature.
Command substitution adds a pipe: the shell expands `$(commands)` "by executing commands in a subshell environment ... and replacing the command substitution ... with the standard output of the command(s)" and strips trailing newlines (POSIX.1-2024 XCU 2.6.3).
bash's `command_substitute` calls `pipe(fildes)`, then `make_child` with `FORK_NOTERM|FORK_COMSUB`, and the parent reads the pipe to EOF (bash-5.3 `subst.c`, `command_substitute`); dash's `evalbackcmd` calls `sh_pipe`, then `forkshell(jp, n, FORK_NOJOB)`, and the child runs `evaltreenr(n, EV_EXIT)` (dash `src/eval.c`, `evalbackcmd`).
The cost of `x=$(:)` is therefore a pipe, a fork, a child that exits at once, a read, and a wait, with no exec: 833.7 us in the lab against 4.2 us for the bare builtin loop (bash 5.3, macOS).

Pipelines are the same fork per stage plus the data path.
`: | :` is two forks and a pipe, so it costs more than one subshell (1262.1 us against 972.5 us for `( : )` in the lab), and POSIX only requires the shell to wait for the last stage (XCU 2.9.2).
The extension clause in XCU 2.13 is where the shells split: the last stage may run in the current shell and then costs no fork.
Native zsh and ksh93 do it (`echo x | read -r v; echo "${v-unset}"` prints `x` in zsh 5.9.2, ksh93u+m 1.0.10, and macOS ksh93u+ 2012), bash does only with `shopt -s lastpipe` and job control off (the check in `execute_cmd.c` is `lastpipe_opt && job_control == 0 && asynchronous == 0 && pipe_out == NO_PIPE && prev >= 0`), and dash, `zsh --emulate sh`, mksh, posh, yash, and BusyBox ash do not (all print `unset`, measured in the shell matrix on 2026-11-28).
That is a semantic difference as well as a cost difference, so never rely on it for speed.

### Exec in place: the optimization that decides whether a subshell costs one fork or two

A subshell that forks and then forks again to run its last command wastes a process.
Shells avoid it by exec'ing the last simple command in the forked child itself, and the rule for when they may is where the implementations differ.
dash passes an `EV_EXIT` flag down the evaluation: in `evalcommand`, `if (!(flags & EV_EXIT) || have_traps())` it calls `vforkexec`, otherwise it calls `shellexec` directly and never returns, so a subshell's last command, a command-substitution body, and a pipeline stage all exec in place unless a trap is set (dash `src/eval.c`, `evalcommand`, `evalpipe`, `evalbackcmd`).
dash goes one step further for a subshell that is itself in an exec-in-place position: `evalsubshell` skips the fork entirely when `!backgnd && flags & EV_EXIT && !have_traps()`, so `( ( cmd ) )` costs no more than `( cmd )`.
`evalpipe` also calls `prehash` on each stage in the parent before forking, the dash counterpart of bash hashing in the parent.
bash computes the same thing with `CMD_NO_FORK` and `should_optimize_fork`, which requires a simple command, no `EXIT`, `ERR`, or (inside a function) `RETURN` trap, no other trapped signal, no redirections unless in a subshell, and neither `time` nor `!` on the command (bash-5.3 `builtins/evalstring.c`, `should_optimize_fork`, `should_suppress_fork`).
For `( cmd )` it sets the flag directly in `execute_in_subshell` (`execute_cmd.c`, "This means things like ( sleep 10 ) will only cause one fork").
For `bash -c` strings and command substitution it extends the optimization from bash 5.1.
The 5.1 NEWS entry reads "Bash attempts to optimize the number of times it forks when executing commands in subshells and from `bash -c'" (bash-5.3 `NEWS`, bash-5.1 section, "1. New Features in Bash", item b).

The lab turns this into a per-construct probe: a stub script records `$PPID`, and the probe compares it with `$$` of the shell under test.
If they match, the external command is a direct child (one fork); if not, another process sits between them (two forks).
Measured by hand on 2026-11-28 with the final probe: bash 3.2.57 `x=$(tick)` is nested and bash 5.3.15 is direct, which is the 5.1 change visible from the outside; a `{ tick; }` group as a pipeline stage is nested in both bash versions and direct in dash and zsh.
A trailing `:` forces nesting in a shell that forks the subshell, because the subshell must survive to run it, so `( tick; : )` and `x=$(tick; :)` were nested in bash, dash, zsh, mksh, posh, yash, and BusyBox ash.
ksh93 is the exception: its virtual subshell is not a process, so the shell itself forks `tick` and both constructs were direct in ksh93u+m 1.0.10 and in macOS ksh93u+ 2012 (measured in the shell matrix and on the host, 2026-11-28); the lab asserts that per family.
For the same reason a trap set inside the subshell, `( trap : EXIT; tick )` or `x=$(trap : EXIT; tick)`, forces nesting, because the exit trap must run after `tick` returns; it was measured nested in bash 3.2.57, bash 5.3.15, dash, zsh 5.9.2, ksh93u+m 1.0.10, mksh, posh, yash, and BusyBox ash (the last five in the shell matrix containers on 2026-11-28).
macOS ksh93u+ 2012 is the exception again: it keeps even the trapping subshell virtual, runs the trap in the shell process, and forks `tick` itself, so both constructs are direct there (measured on the host, 2026-12-06), and the lab asserts that for ksh93 versions other than u+m.

### Pipes: the cost per byte is really a cost per call

A pipe is a kernel buffer.
Linux's capacity is 16 pages, 65,536 bytes with 4 KiB pages, adjustable with `F_SETPIPE_SZ` up to `/proc/sys/fs/pipe-max-size` (pipe(7); the kernel default for that limit is `pipe_max_size = 1048576`, Linux `fs/pipe.c`), and writes below `PIPE_BUF` (4096 on Linux) are atomic (pipe(7); the exact boundary is in [[PIPE_BUF-and-Write-Atomicity]]).
In `anon_pipe_write` (named `pipe_write` in older kernels) the kernel merges a new small write into the last buffer page if there is room ("That naturally merges small writes", Linux `fs/pipe.c` master, fetched 2026-11-28), so tiny writes do not each consume a page, but each is still a system call.
The producer pays one `write` per chunk and the consumer one `read` per chunk, so throughput is `chunk / (call_cost + chunk * byte_cost)`.
The lab measured it directly with a C writer and reader on this host: 1-byte writes (262,144 calls) ran at 2.9 MB/s, 4096-byte writes (64 calls) at 712.3 MB/s, and 65,536-byte writes (4 calls) at 806.6 MB/s.

The shell side of the same fact is how builtins read.
bash's `read` on a pipe sets `unbuffered_read = 1` and then calls `zread (fd, &c, 1)`, one `read(2)` per byte, because it must not consume bytes past the newline from a descriptor it cannot seek back on (bash-5.3 `builtins/read.def`, `read_builtin`).
That is the mechanism behind the `while read` slowdown that [[while-read-Loops-versus-Single-Pass-Tools]] quantifies; here it is just the pipe cost model applied to a builtin.

### Where the time goes, and how to count it

The fork and exec counts are directly observable, and counting them is cheaper and more stable than timing.
`strace -c -f` "counts time, calls, and errors for each system call", and with `-f` keeps "aggregate totals for all traced processes" (strace(1)), so the number of `execve` calls is the exec count.
bcc's `execsnoop` traces `execve()` and shows "the process/command name (COMM), the PID, the return value of the exec(), and the filename with arguments" for every new program (bcc `execsnoop_example.txt`); it does not list a `fork` without an exec, which is the subshell and `$(builtin)` case, so pair it with `strace -f -e trace=fork,vfork,clone`.
POSIX gives a portable aggregate: the `times` special built-in writes the accumulated user and system times for the shell and for its children (POSIX.1-2024 XCU 2.15, `times`), and a system-time-dominated `times` line is the signature of a fork-bound script.
Wall-clock measurement discipline belongs to [[Measuring-with-hyperfine]]; this note supplies what to predict.

## Numbers and limits

Measured values come from one run of the lab (`LAB_SHELL=bash bats --tap`) on an Apple M3 Pro, 12 cores, Darwin 27.3.0 arm64, bash 5.3.15, on 2026-11-28.
Individual runs vary by roughly 10 to 20 percent between tests in the same run, so read the ratios, not the digits.
The only Linux numbers are the parent-size `fork` row and the ksh93 row, each from one hand run in the shell matrix's Debian container on 2026-11-28.

| Quantity | Value | Source |
| --- | --- | --- |
| Empty `while` loop iteration (counter and test) | 3.85 us | lab, `loop empty 2000` |
| Loop iteration running the builtin `:` | 4.22 us (about 0.4 us net of the empty loop) | lab, `loop builtin 2000` |
| Loop iteration calling a shell function | 5.29 us | lab, `loop function 2000` |
| `( : )` subshell, fork without exec | 972.5 us | lab, `loop subshell 300` |
| `x=$(:)` command substitution of a builtin | 833.7 us | lab, `loop comsub-builtin 300` |
| Two-stage pipeline of builtins (`:` into `:`) | 1262.1 us | lab, `loop pipeline 300` |
| External native `nop` (fork, exec, wait) from the shell | 2431.9 us in one test, 2367 to 2828 us across tests | lab, `loop external 200` |
| `x=$("$h" nop)` command substitution of an external | 2777.1 us | lab, `loop comsub-external 200` |
| C `fork` plus `_exit` plus `waitpid` | 667.3 us | lab, `spawn fork 100 0` |
| C `fork` plus `execv` of the harness | 2495.2 us (2317.5 and 2272.1 in other tests) | lab, `spawn forkexec` |
| C `vfork` plus `execv` | 2424.8 us (n=20) | lab, `spawn vforkexec 20 0` |
| C `posix_spawn` | 1605.4 us (n=20), 1508.2 us (n=50) | lab, `spawn spawn` |
| `fork` with 256 MiB touched in the parent | 733.5 us vs 679.9 us with none (1.08x) on macOS as 50-creation averages, and 0.6x to 3.5x for 1024 MiB against 64 MiB as fastest creations; 2553.8 us vs 78.1 us (about 33x) on Linux | lab, `spawn fork 50 256`; Linux from the Debian container, Linux 7.2.12 arm64 |
| ksh93 `( : )` and `x=$(:)` per iteration | 5.53 us and 6.18 us in ksh93u+m 1.0.10 (Linux); 28.1 us and 29.7 us in macOS ksh93u+ 2012 | lab `loop subshell 300` and `loop comsub-builtin 300`, one hand run each |
| Pipe, 1-byte writes, 256 KiB total | 262144 writes, 2.9 MB/s | lab, `pipe 1 262144` |
| Pipe, 4096-byte writes | 64 writes, 712.3 MB/s | lab, `pipe 4096 262144` |
| Pipe, 65536-byte writes | 4 writes, 806.6 MB/s | lab, `pipe 65536 262144` |
| Linux pipe capacity | 65,536 bytes (16 pages) since Linux 2.6.11 | pipe(7) |
| Linux `PIPE_BUF` | 4096 bytes; POSIX minimum 512 | pipe(7) |
| Linux `pipe-max-size` default | 1,048,576 bytes | Linux `fs/pipe.c`, `pipe_max_size`, fetched 2026-11-28 |
| macOS pipe buffer | starts at 16 KiB, grows to 64 KiB | measured in the shell matrix, 2026-10 |
| `getconf PIPE_BUF /` | 512 on macOS, 4096 on Linux | measured in the shell matrix, 2026-10 |
| `posix_spawn` on Linux, parent-size independent | about 0.5 ms | Baumann et al., HotOS 2019, Ubuntu 16.04.3, i7-6850K at 3.6 GHz |
| bash fork retry on `EAGAIN` | sleeps 1, 2, 4, 8 s then fails | bash-5.3 `jobs.c` and `jobs.h`, `FORKSLEEP_MAX` 16 |

Three ratios fall out of the table, and they are the working form of the model on this host.
An external command costs about 640 builtin loop iterations (2689.0 us over 4.22 us in the first test) and roughly 6000 to 7000 builtin operations net of loop overhead (2.4 to 2.8 ms over the 0.4 us difference between the builtin and empty loops).
Fork alone is roughly a quarter of fork plus exec, so removing an exec saves more than removing a fork, and a fork with no exec (`$(:)`, `( : )`) is still about 200 builtin iterations.
One fork plus exec (2495.2 us) is the time the lab's pipe moved about 2 MB of data in large chunks (806.6 MB/s), so spawning a process to handle a few bytes is a bad trade at any size.

## Portability

Every cell marked "measured" was run by hand on 2026-11-28 with `cost_probe.sh where CONSTRUCT` and the `read` one-liner below: bash 3.2, bash 5.3, zsh, and dash on macOS arm64, and ksh93, mksh, posh, yash, and BusyBox ash in the shell matrix's Debian 13 and Alpine 3.22 containers (where bash 5.2, dash, and zsh gave the same answers as on the host); the lab asserts every cell.
`tick` is a stub script that records `$PPID`; "direct" means that parent is the shell under test (one fork), "nested" means a second process sits between them (two forks).
The last column runs `echo x | read -r v; echo "${v-unset}"`.
The dash source cited in this note is git master as fetched on 2026-11-28, which may differ from the Homebrew 0.5.13.5 binary measured here.

| Shell | `( tick )` | `x=$(tick)` | `{ tick; }` as a pipeline stage | last stage in the current shell |
| --- | --- | --- | --- | --- |
| POSIX sh (spec) | unspecified | unspecified, runs in a subshell environment (XCU 2.6.3, 2.13) | unspecified | allowed as an extension (XCU 2.13) |
| macOS bash 3.2.57 | direct (measured) | nested (measured) | nested (measured) | no (measured); `shopt -s lastpipe` is "invalid shell option name" (measured) |
| bash 5.3.15 | direct (measured) | direct (measured) | nested (measured) | no (measured); with `shopt -s lastpipe` prints `x` (measured) |
| zsh 5.9.2 native | direct (measured) | direct (measured) | direct (measured) | yes (measured) |
| zsh 5.9.2 `--emulate sh` | direct (measured) | direct (measured) | direct (measured) | no (measured) |
| dash 0.5.13.5 (Homebrew) | direct (measured) | direct (measured) | direct (measured) | no (measured) |
| ksh93u+m 1.0.10 (Debian) | direct (measured) | direct (measured) | direct (measured; also in macOS ksh93u+ 2012) | yes (measured; also in macOS ksh93u+ 2012) |
| mksh R59 (Debian 2025/04/26, Alpine 2020/10/31) | direct (measured) | direct (measured) | nested (measured) | no (measured) |
| yash 2.58.1 (Alpine) | direct (measured) | direct (measured) | direct (measured) | no (measured) |
| posh 0.14.1 (Debian) | direct (measured) | direct (measured) | nested (measured) | no (measured) |
| BusyBox ash 1.37.0 | direct (measured) | direct (measured) | direct (measured) | no (measured) |

One more shell-specific cost is a documented divergence, not a guess: ksh93 runs `( : )` and `x=$(:)` without forking, and the lab asserts that arm as under 150 us per iteration; measured once by hand, they cost 5.53 us and 6.18 us in ksh93u+m 1.0.10 on Linux against 239.1 us for an external command in the same shell, and 28.1 us and 29.7 us in macOS ksh93u+ 2012.
The shell matrix has already measured that Alpine's mksh R59 (2020/10/31) has a `cat` builtin where Debian's mksh runs `/usr/bin/cat`, so a "pipeline of `cat`" is a fork with no exec there.
bash 5.3 skips the fork for `$(<file)`: `command_substitute` calls `can_optimize_cat_file` and, when the substitution is a lone input redirection with no command word, reads the file in the shell (bash-5.3 `subst.c` and `builtins/evalstring.c`).
`$(<file)` is not POSIX: measured in the shell matrix on 2026-11-28, ksh93u+m, mksh, and zsh also expand it to the file's contents, while dash, posh, yash, and BusyBox ash run an empty command with an input redirection and expand it to the empty string; whether those other shells also skip the fork was not measured.

Utility cost varies by implementation as well: a dynamically linked GNU `true` pays dynamic linking on Linux, a static BusyBox applet does not, and BusyBox ash can be built to run some applets without a fork or exec.
In BusyBox 1.37.0 sources, `FEATURE_SH_NOFORK` together with `FEATURE_SH_STANDALONE` lets ash call an applet's `_main` directly, with no fork, for applets marked `APPLET_NOFORK` (for example `readlink`, `realpath`, `basename`, `dirname`, and `nproc`), and `FEATURE_SH_STANDALONE` alone lets it run `APPLET_NOEXEC` applets (for example `cut` and `head`) in a forked child without an exec; both options default to `n`, and builtins are "always NOFORK" (BusyBox 1.37.0 `shell/Config.src`, `shell/ash.c` `evalcommand` and `tryexec`, `docs/nofork_noexec.txt`).
In Alpine's BusyBox 1.37.0 ash `cut`, `head`, `readlink`, and `realpath` each ran in a new process (their `/proc/self` pid differed from `$$`, measured in the shell matrix on 2026-11-28), so that build does not run those two applets in place (it lacks `FEATURE_SH_STANDALONE` or `FEATURE_SH_NOFORK`), and no number here depends on the option.
uutils coreutils, GNU coreutils, BSD, and macOS utilities were not benchmarked against one another; the lab spawns its own native `nop` so the exec cost is the same on every host.

## Worked example

The lab is at [lab](../labs/16-shell-cost-model/), with a C harness, a probe script, and a bats file that asserts the ratios and the per-shell fork positions under `LAB_SHELL`.

Simplified excerpt of `cost_probe.sh`, the `where` mode, which classifies a construct by whether the external command is a direct child of the shell under test:

```sh
cat >"$dir/tick" <<'STUB'
#!/bin/sh
echo "$PPID" >>"$OUT"
STUB
chmod +x "$dir/tick"
OUT=$dir/out
export OUT
PATH=$dir:$PATH
case $1 in
  plain) eval 'tick' ;;
  subshell-last) eval '( tick )' ;;
  subshell-two) eval '( tick; : )' ;;
  comsub-last) eval 'x=$(tick)' ;;
  comsub-two) eval 'x=$(tick; :)' ;;
  pipeline-stage) eval 'tick | cat' ;;
  group-stage) eval '{ tick; } | cat' ;;
esac
parent=$(tail -n 1 "$OUT")
if [ "$parent" = "$$" ]; then echo direct; else echo nested; fi
```

Simplified excerpt of the `loop` mode, which times N iterations of one kind with the harness clock (`now` prints monotonic microseconds modulo 10^9 so 32-bit shell arithmetic is safe):

```sh
t0=$("$h" now)
while [ "$i" -lt "$n" ]; do
  "$h" nop          # kind=external; the builtin kind runs ':' here
  i=$((i + 1))
done
t1=$("$h" now)
total=$(((t1 - t0 + 1000000000) % 1000000000))
```

Simplified excerpt of the test that ties the model to the measurement:

```bash
@test "an external command costs at least 20 times a builtin in a loop" {
  build_harness
  m=$(measure loop:builtin:2000:4 loop:external:50)
  read -r builtin external <<<"$m"
  at_least "$external" 20 "$builtin"
}
```

`measure` runs each loop in three interleaved rounds and keeps the fastest per-iteration time of each, because load only ever adds time and interleaving makes both sides meet the same load; the short in-process loops take four samples a round (`:4`), because Apple silicon and the matrix's virtual machine run on two kinds of core, and one sample can run three times slower than the next.
Every timed shell-level ratio compares processes with in-process work, where the true ratio is in the hundreds and the asserted one is 10 or 20, and the loop counts (2000 builtins, 50 externals, 60 subshells) keep each test inside the 60-second bound on a heavily loaded host.
Ratios between two process-creating constructs are not timed at all, because on a contended host every process creation also waits for a CPU and the same absolute delay on both sides squeezes the ratio toward 1 (at a host load average above 300 the Alpine bash 5.2 row measured an external at 537 us against 450 us for `( : )`, 1.19x, as the best of five 200- and 300-iteration averages).
Instead, test 7 counts that `x=$(cmd)` in a loop runs `cmd` in one process per iteration, a direct child of the shell, and the model check (test 8) counts that a loop of N external commands creates exactly N direct children, so its cost is N times the fork-plus-exec unit that the C harness times.
The C-only ratios use the fastest single creation, which needs no clock process and which some creation reaches without interference however busy the machine is: "exec is the expensive half" (test 9) has the harness alternate `fork` and `fork` plus `exec` in one process (`race`) and compares the fastest of 150 each, so both modes sample the same moments and the same kind of core, and the parent-size test (test 11) compares `min_op_us` over three interleaved runs of 50 creations.
Two load-proof alternatives failed in the matrix and are not used: CPU time from `getrusage`, because in the matrix's virtual machine the time a vCPU is descheduled is charged to whatever task was running (the same 50-iteration loop of external commands under zsh measured 207 ms of CPU time in one round and 48 ms in another), and the fastest of many short samples less the cost of the clock reads, because each clock read is itself a process creation whose variance under load (20 to 60 ms on the host at a load average near 300) is larger than a short sample.

Run it under any shell in the matrix with `LAB_SHELL=dash bats --tap 19-Shell-and-Unix-Engineering/labs/16-shell-cost-model/cost_model.bats`.
Captured output from a full run under bash 5.3.15 on the macOS host on 2026-12-06, while the host ran at a load average above 100, which is why an external command took 11.1 to 14.3 ms instead of the 2.4 ms in the table above; the per-round `kind=` and `mode=` lines are left out, and the `# min` and `# race=` lines are the values each test compared:

```text
1..17
ok 1 harness: nop exits 0, now prints a bounded integer, an unknown mode is rejected
ok 2 probe: an unknown mode, kind, or construct is rejected
# min loop:builtin:2000:4 us=4.98
# min loop:external:50 us=11095.18
ok 3 an external command costs at least 20 times a builtin in a loop
# min loop:builtin:2000:4 us=4.82
# min loop:function:2000:4 us=8.57
# min loop:external:50 us=14276.88
ok 4 a shell function call is cheap: it stays within 30 builtins and far below an external
# min loop:builtin:2000:4 us=5.21
# min loop:subshell:60 us=8375.75
# min loop:comsub-builtin:60 us=8899.82
ok 5 fork without exec: subshell and command substitution of a builtin cost a fork (virtual in ksh93)
# min loop:builtin:2000:4 us=4.73
# min loop:pipeline:60 us=24380.23
ok 6 a two-stage pipeline of builtins costs at least 10 builtins: every stage is a process
# kind=comsub-external n=20 processes=20 direct=20
ok 7 command substitution of an external command costs one external, not two: one process runs it, a direct child
# kind=external n=20 processes=20 direct=20
ok 8 model check: a loop of N external commands is N fork-plus-execs of direct children, the unit tests 9 to 11 time in C
# race=fork,forkexec n=50 min_a_us=871 min_b_us=3067
# race=fork,forkexec n=50 min_a_us=632 min_b_us=3211
# race=fork,forkexec n=50 min_a_us=693 min_b_us=3320
ok 9 exec is the expensive half: fork+exec costs at least 1.5 times fork alone
ok 10 every process-creation primitive runs: fork, fork+exec, vfork+exec, posix_spawn
# min min:fork:50:64 us=1105
# min min:fork:50:1024 us=857
# min min:spawn:50:64 us=2223
# min min:spawn:50:1024 us=2207
ok 11 parent size: fork cost tracks resident memory on Linux, not proportionally on macOS; posix_spawn stays flat
# chunk=4096 total=262144 writes=64 us=29677 mb_per_s=8.8
# chunk=1 total=262144 writes=262144 us=417322 mb_per_s=0.6
# chunk=65536 total=262144 writes=4 us=621 mb_per_s=422.1
# chunk=1 total=262144 writes=262144 us=151962 mb_per_s=1.7
# chunk=65536 total=262144 writes=4 us=21133 mb_per_s=12.4
# chunk=1 total=262144 writes=262144 us=292022 mb_per_s=0.9
# chunk=65536 total=262144 writes=4 us=1141 mb_per_s=229.7
ok 12 pipe crossings: the cost is per write call first and per byte second
ok 13 where the forks sit: a plain command, a pipeline stage, a two-command subshell, and a subshell with its own EXIT trap
ok 14 where the forks sit: the last command of a subshell is exec'd in place
ok 15 where the forks sit: command substitution of one external (bash 5.1 added the optimization)
ok 16 where the forks sit: a brace group as a pipeline stage
ok 17 the last pipeline stage runs in the current shell only in native zsh and ksh93 (bash with lastpipe)
```

After this capture the lab gained three things, each run once on its own under bash 5.3 and passing: an `empty`-loop baseline assertion in test 4, the `subshell-trap` and `comsub-trap` assertions in test 13, and a seventeenth test for the last pipeline stage.

Reading it with the model: a loop of 1,000,000 iterations that runs one external command each takes about 2,500 seconds on this host, 42 minutes, while the same loop with a builtin takes about 4 seconds.

## Pitfalls

> [!warning] An external command inside a loop that runs once per record
> Trigger: `for f in *.log; do base=$(basename "$f"); ...; done`, or `echo "$line" | cut -d, -f2` per line of input.
> Symptom: run time scales with record count at about the cost of a fork plus exec per external command, 2.4 ms each on the reference host, so a million lines take over 40 minutes per command; the CPU shows mostly system time (`times`) and `strace -c -f` shows one `execve` per iteration.
> Fix: replace the call with a builtin expansion (`${f##*/}`), or move the loop into one process (`awk`, `sed`, `cut` over the whole file); see [[Fork-Avoidance]] and [[while-read-Loops-versus-Single-Pass-Tools]].

> [!warning] Command substitution of a builtin
> Trigger: `x=$(printf '%s' "$y")` or `n=$(echo $((a + b)))` inside a loop.
> Symptom: the lab measured `x=$(:)` at 833.7 us against 4.2 us for the bare builtin, because the substitution is a pipe, a fork, a child, a read, and a wait even though no program is executed.
> Fix: assign without a substitution (`x=$y`, arithmetic expansion directly), or use a shell's own formatted assignment where it has one (bash `printf -v`); it is a bash extension, so do not use it in `#!/bin/sh` scripts.

> [!warning] A trap set inside a subshell doubles its forks
> Trigger: `( trap cleanup EXIT; some_command )` or `x=$(trap cleanup EXIT; some_command)`, used as a hot-path idiom for scoped cleanup.
> Symptom: the exec-in-place optimization is off because the subshell must survive the command to run the trap (bash `should_optimize_fork` requires no `EXIT` or `ERR` trap and `any_signals_trapped () < 0`; dash `evalcommand` checks `have_traps()`), so the command became a grandchild in bash 3.2.57, bash 5.3.15, dash, and zsh 5.9.2 (measured by hand on 2026-11-28; the lab asserts `nested` for both constructs).
> A trap set in the parent does not cause this, because the subshell resets it: `trap : EXIT` before `( tick )` and before `x=$(tick)` stayed direct in bash 5.3.20, bash 5.2.37, dash, zsh, mksh, ksh93u+m, posh, yash, and BusyBox ash, and `( tick )` also in bash 3.2.57 (re-measured by hand on 2026-11-28 on the host and in the shell matrix containers, not asserted by the lab); only bash 3.2.57 was already nested for `x=$(tick)` regardless.
> Fix: put the cleanup in the parent, or accept the second fork in code that runs a handful of times; the size of the penalty is one fork per iteration, which the lab measures as 972.5 us for a fork-only subshell on the reference host.

> [!warning] Assuming the optimization exists in the shell you did not measure
> Trigger: reading that bash 5.1 and newer exec the last command of `$(...)` in place, and concluding it for `#!/bin/sh` on macOS.
> Symptom: macOS `/bin/bash` is 3.2.57, where `x=$(tick)` was nested (two forks) in the lab probe, so the same loop is slower there than on a current bash; a script benchmarked on Linux with a new bash is not benchmarked at all for the macOS runtime.
> Fix: benchmark on the interpreter that will run the script, and branch on `lab_shell_version` in tests, as this lab does for bash before and after 5.1.

> [!warning] Importing Linux fork-cost folklore onto macOS, or the reverse
> Trigger: "fork gets slower as the process grows" applied to a macOS host, or a macOS measurement used to argue Linux does not need `posix_spawn`.
> Symptom: Baumann et al. show Linux fork plus exec growing with parent size while `posix_spawn` stays near 0.5 ms; this lab, on macOS, measured a 1.08x change for 256 MiB, so a decision made from one platform's curve misleads on the other.
> Fix: measure the target kernel, and where the parent is large (a long-running daemon that shells out) prefer `posix_spawn` or a small helper process over `fork` from the big one, which is the situation [[Posix-Spawn-and-Vfork]] covers.

> [!warning] Benchmarking a builtin loop against an external with no empty-loop baseline
> Trigger: timing `:` against `/bin/true` and reporting the ratio.
> Symptom: the loop test and counter dominate the builtin side (3.85 us of 4.22 us here), so the ratio is 640 where the net-of-overhead ratio is roughly 6000 to 7000, and a different shell's slower loop changes the answer for reasons unrelated to process creation.
> Fix: subtract the empty-loop time, as the lab's `empty` kind allows, and compare per-iteration costs of the same loop form.

> [!warning] A fork that fails
> Trigger: a script that spawns without bound hits `RLIMIT_NPROC` or memory pressure, so `fork` returns `EAGAIN`.
> Symptom: bash prints `fork: retry` and sleeps 1, 2, 4, 8 seconds (up to `FORKSLEEP_MAX` of 16) before failing (`make_child` in `jobs.c`), so a run that "hangs" is a fork-starved script.
> Fix: bound concurrency (`xargs -P`, a job counter), keep process counts proportional to work, and treat a `fork: retry` line as a defect, not noise.

## Security and robustness

Process creation is a resource, so an unbounded fork rate is a denial of service against the machine, not just a slow script.
A loop that spawns one process per input line lets an attacker who controls the input length control the process count; bound it by batching (`xargs -n`, a single `awk`) and by a job limit, and see [[Resource-Limits-and-ulimit]] for what `RLIMIT_NPROC` counts.
The bash retry loop above turns a fork failure into a delay of up to 15 seconds of sleeping (1 + 2 + 4 + 8) per attempt, which can mask a runaway script as a hang.

Performance hacks that change process boundaries change semantics.
Running the last pipeline stage in the current shell (`lastpipe`, native zsh) changes which variables survive the pipeline, and a script written for one behavior silently misbehaves on the other; the lab shows the same one-liner printing `x` in zsh and `unset` in dash.
Exec-in-place changes what `$$`, traps, and `EXIT` handlers see, and `vfork` shares memory with the parent until exec, which is why `vfork(2)` says the child "must not return from the current function or call exit(3)" and may call only `_exit(3)` (vfork(2)); dash's `vforkexec` is safe only because the child goes straight to `shellexec`, so never copy that pattern into hand-written C without that discipline.

The command hash is a trust boundary.
POSIX lets the shell remember a found location until `PATH` is assigned and requires a new search only "if the remembered location fails" (XCU 2.9.1.4), so a binary newly placed earlier in `PATH` is not picked up, and whatever file now sits at the remembered path keeps being run, until `hash -r` or a `PATH` assignment; a `PATH` containing a relative entry or `.` makes every lookup stat the current directory and lets a planted file win.
Do not cache lookups in a variable to save the search cost unless the `PATH` is fixed and trusted.

Measurement itself needs care: the lab builds its native `nop` and uses `mktemp -d` under the test's temporary directory, and every loop is bounded by an iteration count, so a measurement cannot become a fork bomb.
If you adapt it, keep the iteration counts finite and never time an unbounded spawn.

## The principal's view

The decision is a process budget.
For any script with a loop whose trip count is not bounded by a small constant, write down the number of forks and execs per iteration, multiply by the trip count and by the measured per-process cost on the target host, and treat the result as the floor of the run time before any I/O.
If the budget is zero execs per iteration, the shell is fine, and you are tuning interpreter overhead at roughly 4 us per loop turn here, about 250,000 iterations per second.
If it is not zero, the choice is between removing the process (a builtin, a parameter expansion, one `awk` for the whole stream) and leaving the shell.

The break-even is derivable from this note's own numbers: one exec is about 2.4 ms and a trivial loop turn about 4 us, so a single `awk` for a whole file costs the same as roughly 600 loop turns, and the single process wins for any input larger than that, before counting that `awk` is faster per record than the shell.
That figure is derived from one host's measurement and should be recomputed on the target machine.
The trade-off is readability and portability: replacing three commands per line with one `awk` program is faster and often shorter, but it moves logic from the shell language into another one, and the next maintainer has to read both.

Use a different tool when the work is not process-bound.
If the profile shows one utility consuming the CPU, or the disk or network saturated, the fork count is irrelevant and [[IO-Bound-versus-CPU-Bound-Stages]] is the right lens.
If the logic needs real data structures, a long-lived process, or error handling that survives a 2 ms fork floor, the move is to Python or a compiled language; [[Shell-versus-Python-versus-Compiled-Benchmarks]] gives the numbers and [[When-to-Stop-Writing-Shell]] gives the rule.
For a daemon that shells out from a large process, prefer `posix_spawn` or a small helper over `fork`, and measure on Linux because the macOS result here did not show the size dependence.
Finally, enforce the budget mechanically: a CI check that counts `execve` calls with `strace -c -f` for a fixed workload catches the regression where someone adds one `basename` to a hot loop, which no reviewer reading the diff will see.

## Interview questions

> [!question] L5: Why is `x=$(echo hello)` slower than `x=hello`, and by roughly how much?
>
> > [!success]- Answer
> > The substitution runs in a subshell environment, so the shell makes a pipe, forks a child, runs the command, reads the pipe to EOF, and waits.
> > `echo` is a builtin, so there is no exec, but the fork, pipe, read, and wait remain.
> > On the reference host the equivalent `x=$(:)` cost 833.7 us per iteration against 4.2 us for a bare builtin loop, about 200 times.
> >
> > Follow-up: What changes if the command is an external program instead of a builtin?

> [!question] L5: Which costs more, a fork or an exec, and what does that imply for removing work?
>
> > [!success]- Answer
> > Measured on the reference host, `fork` plus `_exit` plus `waitpid` was 667.3 us and `fork` plus `execv` was 2495.2 us, so the exec half is larger.
> > Removing an external program from a loop therefore saves more than removing a fork-only construct, but both are thousands of builtin operations.
> > The ratio is platform specific, so confirm on the target.
> >
> > Follow-up: Why does exec cost more than fork even for a trivial program?

> [!question] L5: How do you count how many processes a script creates?
>
> > [!success]- Answer
> > Use `strace -c -f` and read the `execve` count, plus `-e trace=fork,vfork,clone` for forks without an exec, or bcc `execsnoop` for programs that were exec'd.
> > The POSIX `times` built-in gives the aggregate user and system CPU of the shell and its children, and a system-time-heavy line suggests a fork-bound script.
> > Counting is more stable than timing because it does not vary with load.
> >
> > Follow-up: Why does `execsnoop` miss `$(builtin)` and `( : )`?

> [!question] L6: Predict the output in bash 5.3, native zsh, and dash: `echo x | read -r v; echo "${v-unset}"`.
>
> > [!success]- Answer
> > bash prints `unset` unless `shopt -s lastpipe` is on and job control is off, in which case it prints `x`.
> > Native zsh prints `x`, because it runs the last pipeline stage in the current shell.
> > dash prints `unset` (and so does `zsh --emulate sh` in the measured run), because each stage is a subshell and the assignment dies with it.
> > POSIX allows both (XCU 2.13), which is why this is a portability trap and a cost difference at once.
> >
> > Follow-up: What does the shell save by running the last stage in place, and what semantic risk does it add?

> [!question] L6: Debug this script: it processes a 2,000,000-line CSV and takes over an hour.
> ```sh
> while IFS= read -r line; do
>   id=$(echo "$line" | cut -d, -f1)
>   name=$(echo "$line" | cut -d, -f2 | tr a-z A-Z)
>   printf '%s %s\n' "$id" "$name"
> done < data.csv
> ```
>
> > [!success]- Answer
> > Each line makes two command substitutions and a pipeline inside each, so seven forks (two for the substitutions, five pipeline stages) and three execs (`cut`, `cut`, `tr`); the `echo` stages are builtins and add forks but no execs.
> > At 2.4 ms per exec on the reference host that is more than 7 ms of exec time per line, so 2,000,000 lines cost about four hours of floor before reading costs; at the roughly 0.5 ms per spawn Baumann et al. report for Linux it is about an hour, which matches the symptom.
> > Replace the whole loop with one process: `awk -F, '{ print $1, toupper($2) }' data.csv`, which is one fork and one exec.
> > If it must stay shell, split with `IFS=, read -r id name rest` and uppercase with a parameter expansion where the shell has one, which removes every process.
> >
> > Follow-up: What is the time per line of the awk version, and what bounds it?

> [!question] L6: Why is `{ tick; } | cat` nested in bash but direct in dash?
>
> > [!success]- Answer
> > In dash `evalpipe` sets `flags |= EV_EXIT` and each forked stage runs `evaltreenr(lp->n, flags)`, and `evalcommand` execs in place when `EV_EXIT` is set and no trap is installed, so the last command of the group execs directly (observed: direct).
> > bash's optimization is `CMD_NO_FORK`, applied to a simple command or a subshell's last command, and `should_optimize_fork` requires `command->type == cm_simple`, so a brace group stage keeps the extra fork (observed: nested).
> > The lab shows nested for bash 3.2 and 5.3 and direct for dash, zsh, and zsh as sh; in the shell matrix mksh and posh are nested like bash, and ksh93, yash, and BusyBox ash are direct like dash.
> >
> > Follow-up: What would you change in the script so it costs one fork in both shells?

> [!question] L7: Explain why dash calls `vfork` and bash does not, and what each choice risks.
>
> > [!success]- Answer
> > dash's `vforkexec` calls `vfork()` and goes straight to `shellexec`, so the parent shares the address space only until exec, and the fork cost does not scale with the shell's size on Linux.
> > bash calls `fork()` in `make_child`, which keeps the child a full process copy so it can run arbitrary shell code before exec (functions, traps, redirections), at the cost of duplicating page tables on Linux.
> > The `vfork` risk is that the child shares memory and the parent is suspended until exec or exit (vfork(2)), so any code that runs in the child must not touch parent state, which is why dash keeps a `vforked` flag.
> > The `fork` risk is cost that scales with resident size on Linux (Baumann et al.), though not proportionally on macOS in the lab.
> >
> > Follow-up: Why does `posix_spawn` avoid the hazard while keeping the speed?

> [!question] L7: How do you decide whether to change a service that shells out with `fork` from a 6 GiB parent?
>
> > [!success]- Answer
> > Measure fork plus exec latency against parent size on the production kernel, because the macOS lab showed no proportional growth (0.6x to 3.5x for sixteen times the memory) but Linux copies page tables (fork(2), `copy_mm`), Baumann et al. show growth with size, and the lab's Linux run measured `fork` about 33 times slower with 256 MiB touched than with none.
> > Compare it with `posix_spawn`, which uses `CLONE_VM|CLONE_VFORK` in glibc 2.24 and later, and with a small pre-forked helper that does the spawning.
> > Decide on the tail latency and the memory-commit behavior, not the mean, and keep the old path behind a flag until the new one has run under load.
> >
> > Follow-up: What failure mode does a large parent add under memory overcommit limits?

> [!question] L7: Walk through the plan to cut a 40-minute nightly shell job to under 5 minutes.
>
> > [!success]- Answer
> > Count first: `strace -c -f` for execs and `times` for user versus system time, to confirm it is process-bound and find the loop.
> > Compute the budget (execs per iteration times trip count times 2.4 ms on a host like the reference one) and check it explains the 40 minutes before changing anything.
> > Remove processes in order of count: builtin expansions for per-item string work, one `awk` or `sed` for per-record work, `xargs -P` or `find -exec +` for fan-out.
> > Stop when execs per iteration reach zero, re-measure, and move the rest out of shell only if the remaining time is CPU in one utility or interpreter overhead.
> >
> > Follow-up: Which result would make you conclude the job is not process-bound?

## Related

Prerequisites: [[Processes-fork-exec-and-wait]], [[Pipes-and-FIFOs]]

Next: [[Measuring-with-hyperfine]]

See also: [[Fork-Avoidance]], [[while-read-Loops-versus-Single-Pass-Tools]], [[Big-Data-Pipelines]], [[LC_ALL-C-for-Speed]], [[IO-Bound-versus-CPU-Bound-Stages]], [[Shell-versus-Python-versus-Compiled-Benchmarks]], [[When-to-Stop-Writing-Shell]], [[Posix-Spawn-and-Vfork]], [[Command-Search-and-PATH]], [[Command-Substitution]], [[Subshells-and-the-Execution-Environment]], [[Pipelines-and-And-Or-Lists]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[PIPE_BUF-and-Write-Atomicity]]

## Further reading

- POSIX.1-2024 XCU chapter 2, 2.9.1.4 Command Search and Execution: the lookup order and the permission to remember a utility's location, which is the specification basis for the hash table.
- POSIX.1-2024 XCU 2.13 Shell Execution Environment: which constructs run in a subshell environment and the extension that lets a pipeline stage run in the current shell.
- POSIX.1-2024 XCU 2.6.3 Command Substitution and 2.9.2 Pipelines: the semantics each optimization must preserve.
- bash-5.3 `execute_cmd.c`, `jobs.c`, `subst.c`, `builtins/evalstring.c`, `builtins/read.def`, and `NEWS`: `make_child`, `execute_disk_command`, `command_substitute`, `should_optimize_fork`, the `$(<file)` path, the byte-at-a-time `read`, and the 5.1 fork-optimization entry.
- dash `src/eval.c`, `src/exec.c`, and `src/jobs.c`: `evalcommand` with `EV_EXIT`, `find_command`, `shellexec`, and `vforkexec`, the shortest readable implementation of exec in place.
- fork(2), vfork(2), clone(2), execve(2), posix_spawn(3), and pipe(7) from the Linux man-pages: the costs and hazards of each process-creation call and the pipe capacity and atomicity rules.
- Linux `kernel/fork.c` (`copy_mm`, `dup_mm`, `CLONE_VFORK`) and `fs/pipe.c` (`pipe_max_size`, write merging): where the page-table copy and the small-write merge actually happen.
- Baumann, Appavoo, Krieger, Roscoe, "A fork() in the road", HotOS 2019: measured fork plus exec cost against parent size, with `posix_spawn` flat near 0.5 ms.
- strace(1) and bcc `execsnoop`: the two tools that turn "count the execs" into a command.
