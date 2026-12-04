---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://codeload.github.com/scop/bash-completion/tar.gz/refs/heads/main"
  - "https://raw.githubusercontent.com/scop/bash-completion/main/README.md"
  - "https://raw.githubusercontent.com/scop/bash-completion/main/CHANGELOG.md"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://zsh.sourceforge.io/Doc/Release/Completion-System.html"
  - "https://magicant.github.io/yash/doc/_complete.html"
  - "https://magicant.github.io/yash/doc/lineedit.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=bash-completion"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-25328"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=bash%20tab%20completion&resultsPerPage=20"
  - "https://github.com/karelzak/util-linux/commit/75f03badd7ed9f1dd951863d75e756883d3acc55.patch"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://manpages.debian.org/bookworm/posh/posh.1.en.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
---

# Writing bash Completions

> [!summary] Claim
> bash completion is Readline asking bash's `attempt_shell_completion` for matches, which picks a compspec by command name and then runs actions, a word list, a function inside the interactive shell, or an external command, and hands the strings back unfiltered, so a correct completion is a small function that treats `$2`, `$3` and `COMP_WORDS` as hostile data, fills `COMPREPLY` with `compgen` or a read loop, tells Readline what the strings are with `compopt`, and never lets data reach `compgen -W` through an expansion.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

Mechanism: at a Tab, Readline calls `attempt_shell_completion`, which finds the command word, looks up a compspec (full word, then the part after the last `/`, then `complete -D`, then an alias if `progcomp_alias` is on), runs `-A` actions, `-G`, `-W`, then the `-F` function in the current shell, then the `-C` command, applies `-X`, `-P`, `-S`, and returns the strings to Readline unfiltered (bash-5.3 `bashline.c` and `pcomplete.c`, `programmable_completions`).
Rule: compute `cur` from `$2` (the text before the cursor), reset `COMPREPLY=()`, fill it with `compgen` or a `while read` loop, call `compopt -o filenames` or `-o nospace` when the strings need it, and pass data to `compgen -W` only as a single-quoted `"${array[@]}"` or `$(command)` reference, never interpolated.
Trap: `compgen -W "$data"` expands `$data` a second time, so a file name, mount point or task name containing `$(...)` runs as code on the Tab key; this class of bug is behind CVE-2018-7738 (util-linux `umount` completion), CVE-2022-25328 (fscrypt) and CVE-2026-25063 (gradle-completion), and the lab runs the injection and two safe forms.
Portability fact: only bash has `complete` and `compgen` as built-ins; macOS bash 3.2.57 has neither `compopt`, `complete -D`, `-E`, `-I`, nor `COMP_TYPE`, the bash-completion project requires bash 4.2 or newer, and zsh gets `complete` and `compgen` only after `bashcompinit` (lab, as of 2026-11).
When not to use it: a completion that needs real parsing or network access belongs in the tool itself behind `complete -C`, and a user base on zsh or fish needs that shell's own mechanism (see [[Writing-zsh-Completions]]).

## Mental model

```mermaid
flowchart TD
  TAB["Tab pressed<br/>rl_complete picks the type:<br/>9, 63, 33, 64, 37, 42 or 36"] --> RLI["rl_complete_internal<br/>gen_completion_matches"]
  RLI --> ASC["attempt_shell_completion (bashline.c)<br/>PS1 prompt only<br/>find command word, skip assignments"]
  ASC --> PC["programmable_completions (pcomplete.c)<br/>full word, basename, -D default,<br/>alias if progcomp_alias"]
  PC -->|"no compspec"| DEF["bash_default_completion<br/>variables, ~user, @host, command names, globs<br/>then Readline filename completion"]
  PC --> GEN["gen_compspec_completions<br/>-A, -G, -W, then -F function, then -C command"]
  GEN -->|"function returns 124"| PC
  GEN --> POST["-X filter, -P and -S,<br/>-o dirnames and plusdirs"]
  POST -->|"no matches and -o default or bashdefault"| DEF
  POST --> RL["Readline: sort, remove duplicates,<br/>common prefix, quote, insert or list"]
  DEF --> RL
```

A Tab key reaches `rl_complete`, which decides whether this is a first attempt (type 9), a second consecutive attempt that lists (63), a list forced by `show-all-if-ambiguous` (33), or a menu step (37), and then `rl_complete_internal` asks the application hook `attempt_shell_completion` for matches.
That hook finds the command word and calls `programmable_completions`, which searches for a compspec and, if it finds one, runs `gen_compspec_completions` to execute the actions, the word list, the function and the command in that order.
A function that returns 124 sends control back to the lookup, so a default-completion loader can install a real compspec and have it used immediately.
When there is no compspec, or the compspec asks for `-o default` or `-o bashdefault` and produced nothing, bash falls through to its own default completion (variables, `~user`, `@host`, command names, globs), and finally to Readline's filename completion.
Whatever strings come out are sorted, de-duplicated and reduced to a common prefix by Readline, which also does all quoting and the final insertion.

## How it works

### 1. The hook into Readline

bash installs `attempt_shell_completion` as Readline's `rl_attempted_completion_function` when it initializes Readline (bash-5.3 `bashline.c`, `initialize_readline`).
Readline calls that hook first and uses its result if it returns matches or sets `rl_attempted_completion_over`; only otherwise does it run its own filename completion (bash-5.3 `lib/readline/complete.c`, `gen_completion_matches`).
That is why a compspec without `-o default` disables filename completion even when it returns nothing: `attempt_shell_completion` sets `rl_attempted_completion_over = 1` unless the compspec carries `COPT_DEFAULT` (bash-5.3 `bashline.c`, `attempt_shell_completion`).

The key that was pressed selects the completion type (bash-5.3 `lib/readline/complete.c`, `rl_complete`, `rl_possible_completions`, `rl_insert_completions`, `set_completion_defaults`):

| Type (`COMP_TYPE`) | Meaning | Reached by |
|:--|:--|:--|
| 9 (`TAB`) | normal completion | first Tab |
| 63 (`?`) | list the candidates | second consecutive Tab with an unchanged line, or `possible-completions` (`M-?`) |
| 33 (`!`) | list alternatives on a partial word | Tab with `show-all-if-ambiguous` on |
| 64 (`@`) | list if the word is unmodified | Tab with `show-all-if-unmodified` on |
| 37 (`%`) | menu completion | `menu-complete` |
| 42 (`*`) | insert all candidates | `insert-completions` (`M-*`) |
| 36 (`$`) | write the candidates to Readline's output stream for another program | `export-completions` (Readline 8.3, bash 5.3; `rl_export_completions` calls `rl_complete_internal ('$')`, bash-5.3 NEWS item n of the Readline list) |

