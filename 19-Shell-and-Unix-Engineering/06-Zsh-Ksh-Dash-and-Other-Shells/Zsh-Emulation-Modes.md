---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://zsh.sourceforge.io/Doc/Release/Shell-Builtin-Commands.html"
  - "https://zsh.sourceforge.io/Doc/Release/Options.html"
  - "https://zsh.sourceforge.io/Doc/Release/Invocation.html"
  - "https://zsh.sourceforge.io/FAQ/zshfaq02.html"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/options.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/builtin.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/init.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/exec.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/zsh.h"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://raw.githubusercontent.com/zsh-users/zsh-syntax-highlighting/master/zsh-syntax-highlighting.zsh"
  - "https://raw.githubusercontent.com/zsh-users/zsh-autosuggestions/master/zsh-autosuggestions.zsh"
  - "https://raw.githubusercontent.com/nvm-sh/nvm/master/nvm.sh"
---

# Zsh Emulation Modes

> [!summary] Claim
> `emulate` is not a compatibility layer but a bulk option setter: it rewrites a bitmask of about 80 to 180 shell options (plus a few start-up-only facts), so it approximates `sh` or `ksh` closely enough to source portable snippets, yet it is scoped by function and by `-c` rather than by file, and it never makes zsh a POSIX shell.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the `emulate` builtin copies each option's default for `zsh`, `sh`, `ksh` or `csh` out of one option table into the live `opts[]` array, and `emulate NAME -c CODE` additionally stamps functions defined inside `CODE` with that emulation so it re-applies whenever they run (zsh master `Src/options.c`, `emulate`; `Src/builtin.c`, `bin_emulate`).
- Rule: in a zsh library put `emulate -L zsh` first in every function, and to run sh-style code use `emulate sh -c 'CODE'`, never a bare `emulate sh` outside a function with `-L`.
- Trap: a bare `emulate sh` inside a function leaks into the caller, because options are restored at function exit only when `LOCAL_OPTIONS` is set, which `-L` sets and nothing else does.
- Portability fact: `emulate` exists only in zsh, and `zsh --emulate sh` (or a binary named `sh`) is not the same as `emulate sh` inside a running zsh: start-up emulation also resets `IFS`, un-special-cases `path`, and changes which start-up files run.
- When not to use it: for any script that must run on dash, BusyBox ash or bash, run it under the real shell (`#!/bin/sh` or `#!/bin/bash`); zsh documents that it "does not guarantee complete emulation of other shells, nor POSIX compliance" (zsh manual, Invocation, section 4.2).

## Mental model

```mermaid
flowchart TD
  A["argv0 first letter<br/>c k s b else zsh"] --> S["start-up: --emulate NAME<br/>or invocation name"]
  S --> E["emulate(name, fully)<br/>Src/options.c"]
  B["builtin: emulate NAME<br/>or emulate -R NAME"] --> E
  E --> T["option table optns[]<br/>per-emulation defaults"]
  T --> O["live opts[] array<br/>plus emulation bitmask"]
  C["emulate NAME -c CODE"] --> E
  C --> K["sticky record on each<br/>function defined in CODE"]
  K --> F["doshfunc: on entry install<br/>the sticky options, on exit restore"]
  L["emulate -L NAME"] --> W["sets LOCAL_OPTIONS<br/>LOCAL_TRAPS LOCAL_PATTERNS"]
  W --> X["function exit restores<br/>the saved opts[]"]
  O --> X
```

Start-up and the builtin both end in the same `emulate()` routine, which reads defaults out of the option table into the live `opts[]` array; start-up always asks for the full reset, the builtin asks for it only with `-R`.
`emulate NAME -c CODE` runs `CODE` under the new mode and restores everything afterwards, but any function it defines keeps a sticky record that makes `doshfunc` re-install that mode on every later call.
`emulate -L` does not change what is installed, only whether the surrounding function restores the options when it returns.

## How it works

### State: three globals

`Src/options.c` defines `emulation` (an `int` bitmask), `sticky` (a pointer to the active sticky record, `NULL` for none) and `opts[OPT_SIZE]` (one `char` per option) (zsh master `Src/options.c`, top-of-file globals).
The base modes are single bits: `EMULATE_CSH` is `1<<1`, `EMULATE_KSH` `1<<2`, `EMULATE_SH` `1<<3`, `EMULATE_ZSH` `1<<4`, and `EMULATE_FULLY` (`1<<5`) records that the `-R` form was used (zsh master `Src/zsh.h`, "Possible values of emulation").
`OptIndex` is an `unsigned char`, with the comment that it must widen if `OPT_SIZE` ever exceeds 256 (zsh master `Src/zsh.h`, `OptIndex`).

### Where the defaults live

Each row of the option table in `Src/options.c` carries flags that say in which emulations the option is on by default: `OPT_CSH`, `OPT_KSH`, `OPT_SH`, `OPT_ZSH`, and groupings such as `OPT_BOURNE` (ksh and sh) and `OPT_NONZSH`.
Two more flags matter: `OPT_EMULATE` ("option is relevant to emulation") and `OPT_SPECIAL` ("option should never be set by emulate()") (zsh master `Src/options.c`, flag definitions above `optns[]`).
For example `shwordsplit` is flagged `OPT_EMULATE|OPT_BOURNE`, `ignorebraces` is `OPT_EMULATE|OPT_SH`, `nomatch` is `OPT_EMULATE|OPT_NONBOURNE`, and `globsubst` is `OPT_EMULATE|OPT_NONZSH` (zsh master `Src/options.c`, `optns[]`).
The manual mirrors this with the tags `<D>`, `<C>`, `<K>`, `<S>` and `<Z>` on each option heading (zsh manual, Options, section 16.2).

