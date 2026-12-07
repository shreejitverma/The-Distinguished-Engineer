---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://oils.pub/release/0.38.0/"
  - "https://oils.pub/download/oils-for-unix-0.38.0.tar.gz"
  - "https://oils.pub/release/0.38.0/doc/known-differences.html"
  - "https://oils.pub/release/0.38.0/doc/ysh-vs-shell.html"
  - "https://oils.pub/release/0.38.0/doc/simple-word-eval.html"
  - "https://oils.pub/release/0.38.0/doc/options.html"
  - "https://oils.pub/release/0.38.0/doc/error-handling.html"
  - "https://oils.pub/release/0.38.0/doc/process-model.html"
  - "https://oils.pub/release/0.38.0/doc/upgrade-breakage.html"
  - "https://oils.pub/release/0.38.0/doc/portability.html"
  - "https://oils.pub/release/0.38.0/doc/quirks.html"
  - "https://oils.pub/release/0.38.0/doc/getting-started.html"
  - "https://oils.pub/release/0.38.0/doc/ysh-tour.html"
  - "https://oils.pub/release/0.38.0/doc/ref/chap-option.html"
  - "https://oils.pub/release/0.38.0/doc/oils-repo/mycpp/README.html"
  - "https://oils.pub/release/0.38.0/doc/oils-repo/README.html"
  - "https://www.oilshell.org/blog/2023/03/rename.html"
  - "https://www.oilshell.org/blog/2019/01/18.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://github.com/oils-for-unix/oils/blob/master/core/process.py"
  - "https://github.com/oils-for-unix/oils/issues?q=core+dumped"
  - "https://formulae.brew.sh/formula/oils-for-unix"
  - "https://pkgs.alpinelinux.org/packages?name=oils*&branch=edge"
  - "https://packages.debian.org/search?keywords=oils-for-unix&searchon=names&suite=all&section=all"
---

# Oils and YSH

> [!summary] Claim
> Oils ships one multi-call C++ binary whose OSH applet runs existing POSIX and bash scripts and whose YSH applet is the same parser and process model with strict `shopt` option groups switched on, so quoting, splitting, dynamic arithmetic, and lost exit statuses become explicit instead of silent.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

All Oils behavior below is for release 0.38.0 of 2026-09-17, built from the source tarball on macOS arm64 (as of 2026-11).
Oils is the only shell in this folder that is itself an upgrade path rather than a variant: you adopt it in stages, and each stage is a `shopt` option.

## TL;DR

- Mechanism: `oils-for-unix` is one binary; the applet name (`osh` or `ysh`) picks the shell; both parse a whole program into a syntax tree before running it, and YSH is OSH plus option groups (`strict:all`, `ysh:upgrade`, `ysh:all`).
- Rule: run legacy scripts under `osh`, use `shopt -s strict:all 2>/dev/null || true` as a runtime linter that every other shell ignores, and write new tools in `ysh` with a `#!/usr/bin/env ysh` shebang.
- Trap: OSH is not bash; it blocks command substitution inside dynamically evaluated arithmetic, runs the last pipeline stage in the parent shell, rewrites plain `cat` and `rm` into builtins, and never sets `BASH_VERSION`.
- Portability: POSIX.1-2024 lists `shopt` among names whose results are unspecified (XCU 2.9.1.4), so only the guarded one-liner is portable, and a YSH script runs on no other shell.
- When not to use it: when the target is a stock `/bin/sh` you cannot install onto, when you need bash-only behavior outside OSH's compatibility envelope, or when the job is data processing that belongs in a real language.

## Mental model

```mermaid
flowchart LR
  SRC["Source text"] --> PARSE["Static parse of the whole program<br/>(osh -n prints the tree)"]
  PARSE --> AST["Syntax tree"]
  AST --> OPT{"Applet and shopt options"}
  OPT -->|"osh: legacy words"| W3["Word evaluation, 3 stages<br/>expand, split and elide, glob"]
  OPT -->|"ysh or simple_word_eval"| W1["Word evaluation, 1 stage<br/>one word per substitution"]
  W3 --> EXE["Executor"]
  W1 --> EXE
  EXE -->|"pipeline"| PIPE["fork all stages but the last<br/>last stage runs in this process"]
  EXE -->|"last command, no traps"| EXEC["execve in place, no fork"]
  EXE -->|"cat or rm, plain args"| BI["builtin rewrite, no exec"]
  EXE -->|"error"| ERR["errexit or try and _error.code"]
```

The source is parsed once, up front, into a tree, so syntax errors surface before any command runs and no later stage re-parses data as code.
The applet name and the `shopt` options then choose how words are evaluated: three POSIX stages in OSH, a single stage in YSH.
The executor forks every pipeline stage except the last, which runs in the shell itself, and it replaces itself with the final external command when no trap forces it to stay.
Plain `cat` and `rm` never reach `execve` at all in a non-interactive shell, and failures flow either into POSIX `errexit` or into the YSH `try` builtin and the `_error` register.

## How it works

### One binary, two applets, no Python at runtime

Oils is written in Python and translated to C++ by a purpose-built translator, mycpp; the mycpp README states that "As of March 2024, the translation to C++ is done" and the repository README says the deployed executable does not depend on Python.
The release tarball therefore contains generated C++ (`_gen/bin/oils_for_unix.mycpp.cc`, 59,100 lines in 0.38.0) plus hand-written glue in `cpp/`, and the build is `./configure && _build/oils.sh`.
libc is the only essential dependency; GNU readline is optional (Oils `architecture-notes`, "Build Dependencies").