`COMP_KEY` is the key that invoked completion.
`rl_menu_complete` does not set `rl_completion_invoking_key` (the variable is assigned only in `rl_complete`, `rl_possible_completions`, `rl_insert_completions` and `rl_old_menu_complete`), so under `menu-complete` the value of `COMP_KEY` is whatever an earlier completion key left behind; the probe logged `key=63` for a menu step that followed `M-?`, which the lab does not assert.
The lab asserts the types 9, 63, 33, 37 and 42 in a pseudo-terminal session; 64 and 36 are read from the Readline 8.3 source (`lib/readline/complete.c`: `rl_complete_internal` for 64, `rl_export_completions` for 36) and neither is asserted by the lab.

### 2. Where the words come from

Readline breaks the line at the characters in `rl_completer_word_break_characters`, which bash keeps in sync with `COMP_WORDBREAKS` (bash-5.3 `bashline.c`, `bash_completer_word_break_characters`).
The default is the 14 characters space, tab, newline, double quote, single quote, `@`, `>`, `<`, `=`, `;`, `|`, `&`, `(` and `:`, and the `@` is dropped when hostname completion is off (`bash_nohostname_word_break_characters`).
Since bash 4.0 `COMP_WORDS` is split with the same characters (bash-5.3 NEWS, bash-4.0 section, item i; `command_line_to_word_list` in `pcomplete.c` calls `split_at_delims` with `rl_completer_word_break_characters`), so `host:po` arrives as the three words `host`, `:` and `po` and `--output=fo` as `--output`, `=`, `fo`.
Under bash 3.2.57 the same line gives `$2` equal to `po` but `COMP_WORDS` still holds `host:po` as one word and `COMP_CWORD` still points at it, an inconsistency the lab measures.
Unsetting `COMP_WORDBREAKS` removes its special meaning permanently for that shell (bash-5.3 `doc/bash.1`, `COMP_WORDBREAKS`).

`COMP_LINE` is the current simple command, not the whole line: `pcomplete.c` takes `substring (pcomp_line, start, end)` between the command boundaries found by `find_cmd_start` and `find_cmd_end`, and `COMP_POINT` is counted in characters from the start of that command (bash-5.3 `bind_compfunc_variables`, comment "Post bash-4.2: COMP_POINT is characters instead of bytes").
After `a; b <Tab>` or `a | b <Tab>` the function sees only `b ...`.

### 3. Choosing the compspec

`attempt_shell_completion` first decides whether the cursor is in command position: it looks back over whitespace and an opening quote, and treats a position after one of `COMMAND_SEPARATORS` as a command word unless the character is quoted, is an extglob parenthesis, or is part of a redirection.
It then skips variable assignments in front of the command (`find_cmd_name` and `assignment (n, 0)`, bash-5.3 NEWS, bash-4.3 section, item s), and calls `programmable_completions (n, text, s, e, &foundcs)` only when the PS1 prompt is active (`current_prompt_string == ps1_prompt`) and either the word is not in command position, the word is empty, or a `-I` compspec exists.
So typing the first characters of a command name never runs your function; the command-name completer does, unless you registered `complete -I`.

`programmable_completions` (bash-5.3 `pcomplete.c`) then tries, in order:

1. the whole command word as typed (`./demo`, `/usr/bin/demo`);
2. the part after the last `/` when the whole word has no compspec;
3. the default compspec (`complete -D`, stored under the name `_DefaultCmD_`);
4. when `progcomp_alias` is on and the command is an alias, the first word of the alias value, with the line rewritten.

An empty line uses `-E` (`_EmptycmD_`) and the initial word uses `-I` (`_InitialWorD_`), both defined in `pcomplete.h`; in those cases `$1` is that internal name, as the lab shows.
The lookup is wrapped in a `do ... while (retry)` loop that stops after `count > 32` and warns `programmable_completion: CMD: possible retry loop`, which the lab reproduces on bash 5.3 as exactly 33 calls of a loader that never settles.
Before 5.3 the loop reset `retry` but not `found` at the top of each pass (bash-5.2 `pcomplete.c`; 5.3 has `retry = found = 0;`), so when the command itself has no compspec the second pass skips the `-D` lookup and ends: the same loader runs once and no warning appears on bash 4.4, 5.1 and 5.2 (lab).

### 4. Generating candidates

`gen_compspec_completions` runs these sources in a fixed order and appends their results (bash-5.3 `pcomplete.c`):

1. `gen_action_completions`: `-A action` and the short forms (24 actions in 5.3, from `alias` to `variable`), including `-f` and `-d`, which honor `FIGNORE`;
2. `gen_globpat_matches`: `-G pattern`, expanded as a pathname pattern, not prefix-matched against the word, honoring `FIGNORE` but not `GLOBIGNORE`;
3. `gen_wordlist_matches`: `-W wordlist`, split with `split_at_delims` honoring quotes, then expanded by `expand_words_shellexp`, then prefix-matched against the dequoted word;
4. `gen_shell_function_matches`: `-F function`;
5. `gen_command_matches`: `-C command`.

Step 3 is where the security problem lives: the expansion includes brace, tilde, parameter, command substitution and arithmetic expansion (bash-5.3 `doc/bash.1`, Programmable Completion), so any text that reaches the `-W` argument is evaluated by the shell.
The lab shows `compgen -W "x \$(echo pwned >marker)"` creating the file `marker`.

### 5. What a function or command sees

For `-F`, `gen_shell_function_matches` runs `bind_compfunc_variables` and `build_arg_list`, then `execute_shell_function` in the current shell with the parser state saved and Readline's signal handlers cleared for the duration (bash-5.3 `pcomplete.c`):

| Name | Value |
|:--|:--|
| `$0` | the function name |
| `$1` | the command name (or `_EmptycmD_`, `_InitialWorD_`, or the alias target) |
| `$2` | the text of the word before the cursor |
| `$3` | the word before that, which is the command name when the word is the first argument |
| `COMP_LINE`, `COMP_POINT` | the current command and the cursor offset in characters |
| `COMP_WORDS`, `COMP_CWORD` | the words (split as above) and the index of the word with the cursor, 0-based |
| `COMP_TYPE`, `COMP_KEY` | the completion type and key; both new in bash 4.0 |

