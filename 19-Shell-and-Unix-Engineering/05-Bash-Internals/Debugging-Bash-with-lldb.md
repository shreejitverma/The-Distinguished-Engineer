---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://lldb.llvm.org/use/map.html"
  - "https://lldb.llvm.org/use/tutorial.html"
  - "https://raw.githubusercontent.com/llvm/llvm-project/main/lldb/source/Target/TargetProperties.td"
  - "https://raw.githubusercontent.com/llvm/llvm-project/main/lldb/source/Plugins/Process/gdb-remote/ProcessGDBRemote.cpp"
  - "https://raw.githubusercontent.com/llvm/llvm-project/main/lldb/tools/debugserver/source/RNBRemote.cpp"
  - "https://raw.githubusercontent.com/llvm/llvm-project/main/lldb/source/Plugins/Process/gdb-remote/GDBRemoteCommunicationServerLLGS.cpp"
  - "https://sourceware.org/gdb/current/onlinedocs/gdb/Forks.html"
  - "https://man7.org/linux/man-pages/man1/strace.1.html"
  - "https://man7.org/linux/man-pages/man2/ptrace.2.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/LSM/Yama.rst"
  - "https://sources.debian.org/data/main/d/dash/0.5.12-12/src/show.c"
  - "https://sources.debian.org/data/main/d/dash/0.5.12-12/src/options.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/sh.h"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/configure.ac"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/main.c"
  - "https://api.github.com/repos/magicant/yash/contents/debug"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/main.c"
  - "https://raw.githubusercontent.com/llvm/llvm-project/main/lldb/tools/debugserver/source/MacOSX/arm64/DNBArchImplARM64.cpp"
---

# Debugging Bash with lldb