The result is busybox-style: one executable and two symlinks, `osh` and `ysh`, where the name selects the shell (Oils `INSTALL.txt`).
I verified both dispatch routes: `oils-for-unix osh -c ...` works, a symlink named `ysh` works, a bare `oils-for-unix` prints "Missing required applet name", and an unknown name prints "Invalid applet 'other'".
The project was renamed from "Oil" to "Oils" in March 2023: `bin/osh` kept its name, `bin/oil` became `bin/ysh`, and the C++ tarball formerly called oil-native became `oils-for-unix` (Oils blog, "Reasons for the Big Renaming", 2023-03-31).

### Static parsing replaces bash's dynamic parsing

OSH parses a whole script into a tree before executing anything; the Oils `known-differences` doc calls this "static parsing" and points to "Parsing Bash is Undecidable" for why bash cannot.
`osh -n` parses without running and prints the tree; the `simple-word-eval` doc shows `osh -n -c 'echo ${x:-default}$(( 1 + 2 ))'` and the lab asserts that `osh -n -c 'touch marker'` prints a tree starting `(C ` and creates no file.

Static parsing forces a few intentional incompatibilities, all listed in `known-differences`:

- `$((` always starts arithmetic, so `$((cd / && ls))` is a parse error (status 2, "Token can't be used in prefix position"); the fix is `$(cd / && ls)`.
- `[[ !(a == a) ]]` is an extended glob and `[[ ! (a == a) ]]` is a negation; `shopt -s extglob` is accepted but does not change parsing.
- `a[1 + 2]=v` with spaces in the left-hand index is not an assignment; it would run a command named `a[1`.
- Brace expansion is all or nothing: `{a,b}{` is returned unchanged where bash would give `a{ b{`.
- `func`, `proc`, `var`, `const`, and `setvar` are keywords, and `append` is a builtin; to run external commands with those names, use `command` or `env`.

### Word evaluation: three stages versus one

POSIX defines word expansion in stages: tilde, parameter, command, and arithmetic expansion, then field splitting, then pathname expansion, then quote removal (POSIX.1-2024 XCU 2.6.1 to 2.6.7).
Field splitting applies to the results of unquoted expansions and uses `IFS` (XCU 2.6.5), and that is the root of the unquoted-variable class of bugs; see [[Field-Splitting-and-IFS]].
OSH keeps those stages.
`shopt -s simple_word_eval`, which is part of `ysh:upgrade` and `ysh:all`, replaces them with one stage (Oils `simple-word-eval`):

- `$x`, `${y}`, `$(cmd)`, and `$((1 + 2))` each evaluate to exactly one word, even when empty or full of spaces.
- There is no empty-word elision and no dynamic globbing: a pattern stored in a variable is just text.
- Splicing, static globbing, and brace expansion still yield zero to N words: `@myarray`, `@ARGV`, `*.py`, and `{alice,bob}@example.com`.
- The old behaviors are explicit expressions: `@[split(s)]`, `@[glob(p)]`, and `@[maybe(s)]`.

The lab proves it with the repository's `showargs.sh`: with `x="a  b"` and an empty `e`, OSH passes `2 args: <a> <b>`, `simple_word_eval` passes `2 args: <a  b> <>`, and YSH passes the same two words.
It also proves dynamic globbing: with `a.txt` and `b.txt` present, `p="*.txt"` followed by `showargs.sh $p` expands in OSH and stays literal in YSH.

### Dynamic arithmetic: the 30-year-old code-execution hole

POSIX requires `$((x))` and `$(($x))` to agree only when `x` holds a valid integer constant; "as an extension, the shell may recognize arithmetic expressions beyond those listed", and if the contents of a variable "are not recognized by the shell, the expansion fails" with a diagnostic (POSIX.1-2024 XCU 2.6.4).
Bash, ksh, zsh, mksh, and posh use that latitude and re-parse the variable's text as an expression, and an array subscript in that text is expanded, including command substitutions (posh runs the substitution even though it has no arrays, measured in the shell matrix).
The Oils author describes exactly this class in "A Story About a 30-Year-Old Security Problem": `x=$(cat user-supplied-number.txt); echo $(( x + 1 ))` run as root (Oils blog, 2019-01-18).

Oils closes it structurally.
While it evaluates a dynamically parsed arithmetic string it pushes the internal option `_allow_command_sub` as false unless `eval_unsafe_arith` is set (Oils 0.38.0 `_gen/bin/oils_for_unix.mycpp.cc`, `ArithEvaluator::StringToBigInt`, `UnsafeArith::ParseLValue`, and `AbstractWordEvaluator::_VarRefValue`, each wrapping the evaluation in `state::ctx_Option` on `_allow_command_sub`).
`ShellExecutor::RunCommandSub` then dies with "Command subs not allowed here because eval_unsafe_arith is off".
The same switch covers `unset $code`, `printf -v $code`, and `${!code}` in the `known-differences` doc.
YSH goes one step further: its option `no_parse_sh_arith` rejects `$((` outright with "POSIX shell arithmetic isn't allowed".

The lab payload sets `a=(5 6 7)` and `code='a[$(echo ran >marker; echo 1)]'` and evaluates `$(( code ))`.
Measured here: bash 5.3.15, bash 3.2.57, zsh 5.9.2 (native and `--emulate sh`), and ksh93u+ 2012-08-01 all create the marker; `osh` exits non-zero with the message above and creates nothing; `osh -O eval_unsafe_arith` prints `v=6` and creates it; `ysh` refuses to parse the line.

### Process model: where the shell forks and where it does not

The Oils `process-model` doc opens with the demonstration that `echo hi | read x` gives `x=` in bash and `x=hi` in zsh, and "OSH behaves like zsh".
POSIX allows this: "each command of a multi-command pipeline is in a subshell environment; as an extension, however, any or all commands in a pipeline may be executed in the current environment" (POSIX.1-2024 XCU 2.13).
In the 0.38.0 source, `ShellExecutor::RunPipeline` builds a `process::Process` for every stage but the last, then `Pipeline::RunLastPart` evaluates the final stage with `cmd_ev->ExecuteAndCatch` inside the shell process.

