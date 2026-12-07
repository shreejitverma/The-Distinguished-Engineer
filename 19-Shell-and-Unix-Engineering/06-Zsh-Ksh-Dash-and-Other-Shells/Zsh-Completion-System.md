---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/compinit"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/compaudit"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/compdump"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/bashcompinit"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Core/_main_complete"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Core/_normal"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Core/_dispatch"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Core/_tags"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Completer/_complete"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Utility/_arguments"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Utility/_call_program"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Utility/_pick_variant"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Utility/_store_cache"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/compcore.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/zle_tricky.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/zle_main.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/complete.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/computil.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/complete.mdd"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/compmatch.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/compresult.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Modules/zutil.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Modules/zutil.mdd"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/compctl.mdd"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/mkbltnmlst.sh"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Unix/Command/_ls"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Unix/Command/_gnu_generic"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/compsys.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/compwid.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/compctl.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/mod_zutil.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/params.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/mod_zpty.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/mod_complist.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/NEWS"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://magicant.github.io/yash/doc/lineedit.html"
  - "https://docs.brew.sh/Shell-Completion"
---

# Zsh Completion System

> [!summary] Claim
> Zsh completion is a layered pipeline - a line-editor widget calls the shell function `_main_complete`, which runs completer functions that look up a per-command function in the `_comps` table built by `compinit` and hand matches to the C builtin `compadd` - and every step of it is configured by `zstyle` lookups against a six-field context string.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `compinit` scans `fpath` for `#compdef` files, records command to function in `_comps`, and rebinds eight editor widgets to `_main_complete`; TAB then runs completers, which call the function for the command word, which calls `compadd` (zsh-5.9 `Completion/compinit`, `Completion/Base/Core/_main_complete`).
- Rule: treat the dump file as a cache keyed only on the number of `_*` files in `fpath` and the zsh version, so a changed `#compdef` line or a `compinit -C` start does not see new functions until the dump is deleted (proved by the lab).
- Trap: completion functions run with a different option set, `xtrace` off, stdin on `/dev/null`, and a return status that decides whether the next completer runs, so `set -x`, `setopt`, `read`, and "return 0 anyway" all misbehave inside them.
- Portability fact: none of this exists in POSIX `sh`, bash has its own `complete` and `compgen`, and zsh started in `--emulate sh` mode does not even have `zstyle` until `zmodload zsh/zutil` (measured in the shell matrix; `Src/mkbltnmlst.sh` registers module autofeatures only under `EMULATION(EMULATE_ZSH)`); only `bashcompinit` bridges bash completion functions into zsh.
- When not to use it: scripts and non-interactive code (completion needs ZLE), and CLIs small enough that a static word list in `_arguments` or a bash `complete -W` costs less than learning contexts, tags, and styles.

## Mental model

```mermaid
flowchart TD
  K["TAB key<br/>bound to expand-or-complete"] --> W["completion widget<br/>zle -C ... _main_complete<br/>made by compinit"]
  W --> D["docomplete in zle_tricky.c<br/>parse line, find word and context"]
  D --> M["makecomplist and callcompfunc in compcore.c<br/>set words CURRENT PREFIX compstate"]
  M --> MC["_main_complete shell function<br/>eval _comp_setup, read completer style"]
  MC --> C["completer loop<br/>_complete then _ignored, once per matcher-list entry"]
  C --> N["_complete then _normal then _dispatch<br/>look up _comps for the command word"]
  N --> F["per-command function such as _git<br/>_arguments _describe _alternative"]
  F --> T["_tags _wanted _requested<br/>tag-order and format styles"]
  T --> A["compadd builtin<br/>match against PREFIX and SUFFIX with matcher"]
  A --> I["insert unambiguous prefix, list, or menu<br/>compstate insert list"]
  Z["zstyle table<br/>:completion:function:completer:command:argument:tag"] -.-> MC
  Z -.-> T
  Z -.-> F
  CI["compinit scan or dump<br/>fills _comps _services _patcomps"] -.-> N
```

The TAB key is still bound to `expand-or-complete`, but `compinit` redefines that widget name as a completion widget whose handler is the shell function `_main_complete`, so the C code in `zle_tricky.c` ends up calling shell code.
`callcompfunc` fills the special parameters (`words`, `CURRENT`, `PREFIX`, `SUFFIX`, `compstate`) and runs the function with `xtrace` off.
`_main_complete` tries each completer from the `completer` style, and for each completer tries each entry of `matcher-list`, which is why one TAB can run the same generator twice.
The completer `_complete` goes through `_normal` and `_dispatch` to the function registered for the command word in `_comps`, a table that `compinit` filled either by scanning `fpath` or by sourcing the dump file.
That function describes the command with helpers that ask `_tags` which kinds of match the user wants (the `tag-order` style), and everything ends in `compadd`, which filters candidates against the word being completed and queues them; the C code then inserts the common prefix, shows a list, or starts a menu.
The dotted arrows show where `zstyle` lookups and the `compinit` tables feed in.

## How it works

### The layers

The system is five layers, each with its own source and failure modes.

| Layer | What it is | Where it lives |
| --- | --- | --- |
| Editor widgets | `zle -C name builtin-widget function` defines a completion widget; the builtin widgets (`complete-word`, `expand-or-complete`, `menu-complete` and others) do the line editing around it | C, `Src/Zle/zle_tricky.c`, `Src/Zle/zle_main.c` |
| Core module `zsh/complete` | the `compadd` and `compset` builtins, the special parameters, matching and insertion | C, `Src/Zle/complete.c`, `compcore.c`, `compmatch.c`, `compresult.c` (`complete.mdd` lists `autofeatures="b:compadd b:compset ..."`) |
| Helper module `zsh/computil` | builtins that make the shell library fast: `comparguments`, `compdescribe`, `comptags`, `comptry`, `compgroups`, `compvalues`, `compfiles`, `compquote` | C, `Src/Zle/computil.c` (builtin table near `BUILTIN("comparguments"`) |
| Style table `zsh/zutil` | `zstyle` stores and looks up context-keyed settings | C, `Src/Modules/zutil.c`, documented in `Doc/Zsh/mod_zutil.yo` |
| Function library | `compinit`, `_main_complete`, completers, `_arguments`, `_tags`, and the per-command functions | zsh code, `Completion/` in the source tree |

Two other things sit beside it: `zsh/complist` adds `menu-select`, list colours, and the `menuselect` keymap (`Doc/Zsh/mod_complist.yo`), and the older `compctl` builtin from the `zsh/compctl` module still exists; `Doc/Zsh/compctl.yo` opens by saying zsh "has two ways of performing completion" and steers new users to the function-based system.

### What `compinit` does

`compinit` is a shell function (`zsh-5.9 Completion/compinit`).
Its steps, in order, from the source:

1. Parse `-d file`, `-D`, `-i`, `-u`, `-C`, `-w` (a loop that accepts these flags in any order before the other arguments).
   The dump defaults to `${ZDOTDIR:-$HOME}/.zcompdump` (`_comp_dumpfile`).
2. Create the registry tables as hidden global associative arrays: `_comps` (command to function), `_services` (command to service name), `_patcomps` and `_postpatcomps` (pattern entries, from `compdef -p` and `-P`), `_compautos` (helper functions that need autoload options), and `_lastcomp` (what the last completion did).
3. Define `_comp_options` and `_comp_setup`, the option set and the setup string that every entry point evaluates (see "What a completion function runs under").
4. Define `compdef`, the registration function.
5. Run `compaudit` unless `-C` was given.
   Insecure directories (see Security) trigger a prompt, or are dropped with `-i`, or used anyway with `-u`.
6. If a dump exists and `-C` was given, source it without any check.
   Otherwise read its first line, which is `#files: N<tab>version: V`, and source it only if `N` equals the current count of `_*` files found in `fpath` and `V` equals `$ZSH_VERSION`; with `-w` it explains why it did not.
