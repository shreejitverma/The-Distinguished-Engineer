---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Doc/Zsh/compsys.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Doc/Zsh/compwid.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Doc/Zsh/params.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/compcore.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/complete.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/Zle/computil.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/params.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/compinit"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/compaudit"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/compdump"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/bashcompinit"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Core/_main_complete"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Core/_dispatch"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Core/_normal"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Completer/_complete"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Utility/_arguments"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Utility/_call_program"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Utility/_store_cache"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Utility/_retrieve_cache"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Utility/_cache_invalid"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Etc/completion-style-guide"
  - "https://docs.brew.sh/Shell-Completion"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/compinit"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Utility/_comp_locale"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Core/_wanted"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Base/Core/_all_labels"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Completion/Unix/Command/_gnu_generic"
---

# Writing zsh Completions

> [!summary] Claim
> A zsh completion is a shell function that the TAB widget calls inside the running shell, which describes candidates to the `compadd` builtin through a context string that the user's `zstyle` settings can reshape, and which `compinit` finds by reading the first line of every `_*` file on `fpath`.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `compinit` maps command names to functions by reading line 1 (`#compdef name`) of each `_*` file on `fpath`; TAB runs `_main_complete`, which runs completers, which run your function in-process, which calls `compadd`.
- Rule: describe the command with `_arguments`, `_describe` and `_wanted` instead of calling `compadd` directly, so the tag, the description and every user style (`tag-order`, `ignored-patterns`, `format`, `group-name`) still apply.
- Trap: `compinit` decides whether its dump is stale from only the file count and `ZSH_VERSION`, so editing a `#compdef` line (or any change that keeps the count) leaves the old binding until you delete `.zcompdump`.
- Portability: this is zsh only; `zsh --emulate sh` has no `fpath` array and no `zstyle` until `zmodload zsh/zutil`, and bash, dash, ksh93, mksh, yash, posh and BusyBox ash have none of these builtins; POSIX specifies only fixed pathname completion in vi-mode editing (the `\`, `*` and `=` commands) and nothing programmable.
- When not to use it: for a command whose users span shells, generate the completion from the CLI's own spec (or ship thin per-shell stubs that call the tool), and do not write `_arguments --` completions for untrusted commands, because it executes `CMD --help` on every first TAB.

## Mental model

```mermaid
flowchart TD
  K["TAB key<br/>complete-word widget"] --> M["_main_complete<br/>compinit rebinds 8 widgets to it"]
  M --> C["completers from the completer style<br/>default: _complete then _ignored"]
  C --> N["_complete calls _normal<br/>or the -context- function"]
  N --> D["_dispatch looks up _comps<br/>-p patterns, name, -P patterns"]
  D --> F["_labtool<br/>autoloaded from fpath"]
  F --> A["_arguments, _describe, _wanted<br/>look up zstyle by context string"]
  A --> P["compadd builtin<br/>addmatches in compcore.c"]
  P --> Z["zle lists, inserts or opens a menu"]
  I["compinit: scan fpath, read line 1 of _* files<br/>fill _comps, write .zcompdump"] -.-> D
```

The TAB key is bound to a completion widget that `compinit` redefined to call `_main_complete` (`zle -C name .complete-word _main_complete`), so the C code in `Src/Zle/compcore.c` calls back into shell code and waits for the shell function to add matches.
`_main_complete` sets up a sane option environment, then tries each completer in the `completer` style in turn and stops at the first that returns zero.
The `_complete` completer asks `_normal` to find the command word, and `_dispatch` looks the name up in the `_comps` associative array that `compinit` filled (after trying `-p` pattern functions, before trying `-P` ones).
The matched function, here `_labtool`, never calls `compadd` first: it calls helpers such as `_arguments`, `_describe` and `_wanted`, which build the context string `:completion:function:completer:command:argument:tag`, look up the user's styles for that exact string, and only then call `compadd` with the resulting options.
The dotted arrow is the one-time work `compinit` does at shell start, which is why a stale dump (the trap above) breaks the "name to function" edge without touching anything else.

## How it works

Facts below were read from the zsh source tree at commit `fcfdef8b` of `zsh-users/zsh` (master, 2026-11-17) and checked against two installed builds: zsh 5.9.2 (Nix, aarch64 macOS) and Apple's `/bin/zsh` 5.9.
Behavior that the lab proves is marked (lab).

### Layer 1: completion widgets and the C side

A completion widget is created with `zle -C name builtin-widget function`.
The second argument must be one of the builtin completion widgets (`complete-word`, `expand-or-complete`, `expand-or-complete-prefix`, `menu-complete`, `menu-expand-or-complete`, `reverse-menu-complete`, `list-choices`, `delete-char-or-list`), and the shell function runs with standard input closed (`Doc/Zsh/compwid.yo`, "Description").
When the function returns, the C code treats the matches the way the named builtin widget would: list them, insert the unambiguous prefix, or enter a menu.
In `Src/Zle/compcore.c`, `makecomplist()` calls `callcompfunc(s, compfunc)`, and `callcompfunc()` looks the function up with `getshfunc()`, publishes the special parameters, and runs it (`compcore.c`, `makecomplist`, `callcompfunc`).
The `compadd` builtin is `bin_compadd()` in `Src/Zle/complete.c`, which hands its arguments to `addmatches()` in `compcore.c` (`complete.c`, `bin_compadd`; `compcore.c`, `addmatches`).

Inside a completion function a set of parameters is special, and outside it they are ordinary names (`compwid.yo`, "Completion Special Parameters"):

- `words` and `CURRENT`: the command line split into words and the index of the word under the cursor (only correct while `KSH_ARRAYS` is off).
- `PREFIX` and `SUFFIX`: the part of the current word before and after the cursor; `IPREFIX` and `ISUFFIX` hold parts already "consumed" that are not part of the matched string; `QIPREFIX` and `QISUFFIX` hold quote text.
- `compstate`: an associative array (`context`, `nmatches`, `insert`, `list`, `quote`, `old_list`, and more) through which the function and the C code exchange state.
- Values are restored on every function exit, except `compstate`.

`compadd` splits each match into seven fields, `ipre apre hpre body hsuf asuf isuf`, where `-P` and `-S` give the visible added prefix and suffix, `-p` and `-s` a hidden part that must still match, and `-i` and `-I` an ignored part (`compwid.yo`, "Completion Builtin Commands").
The flags that matter most when writing functions:

| Flag | Effect |
|------|--------|
| `-X text`, `-x text` | Print an explanation above the group; `-x` prints it even with no matches. |
| `-J name`, `-V name` | Put matches in a sorted group (`-J`) or an unsorted group (`-V`, equal to `-J` plus `-o nosort`). |
| `-d array` | Display strings, one per completion, shown instead of the match. |
| `-S suffix`, `-q`, `-r chars` | Add a suffix and decide when typing the next character removes it. |
| `-f` | Mark the matches as file names (adds `/` after directories, enables `LIST_TYPES` markers). |
| `-U` | Add all completions without matching (the function does its own matching). |
| `-O array`, `-A array` | Do not add; store the matching words (`-O`) or the internally generated strings (`-A`) in an array. |
| `-F array` | Ignore completions that match any pattern in the array. |
| `-M spec` | Local match specification (case folding, partial words), e.g. the `_arguments` default `r:\|[_-]=* r:\|=*`. |
| `-Q` | Do not quote shell metacharacters in the matches. |

`compset` edits the special parameters and returns a status you can test: `compset -P '*='` moves everything up to the last `=` from `PREFIX` to `IPREFIX` (the lab uses it for `--set=KEY=VALUE`), `-p n` moves a fixed count, `-S` and `-s` do the same for `SUFFIX`, `-n begin end` and `-N beg-pat end-pat` trim the `words` array, and `-q` splits a quoted word into words (`compwid.yo`, `compset`).

### Layer 2: `compinit`, the dump, and the audit

`compinit` is a shell function; `autoload -Uz compinit; compinit` is the whole user-facing setup (`compsys.yo`, "Use of compinit").
Reading `Completion/compinit` (seen in full), it does these things in order:

1. Parses `-C -d file -D -i -u -w` with `zparseopts`.
2. Declares the registries as hidden globals: `_comps` (name to function), `_services` (name to service), `_patcomps` (`-p` patterns), `_postpatcomps` (`-P` patterns), `_compautos` (`#autoload` helpers), `_lastcomp`.
3. Defines `_comp_options`, the set of options every completion function runs under (for example `extendedglob`, `nullglob`, `rcexpandparam`, `NO_shwordsplit`, `NO_ksharrays`, `NO_aliases`), and `_comp_setup`, a string each entry point `eval`s: it saves the caller's options, applies `_comp_options`, sets `IFS` to space, tab, CR, newline and NUL, runs `exec </dev/null`, clears the `ZERR` trap, and unsets `REPORTTIME`.
4. Defines `compdef` (so `compdef` does not exist before `compinit` runs).
5. Runs `compaudit` unless `-C` was given, and with `-i` or `-u` decides what to do about insecure directories.
6. If a dump file exists, reads its first line and compares two things: the file count `$_i_line[2]` against `$#_i_files`, and the version `$_i_line[4]` against `$ZSH_VERSION`.
   If both match, it `source`s the dump and skips the scan.
7. Otherwise scans every `_*` file in every `fpath` directory, reads its first line with `read -rA`, and for `#compdef` calls `compdef -na name words...`, for `#autoload` runs `autoload -rUz`.
8. Calls `compdump` to write the dump.
9. Redefines the eight builtin completion widgets (and `menu-select` if `zsh/complist` is loaded) as `zle -C name .name _main_complete`, and rebinds a TAB bound to `expand-or-complete` to `complete-word` when `_expand` is among the completers.
10. Re-arms itself (`unfunction compinit compaudit; autoload -RUz compinit compaudit`).

The dump (`${ZDOTDIR:-$HOME}/.zcompdump` by default) starts with the line `#files: N<TAB>version: V`, then the five registries as assignments, the `zle -C` and `bindkey` lines for widgets whose names start with `_`, and an `autoload -Uz` list (`Completion/compdump`).
`compdump` writes to `DUMP.HOST.PID` and finishes with `mv -f` onto the real name, so readers never see a half-written dump (`compdump`, last lines).
The staleness test is only (file count, version), so adding or removing a function file triggers a rebuild, and changing the contents of a file does not (lab; `compsys.yo` says the same: "if the name of a function or the arguments in the first line of a `#compdef` function change, it is easiest to delete the dump file by hand").
`-w` explains why a dump was skipped; the wording differs between releases (the `zsh-5.9` tag, which Apple's `/bin/zsh` 5.9 ships, prints "Loading dump file skipped, regenerating because: number of files in dump N differ from files found in `$fpath` M", while Nix zsh 5.9.2 and master drop ", regenerating" and print "Loading dump file skipped because: ..."; `Completion/compinit` at both refs), so scripts must not parse it (lab asserts only the stable clause).

`compaudit` (`Completion/compaudit`) builds the list of directories to check from `fpath`, and flags a directory when it is group-writable or world-writable, or not owned by root, the current EUID, or the owner of the running zsh binary (read from `/proc/PID/exe` where that exists); it also flags `.zwc` digest files and `_*` files with untrusted owners, and the parent of an `fpath` directory when the parent is writable.
The glob qualifiers are joined with commas, which means OR: a directory you own with mode 0777 is still flagged (lab: `compaudit` returns 1 and prints "There are insecure directories:" for a 0777 directory owned by the caller, and returns 0 for the same directory at 0755).
There is one softening: if the user's primary group is named like the login and has no other members (Red Hat style private groups), group-writable alone does not flag, but world-writable still does.
Without `-u` or `-i`, `compinit` asks `Ignore insecure directories and continue [y] or abort compinit [n]?` and says it should not be called from non-interactive shells (header comment of `compinit`).
`-C` skips the audit and the rebuild check entirely when the dump exists (`compsys.yo`: "This security check is skipped entirely when the -C option is given, provided the dumpfile exists").

### Layer 3: how a command name becomes a function

`_normal` (`Completion/Base/Core/_normal`, `#compdef -command-line-`) handles `CURRENT` equal to 1 by consulting `_comps[-command-]`; for later words it calls `_set_command` and then `_dispatch` with the command, its resolved variants and `-default-`.
`_dispatch` (`Completion/Base/Core/_dispatch`) does, for the candidate names in order:

1. Run every `-p` pattern function whose pattern matches (`_patcomps`), unless `_compskip` says `all` or `patterns`.
2. Look each name up in `_comps` (after removing quotes with `(Q)`) and stop at the first hit, which also selects the `service` (`_services[name]`, set by `cmd=service` forms).
3. `eval` the function string, then run `-P` functions (`_postpatcomps`) unless skipped.
4. Fall back to the `-default-` entry.

`eval "$comp"` means the value of `_comps[x]` can be a function name or arbitrary shell code, which is why `compdef '_files -g "*.h"' baz` works (lab: `_comps[baz]` is the literal string `_files -g "*.h"`).
`compdef` forms (lab): `compdef -n f cmd` keeps an existing binding, `compdef cmd=svc` copies the function and records `_services[cmd]=svc`, and `compdef -d cmd` deletes.
Contexts other than commands use names in dashes: `-redirect-`, `-value-`, `-parameter-`, `-tilde-`, `-command-`, `-default-`, `-first-` and others, with the `-redirect-,OP,CMD` and `-value-,NAME,CMD` forms falling back by replacing fields with `-default-` (`compsys.yo`, "Autoloaded Files").
`_complete` (`Completion/Base/Completer/_complete`) runs `_comps[-first-]` before anything else, treats `compstate[context]` equal to `command` as "ask `_normal`", and for any other context looks up `_comps[-context-]` and then `-default-`.

### Layer 4: contexts, tags and styles

A style lookup uses a context string with a fixed shape: `:completion:FUNCTION:COMPLETER:COMMAND:ARGUMENT:TAG`, with empty fields left empty but their colons present (`compsys.yo`, "Overview").
The string is built up as control passes through the system: `_main_complete` adds `:completion:`, a completer adds its name (underscores turned into hyphens, `_complete` becomes `complete`), `_arguments` and friends add `argument-N`, `option-NAME-N` or `argument-rest`, and `_tags` adds the tag.
The lab's `curcontext` strings show this: `:complete:labtool:argument-1`, `:complete:labtool-deploy:argument-1`, `:complete:labtool-build:option-j-1`, `:complete:labtool:option--set-1` (lab; the leading `:completion:` is added at lookup time).
`zstyle PATTERN STYLE VALUES...` stores a style; lookup picks the most specific matching pattern, preferring strings to patterns and longer patterns to `*`, and definition order does not matter (`compsys.yo`).
A pattern that tests a middle field with anything other than `*` should spell out all six colons, or `:completion:*:foo:*` can match `foo` against the completer field instead of the command (`compsys.yo`, "Overview").

The styles a function author must know exist:

| Style | What it controls |
|-------|------------------|
| `completer` | The ordered completers; default `_complete _ignored` (`compsys.yo`). |
| `tag-order` | Which tags are tried, in which sets; a lone `-` value turns the context off (lab). |
| `ignored-patterns`, `matcher-list`, `group-name`, `format`, `verbose`, `menu`, `list-colors` | Filtering, matching, grouping and presentation per tag. |
| `use-cache`, `cache-path`, `cache-policy` | The optional persistent cache layer (see below). |
| `command` | Lets the user override an external command a function calls through `_call_program`. |

### Layer 5: writing the function

A completion file is named `_cmd`, begins with `#compdef cmd` on its first line, and lives in a directory on `fpath` that is set before `compinit` runs (Homebrew's documentation says the same about its directory: `eval "$(brew shellenv)"` must run before zsh initialises completion).
The file body may define helper functions and ends with a call such as `_labtool "$@"`, the convention the shipped files follow.
A file that only defines `_labtool` and never calls it also works on the first TAB in zsh 5.9.2 (checked here), so that is not the failure mode people expect.

`_arguments` is the workhorse (`compsys.yo`, `_arguments`; implemented over the `comparguments` builtin in `Src/Zle/computil.c`, `bin_comparguments`).
Its spec grammar:

| Spec | Meaning |
|------|---------|
| `-opt[explanation]` | A flag; the bracket text is the description shown when `verbose` is set. |
| `-opt+` and `-opt-` | Argument may be in the same word or the next (`+`), or must be in the same word (`-`). |
| `--opt=` and `--opt=-` | Argument after `=` or next word (`=`); only after `=` (`=-`). |
| `-opt:message:action` | One mandatory argument; `::` makes it optional; repeat the group for several arguments. |
| `N:message:action`, `:message:action`, `*:message:action` | The Nth normal argument, the next one, or all remaining ones. |
| `(-a -b)-c`, `(- : *)--version` | Exclusion list: if `-c` is present, offer none of `-a`, `-b`; `-` means all options, `:` all normal arguments, `*` the rest arguments. |
| `*-opt` | The option may repeat; otherwise it is not offered again once present. |
| `->state` action | Do not complete here; set `$state` and return so the caller can handle it. |
| action `(a b c)` or `((a\:desc b\:desc))` | A literal word list, or a list with descriptions (colon escaped). |
| action `{code}`, ` word...`, or a function name | Evaluate code, run a command unchanged (leading space), or call a function with the `compadd` options appended. |

Flags: `-C` modifies `curcontext` for `->state` actions, `-s` allows option stacking (`-xy`), `-S` stops completing options after `--`, `-A pat` stops after the first non-option, `-R` returns 300 when a state is pending, `-n` sets `NORMARG`, `-0` uses NUL joins in `opt_args`.
A function that uses `->state` must declare `local context state state_descr line` and `typeset -A opt_args`, or `_arguments` writes those names into the global environment (`compsys.yo`).
The lab's `_labtool` shows the standard shape: `_arguments -C ... ': :->command' '*:: :->args'`, then `case $state`, where the `*::` form (two colons) rewrites `words` and `CURRENT` to cover only the arguments after the subcommand, and `curcontext="${curcontext%:*:*}:labtool-$line[1]:"` puts the subcommand in the command field of the context so users can write `zstyle ':completion:*:*:labtool-deploy:*:*'`.

Which helper adds matches decides whether styles apply:

| Helper | Use it when |
|--------|-------------|
| `_describe -t tag 'description' array` | Candidates with `name:description` pairs; calls the `compdescribe` builtin (`computil.c`), honors `verbose` and `list-grouped`; entries with a literal colon need `\:`. |
| `_wanted tag expl 'desc' compadd -- words` | One tag: tests whether the user wants it, builds `$expl`, runs the command with the options inserted. |
| `_alternative 'tag:desc:action' ...` | Several tags with simple actions. |
| `_tags t1 t2` plus `while _tags; do _requested t1 expl 'd' compadd ...; done` | Several tags with different code per tag, and the user's `tag-order` deciding the order. |
| `_values`, `_sequence`, `_multi_parts`, `_files`, `_users`, `_hosts`, `_path_files` | Typed completions that already do the above. |
| bare `compadd` | Almost never: it skips the tag test, the description, and every style (lab). |

`_wanted` is a loop: `_tags` registers the tag, then `_all_labels` iterates its labels by calling the `comptags -A` builtin, which reports which tag set the user's `tag-order` selected (`Completion/Base/Core/_wanted`, `_all_labels`; `_next_label` does the same for hand-written loops).
The style guide's rule is blunt: "If you have just written down a `compadd` without a `"$expl[@]"` (or equivalent), you have just made an error" (`Etc/completion-style-guide`, "Descriptions").
The return-status contract matters as much: return zero if and only if matches were added, because `_main_complete` stops calling further completers on the first zero (`compsys.yo`, "Control Functions"), and callers use the status to decide what to try next (style guide, "Misc. remarks" item 4).

### Matching: which candidates survive the current word

By default the current word becomes a pattern with `*` appended (or inserted at the cursor when `COMPLETE_IN_WORD` is set), and only candidates that match it are offered (`compwid.yo`, "Completion Matching Control").
A match specification broadens that pattern; a matcher is a letter, a colon, patterns separated by pipes, an equals sign and another pattern, for example `m:{a-z}={A-Z}` for case-insensitive lowercase input.
Function authors pass specifications with `compadd -M`, but users are expected to use the `matcher-list` and `matcher` styles instead, and `-M` is ignored when the word contains a glob pattern under `GLOB_COMPLETE` or when `compstate[pattern_match]` is set.
`matcher-list` is tried one element at a time and each element reruns the whole completion, so the documentation's rule of thumb is one to three strings for acceptable performance, while several matchers in one string cost little (`compsys.yo`, style `matcher-list`).
`_arguments` applies its own default (`r:|[_-]=* r:|=*`), which is why `-f-b` can complete to `-foo-bar`.
Use `compadd -U` only when the function does the matching itself (for example a server-side search), because it adds every candidate unfiltered.

### Layer 6: cost, caching, and calling other programs

Anything that shells out at TAB time pays on every TAB.
`_call_program TAG cmd args...` runs the command through `eval` with the locale categories reset to `C` (except `LC_CTYPE`), and lets the user substitute a command through the `command` style with that tag (`Completion/Base/Utility/_call_program`).
Because it is `eval`, arguments built from data need quoting such as `${(q-)file}` (style guide, item 9).
The cache layer is three functions: `_store_cache ID var...` writes the named parameters as shell code to `${cache-path:-${ZDOTDIR:-$HOME}/.zcompcache}/ID` (creating the directory with `mkdir -m 0700`, lab: mode `700` in octal), `_retrieve_cache ID` `source`s that file, and `_cache_invalid ID` runs the function named by the `cache-policy` style and treats status 0 as "rebuild".
Nothing happens unless the `use-cache` style is true.
Two behaviors follow from the source and are lab-proven: with no `cache-policy`, `_cache_invalid` returns 1 forever (the cache never expires), and `_retrieve_cache` executes whatever the file contains.
The documented policy example rebuilds after a week: `oldp=( "$1"(Nm+7) ); (( $#oldp ))`.

### Debugging and the legacy and bash-compatible paths

`^Xh` (`_complete_help`) shows every context and tag available at the cursor, which is how you find the pattern for a `zstyle`; `^X?` (`_complete_debug`) performs the completion and captures a trace of the shell commands it ran in a temporary file, one file per attempt, and pushes a command to view it onto the buffer stack; `zstyle ':completion:*' show-completer true` prints which completer is running (`compsys.yo`, "Bindable Commands" and `_main_complete` source).
`_complete_help` and `^X?` are the first tools to reach for; the lab's `capture.zsh` is the scripted equivalent.
`bashcompinit` defines `complete` and `compgen` in zsh so bash-style specs can be sourced; its `_bash_complete` sets `COMP_WORDS`, `COMP_CWORD` (`CURRENT - 1`), `COMP_POINT`, `COMP_LINE`, a fake `BASH_VERSINFO` of `2 05b 0 1 release`, calls `compgen`, and feeds the results to `compadd` (`Completion/bashcompinit`); see [[Writing-bash-Completions]] for the bash side.
The older `compctl` system still exists behind the `use-compctl` style and `compcall`, and new code should not use it.

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| Fields in a context string | 6 colon-separated parts: `completion`, function, completer, command, argument, tag | `compsys.yo`, "Overview" (as of 2026-11) |
| `compinit` dump staleness test | file count and `ZSH_VERSION` only | `Completion/compinit`; lab |
| Dump header | `#files: N<TAB>version: V`; this machine: `#files: 999 version: 5.9.2` | `Completion/compdump`; measured here with `zsh -f` on Nix zsh 5.9.2, aarch64 macOS |
| Dump size and registry size | 52426 bytes, 1849 entries in `_comps` | measured here, same build, one run |
| Baseline shell start | median 14 ms (min 13, max 18, n=15) for `zsh -f -c true` | measured here with a perl wrapper that adds a few ms |
| `compinit -u -d dump`, valid dump | median 46 ms (min 43, max 63, n=15) | measured here |
| `compinit -C -d dump` | median 27 ms (min 27, max 29, n=15) | measured here |
| `compinit -D -u`, full `fpath` scan, no dump | median 174 ms (min 169, max 266, n=15) | measured here |
| Files below which `compinit` and `compaudit` add `_compdir` subdirectories | fewer than 20 `_*` files (also done whenever `_compdir` ends in `/Base` or has a `Base` subdirectory) | `Completion/compaudit` (`$#_i_files -lt 20 \|\| $_compdir = */Base \|\| -d $_compdir/Base`) |
| Cache directory mode created by `_store_cache` | `0700` (the lab prints `700` in octal) | lab; `mkdir -m 0700` in `Completion/Base/Utility/_store_cache` |
| `_arguments` default match spec | `r:\|[_-]=* r:\|=*` (partial words after `_` and `-`) | `compsys.yo`, `_arguments -M` |
| Default `completer` style | `_complete _ignored` | `compsys.yo`, style `completer` |
| Return status when a `->state` is pending and `-R` is given | 300 | `compsys.yo`, `_arguments -R` |
| `_arguments --` | executes `WORD1 --help` once per command, caches in `_args_cache_NAME` | `Completion/Base/Utility/_arguments` (`_call_program ... --help`) |
| Time limit on a completion function | none; a long call blocks the line editor, and `SIGINT` aborts it (`TRAPINT` in `_main_complete` returns 130) | `Completion/Base/Core/_main_complete` |

The three timings share one script and one machine, so read them as ratios: a valid dump costs about 32 ms above bare shell start, `-C` about 13 ms, and a rebuild about 160 ms; the exact figures move with `fpath` size, filesystem, and CPU.

## Portability

Rows marked "lab" are asserted by `writing-zsh-completions.bats`; the absence checks and the `autoload` probe for the container-only shells were measured in the shell matrix (Debian 13 and Alpine 3.22 images, 2026-11).

| Shell | Completion system | Evidence |
|-------|-------------------|----------|
| POSIX sh | Nothing programmable. The `sh` utility specifies vi-mode command line editing, whose only completion is fixed pathname expansion of the current bigword: `\` completes it to the longest unique match (appending `/` for a directory), `*` inserts every match, and `=` lists them. | POSIX.1-2024 XCU `sh`, "Command Line Editing (vi-mode)", [pubs.opengroup.org](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html) |
| macOS bash 3.2 | None of `compdef`, `compinit`, `compaudit`, `zstyle`, `zmodload`, `compadd`, `compset`; bash has its own `complete` and `compgen`, see [[Writing-bash-Completions]] | lab, run here with `/bin/bash` 3.2.57 |
| Current bash | Same absence of the zsh builtins | lab, run here with bash 5.3.15 |
| zsh native | Full system; `fpath` is an array tied to `FPATH`; `zstyle` is an autoloadable builtin | lab; `Src/params.c` (tied `fpath`/`FPATH`) |
| `zsh --emulate sh` | `fpath` array does not exist (`${#fpath}` is 0), `FPATH` is a plain colon string, and `zstyle` is not a command until `zmodload zsh/zutil` | lab (run here with Nix zsh 5.9.2 and Apple `/bin/zsh` 5.9); `special_params_sh` in `Src/params.c` |
| dash | None | lab, run here with dash |
| ksh93 | No zsh builtins; `autoload` exists as a command (a predefined alias for `typeset -fu` in ksh93u+ 2012, a builtin in ksh93u+m 1.0.10) | lab, run here with ksh93u+ 2012-08-01; ksh93u+m 1.0.10 measured in the shell matrix (Debian) |
| mksh | No zsh builtins; `autoload` present as a predefined alias for `typeset -fu` | measured in the shell matrix (mksh R59 on Debian and Alpine) |
| yash, posh | No zsh builtins; no `autoload` | measured in the shell matrix (yash on Alpine, posh 0.14.1 on Debian) |
| BusyBox ash | No zsh builtins; no `autoload` | measured in the shell matrix (BusyBox 1.37.0 on Debian and Alpine) |
| `_arguments --` and `_gnu_generic` on GNU, BSD, macOS, BusyBox, uutils tools | They parse `CMD --help` output in GNU style (`-C, --directory=DIR`), so they need a command that accepts `--help` and prints it on stdout; macOS `/bin/ls --help` (BSD) prints nothing on stdout and exits 1 with only a usage line on stderr, so there is nothing to parse (as of 2026-11, measured on macOS 26 host) | `compsys.yo`, "Deriving spec forms from the help output"; `Completion/Unix/Command/_gnu_generic` |

Two versions of zsh behaved identically on every lab assertion: Nix zsh 5.9.2 and Apple's `/bin/zsh` 5.9, both aarch64 macOS (lab).
The `-w` message is the one thing that differed between them: Apple's 5.9 matches the `zsh-5.9` tag ("skipped, regenerating because:"), and 5.9.2 matches master ("skipped because:"), which is why the lab matches only the stable clause.
An unquoted parameter is not field split in native zsh and is in `zsh --emulate sh` (measured in the shell matrix); completion code runs under `_comp_options`, which includes `NO_shwordsplit`, so function bodies follow native rules even when the user's interactive shell is configured differently.

## Worked example

[lab](../labs/21-writing-zsh-completions/)

The lab's completion function is the whole of `_labtool` below (verbatim).
It has a global option group with exclusions, a `->state` machine for subcommands, `_describe` for descriptions, `_files -g`, `compset -P` for `KEY=VALUE`, and `_wanted` for a tagged list.

```zsh
#compdef labtool

# Completion function for the lab's `labtool` command.
# Shape: global options, a subcommand state machine, per-subcommand options.

_labtool_targets() {
  local -a targets
  targets=(
    'prod:production cluster'
    'stage:staging cluster'
    'dev:developer sandbox'
  )
  _describe -t targets 'deploy target' targets
}

# Complete KEY=VALUE: keys first, then values once the `=` is on the line.
_labtool_keyval() {
  if compset -P '*='; then
    _wanted values expl 'value' compadd -- on off
  else
    _wanted keys expl 'key' compadd -S= -- color level
  fi
}

_labtool() {
  local curcontext="$curcontext" state state_descr line ret=1
  typeset -A opt_args

  _arguments -C \
    '(- : *)--version[print the version]' \
    '(-v --verbose)'{-v,--verbose}'[print more detail]' \
    '--config=[use the given config file]:config file:_files' \
    '--set=[set a key]: :_labtool_keyval' \
    ': :->command' \
    '*:: :->args' && ret=0

  case $state in
    command)
      local -a commands
      commands=(
        'build:compile the project'
        'deploy:ship a build to a target'
        'status:show the current state'
      )
      _describe -t commands 'labtool command' commands && ret=0
      ;;
    args)
      curcontext="${curcontext%:*:*}:labtool-$line[1]:"
      case $line[1] in
        build)
          _arguments \
            '(-j --jobs)'{-j+,--jobs=}'[parallel jobs]:jobs:(1 2 4 8)' \
            '*:source file:_files -g "*.c"' && ret=0
          ;;
        deploy)
          _arguments \
            '--dry-run[do not change anything]' \
            ':target:_labtool_targets' && ret=0
          ;;
        status)
          _wanted formats expl 'output format' compadd -- text json && ret=0
          ;;
      esac
      ;;
  esac
  return ret
}

_labtool "$@"
```

The driver `capture.zsh` is what makes this testable without screen scraping.
It starts a real interactive `zsh -d -i` on a pseudo-terminal with `zsh/zpty`, loads `compinit` with the lab directory first on `fpath`, presses TAB after each line, and logs what reached `compadd`.
The core of it is this simplified excerpt of the rc file it generates (`LOG` stands for the log path):

```zsh
compadd() {
  local -a m
  builtin compadd -O m "$@"     # -O stores the words that match, adds nothing
  print -r -- "${curcontext}	${(j: :)m}" >>LOG
  builtin compadd "$@"          # now really add them
}
_lab_complete() {
  _main_complete "$@"
  local r=$?
  print "STATUS $r ${compstate[nmatches]}" >>LOG
  return $r
}
zle -C lab-complete complete-word _lab_complete
bindkey '^I' lab-complete
```

A shell function named `compadd` shadows the builtin for every completion helper, `-O` makes the builtin report the matches that survive filtering against the current word without inserting them, and the `STATUS` line is a completion-finished marker written by the widget itself, so the driver never races against typeahead (zle skips completion while input is pending, so the driver sends a line plus TAB, waits for the marker, then clears the line with `^U`).

Expected output from `capture.zsh WORK . 'labtool ' 'labtool de' 'labtool deploy ' 'labtool -' 'labtool -v --ver' 'labtool --version ' 'labtool build -j ' 'labtool build ' 'labtool status ' 'labtool nope' 'labtool --set=' 'labtool --set=color='` (captured from three identical runs here under Nix zsh 5.9.2; the bats file asserts each case exactly):

```text
CASE labtool 
MATCH :complete:labtool:argument-1 build
MATCH :complete:labtool:argument-1 deploy
MATCH :complete:labtool:argument-1 status
CASE labtool de
MATCH :complete:labtool:argument-1 deploy
CASE labtool deploy 
MATCH :complete:labtool-deploy:argument-1 dev
MATCH :complete:labtool-deploy:argument-1 prod
MATCH :complete:labtool-deploy:argument-1 stage
CASE labtool -
MATCH :complete:labtool:options --config
MATCH :complete:labtool:options --set
MATCH :complete:labtool:options --verbose
MATCH :complete:labtool:options --version
MATCH :complete:labtool:options -v
CASE labtool -v --ver
MATCH :complete:labtool:options --version
CASE labtool --version 
CASE labtool build -j 
MATCH :complete:labtool-build:option-j-1 1
MATCH :complete:labtool-build:option-j-1 2
MATCH :complete:labtool-build:option-j-1 4
MATCH :complete:labtool-build:option-j-1 8
CASE labtool build 
MATCH :complete:labtool-build:argument-rest a.c
MATCH :complete:labtool-build:argument-rest sub
CASE labtool status 
MATCH :complete:labtool-status: json
MATCH :complete:labtool-status: text
CASE labtool nope
CASE labtool --set=
MATCH :complete:labtool:option--set-1 color
MATCH :complete:labtool:option--set-1 level
CASE labtool --set=color=
MATCH :complete:labtool:option--set-1 off
MATCH :complete:labtool:option--set-1 on
```

Read the output as a map of the mechanism.
`labtool -v --ver` offers only `--version`, because the `(-v --verbose)` exclusion removed `--verbose`.
`labtool --version ` offers nothing, because `(- : *)` excluded every option and normal argument.
`labtool build ` offers `a.c` and the directory `sub` but not `b.h`, which is `_files -g "*.c"`.
`labtool deploy ` is under `labtool-deploy` because the `args` state rewrote `curcontext`.

The dump trap, from `compinit-probe.zsh` (each line is a separate zsh process; the file counts are environment specific, the relations are what the lab asserts):

```text
seed          -> two files _labone, _labtwo
run           -> HEADER #files: N version: 5.9.2      COMP labone _labone      COMP labthree none
add _labthree
run -w        -> ... number of files in dump N differ from files found in $fpath N+1
              -> HEADER #files: N+1 ...               COMP labthree _labthree
retarget      -> _labone line 1 becomes "#compdef labone-renamed" (count unchanged)
run           -> COMP labone _labone  COMP labone-renamed none      (stale)
rm dump; run  -> COMP labone none     COMP labone-renamed _labone   (fixed)
```

Run the lab with `bats labs/21-writing-zsh-completions/writing-zsh-completions.bats`, or with `LAB_SHELL="zsh --emulate sh"` to see the sh-emulation arm.
Under a non-zsh shell every test instead asserts that `compdef`, `compinit`, `compaudit`, `zstyle`, `zmodload`, `compadd` and `compset` are absent.

## Pitfalls

> [!warning] Stale `.zcompdump` after editing a `#compdef` line
> Trigger: you rename a command in line 1 of `_foo`, or change `#compdef a` to `#compdef a b`, without adding or removing a file.
> Symptom: the old binding keeps working and the new one does nothing, in every new shell, until you `rm ~/.zcompdump*`; `compinit -w` stays silent because count and version match (lab: `COMP labone-renamed none` while `COMP labone _labone`).
> Fix: delete the dump after editing a `#compdef` line, or ship the function as an `#autoload` helper and call `compdef` explicitly; `compsys.yo` documents the same advice.

> [!warning] `compinit -C` hides new completion files
> Trigger: `compinit -C` in `.zshrc` to save startup time, then installing a package that adds `_tool`.
> Symptom: `tool <TAB>` gives file names; the header file count is unchanged (lab: `COMP labthree none` with `-C`); and `-C` also skips `compaudit`.
> Fix: use `-C` only when a periodic job (or a shell-start check on the mtime of the dump) deletes the dump, and measure first: here `-C` saves about 19 ms of a 46 ms call.

> [!warning] A bare `compadd` ignores the user's styles
> Trigger: `compadd build test` inside a function, with the user having `zstyle ':completion:*:commands' ignored-patterns 'b*'`.
> Symptom: `build` is still offered, the context shows no argument or tag (`:complete:mytool:`), and `tag-order`, `group-name` and `format` do nothing for these matches (lab: buggy variant prints `build test`, fixed variant prints `test`).
> Fix: `_wanted commands expl 'command' compadd -- build test`, and `_arguments -C` with `local curcontext state line` so the argument field is filled.

> [!warning] `compdef` called before `compinit`
> Trigger: a plugin manager sources `compdef _foo foo` while `compinit` has not run yet, or runs in a non-interactive shell where it never runs.
> Symptom: `command not found: compdef`, because `compdef` is defined inside `compinit` (`Completion/compinit`).
> Fix: run `compinit` first and `compdef` after, or put the function on `fpath` with a `#compdef` line so no call is needed; guard library code with `(( $+functions[compdef] ))`.

> [!warning] `fpath` changed after `compinit`
> Trigger: `fpath=(~/.zfunc $fpath)` placed after `compinit` in `.zshrc`, or Homebrew's `brew shellenv` run later.
> Symptom: the new `_cmd` files exist but are never registered, because registration happens by scanning `fpath` once, at `compinit` time (Homebrew's page says `brew shellenv` must run before zsh initialises completion).
> Fix: set `fpath` first, call `compinit` once, and delete the dump if the count did not change.

> [!warning] `compaudit` prompts on every shell start
> Trigger: a group- or world-writable directory on `fpath` (Homebrew or a shared `/usr/local/share/zsh`), and plain `compinit`.
> Symptom: `zsh compinit: insecure directories, run compaudit for list. Ignore insecure directories and continue [y] or abort compinit [n]?` at each new shell; own-and-0777 also trips it (lab).
> Fix: `chmod go-w` on only the directories `compaudit` lists, as Homebrew's documentation advises (`docs.brew.sh/Shell-Completion`); do not paper over it with `compinit -u` on a shared machine.

> [!warning] Forgetting the local declarations for `->state`
> Trigger: `_arguments ... '->state'` in a function without `local context state state_descr line` and `typeset -A opt_args`.
> Symptom: the names are written into the global environment, where they leak into the next completion and into the interactive shell (`compsys.yo` says the function "must therefore declare appropriate local parameters").
> Fix: declare them local, as `_labtool` does, and initialise `local curcontext="$curcontext"` when using `-C`.

> [!warning] `_describe` entries and `%` in descriptions
> Trigger: a candidate or description containing a colon (a `host:port` or a URL), or a `%` in a description text.
> Symptom: the text after the first colon becomes the description, or the `%` is parsed as a prompt escape (`compadd -X` accepts `%B`, `%F` and friends) and the line is mangled.
> Fix: write `host\:port` in `_describe` arrays (`compsys.yo`: "Any literal colons in completion must be quoted with a backslash"), and escape `%` as `%%` with `${text//\%/%%}` (`compwid.yo`, `-X`).

> [!warning] A function that returns zero without adding matches
> Trigger: a helper ends with `return 0` or the last command succeeded for another reason.
> Symptom: `_main_complete` stops at the first completer with status zero, so `_ignored`, `_approximate` and `_correct` never run, and callers that chain with `||` skip their fallbacks (`compsys.yo`, "Control Functions"; style guide, "Misc. remarks" item 4).
> Fix: return `ret` that is zero only after a successful `compadd` or helper, or compare `compstate[nmatches]` before and after.

> [!warning] Running under `zsh --emulate sh`
> Trigger: a login shell started as `sh` or `zsh --emulate sh`, with `.zshrc` calling `compinit`.
> Symptom: `fpath` is absent (the array exists only in native emulation, `special_params_sh` in `Src/params.c`) and `zstyle` is not found until `zmodload zsh/zutil` (lab: `0 none set`); `compinit` then cannot see your functions.
> Fix: keep the interactive shell in native mode, or re-exec zsh natively first, as the lab scripts do.

## Security and robustness

Everything a completion system loads at start is code, and the audit that protects it is advisory.

- The dump is `source`d (`builtin . "$_comp_dumpfile"` in `compinit`), and `-C` removes the audit that would have noticed a tampered `fpath` directory; anyone who can write `~/.zcompdump` or an `fpath` directory runs code in your shell at start.
- `compaudit` flags group- or world-writable directories and files owned by someone other than root, the EUID, or the zsh binary's owner (`Completion/compaudit`); `compinit -u` skips the check and `-i` ignores what it finds.
  It cannot see changes after the check, a limitation its own header states ("far from perfect, as the modes or ownership of files or directories might change between the time of the audit and the time the function is executed").
- The cache is code too: `_retrieve_cache` sources the cache file (lab: a line appended to the cache file ran), and the file is written with `>!` after the directory is created `0700` (`_store_cache`), so a cache directory under a shared `/tmp` path is a local code-execution vector.
  Keep `cache-path` under a directory only you can write, and keep it out of synced dotfile repositories.
- `_arguments --` and `_gnu_generic` execute `WORD1 --help`: the command is whatever the user typed, expanded with `${~words[1]}` so globs apply, and `compsys.yo` warns "it can be dangerous to pass this to commands which may not support this option".
  Completing `./build.sh <TAB>` in an unfamiliar checkout therefore runs that script with `--help`.
  Prefer a static spec for any command you do not control.
- `_call_program`, `compdef 'string'`, and values of `_comps` are `eval`ed.
  Never interpolate a file name or any other data into them unquoted; use `${(q-)var}` (style guide, "Misc. remarks" item 9).
- Elements of `words` and values in `opt_args` are the raw typed text, quotes and backslashes included, and multi-valued options are joined with colons and escaped (`-0` switches to NUL joins).
  Treat them as untrusted input.
- A completion function runs inside the line editor: standard input is `/dev/null`, `SIGINT` aborts it, and there is no timeout.
  Dynamic candidates from a slow or remote source need your own deadline (a `timeout` wrapper, a cache with a `cache-policy`, or both), because a hung call freezes the prompt.
- Do not put secrets in candidates; the listing is printed to the terminal and ends up in scrollback and screen recordings.

## The principal's view

The decision is where the completion knowledge lives.
For a command you own, the spec of its options should be data inside the CLI (or a generator input) and every shell's completion a thin projection of it, because hand-written `_arguments` specs drift from the real flags and you would maintain one per shell.
A native `_cmd` file is right when the command is stable, widely used by zsh users, and benefits from zsh-specific features: contexts and styles for user customization, groups with descriptions, and `compset` for compound words like `KEY=VALUE`.
The cost of that is real: a zsh-only spec to keep in sync with the binary, a dump and cache invalidation story you do not control, and a start-up tax paid by every user whether or not they use your command (about 32 ms for a valid dump here, about 160 ms when it must be rebuilt).

For commands you do not own, prefer the shipped function from the zsh distribution, or `compdef _gnu_generic cmd` as a first draft whose generated specs are cached in `_args_cache_cmd` and can be saved with `print -r -- ${(F)${(@qqq)_args_cache_cmd}} > _cmd` (style guide, item 10); never ship it as final, since it executes the command.
Use `bashcompinit` only as a bridge for a third-party `complete -F` function you cannot replace, and know that you are asking zsh to emulate bash 2.05b's `COMP_*` contract.

Dynamic completion (live Git branches, cluster names) is where design matters: put the slow part behind `_call_program` or the `command` style so users can override it, cache with `_store_cache` and an explicit `cache-policy`, bound the call with a timeout, and return nonzero when you have nothing.
Do not write completion in zsh when the same logic must serve bash, fish and PowerShell; at that point the right tool is a spec-driven generator, and the zsh file is generated output.

## Interview questions

> [!question] L5: How does zsh know which function completes `labtool`?
>
> > [!success]- Answer
> > `compinit` scans every directory on `fpath`, reads the first line of each `_*` file, and for a `#compdef labtool` line records `_comps[labtool]=_labtool`.
> > On TAB, `_main_complete` runs the completers, `_complete` runs `_normal`, and `_dispatch` looks up `_comps` by command name and `eval`s the value.
> > The function itself is autoloaded from the file the first time it runs.
> >
> > Follow-up: Why must `fpath` be set before `compinit` and what happens if it is not?

> [!question] L5: Why not just call `compadd build test deploy` in a completion function?
>
> > [!success]- Answer
> > A bare `compadd` skips the tag test, the description, and the user's styles, so `tag-order`, `ignored-patterns`, `group-name` and `format` have no effect on those matches.
> > `_wanted commands expl 'command' compadd -- build test deploy` does the tag lookup, builds the options in `$expl`, and passes them to `compadd`.
> > The lab shows the difference: with `ignored-patterns 'b*'` the bare version still offers `build`.
> >
> > Follow-up: What would `_describe` give you over `_wanted` here?

> [!question] L6: Predict the output. After `compdef _gnu_generic foo`, `compdef -n _files foo`, `compdef bar=foo`, `compdef -d foo`, what are `_comps[foo]`, `_comps[bar]` and `_services[bar]`?
>
> > [!success]- Answer
> > `_comps[foo]` is empty (deleted), `_comps[bar]` is `_gnu_generic`, and `_services[bar]` is `foo`.
> > `-n` did not overwrite the existing `_gnu_generic` binding, `bar=foo` copied the function that `foo` had at that moment and recorded the service, and `-d foo` removed only `foo`.
> > The lab asserts this sequence line by line (`plain`, `no-overwrite`, `service`, `eval-string`, `deleted`).
> >
> > Follow-up: Why does `bar` keep working after `foo` is deleted, and when would it not?

> [!question] L6: You changed `#compdef foo` to `#compdef foo bar` in `_foo` and `bar <TAB>` still completes files. Debug it.
>
> > [!success]- Answer
> > `compinit` only compares the number of `_*` files and `ZSH_VERSION` with the dump header, and neither changed, so it sourced the old dump and never reread line 1.
> > Delete `~/.zcompdump*` (or the file you passed to `-d`) and start a new shell; `compinit -w` would have stayed silent.
> > In the lab, `retarget` followed by `run` shows `labone-renamed none` until the dump is removed.
> >
> > Follow-up: What is the cheapest reliable way to detect that a function file changed, given that count is not enough?

> [!question] L6: Predict the output of `capture.zsh` for `labtool -v --ver`, and explain each exclusion.
>
> > [!success]- Answer
> > One match, `--version`, in context `:complete:labtool:options`.
> > `(-v --verbose)` on both spellings means that once `-v` is on the line, `--verbose` is not offered again, and `--ver` still matches `--version`, which has no exclusion by `-v`.
> > `(- : *)--version` means that if `--version` is present nothing else is offered, which is why `labtool --version ` prints no matches.
> >
> > Follow-up: How would you make `--version` mutually exclusive with `-v`?

> [!question] L6: This function works but ignores `zstyle ':completion:*:commands' ignored-patterns 'b*'`. Why?
>
> ```zsh
> #compdef mytool
> _mytool() {
>   _arguments '1: :->cmd' '*:: :->args'
>   case $state in cmd) compadd build test ;; esac
> }
> _mytool "$@"
> ```
>
> > [!success]- Answer
> > `compadd` is called directly, so there is no `commands` tag in scope and no `-F` option for `ignored-patterns` to feed; the style is never looked up.
> > It also lacks `local state line`, `-C`, and `curcontext`, so `state` and `line` leak into the global scope and the context has no `argument-1` field.
> > The fix in `variants/fixed/_mytool` is `local curcontext="$curcontext" state line ret=1`, `_arguments -C ...`, and `_wanted commands expl 'command' compadd -- build test`; the lab asserts the fixed version prints only `test`.
> >
> > Follow-up: What does `_arguments` do to `curcontext` when you pass `-C`, and why is `local curcontext="$curcontext"` required?

> [!question] L7: Why does `compaudit` flag a directory you own with mode 0777, and what does the audit not protect against?
>
> > [!success]- Answer
> > The glob qualifiers are comma-separated alternatives: group-writable, other-writable, or not owned by a trusted uid; any one flags the directory, so ownership does not excuse a writable one (lab: flagged at 0777, clean at 0755).
> > It audits once at start; it cannot see changes made after the check, `-u` and `-i` disable or soften it, and `-C` skips it whenever the dump exists, so a dump or `fpath` file changed later is loaded unchecked.
> > It also does not cover caches, which are sourced code under `cache-path`.
> >
> > Follow-up: Design a start-up that keeps `-C` speed but stays safe against a tampered dump.

> [!question] L7: A completion for your internal CLI shells out to a service and takes 800 ms; users complain about freezes. Redesign it.
>
> > [!success]- Answer
> > Route the call through `_call_program` so users can override it with the `command` style, store results with `_store_cache` and an explicit `cache-policy` (without a policy the cache never expires), and bound the call with a timeout so a hung service cannot freeze the line editor.
> > Return nonzero when there is nothing to offer so later completers can run, and keep the cache under a private `cache-path` because it is sourced.
> > If the service latency is outside your control, serve candidates from a local index refreshed out of band.
> >
> > Follow-up: What do you give up by caching, and how do you let a user force a refresh?

> [!question] L7: Your team wants one source of truth for completions in bash, zsh and fish. What do you build and where does a hand-written `_arguments` still make sense?
>
> > [!success]- Answer
> > Make the CLI's option spec data the single source and generate per-shell scripts from it, so that flags cannot drift; each shell file is generated output.
> > Hand-written zsh remains right for contexts a generator cannot express: compound words handled with `compset`, tag-driven alternatives, and user-facing styles.
> > Check generated files into packages on `fpath` and make the dump invalidation part of the install step.
> >
> > Follow-up: How do you test the generated zsh completion without a human pressing TAB?

## Related

Prerequisites: [[Writing-bash-Completions]]

Next: [[History-Design]]

See also: [[Startup-File-Decision-Table]], [[Prompt-Design-and-Performance]], [[fzf]], [[Dotfiles-Managers]], [[PATH-Management-and-path_helper]]

## Further reading

- zsh `Doc/Zsh/compsys.yo`: the Completion System chapter (contexts, tags, styles, `_arguments`, `_describe`, cache functions); the definitive reference for everything above.
- zsh `Doc/Zsh/compwid.yo`: the Completion Widgets chapter (`zle -C`, `compadd`, `compset`, special parameters, match specs); the low-level layer the whole system is built on.
- zsh `Completion/compinit`, `compaudit`, `compdump`: short enough to read in one sitting, and the only truth about the dump format and the audit.
- zsh `Completion/Base/Core/_main_complete`, `_dispatch`, `_normal` and `Completion/Base/Completer/_complete`: the dispatch path in about 450 lines of shell.
- zsh `Etc/completion-style-guide`: the maintainers' rules on tags, descriptions, return statuses, caching and quoting.
- zsh `Src/Zle/compcore.c` and `Src/Zle/computil.c`: the C side, `callcompfunc`, `addmatches`, `bin_comparguments`, `bin_compdescribe`.
- Homebrew "Shell Completion": a real-world statement of the `fpath`-before-`compinit` and `compaudit` rules.
- POSIX.1-2024 XCU `sh`, "Command Line Editing": what the standard does and does not specify for interactive editing.