Consequences, all measured here: `x=none; echo hi | read -r x` leaves `x=hi`; `cd / ; echo x | cd /tmp; pwd` prints `/tmp` in OSH and zsh and `/` in bash 3.2; and the whole pipeline cannot be suspended with Ctrl-Z because the last stage is the shell itself (Oils `known-differences`, "Pipelines").
Under job control Oils disables the `DEBUG` trap for the last stage to avoid a race (Oils `quirks`).

The second optimization is exec-in-place.
`CommandEvaluator::_MarkLastCommands` marks the last simple command of a program (`-c` string, or a subprocess body), looking through lists, brace groups, `Sentence` and `Redirect` nodes, and into a pipeline's last stage only when the pipeline is not negated and `pipefail` is off.
`ShellExecutor::RunExternal` then sets `do_fork = true` if the shell has any trap and `do_fork = !is_last_cmd` otherwise; with `do_fork` false it calls `ExternalProgram::Exec` and the shell process becomes the command.
The lab proves it with pids: `osh -c 'echo $$; /bin/sh -c "echo \$\$"'` prints the same pid twice, and adding `trap : EXIT` makes the second pid differ.

When `execve` fails with `ENOEXEC`, `ExternalProgram::_Exec` retries once through `/bin/sh` with the path as the first argument, matching the classic shell fallback for scripts without a shebang.
`OILS_HIJACK_SHEBANG` goes further: if its value names a shell and a program's first line is a shebang that mentions a shell (the generated matcher in `_gen/frontend/match.re2c.h`, `ShouldHijack`, accepts `#!` followed by text containing `sh` and then whitespace), OSH runs the program under that shell instead (Oils `getting-started`, `ExternalProgram::_Exec`).
It is an environment variable so child shells inherit it; the lab runs an outer `#!/bin/sh` script that calls an inner one and the inner prints `child=0.38.0` only when hijacked.

### Builtin rewrites: `cat` and `rm` never exec

`rewrite_extern` is on by default and applies only to non-interactive shells (Oils `ref/chap-option`, "Optimize").
`_RewriteExternToBuiltin` returns the `cat` builtin only when every argument is `-`, `--`, or does not start with `-`, and the `rm` builtin only when every argument is `--`, `-f`, or does not start with `-`.
`ShellExecutor::_RunSimpleCommand` looks up special builtins, procs and functions, hay nodes, and normal builtins first and calls `_RewriteExternToBuiltin` before `RunExternal`, so no `PATH` search happens.
Measured: with `PATH=/nonexistent`, `cat f.txt` and `rm -f f.txt` work, `cat -n f.txt` fails with status 127 and `OILS-ERR-100`, and a shim `cat` earlier in `PATH` is ignored for `cat f.txt` but used for `cat -v f.txt`.
The doc calls the rewrite "sound" (it should not change behavior on a POSIX system), and `ysh_rewrite_extern` additionally avoids running `cat` in a child process.

### Error handling: errexit, `try`, and the register

POSIX `set -e` has well-known holes: it is ignored in the condition of `if`, in non-final members of an and-or list, and anywhere a function is called in such a context; the POSIX application usage tells writers to "avoid relying on `set -e` within functions" (POSIX.1-2024 XCU 2.15, `set`, errexit); `export X=$(false)` also returns 0, for a different reason: only a command with no command name completes "with the exit status of the command substitution" (XCU 2.9.1.3), so the status is `export`'s own.
The full catalog is in [[errexit-Semantics-and-Exceptions]], [[pipefail-and-PIPESTATUS]], and [[inherit_errexit-and-errtrace]].

YSH fixes the holes with options rather than a new keyword (Oils `error-handling`):