7. If no dump was used, walk every directory in `fpath`, and for every file whose name starts with an underscore read only its first line: `#compdef names...` calls `compdef -na`, `#compdef -p pattern` and `-P` register pattern entries, `#compdef -k` and `-K` bind keys, and `#autoload options` autoloads a helper.
   Then call `compdump` to write the dump.
8. Rebind eight widgets with `zle -C name .name _main_complete`: `complete-word`, `delete-char-or-list`, `expand-or-complete`, `expand-or-complete-prefix`, `list-choices`, `menu-complete`, `menu-expand-or-complete`, `reverse-menu-complete`, and `menu-select` if `zsh/complist` is loaded.
   The dotted names (`.expand-or-complete`) are the original builtins.
   If TAB is bound to `expand-or-complete` and the `completer` style for the context `:completion:` includes `_expand`, it rebinds TAB to `complete-word`.
9. Replace itself and `compaudit` with fresh autoload stubs.

The files in `fpath` are therefore never sourced at start up; only their first line is read, and the function body is loaded on first use by the autoload stub.
The dump is a zsh script, not data: `compdump` writes `_comps=( ... )` and `_services`, `_patcomps`, `_postpatcomps`, `_compautos` assignments, the `zle -C` and `bindkey` lines for key-bound completions, an `autoload -Uz` list of every `_*` function, and `_comp_assocs`.
`compinit` then runs it with `builtin .`.
The lab prints the header and `compdef` result (see Worked example).

`compdef` has three forms that matter: `compdef _func cmd...` maps commands to a function, `compdef newcmd=oldcmd` makes `newcmd` use whatever `oldcmd` uses and records the service name in `_services`, and `compdef -p _func 'pattern'` registers a pattern entry.
It exists only after `compinit` has run; calling it earlier is `command not found: compdef`, status 127 (asserted by the lab).

### From keystroke to function call

1. The key runs the widget `expand-or-complete`, now a completion widget.
   `execzlefunc` in `zle_main.c` dispatches it; for a completion widget it reaches `completecall`, which sets the global `compfunc` to the function named in `zle -C` and then calls the C handler (`expandorcomplete`, `completeword`, `menucomplete` in `zle_tricky.c`).
2. `usetab` decides whether TAB should insert a literal tab: when only blanks precede the cursor on the line.
   If `compfunc` is set it sets `wouldinstab` and does not insert itself; `_main_complete` then applies the `insert-tab` style (default true, except in `vared`) and, if it says yes, returns after leaving `compstate[insert]` as `tab`.
   The style also accepts `pending` or `pending=N`, which inserts the typed character instead of completing while unprocessed input is waiting, the usual guard against pasted tabs (`compsys.yo`, `insert-tab`; `Completion/Base/Core/_main_complete`).
3. `docomplete` refuses to run recursively: it prints `completion cannot be used recursively (yet)` if a completion is already active (`zle_tricky.c`, `docomplete`).
4. `get_comp_string` lexes the line to find the word, the quoting, and the context (command position, redirection, math, parameter, condition, subscript).
5. `do_completion` (`compcore.c`) initialises the state: quote stack, `useline`, list mode from `AUTO_LIST` and `LIST_AMBIGUOUS`, `LISTMAX`, and so on.
6. `makecomplist` calls `movefd(0)` to move stdin away, calls `callcompfunc`, and restores it with `redup` afterwards.
7. `callcompfunc` chooses `compstate[context]` (`command`, `redirect`, `math`, `subscript`, `parameter`, `brace_parameter`, `assign_parameter`, `value`, `array_value`, `condition`), copies the line into `words` and `CURRENT`, sets `PREFIX` and `SUFFIX` (with `COMPLETE_IN_WORD` unset, `PREFIX` is the whole word and `SUFFIX` is empty; with it set, `PREFIX` is the text before the cursor and `SUFFIX` the text after it), builds the `compstate` keys, then runs the function with `opts[XTRACE] = 0` through `doshfunc`.
8. After it returns, the C code reads `compstate` back (`insert`, `list`, `to_end`, `old_list`) and acts: `do_ambiguous` for several matches, `do_single` for one, a menu when `insert` says `menu`.

### What a completion function runs under

`_main_complete` begins with `eval "$_comp_setup"`, defined in `compinit`:

- `setopt localoptions localtraps localpatterns` plus the list in `_comp_options`: `extendedglob`, `nullglob`, `rcexpandparam`, `unset`, `bareglobqual`, `glob`, `multibyte`, `multifuncdef`, and about two dozen `NO_` entries such as `NO_shwordsplit`, `NO_ksharrays`, `NO_aliases`, `NO_errexit`, `NO_globsubst`, `NO_kshglob`, `NO_posixbuiltins`.
  The list has 31 entries at the zsh-5.9 tag (8 set, 23 `NO_`), measured as 31 in Debian's zsh 5.9; the host zsh 5.9.2 has 32, adding `NO_autonamedirs`.
- `local IFS=$' \t\r\n\0'`, five characters, so word splitting inside completion code does not depend on the user's `IFS`.
- `exec </dev/null`: the comment in `compinit` says ZLE closes stdin before calling widgets.
  `execzlefunc` and `makecomplist` both move fd 0 away, and `execzlefunc` reopens `/dev/null` there (`zle_main.c`, `execzlefunc`).
- `trap - ZERR`, `local -a reply`, `local REPLY`, `unset REPORTTIME`, and `builtin enable -p` for pattern characters.
- `xtrace` is switched off by C code around the call (`compcore.c`, `callcompfunc` saves `isset(XTRACE)`, sets `opts[XTRACE] = 0`, and restores it).
  zsh 5.9 NEWS: "The XTRACE option is now disabled while running user-defined completion widgets."
  It documents `_complete_debug` and `functions -T` as the way to trace.

The user's own options are saved in `_comp_caller_options` (an associative array of `options`), which is how a function can ask what the interactive shell had set.

### `_main_complete`, completers, and matchers

After the setup, `_main_complete` does this (`Completion/Base/Core/_main_complete`):

- `insert-tab` handling (above), then the special starts after `=` and `~`.
- `_setup default` reads the `list-colors`, `list-prompt`, and menu-related styles.
- The completer list comes from arguments, or the `completer` style, or defaults to `_complete _ignored`.
  Each entry may be `_name`, or `_name:label` to give the same completer a second context name.
- It calls `compprefuncs`, then for each completer sets `curcontext` (its third field), reads the `matcher-list` style (default one empty matcher), and for each matcher runs the completer; if the completer returns status 0 the whole thing stops.
- A completer must therefore return zero only if it added matches (`compinit` header: "Functions that are used to generate matches should return zero if they were able to add matches and non-zero otherwise").
- After the loop it applies the `menu` style to `compstate[insert]` using the number of matches and `LINES`, sets `ZLS_COLORS`, runs `comppostfuncs`, and stores the result in `_lastcomp`.

The completers shipped in `Completion/Base/Completer/` are `_complete`, `_ignored`, `_approximate`, `_correct`, `_expand`, `_expand_alias`, `_extensions`, `_external_pwds`, `_history`, `_list`, `_match`, `_menu`, `_oldlist`, `_prefix`, `_user_expand`, and `_all_matches`.
`_approximate` and `_correct` ignore `matcher-list` and run once; the docs warn that the whole completion runs for every `matcher-list` element and recommend one to three (`compsys.yo`, `matcher-list`).

A match specification (the `-M` option of `compadd`, or the `matcher-list` style) widens the default match pattern.
The default pattern is the word with `*` appended, or inserted at the cursor under `COMPLETE_IN_WORD` (`compwid.yo`, "Completion Matching Control").
A matcher is a letter, a colon, patterns, an equals sign, and a pattern: `m:{a-zA-Z}={A-Za-z}` is case-insensitive matching, `r:|[-_./]=* r:|=*` is partial-word completion, and the uppercase forms (`M`, `B`, `E`, `L`, `R`) also copy the typed text into the result.
`parse_cmatcher` in `complete.c` parses the grammar and `match_str` in `compmatch.c` applies it.
The `x:` matcher ends a specification so that one specification can disable others hard-coded in a function (`NEWS`, "Changes from 5.2 to 5.3.1").