> [!summary] Claim
> Bash is one C program with exactly one `fork()` call site, so debugging it with lldb is mostly the discipline of knowing which process runs which construct, building a binary lldb can read, and putting breakpoints where the source already marks the decision points.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: every child bash creates (pipeline stage, `$(...)`, `( )`, `&`, process substitution, coprocess, external command) goes through `make_child`, which holds the only `fork()` call in the interactive build (bash-5.3 jobs.c, make_child), so the debuggee you attached to is rarely the process running the code you care about.
- Rule: build with `-g -O0 --without-bash-malloc`, break on `make_child`, `execute_simple_command` and `shell_execve`, read state from globals such as `the_printed_command_except_trap`, and hand the debugger the real pid of the process (`$BASHPID`, or a child's `$PPID`), never `$$`.
- Trap: `$$` does not change in a subshell (POSIX.1-2024 XCU 2.5.2), Apple's `debugserver` does not follow forks, and in an unattended session it blocks forever in `task_for_pid` because Developer Tools Security wants a password (measured below).
- Portability: lldb and `debugserver` are Apple and LLVM tools, Linux uses gdb (`set follow-fork-mode child`) or `lldb-server`, and other shells differ in the facts that matter (ksh93 runs subshells in the parent pid, zsh runs the last pipeline stage in the current shell, dash has a `-DDEBUG` trace file).
- When not to use it: a wrong script is debugged with `set -x`, `PS4`, `BASH_COMMAND` and `shopt -s extdebug`, a syscall question with `strace -f`; use lldb only for questions about the shell's own C state.

## Mental model

```mermaid
flowchart LR
  U["You<br/>lldb command line"] -->|"gdb-remote packets"| D["debugserver<br/>task_for_pid needs<br/>Developer Tools authorization"]
  D -->|"traces"| P["bash parent<br/>the process you launched"]
  P -->|"make_child<br/>the one fork call, jobs.c"| C["child<br/>a forked copy of bash<br/>same binary, new pid<br/>not traced by default"]
  C -->|"shell_execve"| X["external program<br/>or the child exits"]
  U -.->|"attach by real pid<br/>or by name with waitfor"| C
  P -->|"wait_for and waitchld<br/>SIGCHLD handler"| P
```

You talk to `debugserver`, which holds the single traced process, the parent bash.
When the parent reaches `make_child` it calls `fork()`, and the child is a second copy of the same program that keeps running the same bash code, for example `expand_words` and `shell_execve`, but is not under your control unless you attach to it by its own pid.
The dotted arrow is the only way in on macOS: attach by the child's real pid or by name with wait-for, which is why the pid you pass must be the child's and not the parent's `$$`.
The loop on the parent is the other half of the story: `wait_for` and the `SIGCHLD` handler reap the child, so a breakpoint there shows when a status becomes visible, not when the child ran.

## How it works

### The debugging ladder: what a debugger adds

Four tools answer four different questions, and lldb is the last resort.

1. Script level: `bash -n`, `set -x` with `PS4`, `BASH_XTRACEFD`, `LINENO`, a `DEBUG` trap with `BASH_COMMAND`, `shopt -s extdebug`.
   POSIX specifies only `set -x`, `PS4` and `LINENO` (POSIX.1-2024 XCU 2.15 set -x, XCU 2.5.3 PS4 and LINENO, the last two under the User Portability Utilities option).
   See [[xtrace-PS4-and-BASH_XTRACEFD]] and [[ERR-and-DEBUG-Traps]].
2. System call level: `strace -f` on Linux, which "traces child processes as they are created by currently traced processes as a result of the fork(2), vfork(2) and clone(2) system calls" (strace(1)).
3. Function-call level: a `-finstrument-functions` build with a tiny hook, which gives a call map without a debugger (used below to produce real traces).
4. Source debugger: lldb or gdb, for the values inside bash's C state, which the other three cannot show.

The lab proves the script-level hooks mirror specific C state that lldb reads directly: `BASH_COMMAND` is `the_printed_command_except_trap`, `extdebug` is the global `debugging_mode` (the `shopt` table entry `{ "extdebug", &debugging_mode, ... }`, bash-5.3 builtins/shopt.def:213), and `BASHPID` is the real pid.

### Building a bash lldb can read

The facts below come from the bash-5.3 tarball, fetched from `ftpmirror.gnu.org` because `ftp.gnu.org` timed out (11,355,854 bytes, 2026-11-28).

- `configure` defaults: bash's own malloc is on unless the platform is excluded, and Darwin is excluded (bash-5.3 configure.ac:55 and :88), so a macOS build uses the system `malloc`; on Linux pass `--without-bash-malloc` yourself if you want ASan, `leaks` or a heap profiler to see bash's allocations.
- `--enable-debugger` defaults to on (configure.ac:178, `opt_debugger=yes`; the measured `config.h` has `#define DEBUGGER 1`); it compiles the `extdebug` machinery, the `caller` builtin and the `--debugger` startup hook, not a source debugger.
- The sequence used here: `configure --without-bash-malloc CFLAGS='-g -O0' --disable-nls`, then `make`, then `dsymutil bash` on macOS; the executable is 1,990,792 bytes and its DWARF 1,436,560 bytes (measured, Apple clang, arm64).
- `-DDEBUG` adds helpers that exist only in such a build: `open_files` (execute_cmd.c, "A debugging function that can be called from gdb"), `debug_print_pgrps` (jobs.c), `debug_print_word_list` (print_cmd.c), `itrace` and `trace` (error.c; `trace` appends to `/tmp/bash-trace.log` with close-on-exec), and `trap_handler_string` (trap.c).
- `-O0` matters: lldb warns when stopped in optimized code (`target.process.optimization-warnings`, measured in `settings list`), and inlined or register-allocated locals become `<optimized out>`; see [[Building-Bash-from-Source]] for the full build.
- The system shell is not a target: macOS `/bin/bash` (3.2.57) is flagged `restricted` by `ls -lO` and System Integrity Protection reports enabled (`csrutil status`, both measured); attach was not attempted, so build your own.

The main source files are large, which is why a map beats reading top to bottom (`wc -l`, bash-5.3): `subst.c` 13,264 lines, `parse.y` 7,530, `variables.c` 6,521, `execute_cmd.c` 6,409, `jobs.c` 5,480, `shell.c` 2,129, `trap.c` 1,675, `print_cmd.c` 1,648.

### Getting lldb onto the process

Command-line options, verified against `lldb --help` (lldb-2103.0.34.407, as of 2026-11):

- `--batch` (`-b`) runs the `-s`, `-S`, `-o` and `-O` commands and quits; `--no-lldbinit` (`-x`) skips `.lldbinit` files; `-k` and `-K` run a command or script only if the target crashed.
- `-p PID` attaches by pid, `-n NAME` by name, `-w` waits for the named process to start; `-c FILE` loads a core file.
- Arguments after `--` become the program's arguments; the transcript shows lldb turning `-- ./bash --norc --noprofile -c 'echo hi'` into `settings set -- target.run-args "--norc" "--noprofile" "-c" "echo hi"`.

Defaults that shape a bash session (`settings show`, measured): `target.disable-aslr` is true, `target.inherit-env` is true, `target.process.stop-on-exec` is true, `target.process.follow-fork-mode` is `parent`.
`process launch` has `-t` (run in a terminal, "not supported on all platforms"), `-s` (stop at entry), `-w DIR` (working directory), `-i`, `-o`, `-e` (redirect the three standard streams), and `-X` (shell-expand arguments).
`process attach` has `-n NAME -w` (wait for the process), `-i` (include existing processes when waiting) and `-c` (continue immediately).
The GDB-to-LLDB map documents the same attach forms: `process attach --pid 123`, `process attach --name a.out`, and `process attach --name a.out --waitfor`.

> [!warning] Authorization is not optional
> On this host `Developer mode is currently disabled` (`DevToolsSecurity -status`), and `DevToolsSecurity(8)` explains the consequence: the first time in a login session that an Apple-signed debugger examines one of the user's processes, the user is asked for an administrator password.
> In this unattended job lldb printed `(lldb) run` and nothing else for 120 seconds until `timeout` killed it.
> The unified log shows the stall: `debugserver ... [LaunchAttach] START ... vAttach to pid ...` then `about to task_for_pid(...)` and no further line.
> Signing the binary with the `com.apple.security.get-task-allow` entitlement (ad hoc, `codesign -s - --entitlements ...`) did not help here.
> `timeout` kills lldb but leaves `debugserver` running with parent pid 1; find it with `ps -axo pid,ppid,etime,command` and kill only your own.
> Fix: an admin runs `DevToolsSecurity -enable` once (or authorizes the dialog in a logged-in session), then run lldb from that session.

Because attach was blocked, the dynamic recipes below are marked `untested here`; everything marked `measured` is real output from this host.

### The reading map: where to put breakpoints

Definition lines are bash-5.3; the "resolves at" column is what `breakpoint set -n NAME` reported on the `-O0` build (measured), which is the first statement after the prologue.

| Function | Defined at | Resolves at (-O0) | Break here to see |
|---|---|---|---|
| `reader_loop` | eval.c:61 | eval.c:68 | one iteration per top-level command read |
| `parse_command` | eval.c:338 | eval.c:342 | the parser being asked for the next command |
| `parse_and_execute` | builtins/evalstring.c:315 | not captured | every `-c` string, `eval`, trap action and `$(...)` body |
| `execute_command_internal` | execute_cmd.c:624 | execute_cmd.c:635 | the dispatch on `command->type` for every node of the tree |
| `execute_pipeline` | execute_cmd.c:2620 | not captured | a pipeline before its stages are started |
| `execute_in_subshell` | execute_cmd.c:1576 | not captured | the child side of `( )`, which the trace shows running after `make_child` |
| `execute_simple_command` | execute_cmd.c:4468 | execute_cmd.c:4479 | the words, redirections and `dofork` decision of one simple command |
| `expand_word_list_internal` | subst.c:13204 | subst.c:13208 | the words after expansion, which is what `set -x` prints |
| `search_for_command` | findcmd.c:348 | findcmd.c:354 | the hash table and `PATH` lookup, see [[Command-Hashing]] |
| `execute_disk_command` | execute_cmd.c:5771 | execute_cmd.c:5781 | the fork-or-exec choice for an external program |
| `make_child` | jobs.c:2265 | jobs.c:2274 | every child creation, in the parent and (after the call returns 0) in the child |
| `shell_execve` | execute_cmd.c:6126 | execute_cmd.c:6133 | the one `execve` call site, with the argv and environment about to be used |
| `waitchld` | jobs.c:4057 | jobs.c:4067 | reaping and status recording, see [[Job-Table-and-SIGCHLD]] |
| `trap_handler` | trap.c:553 | trap.c:557 | the signal handler for a trapped signal, which only records it |
| `run_pending_traps` | trap.c:328 | trap.c:344 | where the trap action actually runs, see [[Deferred-Traps-and-Signal-Safety]] |

System entry points also resolve before the process exists: `breakpoint set -n fork` reported `libsystem_c.dylib`fork` and `-n execve` reported `libsystem_kernel.dylib`execve` (measured, no process running).
`breakpoint set -r ^execute_` matches 33 locations (measured); `breakpoint set -f jobs.c -l 2305` resolves to `make_child + 544` (the `fork ()` line); and `breakpoint set --source-pattern-regexp "REINSTALL_SIGCHLD_HANDLER;" --file jobs.c` resolves to `sigchld_handler + 32` at jobs.c:4041, one line after the macro, because `REINSTALL_SIGCHLD_HANDLER` (jobs.c:4040) expands to nothing unless `MUST_REINSTALL_SIGHANDLERS` is defined (jobs.c:145-149).

The reading order for a command line is: `reader_loop`, `parse_command`, `execute_command`, `execute_command_internal`, then per node type (`execute_pipeline`, `execute_connection`, `execute_simple_command`).
The structural map is in [[The-Bash-Parser]], [[Word-Expansion-in-subst-c]] and [[Command-Execution-in-execute_cmd-c]]; this note only places the breakpoints.

### One fork site, seven callers

`fork()` is called in `make_child` (jobs.c:2305) and, in the build without job control, in `nojobs.c:508`.
`make_child` has seven callers (bash-5.3 `grep`):

| Caller | Construct | Evidence |
|---|---|---|
| execute_cmd.c:701 | a `( )` subshell, or a compound command that is a pipeline member or asynchronous (`execute_command_internal`, the `cm_subshell` and `shell_control_structure` test at :683) | trace below, pid P forks before `execute_in_subshell` runs in the child |
| execute_cmd.c:2525 | a coprocess (`execute_coproc`) | source only |
| execute_cmd.c:4221 | a command with no words but redirections or substitutions (`execute_null_command`) | source only |
| execute_cmd.c:4550 | a simple command that is a pipeline stage or is asynchronous (`execute_simple_command`) | trace below |
| execute_cmd.c:5834 | an external command (`execute_disk_command`) | trace below |
| subst.c:6410 | process substitution (`process_substitute`) | source only |
| subst.c:7251 | command substitution (`command_substitute`) | trace below |

The decision at execute_cmd.c:4528 is `dofork = pipe_in != NO_PIPE || pipe_out != NO_PIPE || async`, and the comment says the child is made "early, before word expansion", which is why a pipeline member expands and looks up its command in the child while a lone command does both in the parent.
`execute_disk_command` forks unless the caller passed `nofork` and no pipes are involved (execute_cmd.c, `if (nofork && pipe_in == NO_PIPE && pipe_out == NO_PIPE) pid = 0`), which is the exec optimization covered in [[The-Fork-Decision-and-Exec-Optimization]].

`make_child` itself blocks `SIGCHLD`, `SIGINT` and `SIGTERM` around the fork, retries `fork()` while it fails with `EAGAIN`, and in the child sets the process group (`setpgid`), may hand the terminal over (`give_terminal_to`), and restores the signal mask.
The retry loop sleeps 1, 2, 4 and 8 seconds (`forksleep <<= 1` while `forksleep < FORKSLEEP_MAX`, with `FORKSLEEP_MAX` 16 in jobs.h:56), so a failing fork stalls a shell for up to 15 seconds before `sys_error ("fork")`.

### Real call traces (not lldb)

Because attach was blocked, the call structure below was captured with a `-finstrument-functions` build of the same bash-5.3 source and a 48-line hook that prints the entry of 27 selected functions, indented by nesting, with the pid of the process that ran them.
Apple clang rejects `-fno-instrument-functions` (measured: `unknown argument`), so the hook file is compiled without instrumentation and its functions carry `__attribute__((no_instrument_function))`.
Build: `make CFLAGS='-g -O0 -finstrument-functions' LDFLAGS=trace_hook.o`.
Each run is `bash --norc --noprofile -c '...' </dev/null`; pids are replaced by P (parent), C1 and C2 (children), and interleaving between processes is nondeterministic, so lines are grouped by pid.
These are real runs of this host's build, but they are `-finstrument-functions` output, not a debugger session.

`/bin/echo hi`: 12 lines, one pid, no `make_child` and one `shell_execve`, so bash replaced itself with the command (the exec optimization):

```text
P parse_and_execute > parse_command, execute_command_internal > execute_simple_command
P   run_debug_trap, expand_words > expand_word_list_internal
P   execute_disk_command > search_for_command, shell_execve
```

`echo hi` then `cat` as a pipeline: 32 lines, three pids, two `make_child` calls, expansion and lookup in the children:

```text
P  parse_and_execute > parse_command, execute_command_internal > execute_connection > execute_pipeline
P    execute_command_internal > execute_simple_command > run_debug_trap, make_child      (stage 1)
P    execute_command_internal > execute_simple_command > run_debug_trap, make_child      (stage 2)
P    wait_for > waitchld
C1   expand_words > expand_word_list_internal, execute_builtin                           (the echo builtin, in a fork)
C2   expand_words > expand_word_list_internal, execute_disk_command > search_for_command > phash_search, shell_execve
```

`x=$(/bin/echo hi)`: the parent calls `command_substitute`, which calls `make_child`; the child runs `parse_and_execute` on the body and goes straight to `shell_execve` (no second fork):

```text
P  expand_words > expand_word_list_internal > command_substitute > make_child, sigchld_handler > waitchld, wait_for
C  parse_and_execute > ... > execute_simple_command > expand_words, execute_disk_command > search_for_command, shell_execve
```

`(/bin/echo hi; :)`: three pids, two `make_child` calls: the parent forks for the subshell, and because `:` follows, the subshell forks again for the external command:

```text
P  execute_command_internal > make_child, wait_for > waitchld
C1 execute_in_subshell > execute_command_internal > execute_connection > ... > execute_disk_command > search_for_command, make_child, wait_for
C2 shell_execve
```

`/bin/echo hi & wait`: two pids; the fork happens in `execute_simple_command` before `expand_words`, so the child does the expansion and the exec:

```text
P  execute_connection > execute_command_internal > execute_simple_command > run_debug_trap, make_child
P  ... execute_builtin (wait) > wait_for > waitchld
C  expand_words > expand_word_list_internal, execute_disk_command > search_for_command, shell_execve
```

`trap "echo got" USR1; kill -USR1 $$; :`: one pid, no fork; `trap_handler` runs inside the `kill` builtin and only records the signal, and the action runs later from `run_pending_traps` at a command boundary:

```text
P  execute_simple_command > ... > execute_builtin > trap_handler
P  run_pending_traps > parse_and_execute > parse_command, execute_command_internal > execute_simple_command > ... execute_builtin
```

Summary of the six runs (measured):

| Scenario | Trace lines | Distinct pids | `make_child` hits | `shell_execve` hits |
|---|---|---|---|---|
| `/bin/echo hi` | 12 | 1 | 0 | 1 |
| `echo hi` then `cat` as a pipeline | 32 | 3 | 2 | 1 |
| `x=$(/bin/echo hi)` | 28 | 2 | 1 | 1 |
| `(/bin/echo hi; :)` | 36 | 3 | 2 | 1 |
| `/bin/echo hi & wait` | 29 | 2 | 1 | 1 |
| trap and `kill -USR1 $$` | 53 | 1 | 0 | 0 |

The consequence for a debugger: a breakpoint on `make_child` fires zero times for a lone command under `bash -c`, so the process you launched is also the process that execs; for everything else the interesting code (`expand_words`, `search_for_command`, `shell_execve`) runs in a child.

### Following the fork

lldb has a setting for this: `target.process.follow-fork-mode` with values `parent` and `child` (default `parent`; measured, and `settings set ... bogus` reports `valid values are: parent, child`).
Whether it works depends on the server behind lldb, not on lldb:

- `ProcessGDBRemote::DidFork` in LLVM reads the setting and switches to the child, and it overrides `child` to `parent` while an expression is evaluating (ProcessGDBRemote.cpp, `DidFork`, `DidVFork`, as of the 2026-11-28 fetch).
- `lldb-server` (Linux) advertises `fork-events+` and `vfork-events+` in its `qSupported` reply, but only when `multiprocess` is enabled (GDBRemoteCommunicationServerLLGS.cpp, as of the 2026-11-28 fetch).
- `debugserver` (macOS) builds a `qSupported` reply of `qXfer:features:read+`, `PacketSize`, `qEcho+`, `native-signals+`, watchpoint types, `memory-tagging+`, `MultiMemRead+`, `jMultiBreakpoint+`, `ExpediteStack+` and `ExpediteRecentReads+`; the strings `fork` and `multiprocess` appear nowhere in `RNBRemote.cpp` (as of the 2026-11-28 fetch of LLVM main).

So on macOS the setting exists and does nothing useful, and the child must be reached another way.
The LLVM source facts above were re-read in the 2026-11-28 copies (`DidFork` overrides `eFollowChild` to `eFollowParent` while `IsRunningExpression()`; LLGS strips `fork` and `vfork` unless `multiprocess` is negotiated; `RNBRemote.cpp` has no `fork` or `multiprocess` string).
The `debugserver` that ships in Xcode 27.2 (`lldb-2103.0.34.407`, as of 2026-11) agrees with that source: `strings` on it finds the `qSupported` fragments `qXfer:features:read+;PacketSize=`, `qEcho+;native-signals+;`, `MultiMemRead+;` and `jMultiBreakpoint+;`, no `fork-events`, `vfork-events` or `multiprocess` string, and the only `fork` text is the help line "Launch the executable using fork and exec" (measured on this host).
That is static evidence about the binary, not a fork-following session, and no such session was run here because attach was blocked.

Ways to reach a child, in order of preference:

1. Park the child, then attach by its pid.
   The lab proves the parking half: a subshell writes `$BASHPID` to a file, stops itself with `kill -STOP "$BASHPID"`, and stays stopped for a full second until `kill -CONT` (the lab test is "a subshell can stop itself by `$BASHPID`").
   The attach half, `lldb -p "$(cat gate.pid)"` followed by `process continue` or a `SIGCONT`, is `untested here`.
2. Name-based wait: `lldb -n bash -w` (or `process attach --name bash --waitfor`) in a second terminal, then trigger the command.
   `-i` includes already running processes, which you do not want.
   A forked child has the same executable name as its parent, so give the child a distinct name by copying the binary, which makes the match unambiguous.
   This is `untested here`.
3. A gate on one command: a `DEBUG` trap that stops the shell exactly when `BASH_COMMAND` matches (the lab proves `BASH_COMMAND` is the normalized command text).
4. Linux: gdb `set follow-fork-mode child` ("The new process is debugged after a fork") and `set detach-on-fork off` ("Both processes will be held under the control of GDB"), both from the GDB manual; or `strace -f`.
5. Source: `shell.c` has `while (debugging_login_shell) sleep (3);` in `main` ("Wait forever if we are debugging a login shell"), but the variable is initialized to 0 and nothing in the tree sets it, so it is a hook you patch in, not a switch you flip.

### Reading bash's state

The type layouts below are real `lldb` output on the `-O0` build; the same block printed 66 times (one per compilation unit that has the type), so it is shown once:

```text
(lldb) type lookup WORD_LIST
struct word_list {
    word_list *next;
    WORD_DESC *word;
}
(lldb) type lookup SIMPLE_COM
struct simple_com {
    int flags;
    int line;
    WORD_LIST *words;
    REDIRECT *redirects;
}
(lldb) target variable pending_traps
(int[32]) pending_traps = { [0] = 0 [1] = 0 ... }
(lldb) image lookup -s the_printed_command_except_trap
1 symbols match 'the_printed_command_except_trap' in .../bash: Address: bash[0x00000001001651c0] (bash.__DATA.__common + 1216)
```

`COMMAND` is a tagged union: `type` is one of `cm_for, cm_case, cm_while, cm_if, cm_simple, cm_select, cm_connection, cm_function_def, cm_until, cm_group, cm_arith, cm_cond, cm_arith_for, cm_subshell, cm_coproc` (command.h), and `value.Simple` points at the `SIMPLE_COM`.
`pending_traps` is declared `int pending_traps[NSIG]` (trap.c:109), so its length is the platform's `NSIG`; it measured 32 here.

Globals worth printing (all read in bash-5.3):

- `the_printed_command_except_trap`: "The printed representation of the currently-executing command ... Useful for a debugger to know where exactly the program is currently executing" (execute_cmd.c:205-208). It is what `BASH_COMMAND` returns, and `execute_simple_command` refreshes it at the top of every simple command (execute_cmd.c:4488-4502).
- `currently_executing_command`, `this_command_name`, `line_number` (parse.y/y.tab.c) and `executing_line_number()` for the position.
- `last_command_exit_value`, `running_trap`, `pending_traps[]`, `interrupt_state`, `terminating_signal` for status and signals (the `QUIT` macro in quit.h tests the last two: a set `terminating_signal` calls `termsig_handler`, and a set `interrupt_state` calls `throw_to_top_level`).
- `job_control`, `shell_pgrp`, `terminal_pgrp`, `pipeline_pgrp` for process groups; `debug_print_pgrps` prints them in a `-DDEBUG` build.
- `subshell_environment`, a bit set that says which kind of child this is: command.h:119-128 defines nine bits, `SUBSHELL_ASYNC`, `SUBSHELL_PAREN`, `SUBSHELL_COMSUB`, `SUBSHELL_FORK`, `SUBSHELL_PIPE`, `SUBSHELL_PROCSUB`, `SUBSHELL_COPROC`, `SUBSHELL_RESETTRAP` and `SUBSHELL_IGNTRAP`.

Calling bash's own printers from the debugger needs care (all from bash-5.3 print_cmd.c and subst.c):

- `string_list(WORD_LIST *)` returns the words joined by single spaces in a fresh `xmalloc` buffer (subst.c:2852), so `expression -- (char *)string_list(simple_command->words)` is a safe one-liner at an `execute_simple_command` stop.
- `make_command_string(COMMAND *)` returns the shared static `the_printed_command` ("the string is not consed", print_cmd.c:152), and it resets `command_string_index` and `deferred_heredocs`, so calling it stomps on the buffer bash uses for job command strings and `BASH_COMMAND`.
- `print_command(COMMAND *)` does `printf ("%s", ...)` to the debuggee's stdout (print_cmd.c:141); that output is buffered inside the target and does not appear in lldb's output, so prefer the returned string.
- Expression evaluation runs on the stopped thread: `target.process.unwind-on-error-in-expressions` and `ignore-breakpoints-in-expressions` are both true by default (measured), but a function that takes locks or calls `malloc` while you are stopped inside `malloc`, or inside a signal handler, can deadlock.

A summary formatter for `WORD_LIST` registers cleanly (measured `type summary list` shows `^(WORD_LIST|struct word_list) \*$ ... fmt.word_list_summary`); invoking it needs a process, so its output is `untested here`.

```python
def word_list_summary(valobj, internal_dict):
    parts, node, seen = [], valobj.GetNonSyntheticValue(), 0
    while node.GetValueAsUnsigned() != 0 and seen < 64:
        text = node.GetChildMemberWithName("word").GetChildMemberWithName("word").GetSummary()
        parts.append(text if text else "?")
        node = node.GetChildMemberWithName("next")
        seen += 1
    return " ".join(parts)
```

### Breakpoint scripting

All of the following were accepted and listed by lldb with no process (measured `breakpoint list`); firing is `untested here`.

```text
(lldb) breakpoint set -n execute_simple_command -G true
Breakpoint 1: where = bash`execute_simple_command + 36 at execute_cmd.c:4479:10, address = 0x0000000100025e54
(lldb) breakpoint command add 1 -o "expression -- (char *)string_list(simple_command->words)"
(lldb) breakpoint list
1: name = 'execute_simple_command', locations = 1 Options: enabled auto-continue
    Breakpoint commands:
      expression -- (char *)string_list(simple_command->words)
(lldb) breakpoint set -n execute_simple_command -c "(int)strcmp(simple_command->words->word->word, \"echo\") == 0" -i 2
```

That first pair is a tracepoint: it stops, runs the command, and continues (`-G` is `--auto-continue`; the lldb tutorial also shows `breakpoint modify -c ... -C bt --auto-continue`).
`-c` is a condition evaluated in the target at every hit, `-i` an ignore count, `-o` one-shot, `-N` a name, and `-C` a command for `breakpoint set` (all from `help breakpoint set`).

> [!warning] A batch aborts at the first error
> In `lldb --batch -o ... -o ...`, the first command that fails stops the rest: a bad `settings append target.source-map` ended the transcript, and the later breakpoints never ran (measured).
> Symptom: a script that "works" up to a point and then silently does nothing.
> Fix: run each risky command separately first, or split into several `-o` batches, and read the last line of output.

Signals are policy, not code: `process handle SIGCHLD -s false -n false -p true` sets stop, notify and pass for one signal (`-s`, `-n`, `-p` booleans, from `help process handle`), and settings made with no process are copied to later targets.
Bash installs its `SIGCHLD` handler in `initialize_job_control` (defined at jobs.c:4731; `set_signal_handler (SIGCHLD, sigchld_handler)` at jobs.c:4867), `sigchld_handler` calls `waitchld (-1, 0)` unless `queue_sigchld` is set, and `make_child` blocks `SIGCHLD` across the fork, so a stop on `SIGCHLD` is routine noise and a stop in `trap_handler` is the signal you asked for.
Watchpoints: `watchpoint set variable -w write pending_traps` style commands are documented (`-w read | write | modify | read_write`, `-s` size), and `help` warns "there are limited hardware resources for watchpoints"; the number of hardware watchpoints on this CPU is 4 (`sysctl hw.optional.watchpoint`, measured; `hw.optional.breakpoint` is 6), which is the value `debugserver` reads in `NumSupportedHardwareWatchpoints` (DNBArchImplARM64.cpp) and hands to lldb, so a fifth simultaneous hardware watchpoint cannot be armed on this host.

### Terminals and job control under a debugger

`initialize_job_control` decides whether bash manages process groups (jobs.c:4731).
For a non-interactive shell with no forced job control it sets `job_control = 0`, uses `fileno (stderr)` as `shell_tty` and calls `tcgetpgrp` only to record the terminal's group; this is why `bash -c` and scripts are the easy debug targets.
For an interactive shell it opens or dups a tty, then loops: while `shell_pgrp != terminal_pgrp` it resets `SIGTTIN` to default and calls `kill (0, SIGTTIN)`, and after `tty_sigs++ > 16` it gives up with `initialize_job_control: no job control in background` and sets `job_control = 0`.
Then it becomes its own process group leader (`setpgid (0, shell_pgrp)`) and takes the terminal with `give_terminal_to`, failing with `cannot set terminal process group` if it cannot.
`make_child` sets the child's group before the child touches the terminal ("This is mandated by POSIX", the comment cites 1003.1 B.7.2.4), and the parent also calls `setpgid (pid, pipeline_pgrp)` to avoid the race.
For an interactive session under lldb use `process launch -t` (tty, "not supported on all platforms") so bash owns a real terminal, or debug `bash -c`; the POSIX job-control model is in XCU 2.11 and the signal rules are in [[Job-Control-Signals]] and [[Sessions-Process-Groups-and-Controlling-Terminals]].
The lab harness runs with no controlling terminal, so a script that needs `set -m` cannot rely on it there (measured in the shell matrix); job-control behavior needs a pseudo-terminal, see [[Pseudo-Terminals]].

### Post-mortem

`lldb -c core` loads a core file.
On this host `kern.coredump` is 1 and `kern.corefile` is `/cores/core.%P`, but `ulimit -c` is 0 and `/cores` is `drwxr-xr-x root wheel` (measured), so an unprivileged process leaves no core; enable with `ulimit -c unlimited` and a writable directory, and remember that a core contains the whole environment (see Security).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| `fork()` call sites in the full build | 1 (jobs.c:2305), plus nojobs.c:508 for the no-job-control build | bash-5.3 `grep`, 2026-11-28 |
| Callers of `make_child` | 7 (5 in execute_cmd.c, 2 in subst.c) | bash-5.3 `grep` |
| `FORKSLEEP_MAX` and the retry sleeps | 16; sleeps of 1, 2, 4, 8 seconds, at most 15 seconds | jobs.h:56 and jobs.c, `make_child` |
| `SIGTTIN` retries before giving up | more than 16 (`tty_sigs++ > 16`) | jobs.c, `initialize_job_control` |
| bash-5.3 tarball | 11,355,854 bytes | measured download, 2026-11-28 |
| Debug executable and its DWARF | 1,990,792 and 1,436,560 bytes | measured, Apple clang, arm64 |
| `^execute_` breakpoint locations | 33 | measured, lldb-2103.0.34.407 |
| `type lookup WORD_LIST` repetitions | 66 identical blocks | measured |
| `pending_traps` length | 32 here (`NSIG`) | measured `target variable` |
| Hang in `task_for_pid` | at least 120 seconds, until killed | measured, 2026-11-28 |
| Lines in `subst.c`, `parse.y`, `variables.c`, `execute_cmd.c`, `jobs.c` | 13,264, 7,530, 6,521, 6,409, 5,480 | measured `wc -l` |
| Hardware watchpoints available | 4 (and 6 hardware breakpoints) | measured `sysctl hw.optional.watchpoint`, Apple silicon, 2026-11-29 |
| Lab | 13 tests, all `ok` under bash 5.3.15, bash 3.2.57, dash 0.5.13, zsh 5.9, zsh `--emulate sh`, ksh93u+ 2012-08-01 | produced by the lab, 2026-11-28 |

## Portability

Legend: "run" means the lab test passed under that shell on this host; "asserted" means the lab test contains an arm for that shell that was not run here and is left to the integrator's matrix; a cited source is named.

| Shell | `( )` and `$(...)` run in a separate process | Last pipeline stage in the current shell | `BASHPID`, `BASH_COMMAND`, `shopt` and `extdebug` | `BASH_XTRACEFD` | Source-level debug hook |
|---|---|---|---|---|---|
| POSIX sh | `$` is the same in a subshell (XCU 2.5.2); the process model is unspecified | allowed as an extension (XCU 2.13) | not specified | `set -x`, `PS4` and `LINENO` only (XCU 2.15, 2.5.3) | not applicable |
| macOS bash 3.2.57 | yes (run) | no (run) | `BASHPID` unset, `BASH_COMMAND` and extdebug skip work (run) | ignored: the trace stays on stderr (run) | `/bin/bash` is `restricted`; build your own |
| bash 5.3.15 | yes (run) | no (run) | `BASHPID` is the real pid; extdebug skip works (run) | the trace goes to the file (run) | `--enable-debugger` default, `-DDEBUG` helpers (configure.ac, error.c) |
| zsh 5.9 native | yes (run) | yes (run) | none of the three; `shopt` absent (run) | ignored (run) | `--enable-zsh-debug` "compile with debug code and debugger symbols" (configure.ac) |
| zsh `--emulate sh` | yes (run) | no (run) | same as native (run) | ignored (run) | same as native |
| dash 0.5.13 | yes (run) | no (run) | none; `trap ... DEBUG` fails with `bad trap` (measured) | ignored (run) | `-DDEBUG`: `opentrace()` appends to `./trace` (dash 0.5.12 show.c; options.c has a `debug` option) |
| ksh93u+ 2012 | no: `( )` and `$(...)` run in the parent pid (run) | yes (run) | none (run) | ignored (run) | `#ifdef DEBUG` diagnostics in `sh/main.c` (ksh93u+m source) |
| ksh93u+m 1.0.10 | asserted: same as 2012 | asserted | asserted | asserted | same as above |
| mksh | asserted: separate process | asserted: no | asserted: none | asserted: ignored | a `DEBUG` build is named `+DEBUG_dont_ship_to_users` (sh.h) |
| yash | asserted: separate process | asserted: no | asserted: none | asserted: ignored | the repository has `debug/yashrc.debug` (GitHub listing) |
| posh | asserted: separate process | asserted: no | asserted: none | asserted: ignored | no `DEBUG` build hook; only `#ifdef MEM_DEBUG` allocator checks in `main.c` (posh 0.14.1 source) |
| BusyBox ash 1.37 | asserted: separate process | asserted: no | asserted: none | honored: the trace goes to the file (matrix, Alpine and Debian images, 2026-12) | ash.c: compiled with `DEBUG=1` (then `set -o debug`) or `DEBUG=2` (on from start), it writes `./trace` and a quit signal dumps core; the default is `#define DEBUG 0` |
| GNU, BSD, macOS, BusyBox, uutils utilities | the lab calls only POSIX utilities (`/bin/sh`, `kill`, `cat`, `grep`) | not applicable | not applicable | not applicable | not applicable |

Notes on the cells that surprise:

- ksh93 does not fork for `( )` or `$(...)` (a "virtual subshell"), so `$PPID` of a child started inside it is the parent's pid; a debugger attached to the shell already sees that code.
- Native zsh and ksh93 run the last pipeline stage in the current shell, so a debugger attached to the parent sees the code of the last stage and none of the earlier ones.
- `zsh --emulate sh` runs the last stage in a fork in the lab run, which differs from native zsh; do not assume emulation changes only syntax.
- BusyBox ash honors `BASH_XTRACEFD` like bash 4.1 and later, so a script cannot infer bash from the trace landing in the file.
- Debian's dash package (0.5.12-12 in Debian 13) leaves `LINENO` unset, while upstream dash (Alpine 0.5.12, Homebrew 0.5.13) counts lines; a trace that prints `$LINENO` is empty under Debian's `/bin/sh`, so check `${LINENO+set}` first (lab test 12).

## Worked example

[lab](../labs/05-debugging-bash-with-lldb/)

The lab does not need lldb, because the matrix images have none; it proves the facts the note builds on: which pid runs what, and which script-level hooks mirror C state.
`pids.sh` is shown verbatim.

```sh
#!/bin/sh
# Report which process runs each shell construct, as the kernel sees it.
# Usage: pids.sh
# Prints one "NAME PID" line per construct.
# "real" PIDs are the $PPID of a child /bin/sh started inside the construct, so they come from the
# kernel's parent links and not from the shell's $$ (which never changes in a subshell).
# Each construct ends with `:` so the shell cannot replace itself with the last command (exec optimization).

# real: print the PID of the process that runs this function's caller.
real() {
  /bin/sh -c 'echo $PPID'
}

printf 'parent %s\n' "$$"
printf 'dollar-in-subshell %s\n' "$( (echo "$$") )"

printf 'subshell '
(
  real
  :
)

comsub_pid=$(
  real
  :
)
printf 'comsub %s\n' "$comsub_pid"

# The first stage always runs in a forked process.
{
  printf 'pipe-first '
  real
  :
} | cat

# The last stage runs in the current shell in some shells and in a fork in others.
: | {
  printf 'pipe-last '
  real
  :
}

{
  printf 'async '
  real
  :
} &
wait
```

Output under bash 5.3.15 (captured 2026-11-28; the pid values change on every run, the pattern does not):

```text
parent 32033
dollar-in-subshell 32033
subshell 32036
comsub 32038
pipe-first 32040
pipe-last 32044
async 32046
```

Under native zsh the `pipe-last` pid equals `parent`; under ksh93u+ 2012 `subshell`, `comsub` and `pipe-last` all equal `parent`.
The bats file asserts each family's real values and refuses to pass an unlisted family.

Simplified excerpt of `hooks.sh` (the `command` and `gate` modes):

```sh
case $mode in
  command)
    trap 'printf "cmd=<%s>\n" "$BASH_COMMAND"' DEBUG
    eval 'echo   a    b  # a comment'
    ;;
  gate)
    (
      printf '%s\n' "$BASHPID" >"$prefix.pid"
      kill -STOP "$BASHPID"
      : >"$prefix.resumed"
    ) &
    wait
    ;;
esac
```

Output of `hooks.sh command` under bash 5.3.15 and 3.2.57 (identical):

```text
cmd=<eval 'echo   a    b  # a comment'>
cmd=<echo a b>
a b
```

The first line keeps the quoting and blanks of the word as written; the second is the command re-printed from the parse tree, which is the text `the_printed_command_except_trap` holds and what `BASH_COMMAND` returns.
`hooks.sh gate` under bash 5.3 leaves the subshell stopped until the test sends `SIGCONT`; `hooks.sh bashpid` prints `bashpid`, `dollar` and `real` lines where `bashpid` equals `real` and differs from `dollar`, and prints `bashpid unset` in bash 3.2 and the other shells measured.

TAP summary of the lab (13 tests per shell, all `ok`, run once per shell on 2026-11-28): bash 5.3.15, bash 3.2.57, dash 0.5.13, zsh 5.9, zsh `--emulate sh`, ksh93u+ 2012-08-01.
Not run here: mksh, yash, posh, BusyBox ash and ksh93u+m, whose arms follow the sibling labs and the specification.
ShellCheck was run once over the three files with the lab configuration and was clean.

What was not run, stated plainly: no lldb session reached a breakpoint, because `debugserver` blocked in `task_for_pid`; the dynamic recipes in this note are therefore labelled `untested here`, and the call traces are `-finstrument-functions` output.

## Pitfalls

> [!warning] Attaching to `$$`
> Trigger: you print `$$` inside `( ... )`, `$(...)` or a pipeline stage and give it to `lldb -p`.
> Symptom: you attach to the parent, the code you wanted runs in a sibling, and your breakpoints never fire; or `kill -STOP $$` in the subshell stops the whole script.
> Fix: use `$BASHPID` (bash 4.0 and later, CHANGES bash-4.0-alpha) or, in any shell, the `$PPID` of a child started inside the construct, which is what `pids.sh` does; the lab test "`$$` is unchanged inside a subshell" asserts the premise in every shell.

> [!warning] A breakpoint on the wrong side of the fork
> Trigger: `breakpoint set -n execute_disk_command` or `-n shell_execve` while debugging the parent.
> Symptom: the breakpoint never fires, or fires only for lone commands, because pipeline stages, `$(...)` bodies and asynchronous commands expand, look up and exec inside a child (traces above); and `make_child` never fires at all for `bash -c '/bin/echo hi'` on bash 5.3.
> Fix: break on `make_child`, check the `subshell_environment` bits, and park or attach the child; for a lone command, expect the parent to exec itself.

> [!warning] Headless lldb waits for a password nobody can type
> Trigger: lldb in a cron job, CI runner, SSH session or agent on a Mac where Developer Tools Security is not enabled.
> Symptom: `(lldb) run` prints and then nothing, forever; `debugserver` is stuck after `about to task_for_pid`; killing lldb leaves `debugserver` under pid 1 (measured).
> Fix: authorize once (`DevToolsSecurity -enable` as an administrator, or accept the dialog), bound every unattended run with `timeout`, redirect stdin from `/dev/null`, and clean up by pid.

> [!warning] Calling a printer from the prompt changes the program
> Trigger: `expression -- print_command(command)` or `make_command_string(command)` while stopped in `execute_simple_command`.
> Symptom: no output (it went to the buffered stdout of the target), or later `BASH_COMMAND` and job command strings show your command, because both functions reuse the static `the_printed_command` and reset `command_string_index`.
> Fix: use `string_list(...)` on a `WORD_LIST` for words, and copy the result of `make_command_string` before continuing; prefer reading `the_printed_command_except_trap`.

> [!warning] Debugging the system shell
> Trigger: `lldb /bin/bash` on macOS, or a Homebrew or Nix bash without symbols.
> Symptom: `/bin/bash` carries the `restricted` flag under System Integrity Protection (measured `ls -lO` and `csrutil status`), so a debugger cannot be expected to trace it, and a binary without DWARF gives frames with no source lines or locals.
> Fix: build bash from the tarball with `-g -O0`, keep the `.dSYM` next to the binary, and debug that copy; see [[Building-Bash-from-Source]].

> [!warning] Optimized builds lie about variables
> Trigger: debugging a distribution's `-O2` bash.
> Symptom: `frame variable` shows `<optimized out>`, stepping jumps around, and a breakpoint on an inlined static function has several locations or none; lldb warns when stopped in optimized code (`target.process.optimization-warnings`).
> Fix: rebuild with `-O0`, or work from the call traces and the `-finstrument-functions` hook.

> [!warning] The batch that stops quietly
> Trigger: an lldb `-o` or `-s` script with one failing command.
> Symptom: everything after the failure is skipped without a summary (measured with a bad `settings append`).
> Fix: end every script with a command whose output proves the whole script ran, and check it.

> [!warning] Fork failure is a 15-second stall
> Trigger: debugging a shell under a process limit or while the system is out of processes.
> Symptom: the shell prints `fork: retry` and sleeps (1, 2, 4, 8 seconds) before failing, which looks like a hang in the debugger.
> Fix: read `make_child` (jobs.c:2305): the loop retries only on `EAGAIN` and calls `waitchld (-1, 0)` first to reap what it can; check `ulimit -u`.

## Security and robustness

- A debugger is code execution: `expression` runs functions inside the debuggee, so attaching to a privileged or production shell can do anything that shell can; treat an lldb session as a privileged session.
- Linux restricts it: with Yama, `ptrace_scope` 0 allows attach to any same-uid dumpable process, 1 only to descendants, 2 only with `CAP_SYS_PTRACE`, and 3 to no one and cannot be changed after it is set (Yama.rst); on mode 1 `gdb -p` on an unrelated shell fails, while launching under the debugger or attaching to its own descendants works.
- macOS restricts it too: Apple-signed debuggers need administrator authorization the first time in a login session (`DevToolsSecurity(8)`), and `get-task-allow` marks a binary as debuggable, so never ship a binary signed with it.
- Memory and cores contain secrets: the environment, exported variables and any read password sit in bash's heap and in a core file; `kern.corefile` is `/cores/core.%P` here, so protect or disable cores on shared hosts, and never paste a `frame variable` dump from a shell that handled credentials.
- lldb loads configuration from the current directory: `target.load-cwd-lldbinit` is `warn` and `target.load-script-from-symbol-file` is `trusted` (both measured defaults), so a `.lldbinit` or a script bundled with a dSYM in an untrusted directory is a code-execution path; run with `--no-lldbinit` (`-x`) in directories you do not own.
- Robustness of your own scripts: always `timeout` an unattended lldb, `</dev/null`, and `-k` or `-K` for crash hooks; kill by recorded pid, never by name; `kill -KILL` works on a stopped process, which is how the lab's teardown cleans up a parked subshell.
- Debug builds change behavior: `-DDEBUG` adds `trace`, which appends to the fixed file name `/tmp/bash-trace.log` (error.c), a predictable path in a shared directory; do not run a `-DDEBUG` build as a privileged or login shell.

## The principal's view

The decision is how much of the problem to put under a debugger, and the answer is almost always "less than you think".

- Most "why did bash do that" questions are answered by reading the function in the map above, because the source is the specification of bash's behavior; read first, then confirm with a trace.
- A `-finstrument-functions` build with a hook (about 50 lines, no attach rights, no Developer Tools authorization) gives you the call structure and the process split in one run, and it works in CI and containers where lldb cannot attach; its cost is a rebuild and the loss of values.
- lldb earns its place for data: the contents of a `WORD_LIST` after an expansion, the `COMMAND` tree the parser produced, `pending_traps`, the job table, a crash's registers; use it for crashes, memory corruption and parser bugs, and use `set -x` for everything that is only a script bug.
- The trade-off is time against certainty: a debug build, symbols, authorization and fork handling cost an hour the first time and minutes after, and they pin you to one bash version, so record the exact tarball and patch level (the 5.3 tarball here is patch level 0; later patches change line numbers).
- Pick other tools when the question changes: `strace -f` for what a shell does to the kernel, gdb on Linux when you need `set follow-fork-mode child`, `rr`-style record and replay for rare races (not evaluated here), a unit-level fuzzer for the parser, and a different language when you find yourself maintaining a shell debugger: see [[How-to-Write-a-Shell]] for the other side of the same code.
- Standing policy worth having: keep one pinned, symbolized debug bash per supported platform, with the reading map in this note as its index, so an incident does not begin with a two-hour build.

## Interview questions

> [!question] L5: Why is `$$` the wrong pid to give lldb when you want to debug the body of `( ... )`, and what do you use instead?
>
> > [!success]- Answer
> > POSIX requires `$$` to expand to the same value in a subshell as in the current shell (POSIX.1-2024 XCU 2.5.2).
> > The body of `( ... )` runs in a forked copy of bash with its own pid, so `$$` names the parent.
> > In bash 4.0 and later `$BASHPID` is the real pid; in any shell you can start a child inside the construct and read its `$PPID`.
> > The lab's `pids.sh` does exactly this and the bats file asserts that `dollar-in-subshell` equals `parent`.
> >
> > Follow-up: In which shell is the answer different for `( ... )`, and why?

> [!question] L5: Predict the output in bash of `echo "$$"; ( echo "$$"; /bin/sh -c 'echo $PPID'; : )`: which two of the three printed pids are equal?
>
> > [!success]- Answer
> > The first two lines are equal because `$$` does not change in a subshell.
> > The third line differs: it is the pid of the subshell, which is the parent of the `/bin/sh` that printed it.
> > Under ksh93 all three are equal because its subshell is virtual and does not fork.
> >
> > Follow-up: Why does the script end the subshell with `:`?

> [!question] L5: Debug this script: why does `( kill -STOP $$; make install ) &`, written to park a subshell for lldb, freeze the whole script, and how do you fix it?
>
> > [!success]- Answer
> > `$$` is the parent shell's pid, so the stop signal froze the script that was supposed to keep running.
> > Use `$BASHPID`: `( kill -STOP "$BASHPID"; make install ) &`, and write the pid somewhere you can read it first.
> > The lab's `gate` mode does this and the test proves the subshell stays stopped for a full second and resumes on `SIGCONT`.
> >
> > Follow-up: What happens to a stopped child if your tool dies, and how does the lab guarantee cleanup?

> [!question] L6: Which function is the single place to break to see every child bash creates, and why do `execute_disk_command` and `shell_execve` miss some of them?
>
> > [!success]- Answer
> > `make_child` (jobs.c:2265) is the only caller of `fork()` in a job-control build, and it has seven callers.
> > `execute_disk_command` runs only for external commands, and `shell_execve` runs only where an exec happens, so subshells, `$(...)`, process substitution, coprocesses and pipeline stages that are builtins never reach them.
> > In a pipeline the fork happens before word expansion (`dofork` at execute_cmd.c:4528), so the same code runs in the child.
> >
> > Follow-up: Why does `make_child` never fire for `bash -c '/bin/echo hi'` on bash 5.3?

> [!question] L6: Explain why `breakpoint set -n make_child` does not fire for `bash -c '/bin/echo hi'`, and what that tells you about which process to attach to.
>
> > [!success]- Answer
> > The call-trace run shows 12 lines, one pid, no `make_child` and one `shell_execve`: bash replaced itself with the command.
> > This is the exec optimization for the last command of `-c` (see [[The-Fork-Decision-and-Exec-Optimization]]).
> > The process you launched is therefore also the process that runs `/bin/echo`, and after the exec you are debugging `echo`, not bash.
> > Add a command after it, or a `:`, and a fork appears.
> >
> > Follow-up: What does `stop-on-exec` do in lldb for this session?

> [!question] L6: lldb has `target.process.follow-fork-mode`. Why does setting it to `child` not solve fork debugging on macOS?
>
> > [!success]- Answer
> > The client-side logic is in `ProcessGDBRemote::DidFork`, but it only acts when the server reports fork events.
> > `lldb-server` on Linux advertises `fork-events+` (when `multiprocess` is enabled); `debugserver`'s `qSupported` reply in the LLVM source has no fork or multiprocess feature, and `RNBRemote.cpp` does not contain the word `fork`.
> > So the setting exists on macOS but there is nothing to switch to, and you attach to the child by pid or by name.
> > The `debugserver` binary in Xcode 27.2 has the same `qSupported` fragments and no fork or multiprocess string (`strings`, measured), but I have not run a fork-following session, so that conclusion rests on the source and the binary's strings, not on a live attach.
> >
> > Follow-up: What do you use on Linux instead, in gdb terms?

> [!question] L6: At a stop in `execute_simple_command`, how do you print the command's words, and why is `print_command` the wrong tool?
>
> > [!success]- Answer
> > `expression -- (char *)string_list(simple_command->words)` returns the words joined by spaces in a fresh buffer.
> > `print_command` does `printf ("%s", ...)` to the debuggee's stdout, which is buffered in the target and not shown by lldb.
> > `make_command_string` returns the shared `the_printed_command` and resets `command_string_index`, which bash itself uses for job strings and `BASH_COMMAND`.
> >
> > Follow-up: Which global holds the text a debugger is meant to read, according to the source comment?

> [!question] L7: A production shell service crashes once a week inside a subshell: what debugging procedure do you design, and what constraints does it have?
>
> > [!success]- Answer
> > First reproduce the shape with `set -x`, `BASH_XTRACEFD` to a file and a `DEBUG` trap logging `BASH_COMMAND`, because those are free and need no privileges.
> > Then get a core: set `ulimit -c`, a writable core path (`kern.corefile` or `core_pattern`), and keep the exact binary and its symbols (a dSYM or debuginfo) matched by build id; a core holds the whole environment, so treat it as a secret.
> > Load it with `lldb -c core` and read `the_printed_command_except_trap`, `subshell_environment` and the stack.
> > Live attach is the fallback and is limited by Yama `ptrace_scope` on Linux and by Developer Tools authorization on macOS.
> > Pin the bash version and patch level, because line numbers and functions move between releases.
> >
> > Follow-up: What would make you ship a `-finstrument-functions` hook instead?

> [!question] L7: How do `BASH_COMMAND`, `set -x` output and `the_printed_command_except_trap` relate, and why does a `DEBUG` trap see different text from xtrace?
>
> > [!success]- Answer
> > `BASH_COMMAND` returns `the_printed_command_except_trap`, which `execute_simple_command` fills by printing the parse tree of the simple command before expansion.
> > `set -x` prints after expansion, as POSIX requires ("after it expands the command and before it executes it", XCU 2.15 `set -x`), so the two differ whenever expansion changes the words.
> > The lab shows the printed form is normalized: the word `eval 'echo   a    b'` keeps its quotes and blanks while the command it runs prints as `echo a b`.
> > The trap and `extdebug` run before the command, and under `extdebug` a non-zero status skips it (execute_cmd.c, `if (debugging_mode && result != EXECUTION_SUCCESS) return (EXECUTION_SUCCESS)`).
> >
> > Follow-up: Why does the source avoid overwriting this string while a trap is running?

> [!question] L7: When would you pick a call-trace build over an lldb session for investigating bash, and what do you give up?
>
> > [!success]- Answer
> > Choose the trace build when the question is structural ("which process runs this, how many forks, in what order") or when you cannot attach (no authorization, containers, CI).
> > It needs no debugger rights and works under `timeout`, and the six traces above answered the fork questions in seconds.
> > You give up values (no `WORD_LIST` contents, no registers), you must rebuild, and the output order across processes is nondeterministic.
> > Use lldb when the answer is in memory, and combine them: trace to find the function, lldb to read the data.
> >
> > Follow-up: How do you make the hook safe in a forked child?

## Related

Prerequisites: [[Command-Hashing]]

Next: [[How-to-Write-a-Shell]]

See also: [[Debugging-Expert-Defaults-gdbinit-and-lldbinit]], [[Cpp-GDB-and-LLDB-Expert-Guide]], [[Building-Bash-from-Source]], [[The-Fork-Decision-and-Exec-Optimization]], [[Job-Table-and-SIGCHLD]], [[Deferred-Traps-and-Signal-Safety]], [[xtrace-PS4-and-BASH_XTRACEFD]], [[ERR-and-DEBUG-Traps]], [[Subshells-and-the-Execution-Environment]]

## Further reading

- POSIX.1-2024 XCU chapter 2, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the contract for `$$` in a subshell (2.5.2), pipelines in the current environment (2.13), `set -x` and `PS4`.
- GNU bash 5.3 source, https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz - `jobs.c` (`make_child`), `execute_cmd.c` (`execute_simple_command`), `print_cmd.c`, `trap.c`, `shell.c`, `configure.ac`, and `CHANGES` for when `BASHPID` and `BASH_XTRACEFD` arrived.
- LLDB tutorial, https://lldb.llvm.org/use/tutorial.html - breakpoint commands, conditions and `--auto-continue`.
- GDB to LLDB command map, https://lldb.llvm.org/use/map.html - attach by pid, by name and with wait-for.
- LLVM `debugserver` and `lldb-server` sources (`RNBRemote.cpp`, `GDBRemoteCommunicationServerLLGS.cpp`, `ProcessGDBRemote.cpp`, `TargetProperties.td`) - why fork following depends on the server.
- GDB manual, Forks, https://sourceware.org/gdb/current/onlinedocs/gdb/Forks.html - `follow-fork-mode` and `detach-on-fork` for the Linux case.
- strace(1), https://man7.org/linux/man-pages/man1/strace.1.html - `--follow-forks`.
- Linux Yama documentation, https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/LSM/Yama.rst - what `ptrace_scope` allows.
- `DevToolsSecurity(8)` on macOS - why an unattended debugger session blocks.
- dash `show.c`, BusyBox `ash.c`, mksh `sh.h`, zsh `configure.ac` - the debug-build hooks of the other shells.