- `errexit` is on by default in `ysh`, and `command_sub_errexit` makes a failed command substitution fatal in the parent after it finishes (bash's `inherit_errexit` instead aborts inside the child).
- `process_sub_fail` folds process-substitution failures into the status, and `_process_sub_status` keeps each one.
- `strict_errexit` refuses constructs that disable errexit silently: a function call in a condition (`OILS-ERR-301`, "Can't run functions or procs while errexit is disabled"), and command or process substitution in `local`, `declare`, `readonly`, and `export` (enforced by `ctx_AssignBuiltin`, which pushes `_allow_command_sub` and `_allow_process_sub` as false).
- `try { ... }` is a builtin that runs a block, always returns 0, and sets `_error.code`; `_pipeline_status` and `_process_sub_status` are registers; `boolstatus` aborts unless the status is 0 or 1.
- YSH expression errors (division by zero, bad index) exit 3; syntax errors exit 2; most runtime failures exit 1.
- `sigpipe_status_ok` maps a stage's 141 to 0 (`Pipeline::WhenPartExited` tests `status == 141`), so `yes | head` under `pipefail` is not an error; see [[SIGPIPE-and-EPIPE]].

### Option groups: the upgrade path

All of the above is gated by `shopt` options that Oils groups so you do not pick dozens by hand (Oils `options`):

- `strict:all` (13 options in 0.38.0, from `shopt -p strict:all`): runtime lint for any script; "it will still run under other shells".
- `ysh:upgrade` (28 lines from `shopt -p ysh:upgrade`): "start enabling YSH syntax and semantics"; it adds `parse_at`, `parse_brace`, `parse_paren`, `parse_proc`, `simple_word_eval`, `errexit`, `pipefail`, and friends.
- `ysh:all` (60 lines from `shopt -p ysh:all`): what `bin/ysh` runs with.
- Naming convention: `parse_*` changes syntax, `strict_*` turns silent bugs into fatal errors while staying compatible, `simple_*` changes semantics and breaks other shells.
- Options are scoped with blocks: `shopt --unset errexit { ... }` restores on exit.

The upgrade breakages are small and listed in `upgrade-breakage`: `if ( ... )` takes an expression, not a subshell; `@(...)` is a spliced command substitution, not an extended glob (use `,(...)`); `r'c:\Users\'` is a raw string; globs cannot start with `[`; and `echo @foo`, `cd {`, and a leading `=` need quoting.
A script that sets `ysh:upgrade` is no longer a portable script; a script that sets only `strict:all` still is.

### YSH language in one screen

`demo.ysh` in the lab is the executable summary: `proc` with word, typed, and named parameters separated by `;`, `func` returning a typed value, `:| 'a b' c |` array literals, `@words` splicing, `try`, `boolstatus`, `json write`, a `cd` block that restores the directory, and `$[expr]` expression substitution (Oils `ysh-tour`).
Environment variables are not shell variables in YSH: they live in the `ENV` dict, so `$HOME` is "Undefined variable" and `$[ENV.HOME]` works (measured; Oils `upgrade-breakage`).
Strings are stricter: `"a\nb"` is `OILS-ERR-12`, `$'a\nb'` is rejected in favor of J8 strings such as `b'...'`, and `r'...'` is raw.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Current release | 0.38.0, 2026-09-17 | Oils release page (as of 2026-11) |
| Release tarball | 882,903 bytes, sha256 `a33453722819b55ee552bfd7f3c2bab8f1940def55d5c8b46af16ce95bdf8803` | release page, checksum re-verified with `shasum -a 256` here |
| Generated C++ | `_gen/bin/oils_for_unix.mycpp.cc`, 59,100 lines | `wc -l` here |
| Build time | 26 s wall, 12-core Apple silicon, `_build/oils.sh` after `./configure` | measured here 2026-11-28; the INSTALL file says 30 to 60 s |
| Binary size | 2,827,232 bytes unstripped, 2,156,856 stripped (`_bin/cxx-opt-sh`) | `ls -l` here, macOS arm64 |
| Startup, `SHELL -c true` | osh 4.9 to 8.3 ms, ysh 5.6 to 6.6 ms, dash 4.7 to 6.5 ms, bash 5.3 8.0 to 16.7 ms, bash 3.2 5.2 to 10.8 ms, zsh 9.1 to 16.2 ms per start | 3 rounds of 300 fork-exec starts, macOS arm64, 2026-11-28; noisy, not a benchmark |
| Option counts | `strict:all` 13, `ysh:upgrade` 28 lines, `ysh:all` 60 lines | `shopt -p GROUP`, here |
| Exit statuses | syntax error 2, `Command not found` 127, errexit 1, YSH expression error 3, SIGPIPE stage 141 | measured here; 3 also in Oils `error-handling` |
| Builtin rewrites | `cat` and `rm` only, non-interactive only | Oils `ref/chap-option`, `_RewriteExternToBuiltin` |
| Packaging | Homebrew formula `oils-for-unix` 0.38.0; Alpine edge `oils-for-unix` 0.37.0-r0 (plus `-bash` and `-binsh` subpackages); no Debian package in any suite | `brew info` here; pkgs.alpinelinux.org and packages.debian.org name searches (as of 2026-11) |

## Portability

Rows are shells, columns are the three lab probes (`portable.bats`).
"Measured" means the probe was run on the macOS host on 2026-11-28; "matrix" means it was run in the shell matrix's Debian 13 and Alpine 3.22 images on 2026-11-28 (versions as named in the row).

| Shell | `shopt -s strict:all 2>/dev/null` status | `echo hi \| read -r x` sets `x` in the shell | Command substitution in a variable-held array subscript runs |
|---|---|---|---|
| POSIX sh (spec) | `shopt` is unspecified (XCU 2.9.1.4) | allowed as an extension (XCU 2.13) | not required; only integer constants must be recognized, more is an extension, and unrecognized contents make the expansion fail (XCU 2.6.4) |
| macOS bash 3.2.57 | 1, measured | no, measured | yes, measured |
| bash 5.3.15 | 1, measured | no, measured | yes, measured |
| zsh 5.9.2 native | 127, measured | yes, measured | yes, measured |
| zsh 5.9.2 `--emulate sh` | 127, measured | no, measured | yes, measured |
| dash (Homebrew) | 127, measured | no, measured | no, measured |
| ksh93u+ 2012-08-01 | 127, measured | yes, measured | yes, measured |
| ksh93u+m 1.0.10 (Debian) | 127, matrix | yes, matrix | no, matrix (ksh93u+m hardened this 2021-03-04) |
| mksh R59 2025/04/26 (Debian) and R59 2020/10/31 (Alpine) | 127, matrix | no, matrix | yes, matrix (Oils `known-differences` also lists mksh) |
| yash 2.58.1 (Alpine) | 127, matrix | no, matrix | no, matrix |
| posh 0.14.1 (Debian) | 127, matrix | no, matrix | yes, matrix: posh has no arrays but still runs the substitution, then reports an unexpected end of expression |
| BusyBox ash 1.37.0 (both images) | 127, matrix | no, matrix | no, matrix |
| OSH 0.38.0 | 0, measured | yes, measured | no unless `eval_unsafe_arith`, measured |
| YSH 0.38.0 | 0, measured | yes, measured | `$((` rejected, measured |

Two facts from the matrix bear on this table: macOS `/bin/ksh` is ksh93u+ 2012 and Debian's is ksh93u+m 1.0.10, which differ, and posh has no `alias` and mis-parses some quoting, so scripts meant for Oils and posh together should stay minimal (measured in the shell matrix).
Utilities: the lab uses only `yes`, `head -n 1`, `diff` on two empty process substitutions, `cat FILE`, `rm -f FILE`, `touch`, and `/bin/sh`; I claim no GNU, BSD and macOS, BusyBox, or uutils difference for them, and OSH's `cat` and `rm` rewrite replaces whichever implementation `PATH` would have found.
Platform requirement: matching extended globs needs `FNM_EXTMATCH` from the C library and `dotglob` needs `GLOB_PERIOD`; neither is in POSIX (Oils `portability`).

## Worked example

The lab is [lab](../labs/06-oils-and-ysh/).
`portable.bats` runs under any matrix shell through `run_lab`; `oils.bats` needs the Oils binary (set `OILS_BIN` or put `oils-for-unix` on `PATH`) and fails loudly without it.

The portable probe is `oils-probe.sh`, verbatim:

```sh
#!/bin/sh
# oils-probe.sh MODE [DIR]: three facts about the Oils-style shell subset, computed by whichever shell runs this script.
#   guard      what "shopt -s strict:all" does here, raw and behind the "|| true" guard
#   lastpipe   whether the last stage of "echo hi | read -r x" ran in the current shell
#   subscript  whether a command substitution inside an array subscript held in a variable ran
#              (DIR is a scratch directory the probe may write a marker file into)

guard() {
  # shellcheck disable=SC3044 # shopt is not POSIX; probing it is the point
  shopt -s strict:all 2>/dev/null
  raw=$?
  # shellcheck disable=SC3044 # same probe, now behind the guard idiom
  shopt -s strict:all 2>/dev/null || true
  printf 'raw=%s guarded=%s\n' "$raw" "$?"
}

lastpipe() {
  x=none
  # shellcheck disable=SC2030,SC2031 # the pipeline subshell is exactly what is being probed
  echo hi | read -r x
  # shellcheck disable=SC2031 # same probe
  printf 'x=%s\n' "$x"
}

subscript() {
  dir=$1
  # A subshell tells us whether this shell has arrays at all (dash, posh and BusyBox ash do not).
  if (eval 'a=(5 6 7)') 2>/dev/null; then
    eval 'a=(5 6 7)'
  fi
  # shellcheck disable=SC2016,SC2034 # the text must stay literal until the arithmetic evaluator sees it; eval reads code
  code='a[$(echo ran >"$dir/marker"; echo 1)]'
  # The subshell isolates a fatal arithmetic error (dash exits on one); only the marker file matters.
  (eval 'echo "$(( code ))"') >/dev/null 2>&1 || true
  if [ -e "$dir/marker" ]; then
    echo payload=ran
  else
    echo payload=blocked
  fi
}

case ${1-} in
  guard) guard ;;
  lastpipe) lastpipe ;;
  subscript) subscript "${2:?scratch directory required}" ;;
  *)
    echo "usage: oils-probe.sh guard|lastpipe|subscript DIR" >&2
    exit 2
    ;;
esac
```

The YSH half is `demo.ysh`, verbatim:

```ysh
#!/usr/bin/env ysh
# demo.ysh: the YSH features the note walks through, with deterministic output.

proc greet (name; ; greeting = 'hello') {
  echo "$greeting $name"
}

func double(n) {
  return (n * 2)
}

var words = :| 'a b' c |
var pat = '*.nomatch'
var empty = ''

# Simple word evaluation: each substitution is exactly one word.
write -- $pat $empty @words

greet world
greet world (greeting = 'hi')
echo $[double(21)]

# Errors are fatal unless try handles them; _error.code replaces $?.
try {
  /bin/sh -c 'exit 3'
}
echo "status=$? code=$[_error.code]"

# boolstatus separates false (1) from error (anything else).
if boolstatus /bin/sh -c 'exit 1' {
  echo found
} else {
  echo notfound
}

# Structured data is a first-class output format.
json write ({name: 'oils', nums: [1, 2]}, space=0)

# cd takes a block, so no subshell is needed to restore the directory.
var before = $(pwd)
cd / {
  echo "inside=$PWD"
}
echo "restored=$[PWD === before]"
```

`ysh demo.ysh` prints, as captured from `oils.bats` and asserted there:

```text
*.nomatch

a b
c
hello world
hi world
42
status=0 code=3
notfound
{"name":"oils","nums":[1,2]}
inside=/
restored=true
```

The blank second line is the empty `$empty` word, which YSH passes through instead of eliding.

Probe output, captured with the probe run through each shell (`guard`, `lastpipe`, `subscript`):

```text
bash 5.3.15      raw=1 guarded=0     x=none   payload=ran
bash 3.2.57      raw=1 guarded=0     x=none   payload=ran
zsh 5.9.2        raw=127 guarded=0   x=hi     payload=ran
zsh --emulate sh raw=127 guarded=0   x=none   payload=ran
dash             raw=127 guarded=0   x=none   payload=blocked
ksh93u+ 2012     raw=127 guarded=0   x=hi     payload=ran
osh 0.38.0       raw=0 guarded=0     x=hi     payload=blocked
```

Captured final run of both bats files on macOS arm64 with Oils 0.38.0 as `OILS_BIN` (23 tests, `LAB_SHELL` unset so `portable.bats` ran under `sh`; I also ran `portable.bats` under each shell in the table above):

```text
1..23
ok 1 shopt -s strict:all is a status-1 error in bash and not-found elsewhere, and || true hides both
ok 2 the last stage of a pipeline runs in the current shell in zsh, ksh93 and Oils only
ok 3 a command substitution in an array subscript held in a variable runs in bash, zsh and old ksh
ok 4 the probe rejects an unknown mode
ok 5 one binary is OSH or YSH depending on the applet name, and a bare binary name is an error
ok 6 OSH sets OILS_VERSION and none of the other shells' version variables
ok 7 OSH splits and elides like bash, YSH never does, and simple_word_eval is the switch
ok 8 OSH expands a glob held in a variable, YSH treats it as text
ok 9 OSH runs the last stage of a pipeline in the shell, so read sets the variable
ok 10 the last command of -c is exec'd in place unless a trap exists, so its pid is the shell's
ok 11 dynamic arithmetic cannot run a command substitution unless eval_unsafe_arith is set; YSH has no $(( at all
ok 12 errexit is off in OSH and on in YSH, and try turns a failure into _error.code with status 0
ok 13 boolstatus keeps false (1) apart from error (2): it aborts on any other status
ok 14 command_sub_errexit makes a failed command substitution fatal in YSH but not in set -e OSH
ok 15 yes | head under pipefail reports 141, sigpipe_status_ok maps it to 0, and the shell names the signal
ok 16 strict_errexit refuses a function call in a condition (OILS-ERR-301)
ok 17 process_sub_fail folds a failed process substitution into the status and _process_sub_status keeps each one
ok 18 cat and rm run as builtins even with an empty PATH, until rewrite_extern is off or a flag appears
ok 19 a cat shim earlier in PATH is bypassed by the builtin rewrite unless an option or rewrite_extern is off
ok 20 the SIGPIPE notice comes from the shell, so a redirected group silences it
ok 21 OSH parses statically: osh -n prints the tree without running, and $((cd / && ls)) is a parse error
ok 22 OILS_HIJACK_SHEBANG runs a #!/bin/sh child under OSH
ok 23 demo.ysh prints the documented output
```

## Pitfalls

> [!warning] Treating OSH as bash
> Trigger: a script gates behavior on `BASH_VERSION` or `BASH_VERSINFO`.
> Symptom: OSH sets neither (measured: `${BASH_VERSINFO-no}` prints `no`) and sets `OILS_VERSION` instead, so the script takes its non-bash branch.
> Fix: feature-detect the capability, or test `OILS_VERSION` explicitly; do not infer Oils from a missing bash variable.

> [!warning] Dynamic arithmetic that used to work
> Trigger: `$(( code ))`, `unset $code`, or `printf -v $code` where `code` holds `a[$(cmd)]`.
> Symptom: OSH dies with "Command subs not allowed here because eval_unsafe_arith is off"; the same text is arbitrary code execution in bash, zsh, ksh93u+, mksh, and posh (measured in the shell matrix) when `code` comes from untrusted input, the 2019 "30-year-old" scenario (Oils blog, 2019-01-18).
> Fix: validate or avoid the dynamic string; set `shopt -s eval_unsafe_arith` only for a script you control and that needs the bash behavior.

> [!warning] Last pipeline stage changes the parent
> Trigger: porting bash code that relied on every stage being a subshell, for example `echo x | cd /tmp`.
> Symptom: in OSH and zsh the `cd` takes effect (measured: `/tmp`), in bash 3.2 it does not (`/`); the same applies to `read`, assignments, and `trap` in the final stage; Ctrl-Z cannot suspend such a pipeline (Oils `known-differences`).
> Fix: put state-changing commands in a brace group on purpose, or make the intended subshell explicit with `( ... )`; never depend on either behavior in portable code.

> [!warning] A PATH shim for cat or rm is ignored
> Trigger: a test double or wrapper named `cat` or `rm` earlier in `PATH`, run under non-interactive OSH with plain arguments.
> Symptom: the real work happens in the builtin and the shim never runs (measured: the shim's `SHIM` appears only for `cat -v f.txt` or after `shopt -u rewrite_extern`).
> Fix: call the wrapper by path, pass a non-rewritable flag, or turn the option off in the script that needs the shim.

> [!warning] "Broken pipe: 13 (core dumped)" on every signaled child
> Trigger: any child killed by a signal under OSH or YSH 0.38.0, such as `yes | head -n 1` followed by another command.
> Symptom: the shell prints "Broken pipe: 13 (core dumped)" on stderr on macOS and "Broken pipe (core dumped)" on Linux (the name is the C library's `strsignal`, and only macOS appends the number); the same `(core dumped)` suffix appears for SIGTERM ("Terminated: 15 (core dumped)", or "Terminated (core dumped)" on glibc and musl) and SIGSEGV; no core file is involved.
> Cause: in the 0.38.0 generated source the reaping code assigns `status = 128 + term_sig` and then tests `WCOREDUMP(status)` on that converted value, whose bit `0x80` (the `WCOREFLAG` that `WCOREDUMP` tests) is always set for signals below 128 (`Waiter::WaitForOne` in `_gen/bin/oils_for_unix.mycpp.cc`, line 27725); the same order is still in `Waiter.WaitForOne` in upstream `core/process.py` at master commit `d114978ca4` of 2026-11-02, and a search of the upstream issue tracker for "core dumped" found no report (as of 2026-11).
> Fix: redirect stderr of the group (`{ yes | head -n 1; } 2>/dev/null`, asserted in the lab), and do not scrape this text in log monitors; use `sigpipe_status_ok` for the status.

> [!warning] YSH string and variable strictness
> Trigger: pasting shell into a `ysh` script: `"%d\n"`, `$'a\nb'`, or `$HOME`.
> Symptom: `OILS-ERR-12` ("Invalid char escape in double quoted string"), a refusal of `$'...'` in favor of J8 strings, and "Undefined variable 'HOME'" because environment variables live in `ENV`.
> Fix: use `u'...'` or `b'...'` J8 strings or `$[ENV.HOME]`; test with `ysh -n FILE` first (Oils `upgrade-breakage`).

> [!warning] strict_errexit turns a working script into a failing one
> Trigger: enabling `strict:all` on a script that calls a function inside `if f; then` or writes `local x=$(cmd)`.
> Symptom: `OILS-ERR-301` "Can't run functions or procs while errexit is disabled"; the script was already wrong, because POSIX says `set -e` is ignored inside that function (XCU 2.15, `set`), but now it stops.
> Fix: run strict mode in CI, rewrite the condition as an explicit status check, and split `local x` from `x=$(cmd)`.

> [!warning] Positional `$((` and `((` in OSH
> Trigger: `$((cd / && ls))` or `if ((a || b) && c); then`, where parentheses were meant as grouping.
> Symptom: OSH parses `$((` and `((` as arithmetic and reports a syntax error up front (status 2), where bash may guess.
> Fix: `$(cd / && ls)`, and `{ a || b; } && c` or `( (a || b) && c )` (Oils `known-differences`).

## Security and robustness

- The structural win is that data is never reparsed as code by default: no dynamic arithmetic code execution, and in YSH no splitting or dynamic globbing, which removes the unquoted-variable injection class described by Chazelas and the Fedora Defensive Coding guide, both linked from the Oils `simple-word-eval` doc (not fetched here).
- `strict:all` and `ysh:upgrade` convert silent failures to fatal ones; run them in CI first because they stop previously "working" scripts (see the pitfall above).
- OSH does not make unsafe shell safe: command substitution, `eval`, and `source` still run text, and `eval_unsafe_arith` re-opens the hole; `simple_eval_builtin` limits `eval` to one argument.
- A hijacked shebang changes which interpreter runs every child script in the tree, so set `OILS_HIJACK_SHEBANG` in a controlled launcher, not in a login profile.
- The lab runs everything under `$BATS_TEST_TMPDIR`, bounds nothing that can block (no FIFOs or background jobs), and makes every Oils test fail if the binary is missing.
- Supply chain: build from the release tarball and verify its sha256 against the release page (checked here); the tarball ships generated C++ rather than the Python sources, so reading behavior means reading `_gen/bin/oils_for_unix.mycpp.cc`.

## The principal's view

The decision is not "bash or Oils" but "what is the migration unit".
OSH is a compatibility runtime you can introduce per script: change the shebang, run the test suite, and add `shopt -s strict:all 2>/dev/null || true` to turn on runtime linting that other shells ignore.
That is cheap, reversible, and finds real bugs that ShellCheck cannot (it runs; it sees values).
YSH is a language choice: you lose portability to every other shell and gain typed data, procs, reliable errors, and JSON as the interchange format.
Choose it for new internal tooling where you control the interpreter, and keep `sh` for anything that must run on a bare image.

The trade-off is operational: Oils is a second interpreter to package and pin (about 2.8 MB, 26 seconds to build, packaged in Homebrew and Alpine edge but not in Debian as of 2026-11), its compatibility is high but not total (the `known-differences` list is the contract), and it is a small project (as of 2026-11 the 0.38.0 changelog mixes commits from the lead author and outside contributors).
Use a different tool when the work is not shell-shaped at all: parsing nested data, long-running services, or numerically heavy loops belong in Python, Go, or Rust, and YSH's own docs position it for Python and JavaScript users who "avoid shell".
For the rest of the landscape see [[Shell-Landscape-What-Runs-Where]] and [[Choosing-a-Shell]].

## Interview questions

> [!question] L5: Why does `echo hi | read x; echo "$x"` print different things in bash and zsh, and what does OSH do?
>
> > [!success]- Answer
> > POSIX makes every pipeline stage a subshell but allows any stage to run in the current shell as an extension (POSIX.1-2024 XCU 2.13).
> > Bash runs all stages in subshells, so `x` stays empty; zsh runs the last stage in the shell, so `x` is `hi`.
> > OSH behaves like zsh because `RunPipeline` forks all stages but the last and `RunLastPart` runs the last in-process.
> >
> > Follow-up: What does that change about Ctrl-Z on such a pipeline?

> [!question] L5: How do you make a portable script lint itself under Oils without breaking other shells?
>
> > [!success]- Answer
> > Put `shopt -s strict:all 2>/dev/null || true` near the top.
> > Bash prints an error to the discarded stderr and returns 1, shells without `shopt` return 127, and the `|| true` hides both.
> > OSH accepts it and turns on the 13 strict options, so silent bugs become fatal.
> >
> > Follow-up: Why is the portable form not `shopt -s strict:all` alone under `set -e`?

> [!question] L6: Predict the output of `x='a  b'; set -- $x; echo $#` in OSH, in OSH after `shopt -s simple_word_eval`, and in YSH after `var x = 'a  b'`.
>
> > [!success]- Answer
> > OSH prints 2, because unquoted `$x` is field split on `IFS`.
> > With `simple_word_eval` it prints 1, and YSH also gives one word, because a substitution is exactly one word.
> > An empty variable disappears in OSH and survives as an empty word in YSH.
> >
> > Follow-up: How do you ask YSH for the old behavior on purpose?

> [!question] L6: Debug this script, which prints `20` under bash but aborts under OSH; why, and what do you change?
>
> ```sh
> a=(10 20 30)
> idx='a[$(echo 1)]'
> echo $(( idx ))
> ```
>
> > [!success]- Answer
> > Bash re-parses the variable's text as an expression and runs the command substitution in the subscript, which POSIX does not require (XCU 2.6.4) and which executes whatever text the variable holds.
> > OSH dies with "Command subs not allowed here because eval_unsafe_arith is off" (when `a` is unset it returns 0 without evaluating the index, so test with a defined array).
> > Compute the index first, as in `i=$(echo 1); echo "${a[i]}"`, and set `shopt -s eval_unsafe_arith` only for fully trusted input.
> >
> > Follow-up: What does YSH do with `$((` at all, and why?

> [!question] L6: What exactly does `try { false }` leave in `$?` and in `_error.code`, and why?
>
> > [!success]- Answer
> > `$?` is 0 and `_error.code` is 1.
> > `try` is a builtin that takes a block and always succeeds, otherwise errexit would fire and the error could never be handled.
> > Idiomatic YSH reads `_error.code`, `_pipeline_status`, and `_process_sub_status`, not `$?`.
> >
> > Follow-up: What does `boolstatus` add for `grep`, and what status does YSH use for expression errors?

> [!question] L6: Why does a `cat` wrapper in `PATH` not run under non-interactive OSH?
>
> > [!success]- Answer
> > `rewrite_extern` is on by default for non-interactive shells, and `_RewriteExternToBuiltin` maps `cat` and `rm` with plain arguments to builtins before any `PATH` search.
> > A flag such as `-v` or `shopt -u rewrite_extern` restores the external lookup.
> > The rewrite is meant to be behavior-preserving, but it is not transparent to test doubles.
> >
> > Follow-up: What does `ysh_rewrite_extern` additionally change for `cat`?

> [!question] L7+: Design a migration of a 400-script bash fleet to Oils, naming the stages, gates, and rollback.
>
> > [!success]- Answer
> > Stage 1 changes only the interpreter: run the existing tests under `osh`, using `OILS_HIJACK_SHEBANG` to cover scripts that call other scripts, and triage against the `known-differences` list.
> > Stage 2 adds `shopt -s strict:all 2>/dev/null || true` and fixes what it exposes, which still runs under bash.
> > Stage 3 enables `ysh:upgrade` per script where portability is no longer needed, and new tools start as `ysh`.
> > Gates are per-script test passes and no diff in exit statuses; rollback is reverting the shebang, which is why stages 1 and 2 never use YSH-only syntax.
> >
> > Follow-up: What do you pin and sign so a bad release cannot break the fleet?

> [!question] L7+: Explain why a pipeline's stderr contains "Terminated: 15 (core dumped)" after the move to Oils although no core file exists.
>
> > [!success]- Answer
> > Oils prints a signal message for any child killed by a signal; in 0.38.0 the reaper converts the status to `128 + signal` before calling `WCOREDUMP`, and that converted value always has bit `0x80` set, so every message gets the suffix.
> > It is cosmetic, but log scrapers will flag it.
> > Silence it with a redirected group, judge by exit status, and treat it as a bug to report upstream after checking a newer release.
> >
> > Follow-up: How would you prove the diagnosis without reading the source?

> [!question] L7+: Why is `errexit` inside a function not reliable in POSIX shell, and which Oils option makes the problem visible instead of silent?
>
> > [!success]- Answer
> > POSIX says `-e` is ignored for commands in an `if` condition and for non-final members of an and-or list, and a function called there inherits the suppression (XCU 2.15, `set`).
> > `strict_errexit` makes that case a fatal `OILS-ERR-301` instead of a silent skip, and also bans command substitution in assignment builtins like `local x=$(false)`.
> > The robust fix in YSH is `try` plus `_error.code`, or `boolstatus` for true, false, error distinctions.
> >
> > Follow-up: Why is `command_sub_errexit` not a `strict_*` option?

## Related

Prerequisites: [[Nushell]]

Next: [[Elvish]]

See also: [[Shell-Landscape-What-Runs-Where]], [[Choosing-a-Shell]], [[Zsh-versus-POSIX]], [[Dash-and-Bashisms]], [[Strict-POSIX-Shells-posh-and-yash]], [[ksh93-Features]], [[Field-Splitting-and-IFS]], [[Arithmetic-Expansion]], [[errexit-Semantics-and-Exceptions]], [[inherit_errexit-and-errtrace]], [[pipefail-and-PIPESTATUS]], [[Pipelines-and-And-Or-Lists]], [[Process-Substitution]], [[Subshells-and-the-Execution-Environment]], [[SIGPIPE-and-EPIPE]], [[The-eval-Builtin]]

## Further reading

- POSIX.1-2024 XCU chapter 2, Shell Command Language: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the baseline every Oils difference is measured against (2.6 word expansions, 2.9.1.4 command search, 2.13 execution environment, 2.15 `set`).
- Oils 0.38.0 release home and doc index: https://oils.pub/release/0.38.0/ - the maintainers' own documentation, versioned with the code.
- Known Differences Between OSH and Other Shells: https://oils.pub/release/0.38.0/doc/known-differences.html - the compatibility contract, including static parsing and dynamic arithmetic.
- Simple Word Evaluation: https://oils.pub/release/0.38.0/doc/simple-word-eval.html - the design of YSH's single-stage word evaluation.
- YSH Fixes Shell's Error Handling: https://oils.pub/release/0.38.0/doc/error-handling.html - every errexit pitfall and the option that closes it.
- The Unix Shell Process Model: https://oils.pub/release/0.38.0/doc/process-model.html - when a shell forks, with the bash and zsh `read` example.
- Global Shell Options: https://oils.pub/release/0.38.0/doc/options.html and https://oils.pub/release/0.38.0/doc/ref/chap-option.html - option groups and `rewrite_extern`.
- What Breaks When You Upgrade to YSH: https://oils.pub/release/0.38.0/doc/upgrade-breakage.html - the full list of incompatibilities of `ysh:upgrade`.
- mycpp README: https://oils.pub/release/0.38.0/doc/oils-repo/mycpp/README.html - how the Python reference implementation becomes the shipped C++ binary.
- Reasons for the Big Renaming to Oils, OSH, and YSH: https://www.oilshell.org/blog/2023/03/rename.html - project naming and history.
- Oils blog, 2019-01-18, "A Story About a 30-Year-Old Security Problem": https://www.oilshell.org/blog/2019/01/18.html - the arithmetic code-execution motivation.
- Oils release tarball: https://oils.pub/download/oils-for-unix-0.38.0.tar.gz - the generated C++ cited by function name above.
