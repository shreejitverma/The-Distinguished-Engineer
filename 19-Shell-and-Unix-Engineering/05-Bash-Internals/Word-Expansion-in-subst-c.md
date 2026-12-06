---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-3.2.tar.gz"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
---

# Word Expansion in subst.c

> [!summary] Claim
> Bash implements the whole POSIX expansion pipeline in `subst.c` as a series of string rewrites in which quoting travels inside the string as two in-band marker bytes, so every rule about splitting, globbing, and quote removal is a rule about those markers and about `IFS`.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `expand_words` calls `expand_word_list_internal`, which runs brace expansion, then `expand_word_internal` per word (tilde, parameter, command and arithmetic substitution), then `list_string` for splitting, then `glob_expand_word_list`, then `dequote_string`; `CTLESC` (0x01) and `CTLNUL` (0x7f) mark quoted bytes inside the working string.
- Rule: only the result of an unquoted expansion is split on `IFS` and globbed, expansion results are never rescanned for further expansion, and quote removal removes only quotes that were written in the word (POSIX.1-2024 XCU 2.6).
- Trap: `$(cmd)` strips every trailing newline, runs in a forked subshell (so assignments inside it vanish), and an unquoted result is split and globbed like any other expansion.
- Portability fact: the order is the same everywhere, but brace expansion, a trailing `IFS` delimiter, two adjacent `"$@"` with no arguments, and which bytes may serve as `IFS` differ across bash 3.2, bash 5.3, dash, zsh, and ksh93 (measured below).
- When not to use it: when the data can contain newlines, NUL bytes, or arbitrary filenames, do not rely on word splitting and command substitution; use arrays, `-print0`, or a language with real lists.

## Mental model

```mermaid
flowchart TD
  P["parsed word text<br/>plus W_ flags"] --> S["separate_out_assignments<br/>assignments run after expansion"]
  S --> B["brace_expand_word_list<br/>bash only"]
  B --> E["expand_word_internal per word<br/>tilde, parameter, comsub, arithmetic<br/>writes CTLESC and CTLNUL into istring"]
  E --> Q{"expanded something<br/>and no W_NOSPLIT?"}
  Q -- yes --> L["word_list_split -> list_string<br/>split on IFS using ifs_cmap"]
  Q -- no --> N["word_list_remove_quoted_nulls"]
  L --> G["glob_expand_word_list<br/>unquoted_glob_pattern_p, shell_glob_filename"]
  N --> G
  G --> D["dequote_string<br/>quote removal strips the markers"]
  D --> A["argv handed to execute_cmd.c"]
```

The parser hands each word to `expand_word_list_internal` with its text and flags still intact.
Assignment words at the front are set aside and performed only after the remaining words are expanded, so their effect is not visible to the other words of the same command.
Brace expansion, where bash has it, runs first and multiplies the words; then `expand_word_internal` walks each word once from left to right, expanding tilde, parameter, command, and arithmetic text and writing the result into a working string in which quoted bytes carry a marker.
That string is split on `IFS` only if something was actually expanded, the pieces are matched against the filesystem only if they still contain an unquoted pattern character, and the final dequote pass removes the markers and leaves the argument vector.

## How it works

### Where expansion starts

`execute_simple_command` calls `expand_words (simple_command->words)` (bash-5.3 execute_cmd.c, line 4617), and `for` and `select` call `expand_words_no_vars` on their word lists (execute_cmd.c, lines 3017 and 3546).
The three wrappers in `subst.c` differ only in the flag word handed to `expand_word_list_internal`: `WEXP_ALL` adds `WEXP_VARASSIGN`, `WEXP_BRACEEXP`, `WEXP_TILDEEXP`, `WEXP_PARAMEXP`, and `WEXP_PATHEXP`; `expand_words_no_vars` drops the assignment bit; `expand_words_shellexp` keeps only brace, tilde, and parameter expansion (bash-5.3 subst.c, lines 12543 to 12585).
Other contexts use sibling entry points in the same file (`expand_string_unsplit`, `expand_word_leave_quoted`, `expand_prompt_string`, `cond_expand_word`, `expand_string_assignment`) that set different flags on the same machinery.
Command lookup and `fork`/`exec` happen after expansion returns, in [[Command-Execution-in-execute_cmd-c]].

### The pipeline function

`expand_word_list_internal` (bash-5.3 subst.c) does five things in a fixed order:

1. `copy_word_list` so the parser's tree is never modified.
2. With `WEXP_VARASSIGN`, `separate_out_assignments` moves leading `name=value` words onto `subst_assign_varlist`; `set -k` moves all of them.
3. With `WEXP_BRACEEXP` and the `braceexpand` option on, `brace_expand_word_list`; see [[Brace-Expansion]].
4. `shell_expand_word_list`, which loops over the words, calls `expand_word_internal (word, 0, 0, &has_dollar_at, &expanded_something)`, and then splits or not.
5. With `WEXP_PATHEXP` and globbing enabled, `glob_expand_word_list`; otherwise `dequote_list`.

The deferred assignments run last through `do_assignment_statements`, with `assign_in_env` when a command name remains (temporary environment) and `do_word_assignment` when it does not (the assignment affects the shell itself; the code comment cites POSIX).

The split decision in `shell_expand_word_list` is the code form of a POSIX rule.
A word is split only when `expanded_something` is set (a parameter, command, arithmetic, or process substitution happened) and `W_NOSPLIT` is not set; otherwise `word_list_remove_quoted_nulls` runs and the word passes through unsplit.
This is why literal text in a word is never split: `IFS=:; set -- a:b` yields one field, because nothing was expanded (POSIX.1-2024 XCU 2.6.5, "fields which contain no results from expansions shall not be affected by field splitting").

### The in-band encoding: CTLESC and CTLNUL

