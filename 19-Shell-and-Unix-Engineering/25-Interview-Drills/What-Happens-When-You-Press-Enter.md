---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/stty.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap11.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/tcsetpgrp.html"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/eval.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/parse.y"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/bashhist.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/execute_cmd.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/jobs.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/findcmd.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/input.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/lib/readline/readline.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/lib/readline/rltty.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/lib/readline/text.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/input.c?h=v0.5.12"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/exec.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/drivers/tty/n_tty.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/drivers/tty/tty_jobctrl.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/drivers/tty/tty_io.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/drivers/tty/Kconfig"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/exec.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man3/exec.3.html"
  - "https://man7.org/linux/man-pages/man1/bash.1.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2016-2779"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2017-5226"
  - "https://invisible-island.net/xterm/ctlseqs/ctlseqs.html"
  - "https://raw.githubusercontent.com/GNOME/vte/master/src/keymap.cc"
---

# What Happens When You Press Enter

> [!summary] Claim
> Pressing Enter on a shell prompt is a chain of seven hand-offs - terminal line discipline, line reader, parser, expander, command search, `fork` plus `execve`, and `waitpid` plus terminal hand-back - and every classic "weird terminal or shell" bug is one hand-off failing or being skipped.

Part of [Interview Drills](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the Return key sends CR, the tty line discipline turns it into NL and releases one line to `read(2)` (or readline accepts it in raw mode), the shell parses a complete command, expands its words, searches for the command, forks a child that joins a new process group and takes the terminal, `execve`s, and the parent `waitpid`s, turns the wait status into `$?`, and takes the terminal back.
- Rule: nothing runs until the grammar has a complete command, and nothing in a command runs until its words are expanded; redirections are opened after expansion and, for an external command, inside the child, so a failed redirection means the program never starts.
- Trap: "Enter does nothing and prints `^M`" and "pasted text ran before I looked at it" are line-discipline and line-reader facts, not shell bugs; and a script with no `#!` line is run by whatever the caller's `exec` fallback picks (bash runs itself, dash and zsh run `/bin/sh`).
- Portability fact: POSIX fixes the order (expand, redirect, search, execute, status 126, 127, greater than 128) but not the interpreter for an `ENOEXEC` file, the number for a signal death (137 in most shells, 265 in ksh93, 393 in yash), or whether job control exists in a given shell (posh has none).
- When not to use it: do not reach for the shell to launch programs from a service or library; call `posix_spawn` or `execve` directly so no tty, history, alias, `ENOEXEC` fallback, or quoting layer sits in the path.

## Mental model

```mermaid
flowchart TD
    key["Return key<br/>terminal emulator writes CR to the pty master"] --> ldisc["Line discipline on the pty slave<br/>ICRNL turns CR into NL, echo, queue one line"]
    ldisc --> rd["Shell reads the line<br/>canonical read(2), or readline in raw mode"]
    rd --> hist["bash only: history expansion, history add"]
    hist --> parse["Tokenize, alias, parse a complete command<br/>PS2 and another line if incomplete"]
    parse --> expand["Expand words, open redirections"]
    expand --> search["Command search<br/>special builtin, function, builtin, hash, PATH"]
    search --> bi["Builtin or function<br/>runs in the shell, no fork"]
    search --> fork["fork or vfork<br/>setpgid in child and parent"]
    fork --> child["Child: signals reset, tcsetpgrp, redirections<br/>execve"]
    child --> kern["Kernel binfmt handler<br/>ELF, #! script, or ENOEXEC"]
    kern --> prog["New program, same pid"]
    kern -->|ENOEXEC| fb["Shell fallback<br/>run the file as a script"]
    prog --> wait["Parent waitpid, exit status 128+N or code<br/>tcsetpgrp back to the shell"]
    fb --> wait
    bi --> prompt["PROMPT_COMMAND, PS1, read the next line"]
    wait --> prompt
```

The key press becomes a CR byte on the master side of a pseudo-terminal, and the line discipline on the slave side decides whether that byte completes a line, which is why the first arrow is the one that explains the `^M` symptom.
The shell then receives the line either from a canonical `read(2)` that returns exactly one line, or from readline, which has switched the terminal to raw mode and treats CR as the key bound to `accept-line`.
The parser holds the line until it forms a complete command, so an open quote or `if` sends control back to the reader for another line instead of down the diagram.
Expansion and command search run in the shell itself, and the split after search is the central design choice: builtins and functions run in the shell process because they must change shell state, while everything else is forked so that the shell survives and can wait.
In the child the order is fixed by job control: join a process group, become the terminal's foreground group, apply redirections, reset signals, and `execve`; the kernel then picks a binary format handler, and only a file that no handler accepts returns `ENOEXEC` to user space, where the shell runs it as a script.
The parent's `waitpid` converts the wait status into `$?`, returns the terminal to the shell's own process group, and the loop starts again with the prompt.

## How it works

### 1. The key press and the line discipline

A terminal emulator holds the master side of a pseudo-terminal.
By convention the Return key produces CR (0x0D), and the lab plays the emulator by writing a CR to the master itself.
The VTE library behind GNOME Terminal maps `GDK_KEY_Return` to the string `"\r"` (`_vte_keymap_GDK_Return` in `src/keymap.cc`, as of 2026-11), and xterm's control-sequence reference lists the keypad Enter key as sending CR and names mode 20 "Automatic Newline (LNM)" when set and "Normal Linefeed (LNM)" when reset (XTerm Control Sequences).
No other emulator is checked here, and xterm's main Return key and newline-mode behavior were not traced to its source.
The CR arrives on the slave side in the terminal line discipline, which on Linux is `N_TTY` in `drivers/tty/n_tty.c`.
Its behavior is specified by POSIX terminal interface rules: with `ICANON` and `ICRNL` set and `IGNCR` clear, a CR is translated to NL and has the same effect as NL (POSIX.1-2024 XBD 11.1.9, special character CR).
In canonical mode, input is processed in units of lines, a line ends at NL, EOF, or EOL, a `read` does not return until a whole line has been typed or a signal has been received, and "no matter how many bytes are requested in the `read()` call, at most one line shall be returned" (POSIX.1-2024 XBD 11.1.6).

The Linux code path for the Return key (as of 2026-11, master):

- `n_tty_receive_char_special()` first handles flow control, then the signal characters (`INTR`, `QUIT`, `SUSP` raise `SIGINT`, `SIGQUIT`, `SIGTSTP` when `ISIG` is set), then maps `\r` to `\n` when `ICRNL` is on and drops it when `IGNCR` is on.
- For `\n` in canonical mode, `n_tty_receive_char_canon()` and then `n_tty_receive_handle_newline()` run: they set a bit in `read_flags` at the newline's position, queue the byte with `put_tty_queue()`, publish the new line boundary with `smp_store_release(&ldata->canon_head, ldata->read_head)`, send `SIGIO` to async readers, and wake sleepers on `read_wait` with `EPOLLIN | EPOLLRDNORM`.
- Echo is separate: when `ECHO` is set the NL is echoed through the output path, and with `OPOST` and `ONLCR` it reaches the master as CR NL.
  The lab shows the echo of `ls` plus Enter as `ls\r\n`.
- `input_available_p()` defines readability in canonical mode as `canon_head != read_tail`, so typed-but-unterminated text is not readable.
  The lab asserts `readable_before_enter=0 readable_after_enter=1`.
- `canon_copy_from_read_buf()` copies only up to the next set bit in `read_flags`, which is the mechanism behind "one line per `read(2)`".
  The lab queues two lines and the first `read` returns 2 bytes (`a\n`), the second returns 2 bytes (`b\n`).
- `N_TTY_BUF_SIZE` is 4096, and `n_tty_receive_buf_common()` reserves one byte (`room--`), so a canonical line keeps at most 4095 data bytes: once the buffer is full with no pending newline, each further character overwrites the last slot (`ldata->read_head--` in the overflow branch), excess characters are lost (the comment in the code says they "will be beeped"), and Enter still completes the line.
  Measured in the shell matrix's Debian image (Linux 7.2.12, 2026-11-29): 5000 typed bytes followed by a CR read back as one 4096-byte line ending in NL.
  POSIX leaves the behavior past `MAX_CANON` implementation-defined (XBD 11.1.6).
- A reader that is not in the terminal's foreground process group is stopped before it can consume the line: `n_tty_read()` calls `job_control()`, which calls `__tty_check_change(tty, SIGTTIN)`.
  That function sends `SIGTTIN` to the reader's process group, or returns `EIO` if the signal is ignored or the group is orphaned (`drivers/tty/tty_jobctrl.c`).

Two consequences are worth stating plainly.
First, Ctrl-D is not an "EOF byte"; in canonical mode it makes the queued partial line readable without a newline, and at the start of a line it makes `read` return 0 (POSIX.1-2024 XBD 11.1.9, EOF; the lab asserts `partial_bytes=1 partial=x then_bytes=0`).
Second, if `ICRNL` is cleared, a CR is an ordinary byte that does not complete a line, and only a literal NL (Ctrl-J) does: the lab asserts `readable_after_cr=0 readable_after_nl=1 bytes=4 data=ls\r\n`.

### 2. Line reading: canonical shells versus readline

A shell that reads the terminal itself (dash without its editor, `sh` in a minimal container) sits in `read(2)` on the tty in canonical mode and gets one line per call.
In dash 0.5.12, `preadfd()` in `src/input.c` calls `read(parsefile->fd, buf, IBUFSIZ - 1)` where `IBUFSIZ` is `BUFSIZ + 1`; the same function has an `#ifndef SMALL` branch that takes the line from libedit (`el_gets`) when an editor is enabled, so "dash has no line editing" is only true of builds and settings that leave that branch off.

Bash with readline does something different, and it is the case most people actually type into.
`yy_readline_get()` in `parse.y` first calls `give_terminal_to(shell_pgrp, 0)` when job control is on, installs a `SIGINT` handler, then calls `readline(prompt)`.
Readline prepares the terminal in `prepare_terminal_settings()` in `lib/readline/rltty.c`: it clears `ICANON` and `ECHO`, clears `ICRNL` and `INLCR` ("Make sure we differentiate between CR and NL on input"), leaves `ISIG` on, and sets `VMIN` to 1 and `VTIME` to 0 (bash-5.3 `lib/readline/rltty.c`, `prepare_terminal_settings`).
So under readline the kernel's Enter handling is bypassed entirely: the CR byte reaches readline as a key, the key is bound to `accept-line` (bash(1): "accept-line (Newline, Return)"), and `rl_newline()` in `lib/readline/text.c` sets `rl_done = 1` and, if echoing, calls `_rl_update_final()` to move to a new line.
The same function never touches `c_oflag`, so output processing such as `OPOST` and `ONLCR` stays as found; only an AIX build forces `OPOST|ONLCR` on (`setopost()` in `rltty.c`, under `#if defined (_AIX)`).
Readline then restores the saved terminal settings when `readline()` returns (`rl_deprep_term_function` at the teardown in `readline.c`), so the command you run sees ordinary canonical settings.
The `accept-line` documentation adds that a non-empty accepted line is added to the history according to `HISTCONTROL` and `HISTIGNORE`.

`yy_readline_get()` appends the newline that readline strips (`current_readline_line[line_len++] = '\n'`) and then feeds the line to the lexer one character at a time through `yy_getc()`.

POSIX also constrains how a shell reads a non-terminal standard input.
"When the shell is using standard input and it invokes a command that also uses standard input, the shell shall ensure that the standard input file pointer points directly after the command it has read when the command begins execution" (POSIX.1-2024 XCU sh, INPUT FILES).
On a terminal the line discipline gives this for free, because one `read` returns one line.
On a pipe the shell must not read ahead, and bash implements that by buffering an unseekable descriptor with a buffer of 1 byte: `fd_to_buffered_stream()` in `input.c` sets `size = (fd_is_seekable (fd)) ? min (sb.st_size, MAX_INPUT_BUFFER_SIZE) : 1`.
Non-interactive shells also have no prompt and no editor; every later stage is the same.

### 3. History expansion and the history list (bash)

Before the lexer sees the line, bash does history expansion.
In `shell_getc()` in `parse.y`, when `remember_on_history` is set and the line is non-empty, bash records whether the current quoting delimiter is a single or double quote in `history_quoting_state` and calls `pre_process_line(shell_input_line, 1, 1)` from `bashhist.c`.
`pre_process_line()` runs `history_expand()` when history expansion is enabled, prints the expanded line if it changed, and adds the line to the history list ("If ADDIT is non-zero the line is added to the history list after history expansion").
So the history entry exists before the command runs, which is why a command that crashes or hangs the shell is still recallable, and why `!` is expanded before any quoting is parsed.
bash(1) states the quoting rule: "Only backslash (`\`) and single quotes can quote the history expansion character, but the history expansion character is also treated as quoted if it immediately precedes the closing double quote in a double-quoted string."

### 4. Tokenizing, aliases, and the complete command

POSIX defines the shell as reading input "in terms of lines" and parsing "two major modes: ordinary token recognition and processing of here-documents" (POSIX.1-2024 XCU 2.3).
Alias substitution happens at token recognition on a token that could be a command name, and is deliberately lazy: "An implementation may defer the effect of a change to an alias but the change shall take effect no later than the completion of the currently executing complete_command" (POSIX.1-2024 XCU 2.3.1).
So `alias x=...; x` on one line cannot be relied on to see the alias, and an alias is already expanded before expansion, redirection, or search exist.

The grammar unit that triggers execution is the `complete_command` (POSIX.1-2024 XCU 2.10).
If Enter arrives while the grammar still needs input - an unclosed quote, an `if` without `fi`, a trailing `|` or `&&`, a here-document body - the shell prompts with `PS2` and reads another line (bash: `prompt_again()` in `parse.y` selects `ps2_prompt`).
The lab types `echo 'one`, Enter, `two'`, Enter into an interactive shell and shows the output `one\r\ntwo\r\n`, which proves the first Enter did not run anything.
The whole complete command is parsed before any of it runs, so `echo a; )` prints nothing and exits 2 in a non-interactive bash 5.3 and dash on the measurement host, whereas the same two commands on two stdin lines print `a` first (the shell parses and runs line 1 before reading line 2).
A syntax error in a non-interactive shell makes it exit; an interactive shell "shall not exit" and "shall not perform any further processing of the command in which the error occurred" (POSIX.1-2024 XCU 2.8.1).

Deeper treatment of token rules and the bash parser is in [[Token-Recognition]], [[Shell-Grammar]], and [[The-Bash-Parser]].

### 5. Bash's read-execute loop

`reader_loop()` in `eval.c` is the heart of an interactive bash:

1. `read_command()` (arms `TMOUT` if set) calls `parse_command()`.
2. `parse_command()` first runs pending traps, then, if interactive, `notify_and_cleanup()` (job-status notices) and `execute_prompt_command()` (`PROMPT_COMMAND`), and only then `yyparse()`, which prompts and reads (bash-5.3 `eval.c`, `parse_command`).
3. If a command was parsed and the shell is interactive with `PS0` set, `decode_prompt_string()` expands `PS0` and prints it to stderr: "displayed by interactive shells after reading a command and before the command is executed" (bash(1)).
4. `execute_command(current_command)` runs it, and the loop repeats.

`execute_command_internal()` dispatches `cm_simple` to `execute_simple_command()` and, if a child was made, calls `wait_for(last_made_pid, 0)` (`execute_cmd.c`).

### 6. Expansion, redirection, and command search

For a simple command POSIX fixes the order (POSIX.1-2024 XCU 2.9.1.1): words that are assignments or redirections are set aside; the remaining words are expanded left to right and the first resulting field is the command name; then redirections are performed; then assignments are expanded and applied (steps 3 and 4 may swap for special built-ins or an empty command name).
The lab proves the observable consequence: a command substitution in an argument runs even though the command's redirection then fails, and because the open fails, the command (`touch` creating a marker file) never ran.
The order matters for diagnostics too: in the run on the macOS host, `$(note_expansion)` printed `expanded-first` before the shell's "No such file or directory" (the test asserts only that `expanded-first` appears at all, which already proves the substitution ran before the failed open stopped the command).
Bash's `execute_simple_command()` calls `expand_words()` before it looks up functions and builtins, in the same order.

Command search for a name without a slash (POSIX.1-2024 XCU 2.9.1.4) is: special built-in, then function, then intrinsic utility, then `PATH`; a found location "may" be remembered "unless the PATH variable has been the subject of an assignment".
The lab's `search` mode runs the lookup in the current shell (not a command substitution, which would discard the hash) and proves `first_path_entry=from-bin1`, then, after assigning `PATH` with the directories swapped, `after_path_assignment=from-bin2`, then `function_beats_path=from-function` and `command_skips_function=from-bin2`.
Bash's `search_for_command()` in `findcmd.c` consults the hash table (`phash_search`) unless `PATH` is in the temporary environment, a name containing a slash is never looked up, and a hashed path is re-validated with `file_status()` only in POSIX mode or when `check_hashed_filenames` is set.
Dash's `find_command()` is called from `evalcommand()` in `eval.c`, and `CMDUNKNOWN` sets status 127 there.
See [[Command-Search-and-PATH]], [[Command-Hashing]], [[Special-Built-ins-versus-Utilities]], and [[Expansion-Order]].

### 7. The fork

For builtins and functions the shell executes in its own process: redirections are applied, the builtin runs, redirections are undone.
This is the entire reason `cd`, `export`, `exit`, `read`, and `ulimit` are built in: a child could not change the parent's directory or environment.
Everything else is an external command and needs a child.

Bash: `execute_disk_command()` calls `search_for_command()` and then `make_child()` in `jobs.c`, unless `nofork` applies (below).
`make_child()` blocks `SIGCHLD`, `SIGINT`, and `SIGTERM`, calls `fork()` (retrying with exponential sleep on `EAGAIN`), and then:

- In the child, with job control on: sets `pipeline_pgrp` to its own pid if it is the first process, picks default or ignored job-control signals, calls `setpgid(mypid, pipeline_pgrp)`, and then, for a foreground job, `give_terminal_to(pipeline_pgrp, 0)`.
  The source comment says setting the process group must precede touching the terminal's process group "This is mandated by POSIX".
- In the parent: also `setpgid(pid, pipeline_pgrp)`, with the comment that it is "done on the recommendation of the Rationale section of the POSIX 1003.1 standard ... to avoid possible race conditions", and a comment warning not to call `give_terminal_to` in the parent.
  Both sides call `setpgid` because either could run first, and a child that has not yet been placed would receive the terminal's `SIGINT` along with the shell.
- `give_terminal_to()` blocks `SIGTTOU`, `SIGTTIN`, `SIGTSTP`, and `SIGCHLD` around `tcsetpgrp(shell_tty, pgrp)`, because a background process group calling `tcsetpgrp` is sent `SIGTTOU` unless it blocks or ignores it (POSIX.1-2024 `tcsetpgrp`).

Dash: `evalcommand()` in `eval.c` calls `vforkexec()` for an external command unless `EV_EXIT` is set without traps, in which case it calls `shellexec()` directly and does not fork at all.
`vforkexec()` in `jobs.c` calls `vfork()`; `forkchild()` calls `setpgid(0, pgrp)` and, for `FORK_FG`, `xtcsetpgrp(ttyfd, pgrp)`; `forkparent()` calls `setpgid(pid, pgrp)` ("This can fail because we are doing it in the child also").
So the bash and dash designs agree on the invariant (child group set from both sides, child takes the terminal) and differ in `fork` versus `vfork`; see [[Posix-Spawn-and-Vfork]] and [[The-Fork-Decision-and-Exec-Optimization]].

The lab checks the invariant from outside.
An interactive shell on a pty runs `pty-enter fgreport`, which prints `fg: pid=P pgrp=G tpgrp=T`, and the test asserts `G == T` (the command is in the terminal's foreground group) and, for every shell except posh, `G == P` and `G` differs from the shell's own pid (the command leads a new group).
posh has no job control, so the command stays in the shell's group.

What the child does before `execve` in bash (`execute_disk_command()`): resets terminating signals and traps (`restore_original_signals()`), re-arms async-job signal handling, closes bookkeeping descriptors, `do_piping()`, and only then `do_redirections()`; if that fails the child `exit`s with status 1.
"Command not found" is also detected in the child: the source comment says "We have to make the child before we check for the non-existence of COMMAND, since we want the error messages to be redirected", so `nosuchcmd 2>/dev/null` prints nothing, and the `command_not_found_handle` hook function also runs in the child with job control turned off.

### 8. `execve`: user-space search, then the kernel

User space picks the path.
Dash's `shellexec()` walks `PATH` with `padvance()` calling `tryexec()` on each candidate and maps the final `errno` to a status: `ENOENT`, `ENOTDIR`, `ELOOP`, `ENAMETOOLONG` give 127, everything else gives 126 (`src/exec.c`).
Bash's `shell_execve()` reports 127 for `ENOENT` and 126 for other failures, and prints "is a directory" or the `errno` text.
POSIX requires the same split: not found is 127, found but not executable is 126 (POSIX.1-2024 XCU 2.8.2); the lab asserts `not_found=127` and `not_executable=126` in every shell.

The kernel side, in `fs/exec.c` (as of 2026-11):

- `do_execveat_common()` counts and copies the strings, calling `bprm_stack_limits()` first, then `copy_strings()` for the environment and then the arguments, then `bprm_execve()`.
  `bprm_stack_limits()` limits the strings to the smaller of three quarters of `_STK_LIM` and a quarter of the stack rlimit, with a floor of `ARG_MAX`, matching execve(2).
- `exec_binprm()` loops over `search_binary_handler()`; a handler that rewrites the program (the script handler) sets `bprm->interpreter` and the loop runs again, and `depth > 5` returns `ELOOP` (the source comment: "This allows 5 levels of binfmt rewrites before failing hard").
  That matches execve(2)'s "limit of four recursions" of an interpreter that is itself a script: the original script plus four script interpreters is five rewrites, and a chain of five `#!` scripts ending in `/bin/echo` ran while six failed with "Too many levels of symbolic links" (`ELOOP`), measured in the shell matrix's Debian image on Linux 7.2.12, 2026-11-29.
- `begin_new_exec()` does `de_thread()`, `exec_mmap()`, `flush_signal_handlers()`, and `close_cloexec_files()` for `FD_CLOEXEC` descriptors; the pid and open descriptors survive, caught signals revert to default, and ignored signals stay ignored, which is why a shell started with `SIGINT` ignored passes that to its children (execve(2): "the dispositions of any signals that are ignored or set to the default are left unchanged"; see [[Signals-Dispositions-Masks-and-Delivery]] and [[Close-on-Exec-and-Descriptor-Inheritance]]).

`#!` scripts are handled by `load_script()` in `fs/binfmt_script.c`.
It requires `#` and `!` as the first two bytes of the first `BINPRM_BUF_SIZE` (256) bytes, finds the end of the line, trims trailing blanks, takes the interpreter name, and treats the rest of the line as at most one argument; it then splices in the interpreter, the optional argument, and the script's path before the original arguments.
execve(2): "interpreter [optional-arg] path arg...", the limit is 255 characters since Linux 5.1 (127 before), and on Linux "the entire string following the interpreter name is passed as a single argument".
The lab uses `#!/bin/echo` so that the interpreter's output is the proof: the script `shebang-script` run with `one 'two words'` prints `<dir>/shebang-script one two words`, which is `/bin/echo` receiving the script path as its first argument.
POSIX itself says that if the first line of a shell script starts with `#!`, "the results are unspecified" (POSIX.1-2024 XCU 2.1), which is why `#!` support is a kernel feature that shells must work around on systems without it (bash's `execute_shell_script()` in `execute_cmd.c` exists for kernels lacking `HAVE_HASH_BANG_EXEC`).

### 9. `ENOEXEC`: when the kernel gives up, the shell takes over

If no binary format accepts the file, `execve` fails with `ENOEXEC`.
POSIX requires the shell to run the file as a script: "the shell shall execute a command equivalent to having a shell invoked with the pathname resulting from the search as its first operand", with an optional heuristic to refuse binary files with status 126 (POSIX.1-2024 XCU 2.9.1.6).
Implementations differ in who the interpreter is, and this is the most portable-looking trap in the whole sequence:

- Bash does it in the already-forked child: `shell_execve()` reads up to `HASH_BANG_BUFSIZ` (128) bytes, runs `check_binary_file()` (a binary file gives `EX_BINARY_FILE`, "cannot execute binary file"), and otherwise rewrites `args` to `shell_name`, the file, and its arguments and runs the script in itself.
  So the script runs under bash, whatever `/bin/sh` is.
- Dash's `tryexec()` retries `execve` with `_PATH_BSHELL` as the interpreter: `*argv-- = cmd; *argv = cmd = path_bshell; goto repeat;`.
  So the script runs under `/bin/sh`.
- Zsh's `zexecve()` in `Src/exec.c` also runs a binary check and then calls `execve("/bin/sh", ...)`.
- glibc's `execvp` family does the same (exec(3): "these functions will execute the shell (/bin/sh) with the path of the file as its first argument"), and the plain `execve(2)` does not, so a program that calls `execve` directly gets `ENOEXEC` ("Exec format error") for a file the interactive shell happily ran.

The lab's `enoexec` mode writes an executable file with no `#!` line that prints which shell family is running it, and asserts per family: under bash it prints `bash`; under dash, zsh, and `zsh --emulate sh` it prints exactly what `/bin/sh` itself prints (on the measurement host `/bin/sh` is bash 3.2, so dash printed `ran:bash` while its own marker was empty); for ksh93, mksh, yash, posh, and BusyBox ash it only asserts that the file ran.
The dash arm discriminates only on a host where `/bin/sh` is not dash: on Debian both markers are empty, so the assertion passes whether dash runs the file itself or hands it to `/bin/sh`, and the `tryexec` source is the evidence there.

### 10. Wait, status, and getting the terminal back

The parent calls `wait_for()` (bash `jobs.c`), which drives `waitchld()` and `waitpid`.
The status conversion is POSIX.1-2024 XCU 2.8.2: not found 127; found but not executable 126; killed by a signal "greater than 128", identifying the signal "in an implementation-defined manner" and explicitly allowing values above 255; otherwise `WEXITSTATUS`.
Bash's `process_exit_status()` is `128 + WTERMSIG(status)` for a signalled child, else `WEXITSTATUS`.
The lab kills a child with `SIGKILL` (9) and asserts 137 in bash, zsh, dash, BusyBox ash, mksh, and posh, 265 (256 + 9) in ksh93, and 393 (384 + 9) in yash; those arms follow the shell matrix's recorded behavior for each family and are asserted exactly.
See [[Exit-Status-and-Wait-Status]].

When a foreground job ends, POSIX requires: "When a foreground job terminates, or becomes a suspended job (see below), if the shell has a controlling terminal it shall set the foreground process group ID associated with the terminal to the process group ID of the shell" (POSIX.1-2024 XCU 2.11).
Bash does this in `wait_for()`: `give_terminal_to(shell_pgrp, 0)` unless the job was async or the shell is a subshell.
It also manages terminal modes around the job: after a normal exit it calls `get_tty_state()` (so a program that deliberately changed settings keeps them), but if the child was killed by a signal or stopped it calls `set_tty_state()` to restore the settings saved before the job ran, and after a foreground job killed by `SIGINT` it prints a newline "to compensate for the kernel printing the ^C without a trailing newline".

Back at the top of the loop, `parse_command()` runs `notify_and_cleanup()` and `PROMPT_COMMAND`, `PS1` is expanded using the fresh `$?`, and the cycle starts again.

### 11. What is different when Enter is not a keystroke

- A script file or `-c` string skips the line discipline, the line editor, history expansion, and the prompt, but not parsing, expansion, search, fork, exec, or wait.
- A shell reading commands from a pipe must not read ahead, per the stdin rule in section 2; this is why `curl URL | sh` can start executing the first commands of a partial download.
- A pasted block without bracketed paste arrives as if typed: each embedded newline is an Enter and runs the line before the next one is read.
  Readline can wrap pastes: bash(1) documents `enable-bracketed-paste` (default On) as "readline configures the terminal to insert each paste into the editing buffer as a single string of characters, instead of treating each character as if it had been read from the keyboard".
  See [[Readline-and-inputrc]] and [[Terminal-Escape-Injection]].

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Canonical line buffer in the kernel | `N_TTY_BUF_SIZE` 4096 bytes; at most 4095 data bytes of a line are kept (`room--`), and the newline still completes it (5000 typed bytes plus CR read back as 4096 bytes) | Linux `drivers/tty/n_tty.c`, master, as of 2026-11; measured in the shell matrix's Debian image, Linux 7.2.12, 2026-11-29 |
| Lines returned per canonical `read(2)` | 1 | POSIX.1-2024 XBD 11.1.6; lab `two-lines` asserts 2 bytes then 2 bytes |
| Readline raw-mode settings | `ICANON`, `ECHO`, `ICRNL`, `INLCR` cleared; `VMIN` 1, `VTIME` 0 | bash-5.3 `lib/readline/rltty.c`, `prepare_terminal_settings` |
| `#!` line limit | 255 characters since Linux 5.1 (127 before); `BINPRM_BUF_SIZE` 256 | execve(2); `include/uapi/linux/binfmts.h`, as of 2026-11 |
| Longest single argv or environment string | `MAX_ARG_STRLEN` = 32 pages (131072 bytes with 4 KiB pages) | execve(2); `include/uapi/linux/binfmts.h` |
| Total argv plus environment | the smaller of 3/4 of `_STK_LIM` (8 MiB) and 1/4 of the soft stack limit, never below 32 pages | execve(2); `fs/exec.c`, `bprm_stack_limits` |
| `ARG_MAX` on the macOS measurement host | 1048576 (`getconf ARG_MAX`) | measured by hand on macOS 27.3 (Darwin 27.3.0, arm64), 2026-11-28 |
| Soft stack limit on that host | 8176 KiB (`ulimit -s`) | measured by hand, same host |
| Bash script-sample buffer for `ENOEXEC` handling | `HASH_BANG_BUFSIZ` 128 | bash-5.3 `execute_cmd.c` |
| Bash buffer for an unseekable stdin script | 1 byte | bash-5.3 `input.c`, `fd_to_buffered_stream` |
| Exit status for not found, not executable | 127, 126 | POSIX.1-2024 XCU 2.8.2; lab `status` mode, all shells |
| Exit status after `SIGKILL` | 137 (most shells), 265 (ksh93), 393 (yash) | lab `status` mode per family arm; shell matrix |
| Binfmt rewrite depth | 5 rewrites: a chain of five `#!` scripts runs, six fail with `ELOOP`; execve(2)'s "four recursions" (since 2.6.28) counts the interpreter scripts after the first script, so the two agree | `fs/exec.c` `exec_binprm()` ("This allows 5 levels of binfmt rewrites"), as of 2026-11; execve(2); measured in the shell matrix's Debian image, Linux 7.2.12, 2026-11-29 |
| Keystroke to readable line | not readable before Enter, readable after (3 bytes for `ls` plus Enter) | lab `line icrnl` run on macOS 27.3, 2026-11-28 |

## Portability

Cells are either asserted by the lab (the `bats` file in the lab directory, run once on the macOS host with bash 5.3.15, `/bin/bash` 3.2.57, `sh` (bash 3.2 in POSIX mode), dash 0.5.13.5 from Homebrew, zsh 5.9.2 native and `--emulate sh`, and macOS `ksh` 93u+ 2012-08-01), quoted from a cited source, or marked "not asserted".

| Behavior | POSIX | bash 3.2 and 5.3 | zsh (native and `--emulate sh`) | dash | ksh93, mksh, yash, posh, BusyBox ash |
|---|---|---|---|---|---|
| Interpreter for an executable file with no `#!` line | A shell invoked with the file as first operand (XCU 2.9.1.6) | Itself (lab on 3.2 and 5.3; 5.3 `shell_execve`) | `/bin/sh` (lab; `zexecve`) | `/bin/sh` (lab; `tryexec`) | The file runs (lab); which interpreter runs it is not asserted |
| Redirection opened after word expansion, and a failed open means the command never ran | Required order (XCU 2.9.1.1) | Yes (lab on 3.2 and 5.3) | Yes (lab) | Yes (lab) | Yes: the same assertion covers every family; run here only on ksh93u+ 2012, the other families not run (lab checks paused) |
| Where an external command's redirections are opened | Unspecified | In the forked child, by `do_redirections()` after `make_child()` (source) | not asserted | In the shell before the fork, by `redirectsafe()`, and popped afterward (source) | not asserted |
| Status of a child killed by `SIGKILL` | Greater than 128, implementation-defined (XCU 2.8.2) | 137 (lab) | 137 (lab) | 137 (lab) | ksh93 265, yash 393 (lab arms); mksh, posh, BusyBox ash 137 (lab arms, from the shell matrix) |
| Foreground command in its own group and owning the terminal | Required with `-m`, default for interactive shells (XCU 2.11) | Yes (lab) | Yes (lab) | Yes (lab) | posh: no job control, the command stays in the shell's group (lab arm; posh has no `-m` option even on a terminal, shell matrix); others: yes (lab arm; ksh93u+ 2012 run here, the rest not run) |
| Fork primitive for an external command | Unspecified | `fork()` in `make_child` (source) | not asserted | `vfork()` in `vforkexec` (source) | not asserted |
| Last command of `sh -c 'a; b'` | Unspecified | Execs `b` in place in 5.3 (measured here: the child's `$PPID` is the shell's own parent); bash 4.4 and older fork (shell matrix) | Execs in place (measured here) | Version-dependent: Homebrew dash 0.5.13.5 and macOS `/bin/dash` exec in place (measured here, `ps -o comm= -p $$` prints `ps`); Debian's dash 0.5.12-12 forks (measured in the shell matrix's Debian image, 2026-11-29: `/proc/$$/comm` reads `dash`), although 0.5.12's `evalcommand` skips the fork when `EV_EXIT` is set and no traps exist; whether `evalstring()` passes `EV_EXIT` to the last command depends on `parser_eof()`, which this note does not trace | ksh93u+ 2012 execs in place (measured here); yash and BusyBox ash exec, mksh and posh fork (shell matrix) |
| Command-not-found message is subject to the command's redirections | Shell prints it, status 127 (XCU 2.9.1.4) | Yes: printed by the forked child after `do_redirections()` (source) | not asserted | Yes: `redirectsafe()` runs before `find_command()` in `evalcommand()` (source) | not asserted |

Utilities used by the lab: `/bin/echo` as a `#!` interpreter (present on macOS, where the lab ran it, and as a coreutils or BusyBox applet path elsewhere; the matrix decides), `touch`, `chmod`, `mkdir`, `cat`, `sed`, `grep -qx` (all POSIX options), and `ps` is not used.
The pty probe uses `posix_openpt`, `grantpt`, `unlockpt`, `ptsname`, `setsid`, and `ioctl(TIOCSCTTY)`, which exist on Linux and macOS and are the same calls as in the sibling note [[Pseudo-Terminals]].

## Worked example

The lab is [lab](../labs/25-what-happens-when-you-press-enter/).
It has three parts: `pty-enter.c`, a C program that plays the terminal emulator on a pty; `enter-probe.sh`, a shell script with one mode per stage; and `test.bats`, which asserts every line shown below per shell family.

Simplified excerpt of `pty-enter.c`, mode `line icrnl`: type `ls`, check nothing is readable, press Enter by writing CR to the master, then read the slave.

```c
write_all(master, "ls", 2);
before = wait_readable(slave, 400);   /* 0: no newline yet */
write_all(master, "\r", 1);           /* the Return key */
after = wait_readable(slave, 2000);   /* 1: ICRNL made it NL, the line is complete */
n = read(slave, buf, sizeof buf);     /* 3 bytes: "ls\n" */
```

Simplified excerpt of `enter-probe.sh`, mode `status` (the status comes from the wait status or from the search):

```sh
/bin/sh -c 'exit 7'
printf 'exit_code=%s\n' "$?"
nosuchcommand-enter-probe 2>/dev/null
printf 'not_found=%s\n' "$?"
: >"$dir/not-executable"
"$dir/not-executable" 2>/dev/null
printf 'not_executable=%s\n' "$?"
/bin/sh -c 'kill -KILL $$'
printf 'killed_by_sigkill=%s\n' "$?"
```

Output captured on the macOS host (bash 5.3.15, 2026-11-28), `<dir>` standing for the scratch directory:

```text
$ pty-enter line icrnl
readable_before_enter=0 readable_after_enter=1 bytes=3 data=ls\n echo=ls\r\n
$ pty-enter line no-icrnl
readable_after_cr=0 readable_after_nl=1 bytes=4 data=ls\r\n
$ pty-enter line two-lines
first_bytes=2 first=a\n second_bytes=2 second=b\n
$ pty-enter line eof
partial_bytes=1 partial=x then_bytes=0

$ pty-enter run 'echo $((6*7))\rexit\r' bash --norc --noprofile -i
child=93745
status=exit:0
transcript=ep> echo $((6*7))\r\n42\r\nep> exit\r\nexit\r\n

$ pty-enter run "echo 'one\rtwo'\rexit\r" bash --norc --noprofile -i
status=exit:0
transcript=ep> echo 'one\r\n> two'\r\none\r\ntwo\r\nep> exit\r\nexit\r\n

$ enter-probe.sh status <dir>       (bash 5.3.15; the shell also prints its "Killed: 9" job notice)
exit_code=7
not_found=127
not_executable=126
killed_by_sigkill=137

$ enter-probe.sh enoexec <dir>      (run by dash on a host where /bin/sh is bash 3.2)
self=
ran:bash
status=0
bin_sh=bash

$ enter-probe.sh shebang <dir>
<dir>/shebang-script one two words
status=0
```

How to read it.
The first four lines are the kernel's line discipline with no shell involved: `ICRNL` is what turns Enter into a complete line, `no-icrnl` shows that without it only a literal NL works (the `^M` symptom), and `two-lines` and `eof` show line-at-a-time delivery and what Ctrl-D really is.
The transcript lines show the typed text echoed by readline (`ep> echo ...`), the command's output (`42`), and, in the continuation case, the `> ` secondary prompt followed by the output `one` and `two` on separate lines.
The `enoexec` block shows dash handing a no-`#!` file to `/bin/sh`: dash's own marker is empty, yet the file ran under bash because `/bin/sh` is bash 3.2 on that host.

The test run on the same host, once per shell, passed all 14 tests under bash 5.3.15, `/bin/bash` 3.2.57, `sh` (bash 3.2 in POSIX mode), dash, zsh, `zsh --emulate sh`, and macOS ksh93u+ 2012-08-01; the other families in the matrix were not run here and their arms are the expected behavior from the cited sources.

## Pitfalls

> [!warning] Enter prints `^M` and nothing runs
> Trigger: a program that put the terminal in raw mode (a crashed `ncurses` program, a script that ran `stty raw` and died) leaves `ICRNL` cleared, and the shell reads the terminal in canonical mode.
> Symptom: pressing Enter echoes `^M` and the line is not delivered, because a CR is an ordinary byte without `ICRNL`; the lab's `no-icrnl` case asserts `readable_after_cr=0`.
> Fix: press Ctrl-J, which is NL and completes the line regardless of `ICRNL` (the lab asserts `readable_after_nl=1`), then run `stty sane` or `reset`.
> In scripts that change the terminal, save the state with `saveterm=$(stty -g)` and restore it in an `EXIT` trap; POSIX documents `stty -g` as "designed to facilitate the saving and restoring of terminal state from the shell level" (POSIX.1-2024 XCU stty).
> Readline-based shells re-derive the input flags at each prompt (`prepare_terminal_settings`), so Enter keeps working there; output flags such as `OPOST` are left as found, because that function never writes `c_oflag` (only an AIX build forces `OPOST|ONLCR` on, in `setopost()`), so a cleared `OPOST` still shows as a staircase of output; the lab does not test this.

> [!warning] Pasted text runs before you read it
> Trigger: pasting multi-line text into a terminal and shell that do not use bracketed paste.
> Symptom: each newline in the paste is an Enter, so every line, including a hidden trailing command, executes as soon as it arrives.
> Fix: keep `enable-bracketed-paste` on (bash(1) lists the default as On; verify it on your readline version) so the paste lands in the edit buffer; in shells without such a mode, paste into an editor first.
> The same primitive is reachable without a paste: `ioctl(TIOCSTI)` pushes bytes into the terminal's input queue as if typed, and CVE-2016-2779 (`runuser` in util-linux) and CVE-2017-5226 (bubblewrap) are sandbox escapes through it (NVD).
> Linux has a kernel switch for it: `LEGACY_TIOCSTI` in `drivers/tty/Kconfig` is `default y` with the help text saying it "continues to be used as a malicious privilege escalation mechanism", and `tiocsti()` in `tty_io.c` refuses callers without `CAP_SYS_ADMIN` when the runtime setting, the sysctl `dev.tty.legacy_tiocsti`, is 0 (as of 2026-11).

> [!warning] A script without `#!` runs under a different shell than you tested
> Trigger: an executable script with no `#!` line that works when launched from a bash prompt and uses arrays, double-bracket tests, or `local -a`.
> Symptom: launched by `make`, `cron`, `system()`, or `execvp`, it runs under `/bin/sh` (dash on Debian and Ubuntu) and fails with syntax errors; launched by a program calling `execve` directly, it fails with "Exec format error".
> Fix: always write the `#!` line; the lab's `enoexec` mode shows dash and zsh handing the file to `/bin/sh` while bash runs it itself (POSIX.1-2024 XCU 2.9.1.6, exec(3), `tryexec`, `zexecve`, `shell_execve`).

> [!warning] `2>/dev/null` hides "command not found"
> Trigger: `tool 2>/dev/null || fallback` where `tool` is missing.
> Symptom: no message at all, and a status of 127 that looks like any other failure.
> Why: bash makes the child before it reports the missing command so that the diagnostic obeys the command's redirections (the comment in `execute_disk_command()`).
> Fix: test with `command -v tool` first, and treat 126 and 127 as distinct from the tool's own failures.

> [!warning] A redirection error on a special built-in kills the script
> Trigger: `: > /read-only/file` or `export X=1 > /nonexistent/f` in a non-interactive POSIX shell.
> Symptom: the whole shell exits, where the same error on an external command or a function only fails that command; the table in POSIX.1-2024 XCU 2.8.1 lists "Redirection error with special built-in utilities" as "shall exit" for a non-interactive shell and "shall not exit" for an interactive one.
> Bash outside POSIX mode does not exit (in `execute_simple_command()` the exit is taken only `if (posixly_correct && builtin_is_special && interactive_shell == 0)`).
> Fix: prefix the special built-in with `command`, which the same table's first note says prevents the exit.

> [!warning] History expansion eats a `!` inside double quotes
> Trigger: `echo "wow!world"` typed at an interactive bash with history expansion on.
> Symptom: `!world: event not found` (or an unwanted substitution), because history expansion runs on the raw line before the parser and double quotes do not protect `!`.
> Fix: single quotes or a backslash, or `set +H`; bash(1): "Only backslash (`\`) and single quotes can quote the history expansion character".

> [!warning] `curl | sh` runs a truncated script
> Trigger: piping a download to a shell that reads and executes line by line.
> Symptom: if the connection drops, the first N commands have already run; this is a direct consequence of the no-read-ahead rule (POSIX.1-2024 XCU sh, INPUT FILES), which forces the shell to consume input only as needed.
> Fix: write the installer so that nothing runs until the last line, for example by defining `main` and calling it on the final line; or download to a file, verify, then run `sh file`.

> [!warning] An alias defined on the same line does not apply
> Trigger: `alias ll='ls -l'; ll` on one line.
> Symptom: `ll: command not found`, because alias changes may be deferred until "the completion of the currently executing complete_command" (POSIX.1-2024 XCU 2.3.1).
> Fix: define aliases on an earlier line, use a function (which takes effect when defined), or avoid aliases in scripts.

## Security and robustness

- The terminal is an input channel an attacker can write to: a program in your session can write escape sequences and `TIOCSTI` bytes that arrive as if typed, and the next Enter, which may be yours or the injected one, executes them.
  Mitigate by disabling legacy `TIOCSTI` on Linux where your workload allows (`LEGACY_TIOCSTI` kernel config and its runtime switch), never running untrusted programs in your login tty without a new session, and using bracketed paste.
- Treat `cmd | sh` as remote code execution with partial-failure semantics: the shell may run a prefix of the input.
- A job-control shell hands the terminal to the child's process group; if a hostile or buggy child leaves the terminal in a changed state, bash restores the saved settings only when the child died from a signal or stopped, and keeps them after a clean exit (`wait_for()` in `jobs.c`), so a program that exits 0 can leave the next prompt with a modified terminal.
- Command search trusts `PATH` order and the hash table: a writable directory early in `PATH`, or an empty `PATH` element, changes which program an Enter runs (see [[Command-Search-and-PATH]]); bash treats an empty `PATH` value as `.`.
- Never run `sh -c` with an interpolated string to launch a program from a service; each of the stages above (expansion, alias, search, `ENOEXEC` fallback) is an extra place where data becomes code.
  Use `execve` or `posix_spawn` with an argument vector.
- For automated input to interactive programs use a pty, as the lab does, and bound every wait, kill the session group when done, and never leave the master open: closing it hangs up the session.

## The principal's view

The decision this topic forces is where to put the boundary between the shell and the program model.
Interactive use deserves the full chain, and the chain is a coherent design: the tty layer owns line semantics and signals, the shell owns parsing and policy, the kernel owns image replacement, and job control ties them together with process groups.
For anything non-interactive, the chain is a liability whose costs are mostly invisible until they bite: a shell between a service and its child adds quoting hazards, an `ENOEXEC` fallback to an interpreter chosen by distribution, startup files, and (in bash) function import from the environment.

The trade-off is expressiveness against control.
The shell gives you pipelines, redirection, and globbing in one line; `execve` or `posix_spawn` gives you exact argv, exact environment, exact descriptors, and no parsing, at the price of writing the plumbing.
My rule: shell for orchestration of existing programs where the quoting is under your control and the script has a `#!` line and `set` options chosen deliberately; a systems language or Python's argument-vector APIs when you launch programs from untrusted input, from a long-running service, or at a rate where fork and exec cost matters.
Where cost matters, measure instead of arguing: `vfork` and `posix_spawn` avoid copying the parent's page tables, and the dash-versus-bash difference in the source is exactly that choice (see [[Posix-Spawn-and-Vfork]] and [[System-Calls-and-strace]]).

For debugging, the useful habit is to localize a fault to one hand-off.
"Enter does nothing" is the line discipline or the reader; "the command ran twice or in the wrong shell" is alias, history, or `ENOEXEC`; "wrong program ran" is search and hashing; "the terminal is a mess after the program" is the hand-back; "Ctrl-C killed my shell" is a missing `setpgid`.
Each has a one-line check, and the lab shows how to automate those checks without a human at the keyboard.

## Interview questions

> [!question] L5: Walk me through what happens between pressing Enter after `ls -l` and seeing the listing.
>
> > [!success]- Answer
> > The terminal emulator writes CR to the pty master, and the line discipline translates it to NL with `ICRNL`, echoes it, and makes the line readable.
> > The shell reads the line (a canonical `read(2)` returns one line; bash with readline accepts it in raw mode), parses a complete command, expands its words, and finds that `ls` is not a builtin or function.
> > It forks, and in the child joins a new process group, takes the terminal with `tcsetpgrp`, applies redirections, resets signals, and calls `execve`; the kernel replaces the image, keeping the pid and open descriptors.
> > The parent `waitpid`s, stores the status in `$?`, takes the terminal back, and prints the next prompt.
> >
> > Follow-up: At which point is the redirection in `ls > out` opened, and what happens if it fails?

> [!question] L5: Why must `cd` be a shell builtin?
>
> > [!success]- Answer
> > An external command runs in a forked child, and a child's working directory change dies with it.
> > The same reasoning applies to `exit`, `export`, `read`, `ulimit`, and `umask`: they change state of the shell process.
> > Command search checks for special built-ins and functions before `PATH`, so a builtin runs in the shell without a fork (POSIX.1-2024 XCU 2.9.1.4).
> >
> > Follow-up: Why is `/bin/pwd` still an executable if `pwd` is a builtin?

> [!question] L5: What do exit statuses 126, 127, and 137 mean?
>
> > [!success]- Answer
> > 127 means the command was not found, 126 means it was found but is not executable (POSIX.1-2024 XCU 2.8.2).
> > A status above 128 means death by a signal, conventionally 128 plus the signal number, so 137 is `SIGKILL` in most shells.
> > ksh93 reports 256 plus the number (265) and yash 384 plus the number (393), which is allowed because POSIX only says "greater than 128".
> >
> > Follow-up: Why does `nosuchcmd 2>/dev/null` print nothing, yet `$?` is still 127?

> [!question] L6: Predict the output of `printf 'echo a; )\n' | sh` and of `printf 'echo a\n)\n' | sh`, and say why they differ.
>
> > [!success]- Answer
> > The first prints only a syntax error and exits 2: the shell parses the whole line as one complete command before running any of it, so `echo a` never runs (measured on bash 5.3.15 and dash on the macOS host, and on Debian's dash 0.5.12); the status is the shell's choice, and on the same host zsh 5.9 exits 1 and ksh93u+ 2012 exits 3.
> > The second prints `a` and then the syntax error: the shell reads, parses, and executes line 1 before it reads line 2.
> > A non-interactive shell exits on the syntax error (POSIX.1-2024 XCU 2.8.1), so `echo b` after the `)` would not run either.
> >
> > Follow-up: What changes in an interactive shell?

> [!question] L6: Debug this script, which works from my terminal and fails in cron and in a Makefile.
>
> > ```sh
> > # backup (mode 755, no #! line)
> > files=(a b c)
> > tar -cf /tmp/b.tar "${files[@]}"
> > ```
> >
> > [!success]- Answer
> > The file has no `#!` line, so `execve` returns `ENOEXEC` and the caller's fallback picks the interpreter.
> > Your bash prompt runs it with bash (`shell_execve` runs the script in itself), while cron, `make`, and `system()` run it with `/bin/sh`, which is dash on Debian and Ubuntu, so the array assignment is a syntax error.
> > Add `#!/bin/bash` (or `#!/usr/bin/env bash`) as the first line, or rewrite it in POSIX sh; a program calling `execve` directly would see "Exec format error" instead.
> >
> > Follow-up: What does the kernel do with `#!/usr/bin/env bash`, and what is the single-argument limit on Linux?

> [!question] L6: Explain why both the parent and the child call `setpgid` on the new child, and why the child calls `tcsetpgrp`.
>
> > [!success]- Answer
> > Either process may run first after `fork`, and the child must be in its own group before the terminal's foreground group changes, or the terminal's `SIGINT` would also hit the shell.
> > Calling `setpgid` in both places closes the race; the call that comes second may fail harmlessly (dash: "This can fail because we are doing it in the child also").
> > The group must exist before `tcsetpgrp`, because setting the terminal's group to an unused group is an error.
> > Bash's `make_child()` puts `give_terminal_to` in the child and warns not to do it in the parent; `give_terminal_to()` blocks `SIGTTOU` and friends around the call, since a background group calling `tcsetpgrp` would be sent `SIGTTOU`.
> >
> > Follow-up: What breaks if the shell never returns the terminal after the child exits?

> [!question] L6: Predict the output: `/bin/sh -c 'kill -KILL $$'; echo $?` in bash, dash, ksh93, and yash.
>
> > [!success]- Answer
> > bash and dash print 137, ksh93 prints 265, and yash prints 393 (the lab asserts these exact values).
> > The child dies from `SIGKILL` (9); POSIX only requires a value greater than 128 and explicitly allows values above 255 (POSIX.1-2024 XCU 2.8.2).
> > A script that tests `[ "$?" -eq 137 ]` is therefore not portable; test `[ "$?" -gt 128 ]`.
> >
> > Follow-up: Where does a status above 255 go when the script itself calls `exit` with it?

> [!question] L7+: What exactly can go wrong when a user pastes five lines from a web page into a shell, and what are the layers of defense?
>
> > [!success]- Answer
> > Without bracketed paste, the terminal delivers the bytes as typed, so each newline in the paste is an Enter and the line runs immediately, including text hidden by CSS; readline's `enable-bracketed-paste` (default On per bash(1)) makes the terminal wrap the paste so the shell inserts it into the edit buffer instead.
> > Below the paste there is `TIOCSTI`, which injects bytes into the tty input queue as if typed; CVE-2016-2779 and CVE-2017-5226 are sandbox escapes through it, and Linux gates it with `LEGACY_TIOCSTI` and a runtime switch.
> > Defenses: bracketed paste on, review in an editor, a new session (`setsid`) or pty for untrusted code, and `TIOCSTI` disabled.
> >
> > Follow-up: How would you test that a given shell and terminal combination really brackets pastes?

> [!question] L7+: Why can `curl URL | sh` run part of a script, and how do you make an installer safe against it?
>
> > [!success]- Answer
> > The shell reads standard input incrementally and must not read ahead: POSIX.1-2024 XCU sh requires that when a command also uses standard input, the input pointer sits directly after the command that was read; bash buffers an unseekable descriptor one byte at a time (`size = ... : 1` in `input.c`).
> > So it executes each complete command as soon as it is available, and a dropped connection leaves the first commands already run.
> > Wrap the body in a function (`main() { ...; }`) and call it on the last line, so a truncated download is a syntax error before anything runs; better still, download to a file, verify a checksum, then run it.
> >
> > Follow-up: What does the no-read-ahead rule cost a shell that reads a large script from a pipe?

> [!question] L7+: Sketch the main loop of a minimal interactive shell with job control, in system calls, and name three bugs a first implementation usually has.
>
> > [!success]- Answer
> > Loop: print the prompt, `read` a line, parse, and for an external command `fork`; in the child `setpgid(0, 0)`, `tcsetpgrp` for a foreground job, reset signal dispositions, `dup2` the redirections, `execvp`; in the parent `setpgid(pid, pid)`, `waitpid(pid, &st, WUNTRACED)`, `tcsetpgrp(tty, shell_pgrp)`, translate `st` into `$?`, and restore saved terminal modes if the child died from a signal.
> > The usual bugs: the shell does not ignore `SIGINT`, `SIGTSTP`, `SIGTTIN`, `SIGTTOU` and dies with the child; the terminal's foreground group is not restored, so the shell gets `SIGTTOU` on its next write; and `SIGCHLD` or `waitpid` is mishandled so that a stopped job is treated as finished or a zombie is left.
> > Real implementations add the `setpgid` call on both sides, blocking `SIGTTOU` around `tcsetpgrp`, and retrying `fork` on `EAGAIN` (all in bash's `make_child` and `give_terminal_to`).
> >
> > Follow-up: What does your shell do for `a | b | c`, and which process group does it hand the terminal to?

> [!question] L7+: A long-running service launches helpers with `system("helper --arg=...")`; what do you change, and what does it cost?
>
> > [!success]- Answer
> > Replace it with `posix_spawn` or `fork` plus `execve` with an explicit argument vector and environment, because `system()` runs the string through `/bin/sh -c`: it parses, expands, searches `PATH`, and may fall back to `/bin/sh` for an `ENOEXEC` file, so data in the string can become code and behavior depends on which shell `/bin/sh` is.
> > The cost is that you write argument assembly, descriptor setup (`FD_CLOEXEC`, redirections), and wait handling yourself, and lose shell conveniences such as globbing and redirection operators in the command string.
> > In return you control every descriptor, signal disposition, and environment variable, and you avoid a process in the chain (bash's exec optimization for `-c` last commands only partly hides it).
> >
> > Follow-up: What do you do about SIGPIPE, descriptor inheritance, and the signal mask in the child you spawn?

## Related

Prerequisites: [[Processes-fork-exec-and-wait]], [[TTY-Line-Discipline]], [[Shell-Grammar]], [[Expansion-Order]], [[Command-Search-and-PATH]]

Next: [[Predict-the-Output-Drills]]

See also: [[Canonical-and-Raw-Mode]], [[Readline-and-inputrc]], [[Sessions-Process-Groups-and-Controlling-Terminals]], [[fg-bg-jobs-and-the-Foreground-Process-Group]], [[Job-Control-Signals]], [[Exit-Status-and-Wait-Status]], [[Command-Execution-in-execute_cmd-c]], [[The-Fork-Decision-and-Exec-Optimization]], [[Job-Table-and-SIGCHLD]], [[Command-Hashing]], [[Aliases]], [[Token-Recognition]], [[Redirection-Order-and-Semantics]], [[Simple-Commands-and-Assignment-Prefixes]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[env-and-Shebang-Tricks]], [[Pseudo-Terminals]], [[termios-and-stty]], [[Terminal-Escape-Injection]], [[History-Design]], [[Posix-Spawn-and-Vfork]], [[System-Calls-and-strace]], [[How-to-Write-a-Shell]], [[Debug-This-Script-Drills]], [[Unix-Systems-Questions]], [[Staff-Bar-for-Shell-and-Unix]]

## Further reading

- POSIX.1-2024 XCU 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative order of token recognition, expansion, redirection, command search (2.9.1.4), `ENOEXEC` (2.9.1.6), exit status (2.8.2), errors (2.8.1), and job control (2.11).
- POSIX.1-2024 XCU `sh` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html): the no-read-ahead rule for standard input and the signal behavior of interactive shells.
- POSIX.1-2024 XBD 11, General Terminal Interface (https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap11.html): canonical mode, special characters, and `ICRNL`.
- Linux `drivers/tty/n_tty.c` (https://raw.githubusercontent.com/torvalds/linux/master/drivers/tty/n_tty.c): the actual handling of CR, NL, echo, and line boundaries.
- Linux `fs/exec.c` and `fs/binfmt_script.c` (https://raw.githubusercontent.com/torvalds/linux/master/fs/exec.c): argument limits, handler loop, and the `#!` parser.
- execve(2) (https://man7.org/linux/man-pages/man2/execve.2.html) and exec(3) (https://man7.org/linux/man-pages/man3/exec.3.html): what survives an exec, interpreter scripts, and the `p` variants' `/bin/sh` fallback.
- bash 5.3 `eval.c`, `execute_cmd.c`, `jobs.c`, `parse.y` (https://sources.debian.org/data/main/b/bash/5.3-4/execute_cmd.c): the complete read-execute loop, `make_child`, `give_terminal_to`, and `shell_execve`.
- dash 0.5.12 `eval.c`, `exec.c`, `jobs.c` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c?h=v0.5.12): the compact version of the same design, with `vfork` and the `/bin/sh` fallback.
- bash(1) (https://man7.org/linux/man-pages/man1/bash.1.html): prompting (`PS0`, `PROMPT_COMMAND`), history expansion quoting, and readline's `enable-bracketed-paste`.
- NVD records for CVE-2016-2779 and CVE-2017-5226 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2016-2779): the `TIOCSTI` injection primitive in real escapes.