### Dispatch: from the command word to a function

`_complete` (`Completion/Base/Completer/_complete`) works by `compstate[context]`:

- For the context `command` it calls `_normal -s`.
- For other contexts it looks up `-context-` in `_comps`, with underscores turned into hyphens: `-redirect-`, `-math-`, `-parameter-`, `-subscript-`, `-value-`, `-condition-`, falling back to `-default-`.
- Before any of that it tries `-first-`, which is `_first` in the table measured here, and it lets that function end the whole run by setting `_compskip=all`.
- A `compcontext` set by `compcall`, for completion widgets defined by hand, short-circuits the lookup.

`_normal` (`#compdef -command-line-`) handles command position through `-command-` (`_autocd` here) and otherwise computes the command with `_set_command` and calls `_dispatch` with the command and its aliases.
`_dispatch` (`Completion/Base/Core/_dispatch`) tries, in this order:

1. `_patcomps` entries whose pattern matches the command (registered with `compdef -p`); one pattern in the table measured here, `*/(init|rc[0-9S]#).d/*`.
2. The first entry found in `_comps` for the names it was given (the command word and its resolved forms), run with `_compskip` set to `patterns`.
3. `_postpatcomps` entries (`compdef -P`), 24 of them here.
4. The `-default-` entry, which `_normal` passes as the last name, unless `_compskip` says to skip it.

`_compskip` is a shared variable through which a function tells the dispatcher to skip patterns (`patterns`), skip the default (`default`), or stop (`all`).
Precommand words (`sudo`, `env`, `command`) are handled by `_precommand`, registered under the key `-`.

### Contexts, styles, and tags

A style lookup uses a context string with a fixed shape: `:completion:function:completer:command:argument:tag` (`compsys.yo`, "Overview").
In the lab the function sees `curcontext=:complete:labcmd:` and the full string for a style is `:completion::complete:labcmd:argument-1:tag`; the third field is the completer name with the leading underscore removed and other underscores turned into hyphens.
`zstyle pattern style value...` stores and `zstyle -s context style var` looks up; the stored pattern that matches and is most specific wins (`Doc/Zsh/mod_zutil.yo`):

- a pattern with more colon-separated components is more specific;
- plain strings beat patterns, and complex patterns beat a lone `*`;
- `*` matches colons too;
- ties go to the pattern defined first.

The documentation says patterns that use something other than a wildcard for the middle fields should include all six colons, otherwise `:completion:*:foo:*` may match `foo` against the completer field instead of the command field (`compsys.yo`).
`zstyle -e` stores code that sets `reply` on every lookup, which the documentation warns is slow for hot styles such as `menu`.

Tags classify what a function can offer at a spot: `files`, `directories`, `commands`, `options`, `values`, `argument-1`, and so on.
`_tags` (`Completion/Base/Core/_tags`) registers the tags a function supports and then orders them:
it reads the `group-order` style, calls `comptags -i` to remember the offered set, reads the `tag-order` style (default `'(|*-)argument-* (|*-)option[-+]* values' options` when `options` is among the tags), and for each entry of the order tries those tags with `comptry`.
A lone `-` in the style means "do not try the remaining tags afterwards"; without it the rest are tried as a fallback (`comptry "$@"` runs after the loop unless a `-` entry set `nodef`, and the lab proves both outcomes).
`_requested` asks whether a tag is in the current set, `_wanted` combines tag check, description, and an action, `_all_labels` and `_next_label` iterate the sets, and `_description` builds the `-X` explanation text and group from the `format`, `group-name`, and `description` styles.

### Generating matches: `compadd` and `compset`

`compadd` (`bin_compadd` in `complete.c`) breaks each candidate into seven fields, `ipre apre hpre body hsuf asuf isuf`:

| Field | Set by | Role |
| --- | --- | --- |
| `ipre` and `isuf` | `IPREFIX` plus `-i`, and `-I` | ignored parts of the word, not matched, but kept in the result |
| `apre` and `asuf` | `-P` and `-S` | added around the match, never quoted |
| `hpre` and `hsuf` | `-p` and `-s` | part of the match, hidden in listings, must match the typed text unless `-U` |
| `body` | the candidate | what the user sees in the list |

Other flags that decide behaviour:

- `-U` adds all candidates with no matching, for functions that match themselves.
- `-O array`, `-A array`, and `-D array` store matches in an array instead of adding them.
- `-J group`, `-V group` (unsorted), and `-o order` choose the group and sort; `-X text` and `-x text` print an explanation (`-x` even with no matches).
- `-q` and `-r chars` remove an added suffix when the next typed character is a blank or listed; `-S =` with `-q` is the `foo=` idiom.
- `-f` marks matches as file names (adds `/` for directories, shows file types under `LIST_TYPES`); `-e` marks parameter names; `-Q` suppresses quoting of metacharacters.
- `-d array` and `-l` give display strings; `-F array` gives patterns to ignore; `-M spec` adds a local matcher; `-E n` adds empty matches for list formatting.
- The return status is 0 if at least one match was added.

`compset` (`bin_compset`) rewrites the special parameters and returns a status you can test: `compset -P pattern` moves a leading part of `PREFIX` to `IPREFIX`, `-p n` moves `n` characters, `-S` and `-s` do the same at the end of `SUFFIX`, `-n begin [end]` and `-N` trim `words` and `CURRENT`, and `-q` splits the word as if it were a command line.
The lab's `_labadd` uses `compset -P '*='`: with `labadd color=re` the parameters change from `PREFIX=color=re IPREFIX=` to `PREFIX=re IPREFIX=color=`, so only `re` is matched and `red` is inserted after `color=`.

### Describing a command: `_arguments` and friends

`_arguments` takes specs and does the option and argument parsing in C through the `comparguments` builtin (`bin_comparguments` in `computil.c`); the shell side is `Completion/Base/Utility/_arguments`.
A spec has one of these shapes (`compsys.yo`, `_arguments`):

- `n:message:action` for the `n`th normal argument, `::` for optional, `*:message:action` for the rest;
- `-opt[explanation]:message:action` for an option with an argument, with `-opt-` (argument in the same word), `-opt+` (same or next word), `-opt=` (next word or after `=`), and `-opt=-` (only after `=`);
- an exclusion list in parentheses before it, `(-two -three 1)-one`, and `*` before an option for "may repeat".

Actions are a word list `(a b c)`, a list with descriptions `((a\:one b\:two))`, a function name, a command with `{...}`, a single space for "an argument is needed but offer nothing", or `->state`.
With `->state` the function returns to the caller with `$state`, `$line`, `$opt_args`, and `curcontext` filled, which is how sub-command completion is built; `-C` makes `curcontext` carry the state (the lab prints `curcontext=:complete:labcmd:argument-1` for the first normal argument).
`*::` and `*:::` forms rewrite `words` and `CURRENT` for the nested call.
The `--` form (`_arguments ... -- `, used by `_gnu_generic`: `_arguments '*:arg: _default' --`) derives option specs from help text by running `_call_program $lflag options ${~words[1]} --help` and caching the result in a global named `_args_cache_<command>`, so completion executes the command line's first word with `--help` (`Completion/Base/Utility/_arguments`, around the `Now get the long option names by calling the command with --help` comment).

Other helpers: `_describe` for `name:description` lists, `_values` for `a,b,c`-style comma lists, `_alternative` and `_wanted` for several tags in one place, `_sequence` and `_multi_parts` for repeated and path-like words, `_files` and `_path_files` for file names with `file-patterns` and `ignored-patterns` styles, `_call_program tag command...` to run external commands, and the cache trio below.