A function writes its candidates to the array `COMPREPLY` and returns.
bash reads `COMPREPLY` with `find_variable`, copies it, and then unbinds it (`unbind_variable_noref ("COMPREPLY")`), so a stale `COMPREPLY` never leaks into the next Tab; it also unbinds the `COMP_*` variables afterwards.
There is no filtering of `COMPREPLY` against `$2`: the source carries the comment "XXX - should we filter the list of completions so only those matching TEXT are returned?  Right now, we do not."
That is a feature, since a function may rewrite the word entirely, and the lab shows a function returning `zzz` for the word `a` replacing it.

A return status of 124 (`EX_RETRYFAIL` in `shell.h`) discards the candidates of that call and restarts the lookup, but `gen_progcomp_completions` refuses to reuse the compspec object it just used (`cs == *lastcs`), so the function must install or change a compspec for the command; this is the whole mechanism behind lazy loading.

For `-C`, `gen_command_matches` builds the string `command 'cmd' 'word' 'prev'` with each argument single-quoted by `sh_single_quote`, runs it with `command_substitute`, and splits the output at newlines, treating a backslash before a newline as an escape.
The variables `COMP_LINE`, `COMP_POINT`, `COMP_TYPE` and `COMP_KEY` are exported to that process; `COMP_WORDS` and `COMP_CWORD` are not, because an array cannot be exported, and the lab's `comp_cmd.sh` logs `words=unset`.
The candidates of `-C` are not filtered either: on bash 5.3.20, `compgen -C` with a command that prints `cmdalpha` and `cmdbeta` returned both lines for the word `zz` (run once on 2026-11-29, not asserted by the lab), so an unfiltered command at `cmdal` would leave Readline the common prefix `cmd`; that is why the lab's `comp_cmd.sh` filters by `$2` itself, and the lab asserts the filtered result `cmdalpha`.

### 6. After the candidates exist

`gen_compspec_completions` applies `-X filterpat` (a glob; `&` stands for the word; a leading `!` inverts; honors `nocasematch` because `filter_stringlist` passes `FNMATCH_IGNCASE`, defined in `pathexp.h` as `FNM_CASEFOLD` when `match_ignore_case` is set), then `-P` and `-S`, then the directory options: `-o dirnames` runs directory completion only when nothing matched, and `-o plusdirs` always adds directories (bash-5.3 `pcomplete.c`, `filter_stringlist`, `strlist_prefix_suffix`).
Back in `attempt_shell_completion`, `pcomp_set_readline_variables` translates the compspec options into Readline state (bash-5.3 `pcomplete.c`):

| `complete -o` | Readline variable set | Effect |
|:--|:--|:--|
| `filenames` | `rl_filename_completion_desired` | quote metacharacters, add `/` to directories, no trailing space after a directory |
| `noquote` | `rl_filename_quoting_desired = 0` | do not quote filenames (4.3) |
| `fullquote` | `rl_full_quoting_desired` | quote every candidate as if it were a filename (5.3) |
| `nospace` | `rl_completion_suppress_append` | no trailing space after a unique match |
| `nosort` | `rl_sort_completion_matches = 0` | keep the function's order (4.4) |
| `default` | leaves `rl_attempted_completion_over` at 0 | fall back to Readline filename completion |
| `bashdefault` | `COPT_BASHDEFAULT` | fall back to bash's own default completions |
| `dirnames`, `plusdirs` | handled in `gen_compspec_completions` | directory candidates |

`compopt -o name` from inside the function changes the same state for the current attempt through `pcomp_set_compspec_options` and `pcomp_set_readline_variables`, and `compopt` outside a completion function fails with `not currently executing completion function` (bash-5.3 `builtins/complete.def`, `compopt_builtin`), which the lab asserts.

### 7. What Readline does with the list