### `emulate NAME`: a partial reset

`emulate(zsh_name, fully, ...)` skips one leading `r`, then looks only at the first letter: `c` selects csh, `k` ksh, `s` or `b` sh, and anything else selects zsh (zsh master `Src/options.c`, `emulate`).
So `emulate bash` selects sh, `emulate ksh93` selects ksh, and `emulate dash` or a typo such as `emulate zhs` silently selects zsh; the manual states that unrecognised names mean zsh and that the test is the same one used for the start-up name.
`installemulation()` then scans the table and, for every non-alias option, assigns `opts[optno] = defset(on, emulation)` when either `fully` is set and the option is not `OPT_SPECIAL`, or the option is flagged `OPT_EMULATE` (zsh master `Src/options.c`, `setemulate` and `installemulation`).
Without `-R` only the `OPT_EMULATE` options move: `emulate -l sh` lists 81 options and `emulate -lR sh` lists 177 on zsh 5.9.2 (lab test "emulate -l lists fewer options than emulate -lR").
Everything outside the 81 keeps its current value, which is why the manual says "only those options likely to cause portability problems in scripts and functions are altered" (zsh manual, Shell Builtin Commands, `emulate`).
The builtin also calls `clearpatterndisables()`, restoring every pattern that `disable -p` had switched off (zsh master `Src/builtin.c`, `bin_emulate`).

### The builtin: four shapes

`bin_emulate` is registered as `BUILTIN("emulate", 0, bin_emulate, 0, -1, 0, "lLR", NULL)`, so any number of arguments and the flags `-l`, `-L`, `-R` (zsh master `Src/builtin.c`, builtin table).

1. No argument prints the current base mode through `SHELL_EMULATION()`, which masks off `EMULATE_FULLY`, so the output is always one of `csh`, `ksh`, `sh`, `zsh`; with `-L` or `-R` and no name it fails with "not enough arguments".
2. One argument installs the mode into the live `opts`; with `-L` it then forces `LOCALOPTIONS`, `LOCALTRAPS` and `LOCALPATTERNS` on; with `-l` it works on a copy and only lists.
3. More arguments are parsed by `parseopts()` as invocation flags (`-o NAME`, `+o NAME`, `-c CODE` and friends); `EMACS` and `VI` cannot be used.
4. With `-c CODE` the builtin saves `opts`, `emulation`, pattern disables and the keyboard-hack character, installs the new state, builds a sticky record, `eval`s `CODE`, then restores all of it.

Because step 4 copies the saved `opts` back wholesale, any `setopt` inside `CODE` is undone when `emulate -c` returns; only functions survive, and they survive with the sticky record attached.
`-L` together with `-c` is rejected with "option -L incompatible with -c" and status 1 (lab test "emulate -L cannot be combined with -c").

### Sticky emulation