`_call_program` looks up the `command` style first (so a user can replace the command), sets `COLUMNS=999`, sends stderr to `/dev/null` unless debugging, and by default calls `_comp_locale` so every locale category except `LC_CTYPE` is `C`; `-l` keeps the user's locale (`Completion/Base/Utility/_call_program`).
`_pick_variant` runs a command with the given probe (for `_ls`: `_pick_variant gnu=gnu unix --help`) and matches the output against patterns to choose GNU or other tables, remembering the answer per command name in `_cmd_variant`.

### Caching and cost

Two caches are separate: the dump file (command to function table) and the style-controlled data cache.
`_store_cache`, `_retrieve_cache`, and `_cache_invalid` give functions a data cache that is active only when `use-cache` is set, stored under `cache-path` (default `${ZDOTDIR:-$HOME}/.zcompcache`, directories created with mode `0700`), with `cache-policy` naming a function that returns 0 when the cache is stale (`compsys.yo`, `_cache_invalid`).
In the shipped tree this serves functions whose candidates are expensive, such as package lists.

Costs, in the order they appear: `compinit` (a scan reads the first line of about a thousand files, a dump hit sources one file), the first TAB for a command (autoload of its function file), each `_call_program` (a fork and an exec), each `matcher-list` entry (a full rerun), and `zstyle -e` evaluation on every lookup.

### Menus, lists, and the old list

After matches exist, the C code and the `menu` style decide what is inserted.
With the default options `AUTO_MENU` is on: the first TAB inserts the unambiguous prefix and the second starts menu completion, which the lab shows as `labcmd --mode=` + TAB inserting nothing and TAB TAB inserting `alpha`.
`compstate[insert]` takes `unambiguous`, `menu`, `automenu`, `automenu-unambiguous`, `all`, a match number, or a value containing `tab`; `compstate[list]`, `list_max`, `to_end`, `old_list`, and `old_insert` complete the interface (`compwid.yo`).
`zsh/complist` provides `menu-select` (set `MENUSELECT`, or `select=` in the `menu` style), the `menuselect` keymap, and coloured lists from `ZLS_COLORS` or the `list-colors` style (`mod_complist.yo`).
`_oldlist` and `compstate[old_list]` let a later TAB reuse the previous result without calling the function again.
`LISTMAX` is 100 by default (measured, `params.yo`): beyond it the shell asks before listing.

### Bash completion inside zsh

`bashcompinit` defines `complete` and `compgen` as zsh functions (`Completion/bashcompinit`).
Its `_bash_complete` shim sets `COMP_WORDS=( "${words[@]}" )` and `(( COMP_CWORD = CURRENT - 1 ))`, calls the bash function, and feeds `COMPREPLY` to `compadd`.
`COMP_CWORD` counts from 0 and `CURRENT` from 1, which is the one-off the shim fixes; the lab shows `COMP_CWORD=1` for the second word.
It supports the common options only; completion scripts that use `_init_completion` from bash-completion or bash-only builtins need that library too.

### Legacy `compctl`

`compctl` (module `zsh/compctl`) is the pre-4.0 interface; `docomplete` loads it only when no completion widgets exist (`zle_tricky.c`), and the `use-compctl` style and `compcall` builtin let new-style code call old definitions.
Do not write new `compctl` code.

### Debugging

- `_complete_help` (documented as `^Xh`) displays the context names, tags, and completion functions at the cursor, and with a numeric argument other than 1 also the styles used (`compsys.yo`, "Bindable Commands").
- `_complete_debug` (documented as `^X?`) performs ordinary completion but captures a trace of the shell commands the completion system ran in a temporary file, one file per attempt, because plain `set -x` is switched off during completion.
- `functions -T _name` traces one completion function (`functions -T` dates from 5.0.x; 5.9 added `-T` to the `function` keyword, `NEWS`).
- `zstyle ':completion:*' show-completer yes` prints which completer is being tried (`_main_complete` reads it).
- `compstate`, `$_lastcomp`, and the lab technique below let you read the machinery's state without parsing terminal output.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Widgets rebound by `compinit` | 8, plus `menu-select` when `zsh/complist` is loaded | `compinit` source; count of 8 measured by lab host 2026-11-28 (zsh 5.9.2) |
| Files `compinit` counted in `fpath` | 999 | measured by `timing.zsh` on 2026-11-28 (Nix zsh 5.9.2, macOS arm64), install-specific |
| Entries in `_comps` after `compinit` | 1849 | same measurement |
| Full `compinit` scan, new dump | 426 ms, then 241 ms in a fresh directory | one-off measurements, 2026-11-28, same machine; the lab prints `ms=` but asserts no timing |
| `compinit -D` rescan with a warm disk cache | 174 ms | same |
| `compinit` loading an existing dump | 34 ms | same |
| `compinit -C` | 16 ms | same |
| Entries in `_comp_options` | 31 in zsh 5.9, 32 in zsh 5.9.2 | `Completion/compinit` at the zsh-5.9 tag; measured 2026-11 as 31 in Debian zsh 5.9 and 32 in host zsh 5.9.2 |
| Length of `IFS` inside a completion function | 5 characters | asserted by the lab (`ifslen=5`) |
| Default completer list | `_complete _ignored` | `Doc/Zsh/compsys.yo` ("Control Functions") |
| Default `LISTMAX` | 100 | measured 2026-11 in host zsh 5.9.2 and Debian zsh 5.9; `Doc/Zsh/params.yo` for the meaning |
| Suggested `matcher-list` size | 1 to 3 strings | `compsys.yo`, `matcher-list` ("rough rule of thumb") |
| Matcher runs for a word that only the second matcher accepts | 2 completions of the whole function | asserted by the lab |
| Cache directory mode | `0700` | `Completion/Base/Utility/_store_cache` |
| Default dump file | `${ZDOTDIR:-$HOME}/.zcompdump` | `Completion/compinit` |
| Dump header | `#files: N` and `version: V` only, separated by a tab | `Completion/compdump`; asserted by the lab |
| Versions of note | 5.9 added `compinit -w`, the `-i` meaning for the "ignore" prompt answer, `_arguments -0`, XTRACE off in widgets, `function -T` (`functions -T` is older, 5.0.x) | `NEWS`, "Changes since 5.8.1" and "Changes from 5.0.0 to 5.0.8" |

The timings are single measurements for orientation; they depend on file system cache, `fpath`, and the number of installed completion packages, and nothing in the lab depends on them.

## Portability