Bash expands into a C string, so it needs a way to remember which bytes were quoted without a parallel array.
It reserves two byte values (bash-5.3 shell.h, lines 150 and 151): `CTLESC` is `'\001'` and `CTLNUL` is `'\177'`.
A `CTLESC` in front of a byte means "this byte is quoted: do not split on it and do not treat it as a glob metacharacter".
A lone `CTLNUL` is a quoted null: it stands for an empty string that must survive as an argument, which is how `""` and `"$empty"` become one empty field instead of vanishing.
This is my reading of the code, not a rationale stated by the bash authors.

Consequences you can verify in `subst.c`:

- User data containing 0x01 or 0x7f must be escaped on the way in, or it would be mistaken for a marker; `comsub_shouldquote` (bash-5.3 subst.c) prefixes `CTLESC` to such bytes read from a command substitution, to every byte when the substitution is double-quoted, and to a space when `IFS` is null.
- `IFS` itself may contain 0x01 or 0x7f, so `list_string` computes `SX_NOCTLESC` and `SX_NOESCCTLNUL` flags from `ifs_value` and passes them to `string_extract_verbatim`.
- `unquoted_glob_pattern_p` (bash-5.3 pathexp.c) skips the byte after a `CTLESC`, so a quoted `*` never triggers pathname expansion.
- Leftover markers would leak into argv, so the last step of every path is `dequote_string` (or `remove_quoted_nulls` for the unsplit case).

The lab's `ctl-sweep` mode feeds every byte from 1 to 255 through an unquoted expansion with `IFS=` and `set -f`; no shell tested here corrupts any byte, which is the observable proof that the escaping is complete.

### The main loop: expand_word_internal

`expand_word_internal (word, quoted, isexp, contains_dollar_at, expanded_something)` (bash-5.3 subst.c, line 11222) scans `word->word` once with a `switch` on each byte and appends to a growing string `istring`.
The `quoted` argument carries `Q_DOUBLE_QUOTES`, `Q_HERE_DOCUMENT`, and related bits (subst.h lines 35 to 43); `isexp` is non-zero when the text being scanned is itself the result of an expansion, which changes how `IFS` characters in it are treated.
The cases that matter:

| Byte | What the code does |
|---|---|
| `CTLESC` | Copies the marker and the next byte unchanged. |
| `$` | Sets `*expanded_something`, calls `param_expand`, and appends its result; a `W_HASQUOTEDNULL` result is remembered in `had_quoted_null`. |
| backquote | `string_extract`, then `de_backslash`, then `command_substitute (temp, quoted, PF_BACKQUOTE)`. |
| `<` or `>` | Process substitution only when followed by `(`, only unquoted, and only without `W_NOPROCSUB`; otherwise an ordinary character. |
| `~` | `bash_tilde_find_word` and `bash_tilde_expand`, only at the start of the word or after `=` or `:` in an assignment word, never inside double quotes, and a failed expansion falls back to the literal text. |
| `=` and `:` | Track `assignoff` and `internal_tilde` so a tilde after `=` or `:` in an assignment expands; they also route a literal `IFS` character through `add_ifs_character`. |
| `\` | A backslash-newline pair is dropped; otherwise the next byte is stored behind a `CTLESC`, except that inside double quotes the backslash is kept as an ordinary byte when the next byte is not one a double-quoted backslash may escape. |
| `"` | Extracts the quoted substring and recurses into `expand_word_internal` with `Q_DOUBLE_QUOTES`; a `"$@"` inside returns a list, which is why this is the one place a quoted string becomes several words. |
| `'` | Extracts verbatim and stores each byte quoted; an empty `''` becomes a `CTLNUL`. |
| space and default | `add_ifs_character`: when `isexp == 0` and the byte is in `IFS`, it is stored behind a `CTLESC` so that literal text is not split later. |

The last row is the mechanism behind "IFS applies only to expansion results".
Bash 3.2.57 behaves differently for exactly three characters: in `bash-3.2 subst.c` the `case '='`, `case ':'`, and `case '~'` arms end in a bare `goto add_character`, while in `bash-5.3 subst.c` the same arms test `isexp == 0 ... isifs (c)` and jump to `add_ifs_character`.
The measured effect: with `IFS=:` and `v=b`, `set -- a:$v` gives two fields in macOS `/bin/bash` 3.2.57 and one field in bash 5.3.15 (lab mode `ifs-literal`).

A fast path at the top of the function handles the extremely common word `"$@"`: when the text is exactly `"$@"`, flags are `W_HASDOLLAR|W_QUOTED`, and there is at least one positional parameter, it returns `quote_list (list_rest_of_args ())` and caches the result in `cached_quoted_dollar_at`.

At `finished_with_string` the function decides what to return:

- An empty `istring` becomes a `CTLNUL` word (a retained empty argument) if `had_quoted_null` is set or the word was partially quoted without a `"$@"`; otherwise it returns no word at all, which is how an unquoted empty expansion vanishes.
- With `W_NOSPLIT` the string is wrapped as one word.
- With `W_ASSIGNRHS` it calls `list_string (istring, "", quoted)`, which means "do not split, only remove quoted nulls": assignment values are never field split.
- Otherwise it splits inside this function only when `$@` or `$*` was involved (`ifs_chars` is set only when `quoted_dollar_at || has_dollar_at`, and `split_on_spaces` covers the null-`IFS` case); every other word is returned whole, with `W_SAWQUOTEDNULL` or `W_HASQUOTEDNULL` noted, and split later by `shell_expand_word_list`.

### Special parameters: `$@` and `$*`

`param_expand` (bash-5.3 subst.c, line 10457) has one case for `*` and one for `@`.
The rules, with the functions that implement them:

- `"$*"` becomes one word: `string_list_dollar_star` joins the parameters with the first character of `IFS`, with a space when `IFS` is unset, and with nothing when `IFS` is null (POSIX.1-2024 XCU 2.5.2, `*`).
- `"$@"` becomes one word per parameter: `string_list_dollar_at` joins them with a separator and sets `quoted_dollar_at`, and the final split on that separator recovers the words; the code comment says the separator is a space when `IFS` is null or unset and the first `IFS` character otherwise.
- Unquoted `$*` is identical to unquoted `$@` in most contexts, and the source comment on `string_list_dollar_star` records the compatibility decision: "Posix interpretation 888 changes this when IFS is null by specifying that when unquoted, this expands to separate arguments".
- With no positional parameters, `"$@"` produces no word at all (XCU 2.5.2: "zero fields, even when '@' is within double-quotes"); the code handles it by returning a null list and counting `quoted_dollar_at`.

The `${parameter op word}` family lives in `parameter_brace_expand` (line 9770) and its helpers (`parameter_brace_expand_rhs`, `parameter_brace_patsub`, `parameter_brace_substring`, and others); their semantics belong to [[Parameter-Expansion]], and the one point to keep here is laziness: the `word` is expanded only on the branch that needs it (POSIX.1-2024 XCU 2.6.2, "If word is not needed, it shall not be expanded"; lab mode `lazy`).

### Command substitution down to the system calls

`command_substitute (string, quoted, flags)` (bash-5.3 subst.c, line 7136) is the fork-based path:

1. If `string` is only blanks and newlines, return no word without forking.
2. If it starts with `<` followed by something other than `<`, `>`, or `&`, parse it, and if `can_optimize_cat_file` (defined in bash-5.3 `builtins/evalstring.c`) accepts it, call `optimize_cat_file`, which is `open_redir_file` plus `read_comsub` on that descriptor: no `pipe`, no `fork`.
3. Otherwise `pipe (fildes)` and `make_child (NULL, fork_flags|FORK_NOTERM|FORK_COMSUB)`.
4. In the child: `reset_signal_handlers`, `dup2 (fildes[1], 1)`, close both pipe ends, `subshell_environment |= SUBSHELL_COMSUB`, `change_flag ('v', FLAG_OFF)`, and, unless `inherit_errexit` is on, `change_flag ('e', FLAG_OFF)`.
5. The child sets `startup_state = 2` ("see if we can avoid a fork", the last-command exec optimization covered in [[The-Fork-Decision-and-Exec-Optimization]]), runs `parse_and_execute (string, "command substitution", ...)`, runs the exit trap, and calls `exit`.
6. In the parent: `close (fildes[1])`, block `SIGINT`, `read_comsub (fildes[0], ...)`, then `wait_for (pid, JWAIT_NOTERM)`; if the status is 128 plus `SIGINT` and the child died of `SIGINT`, the parent sends `SIGINT` to itself so loops terminate.

`read_comsub` reads through a 4096-byte stack buffer (`COMSUB_PIPEBUF`, line 6638) with `zread`, drops NUL bytes with a one-time warning ("command substitution: ignored null byte in input"), prefixes markers via `comsub_shouldquote`, and strips trailing newlines: when double-quoted it removes all trailing `\n` (and any marker before them), otherwise it calls `strip_trailing (istring, istring_index - 1, 1)`.
POSIX.1-2024 XCU 2.6.3 requires the newline stripping and leaves NUL bytes unspecified, which is why dropping them is conforming.

The exit status is stored in `last_command_subst_status`; unless `posixly_correct` is set (the code comment cites POSIX interpretation 1150), it is also copied into `last_command_exit_value`.
That is why `x=$(exit 3)` leaves `$?` at 3 while `: $(exit 3)` leaves it at 0, because the later `:` command overwrites it (lab mode `comsub`).

Bash 5.3 adds two non-forking forms, listed in the `bash-5.3-alpha` section of CHANGES: `${ command; }` and `${|command;}`.
`function_substitute` (line 6923) runs the text in the current shell inside a pushed variable context, with standard output `dup2`-ed onto an anonymous file `afd` that is rewound with `lseek (afd, 0, SEEK_SET)` and read by `read_comsub`; the `${|...}` form reads `$REPLY` instead.
Because nothing forks, assignments made inside persist: `bash -c 'x=${ y=1; echo hi; }; echo "[$x] y=$y"'` prints `[hi] y=1` on 5.3.15.
The `$(< filename)` form itself is listed in the `bash-2.02-alpha1` section of CHANGES, and the `bash-5.2-alpha` section adds "Bash suppresses forking in several additional cases, including most uses of `$(<file)`".

### Arithmetic and process substitution

`$((...))` is extracted by `extract_arithmetic_subst`, expanded with `expand_arith_string (temp, Q_DOUBLE_QUOTES|Q_ARITH)` and evaluated by `evalexp`; `expand_arith_string` sets `W_NOPROCSUB|W_NOTILDE` so neither expansion applies inside, matching "the expression shall be treated as if it were in double-quotes" (POSIX.1-2024 XCU 2.6.4).
Evaluation rules belong to [[Arithmetic-Expansion]].
Process substitution is implemented by `process_substitute` (line 6360), which names the pipe with a `/dev/fd/N` path when `HAVE_DEV_FD` is defined (`make_dev_fd_filename`) and otherwise creates a FIFO with `mkfifo (tname, 0600)` in its helper `make_named_pipe` (line 6112); see [[Process-Substitution]].

### Field splitting

`setifs` (bash-5.3 subst.c, line 12301) runs whenever `IFS` changes and rebuilds three things: `ifs_value` (the value, or `" \t\n"` when unset), the booleans `ifs_is_set` and `ifs_is_null`, and `ifs_cmap`, a 256-entry byte map (`unsigned char ifs_cmap[UCHAR_MAX + 1]`, line 162) behind the `isifs` macro.
Unset `IFS` and the default value are therefore the same string internally, as POSIX requires ("if the shell variable IFS is unset, ... considered to contain the three single-byte characters", XCU 2.6.5).