`postprocess_matches` removes duplicates after a `qsort` unless `rl_sort_completion_matches` is 0, and only when it is matching filenames does it call the ignore hook (bash's `FIGNORE` filter) (bash-5.3 `lib/readline/complete.c`).
`rl_complete_internal` then inserts the longest common prefix for type 9 and rings the bell when more than one match remains and the editing mode is not vi; it always lists the matches for types 63 and 37, lists them for type 33 whenever more than one match remains, and for type 64 only when the common prefix adds nothing (`nontrivial_lcd == 0`) (bash-5.3 `lib/readline/complete.c`, `rl_complete_internal`).
The default `completion-query-items` is 100 (`rl_completion_query_items = 100`), above which Readline asks before listing.
When a candidate is unique the append logic adds a space or a slash (`append_to_match`), which is what `-o nospace` suppresses.

### 8. Quoting and the filename problem

Readline quotes only what it believes is a filename: without `-o filenames` a candidate `my file` is inserted verbatim, so the command receives two arguments; with it, bash's `bash_quote_filename` backslash-quotes characters from `default_filename_quote_characters`, a 25-character set that includes space, `$`, backtick, `*`, `?`, `[`, `!`, `{`, `~`, `:` and the quotes (bash-5.3 `bashline.c`).
The lab shows both outcomes: `ran 2 args: <my> <file>` without the option and `ran 1 args: <my file>` with it.
`compgen -f` prints names raw, and the quoting happens later in Readline, which is the reason a `COMPREPLY=($(compgen -f))` that splits at spaces is wrong twice (once for the split, once for the quoting).

bash even carries workarounds for the biggest consumer of this machinery: two branches of `pcomp_filename_completion_function`, which dequotes the argument of `compgen -f`, are commented as solving "a mismatched assumption by bash-completion" (bash-5.3 `pcomplete.c`).
Treat that as a warning: the interaction between `compgen -f`, quoted words and `COMP_WORDS` is the least specified corner, and the portable defense is to let Readline do the quoting (`-o filenames`) and give it raw names.

### 9. Dynamic loading and the bash-completion project

The manual's own example registers a default completion that loads one file per command and returns 124 (bash-5.3 `doc/bash.1`, Programmable Completion):

```bash
_completion_loader()
{
  . "/etc/bash_completion.d/$1.sh" >/dev/null 2>&1 && return 124
}
complete -D -F _completion_loader -o bashdefault -o default
```

bash-completion 2.18.0 (on the main branch as of 2026-11; the changelog dates 2.18.0 to 2026-07-05) implements the same idea in `_comp_complete_load`, registered with `complete -D -F`, which calls `_comp_load -D -- "$cmd" && return 124` (`bash_completion`, `_comp_load`, `_comp_complete_load`).
`_comp_load` looks for `CMD.bash` or `CMD` in this order: the user directories (`BASH_COMPLETION_USER_DIR`, a colon list, else `${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion`), the directory the main script was sourced from, a `share/bash-completion/completions` next to each `bin` or `sbin` directory derived from the command's real path and from `PATH`, the `bash-completion/completions` directory of each entry of `XDG_DATA_DIRS` (default `/usr/local/share:/usr/share`), a fallback directory, and finally a generic file-name `xspec` completion.
The `/etc/bash_completion.d` directory is deprecated in favor of `startup` directories in 2.18.0 (CHANGELOG 2.18.0).
The `profile.d` script `bash_completion.sh` sources the main script only on bash 4.2 or newer (`bash_completion.sh.in`), so macOS's bash 3.2.57 never loads it.
Sourcing the main script in a fresh bash 5.3.20 on an Apple-silicon Mac took 12 to 14 ms over six runs, defining 131 compspecs and 163 functions with no user or system startup files (measured once on 2026-11-29 outside the lab; not asserted by it).

Since 2.12 the project's API uses a `_comp_` prefix (`_comp_get_words`, `_comp_initialize`, `_comp_compgen`, `_comp_compgen_filedir`, `_comp_ltrim_colon_completions`); the old names such as `_get_comp_words_by_ref`, `_init_completion` and `__ltrim_colon_completions` survive as deprecated wrappers in `startup-core/000_bash_completion_compat.bash`.
`_comp_get_words -n :` rebuilds `cur` and `prev` without splitting at the excluded characters, and the comment on `_comp_compgen_ltrim_colon` states the preferred fix for colon trouble: remove the colon from `COMP_WORDBREAKS` in `.bashrc`.

### 10. The contract of a completion function

A function that is safe in the user's session follows these rules, each of which has a lab test behind it:

1. Read `$2` and `$3`, and use `COMP_WORDS` only for words before those.
2. Start with `COMPREPLY=()`; return 0.
3. Produce candidates with `compgen` or a `while IFS= read -r` loop; never with an unquoted `$(...)` or `$(ls)`.
4. Declare every variable `local`, including `IFS`, because the function runs in the current shell and an assignment survives it.
5. Guard `compopt` with `type compopt` when bash 3.2 is in scope.
6. Print nothing to the terminal: the function runs while Readline owns the screen (yash documents this rule explicitly, quoted below).
7. Keep the work bounded: every Tab blocks the terminal until the function returns, and each `$(...)` forks.

The yash text reads "Completion functions must not perform I/O to the terminal, or displayed text will be corrupted" (yash documentation, line-editing completion details).

`compgen` is the matching engine: with a word list, it keeps entries that start with the word; with `-X`, `-P`, `-S`, `-A` and the other options it behaves like a compspec evaluated on the spot (`compgen_builtin` builds a `COMPSPEC` and calls `gen_compspec_completions`).
It exits 1 when nothing matches, warns when given `-F` or `-C`, and from bash 5.3 can write into an array with `-V varname`, which saves a fork per call (`compgen_builtin`, bash-5.3 NEWS item r).

### 11. Seeing what happens

`complete -p [name]` prints compspecs in a reusable form, `complete -r name` removes one, and `shopt -u progcomp` switches the whole mechanism off.
bash-completion's own troubleshooting advice is to run `set -x` before attempting the completion (README, Troubleshooting).
A reliable way to observe a completion function is to make it append its `$1`, `$2`, `$3` and `COMP_*` variables to a file, which is what the lab's `probe-rc.bash` does, and to type at a real interactive shell on a pseudo-terminal, because Readline only completes when it owns a terminal (see [[Pseudo-Terminals]]); bash-completion's own installed tests also use `pexpect` for this (README, `make installcheck`).

## Numbers and limits

| Quantity | Value | Source |
|:--|:--|:--|
| Retry loop bound in `programmable_completions` | stops when `count > 32`, so 33 function calls then a warning (bash 5.3; a `-D` loader that re-registers itself runs once on 4.4 to 5.2) | `pcomplete.c`; the lab counts 33 calls on bash 5.3.20 (measured 2026-11-29) and 1 call on bash 4.4.23, 5.1.16 and 5.2.37 (measured 2026-12-02) |
| Status that requests a retry | 124 (`EX_RETRYFAIL`) | bash-5.3 `shell.h`, `doc/bash.1` |
| Default `COMP_WORDBREAKS` | 14 characters | `bashline.c`; lab asserts `same 14` on bash 5.3.20 |
| Default filename quote characters | 25 characters | `bashline.c`, `default_filename_quote_characters` (counted from the source) |
| `completion-query-items` default | 100 | `lib/readline/complete.c`, `rl_completion_query_items` |
| `-A` actions in bash 5.3 | 24 | `builtins/complete.def`, action table (counted from the source) |
| `-o` options in bash 5.3 | 9: `bashdefault`, `default`, `dirnames`, `filenames`, `fullquote`, `noquote`, `nosort`, `nospace`, `plusdirs` | `builtins/complete.def`, option table |
| `COMP_TYPE` values | 9, 63, 33, 64, 37, 42, 36 | `doc/bash.1` for the first five, `rl_insert_completions` for 42, `rl_export_completions` for 36 (Readline 8.3); lab asserts 9, 63, 33, 37, 42 |
| Minimum bash for bash-completion | 4.2 (as of 2026-11) | `bash_completion` header and `bash_completion.sh.in`, version 2.18.0 |
| Cost of sourcing bash-completion 2.18.0 | 12 to 14 ms, 131 compspecs, 163 functions | one-off measurement on 2026-11-29, bash 5.3.20, macOS arm64; not in the lab |
| `read -E` (completion in `read`) | from bash 5.3 | bash-5.3 NEWS item cc; the lab asserts it on 5.3 and the error on older bash |
| Features by release | `COMP_WORDBREAKS` 3.0; `compopt`, `COMP_TYPE`, `COMP_KEY` 4.0; `-E`, `-D` and the 124 retry 4.1; `-o noquote` and `direxpand` 4.3; `-o nosort` and `complete_fullquote` 4.4; `-I` and a visible `progcomp_alias` 5.0; `compgen -V`, `-o fullquote`, `read -E`, `export-completions` 5.3 | bash-5.3 `NEWS` (bash-4.1 items f and g for `-E` and `-D`); the lab's gate test checks the acceptance of each |

## Portability

| Shell or standard | `complete` and `compgen` | How a program extends completion | Evidence |
|:--|:--|:--|:--|
| POSIX sh | not specified | only vi-mode editing: `=` lists expansions, `\` completes a pathname, `*` expands it | (POSIX.1-2024 XCU sh, vi Line Editing Command Mode) |
| macOS bash 3.2.57 | both present; no `compopt`, `complete -D`, `-E`, `-I`, `-o nosort`, `-o noquote`, `-o fullquote`, `compgen -V` | `complete -F`, `-C`, `-W`; `COMP_WORDS` does not split at the `COMP_WORDBREAKS` characters; `COMP_TYPE` and `COMP_KEY` unset | lab arms for bash below 4.0; on macOS `/bin/bash` 3.2.57 (2026-11-29) `complete -D`, `-E`, `-I` and `compgen -V` fail with `invalid option`, `-o nosort`, `noquote` and `fullquote` with `invalid option name`, and `type compopt` reports not found; bash-5.3 NEWS dates `COMP_TYPE`, `COMP_KEY` and the `COMP_WORDS` split to 4.0 |
| bash 5.3 | all of the above | everything in this note | lab, bash 5.3.20 |
| bash in POSIX mode | present | same | lab (`set -o posix` then `compgen`) |
| zsh, native | absent until `autoload -U +X bashcompinit && bashcompinit`; the resulting `compgen -W "alpha beta" -- a` printed both words outside a completion widget | `compinit`, `compdef`, `_arguments` (next note) | lab, zsh 5.9.2; zsh manual, Completion System |
| zsh `--emulate sh` | absent | same as native zsh | lab arm; `command -v complete` and `command -v compgen` fail under `zsh --emulate sh` 5.9.2 on the macOS host |
| dash | absent | no programmable completion; a line editor exists only in a libedit build (see [[Readline-and-inputrc]]) | lab arm; `command -v complete` and `command -v compgen` fail in dash on the macOS host |
| ksh93 | absent | no programmable completion | lab arm; `command -v` finds neither on macOS ksh93u+ 2012-08-01 |
| mksh | absent | no programmable completion | `mksh.1` lists no `complete` or `compgen` among its built-in utilities; its only `complete` is an Emacs-mode editing command for command and file names; lab arm not run |
| yash | `complete` is a different built-in that works only inside a completion function; no `compgen` | functions named `completion//command` and `completion//argument` call `complete` | yash documentation, "Complete built-in" ("can only be executed from completion functions") and line-editing completion details; lab arm not run |
| posh | absent | no programmable completion | the `posh(1)` manual lists its built-in utilities (`.`, `:`, `[`, `break`, `builtin`, `continue`, `eval`, `exec`, `exit`, `false`, `return`, `set`, `shift`, `times`, `trap`, `wait`, `read`, `test`, `true`, `umask`, `unset`, `cd`, `command`, `echo`, `export`, `getopts`, `kill`, `local`, `pwd`, `readonly`) and none is `complete` or `compgen`; lab arm not run |
| BusyBox ash | absent | no programmable completion | BusyBox `shell/ash.c`, the `builtintab` table, has no `complete`, `compgen` or `compopt` entry (the strings do not occur in the file); lab arm not run |
| GNU, BSD, macOS, BusyBox, uutils utilities | not part of bash | completions that call `sed`, `grep` or `awk` often assume GNU behavior | bash-completion README, Known problems; its `_comp_userland` helper branches on the userland |

The "lab arm" cells are assertions inside `completion.bats` that run per shell family; the bash 5.3.20 and zsh 5.9.2 cells were executed on the macOS host, and the cross-shell matrix run was paused (as of 2026-11), so the mksh, posh and BusyBox ash cells rest on each shell's own built-in list, read from its manual or source, and not on a run.

## Worked example

The lab is [lab](../labs/21-writing-bash-completions/).
`demo-completion.bash` is a real completion for a toy command `demo`; it runs on bash 3.2 and later and degrades where `compopt` does not exist.

```bash
# shellcheck shell=bash
# demo-completion.bash: a completion for the toy command `demo`, written for bash 3.2 and later.
#
#   demo SUBCOMMAND [--verbose] [--version] [--help] [--format FMT] [--output=FILE]
#   SUBCOMMAND is build, test or deploy; FMT is json, yaml or text.
#
# Source this file from an interactive shell; it only defines a function and one `complete`.

# _demo_files PREFIX: fill COMPREPLY with the file names that start with PREFIX, one per line,
# so that a name containing a space stays one candidate.
_demo_files() {
  local list line
  COMPREPLY=()
  list=$(compgen -f -- "$1") || return 0
  while IFS= read -r line; do
    COMPREPLY+=("$line")
  done <<<"$list"
}

# _demo CMD CUR PREV: the arguments bash passes to a completion function are the command name,
# the text of the word before the cursor, and the word before that one.
_demo() {
  local cur=$2 prev=$3 prev2=''
  ((COMP_CWORD > 1)) && prev2=${COMP_WORDS[COMP_CWORD - 2]}
  COMPREPLY=()

  # `=` is in COMP_WORDBREAKS, so `--output=fo` arrives as three words: --output, =, fo.
  if [[ $prev == = && $prev2 == --output ]]; then
    _demo_files "$cur"
    type compopt >/dev/null 2>&1 && compopt -o filenames
    return 0
  fi
  if [[ $cur == = && $prev == --output ]]; then
    _demo_files ''
    type compopt >/dev/null 2>&1 && compopt -o filenames
    return 0
  fi
  if [[ $prev == --format ]]; then
    # shellcheck disable=SC2207 # the words are fixed literals without spaces or glob characters
    COMPREPLY=($(compgen -W 'json yaml text' -- "$cur"))
    return 0
  fi
  if [[ $cur == -* ]]; then
    # shellcheck disable=SC2207 # the words are fixed literals without spaces or glob characters
    COMPREPLY=($(compgen -W '--verbose --version --help --format --output=' -- "$cur"))
    # A lone `--output=` must not get a trailing space: the value is typed next.
    if ((${#COMPREPLY[@]} == 1)) && [[ ${COMPREPLY[0]} == *= ]]; then
      type compopt >/dev/null 2>&1 && compopt -o nospace
    fi
    return 0
  fi
  if ((COMP_CWORD == 1)); then
    # shellcheck disable=SC2207 # the words are fixed literals without spaces or glob characters
    COMPREPLY=($(compgen -W 'build test deploy' -- "$cur"))
  fi
  return 0
}

complete -F _demo demo
```

The tests do not call the function by hand.
`comp_pty.c` starts an interactive bash on a pseudo-terminal, `probe-rc.bash` registers a logging wrapper around the function, and the test types real keys, so the whole path from Readline to `COMPREPLY` runs.
Two captured runs of `comp_probe.sh` under bash 5.3.20 (the screen lines are omitted):

```
$ comp_probe.sh demo-basic bash
READY: 1
LOG: args=<demo><bu><demo> point=7 cword=1 type=9 key=9 line=<demo bu> words=<demo bu>
OUT: ran 1 args: <build>
$ comp_probe.sh mid-word bash
READY: 1
LOG: args=<demo><--vers><demo> point=11 cword=1 type=9 key=9 line=<demo --version> words=<demo --version>
OUT: ran 1 args: <--versionion>
```

`data-probe.bash` holds the data-handling modes (a simplified excerpt):

```bash
# interpolated: the data is placed inside the -W argument by double quotes
data='x $(echo pwned >marker)'
compgen -W "${data}" >/dev/null          # marker created
# array: one quoted reference, expanded once
items=('a b' '$(echo pwned >marker)')
compgen -W '"${items[@]}"' -- ''         # prints both items, no marker
# command-output: the output of $(...) is not expanded again
IFS=$'\n' compgen -W '$(emit)' -- ''     # prints both lines, no marker
```

Output of the four modes of `data-probe.bash` under bash 5.3.20:

```
$ data-probe.bash interpolated DIR
marker created
$ data-probe.bash array DIR
a b
$(echo pwned >marker)
no marker
$ data-probe.bash command-output DIR
item one
$(echo pwned >marker)
no marker
$ data-probe.bash split DIR
unquoted 3
loop 2
```

The suite result on the macOS host with `LAB_SHELL` set to Homebrew bash 5.3.20 (as of 2026-11-29): `33 tests, 33 passed` (`bats --tap`, exit status 0).

## Pitfalls

> [!warning] Interpolating data into `compgen -W`
> Trigger: `COMPREPLY=($(compgen -W "$(mount | awk '{print $3}')" -- "$cur"))`, or any `compgen -W "$var"` where `var` holds file names, mount points, task names or ref names.
> Symptom: a name containing `$(cmd)` or backticks runs `cmd` with the user's rights when the user presses Tab; the lab creates a file from a `-W` list that contains `$(echo pwned >marker)`.
> Real incidents: util-linux's `umount` completion let a mount point name run commands for a root user who typed `umount` and Tab (CVE-2018-7738; the NVD record links util-linux commit 75f03bad, whose diff replaces `compgen -W "$DEVS_MPOINTS"` with a single-quoted `$(findmnt ...)`); fscrypt's bash completion script allowed command injection through crafted mount point paths (CVE-2022-25328, fixed in 0.3.3 per NVD); gradle-completion evaluated backticks in task descriptions through 9.3.0 (CVE-2026-25063, fixed in 9.3.1).
> Fix: pass data as `compgen -W '"${items[@]}"'`, or as single-quoted `$(command)` whose output is not expanded again, or skip `-W` and test each item in a loop with a `case` pattern.

> [!warning] An unquoted command substitution builds COMPREPLY
> Trigger: `COMPREPLY=($(compgen -f -- "$cur"))` in a directory holding `my file` and `myother`.
> Symptom: three array elements (`my`, `file`, `myother`) instead of two, plus pathname expansion of any candidate that contains a glob character; the lab counts `unquoted 3` against `loop 2`.
> Fix: read the output line by line (`while IFS= read -r line`), or use `compgen -V` on bash 5.3 and later; and add `-o filenames` so Readline quotes the names.

> [!warning] Candidates with spaces and no `-o filenames`
> Trigger: a function returns `my file` without `complete -o filenames` or `compopt -o filenames`.
> Symptom: Readline inserts `my file` unquoted and the command receives two arguments (`ran 2 args: <my> <file>` in the lab).
> Fix: set `-o filenames` when the candidates are file names, or `-o fullquote` on bash 5.3 and later when they are arbitrary strings, and never add backslashes yourself.

> [!warning] Colon in COMP_WORDBREAKS
> Trigger: completing `scp host:pa`, a Docker `image:tag`, or a Git `remote:ref`.
> Symptom: on bash 4.0 and later `COMP_WORDS` splits at the colon, so `$2` is `pa` and the candidates, which contain the whole `host:path`, replace only the tail and duplicate the prefix; on bash 3.2 `$2` is `pa` while `COMP_WORDS[COMP_CWORD]` is `host:pa` (the lab logs both layouts).
> Fix: build `cur` with `_comp_get_words -n :` and trim candidates with `_comp_ltrim_colon_completions`, or remove the colon from `COMP_WORDBREAKS` in `.bashrc` as the bash-completion source recommends.

> [!warning] Taking `cur` from COMP_WORDS instead of `$2`
> Trigger: the cursor is inside a word, as in `demo --vers|ion` with `|` marking the cursor.
> Symptom: `COMP_WORDS[COMP_CWORD]` is the whole word `--version`, but Readline will replace only `--vers`, so candidates computed from the whole word are wrong; the lab logs `$2` as `--vers` against `words=<demo --version>` and the final line is `--versionion`.
> Fix: use `$2` for the prefix, and accept that completing inside a word inserts the whole match before the remaining text unless the user sets `skip-completed-text`.

> [!warning] Global variables in a completion function
> Trigger: `IFS=$'\n'` or `i=0` without `local` inside the function.
> Symptom: the assignment survives in the interactive shell; the lab prints `IFSLEN1` after one Tab.
> Fix: `local IFS=$'\n'` and `local` for every variable; the function runs in the current shell, in the user's options (`set -u`, `nullglob`, `extglob`), so write it for the hostile configuration.

> [!warning] `read -e` and programmable completion
> Trigger: a script uses `read -e` and expects its completion specs to apply.
> Symptom: `read -e` resets Readline's attempted-completion hook, so only default filename completion runs (`edit_line` in `builtins/read.def`); the lab sees no completion-function call.
> Fix: use `read -E` on bash 5.3 and later, which keeps bash's completion including programmable completion, or build the prompt on `compgen` yourself.

> [!warning] A loader that keeps replacing the compspec it was found through
> Trigger: `complete -D -F loader` where `loader` returns 124 and re-registers the default spec (or any spec) on every call.
> Symptom: every pass finds a new compspec object, so the lookup repeats until the retry bound, calls the function 33 times and prints `warning: programmable_completion: CMD: possible retry loop` (the lab reproduces exactly this on bash 5.3 with a loader that runs `complete -D -F` again each time; on bash 4.4 to 5.2 the same loader runs once and completes nothing, because those releases skip the `-D` lookup on the retry pass).
> Fix: return 124 only after installing a spec for `$1` itself, never re-register the default spec from inside the loader, and make the loader idempotent.

> [!warning] Registering a function that does not exist yet
> Trigger: `complete -F _tool tool` in a file sourced before `_tool` is defined, or a typo.
> Symptom: the error ``bash: completion: function `_tool' not found`` appears in the middle of the line at the first Tab, and nothing completes (`pcomplete.c`, `gen_shell_function_matches`); the lab reads it from the screen.
> Fix: define the function before `complete`, or source the file that defines it from the loader.

> [!warning] bash-completion on macOS bash 3.2
> Trigger: sourcing bash-completion 2.x, or `complete -D`, from `.bash_profile` on a Mac that still runs `/bin/bash`.
> Symptom: the project's own script refuses to load on bash older than 4.2, and a directly written `complete -D` fails with `invalid option`.
> Fix: install a current bash and put it in `/etc/shells`, or guard every newer feature as the lab's `demo-completion.bash` does; see [[Bash-3-2-on-macOS]].

> [!warning] Loading completions into a bash started as `sh`
> Trigger: an interactive bash started under the name `sh` (macOS `/bin/sh`, or a Nix `sh` that is bash) given `--rcfile FILE`.
> Symptom: the shell runs in POSIX mode, ignores `--rcfile` and reads only the file named by `ENV`, so no compspec and no prompt from the rcfile appear; the lab's probe saw the default `sh-5.3$` prompt until it also set `ENV`.
> Fix: start bash as `bash` for interactive work, or set `ENV` to the same file; `comp_probe.sh` passes both so the lab runs under either name.

## Security and robustness

Completion is code that runs on a keystroke, in the user's session, on strings an attacker may control: file names in a shared directory, mount points, repository task names, branch names, hostnames from `known_hosts`.
The three CVEs above are each command injection through data that completion handed to the shell; for the util-linux one the diff shows the mechanism (a second expansion inside `compgen -W`) and the cure (keep data out of the expansion path).
The same applies to `eval`, to `printf` format strings built from candidates, and to arguments passed to `-C`: bash single-quotes the three arguments it appends, but the `command` string itself is parsed by the shell, so it must be a fixed path.

A `-C` command receives `COMP_LINE` and `COMP_POINT` in its environment, so whatever the user has typed so far, including a password pasted on a command line, is visible to that program; use `-C` only with code you trust as much as the command being completed.

Loading is also a trust boundary.
`_comp_load` sources `share/bash-completion/completions/CMD.bash` from directories derived from the command's path and from `PATH`, so a `PATH` entry named `.../bin` whose sibling `share/bash-completion/completions` directory is writable by someone else can supply completion code that runs the first time the user presses Tab for that command, before the command itself runs.
A line such as `source <(tool completion bash)` in a startup file runs the tool's output at every shell start and adds its cost to every new terminal; generate the script once at install time and source the file.

For robustness: every Tab runs your function synchronously, so a network call or a `git` scan blocks the terminal; cache or bound it and return fewer candidates.
Do not rely on shell options the user may have changed; set `local IFS` and avoid constructs whose meaning depends on `nullglob`, `failglob` or `extglob`.
Under `set -u`, `"${a[@]}"` on an existing but empty array failed in bash before 4.4 (bash-5.3 `CHANGES`, bash-4.4-rc2, New Features item a; the comment in bash-completion's `bash_completion` says 4.3), which is why bash-completion's source uses `${a[@]+"${a[@]}"}` (comment in `bash_completion`, `_comp__init_collect_startup_configs`).
Do not print from the function.
For tests, drive a real shell on a pseudo-terminal: a unit test that sets `COMP_WORDS` by hand skips Readline's word splitting and quoting, the two parts that fail in practice.

## The principal's view

The decision is how much completion to own.
For a tool you ship, generate completion from the same specification that parses the command line and ship it as static scripts for each shell, because a hand-written bash function drifts from the real flags within a release.
For a tool with a dynamic vocabulary (branches, cluster names, task names) prefer `complete -C tool tool`, where the binary is the completer: it removes bash string handling from the data path, so the injection class in the Pitfalls cannot occur, and one implementation serves every bash version; the costs are a process start per Tab and a protocol (`COMP_LINE`, `COMP_POINT`, three arguments) that you now own.
For a user's own dotfiles, a few `complete -A`, `-W` and `-F` lines are enough, and lazy loading through `complete -D` or the bash-completion project replaces eager sourcing, whose time is paid in every shell (12 to 14 ms for bash-completion alone in the measurement above, before any user file).

The trade-off is portability against capability.
Writing for bash 4.1 and later gives `-D`, `compopt` and `COMP_TYPE`; writing for 3.2 means no lazy loading and no `nospace` toggling.
Pick a floor, say it in the README, and test it with the lab's pseudo-terminal technique on the oldest bash you claim.
When the user base is zsh or fish, or when the completion needs descriptions and grouping, use that shell's native system (the next note) and generate both from one spec.
When the dynamic part needs authentication or network access, return no candidates quickly rather than blocking the prompt.

## Interview questions

> [!question] L5: What are `$1`, `$2` and `$3` in a function registered with `complete -F`, and how does that differ from `COMP_WORDS`?
>
> > [!success]- Answer
> > `$1` is the command name, `$2` is the text of the word before the cursor, and `$3` is the word before that one.
> > `COMP_WORDS` holds the whole line split with `COMP_WORDBREAKS`, and `COMP_WORDS[COMP_CWORD]` is the entire current word, including text after the cursor.
> > Use `$2` for the prefix to match and `COMP_WORDS` for earlier words.
> >
> > Follow-up: with the cursor inside `--vers|ion`, what are the two values?

> [!question] L5: Predict the output.
>
> ```bash
> compgen -W 'alpha beta amber' -- a; echo "rc=$?"
> compgen -W 'alpha beta' -- z; echo "rc=$?"
> ```
>
> > [!success]- Answer
> > The first command prints `alpha` and `amber`, one per line, then `rc=0`.
> > The second prints nothing and then `rc=1`, because `compgen` exits 1 when there are no matches.
> > The lab asserts both statuses.
> >
> > Follow-up: what changes if the word list contains `$(date)`?

> [!question] L5: Why does Tab at the first word of a line not call your completion function?
>
> > [!success]- Answer
> > At the command position bash runs its command-name completer, and `attempt_shell_completion` calls `programmable_completions` only when the word is not in command position, is empty, or a `-I` compspec exists.
> > A function registered for `demo` is consulted for the arguments of `demo`.
> >
> > Follow-up: how would you complete the command name itself with your own logic?

> [!question] L6: Debug this script, which is wrong in at least four ways.
>
> ```bash
> _mytool() {
>   local cur=${COMP_WORDS[COMP_CWORD]}
>   COMPREPLY=($(compgen -W "$(ls)" -- $cur))
> }
> complete -F _mytool mytool
> ```
>
> > [!success]- Answer
> > `"$(ls)"` interpolates file names into the `-W` argument, so a file named `$(rm -rf x)` runs on Tab, and names with spaces split into several words.
> > `$cur` is unquoted, so an empty or glob-containing value changes the arguments.
> > `COMP_WORDS[COMP_CWORD]` is the whole word, not the text before the cursor; `$2` is the right source.
> > The unquoted `$(...)` splits and globs the result, and without `-o filenames` Readline will not quote names with spaces.
> > The fix is `compgen -f -- "$2"` read through a `while IFS= read -r` loop, `complete -o filenames -F _mytool mytool`, and no `-W` for filesystem data.
> >
> > Follow-up: which of these four does ShellCheck report?

> [!question] L6: How does lazy loading of completions work, and what stops it looping?
>
> > [!success]- Answer
> > `complete -D -F loader` makes the loader the default completion for commands without a compspec.
> > The loader sources a file that defines a compspec for `$1` and returns 124, which makes bash discard that call's candidates and repeat the lookup, now finding the new compspec.
> > bash refuses to reuse the same compspec object twice in a row, and the retry loop stops after 33 passes (the check is `count > 32` after each pass) with a "possible retry loop" warning.
> > Before bash 5.3 a retry pass never consults the `-D` spec again, so a loader that only re-registers the default spec runs once.
> >
> > Follow-up: what happens if the loader returns 0 instead of 124?

> [!question] L6: Why does `scp host:pa<Tab>` offer `host:path` but insert `host:host:path`, and how do you fix it?
>
> > [!success]- Answer
> > The colon is in `COMP_WORDBREAKS`, so Readline treats `pa` as the word and replaces only that part, while the candidate contains the whole `host:path`.
> > Either build `cur` with `_comp_get_words -n :` and trim the colon-prefixed part of every candidate with `_comp_ltrim_colon_completions`, or remove the colon from `COMP_WORDBREAKS` in `.bashrc`.
> >
> > Follow-up: why does the problem look different on bash 3.2?

> [!question] L6: Why does `umount <Tab>` create a file when a mount point is named `$(touch /tmp/x)`, and what is the minimal fix?
>
> > [!success]- Answer
> > The completion built a string of mount points and passed it to `compgen -W`, which expands its argument, including command substitution, so the name was executed.
> > This is CVE-2018-7738 in util-linux's `umount` completion.
> > The fix is to let `compgen` run the command itself with `compgen -W '$(findmnt -lno TARGET)'`, whose output is not expanded a second time, and to set `IFS` to a newline so names with spaces survive.
> >
> > Follow-up: why is `compgen -W '"${items[@]}"'` safe while `compgen -W "${items[*]}"` is not?

> [!question] L7+: Why does bash not filter `COMPREPLY` against the word for you, and what follows from that?
>
> > [!success]- Answer
> > The source leaves the filter out on purpose, so a function can return candidates that do not start with the word, such as a corrected spelling, and Readline then replaces the word with the common prefix.
> > The consequence is that every function and every `-C` command must filter itself, and that a function that forgets to filter replaces the user's text with the common prefix of its whole list.
> > The lab shows the first case, `zzz` replacing `a`; for `-C`, `compgen -C` on bash 5.3.20 returned both `cmdalpha` and `cmdbeta` for an unrelated word, so an unfiltered command would reduce `cmdal` to the common prefix `cmd`, which is why the lab's command filters by `$2`.
> >
> > Follow-up: which `compgen` call does the filtering in an idiomatic function?

> [!question] L7+: How do you ship completion for a CLI that you own and that runs on macOS, Linux and zsh?
>
> > [!success]- Answer
> > Generate completion from the argument specification that parses the command line, and emit a static script per shell.
> > For dynamic values, have the bash script call back into the binary through `complete -C` or a hidden subcommand, so quoting and parsing happen in one language.
> > State the bash floor (4.1 or 4.2), degrade on 3.2 by guarding `compopt`, and test on a pseudo-terminal under each supported bash and under zsh.
> >
> > Follow-up: what do you lose by using `complete -C` on every Tab?

> [!question] L7+: How do you find and fix a Tab that takes two seconds in one directory?
>
> > [!success]- Answer
> > First identify which compspec runs with `complete -p cmd` and read its function with `declare -f`.
> > Then trace one completion with `set -x` and `BASH_XTRACEFD` pointing at a file, because the trace must not go to the terminal while Readline owns it, and time the forks and external commands it shows.
> > Replace `$(...)` loops with `compgen -V` or builtins, cache slow results with an expiry, cap the number of candidates, and bound the work the function does before it returns.
> >
> > Follow-up: what does the bash-completion loader cost per shell start, and how would you measure it?

## Related

Prerequisites: [[Prompt-Design-and-Performance]]

Next: [[Writing-zsh-Completions]]

See also: [[Readline-and-inputrc]], [[Pseudo-Terminals]], [[Startup-File-Decision-Table]], [[Bash-3-2-on-macOS]], [[Shell-Options-shopt]], [[Field-Splitting-and-IFS]], [[Command-Injection]], [[Argument-Parsing-and-CLI-Design]], [[fzf]], [[Dotfiles-Managers]], [[PATH-Management-and-path_helper]]

## Further reading

- GNU bash 5.3 `doc/bash.1`, "Programmable Completion" and the `complete`, `compgen`, `compopt` entries: the specification of compspecs, `COMP_*` variables and the 124 retry.
- GNU bash 5.3 `pcomplete.c` and `bashline.c`: the code behind every statement in "How it works"; read `programmable_completions`, `gen_compspec_completions` and `attempt_shell_completion` first.
- GNU bash 5.3 `NEWS` and `CHANGES`: the release in which each completion feature appeared.
- GNU Readline 8.3 `complete.c` (shipped in the bash 5.3 tarball): completion types, sorting, duplicate removal, quoting and `rl_completion_query_items`.
- bash-completion 2.18.0 `bash_completion`, `README.md`, `doc/api-and-naming.md` and `CHANGELOG.md`: the reference library, its loading order and its API naming.
- POSIX.1-2024 XCU `sh`, "vi Line Editing Command Mode": the only completion behavior POSIX specifies.
- zsh manual, "Completion System", `bashcompinit`: how zsh runs bash completion scripts.
- yash documentation, "Complete built-in" and line-editing completion details: a different built-in design for the same job.
- NVD records CVE-2018-7738, CVE-2022-25328 and CVE-2026-25063, and the util-linux commit 75f03bad: the incidents behind the injection pitfall.