| Shell or tool | Programmable completion | Basis |
| --- | --- | --- |
| POSIX `sh` | none; `vi`-mode line editing defines `=` (list expansions), `\` (complete a file name), and `*` (insert all expansions) on the current bigword only | `(POSIX.1-2024 sh, Command Line Editing (vi-mode))` |
| macOS bash 3.2 | `complete` and `compgen` exist; no `zstyle`, `compctl`, or `compinit` | lab probe, run here under `/bin/bash` 3.2.57 and `sh` |
| current bash | same as 3.2 | lab probe, run here under bash 5.3.15 |
| zsh, native | `compctl` and `zstyle` are builtins; `compinit` and `compdef` do not exist until `autoload -Uz compinit` and a call; `complete` and `compgen` do not exist until `bashcompinit` | lab probe (zsh 5.9.2) and lab `bashcompinit` test |
| zsh `--emulate sh` | none of the six names, including `zstyle` and `compctl`, which need `zmodload zsh/zutil` and `zsh/compctl` first | lab probe, measured on host zsh 5.9.2 and Alpine zsh (after `zmodload` both appear); cause: `Src/mkbltnmlst.sh` wraps each module's `autofeatures` in `if (EMULATION(EMULATE_ZSH))` unless the module sets `autofeatures_emu`, which `zutil.mdd` and `compctl.mdd` do not |
| dash | none | lab probe, run here under dash (Homebrew build) and in the shell matrix under dash 0.5.12 (Debian `sh`) |
| ksh93 | none of the six names | lab probe, run under macOS `/bin/ksh` (ksh93u+) and in the shell matrix under ksh93u+m 1.0.10 (Debian), 2026-11 |
| mksh | none of the six names | lab probe, measured in the shell matrix under mksh R59 2025/04/26 (Debian) and R59 2020/10/31 (Alpine), 2026-11 |
| yash | its own system: `completion//command` and `completion//argument` functions and a `complete` builtin; no bash or zsh names | `https://magicant.github.io/yash/doc/lineedit.html` ("Completion details"); lab probe in the shell matrix under yash 2.58.1 (Alpine), 2026-11: `complete=yes`, the other five names absent |
| posh | none of the six names | lab probe, measured in the shell matrix under posh 0.14.1 (Debian), 2026-11 |
| BusyBox ash | none of the six names | lab probe, measured in the shell matrix under BusyBox 1.37.0 ash (Alpine `sh`), 2026-11 |
| GNU, BSD and macOS, BusyBox, uutils utilities | not part of completion, but the zsh function for a command must tell the variants apart: `_ls` runs `_pick_variant gnu=gnu unix --help` and tests the output | `Completion/Unix/Command/_ls`, `Completion/Base/Utility/_pick_variant` |

The same completion function file works unchanged on every platform that has the same zsh version; it does not work in any other shell.
Interactive tab behaviour of dash, ksh93, mksh, posh, and BusyBox ash (file name completion in the editor, where it exists) is outside this note and not claimed.

## Worked example

The lab is [lab](../labs/06-zsh-completion-system/).
It drives a real interactive `zsh -f -i` inside a pseudo-terminal created with `zpty`, so the test types TAB into the actual line editor.
No terminal output is parsed: a completion function and a widget bound to Control-K append to a file, and the test reads the file.
The pieces:

`comp/_labcmd`, the completion function under test (verbatim):

```zsh
#compdef labcmd
# shellcheck shell=zsh
# Completion function for the fictitious command `labcmd`.
# It records what the completion machinery handed it, then completes with _arguments.
# $LABOUT is the file the lab reads; this function never writes anywhere else.

local line state
local -A opt_args

line="CALL curcontext=${curcontext} compstate_context=${compstate[context]} CURRENT=${CURRENT}"
line+=" words=${(j:,:)words} PREFIX=${PREFIX} SUFFIX=${SUFFIX}"
print -r -- "$line" >>"$LABOUT"

# What the setup in _main_complete (the _comp_setup string) did to the shell options.
# `read` returns non-zero at once when stdin is /dev/null, the setup's `exec </dev/null`.
if read -r -t 1 _ 2>/dev/null; then
  stdin=data
else
  stdin=eof
fi
print -r -- "ENV xtrace=${options[xtrace]} shwordsplit=${options[shwordsplit]} extendedglob=${options[extendedglob]} ifslen=${#IFS} stdin=${stdin}" >>"$LABOUT"

_arguments -C \
  '--mode=[operating mode]:mode:(alpha alpine beta)' \
  '1:action:->action' \
  '*::arg:->arg'
local ret=$?

case $state in
  action)
    print -r -- "STATE action curcontext=${curcontext}" >>"$LABOUT"
    compadd -- start stop status
    ret=0
    ;;
esac
print -r -- "RET ${ret} nmatches=${compstate[nmatches]}" >>"$LABOUT"
return ret
```

`session.zsh`, sourced inside the pty session (verbatim):

```zsh
# shellcheck shell=zsh
# session.zsh: sourced by the interactive `zsh -f -i` that pty.zsh starts inside a pseudo-terminal.
# It turns on the real completion system and adds one widget that records the line buffer,
# so the lab never has to parse terminal output.
PS1='LAB> '
PS2=
PROMPT_EOL_MARK=
setopt no_beep
HISTFILE=
LISTMAX=0
fpath=("$LABDIR/comp" $fpath)
autoload -Uz compinit
compinit -u -d "$LABTMP/zcompdump"
case ${LABSTYLE-} in
  ci) zstyle ':completion:*' matcher-list '' 'm:{a-zA-Z}={A-Za-z}' ;;
  tag-fruit) zstyle ':completion:*:*:labalt:*' tag-order 'fruit' ;;
  tag-veg-only) zstyle ':completion:*:*:labalt:*' tag-order 'veg' - ;;
  tag-veg-first) zstyle ':completion:*:*:labalt:*' tag-order 'veg' ;;
  none) ;;
  *)
    print -u2 "session.zsh: unknown LABSTYLE $LABSTYLE"
    return 1
    ;;
esac
dumpbuf() {
  print -r -- "OUTER xtrace=${options[xtrace]} shwordsplit=${options[shwordsplit]} extendedglob=${options[extendedglob]}" >>"$LABOUT"
  print -r -- "BUF[$BUFFER] CUR[$CURSOR]" >>"$LABOUT"
}
zle -N dumpbuf
bindkey '^K' dumpbuf
if [ -n "${LABBASH-}" ]; then
  autoload -Uz bashcompinit
  bashcompinit
  source "$LABDIR/bashcomp/labbash.bash"
fi
print -r -- READY >>"$LABOUT"
```

`pty.zsh` starts the session, types the keys, and waits until it has seen one `BUF[` line per Control-K typed (verbatim):

```zsh
#!/usr/bin/env zsh
# pty.zsh KEYS...: run an interactive zsh with the completion system inside a pseudo-terminal,
# type each KEYS argument into it, and print the file the completion functions wrote.
# Control-K (octal 013) is bound to a widget that records BUFFER and CURSOR, so the caller ends
# every probe with it; the script waits until it has seen one BUF line per Control-K typed.
# Environment: LABTMP (scratch directory), LABSTYLE (ci, tag-fruit, tag-veg-only, tag-veg-first, none), LABBASH (non-empty to load
# the bash completion shim). Every wait is bounded; the pty child is killed with `zpty -d`.
emulate -L zsh
setopt extendedglob
zmodload zsh/zpty zsh/zselect || exit 70

{ [ -n "${LABTMP-}" ] && [ -d "$LABTMP" ]; } || {
  print -u2 "pty.zsh: LABTMP must name a directory"
  exit 64
}
export LABOUT=$LABTMP/out.txt HOME=$LABTMP TERM=xterm LABTMP LABDIR
export LABSTYLE=${LABSTYLE-none} LABBASH=${LABBASH-}
: >"$LABOUT"

typeset -i want=0 i n
for arg; do
  markers=${arg//[^$'\013']/}
  want+=${#markers}
done

drain() {
  while zpty -r -t lab >/dev/null; do
    :
  done
}

# Poll until `grep -c` of PATTERN in the output reaches COUNT, for at most SECS seconds.
waitfor() {
  local pattern=$1 count=$2 secs=$3 got
  for ((i = 0; i < secs * 10; i++)); do
    drain
    got=$(grep -c -- "$pattern" "$LABOUT")
    ((got >= count)) && return 0
    zselect -t 10
  done
  return 1
}

zpty -b lab zsh -f -i
zpty -w lab "source $LABDIR/session.zsh"
if ! waitfor '^READY$' 1 30; then
  zpty -d lab
  print -u2 "pty.zsh: session did not become ready"
  exit 1
fi
for arg; do
  zpty -wn lab "$arg"
done
if ! waitfor '^BUF\[' $want 20; then
  zpty -d lab
  print -u2 "pty.zsh: saw fewer than $want BUF lines"
  cat "$LABOUT"
  exit 1
fi
zpty -d lab
cat "$LABOUT"
```

Two separate runs, each a fresh session (the line buffer is not cleared between keys, so one run per probe): `labcmd --mode=al`, TAB, Control-K; then `labcmd `, TAB, Control-K.
Captured on zsh 5.9.2, 2026-11-28, with `LABSTYLE=none`:

```text
READY
CALL curcontext=:complete:labcmd: compstate_context=command CURRENT=2 words=labcmd,--mode=al PREFIX=--mode=al SUFFIX=
ENV xtrace=off shwordsplit=off extendedglob=on ifslen=5 stdin=eof
RET 0 nmatches=2
OUTER xtrace=off shwordsplit=off extendedglob=off
BUF[labcmd --mode=alp] CUR[17]
```

```text
READY
CALL curcontext=:complete:labcmd: compstate_context=command CURRENT=2 words=labcmd, PREFIX= SUFFIX=
ENV xtrace=off shwordsplit=off extendedglob=on ifslen=5 stdin=eof
STATE action curcontext=:complete:labcmd:argument-1
RET 0 nmatches=3
OUTER xtrace=off shwordsplit=off extendedglob=off
BUF[labcmd st] CUR[9]
```

Reading it: the whole word `--mode=al` is `PREFIX` and the word list has two entries (`words=labcmd,--mode=al`), `_arguments` matched the option's `(alpha alpine beta)` list to two candidates, and the line editor inserted their common prefix `alp`.
The second block shows the `->action` state: `curcontext` gained `argument-1`, three candidates start with `st`, and the line became `labcmd st`.
The `ENV` line is the proof of the option environment: with the user's session running `setopt xtrace shwordsplit noextendedglob` (a separate test types it first, and a prompt-level command records `OUTERCMD xtrace=on shwordsplit=on extendedglob=off`), the function still sees `xtrace=off shwordsplit=off extendedglob=on`.

The compinit half of the lab needs no terminal.
`dump.zsh` builds a function directory `fp` with `_ta` (`#compdef ta`) and `_tb` (`#compdef tb`), symlinks `compinit` and its helpers into a second directory so a test can make `fp` insecure, and runs `compinit -d DIR/dump` in a fresh process each time.
Each line below is one test, run against a fresh directory holding `_ta` (`#compdef ta`) and `_tb` (`#compdef tb`):

```text
header test:   compinit                     header=#files: 2<TAB>version: 5.9.2   comps=ta,tb
stale test:    edit _ta to "#compdef ta2"   comps=ta,tb  (same count, same version, no rescan)
               delete the dump, run again   comps=ta2,tb
count test:    add _tc, run again           header=#files: 3   comps=ta,tb,tc  (count changed, rescanned)
-C test:       add _tc, compinit -C         header=#files: 2   comps=ta,tb  (no rescan, no rewrite)
-D test:       compinit -D                  dumpfile=absent    comps=ta,tb  (scan, nothing written)
version test:  header rewritten to version 0.0, _ta edited   comps=ta2,tb  (regenerated)
audit test:    chmod o+w fp: compaudit prints "There are insecure directories:" and DIR/fp, status 1
               compinit -i: comps= (empty), fpath=DIR/fp2
               compinit -u: comps=ta,tb, fpath=DIR/fp,DIR/fp2
alias test:    compdef _ta tx; compdef ty=ta   tx=_ta ty=_ta ty_service=ta
early test:    compdef before compinit: status=127, "command not found: compdef"
late test:     fpath+=(DIR/fp3) after compinit, with _te in it: te_registered=0
```

(In the text above `<TAB>` stands for the tab character the real header contains; the dump header is `#files: N` and `version: V` separated by one tab.)
`style.zsh` shows the `zstyle` rules with no completion at all:

```text
$ zrun.sh style order     ls=yes kill_processes=no kill_jobs=maybe
$ zrun.sh style tie       pick=first
$ zrun.sh style dynamic   lookups=1,2,3 n=3
```

The tag and matcher tests change one style and compare outcomes: with the default style `labalt a` TAB leaves `labalt a` (four candidates share only `a`), `tag-order 'fruit'` gives `labalt ap` because the fruit tag is tried alone first and succeeds, `tag-order 'veg' -` with `labalt app` leaves the line alone because the fruit tag is forbidden, and `tag-order 'veg'` without the hyphen falls back to `labalt apple `.
With `matcher-list '' 'm:{a-zA-Z}={A-Za-z}'` the word `--mode=AL` runs the function twice (two `CALL` lines) and ends as `alp`; without the style it runs once and stays `AL`.
Alpine's zsh 5.9 (linked against musl) runs it twice too but ends as `alpI`: when the candidates part at `h` and `i` (`alpha`, `alpine`) its case-insensitive pass adds a stray `I` to the unambiguous prefix, while `alpha` and `alpxne` end as `alp` there as well (measured in the Alpine matrix image); the lab asserts `alpI` when `ldd` shows zsh linked against musl, and `alp` everywhere else.

How to run it: `bats labs/06-zsh-completion-system/completion.bats`, or with `LAB_SHELL=dash` and so on; every shell gets the same zsh behaviour because the scripts start `zsh -f` themselves, and only the capability probe depends on the shell.

## Pitfalls

> [!warning] Stale dump
> Trigger: you edit the first line of a `_foo` file (`#compdef newname`), or swap a file for another with the same count, and keep the old `~/.zcompdump`.
> Symptom: the new name does not complete, and the old name still does; `compinit -C` is worse, because it also ignores new files.
> Fix: delete the dump (`rm ${ZDOTDIR:-$HOME}/.zcompdump*`) or run `compinit` without `-C` after the change; the header checks only the count and the zsh version (lab: tests 2 to 4 above; the zsh docs say "it is easiest to delete the dump file by hand", `compsys.yo`, "Use of compinit").

> [!warning] compdef before compinit, fpath after it
> Trigger: a plugin or `.zshrc` line calls `compdef` before `compinit`, or appends to `fpath` after `compinit` has run.
> Symptom: `command not found: compdef`, or a completion file that is present and never used, because `_comps` was built from the old `fpath` (the lab asserts `status=127` for an early `compdef` and `te_registered=0` for a directory added to `fpath` after `compinit`).
> Fix: set `fpath` first, call `autoload -Uz compinit; compinit` once, then call `compdef`; Homebrew's guide says to evaluate `brew shellenv` before zsh initialises completion and notes that Oh My Zsh calls `compinit` itself (`https://docs.brew.sh/Shell-Completion`), so a second `compinit` from the user is redundant work.

> [!warning] Insecure directory prompt
> Trigger: `compaudit` finds a directory in `fpath` that is group- or world-writable or not owned by root or you, which happens with package-manager prefixes.
> Symptom: `zsh compinit: insecure directories, run compaudit for list.` and a y/n prompt at every shell start.
> Fix: fix the permission (`chmod o-w`, or `chmod g-w` on the named directory), not the check; `compinit -u` and `-C` silence it by trusting the directory (see Security).
> Since 5.9 answering `y` drops the insecure directories from `fpath`, like `-i`; before it ignored the finding (`NEWS`).

> [!warning] Debugging with set -x
> Trigger: you turn on `xtrace` or `set -x` and press TAB to see what a completion function does.
> Symptom: nothing is traced from inside the function, because zsh switches `xtrace` off for the duration of the call (`compcore.c`, `callcompfunc`; `NEWS` for 5.9).
> Fix: `functions -T _name`, or the `_complete_debug` widget, or write to a file as the lab does.