`word_split` passes `ifs_chars` or the empty string to `list_string (string, separators, quoted)` (line 3117), which implements the POSIX algorithm over the marked string:

- A flag `sh_style_split` is true when `IFS` is exactly space, tab, newline; then whitespace runs collapse.
- Leading IFS whitespace is skipped unless the string is quoted.
- Each iteration extracts a word up to a separator with `string_extract_verbatim`, appends it, skips the separator, skips following IFS whitespace, and, if the separator was whitespace and the next byte is a non-whitespace `IFS` byte, treats both as one delimiter ("Look at POSIX.2, 3.6.5, (3)(b)" in the source).
- A non-whitespace separator with nothing before it makes an empty field by appending a quoted null.
- The header comment warns that `list_string` strips null arguments and must not be called twice if an empty string is to be preserved.

`word_list_split` then re-creates one empty word if splitting produced nothing but the word had `W_SAWQUOTEDNULL`, citing the POSIX rule that an empty field is deleted "unless the original word contained single-quote or double-quote characters".
The measured results of these rules are in the lab: `IFS=:` on `:a::b:` gives four fields, `IFS=' :'` on `' a : b '` gives two, and `IFS=': '` on `'a: :b'` gives three with an empty one in the middle (modes `ifs-trailing` and `ifs-white`).

### Pathname expansion and quote removal

`glob_expand_word_list` (line 12587) tests each word with `unquoted_glob_pattern_p`; a word with an unquoted `*`, `?`, bracket pair, or (with `extglob`) `+(`-style prefix goes to `shell_glob_filename (word, QGLOB_CTLESC)`.
No match leaves the dequoted word unchanged by default; `nullglob` (`allow_null_glob_expansion`) drops it; `failglob` (`fail_glob_expansion`) reports `no match: %s` and jumps to top level with a failure status.
Matches are made into new words with `make_bare_word` and are never split again, which is why a file named `c d.txt` arrives as a single argument (lab mode `glob`).
Words with no pattern character skip globbing and go straight to `dequote_string`.
The matching language itself is covered in [[Pathname-Expansion]] and [[Extended-Globbing]]; quote removal as specified is in [[Quote-Removal]].

### What differs outside bash 5.3

Measured on this host (as of 2026-11) with the lab probe, not derived from source, and reproduced by a second run of the same probe modes on 2026-11-28:

- zsh in sh emulation emits a fifth, trailing empty field for `IFS=:` on `:a::b:`; bash, dash, and ksh93u+ emit four.
- dash 0.5.13 emits one empty field for two adjacent `"$@"` with no positional parameters; bash, zsh, ksh93u+, and dash 0.5.12 (Alpine's and Debian's packages, measured in the shell matrix) emit none, which is what the XCU 2.5.2 text gives, since neither part expands to a quoted null string.
- dash 0.5.13.5 cannot use any byte of 0x80 or above as `IFS` (all 128 tested bytes fail to split `a<byte>b`, under `LC_ALL=C` as well as UTF-8), while dash 0.5.12 can use every byte; bash 3.2.57 cannot use 0x01 or 0x7f.
- dash has no version variable, so the lab tells 0.5.13 from 0.5.12 by the multibyte support 0.5.13 added: under `LC_ALL=C.UTF-8`, `${#v}` of the two-byte UTF-8 `\303\251` is 1 in 0.5.13 and 2 in 0.5.12.
- ksh93u+ 2012 brace-expands the result of an unquoted expansion (`v='{a,b}'; set -- $v` gives two fields), and so does mksh R59 (Alpine's 2020/10/31 and Debian's 2025/04/26 builds, measured in the shell matrix); bash, zsh, and dash give one.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Expansion steps in the standard | 4: tilde, parameter, command and arithmetic together; field splitting; pathname expansion; quote removal | POSIX.1-2024 XCU 2.6 |
| Extra implementation-defined step | brace-like expansion, applied before all the others | POSIX.1-2024 XCU 2.6 |
| Marker bytes | `CTLESC` 0x01, `CTLNUL` 0x7f | bash-5.3 shell.h, lines 150-151 |
| `IFS` lookup table | 256 entries, one per byte value | bash-5.3 subst.c, `ifs_cmap` (line 162) |
| `read_comsub` buffer | 4096 bytes | bash-5.3 subst.c, `COMSUB_PIPEBUF` (line 6638) |
| `WEXP_` flag bits | 5 (`VARASSIGN`, `BRACEEXP`, `TILDEEXP`, `PARAMEXP`, `PATHEXP`) | bash-5.3 subst.c, lines 12543-12547 |
| Bytes usable as `IFS`, bash 5.3.15 | all of 1..255 except the two probe letters | lab mode `ifs-sweep`, run here 2026-11 |
| Bytes unusable as `IFS`, bash 3.2.57 | 0x01 and 0x7f | lab mode `ifs-sweep`, run here 2026-11 |
| Bytes unusable as `IFS`, dash 0.5.13.5 | 0x80 to 0xff | lab mode `ifs-sweep`, run here 2026-11 |
| Cost of `x=a` (loop body incl. counter) | 7 to 8 us per iteration | measured here, 2026-11, Apple M3 Pro, macOS 27.3, best of 3, n=3000 |
| Cost of `x=$(:)` | bash 5.3.15 1845 us; dash 0.5.13.5 1569 us; macOS bash 3.2.57 1385 us | same measurement |
| Cost of `x=$(/usr/bin/true)` | bash 5.3.15 4771 us; dash 4502 us; bash 3.2.57 2786 us | same measurement |
| Cost of `x=$(</etc/hosts)` | bash 5.3.15 26 us; dash 849 us; bash 3.2.57 765 us | same measurement |

