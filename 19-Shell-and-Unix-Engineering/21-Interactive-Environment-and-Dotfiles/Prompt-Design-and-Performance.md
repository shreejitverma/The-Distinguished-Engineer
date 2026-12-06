---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://ftpmirror.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/var.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/lex.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://sourceforge.net/p/zsh/code/ci/master/tree/Src/prompt.c?format=raw"
  - "https://zsh.sourceforge.io/Doc/Release/Prompt-Expansion.html"
  - "https://zsh.sourceforge.io/Doc/Release/Options.html"
  - "https://zsh.sourceforge.io/Doc/Release/Functions.html"
  - "https://zsh.sourceforge.io/Doc/Release/Zsh-Line-Editor.html"
  - "https://zsh.sourceforge.io/Doc/Release/Zsh-Modules.html"
  - "https://zsh.sourceforge.io/Doc/Release/Parameters.html"
  - "https://magicant.github.io/yash/doc/interact.html"
  - "https://magicant.github.io/yash/doc/params.html"
  - "https://raw.githubusercontent.com/git/git/master/contrib/completion/git-prompt.sh"
  - "https://git-scm.com/docs/git"
  - "https://git-scm.com/docs/git-status"
  - "https://git-scm.com/docs/git-config"
  - "https://invisible-island.net/xterm/ctlseqs/ctlseqs.html"
  - "https://sw.kovidgoyal.net/kitty/shell-integration/"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-45444"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-24765"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-41815"
  - "https://raw.githubusercontent.com/mirror/busybox/master/libbb/lineedit.c"
---

# Prompt Design and Performance