> [!warning] Wrong return status ends the completer chain
> Trigger: a completion function returns 0 after adding nothing (a last `return 0`, or the status of a `print`).
> Symptom: `_main_complete` treats it as success and does not try `_ignored`, `_approximate`, or the next matcher; no candidates and no error.
> Fix: return the status of `compadd`, `_arguments`, or `_wanted`, and keep a `local ret=1` and set it to 0 only when something was added (the lab's `RET 1 nmatches=0` shows the correct failure case).

> [!warning] Functions that assume the user's options
> Trigger: a completion function relies on `shwordsplit`, `ksharrays`, no `extendedglob`, or `read` from the terminal.
> Symptom: it works when called from a test shell and misbehaves on TAB, or hangs the prompt; inside the call the option set is `_comp_options` (31 entries in 5.9, 32 in 5.9.2), `IFS` is five characters, and stdin is `/dev/null`, so `read` returns at once.
> Fix: write completion code for the completion option set, use `emulate -L zsh` if it also runs elsewhere, and never prompt (lab `ENV` line).

> [!warning] matcher-list multiplies the work
> Trigger: `zstyle ':completion:*' matcher-list '' 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*' ...` with slow generators.
> Symptom: a word that matches only under the last matcher runs every generator once per matcher, so latency grows with the list length (the lab counts two function calls for two matchers).
> Fix: keep it to one to three entries, put several rules into one string (space-separated matchers in a single entry cost little, per the `matcher-list` docs), and cache slow generators with `_cache_invalid`.

> [!warning] Style patterns with too few colons
> Trigger: `zstyle ':completion:*:foo:*' ...` meant for the command field.
> Symptom: the style applies to a different field named `foo`, or never applies, because `*` also matches colons.
> Fix: write all six colons, `:completion:*:*:foo:*:*`, as the documentation recommends, and use `_complete_help` to see the real context.

> [!warning] tag-order without a trailing hyphen
> Trigger: `zstyle ':completion:*:*:labalt:*' tag-order 'veg'` intended as "only vegetables".
> Symptom: when nothing matches `veg`, the other tags are tried anyway and fruit appears (the lab: `labalt app` gives `apple `).
> Fix: add the lone `-`: `tag-order 'veg' -`, which stops the fallback (`_tags`, `nodef`).

> [!warning] zsh started as sh has no zstyle
> Trigger: a script runs under `zsh --emulate sh`, or `zsh` invoked as `sh`, and calls `zstyle` or `compctl`.
> Symptom: `zstyle: command not found` (lab, measured on 5.9.2 and in the shell matrix), although `emulate sh` inside a running zsh leaves the builtins in place; the module autofeatures are registered at start up only in zsh emulation (`Src/mkbltnmlst.sh`).
> Fix: `zmodload zsh/zutil` explicitly, or do not configure completion from sh-mode code.

> [!warning] Completion executes the command being completed
> Trigger: tab-completing options of `./tool` or any command whose function uses `_arguments ... --` or `_gnu_generic`.
> Symptom: `./tool --help` runs (`_call_program $lflag options ${~words[1]} --help`), with whatever side effects `./tool` has; other functions call a command to get variants (`_pick_variant`) or candidates.
> Fix: see Security; do not tab-complete untrusted executables, and give your own functions a static list or a cache instead of a live call.

> [!warning] Recursive completion
> Trigger: a completion function or widget calls `zle complete-word` or another completion widget.
> Symptom: `completion cannot be used recursively (yet)` and no matches (`zle_tricky.c`, `docomplete`).
> Fix: call the generator function directly (for example `_files`) instead of re-entering the widget.

## Security and robustness

Completion is code execution on a keypress, so the threat model has three parts.

- The function files: any directory in `fpath` is a place where a file named `_something` becomes shell code that runs as you the first time you press TAB for it, and a `#compdef` line in a planted file replaces the completion of a real command.
  `compaudit` is the defence: it flags directories that are group- or world-writable and not owned by root or the current user, their parent directories, and `_*` files and `.zwc` digests not owned by root or the user (`Completion/compaudit`).
  On systems with `/proc`, files owned by the user who owns the running zsh executable are also allowed.
  `compinit -u` removes the check, `-i` drops what it flags, and `-C` skips it entirely if a dump exists (`compsys.yo`).
- The dump file: `compinit` sources it with `builtin .`, and it contains `zle -C` and `bindkey` lines and an `autoload` list, so write access to `~/.zcompdump` is code execution at every shell start; with `-C` there is no audit between a tampered dump and your shell.
  Keep the dump in a directory only you can write and do not share a `ZDOTDIR`.
- The commands completion runs: `_arguments --` runs the first word of the line with `--help`, `_pick_variant` runs a probe, and many shipped functions call `git`, `ssh`, `docker`, and so on to produce candidates through `_call_program`.
  The `command` style lets a user replace what `_call_program` runs, and it is passed to `eval` (`Completion/Base/Utility/_call_program`), so a `command` style value is code and belongs in your own trusted configuration only.
  The first word is resolved by the shell as typed, so `./untrusted` runs the file in the current directory.

Robustness rules for your own functions: return the status of what added matches, never write to stdout from a completion function (use `_message` for text, or a file as the lab does for tests), bound external calls, cache expensive output with `use-cache`, keep `local` for every variable you set (functions run in the interactive shell's scope), quote candidates through `compadd` rather than building strings, and never trust candidates from a command line you did not write: `compadd` quotes metacharacters in matches by default and `-Q` turns that off (`compwid.yo`, `-Q`).

## The principal's view

The decision is not "should this CLI have completion" but "who owns the completion and how it ships".
There are four options.

- Ship a hand-written `_mytool` with `#compdef mytool` in a directory the user puts on `fpath`: best behaviour, tags, and descriptions, and a maintenance burden that grows with every flag; version skew between the CLI and the file is the usual failure.
- Generate completion from the same spec that defines the CLI (Cobra, Clap, Click, Typer and similar produce zsh, bash, and fish scripts): one source of truth and a build step; the cost is that generated zsh code is often a flat `_arguments` or `compadd` list with fewer tags, and dynamic completion calls the binary on every TAB, which has the execution and latency properties above.
- Let `_gnu_generic` or `_arguments --` parse `--help`: zero work and a runtime `--help` call; fine for well-behaved GNU tools, wrong for anything with side effects or slow start.
- Use bash `complete -F` plus `bashcompinit` for teams that standardised on bash: one function, but you lose tags, styles, descriptions, and grouping.

The trade-off is fidelity against cost and risk.
Zsh completion is the richest of the common shells and the most complex to debug, with six layers and a style language; a wrong `zstyle` pattern fails silently.
A staff-plus engineer keeps three controls: a start-up budget (one `compinit` per shell, dump on, `-C` only with a managed audit, measured against the figures in this note on the real `fpath`), a test harness like this lab's (a pty-driven session that records state to a file, since terminal scraping and `set -x` both fail), and a security stance (no `-u` in shared configs, no group-writable prefixes, no tab-completion of untrusted executables).
Use something else when the consumer is a script or CI job (arguments are validated by the program, not by completion), when the command line is stable and tiny (a `compadd` word list or a bash `complete -W` is less to own), or when interactive completion quality is the product and the user base is free to choose the shell (see [[Fish]] and [[Choosing-a-Shell]]).

## Interview questions

> [!question] L5: What does `compinit` actually do, and why is it slow without a dump?
>
> > [!success]- Answer
> > It audits `fpath`, then reads the first line of every `_*` file to learn which commands each function serves, filling `_comps` and related tables.
> > It then rebinds eight editor widgets to `_main_complete` and writes a dump of the tables.
> > Without a dump it reads about a thousand files on each start (999 here, 174 to 426 ms); with a dump it sources one file (34 ms measured here), and `-C` skips the check (16 ms).
> >
> > Follow-up: What exactly does the dump header compare, and what does it miss?

> [!question] L5: How does a key press reach a shell function?
>
> > [!success]- Answer
> > `compinit` runs `zle -C expand-or-complete .expand-or-complete _main_complete` and similar for seven more widgets.
> > The TAB key is still bound to the name `expand-or-complete`, which is now a completion widget; the C code in `zle_tricky.c` calls the named shell function after setting up `words`, `CURRENT`, `PREFIX`, `SUFFIX`, and `compstate`.
> > The original behaviour stays reachable as `.expand-or-complete`.
> >
> > Follow-up: Why does `usetab` matter when the line is empty?

> [!question] L5: After the three `zstyle` calls below, what do lookups of `verbose` in the contexts `:completion::complete:ls:argument-1:files`, `:completion::complete:kill:argument-1:processes`, and `:completion::complete:kill:argument-1:jobs` print?
>
> ```zsh
> zstyle ':completion:*' verbose yes
> zstyle ':completion:*:*:kill:*:*' verbose no
> zstyle ':completion:*:*:kill:*:jobs' verbose maybe
> ```
>
> > [!success]- Answer
> > They return `yes`, `no`, and `maybe`.
> > The `ls` context matches only the first pattern.
> > The processes context matches the first two patterns and the more specific `kill` pattern wins.
> > The jobs context matches all three, and the pattern with the literal `jobs` tag component is the most specific.
> > Definition order does not matter; ties go to the earlier definition (lab: `style.zsh order` and `tie`).
> >
> > Follow-up: What does `zstyle -e` change about when the value is computed?

> [!question] L6: Why does `mytool` not complete in this setup, and why does a new `_mytool` file never take effect?
>
> > ```zsh
> > compdef _mytool mytool
> > autoload -Uz compinit && compinit -C
> > fpath+=(~/.zfunc)
> > ```
> >
> > [!success]- Answer
> > Three faults.
> > `compdef` is called before `compinit` defines it, so it fails with `command not found: compdef`.
> > `fpath` is extended after `compinit`, so `_comps` was built without `~/.zfunc`.
> > `-C` makes `compinit` trust an old dump and skip the rescan even when files were added, so later edits are invisible until the dump is deleted.
> > The fix is `fpath` first, then `compinit` once (without `-C` until the dump is rebuilt), then `compdef` if one is still needed (`#compdef mytool` in the file makes it unnecessary).
> >
> > Follow-up: Which of the three would still be a problem if the file name were `_mytool` and the first line `#compdef mytool`?

> [!question] L6: Why does `set -x` show nothing from inside a completion function, and how do you debug one?
>
> > [!success]- Answer
> > `callcompfunc` saves the `XTRACE` option, sets it to zero around the call, and restores it, and the generic ZLE widget path does the same (`compcore.c`, `zle_main.c`).
> > 5.9 documents it in NEWS.
> > Use `functions -T _name`, the `_complete_debug` widget, `_complete_help` to see context and tags, or write state to a file from the function and read it after.
> >
> > Follow-up: What else is different inside the call besides `xtrace`?

> [!question] L6: Given `_labadd`, which runs `compset -P '*='` and then `compadd -- red green`, or else `compadd -S= -- color size`, what is the line after `labadd color=re` TAB and after `labadd co` TAB?
>
> > [!success]- Answer
> > The first becomes `labadd color=red ` with a trailing space: `compset -P '*='` moves `color=` into `IPREFIX`, `PREFIX` is `re`, only `red` matches, and a unique match gets a space.
> > The second becomes `labadd color=` with no space: a single match `color` plus the suffix `=` from `-S=`, and `compadd -S` adds the suffix with no space (lab tests `compset -P` and `compadd -S`).
> >
> > Follow-up: What does adding `-q` to that `compadd` change?

> [!question] L6: Why does adding `matcher-list '' 'm:{a-zA-Z}={A-Za-z}'` make TAB slower for a custom completion that calls an API, and what do you do about it?
>
> > [!success]- Answer
> > `_main_complete` loops over matchers and runs the whole completer, including your function and its API call, once per entry until one succeeds; a word that only the second matcher accepts costs two calls (lab: two `CALL` lines).
> > Cache the API result with `_cache_invalid`, `_store_cache`, and `use-cache`, or make the function cheap on the first pass and skip work when `compstate` shows nothing to complete.
> > Keep `matcher-list` short; the docs suggest one to three entries.
> >
> > Follow-up: Which completers ignore `matcher-list`?

> [!question] L7+: Design completion for a CLI shipped to bash, zsh, and fish users, including how you test it.
>
> > [!success]- Answer
> > Define the command grammar once and generate three scripts, or keep one dynamic entry point that the generated scripts call (`mytool __complete ...`), and decide per case: static word lists for flags (fast, offline) and dynamic calls only for values that need live data, with timeouts and caching.
> > For zsh, emit `_arguments` specs with tags and descriptions rather than a flat word list, and give the file a `#compdef` line so `compinit` finds it.
> > Test with a pty-driven session as in the lab: type the line and TAB, record `BUFFER` and the function's own view into a file, and assert exact buffers and match counts per shell, because scraped terminal output and `set -x` are unreliable.
> > Track version skew with a test that fails when a flag in the parser has no completion entry.
> >
> > Follow-up: What do you lose by sharing one dynamic entry point, and what do you gain?

> [!question] L7+: Argue for or against `compinit -C` and `compinit -u` in a shared dotfiles repository.
>
> > [!success]- Answer
> > `-C` saves a rescan and the audit (16 ms against 34 ms here, and both beat a 174 ms to 426 ms scan), but it trusts the dump unchecked and hides new or changed files, so it is only safe when something else rebuilds and audits the dump on change, for example a login hook that runs `compaudit` and removes the dump when `fpath` contents change.
> > `-u` suppresses the insecure-directory finding, which converts a warning about writable code directories into silent code execution; fix the permissions instead.
> > The defensible default is plain `compinit` with the dump on and `-i` for non-interactive uses, plus a documented regeneration step.
> >
> > Follow-up: Who can exploit a group-writable `fpath` entry, and what would they plant?

> [!question] L7+: What happens when you tab-complete options for `./build.sh` and the completion function uses `_arguments ... --`?
>
> > [!success]- Answer
> > The function runs `_call_program $lflag options ${~words[1]} --help`, so `./build.sh --help` is executed with the user's privileges, in the current directory, at completion time (`Completion/Base/Utility/_arguments`).
> > Output is parsed for option lines and cached in `_args_cache_<name>` for the session.
> > For a trusted tool this is a feature; for an untrusted checkout it is arbitrary code execution triggered by a keypress.
> > Mitigations: do not complete untrusted executables, use the `command` style to point `_call_program` at a safe wrapper, or write a static `_arguments` spec.
> >
> > Follow-up: How would you detect that a user's completion ran a command, in a test?

## Related

Prerequisites: [[Zsh-Line-Editor-Widgets]]

Next: [[Zsh-Startup-Files]]

See also: [[Zsh-versus-POSIX]], [[Zsh-Emulation-Modes]], [[Zsh-Expansion-Flags]], [[Zsh-Glob-Qualifiers]], [[Shell-Landscape-What-Runs-Where]], [[Choosing-a-Shell]], [[Fish]]

## Further reading

- `https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/compsys.yo` - the completion system manual source: contexts, tags, styles, `_arguments`, `compinit`.
- `https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/compwid.yo` - completion widgets: special parameters, `compstate`, `compadd`, `compset`, matching control.
- `https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/compinit` - the initialisation function, short enough to read in one sitting.
- `https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Completion/Base/Core/_main_complete` - the main loop that every TAB runs.
- `https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/Zle/compcore.c` - `do_completion`, `callcompfunc`, `makecomplist`: where C hands control to shell code.
- `https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/mod_zutil.yo` - the `zstyle` specificity rules.
- `https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/mod_zpty.yo` - the `zpty` builtin the lab uses to type into a real line editor.
- `https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/NEWS` - version-specific changes (5.9: `compinit -w`, XTRACE off in completion widgets, `_arguments -0`).
- `https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html` - what POSIX `sh` specifies for completion: only the `vi`-mode `=`, `\`, and `*` commands.
- `https://magicant.github.io/yash/doc/lineedit.html` - yash's own completion function model, for contrast.
- `https://docs.brew.sh/Shell-Completion` - how a package manager wires `fpath` and `compinit`, and what to do about insecure directories.