The timing script is a scratch harness (a `while` loop around one expression, `date +%s%N` before and after, best of three runs); it is not part of the lab, absolute numbers move with fork cost and load, and the ratios, not the digits, are the finding: a fork-based substitution costs two to three orders of magnitude more than an in-shell operation, and bash 5.3's file shortcut removes that cost.
A single rerun on the same host on 2026-11-28 (n=1000, wall clock over the whole shell process) gave 6 to 11 us for `x=a`, 763 to 1001 us for `x=$(:)`, and 25 us for `x=$(</etc/hosts)` in bash 5.3.15 against 807 us in bash 3.2.57 and 769 us in dash: the digits moved, the ratios held.

## Portability

| Shell | `set -- {a,b}` | two `"$@"`, no params | `:a::b:` with `IFS=:` | `a:$v` with `IFS=:` | `IFS` bytes that fail |
|---|---|---|---|---|---|
| POSIX sh | implementation-defined (XCU 2.6) | zero fields: XCU 2.5.2 gives zero fields for `"$@"` unless another part of the word expands to a quoted null, and leaves only parts inside the same double quotes unspecified | 4 fields (XCU 2.6.5 algorithm) | 1 field (XCU 2.6.5) | bytes that are not characters: unspecified (XCU 2.5.3, `IFS`) |
| macOS bash 3.2.57 | 2 fields | 0 fields | 4 fields | 2 fields (splits literal `:`) | 0x01, 0x7f |
| bash 5.3.15 | 2 fields | 0 fields | 4 fields | 1 field | none |
| zsh 5.9.2 native | 2 fields (script run with `zsh -f`) | 0 fields | not run: the lab calls `emulate sh` first | not run, same reason | not run, same reason |
| zsh 5.9.2 `--emulate sh` | 1 field (literal) | 0 fields | 5 fields | 1 field | none |
| dash 0.5.13.5 | 1 field (literal) | 1 empty field | 4 fields | 1 field | 0x80 to 0xff |
| dash 0.5.12 (Alpine and Debian images, matrix) | 1 field (literal) | 0 fields | 4 fields | 1 field | none |
| ksh93u+ 2012 (macOS `/bin/ksh`) | 2 fields | 0 fields | 4 fields | 1 field | none |

Facts for shells not run on this host that come from the vault's shell matrix (measured there, not here):