When `CODE` defines a function, `execfuncdef` calls `shfunc_set_sticky`, which stores a copy of the active `sticky` record (the base emulation plus two lists: options explicitly switched on and off by the `emulate` flags) in the function (zsh master `Src/exec.c`, `execfuncdef`, `shfunc_set_sticky`).
`bin_functions` copies the record when a function is copied (zsh master `Src/builtin.c`, `bin_functions`).
On every call `doshfunc` saves `opts`, `emulation` and `sticky`, then asks `sticky_emulation_differs()`: if the function carries a record and the shell is not already in an identical one, it installs that emulation with `installemulation()`, applies the explicit on and off lists, clears pattern disables, and marks `restore_sticky` (zsh master `Src/exec.c`, `doshfunc`, `sticky_emulation_differs`).
"Identical" means the same base emulation (including the `-R` bit), the same number of explicit options and the same option indices, compared with `memcmp`, so `emulate sh -c`, `emulate -R sh -c` and `emulate sh -o cbases -c` are three distinct environments (zsh manual, `emulate`, detailed rules 4 and 5).
On exit a sticky function restores the entire saved `opts` and `emulation`, a "firewall between environments" in the source comment, regardless of `LOCAL_OPTIONS`.
Calling a function that is already in the same sticky environment changes nothing on entry or exit, so an option set inside one such function stays set in the next (the manual's `fni` and `fno` example, reproduced in the lab).
Functions that are not sticky never switch emulation, even when called from inside a sticky one: they simply run with whatever is live, and they too see the sticky options (manual rule 2).

### Function exit and `LOCAL_OPTIONS`

For a non-sticky function the exit path in `doshfunc` is a two-way branch.
If `LOCAL_OPTIONS` is on at the point of return, it restores every option except `PRIVILEGED` (and re-runs `inittyptab()` if `MULTIBYTE`, `BANGHIST` or `SHINSTDIN` changed); otherwise it restores exactly five: `XTRACE`, `PRINTEXITVALUE`, `LOCALOPTIONS`, `LOCALLOOPS` and `WARNNESTEDVAR` (zsh master `Src/exec.c`, `doshfunc`).
The manual lists the same set except `WARNNESTEDVAR` (zsh manual, Options, `LOCAL_OPTIONS`); the source is the more recent statement.
For the restoring branch the manual names `PRIVILEGED` and `RESTRICTED` as the options not restored, while the source code carries over only `PRIVILEGED` explicitly.
That is the whole reason `emulate -L zsh` works: `-L` turns `LOCAL_OPTIONS` on, so the function's `setopt` calls and the emulation change all vanish when it returns.
Only functions have this exit hook; a sourced file or the top level does not, which is the sourced-file trap in Pitfalls.
One more rule: if a function is marked for tracing with `functions -t`, `emulate` inside it turns `xtrace` on regardless of mode (zsh manual, `emulate`; the `+f:0> emulate -L sh` trace line appeared when I tried it ad hoc).

### Start-up emulation: the same routine plus extra steps

At start-up `zsh_main` reduces `argv[0]` to its basename, strips a leading `-`, and if the name is `su` substitutes the basename of `$SHELL`; the result is `zsh_name` (zsh master `Src/init.c`, `zsh_main`).
`parseopts()` runs `parseopts_setemulate()` once, which calls `emulate(nam, 1, &emulation, opts)`, so start-up is always the full `-R` form (zsh master `Src/init.c`, `parseopts_setemulate`).
`--emulate NAME` replaces the name used for that test and must be the first option, else zsh aborts with "--emulate: must precede other options"; flags after it are honoured, so `zsh --emulate sh +o shwordsplit` ends up with splitting off (zsh master `Src/init.c`, `parseopts`; lab test "start-up emulation also resets IFS").
Environment `ARGV0=sh zsh` also works, but only when the parent is itself a zsh: the override lives in zsh's own `execute()` for external commands, which uses `ARGV0` as the child's `argv[0]` and removes it from the environment (zsh master `Src/exec.c`, `execute`; checked here: from bash `ARGV0=sh zsh` stays `zsh`).
The FAQ documents the same trick (zsh FAQ 2.1).

Start-up then does what the builtin cannot:

| Step | Native | sh or ksh start-up | Source |
|---|---|---|---|
| `IFS` | `" \t\n"` plus a NUL, 4 characters | `" \t\n"`, 3 characters | `DEFAULT_IFS`, `DEFAULT_IFS_SH` (zsh master `Src/zsh.h`); lab `ifs=4` and `ifs=3` |
| `path`, `fpath`, `cdpath`, `prompt`, `status` and others | tied or special | plain parameters | zsh manual, Invocation, 4.2; lab `path=special` and `path=plain` |
| `HOME` | initialised from the passwd entry | only from the environment | `setupvals` (zsh master `Src/init.c`: "In non-native emulations HOME must come from the environment") |
| Interactive `PS1`, and `PS4` | `%m%# `, `+%N:%i> ` | `$ ` (or `# ` when privileged), `+ ` | `setupvals` (zsh master `Src/init.c`) |
| Start-up files | `.zshenv`, `.zprofile`, ... | `/etc/profile` and `~/.profile` for login shells, then `$ENV` for interactive ones; `PRIVILEGED` skips `~/.profile` and `$ENV` but not `/etc/profile` | `run_init_scripts` (zsh master `Src/init.c`); see [[Zsh-Startup-Files]] |
| `ZDOTDIR` | honoured | ignored by `sourcehome` | `sourcehome` (zsh master `Src/init.c`) |

The builtin touches none of these rows: after `emulate sh` inside a running zsh, `IFS` still has 4 characters and `path` is still tied to `PATH` (lab test "start-up emulation also resets IFS and un-special-cases path").
The lab shows one more consequence of `KSH_ARRAYS` under the builtin: `path=/x` assigns only element 0 of the tied array, so `PATH` becomes `/x:` followed by the old remainder instead of `/x`.

### What `sh` emulation turns on

The options that change visible behaviour, with the effect each has (zsh manual, Options, section 16.2; on-by-default status from `emulate -l sh` on zsh 5.9.2):

| Option | State in sh mode | Effect |
|---|---|---|
| `SH_WORD_SPLIT` | on | unquoted `$x` is field split with `IFS`, as POSIX 2.6.5 requires |
| `GLOB_SUBST` | on | the result of an unquoted expansion is eligible for globbing |
| `NOMATCH` | off | an unmatched glob stays literal (POSIX 2.14.3) instead of aborting the command |
| `BAD_PATTERN` | off | a malformed pattern is left alone instead of being an error |
| `KSH_ARRAYS` | on | arrays count from 0, bare `$a` means `${a[0]}`, braces are required for subscripts |
| `EQUALS` | off | `=ls` is literal |
| `FUNCTION_ARGZERO` | off | `$0` is not changed inside a function (POSIX 2.9.5) |
| `BSD_ECHO` | on (sh only, not ksh) | `echo` does not interpret backslash sequences unless `-e` is given |
| `OCTAL_ZEROES` | on (sh only) | a leading `0` makes an arithmetic constant octal, so `010` is 8 |
| `IGNORE_BRACES` | on (sh only) | `{a,b}` is not brace-expanded |
| `SH_FILE_EXPANSION` | on | `~` expansion runs before parameter, command, arithmetic and brace expansion |
| `SH_GLOB` | on | parentheses, the bar and `<` lose their pattern meaning in globbed substitution results |
| `SH_OPTION_LETTERS` | on | single-letter option names follow sh and ksh rather than zsh |
| `POSIX_ALIASES` | on | reserved words are never alias-expanded |
| `POSIX_BUILTINS`, `POSIX_IDENTIFIERS`, `POSIX_STRINGS`, `POSIX_TRAPS`, `POSIX_CD`, `POSIX_JOBS` | on | each moves one documented builtin or parsing behaviour to its POSIX form |
| `BANG_HIST`, `MULTIOS`, `SHORT_LOOPS`, `BG_NICE`, `HUP` | off | interactive-leaning zsh extras are switched off |

The lab runs both modes for field splitting, array base, glob substitution, unmatched globs, `=ls`, `$0`, `echo` and the leading zero; `emulate -l sh` also lists `ignorebraces`, and `emulate sh -c 'echo {a,b}'` printed `{a,b}` where native zsh printed `a b` (ad hoc on zsh 5.9.2, rerun during verification, not in the lab).
`NO_FUNCTION_ARGZERO` has a documented wrinkle: emulations use it instead of `POSIX_ARGZERO`, "which may result in unexpected scoping of `$0` if the emulation mode is changed inside a function or script", and the fix is `emulate sh -o POSIX_ARGZERO` (zsh manual, Options, `POSIX_ARGZERO`).

What emulation does not change: the builtins, reserved words and parameter-flag syntax of zsh stay available (`print`, `emulate` and `[[` all run inside `emulate sh -c`), the lexical grammar of `for` and `case` is untouched, and utilities such as `awk`, `sed` and `sort` are whichever binaries `PATH` finds.
The zsh FAQ says it plainly: "because of all the options it is not safe to assume a general zsh run by a user will behave as if sh or ksh compatible" (zsh FAQ 2.1).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Emulation modes | 4: `csh`, `ksh`, `sh`, `zsh` | zsh master `Src/zsh.h`, `EMULATE_*` (as of 2026-11, commit fcfdef8b62c7) |
| Name test | first letter after an optional `r`: `c`, `k`, `s` or `b`, else zsh | zsh master `Src/options.c`, `emulate` |
| Options moved by plain `emulate sh` | 81 | lab (zsh 5.9.2, as of 2026-11), `emulate -l sh` |
| Options moved by `emulate -R sh` | 177 | lab (zsh 5.9.2, as of 2026-11), `emulate -lR sh` |
| `IFS` length, native and sh start-up | 4 and 3 characters | lab (`ifs=4`, `ifs=3`); `DEFAULT_IFS_SH` is the POSIX default (zsh master `Src/zsh.h`) |
| Option index type | `unsigned char`, so at most 256 options | zsh master `Src/zsh.h`, `OptIndex` |
| Options restored at function exit without `LOCAL_OPTIONS` | 5: `XTRACE`, `PRINTEXITVALUE`, `LOCALOPTIONS`, `LOCALLOOPS`, `WARNNESTEDVAR` | zsh master `Src/exec.c`, `doshfunc` |
| Distinct sticky environments for sh | one per (base, `-R`, explicit `-o` set) tuple | zsh master `Src/exec.c`, `sticky_emulation_differs` |
| Work per `emulate NAME -c` | one `memcpy` of `OPT_SIZE` bytes each way plus one walk of the option hash table (`scanhashtable`) | zsh master `Src/builtin.c`, `bin_emulate`; `Src/options.c`, `installemulation`; no timing measured |

I measured no latency: the cost of a sticky function entry is a table scan, not a fork, and I make no claim beyond the code path.

## Portability

All rows are shells run through the lab's `run_lab_c` (so each cell is what a lab test asserts) or POSIX text quoted in the first row.
The mode names are the lab's families: `zsh` is native, `zsh-sh` is `zsh --emulate sh`.

| Shell | Has `emulate` | Unquoted `$x` splits | Unmatched glob | `$0` in a function | `m=010; $((m+1))` |
|---|---|---|---|---|---|
| POSIX sh | no such utility in XCU 2.15 | yes (XCU 2.6.5) | literal (XCU 2.14.3) | unchanged (XCU 2.9.5) | 9, octal constant (XCU 2.6.4) |
| macOS bash 3.2 | no | yes | literal | unchanged | 9 |
| current bash | no | yes | literal | unchanged | 9 |
| zsh native | yes | no | error | function name | 11 |
| zsh `--emulate sh` | yes | yes | literal | unchanged | 9 |
| dash | no | yes | literal | unchanged | 9 |
| ksh93 | no | yes | literal | unchanged | 11 |
| mksh | no | yes | literal | unchanged | 11 (decimal; 9 only under `set -o posix`) |
| yash | no | yes | literal | unchanged | 9 |
| posh | no | yes | literal | unchanged | 9 |
| BusyBox ash | no | yes | literal | unchanged | 9 |

Lab tests: "only zsh has an emulate builtin", "an unquoted expansion is field split in every shell except native zsh", "an unmatched glob stays literal in every shell except native zsh", "inside a function the zero parameter is unchanged in every shell except native zsh", and "the same leading-zero arithmetic across shells".
Matrix-confirmed leading-zero results are bash and dash 9 and zsh and ksh93 11, and native zsh does not field split while `zsh --emulate sh` does (shell matrix, 2026-10).
The remaining cells were measured in the shell matrix images (as of 2026-11): yash 2.58, posh 0.14.1 and BusyBox 1.37.0 ash print 9, while mksh R59 (both the 2020/10/31 and 2025/04/26 builds) prints 11 and switches to octal only with `set -o posix`; the lab now asserts these exact values.
The `echo` backslash row is deliberately absent from the table: POSIX.1-2024 makes `echo` with a backslash operand implementation-defined except on XSI systems, so zsh's sh emulation (literal, like BSD `echo`) and native zsh (interpreted) are both conforming, and the lab proves only the zsh pair (POSIX.1-2024 `echo`, OPERANDS).
Utilities are not affected: `emulate` changes shell options only, so GNU, BSD and macOS, BusyBox and uutils `awk`, `sed`, `sort` and `grep` behave identically in every mode; see [[Choosing-a-Shell]] for picking the shell rather than emulating one.
On macOS, `sh(1)` says `/bin/sh` re-execs bash, dash or zsh according to the symlink `/private/var/select/sh`; here it points at `/bin/bash` (bash 3.2.57) (macOS `sh(1)`, checked on this machine).

## Worked example

The [lab](../labs/06-zsh-emulation-modes/) has one probe script, `emu.sh`, which dispatches to four zsh-only fragments, and `emulation.bats` with 24 tests that run under every shell family: zsh families assert behaviour, all other families assert that `emulate` is absent.
Fragment `leak.zsh` shows the scope trap:

```zsh
# shellcheck shell=bash
# emulate -L is local to the function; plain emulate leaks into the caller.
emulate -R zsh
# flag OPTION: set REPLY to on or off for a shell option.
flag() { if [[ -o $1 ]]; then REPLY=on; else REPLY=off; fi; }
# report LABEL: print the current mode and SH_WORD_SPLIT.
report() {
  local mode
  mode=$(emulate)
  flag shwordsplit
  echo "$1: mode=$mode shwordsplit=$REPLY"
}
scoped() { emulate -L sh; }
leaky() { emulate sh; }
report "start"
scoped
report "after emulate -L sh in a function"
leaky
report "after emulate sh in a function"

```

Run through `./emu.sh frag leak` it prints (captured by the lab run on zsh 5.9.2, and identical under `zsh --emulate sh`):

```text
start: mode=zsh shwordsplit=off
after emulate -L sh in a function: mode=zsh shwordsplit=off
after emulate sh in a function: mode=sh shwordsplit=on
```

Fragment `sticky.zsh` reproduces the manual's `fni` and `fno` example and adds a sticky function `g` called from native zsh:

```zsh
# shellcheck shell=bash
# Functions defined inside "emulate sh -c" carry that emulation with them (sticky emulation).
emulate -R zsh
# flag OPTION: set REPLY to on or off for a shell option.
flag() { if [[ -o $1 ]]; then REPLY=on; else REPLY=off; fi; }
unsetopt cshnullglob
# shellcheck disable=SC2016 # this code is for the zsh emulation to evaluate
emulate sh -c 'fni() { setopt cshnullglob; flag cshnullglob; echo "fni: cshnullglob=$REPLY"; }
fno() { fni; flag cshnullglob; echo "fno after fni: cshnullglob=$REPLY"; }
g() { x="a b"; set -- $x; echo "g sees $# fields"; }'
fno
flag cshnullglob
echo "after fno: cshnullglob=$REPLY"
x="1 2 3"
g
m=$(emulate)
echo "after g: mode=$m"
# shellcheck disable=SC2086 # the unquoted expansion is the behavior under test
h() {
  x="a b"
  set -- $x
  echo "h sees $# fields"
}
h

```

```text
fni: cshnullglob=on
fno after fni: cshnullglob=on
after fno: cshnullglob=off
g sees 2 fields
after g: mode=zsh
h sees 1 fields
```

`fni` leaves `cshnullglob` on for `fno` because both carry the same sticky emulation, so entry and exit change no options; after `fno` returns the firewall restores the original off.
`g` splits `a b` into 2 fields although the caller is native zsh, and `h`, defined natively, sees 1.
The start-up probe, a simplified excerpt of the `startup` branch of `emu.sh` (the child command lines are verbatim, the loop and error handling are omitted):

```sh
probe='p=$PATH; path=/lab-probe; case $PATH in /lab-probe*) s=special ;; *) s=plain ;; esac; PATH=$p
x="a b"; set -- $x; echo "$(emulate) ifs=${#IFS} path=$s split=$#"'
zsh -f -c "$probe"
zsh --emulate sh -c "$probe"
zsh --emulate sh +o shwordsplit -c "$probe"
zsh -f -c "emulate sh; $probe"
```

```text
native: zsh ifs=4 path=special split=1
start-up sh: sh ifs=3 path=plain split=2
start-up sh then +o shwordsplit: sh ifs=3 path=plain split=1
in-shell sh: sh ifs=4 path=special split=2
```

The name rule, from `./emu.sh names` (the builtin, `NAME:mode`) and `./emu.sh argv0` (a zsh binary exec'd under each `argv[0]`):

```text
sh:sh  bash:sh  dash:zsh  ksh:ksh  ksh93:ksh  csh:csh  zsh:zsh  rsh:sh  xyz:zsh
sh:sh  ksh:ksh  bash:sh  zsh:zsh  dash:zsh  csh:csh  fish:zsh  xyz:zsh
```

The argv name probe pre-sets `ZDOTDIR` so Alpine's system zshenv bypasses a fallback glob that emits a diagnostic under csh emulation.
The scope fragment prints `inside the function: mode=sh`, `after the function: mode=zsh`, `after a top-level source: mode=sh`, and the lab reports `emulate -l sh lists 81 options, emulate -lR sh lists 177`.
One run of the lab, captured on zsh 5.9.2 (`aarch64-apple-darwin25.6.0`) under `LAB_SHELL=zsh`, passed all 24 tests; the same suite under `LAB_SHELL="zsh --emulate sh"` also passed 24 of 24.
The other shell families were not run here; the full matrix is the integrator's step.

## Pitfalls

> [!warning] Bare `emulate sh` in a function leaks
> Trigger: a function or hook calls `emulate sh` (or `emulate ksh`) without `-L`, then returns.
> Symptom: the caller, often the interactive prompt, now field splits every unquoted expansion, counts arrays from 0 and stops expanding `=ls`; `emulate` prints `sh` afterwards (lab: `after emulate sh in a function: mode=sh shwordsplit=on`).
> Fix: write `emulate -L sh`, which sets `LOCAL_OPTIONS`; the FAQ gave the older spelling `emulate sh; setopt localoptions` (zsh FAQ 2.1).

> [!warning] `emulate -L` in a sourced file does not scope
> Trigger: a file sourced from the top level (`. ./lib.sh`) starts with `emulate -L sh`.
> Symptom: the whole shell stays in sh mode after the `source` returns; the restoration hook exists only for function exit (lab: `after a top-level source: mode=sh`, while the same file sourced inside a function is restored).
> Fix: source it as `emulate sh -c '. ./lib.sh'`, which restores all options when the `eval` ends (by the `bin_emulate` code path), or wrap the `source` in a function.

> [!warning] Plain `emulate` is a partial reset
> Trigger: a library calls `emulate sh` or `emulate zsh` and assumes it now has a known configuration.
> Symptom: options not flagged `OPT_EMULATE` keep the caller's values; the lab's `partial.zsh` leaves `promptpercent` on after `emulate sh` and clears it only after `emulate -R sh`.
> Fix: use `emulate -LR zsh` (or `-R sh`) when you need all 177 settable options pinned, and keep the interactive environment in mind: the manual says `-R` resets everything "except for certain options describing the interactive environment".

> [!warning] Unknown names fall back to zsh
> Trigger: `emulate dash`, `emulate posix`, `emulate zhs`.
> Symptom: no error and no emulation; `emulate dash` prints `zsh` afterwards (lab: `dash:zsh`, `xyz:zsh`), while `emulate bash` quietly selects sh, so a script that wants "bash behaviour" gets neither.
> Fix: pass exactly `sh`, `ksh`, `csh` or `zsh`, and test with `[[ $(emulate) == sh ]]` after switching.

> [!warning] The builtin is not start-up emulation
> Trigger: testing portability with `emulate sh` and calling the script portable.
> Symptom: `IFS` is still four characters, `path` is still tied to `PATH`, and a scalar assignment `path=/x` under `KSH_ARRAYS` keeps the old tail, so `PATH` becomes `/x:` plus the old directories (lab `in-shell sh: ... ifs=4 path=special`).
> Fix: reproduce start-up with `zsh --emulate sh script`, or better, run the script under a real POSIX shell; [[Dash-and-Bashisms]] lists what real `sh` rejects.

> [!warning] `$0` scoping when the mode changes inside a function
> Trigger: a function defined natively calls `emulate sh` and then reads `$0`.
> Symptom: `$0` is still the function name, because `FUNCTION_ARGZERO` matters only at entry and "toggling ... does not change the current value of `$0`"; emulations use `NO_FUNCTION_ARGZERO` rather than `POSIX_ARGZERO`, which "may result in unexpected scoping of `$0`" (zsh manual, Options).
> Fix: `emulate sh -o POSIX_ARGZERO` as the manual recommends, or capture `$0` before switching.

> [!warning] Per-option patches versus whole-mode switches
> Trigger: sourcing a third-party sh script into zsh.
> Symptom: nvm patches individual functions with `nvm_is_zsh && setopt local_options shwordsplit` and `setopt local_options nonomatch` in about a dozen places, and resolves its own path with the zsh-only `${(%):-%x}` because `$0` is unreliable "under `emulate sh`" (nvm `nvm.sh`, around line 903 and lines 2125, 3036, 4495, as fetched 2026-11); each patch is correct, but missing one in a new function reintroduces the bug.
> Fix: pick one boundary: a single `emulate sh -c 'source ...'` for the whole load, or `emulate -L zsh` plus explicit options in every function, as `zsh-autosuggestions` and `zsh-syntax-highlighting` do (`emulate -L zsh` at the top of their entry points).

> [!warning] Nested sticky environments compare by identity, not by effect
> Trigger: one library defines functions under `emulate sh -c`, another under `emulate -R sh -c`, and they call each other.
> Symptom: each call crosses a firewall and options set in the callee do not reach the caller, whereas two functions under the same record share state (the manual's `fni`/`fno` case).
> Fix: use one `emulate` spelling per library and keep option state out of cross-library calls.

## Security and robustness

- Emulation widens the injection surface: `SH_WORD_SPLIT` plus `GLOB_SUBST` make an unquoted `$x` behave like sh, so a value containing spaces or `*` turns into several words and filenames; that is POSIX behaviour but it is the opposite of zsh's safer default, so quote under `emulate sh` exactly as in dash (see [[Field-Splitting-and-IFS]] and [[Pathname-Expansion]]).
- `emulate` does not sanitise the environment: `IFS`, `PATH` and `ENV` are inherited; only start-up changes `IFS`, and only an unprivileged shell reads `~/.profile` and `$ENV` (zsh master `Src/init.c`, `run_init_scripts`: both sit under `unset(PRIVILEGED)`, and `$ENV` only for interactive shells).
- Pin your own options: a plugin that relies on `nullglob`, `extendedglob` or `rcexpandparam` should say so after `emulate -L zsh`, since the user's `setopt` otherwise changes its meaning; `zsh-syntax-highlighting` even snapshots the user's options before its own `emulate -L zsh` so it can restore them for the user's code.
- `emulate -c` evaluates its string like `eval`: never build `CODE` from untrusted input, and prefer `emulate sh -c '. "$file"'` with a quoted path over string concatenation.
- Failure mode on partial coverage: a script tested only under `emulate sh` can still contain zsh-only syntax that real dash rejects; static analysis (`shellcheck -s sh`) and a real dash run catch what emulation hides, see [[Special-Built-ins-versus-Utilities]] for the builtins that differ.
- Robustness: always assert the mode you depend on (`[[ $(emulate) == zsh ]]`) in tests of library code, because a leaked mode from another plugin is silent.

## The principal's view

The decision is where the portability boundary sits, and emulation is almost never the right place for it.
Use it for three narrow jobs: sourcing sh-flavoured snippets that users expect to work in an interactive zsh (`nvm`, `sdkman`, `conda` style init files), making zsh libraries immune to the user's option set with `emulate -L zsh`, and running a program whose `argv[0]` is `sh` when a platform makes zsh `/bin/sh` (macOS can, per `sh(1)`).
For everything that ships, the contract is the shebang: `#!/bin/sh` scripts get tested under dash and BusyBox ash, `#!/bin/bash` scripts under bash, and a zsh script says `#!/usr/bin/env zsh` and begins with `emulate -L zsh`.
The trade-off is honest: emulation is cheap and in-process but approximate (81 options out of 177 move by default, start-up facts like `IFS` and `path` need a real start-up, and the manual disclaims POSIX compliance), so it proves nothing about portability.
When the logic outgrows shell, or must run on shells with no `emulate`, switch to a language with one specification (Python or Go) rather than layering more option flips; [[Choosing-a-Shell]] and [[Zsh-versus-POSIX]] carry the shell-selection side of this decision.

## Interview questions

> [!question] L5: What is the difference between running `zsh --emulate sh script` and calling `emulate sh` inside a zsh script?
>
> > [!success]- Answer
> > Both call the same `emulate()` routine, but start-up always asks for the full `-R` reset and then does extra work the builtin never does.
> > Start-up resets `IFS` to three characters, makes `path`, `fpath`, `prompt` and similar plain parameters, reads `/etc/profile` and `~/.profile` (login shells) and `$ENV` (interactive shells) instead of the zsh start-up files, and takes `HOME` only from the environment.
> > The builtin changes only the 81 options flagged as relevant to emulation (177 with `-R`), so after it `IFS` has four characters and `path` is still tied to `PATH`.
> >
> > Follow-up: Which one would you use to approximate a `#!/bin/sh` run, and what would you still not trust?

> [!question] L5: Why do zsh libraries start every function with `emulate -L zsh`?
>
> > [!success]- Answer
> > It resets the options that cause portability problems to zsh's defaults, so the user's `setopt nullglob` or `rcexpandparam` cannot change the function's meaning.
> > `-L` also sets `LOCAL_OPTIONS`, `LOCAL_TRAPS` and `LOCAL_PATTERNS`, so every change reverts when the function returns.
> > Without `-L` the reset would leak into the caller, because only `LOCAL_OPTIONS` triggers the full restore at function exit.
> >
> > Follow-up: Which options does it not reset, and how do you reset those too?

> [!question] L5: Predict the output.
> `zsh -f -c 'f() { emulate sh; }; f; x="a b"; set -- $x; echo $#'` and the same with `emulate -L sh`.
>
> > [!success]- Answer
> > The first prints `2` and the second prints `1`.
> > In the first, `emulate sh` has no `LOCAL_OPTIONS`, so `SH_WORD_SPLIT` stays on after `f` returns and `$x` splits into two words.
> > In the second, `-L` makes the change local, `f` restores native options, and the unquoted `$x` stays one word.
> >
> > Follow-up: What does `emulate` print after each of the two calls?

> [!question] L6: What is sticky emulation, and how is it implemented?
>
> > [!success]- Answer
> > `emulate NAME -c CODE` evaluates `CODE` in the new mode, restores all options afterwards, and attaches a record (base mode, `-R` bit, explicitly switched options) to every function `CODE` defines.
> > `doshfunc` compares that record with the active one by `memcmp`; if it differs it installs the emulation and the explicit options on entry and restores the saved `opts` on exit.
> > If the record is identical, as in a sticky function calling another, no change happens on entry or exit, so option changes made inside carry across the call.
> >
> > Follow-up: Why are `emulate sh -c` and `emulate -R sh -c` different environments?

> [!question] L6: This plugin works when sourced from `.zshrc` but breaks every later command, so debug it.
> The file `lib.zsh` begins with `emulate -L sh` and defines functions for the prompt; `.zshrc` does `source lib.zsh`.
>
> > [!success]- Answer
> > `-L` only restores when a function returns, and a top-level `source` is not a function, so the shell stays in sh mode after the file loads.
> > Symptoms are word-split variables, array indices off by one and `=cmd` expansion gone in everything typed afterwards.
> > Fix it by defining the logic inside functions that each begin with `emulate -L sh` (or `zsh`), or by loading with `emulate sh -c 'source lib.zsh'`, which restores all options when the evaluation ends.
> >
> > Follow-up: Would the functions the file defines still run in sh mode after the fix, and why?

> [!question] L6: What does `emulate bash` do, and what does `emulate dash` do?
>
> > [!success]- Answer
> > `emulate bash` selects sh emulation because the name test accepts `s` or `b` as the first letter, and `emulate dash` selects zsh because `d` is not in the list.
> > Unknown names are not errors; they fall through to zsh, the same rule used for the start-up name.
> > A zsh binary started under the name `bash` also emulates sh, and one started under `dash` stays native.
> >
> > Follow-up: Why is this rule dangerous for a wrapper that takes the emulation name from user input?

> [!question] L7+: Design a zsh library that must work for users with arbitrary `setopt` settings and must also source one legacy sh snippet.
> Where do you put the boundaries?
>
> > [!success]- Answer
> > Every public function starts with `emulate -L zsh`, then sets the few options it needs, so the user's configuration is cut off at one line per entry point.
> > The legacy snippet is loaded once through `emulate sh -c '. "$snippet"'`, so it runs under sh options and the shell's options are restored afterwards; functions it defines carry the sticky record, so they keep working when called later.
> > I do not put `emulate sh` at file level, and I add a test that asserts `emulate` prints the user's mode before and after loading.
> >
> > Follow-up: What breaks if the snippet's functions call back into your `emulate -L zsh` functions?

> [!question] L7+: A team proposes testing all shell scripts in CI with `zsh --emulate sh` instead of installing dash and BusyBox.
> Respond.
>
> > [!success]- Answer
> > It is not a substitute: the manual says zsh does not guarantee complete emulation or POSIX compliance, and the lab shows that zsh in sh mode still differs from the real shells in places that matter, for example `echo "a\tb"` printed a literal backslash and `t` under `emulate sh` and a tab under dash 0.5 (ad hoc here), and zsh keeps its own builtins and reserved words.
> > It can catch an unquoted-expansion bug, but a pass proves little and a failure may be a zsh artefact.
> > Run the actual `#!/bin/sh` target (dash on Debian and Ubuntu, BusyBox ash on Alpine, bash 3.2 on macOS) in the CI matrix and keep `shellcheck -s sh` as the static gate.
> >
> > Follow-up: What would change if `/bin/sh` on your fleet really were zsh?

> [!question] L7+: Why does the code restore all options at the end of `emulate -c` rather than only those the code changed?
>
> > [!success]- Answer
> > `bin_emulate` snapshots `opts` with `memcpy` before the evaluation and copies the snapshot back afterwards, which is simpler and cannot miss an option changed indirectly.
> > The cost is that `setopt` inside `-c` cannot be used to configure the outer shell, which is exactly the property a scoped emulation wants.
> > The only state that deliberately survives is the sticky record on functions defined inside.
> >
> > Follow-up: What other state does it also restore besides options?

## Related

Prerequisites: [[Zsh-Startup-Files]]

Next: [[Dash-and-Bashisms]]

See also: [[Zsh-versus-POSIX]], [[Shell-Landscape-What-Runs-Where]], [[Choosing-a-Shell]], [[Bash-POSIX-Mode]], [[Field-Splitting-and-IFS]], [[Pathname-Expansion]], [[Functions-and-Scope]], [[The-set-Builtin-and-Shell-Options]], [[Expansion-Order]], [[printf-versus-echo]], [[Restricted-Shells]], [[Strict-POSIX-Shells-posh-and-yash]]

## Further reading

- zsh manual, Shell Builtin Commands, `emulate` - the contract for `-c`, `-L`, `-R`, `-l` and the five rules for sticky emulation; <https://zsh.sourceforge.io/Doc/Release/Shell-Builtin-Commands.html>.
- zsh manual, Invocation, section 4.2 Compatibility - the options and parameters that start-up as `sh` or `ksh` sets, and the disclaimer about POSIX compliance; <https://zsh.sourceforge.io/Doc/Release/Invocation.html>.
- zsh manual, Options - per-option `<K>`, `<S>`, `<Z>` tags, `LOCAL_OPTIONS`, `POSIX_ARGZERO`, `SH_WORD_SPLIT`; <https://zsh.sourceforge.io/Doc/Release/Options.html>.
- zsh source, `Src/options.c` (`emulate`, `installemulation`), `Src/builtin.c` (`bin_emulate`), `Src/exec.c` (`doshfunc`, `sticky_emulation_differs`), `Src/init.c` (`parseopts_setemulate`, `run_init_scripts`) - the mechanism end to end; <https://github.com/zsh-users/zsh>.
- zsh FAQ chapter 2, section 2.1 and 2.8 - the maintainers' own account of what compatibility means, and why not to run bash scripts under zsh; <https://zsh.sourceforge.io/FAQ/zshfaq02.html>.
- POSIX.1-2024 XCU chapter 2 (2.6.4, 2.6.5, 2.9.5, 2.14.3) and `echo` - the behaviours sh emulation targets; <https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html>.
- `zsh-syntax-highlighting` and `zsh-autosuggestions` sources - the production pattern of `emulate -L zsh` at every entry point; <https://github.com/zsh-users/zsh-syntax-highlighting>.
- `nvm.sh` - a large sh script that is sourced into zsh and patches option by option; <https://github.com/nvm-sh/nvm>.