> [!summary] Claim
> A prompt is a program that runs before every command, reads data other people control, and prints to your terminal, so build it as a fast, quoted, fork-free function of state that a hook computed once.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: before each command the shell expands `PS1` (decode the shell's own escapes, then parameter and command substitution), writes the result to standard error, and reads a line; bash adds `PROMPT_COMMAND` before the prompt and `PS0` after the read, zsh adds `precmd` and `preexec`.
- Rule: keep `PS1` a single-quoted string of references to variables and escapes, compute anything expensive once in a hook, and spend zero forks on the common path.
- Trap: baking data into `PS1` at assignment time (`PS1="[$PWD] "`) lets a directory or branch named `$(...)` run on the next prompt, and a `$(git status)` in `PS1` pays a fork, an exec, and a working-tree scan on every Enter.
- Portability: POSIX fixes only parameter expansion and `!` expansion; bash's backslash escapes, zsh's `%` escapes, `PS0`, and `PROMPT_COMMAND` are extensions, and a non-interactive bash unsets an inherited `PS1` while dash, zsh, and ksh93 keep it and yash replaces it with `$ `.
- When not to use it: do not turn the prompt into a dashboard, put slow or remote facts in the window title, the tmux status line, or an asynchronous widget, and never make a script depend on `PS1`.

## Mental model

```mermaid
flowchart TD
  A["reader loop<br/>needs a new command line"] --> B["pre-prompt hook<br/>bash PROMPT_COMMAND<br/>zsh precmd<br/>yash PROMPT_COMMAND"]
  B --> C["expand PS1<br/>bash: decode escapes, then substitute<br/>zsh: substitute, then decode percent escapes"]
  C --> D["write to stderr<br/>readline or zle measures the visible width"]
  D --> E["read the line<br/>PS2 for each continuation"]
  E --> F["post-read hook<br/>bash PS0<br/>zsh preexec"]
  F --> G["run the command<br/>its status becomes the question mark parameter"]
  G --> A
  X["data: PWD, branch name, hostname, last status"] -. "must stay inert" .-> C
```

The loop on the spine is the one every interactive shell runs: the reader loop asks for a line, the shell runs its pre-prompt hook, expands the prompt variable, prints it on standard error, reads the command, runs the post-read hook, executes, and loops.
The dashed arrow marks the design problem: the data that flows into the expansion step (directory names, branch names, host names, the last status) is chosen by other people, and the expansion step is a code executor.
The order inside box C is the main portability fact: bash decodes its own escapes first and quotes the data it inserts, so a directory name is not re-parsed, whereas zsh substitutes first and then interprets percent escapes, so a `%` inside a substituted value is interpreted.
Everything that costs time sits on the spine (hooks, substitutions, and whatever they fork), and it is paid once per Enter key, so the budget is per prompt, not per script.

## How it works

### What the standard fixes (POSIX.1-2024 XCU 2.5.3)

`PS1`, `PS2`, and `PS4` are specified under the User Portability Utilities option (POSIX.1-2024 XCU 2.5.3, Shell Variables).
Each time an interactive shell is ready to read a command, the value of `PS1` is subjected to parameter expansion and exclamation-mark expansion, then written to standard error.
Whether command substitution or arithmetic expansion also happens is unspecified, and the two expansions run as two passes whose order is unspecified.
Exclamation-mark expansion replaces `!` with the history file number of the next command, and `!!` is a literal `!`.
The default `PS1` is `$ `.
`PS2` is expanded when the user enters a newline before a command is complete, gets parameter expansion only (no exclamation-mark expansion), and defaults to `> `.
ksh93 and mksh do not follow that rule: both expand `PS1` but write `PS2` as stored, so `PS2='<C$(echo x)>'` prints `<C$(echo x)>` (macOS ksh93u+ 2012, Debian ksh93u+m 1.0.10, and Alpine and Debian mksh R59; lab test "PS2 is expanded each time a command line continues").
`PS4` is expanded before each line of an `xtrace` trace and defaults to `+ `.
The standard says nothing about backslash escapes, `PS0`, a pre-prompt hook, the width of the prompt, or what an inherited `PS1` means in a non-interactive shell; each of those is an implementation choice.
The prompt goes to standard error, not standard output, which is why a prompt still appears when stdout is redirected and why a script that captures stdout never sees it.
The `ENV` file and the other startup mechanics that decide when your prompt code runs belong to [[Startup-File-Decision-Table]] and [[Bash-Startup-Files-and-Modes]].

### bash: the whole cycle, in source

The cycle is spread over three files in bash 5.3.
`reader_loop` in `eval.c` calls `read_command`, which calls `parse_command` (bash-5.3 eval.c, `parse_command`).
`parse_command` runs pending traps and then, when the shell is interactive, the input is not a string, and no alias is being expanded, calls `notify_and_cleanup(-1)` under job control and `execute_prompt_command` (bash-5.3 eval.c, `parse_command`, `execute_prompt_command`).
The call to `execute_prompt_command` is guarded by `no_line_editing || (bash_input.type == st_stdin && parser_will_prompt())`, so `PROMPT_COMMAND` runs exactly when a primary prompt is about to be printed.
`execute_prompt_command` looks up `PROMPT_COMMAND`; if it is an array it runs each set element in numeric order, otherwise it runs the string, and an associative array is ignored (bash-5.3 eval.c, `execute_prompt_command`).
The array form arrived in bash 5.1 (bash-5.3 NEWS, section for 5.1); a string works in every bash.
Only after that does `yyparse` run, and the parser calls `prompt_again` when it needs more input (bash-5.3 parse.y, `prompt_again`).
`prompt_again` reads `PS1`, `PS2`, and `PS0` with `get_string_value`, decodes the current one with `decode_prompt_string(..., 1)`, and stores the result as the readline prompt (or the plain decoded prompt when line editing is off).
After the command is read and before it executes, `reader_loop` decodes `PS0`, writes it to standard error with `fprintf`, increments `current_command_number`, and runs the command (bash-5.3 eval.c, `reader_loop`).
`PS3` is the prompt of the `select` command (bash.1, `PS3`), and `PS4` is the `xtrace` prefix.
`PS0` is new in bash 4.4, and so is the `${parameter@operator}` family, whose `P` operator runs the same decoder on any string (bash-5.3 NEWS, section for 4.4; bash-5.3 subst.c, the `case 'P'` branch; `${p@P}` is a bad substitution in bash 3.2.57, measured by hand).

`decode_prompt_string` is two passes in one function (bash-5.3 parse.y, `decode_prompt_string`).
Pass one walks the string and replaces each backslash escape (`\u`, `\h`, `\H`, `\w`, `\W`, `\s`, `\$`, `\!`, `\#`, `\j`, `\l`, `\t`, `\T`, `\@`, `\A`, `\d`, `\D{format}`, `\v`, `\V`, `\a`, `\e`, `\r`, `\n`, `\\`, `\nnn`, `\[`, `\]`).
Pass two calls `expand_prompt_string(result, Q_DOUBLE_QUOTES, 0)` (bash-5.3 subst.c, `expand_prompt_string`), which expands the result as if it were inside double quotes, but only when `promptvars` is set (it is by default) or the shell is in POSIX mode.
The design detail that keeps the split safe is in pass one: when pass two will run, every escape that inserts user-influenced data wraps it with `sh_backslash_quote_for_double_quotes`, so `\u`, `\h`, `\H`, `\s`, `\w`, `\W`, and `\D{...}` produce text that survives pass two as data.
`\$` is the mirror case: for a non-root user and `promptvars` on, it emits `\$`, so that pass two turns it into a literal `$`.
Without `promptvars`, pass two is skipped and `dequote_string` is used instead.
`\w` and `\W` read the `PWD` variable instead of calling `getcwd`, with the source comment "Use the value of PWD because it is much more efficient", fall back to `getcwd` only when `PWD` is unset, abbreviate `$HOME` as `~`, and trim to `PROMPT_DIRTRIM` trailing components when it is set to a positive integer (bash-5.3 parse.y, `decode_prompt_string`, cases `w` and `W`; bash.1 `PROMPT_DIRTRIM`).
In bash 5.2 and later, `\w`, `\W`, and `\s` also pass through `sh_strvis`, which renders control bytes visibly (`^[` for ESC, `^?` for DEL, `M-x` for 8-bit bytes outside UTF-8 locales) (bash-5.3 lib/sh/strvis.c, `sh_charvis`; bash-5.3 CHANGES, bash-5.2-beta section: "Prompt string expansion now gives invisible characters in the expansion of the \w, \W, and \s escape sequences a visible representation").
`\u`, `\h`, and `\H` are quoted but not made visible, so a hostname with a control byte still reaches the terminal.
`\D{format}` is formatted by `strftime` into a 128-byte buffer (`timebuf[128]`), and an empty format means the locale's time representation (`%X`).
`\n` yields `\r\n` when readline is active and `\n` otherwise.
The whole expansion saves and restores `last_command_exit_value`, the last command-substitution pid and status, and the last argument (`$_`) around pass two, which is why a failing `$(false)` inside `PS1` does not change the `$?` your next command sees.
When pass two fails, `expand_prompt_string` returns the unexpanded string, so a syntax error in `PS1` shows up as the raw text instead of aborting the shell.

`\[` and `\]` map to `RL_PROMPT_START_IGNORE` (0x01) and `RL_PROMPT_END_IGNORE` (0x02) when readline is active (bash-5.3 lib/readline/readline.h; bash-5.3 parse.y, cases `[` and `]`).
Readline's `rl_expand_prompt` (lib/readline/display.c) hands the prompt (each line of it, for a multi-line prompt) to its helper `expand_prompt`, which walks the prompt, strips those two bytes, and counts only the bytes outside them as visible, so readline knows how many columns the prompt occupies and where it wraps.
`expand_prompt` has a short-circuit for byte-oriented prompts (`MB_CUR_MAX` of 1 or `rl_byte_oriented`) with no `0x01` byte and a length under the screen width; everything else goes through the per-character loop (bash-5.3 lib/readline/display.c, `expand_prompt`).
A color escape that is not wrapped in `\[ ... \]` is counted as visible columns, which is the cause of the classic "cursor lands in the wrong place after a long line" bug.
With `no_line_editing` the same escapes are dropped instead (bash-5.3 parse.y, cases `[` and `]`); `${q@P}` in a `bash -c` shell contained no `0x01` or `0x02` bytes (measured by hand), while an interactive bash on a pipe still used readline and printed the color bytes without the markers.

### zsh: hooks, percent escapes, and the opposite order

zsh prompt strings (`PS1` is an alias of `PROMPT`, default `%m%# `) are expanded by `promptexpand` in `Src/prompt.c` (zsh master prompt.c, `promptexpand`).
If `PROMPT_SUBST` is set, `promptexpand` first runs `parsestr` and `singsub` on the string (parameter expansion, command substitution, arithmetic expansion), saving and restoring `lastval` and the error flag so that "substitutions within prompts do not affect the command status" (zsh Options, `PROMPT_SUBST`).
Only then does it process `%` escapes (when `PROMPT_PERCENT` is set, the default in zsh mode) and `!` (when `PROMPT_BANG` is set, off by default in zsh mode).
The order is the opposite of bash, and the consequence is documented behavior: a substituted value that contains `%n` or `%F{...}` is interpreted as a prompt escape.
CVE-2021-45444 is the sharp edge of that design: in zsh before 5.8.1, "an attacker can achieve code execution if they control a command output inside the prompt, as demonstrated by a %F argument", caused by "recursive PROMPT_SUBST expansion" (NVD, CVE-2021-45444).
The escape vocabulary is documented in zsh Prompt Expansion: `%~` (directory with `~` contraction), `%n`, `%m`, `%j`, `%?` (status), `%#` (privilege), `%D{strftime}` (with `%.` for fractional seconds), `%B`/`%b`, `%F{color}`/`%f`, `%K{color}`/`%k`, and the conditional `%(x.true-text.false-text)`.
The conditional is the main performance feature: `%(?..%F{red}[%?]%f )` shows the status only when it is non-zero, with no fork and no variable, because the test character `?` is "true if the exit status of the last command was n" (zsh Prompt Expansion, section 13.3).
`%{...%}` marks literal escape sequences that do not move the cursor, and `%G` inside it declares a width, but `%F`, `%B`, and `%S` need no braces because zsh knows their width.
`psvar` is an array whose elements `%v` interpolates, which gives a hook a way to hand data to the prompt without `PROMPT_SUBST` at all (zsh Parameters, `psvar`; Prompt Expansion, `%v`).
`print -P` runs the same expander on any string, which is the zsh analogue of `${parameter@P}`.

The hooks are `precmd` ("executed before each prompt"), `preexec` ("just after a command has been read and is about to be executed", with the typed line as `$1`), `chpwd`, `periodic` (every `$PERIOD` seconds, just before a prompt), and `zshaddhistory`, each with an array form named after the function with `_functions` appended (`precmd_functions` and so on) (zsh Functions, Hook Functions).
`precmd` "[is] not re-executed simply because the command line is redrawn", whereas `zle reset-prompt` "force[s] the prompts on both the left and right of the screen to be re-expanded" (zsh Functions; zsh Zsh-Line-Editor, `reset-prompt`).
So a `$(...)` inside `PROMPT` under `PROMPT_SUBST` runs again on every redraw, and a variable written by `precmd` does not.
The lab confirms that `precmd` sees the status of the last command in `$?` and leaves it intact for the next command (lab test "zsh runs precmd"); a verifier run of the same commands under zsh 5.9 in the Debian matrix image printed `pc:3` and then `rc=3`, both natively and under `--emulate sh` (as of 2026-11).
Two zsh terminal behaviors have no bash counterpart: `PROMPT_CR` prints a carriage return before the prompt, and `PROMPT_SP` preserves a partial last line by printing an inverse-video `%` (or `#` for a privileged user) and padding to the next line, controlled by `PROMPT_EOL_MARK` (zsh Options, `PROMPT_SP`; zsh Parameters, `PROMPT_EOL_MARK`).
The `%  ^M ^M` junk visible when you pipe an interactive zsh through a non-terminal is exactly that mechanism.

For asynchronous work zsh provides `zle -F fd handler`, which "installs handler (the name of a shell function) to handle input from file descriptor fd" and calls it from the line editor when data is readable, after which `zle reset-prompt` redraws (zsh Zsh-Line-Editor, `zle -F` and `reset-prompt`).
Both primitives need a running line editor, so the lab, which drives shells over a pipe, does not exercise them.
The `zsh/datetime` module exports `EPOCHREALTIME` (a floating-point number of seconds whose "notional accuracy is to nanoseconds if the `clock_gettime` call is available and to microseconds otherwise"), and `zsh/zprof` profiles function time (`zmodload zsh/zprof` at the top of the startup file, then `zprof`) (zsh Zsh-Modules).

### dash, BusyBox ash, mksh, ksh93, yash

- dash gives `PS1` only the expansions of a double-quoted string.
  `setprompt` calls `getprompt`, which calls `expandstr(ps1val())`, and `expandstr` runs `readtoken1(..., DQSYNTAX, ...)` followed by `expandarg(&n, NULL, EXP_QUOTED)` (dash parser.c, `setprompt`, `getprompt`, `expandstr`).
  There is no backslash-escape table and no `!` expansion: dash printed `\W` and `!` literally in a hand probe, and the lab's dash arms assert the same.
  The default is `$ ` (and `# ` for uid 0) (dash var.c, the `varinit` table and the `vps1` uid check).
- BusyBox ash expands with a `PSSYNTAX` that its source comment describes as `identical to DQSYNTAX, except keeping '\$' as '\$'` (BusyBox shell/ash.c, `expandstr`, `setprompt_if`), then hands the string to the line editor when line editing is compiled in.
  When `FEATURE_EDITING_FANCY_PROMPT` is enabled the default `PS1` is `\w \$ `, and the line editor decodes the escapes in `parse_and_put_prompt` (BusyBox libbb/lineedit.c): `\u`, `\h`, `\H`, `\$`, `\t`, `\T`, `\@`, `\A`, `\w`, `\W`, `\e`, `\[`, and `\]`, among others.
  `read_line_input` still calls `parse_and_put_prompt` when standard input is not a terminal (it then reads with `fgets`), so the escapes work over a pipe too: measured in the shell matrix, BusyBox 1.37.0 ash on both Alpine and Debian printed `\W` as the directory basename on a pipe and kept `!` literal (as of 2026-11).
- mksh substitutes `!` and `!!` first and the other expansions afterwards, and the source comment gives the reason: "so ! in expanded variables are not expanded" (mksh lex.c, the `PS1` case of the prompt code).
  `mksh.1` shows the idiom of escaping `$PWD` so it is evaluated at each prompt while `${HOSTNAME:=$(hostname)}` is evaluated once at assignment time.
  `pprompt` preserves an "undocumented AT&T ksh feature": if the second character of the prompt is `\r`, the first character is a non-printing delimiter and text between two of them is not counted as width (mksh lex.c, `pprompt`).
  Measured in the shell matrix, mksh R59 (Debian and Alpine) printed `!` as the history number and `!!` as `!`, ran `$(...)` at each prompt, and left `\W` as the literal text `\W` (as of 2026-11).
- ksh93u+ (macOS `/bin/ksh`, version 2012-08-01) expands `!` to the history number and runs `$(...)` at each prompt; the lab host measured both, and the same host showed `\W` becoming `W` (the backslash is removed by the double-quote rules), so no bash-style escapes exist.
  ksh93u+m 1.0.10 on Debian behaved the same way in the shell matrix: `!` became the history number, `!!` a single `!`, `\W` became `W`, and `$(...)` ran at each prompt (as of 2026-11).
- posh 0.14.1 performs no expansion of `PS1` at all, which falls short of the POSIX requirement of parameter expansion: measured in the shell matrix, a `PS1` holding `$PWD`, `$?`, `$(echo sub)`, `!`, and `\W` was printed literally, whether inherited from the environment or assigned inside the shell (as of 2026-11).
- yash documents its own format: parameter expansion, command substitution, and arithmetic expansion first, then (outside POSIX mode) the notations `\a`, `\e`, `\j`, `\n`, `\r`, `\!`, `\$`, `\\`, `\[`, `\]`, and `\f` plus font specifiers; in POSIX mode each `!` becomes the history number and `!!` a literal `!` (yash manual, Interactive, Prompts).
  yash also has `PS1R` (a right prompt), `PS1S` (the font style of what you type), `YASH_PS1` (a prompt used only outside POSIX mode), `PROMPT_COMMAND` before each prompt, and `POST_PROMPT_COMMAND` after each line is read with the line in `$COMMAND`.
  Measured in the shell matrix with yash 2.58.1 (Alpine, `--norcfile`): `PROMPT_COMMAND` ran before every prompt, `$?` in `PS1` showed 3 after `(exit 3)` and the next `echo` still saw 3, `!` stayed literal outside POSIX mode and became the history number under `-o posix`, `\W` printed as `W`, and an exported `PS1` was replaced by the default `$ ` at startup, even in a `-c` shell (as of 2026-11).

### Where the time goes

The prompt budget is the sum of three terms: hook time, expansion time, and the time to write and redraw.
Expansion time is negligible unless the expansion forks, because parameter expansion, `\w`, and `%~` run inside the shell without creating a process.
A `$(...)` always forks a subshell, and an external command inside it adds an `execve`; the lab measures that cost directly (`prompt-bench.sh`): 500 iterations of `d=$(basename "$PWD")` took 1057, 1175, and 2064 ms in three runs of the lab on bash 5.3.15 (macOS Darwin 27.3.0, arm64, while other jobs ran on the same machine), while 500 iterations of `d=${PWD##*/}` took 14 to 19 ms best-of-three, a figure that includes starting the shell.
That is roughly 2 to 4 ms for each fork-plus-exec on this host against a few microseconds for the in-shell expansion; the ratio, not the absolute number, is the point.
The deeper costs are in what the forked program does.
`git status` has to compare the index with the working tree, and the manual lists the levers: `status.showUntrackedFiles=no` ("the fastest option"), `core.untrackedCache=true`, and `core.untrackedCache=true` plus `core.fsmonitor=true` (faster than the untracked cache alone), and it warns (`advice.statusUoption`) when enumerating untracked files "takes more than 2 seconds" (git-status, Untracked files and performance).
A prompt that runs `git status` on every Enter in a large repository therefore blocks the terminal for as long as the command takes.
`GIT_OPTIONAL_LOCKS=0` (or `git --no-optional-locks`) makes git skip "optional sub-operations that require taking a lock", for example "prevent[ing] git status from refreshing the index as a side effect", and is documented as meant for background processes that must not "cause lock contention with other operations on the repository" (git, Environment Variables); a prompt is such a process, and the contention the manual describes is a prompt's `git status` refreshing the index while the command you typed wants the index lock.
Git's own prompt helper shows the cost structure: `__git_ps1` runs `git rev-parse` once, and each opt-in feature adds processes (`GIT_PS1_SHOWDIRTYSTATE` runs `git diff --no-ext-diff --quiet` and `git diff --no-ext-diff --cached --quiet` plus a `git config` lookup, `GIT_PS1_SHOWUNTRACKEDFILES` runs `git ls-files --others ...` plus its own `git config` lookup, and `GIT_PS1_SHOWSTASHSTATE` runs `git rev-parse --verify`) (git contrib/completion/git-prompt.sh, `__git_ps1`).
Its header states the other cost lever: calling `__git_ps1` from `PROMPT_COMMAND` (bash) or `precmd` (zsh) with two arguments "for a slightly faster prompt" avoids the command-substitution subshell that the `PS1='...$(__git_ps1 ...)...'` form pays.

The practical hierarchy, from cheapest to most expensive: references to variables and `\w`/`%~`; a hook that does only in-shell work (`printf -v`, parameter expansion, `$EPOCHREALTIME` in bash 5.0 or later and zsh); a hook that runs one external command and caches the result keyed on `$PWD` and the index mtime; a command substitution in `PS1`; an uncached `git status`.
To find your own number, bracket the hook with `EPOCHREALTIME` (bash 5.0 and later: "microsecond granularity", bash-5.3 NEWS, 5.0 section; zsh: `zmodload zsh/datetime`), or use `zprof` in zsh, or `PS4` with `$EPOCHREALTIME` and `BASH_XTRACEFD` to trace a whole startup file, which [[xtrace-PS4-and-BASH_XTRACEFD]] covers in depth.
The cost of forking in general is the subject of [[Fork-Avoidance]] and [[The-Fork-Decision-and-Exec-Optimization]].

### The terminal side: titles, marks, and what a prompt may emit

Prompts and hooks commonly emit operating system commands to the terminal.
`OSC 0 ; text BEL` sets the icon name and window title and `OSC 2 ; text BEL` sets the window title (xterm ctlseqs, "OSC Ps ; Pt BEL", `Ps = 0` and `Ps = 2`).
kitty's shell integration is a worked example of the hook approach: its zsh script appends a function to `precmd_functions`, defers initialization to the first `precmd` because "Oh My Zsh and many other configs remove zle-line-init and zle-line-finish hooks", and tracks whether an `OSC 133` mark has been written ("0: no OSC 133 [AC] marks have been written yet") (kitty, Shell integration, Notes for shell developers).
Anything you put in a title or a mark is data written to the terminal, so the rules of [[Terminal-Escape-Injection]] apply to it; the syntax is in [[Escape-Sequences-ECMA-48-and-xterm]] and [[terminfo-and-tput]], and the line editor that consumes the width markers is in [[Readline-and-inputrc]].

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Default `PS1`, `PS2`, `PS4` (POSIX) | `$ `, `> `, `+ ` | POSIX.1-2024 XCU 2.5.3 |
| Default bash `PS1` | `\s-\v\$ ` | bash 5.3 bash.1, `PS1` (as of 2026-11) |
| Default zsh `PS1`, `PS2` | `%m%# `, `%_> ` | zsh Parameters, `PS1`, `PS2` (as of 2026-11) |
| Default dash `PS1` | `$ `, and `# ` for uid 0 | dash var.c, `varinit` table and the `vps1` uid check |
| Default BusyBox ash `PS1` | `\w \$ ` when `FEATURE_EDITING_FANCY_PROMPT` is built in, else `$ ` (`# ` for root) | BusyBox ash.c, `varinit` setup |
| Readline invisible-text markers | `0x01` starts, `0x02` ends | bash 5.3 lib/readline/readline.h, `RL_PROMPT_START_IGNORE`, `RL_PROMPT_END_IGNORE` |
| bash `\D{...}` output buffer | 128 bytes (`timebuf[128]`) | bash 5.3 parse.y, `decode_prompt_string` |
| bash `\w` length bound | `PATH_MAX - 1` | bash 5.3 parse.y, `decode_prompt_string` |
| `PS0` introduced | bash 4.4 | bash 5.3 NEWS, 4.4 section |
| `PROMPT_COMMAND` as an array | bash 5.1 | bash 5.3 NEWS, 5.1 section |
| `EPOCHREALTIME` | bash 5.0, microsecond granularity | bash 5.3 NEWS, 5.0 section; bash.1 |
| `PROMPT_DIRTRIM` | bash 4.0 | bash 5.3 NEWS, 4.0 section |
| `\w` shows control bytes visibly | bash 5.2 | bash 5.3 CHANGES, bash-5.2-beta section; lab test "control bytes" (bash 5.3.15 and 3.2.57) |
| `git status` untracked-scan warning | after 2 seconds (`advice.statusUoption`) | git-status manual (as of 2026-11) |
| Prompt expansions per printed prompt | equal to the number of prompts printed | lab test "runs once for every prompt" (bash 5.3.15 only) |
| 500 x `$(basename "$PWD")` | 1057, 1175, 2064 ms in three runs | lab test "costs a fork and an exec", bash 5.3.15, macOS Darwin 27.3.0 arm64, other jobs running |
| 500 x `${PWD##*/}` | 14 to 19 ms (best of 3, includes shell start) | same lab test and host |

## Portability

Basis codes: S is a cited source, L is a lab test arm (the lab was run by the author on bash 5.3.15 and, for the control-byte test only, also bash 3.2.57; the other arms are for the integrator's matrix), M is a one-off measurement by hand on the author's host with the shell named (dash from Homebrew, zsh 5.9.2, ksh93u+ 2012-08-01, bash 3.2.57 and 5.3.15), and V is a one-off probe in the shell matrix containers (Debian: dash 0.5.12, zsh 5.9, ksh93u+m 1.0.10, mksh R59, posh 0.14.1, BusyBox 1.37.0; Alpine: BusyBox 1.37.0 ash, mksh R59, yash 2.58.1) that drove each shell with `-i` over a pipe (as of 2026-11).

| Shell | Prompt language | `!` in `PS1` | Hooks | Inherited `PS1` in `-c` | Basis |
|---|---|---|---|---|---|
| POSIX sh | parameter expansion and `!`; other expansions unspecified | number, `!!` is `!` | none specified | unspecified | S: XCU 2.5.3 |
| macOS bash 3.2.57 | backslash escapes, `promptvars`; no `${v@P}` (bad substitution) | literal in default mode; number in POSIX mode (`/bin/sh`) | `PROMPT_COMMAND` string; no `PS0` | unset | M, L, S: NEWS |
| bash 5.3 | same, plus `\w` visible control bytes (5.2) | literal; number in POSIX mode | `PROMPT_COMMAND` string or array (5.1), `PS0` (4.4), `${v@P}` (4.4) | unset | S, M, L |
| zsh native | `%` escapes, `PROMPT_SUBST` off by default | literal (`PROMPT_BANG` off) | `precmd`, `preexec`, `chpwd`, `periodic`, `*_functions` | kept | S: Options; M, L |
| zsh `--emulate sh` | `PROMPT_SUBST` on; `%` escapes off in sh emulation by the option table (`%n` printed literally); `\W` stays literal | literal | `precmd` runs and sees `$?` | kept | S: Options; M for `\W` and `!`; V for `%n` and `precmd` |
| dash | double-quote expansion only, no escapes | literal | none | kept | S: parser.c; M, L, V |
| ksh93u+ 2012 | double-quote expansion; `\W` becomes `W` | number | none | kept | M, L |
| ksh93u+m 1.0.10 | double-quote expansion; `\W` becomes `W` | number, `!!` is `!` | none | kept | V |
| mksh R59 | double-quote expansion, `!` first; `\W` stays literal | number, `!!` is `!` | none | kept | S: lex.c, mksh.1; V |
| yash 2.58.1 | notations (`\a \e \j \n \r \! \$ \\ \[ \] \f`) outside POSIX mode; `\W` becomes `W` | literal outside POSIX mode; number in POSIX mode | `PROMPT_COMMAND`, `POST_PROMPT_COMMAND` outside POSIX mode | replaced by the default `$ ` | S: yash manual; V |
| posh 0.14.1 | none: `PS1` is printed literally, no parameter expansion | literal | none | kept | V |
| BusyBox ash 1.37.0 | `PSSYNTAX` expansion, then line-editor escapes (`\w`, `\W`, `\u`, `\h`, ...) with fancy-prompt editing, also on a pipe | literal | none | kept | S: ash.c, lineedit.c; V |

Utilities: the prompt scripts in the lab call `basename` with one operand through the path that `type -P basename` finds, which is POSIX behavior.
`git` has one implementation, so the only variance is by version: the options in the section on where the time goes are documented in the current manual (as of 2026-11), and older gits may lack them.

## Worked example

The lab is in [lab](../labs/21-prompt-design-and-performance/).
Its driver starts the shell under test again as an interactive shell over a pipe, so that the shell's real prompt code runs, and prints everything the shell writes.
This is the driver, byte for byte:

```sh
#!/bin/sh
# Feed commands to an interactive shell over a pipe and print everything it writes.
# The shell under test (LAB_SHELL) is started again as `$LAB_SHELL $DRIVE_FLAGS -i`, so its
# prompt code runs exactly as it does at a terminal, except that stdin is not a tty.
# Usage: prompt-drive.sh PS1 [COMMAND...]
# Environment: LAB_SHELL (default sh), DRIVE_FLAGS (extra shell flags), DRIVE_HOME and
# DRIVE_CWD (directories that already exist), DRIVE_PS2 (optional PS2), and any other variable
# the caller exports (PS0, PROMPT_COMMAND, CNT) is inherited by the interactive shell.
# PS2 goes through DRIVE_PS2 because a non-interactive bash unsets an inherited PS1 and PS2.
set -eu

ps1=$1
shift

HOME=$DRIVE_HOME
ENV=
PS1=$ps1
export HOME ENV PS1
if [ -n "${DRIVE_PS2+set}" ]; then
  PS2=$DRIVE_PS2
  export PS2
fi
cd "$DRIVE_CWD"

{
  for line in ${1+"$@"}; do
    printf '%s\n' "$line"
  done
  printf 'exit\n'
} | eval "${LAB_SHELL:-sh} ${DRIVE_FLAGS-} -i" 2>&1
```

Two tests, as a simplified excerpt of `prompt.bats` (the real file has 18 tests and per-family arms; `drive` wraps `run_lab` on the driver, `EVIL` is the name `$(touch PWNED)`):

```bash
@test "a directory name that looks like a command substitution runs when it is baked into PS1" {
  mkdir -p "$WORK/$EVIL"
  drive '<P>' "cd '\$(touch PWNED)'" 'PS1="<U:$PWD>"' 'true'
  [ "$status" -eq 0 ]
  [ -e "$WORK/$EVIL/PWNED" ]
}

@test "the same directory name is inert when PS1 holds a reference instead of the value" {
  mkdir -p "$WORK/$EVIL"
  drive '<P>' "cd '\$(touch PWNED)'" "PS1='<S:\$PWD>'" 'true'
  [ "$status" -eq 0 ]
  [ ! -e "$WORK/$EVIL/PWNED" ]
  [ "$(count_of '<S:[^>]*PWNED)>')" -ge 1 ]
}
```

Captured output of the driver under bash 5.3.15 (`--norc --noprofile`), with the work directory shortened to `DEMO`.
The first session bakes the value into `PS1`: the prompt shows the `PWD` with the directory name gone, because the next prompt executed `touch PWNED` and the command substitution expanded to nothing, and the file `PWNED` exists afterwards.

```
<P>cd '$(touch PWNED)'
<P>PS1="<U:$PWD>"
<U:DEMO/work/>true
<U:DEMO/work/>exit
exit
PWNED
```

The second session stores a reference; the name is printed as data and no file appears (`ls` of the directory printed a count of 0).

```
<P>cd '$(touch PWNED)'
<P>PS1='<S:$PWD>'
<S:DEMO/work/$(touch PWNED)>true
<S:DEMO/work/$(touch PWNED)>exit
exit
```

The third session counts expansions: `PS1='<P$(echo __MARK__ >>"$CNT")>'` with three `true` commands prints four prompts (three commands and `exit`) and writes four `__MARK__` lines to the counter file, one per prompt (the test counts marker lines rather than raw bytes because Debian's BusyBox ash buffers its startup banner on stdout before the first prompt's fork and flushes it into `$CNT`).

```
<P>true
<P>true
<P>true
<P>exit
exit
```

The timing test first counts events, which does not depend on machine load: a wrapper that logs one byte per exec must run exactly 20 times for 20 `$(...)` iterations and 0 times for 20 `${PWD##*/}` iterations.
It then times only the loop inside `prompt-bench.sh`, 100 iterations of each form, best of three paired trials, and requires the substitution loop to take at least five times the expansion loop measured in the same run.
This is the TAP diagnostic line from three runs under bash 5.3.15 on the macOS host on 2026-12-06 (the machine was shared with other jobs, which is why the substitution times vary):

```
# bash: 100 x $(basename) = 404 ms, 100 x ${PWD##*/} = 3 ms (best of 3)
# bash: 100 x $(basename) = 445 ms, 100 x ${PWD##*/} = 4 ms (best of 3)
# bash: 100 x $(basename) = 590 ms, 100 x ${PWD##*/} = 6 ms (best of 3)
```

Status of the lab at the time of writing: a final run of all 18 tests passed under `LAB_SHELL=bash` (5.3.15, macOS host); an earlier run had two failing tests, which were test bugs (a `grep` pattern that matched the echoed function text, and PS2 passed through an environment that a non-interactive bash scrubs), now fixed; the control-byte test was also run alone and passed under `/bin/bash` (3.2.57).
The arms for dash, zsh, ksh93, mksh, yash, and BusyBox were first written from source reading and hand probes; on 2026-12-06 all 18 tests passed through bats under every shell of the Debian and Alpine matrix images, every shell of the macOS host matrix, and the Ubuntu 24.04 CI replica.
Probes in the shell matrix show that BusyBox ash decodes `\W` even on a pipe (its arm of the `\W` test expects the decoded name) and that posh 0.14.1 prints `PS1` and `PS2` without any expansion.
The same matrix showed that ksh93 (both 93u+ 2012 and 93u+m 1.0.10) and mksh R59 print `PS2` without expansion while expanding `PS1`, so the `PS2` test asserts the literal text for ksh93 and mksh as it does for posh.
The posh arms of the tests that rely on prompt expansion therefore assert the literal text and the absence of any side effect; their values were taken from the driver run under posh in the Debian matrix image and pass there through bats.
yash 2.58.1 resets an inherited `PS1` and `PS2` at startup, so the driver restores them from a generated `~/.yashrc`, and the inheritance test asserts yash's defaults (`$ ` and `> `).

## Pitfalls

> [!warning] Baking data into `PS1`
> Trigger: `PS1="[$PWD] "`, `PS1="$(git branch --show-current) $ "`, or any assignment in double quotes (or in a hook that interpolates a branch or directory) that puts data into the stored value.
> Symptom: the next prompt expands the data as code; a directory named `$(touch PWNED)` creates the file (lab test "baked into PS1"), and the value is also frozen at assignment time, so the branch never updates.
> Fix: single-quote `PS1` so the shell stores references (`PS1='[$PWD] '`), put dynamic data in variables a hook sets, and reference the variable.
> Git ships the same rule in its prompt helper: it keeps the ref name "in a separate global variable" when the shell expands `PS1`, because a ref named `refs/heads/$(IFS=_;cmd=sudo_rm_-rf_/;$cmd)` "might cause the shell to execute 'sudo rm -rf /' when the prompt is drawn" (git-prompt.sh, `__git_ps1`).
> The class recurs outside the shell: Starship 1.0.0 up to (not including) 1.20.0 allowed "shell injection when using custom commands" in bash because of "undocumented and unpredictable shell expansion and/or quoting rules" (NVD, CVE-2024-41815).

> [!warning] Percent escapes in substituted data (zsh)
> Trigger: `setopt PROMPT_SUBST` with `PROMPT='$name ...'` where `$name` is a branch, a title, or command output that can contain `%`.
> Symptom: `%n` becomes the user name, `%F{...}` changes colors, and in zsh before 5.8.1 the recursive substitution allowed code execution (CVE-2021-45444, NVD); a quick check on zsh 5.9.2 printed the user name for a variable holding `%n`.
> Fix: use zsh 5.8.1 or later, escape `%` as `%%` in any data you interpolate (`${var//\%/%%}`), or hand the value over through `psvar` and `%v`, which does not go through the substitution step.

> [!warning] Missing non-printing markers
> Trigger: color or title escape sequences in `PS1` without `\[ ... \]` (bash), `%{ ... %}` (zsh), or `\[ ... \]` (yash), or a hand-written `echo -e` color in a hook that is inside `PS1`.
> Symptom: the editor counts the escape bytes as columns, so long command lines wrap early and redraw over the prompt, and history navigation leaves debris.
> Fix: wrap every zero-width sequence (bash and yash: `\[`, `\]`; zsh: `%{`, `%}` or the width-aware `%F{...}`, `%B`).
> Readline strips the `0x01` and `0x02` markers and counts only bytes outside them (bash 5.3 lib/readline/display.c); a hand probe of an interactive bash on a pipe printed the color bytes without the markers.

> [!warning] A fork and a tree scan on every Enter
> Trigger: `PS1='$(date +%T) $(git status --porcelain | wc -l) $ '`, or `\$(basename "$PWD")`.
> Symptom: each substitution forks; `basename` costs a fork plus an exec (about 2 to 4 ms here against microseconds for `${PWD##*/}`), and `git status` in a large repository takes seconds, which git itself warns about after 2 seconds (`advice.statusUoption`).
> Fix: use in-shell expansion (`\W`, `%1~`, `${PWD##*/}`, `printf -v`, `EPOCHREALTIME`), run git at most once per prompt from a hook with `GIT_OPTIONAL_LOCKS=0`, set `status.showUntrackedFiles=no` or the untracked cache and fsmonitor for large trees, and skip git entirely above a size gate you choose and measure.

> [!warning] Losing `$?` in `PROMPT_COMMAND` or a hook
> Trigger: `PROMPT_COMMAND='update_title; show_status "$?"'`, where `update_title` runs first.
> Symptom: `$?` is already the status of `update_title`, so the prompt shows 0 after a failed command.
> Fix: capture first, `rc=$?`, in the first statement of the hook; bash restores the status after the hook for the next command (lab test "PROMPT_COMMAND runs before every prompt"), and zsh passes the status to `precmd` and preserves it (lab test "zsh runs precmd"), but nothing restores it between two commands inside one hook.
> A related trap is appending to `PROMPT_COMMAND` from a file that is sourced twice; use an array element in bash 5.1 and later or a guard variable, and in zsh use `precmd_functions` instead of redefining `precmd`.

> [!warning] Testing `PS1` to detect an interactive shell
> Trigger: `[ -z "$PS1" ] && return` in a startup file, or a script that checks `PS1` to decide whether to ask questions.
> Symptom: it works in bash because a non-interactive bash unbinds an inherited `PS1` and `PS2` (bash 5.3 shell.c: `unbind_variable ("PS1"); unbind_variable ("PS2");`), but dash, zsh, and ksh93u+ keep an exported `PS1` (measured by hand and asserted in the lab), as do ksh93u+m, mksh, posh, and BusyBox ash, while yash replaces it with `$ ` (measured in the shell matrix, as of 2026-11), so the check is wrong the moment a parent shell exports its prompt.
> Fix: test the shell flags, `case $- in *i*) ... ;; esac`, which the lab asserts is true in an interactive shell and false under `-c`.

> [!warning] Control bytes in directory and host names
> Trigger: a directory such as `$'x\e[31mred'` in a shared directory or an extracted archive.
> Symptom: `\w` in bash before 5.2 and `$PWD` in any shell write the raw ESC to the terminal (lab test "control bytes in a directory name"); bash 5.2 and later print `^[` for `\w`, `\W`, and `\s` but not for `\u`, `\h`, or `\H` (bash 5.3 parse.y).
> Fix: sanitize data you place in a prompt or title (strip bytes below 0x20 and 0x7f), and read [[Terminal-Escape-Injection]] before putting any filename in an `OSC 0` or `OSC 2` title.

> [!warning] Running git in a directory you do not own
> Trigger: a prompt that runs `git` (for example through `GIT_PS1_SHOWDIRTYSTATE`) in whatever directory you `cd` into.
> Symptom: git reads the repository's configuration, so a hostile repository in a world-writable or parent directory can run configured commands as you; CVE-2022-24765 records that untrusted parties could create `C:\.git` on multi-user Windows machines and that "Git Bash users who set `GIT_PS1_SHOWDIRTYSTATE` are vulnerable as well" (NVD), fixed in Git for Windows 2.35.2.
> Fix: keep git current, because by default it "will refuse to even parse a Git config of a repository owned by someone else" unless `safe.directory` lists the repository (git-config, `safe.directory`), and gate the prompt's git work on ownership or a trusted-roots list.

## Security and robustness

The prompt is an execution sink with a fixed schedule: it runs with your privileges before every command, in every shell you open.
Treat each value that reaches it as attacker-controlled: directory names under shared paths, branch and tag names (anyone with push access to a remote chooses them), hostnames, `$USER` on a shared account, and command output (a title or a version string from a tool).
The defenses are structural, not cosmetic: store references, not values (single-quote `PS1`); put data in variables written by a hook; neutralize `%` in zsh data and control bytes everywhere; and never `eval` anything built from those values.
Do not rely on bash's decode-then-substitute order as a shield, because it protects only data that bash itself inserts through escapes (`\w`, `\u`, `\h`), and the moment you interpolate a value into `PS1` yourself the protection is gone (lab tests "baked into PS1" and "inert").
Robustness is about not hanging and not lying.
A hook that calls git, `hg`, a cloud CLI, or touches a network filesystem can block the terminal; budget it, cache it, and make slow facts optional.
Reduce lock contention with `GIT_OPTIONAL_LOCKS=0`.
Keep the exit status honest: capture `$?` first, and do not let the prompt change it (bash and zsh restore it after prompt substitution; lab test "survives a failing substitution").
Make the prompt safe to source twice and safe in a shell with no tty: an interactive shell with a pipe for stdin (a CI debug session, `docker exec -i`) still prints prompts, as the lab driver shows, so a prompt that moves the cursor with absolute escape sequences produces garbage in logs.
Finally, remember that a prompt is shared code: if a team distributes one through [[Dotfiles-Managers]] or [[Nix-home-manager]], every injection bug in it is a bug on every developer machine.

## The principal's view

Decision: make the prompt a budgeted, cached, quoted function, and decide up front what it is allowed to cost and to know.
The budget has three lines: zero forks on the hot path, at most one external process per prompt and only behind a cache or a size gate, and a hard ceiling on any hook that touches the network or a large working tree; measure with the lab's method (a loop and a monotonic clock) instead of guessing.
The trade-off is information versus latency and risk: every extra field (branch, dirty flag, ahead/behind, kubectl context, language version) is a process, a cache, and an injection surface, and the field you stop trusting is usually the one that was stale.
Two designs are common.
A shell-native prompt (functions plus hooks) spends no process creation but must be written per shell, which is why the POSIX baseline for a fleet is a plain `PS1` of parameter expansions with bash and zsh extras layered on top.
A compiled prompt program (a single binary called from a hook) is shell-independent and can time out its modules, but costs one fork and exec per prompt (milliseconds by the lab above) and adds its own injection surface, as CVE-2024-41815 shows.
Use the compiled form when the prompt has many modules, must look identical across shells, and the fork is acceptable; use the shell-native form on constrained hosts, in containers, and for anything root or on-call engineers see.
Use something other than the prompt when the fact is slow or remote: the window title, the tmux status line, an asynchronous redraw (`zle -F` in zsh), or a command you run on purpose.
Never use the prompt for state a script must trust, and never make a script's behavior depend on `PS1`.
Review the prompt like production code: it has an owner, a change log, a test that proves injection safety (the lab's pair of `PWNED` tests is the template), and a documented way to disable it when it misbehaves.

## Interview questions

> [!question] L5: Why does `PS1='\u@\h:$(pwd) \$ '` track the directory but `PS1="\u@\h:$(pwd) \$ "` does not?
>
> > [!success]- Answer
> > In single quotes the shell stores the text `$(pwd)` and expands it at each prompt (POSIX.1-2024 XCU 2.5.3: the value is expanded each time the shell is ready to read a command, though command substitution is unspecified there).
> > In double quotes the assignment itself expands `$(pwd)` once, so `PS1` holds a fixed path.
> > A single-quoted `PS1` is also the safe form, because the stored value contains references, not data.
> >
> > Follow-up: How many forks does the single-quoted form cost per prompt, and what would you use instead of `$(pwd)`?

> [!question] L5: What do `\[` and `\]` do in bash, and what is the zsh equivalent?
>
> > [!success]- Answer
> > They expand to the bytes `0x01` and `0x02`, which readline strips while counting only the bytes outside them as visible columns (bash 5.3 parse.y and lib/readline/display.c).
> > Without them a color escape counts as width, so wrapping and redraw are wrong.
> > In zsh the equivalent is `%{ ... %}`, and `%F{red}`, `%B`, and `%S` need no braces because zsh knows their width.
> >
> > Follow-up: What does `${PS1@P}` print in a `bash -c` shell with respect to these markers, and why?

> [!question] L5: How do you show the last exit status in the prompt without a fork?
>
> > [!success]- Answer
> > In bash, put `$?` in a single-quoted `PS1`, for example `PS1='[$?] \w \$ '`, which prints the status of the previous command because bash restores `$?` around prompt expansion.
> > In zsh, `%(?..%F{red}[%?]%f )` prints the status only when it is non-zero, using the `?` conditional of Prompt Expansion.
> > Neither form creates a process.
> >
> > Follow-up: Why must a `PROMPT_COMMAND` function capture `$?` in its first statement?

> [!question] L6: Predict the output
>
> ```sh
> PS1='[$?:$(false)] '
> (exit 3)
> echo "rc=$?"
> ```
>
> > [!success]- Answer
> > The first prompt prints `[0:] `, the prompt before `echo` prints `[3:] `, and the `echo` prints `rc=3`.
> > The `$(false)` inside the prompt runs and fails, but bash saves `last_command_exit_value` before the second pass and restores it afterwards (bash 5.3 parse.y, `decode_prompt_string`), and zsh restores `lastval` after prompt substitution; the lab asserts both `<S:3:>` and `rc=3` (test "survives a failing substitution").
> > Under a shell that leaked the substitution's status the prompt would still show `3` but the echo would print `rc=1`.
> >
> > Follow-up: What changes if the substitution is moved into `PROMPT_COMMAND`?

> [!question] L6: Debug this script
>
> ```sh
> # in ~/.bashrc
> PROMPT_COMMAND='PS1="[$(git branch --show-current)|$PWD] \$ "'
> ```
>
> The user reports that after `cd` into a directory named `x$(id)`, the prompt prints `uid=...`.
>
> > [!success]- Answer
> > The single-quoted `PROMPT_COMMAND` runs at each prompt, and the double-quoted `PS1="..."` expands `$PWD` (and the branch) into the stored value, so `PS1` now contains the literal text `$(id)`, which the second pass of the prompt expansion executes.
> > The fix is to store references: `PS1='[${__branch}|$PWD] \$ '` with the hook setting `__branch=$(git branch --show-current)`, so only variable references live in `PS1`.
> > The lab proves both halves with a directory named `$(touch PWNED)` (tests "baked into PS1" and "inert").
> > Also note the hook forks git on every prompt and should be gated and cached.
> >
> > Follow-up: What does `git-prompt.sh` do to make its `PROMPT_COMMAND` mode safe?

> [!question] L6: A teammate's prompt takes 3 seconds in a monorepo: how do you diagnose and fix it?
>
> > [!success]- Answer
> > Time the hook in isolation with `EPOCHREALTIME` (bash 5.0 or later or zsh with `zsh/datetime`), or `zprof` in zsh, then time the git commands it runs.
> > The usual cause is `git status` scanning the working tree; the manual's levers are `status.showUntrackedFiles=no`, `core.untrackedCache=true`, and fsmonitor, and it warns after 2 seconds of untracked enumeration (git-status).
> > Run git at most once per prompt from a hook, set `GIT_OPTIONAL_LOCKS=0` so the prompt does not take the index lock, cache by `$PWD`, and fall back to no git segment above a size threshold.
> > Verify with the same timing method, and keep the fork-free parts in `PS1`.
> >
> > Follow-up: Why is `__git_ps1` in `PROMPT_COMMAND` mode faster than the `$(__git_ps1)` form?

> [!question] L6: Why is `[ -z "$PS1" ]` a bad interactivity test outside bash?
>
> > [!success]- Answer
> > A non-interactive bash unbinds an inherited `PS1` and `PS2` (bash 5.3 shell.c), so the test is true there, but dash, zsh, ksh93, mksh, posh, and BusyBox ash keep an exported `PS1` in a `-c` or script shell (measured in the shell matrix), so the test is false and the code thinks it is interactive, and yash replaces the value with `$ `, which is just as non-empty.
> > The portable test is `case $- in *i*) ;; esac`, because the `i` flag is set exactly for interactive shells.
> > The lab asserts the `i` flag in the driver's interactive shell and its absence under `-c`.
> >
> > Follow-up: Why does exporting `PS1` from `.bashrc` make this worse?

> [!question] L7+: Compare how bash and zsh keep injected data from running, and where each still fails.
>
> > [!success]- Answer
> > Bash decodes its escapes first and wraps the data they insert (`\w`, `\u`, `\h`) in backslash quoting before the substitution pass, and `\$` becomes `\$` so it survives as a literal, so directory and host names inserted by escapes are inert (bash 5.3 parse.y); 5.2 and later additionally render control bytes visibly in `\w`, `\W`, and `\s`.
> > Zsh substitutes first and decodes `%` after, so a substituted value containing `%` or `%F{...}` is interpreted, and zsh before 5.8.1 could be driven to code execution through recursive `PROMPT_SUBST` expansion (CVE-2021-45444).
> > Both fail when the author interpolates data into the stored prompt, which turns it into code.
> > The policy that works in both is references in the prompt string, data in variables, `%` neutralized in zsh, and control bytes stripped.
> >
> > Follow-up: What would you test automatically to keep that policy true over time?

> [!question] L7+: Design the prompt standard for a fleet of 10,000 hosts running mixed shells.
>
> > [!success]- Answer
> > The contract is a POSIX baseline: single-quoted `PS1` using only parameter expansion (`${USER}`, `${HOSTNAME}`, `${PWD}`), no backslash or percent escapes, and `PS2='> '`, which every shell in the matrix accepts (dash has no escape language at all), with one caveat: posh 0.14.1 does not expand `PS1` at all and prints the references literally (measured in the shell matrix), so a fleet that ships posh needs a literal fallback prompt for it.
> > Layer bash (`\w`, `PROMPT_COMMAND` array, `PS0`) and zsh (`%~`, `precmd_functions`) enhancements behind `$BASH_VERSION` and `$ZSH_VERSION`, with `$-` for interactivity.
> > Set budgets (no fork on the hot path, one cached external process at most), forbid git on network filesystems, ship it through the dotfiles manager with the injection tests from the lab as CI, and expose one switch to fall back to the baseline.
> > Document that status, identity, and environment indicators are in the prompt, and slow facts are not.
> >
> > Follow-up: What do you do for hosts where the shell is dash or BusyBox ash and users need the git branch?

> [!question] L7+: Implement per-command duration in the prompt with no forks in bash and zsh.
>
> > [!success]- Answer
> > In zsh, `preexec` stores `$EPOCHREALTIME` (after `zmodload zsh/datetime`) and `precmd` subtracts it, so there is no fork and no subshell.
> > Bash has no `preexec`, so the start time comes from a side effect in the `PS0` expansion (bash 4.4 or later), and the hook subtracts with integer arithmetic on `EPOCHREALTIME` (bash 5.0 or later) with the dot removed.
> > A plain `${__t0=$EPOCHREALTIME}` in `PS0` assigns in the current shell but also prints the timestamp, because `PS0` is written to the terminal; the subscript of an unset array is evaluated arithmetically and expands to nothing, so `PS0='${__z[__t0=${EPOCHREALTIME/./}]}'` stores the start in microseconds and prints nothing.
> > The hook is `__dur() { local rc=$?; if [ -n "${__t0+x}" ]; then __dur_us=$((${EPOCHREALTIME/./} - __t0)); unset __t0; fi; return "$rc"; }` with `PROMPT_COMMAND=__dur` and `PS1='<d:${__dur_us-none}>'`.
> > The lab runs exactly this (test "bash times each command with no fork"): the prompt after `sleep 0.3` showed 306106 microseconds in a measured run on bash 5.3.15, a one-off probe in bash 5.2.37 (Debian matrix image) showed 305688, no timestamp was printed, and `rc=4` survived the hook (as of 2026-11).
> > The constraint that matters is that nothing forks: a `$(date +%s)` in the hook costs 2 to 4 ms here, which is larger than most of the durations being measured.
> >
> > Follow-up: Why does a `DEBUG` trap record the wrong start for a pipeline or for commands inside a function when `functrace` is off?

## Related

Prerequisites: [[PATH-Management-and-path_helper]]

Next: [[Writing-bash-Completions]]

See also: [[Startup-File-Decision-Table]], [[Writing-zsh-Completions]], [[History-Design]], [[Dotfiles-Managers]], [[Nix-home-manager]], [[Readline-and-inputrc]], [[Terminal-Escape-Injection]], [[xtrace-PS4-and-BASH_XTRACEFD]], [[ERR-and-DEBUG-Traps]], [[Fork-Avoidance]], [[Zsh-Line-Editor-Widgets]], [[Zsh-Emulation-Modes]], [[Bash-Startup-Files-and-Modes]], [[Exit-Status-and-Wait-Status]], [[Command-Substitution]], [[Parameter-Expansion]]

## Further reading

- POSIX.1-2024 XCU 2.5.3, Shell Variables (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the only normative text for `PS1`, `PS2`, and `PS4`, including the two-pass rule and the unspecified command substitution.
- GNU bash 5.3 `parse.y` (`decode_prompt_string`, `prompt_again`), `eval.c` (`parse_command`, `execute_prompt_command`, `reader_loop`), and `shell.c` (https://ftpmirror.gnu.org/gnu/bash/bash-5.3.tar.gz): the whole bash prompt cycle in one read.
- bash 5.3 `NEWS` and `CHANGES` in the same tarball: the release in which `PS0`, `${v@P}`, array `PROMPT_COMMAND`, `EPOCHREALTIME`, and visible `\w` each appeared.
- bash 5.3 `lib/readline/display.c` (`rl_expand_prompt` path): how `0x01` and `0x02` turn into a width.
- zsh manual, Prompt Expansion and Options (https://zsh.sourceforge.io/Doc/Release/Prompt-Expansion.html): the escape and conditional vocabulary and the `PROMPT_*` options.
- zsh manual, Functions (Hook Functions) and Zsh Line Editor (`zle -F`, `reset-prompt`): the hooks and the asynchronous redraw primitives.
- zsh `Src/prompt.c`, `promptexpand` (https://sourceforge.net/p/zsh/code/ci/master/tree/Src/prompt.c?format=raw): why substitution precedes percent escapes.
- dash `src/parser.c` (`setprompt`, `getprompt`, `expandstr`) (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c): the smallest real implementation of the POSIX rule.
- mksh `lex.c` and `mksh.1`: the `!` ordering rationale and the `\r` delimiter feature.
- yash manual, Interactive, Prompts (https://magicant.github.io/yash/doc/interact.html): a documented prompt language with a right prompt and a post-prompt hook.
- git `contrib/completion/git-prompt.sh` (https://raw.githubusercontent.com/git/git/master/contrib/completion/git-prompt.sh): process counts per feature and the injection rationale for the ref-name variable.
- git manual, `git(1)` environment variables and `git-status(1)` (https://git-scm.com/docs/git-status): `GIT_OPTIONAL_LOCKS` and the untracked-files performance levers.
- xterm control sequences (https://invisible-island.net/xterm/ctlseqs/ctlseqs.html): the `OSC 0` and `OSC 2` title sequences a prompt emits.
- kitty shell integration (https://sw.kovidgoyal.net/kitty/shell-integration/): a production `precmd_functions` and `OSC 133` implementation to read.
- NVD records CVE-2021-45444 (zsh), CVE-2022-24765 (Git for Windows), and CVE-2024-41815 (Starship): the three real incidents behind the pitfalls above.