- posh 0.14.1 inherits `IFS` from the environment at startup instead of resetting it, although POSIX says the shell sets `IFS` to space, tab, newline when invoked (XCU 2.5.3).
- Native zsh does not field split unquoted parameter expansions; `zsh --emulate sh` does.
- ksh93u+m 1.0.10 inserts a literal backslash into `"$*"` under a null `IFS` when a positional parameter is empty (fixed upstream, not in 1.0.10).
- `export` and `readonly` are not declaration utilities in posh 0.14.1, so `export x=$v` splits.
- zsh 5.9 on glibc (Debian 13) cannot use any byte of 0x80 or above as `IFS` under `LC_ALL=C`, while the same version on musl (Alpine) and on macOS can use every byte.
- yash 2.58.1 decodes text in the locale it started in and ignores a later `LC_ALL=C` in the script; started in a UTF-8 locale (musl's default when no locale variable is set), a byte of 0x80 or above in a command substitution is an invalid sequence that ends the value, so `$(printf 'a\200c.')` keeps only `a` (lab mode `ctl-sweep`, Alpine image).
- posh 0.14.1 joins `"$@"` and unquoted `$*` into one field with a space when `IFS` is null (after `set -- a b c; IFS=`, a command given `"$@"` receives the single argument `a b c`), and `IFS=:; v=:b; set -- a$v` gives three fields `<a> <> <b>` instead of two (lab modes `at-star` and `ifs-literal`, Debian image, 2026-12).

Utilities: no GNU, BSD, BusyBox, or uutils behavior is involved; the lab uses only `printf`, `sed`, and the shell.

## Worked example

The lab is [lab](../labs/05-word-expansion-in-subst-c/).
`expand-order.sh` takes a mode and prints what the running shell produced; `expand-order.bats` asserts the exact output per shell family.
The probe starts with `LC_ALL=C` and, under zsh, `emulate sh`, so native zsh follows the POSIX splitting rules.

Simplified excerpt of the probe (helper and two modes; the lab file has the others):

```sh
show() {
  printf '%d:' "$#"
  if [ "$#" -gt 0 ]; then
    printf ' <%s>' "$@"
  fi
  printf '\n'
}

case $mode in
  glob)
    cd "$2" || exit 2
    : >a.txt
    : >b.txt
    : >'c d.txt'
    p='*.txt'
    set -- $p
    show "$@"
    set -f
    set -- $p
    show "$@"
    set +f
    set -- "$p"
    show "$@"
    p='c*'
    set -- $p
    show "$@"
    ;;
  ifs-literal)
    IFS=:
    set -- a:b
    show "$@"
    v=b
    set -- a:$v
    show "$@"
    v=:b
    set -- a$v
    show "$@"
    ;;
esac
```

Output captured on this host (bash 5.3.15, 2026-11); the lab asserts the same lines for every family except where the test has an explicit arm:

```text
$ bash expand-order.sh glob "$dir"
3: <a.txt> <b.txt> <c d.txt>
1: <*.txt>
1: <*.txt>
1: <c d.txt>
$ bash expand-order.sh ifs-literal
1: <a:b>
1: <a:b>
2: <a> <b>
$ /bin/bash expand-order.sh ifs-literal      # macOS bash 3.2.57
1: <a:b>
2: <a> <b>
2: <a> <b>
$ bash expand-order.sh ifs-sweep
low: none
high: none
$ dash expand-order.sh ifs-sweep
low: none
high: all
```

What each line proves:

- The first `glob` line shows the unquoted `$p` was expanded, then globbed; the file `c d.txt` is a single argument because glob results are not split again.
- The second and third show `set -f` and quoting both prevent the pattern from reaching the filesystem.
- The `ifs-literal` lines show that `IFS` applies to the value of `$v` and not to the colon written in the word; bash 3.2.57 deviates for `:`, `=`, and `~`, as the source comparison above explains.

The bats run on this host passed all 18 tests under bash 5.3.15, macOS bash 3.2.57, dash 0.5.13.5, zsh 5.9.2, zsh 5.9.2 with `--emulate sh`, and ksh93u+ 2012; the other families were not run here.
A second run of the `brace`, `at-twice`, `ifs-trailing`, `ifs-literal`, `brace-result`, `ifs-sweep`, `ctl-sweep`, `comsub`, and `glob` modes on 2026-11-28 under the same host shells reproduced every line shown above and in the Portability table.

## Pitfalls

> [!warning] Unquoted expansion splits and globs
> Trigger: `rm $file` or `for f in $(ls)` where a name contains a space, a newline, or `*`.
> Symptom: the name becomes several arguments or is replaced by matching filenames; in the lab, `p='*.txt'; set -- $p` yields three arguments, and `c d.txt` survives as one only because it came from the glob and not from splitting.
> Fix: quote every expansion (`"$file"`), loop over a glob (`for f in ./*.txt`) instead of parsing `ls`, and use `set -f` or `IFS=` only inside a small scope when splitting is intended.

> [!warning] Empty variable plus glob deletes the wrong tree
> Trigger: `rm -rf "$STEAMROOT/"*` with `STEAMROOT` empty.
> Symptom: the word becomes `/*`; in the Steam for Linux issue ValveSoftware/steam-for-linux #3671 (opened 2015-01-14; a user reports that moving the Steam directory led to everything owned by their user being deleted) a comment quotes that line of the Steam launcher script as `Line 468`, and a commenter in the thread explains that it evaluates to `rm -rf "/"*` when the variable is empty.
> Fix: `${STEAMROOT:?}` (POSIX.1-2024 XCU 2.6.2, "Indicate Error if Null or Unset") aborts the expansion, and validate the directory before any recursive delete.

> [!warning] Command substitution eats trailing newlines and runs in a subshell
> Trigger: `v=$(cmd)` where the output ends in newlines that matter, or `x=$(y=1; echo hi)` expecting `y` to be set.
> Symptom: the lab prints `2: <1> <a>` (length 1, value `a`) for `$(printf 'a\n\n\n')` and `2: <hi> <0>` for the assignment case, so the newlines are gone and `y` is still 0.
> Fix: append a sentinel (`v=$(cmd; printf x); v=${v%x}`), use a file or `mapfile` for exact bytes, and set variables in the current shell (or use `${ cmd; }` in bash 5.3 only).

> [!warning] Expansion results are never re-evaluated
> Trigger: `cmd='ls "a b"'; $cmd`, or `dir='~/x'; cd $dir`.
> Symptom: the quotes and the tilde stay literal; the lab shows `q='"a b"'; set -- $q` giving `<"a> <b">`, and `t='~'; set -- $t` giving `<~>`.
> Fix: use an array (`cmd=(ls "a b"); "${cmd[@]}"`) or `"$@"` in POSIX sh; use `$HOME/x`; reserve `eval` for text you built yourself and quote what goes into it.

> [!warning] Two adjacent `"$@"` with no arguments in dash
> Trigger: `f() { g "$@""$@"; }` called with no arguments in dash 0.5.13.
> Symptom: dash 0.5.13 passes one empty argument; bash, zsh, ksh93u+, and dash 0.5.12 pass none (lab mode `at-twice`).
> Fix: do not concatenate `"$@"` with itself; build the argument list once, or guard with `[ "$#" -gt 0 ]` before the call.

> [!warning] Literal IFS characters split in bash 3.2
> Trigger: on macOS `/bin/bash` 3.2.57, `IFS=:; v=b; set -- a:$v`.
> Symptom: two fields instead of one, for `:`, `=`, and `~` only, because those arms of `expand_word_internal` lacked the `IFS` quoting.
> Fix: do not change `IFS` globally; set it only for the single command (`IFS=: read -r ...`) or in a subshell, and test scripts that must run on macOS under `/bin/bash`.

> [!warning] Using a marker or high byte as IFS
> Trigger: `IFS=$(printf '\001')` on bash 3.2.57, or any `IFS` byte of 0x80 or above on dash 0.5.13.
> Symptom: no splitting at all (lab mode `ifs-sweep` reports 0x01 and 0x7f for bash 3.2.57 and 0x80 to 0xff for dash 0.5.13.5).
> Fix: use ASCII printable delimiters, and keep NUL-safe splitting in `read -d ''` (bash) or `xargs -0`.

## Security and robustness

- Expansion is the injection surface of every shell script: an unquoted `$x` lets data add arguments (including options such as `-rf`) and pull in filenames; the defenses are quoting, `--` before operands, a `./` prefix for relative pathnames only, and `set -f` when splitting is wanted without globbing.
- `$((x))` evaluates the value of `x` as an expression, and in bash an array subscript inside it runs command substitutions: on bash 5.3.15 and macOS bash 3.2.57, `x='a[$(echo SUBSCRIPT-RAN >&2)0]'; echo $((x))` prints `SUBSCRIPT-RAN` and `0`, while dash rejects the value with `Illegal number`.
  Never feed untrusted text to an arithmetic context in bash; validate with a `case` pattern first.
- `IFS` is part of the trust boundary: POSIX has the shell set it at invocation (XCU 2.5.3), but a shell that inherits it (posh 0.14.1, per the shell matrix) lets the environment change how every unquoted expansion splits; set `IFS` explicitly at the top of a script that must be robust.
- Command substitution drops NUL bytes (with a warning from bash 5.3) and has no size limit: `read_comsub` grows its buffer to the full output, so one `$(cat bigfile)` holds the file in memory, and an expanded argument list is later limited by `ARG_MAX` ([[Program-Startup-argv-envp-and-ARG_MAX]]).
- A failing command substitution does not fail the command around it: `echo $(false)` exits 0; only an assignment-only command takes the status (`x=$(false)`), and `errexit` is not inherited into the subshell unless `inherit_errexit` is set ([[inherit_errexit-and-errtrace]]).
- Never put secrets in an expanded command line: the expanded words become `argv` in the child and are visible in `ps` ([[Secrets-in-argv-env-and-History]]).

## The principal's view

Treat word expansion as a data-formatting layer that was designed for interactive typing and is unsafe as a data model: it has one list type (the argument vector), no NUL, lossy newlines in substitutions, and implicit splitting and globbing on every unquoted use.
The decision is where to stop using it.
Use the shell for composition of processes and for short, quoted, fixed-shape expansions; the moment a script needs to carry a list of arbitrary names, parse structured output, or loop with a fork per item, move the data to arrays (bash), NUL-delimited streams (`find -print0`, `xargs -0`), or a language with real lists.
The cost model matters at scale: on this host a command substitution costs 0.8 to 1.8 ms in the shells measured (across two runs) while an in-shell assignment costs about 10 us or less, so a loop of a million substitutions is a quarter to half an hour of pure fork overhead; prefer parameter expansion, `read`, and bash 5.3's `${ ...; }` or `$(<file)` where the target shell is known.
The trade-off of relying on bash-only features is portability: the fork-free forms, brace expansion, and arrays are absent or different in dash, BusyBox ash, and macOS `/bin/sh`, so a script that ships to unknown systems either pins `#!/usr/bin/env bash` and a minimum version (macOS ships 3.2.57) or sticks to the POSIX subset the lab shows to be uniform.
When the logic needs tests, types, or concurrency, use Python or a compiled language and let the shell exec it.

## Interview questions

> [!question] L5: In what order does the shell expand a word, and which steps can increase the number of fields?
>
> > [!success]- Answer
> > POSIX order: tilde, parameter, command, and arithmetic substitution left to right, then field splitting, then pathname expansion, then quote removal last (POSIX.1-2024 XCU 2.6).
> > Bash adds brace expansion before all of them and process substitution alongside the first group.
> > Only field splitting, pathname expansion, brace expansion, and the special parameters `@` and `*` can turn one word into several or none.
> >
> > Follow-up: Which step decides whether a word is split at all, and where is that in `subst.c`?

> [!question] L5: Predict the output.
>
> ```sh
> IFS=:
> v=':a::b:'
> set -- $v
> printf '<%s>' "$@"
> printf ' %d\n' "$#"
> ```
>
> > [!success]- Answer
> > POSIX, bash, dash, and ksh93u+ print `<><a><><b> 4`.
> > A leading non-whitespace delimiter makes an empty first field, `::` makes an empty middle field, and a trailing delimiter terminates the last field without starting a new one (XCU 2.6.5).
> > zsh in sh emulation prints five fields, a trailing empty one.
> >
> > Follow-up: What changes if `IFS=' :'` and `v=' a : b '`?

> [!question] L5: Why does `v=$(printf 'a\n\n\n'); echo "${#v}"` print 1?
>
> > [!success]- Answer
> > Command substitution removes all trailing newlines from the output (XCU 2.6.3).
> > In bash it happens in `read_comsub`, which strips trailing newlines after reading the pipe to EOF.
> > Interior newlines stay, so `printf 'a\n\nb\n'` leaves four characters.
> >
> > Follow-up: How do you capture output exactly, including trailing newlines?

> [!question] L6: Debug this script.
>
> ```sh
> files=$(ls *.txt)
> for f in $files; do
>   wc -c "$f"
> done
> ```
>
> The directory contains `a.txt` and `c d.txt`, and the loop reports an error for `c` and `d.txt`.
>
> > [!success]- Answer
> > `$(ls ...)` returns one string, and the unquoted `$files` is split on spaces, so `c d.txt` becomes `c` and `d.txt`.
> > The glob `*.txt` already produced correct fields, and the lab's `glob` mode shows `c d.txt` as one argument when the shell does the globbing.
> > Fix: `for f in ./*.txt; do wc -c "$f"; done`, which needs no substitution and no splitting.
> >
> > Follow-up: What if the filenames may contain newlines and come from `find`?

> [!question] L6: What is `"$@"` with no positional parameters, and what does `x"$@"y` give?
>
> > [!success]- Answer
> > `"$@"` alone gives zero fields, even in double quotes (XCU 2.5.2).
> > `x"$@"y` gives one field `xy` because the prefix and suffix join when there are no fields (lab mode `at-star`).
> > With parameters 1 2 3 it gives `x1`, `2`, `3y`.
> > Two adjacent `"$@"` with no parameters give zero fields in bash, zsh, ksh93u+, and dash 0.5.12 but one empty field in dash 0.5.13.
> >
> > Follow-up: How does bash get several words out of a double-quoted string at all?

> [!question] L6: Why is `x=$(<file)` so much faster than `x=$(cat file)` in bash 5.3?
>
> > [!success]- Answer
> > `command_substitute` recognizes a command that is only a redirection from a file, `can_optimize_cat_file` accepts it, and `optimize_cat_file` opens the file and calls `read_comsub` directly: no `pipe`, no `fork`, no `wait`.
> > On this host the loop cost 26 us per iteration in bash 5.3.15 against 765 us in bash 3.2.57 and 849 us in dash, which fork.
> > The bash 5.2 CHANGES entry says forking is suppressed in most uses of `$(<file)`.
> >
> > Follow-up: What does POSIX say about a command substitution that consists solely of redirections?

> [!question] L7: How does bash remember which bytes were quoted when expansion works on plain C strings?
>
> > [!success]- Answer
> > It stores quoted bytes behind an in-band marker `CTLESC` (0x01) and represents a quoted empty string as `CTLNUL` (0x7f); `list_string` and `glob_expand_word_list` honor the markers and `dequote_string` removes them.
> > Data that already contains 0x01 or 0x7f is escaped as it enters (`comsub_shouldquote`), so no byte value is special to the user.
> > The lab's `ctl-sweep` mode passes all 255 byte values through an unquoted expansion with `IFS=` and `set -f` and no shell tested here changes any of them.
> >
> > Follow-up: What breaks if `IFS` contains 0x01, and how does `list_string` cope?

> [!question] L7: Why does `IFS=:; v=b; set -- a:$v` give two fields on macOS `/bin/bash` and one on bash 5.3?
>
> > [!success]- Answer
> > POSIX splits only expansion results, so one field is correct (XCU 2.6.5).
> > Bash enforces that by storing literal `IFS` characters of the word behind a `CTLESC` (the `add_ifs_character` path) when the word is not itself an expansion result.
> > In bash 3.2.57's `expand_word_internal` the `case ':'`, `case '='`, and `case '~'` arms jump straight to `add_character`, so those three characters were never quoted; bash 5.3 routes them through `add_ifs_character`.
> > Measured with the character written literally in the word (`IFS=','; set -- a,$v`, and so on for each character): 3.2.57 gives two fields for `:`, `=`, and `~`, and one for `,`, `/`, and `x`; bash 5.3.15 gives one for all six.
> > (Writing it as `a${c}$v` would not test this, because `${c}` is itself an expansion result and splits in every shell.)
> >
> > Follow-up: How would you write a script that behaves identically on 3.2.57 and 5.3?

> [!question] L7+: Why is a command substitution not the same as `${ cmd; }`, and what must a script author know before adopting the latter?
>
> > [!success]- Answer
> > `$(cmd)` forks: the child gets a copy of the shell, so assignments, `cd`, and `set` inside it vanish, errexit is off unless `inherit_errexit`, and the cost is a pipe, a fork, and a wait.
> > `${ cmd; }` (bash 5.3) runs in the current shell in a pushed variable context with standard output redirected to an anonymous file that is then read back, so assignments persist (`[hi] y=1` on 5.3.15) and nothing forks.
> > The price is portability: it is new in bash 5.3 (CHANGES, `bash-5.3-alpha` section), so older bash and the other shells treat it as a syntax error or a different construct.
> >
> > Follow-up: What does POSIX say a `$(...)` command runs in, and why does that make `${ cmd; }` a non-standard extension?

> [!question] L7+: What can go wrong when a bash service reads untrusted text into `x` and runs `echo $((x))`, and how do you fix it?
>
> > [!success]- Answer
> > Arithmetic evaluation treats the value as an expression, and a subscript such as `a[$(cmd)0]` runs the command substitution: on bash 5.3.15 and 3.2.57 the probe printed `SUBSCRIPT-RAN` and `0`.
> > Fix: validate the value against `[0-9]*` forms with a `case` before arithmetic, or avoid arithmetic on untrusted text.
> > dash rejects the same value (`Illegal number`); macOS ksh93u+ 2012 also runs the substitution (it prints `SUBSCRIPT-RAN` before failing with `a: parameter not set`), while the shell matrix records ksh93u+m 1.0.10 rejecting it ("arithmetic syntax error", hardened 2021-03-04), so this is a bash and old-ksh behavior and not a standard guarantee.
> >
> > Follow-up: Which POSIX sentence guarantees `$((x))` and `$(($x))` agree, and when does the guarantee stop?

## Related

Prerequisites: [[The-Bash-Lexer-and-Here-Documents]]

Next: [[Command-Execution-in-execute_cmd-c]]

See also: [[Expansion-Order]], [[Field-Splitting-and-IFS]], [[Parameter-Expansion]], [[Command-Substitution]], [[Arithmetic-Expansion]], [[Pathname-Expansion]], [[Tilde-Expansion]], [[Quote-Removal]], [[Brace-Expansion]], [[Process-Substitution]], [[Special-Parameters]], [[Bash-POSIX-Mode]], [[Bash-3-2-on-macOS]], [[The-Bash-Parser]], [[The-Fork-Decision-and-Exec-Optimization]], [[Variable-Contexts-and-Exported-Functions]], [[How-to-Write-a-Shell]]

## Further reading

- POSIX.1-2024 XCU 2.6 Word Expansions (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative order, the field-splitting algorithm, and the `@` and `*` rules that every claim here is checked against.
- GNU bash 5.3 release tarball, `subst.c`, `shell.h`, `pathexp.c`, `execute_cmd.c`, `CHANGES` (https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz): the implementation; `expand_word_internal`, `list_string`, `command_substitute`, and `read_comsub` are the functions to read.
- GNU bash 3.2 release tarball, `subst.c` (https://ftpmirror.gnu.org/bash/bash-3.2.tar.gz): the version macOS still ships, for the literal-`IFS` difference.
- Bash reference manual, "Shell Expansions" (in the 5.3 tarball at `doc/bashref.texi`): bash's own statement of the order and of which expansions can change the word count.
- ValveSoftware/steam-for-linux issue 3671 (https://github.com/ValveSoftware/steam-for-linux/issues/3671): a primary record of an empty-variable-plus-glob deletion.
