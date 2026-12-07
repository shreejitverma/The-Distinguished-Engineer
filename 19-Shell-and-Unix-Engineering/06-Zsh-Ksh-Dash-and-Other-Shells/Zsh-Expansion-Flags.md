---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://zsh.sourceforge.io/Doc/Release/Expansion.html"
  - "https://git.code.sf.net/p/zsh/code"
  - "https://git.savannah.gnu.org/cgit/bash.git"
  - "https://nvd.nist.gov/vuln/detail/CVE-2018-7548"
  - "https://nvd.nist.gov/vuln/detail/CVE-2021-45444"
  - "https://nvd.nist.gov/vuln/detail/CVE-2014-10070"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/subst.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/params.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/hist.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/prompt.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.8/Src/prompt.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/init.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/loop.c"
---

# Zsh Expansion Flags

> [!summary] Claim
> Zsh parameter expansion flags evaluate inside the shell process to perform complex string transformation, array sorting, delimiter splitting, and quote sanitization without spawning external subprocesses, governed by a rigid twenty-five-step substitution pipeline in `Src/subst.c` that occupies syntax POSIX.1-2024 leaves unspecified, so no other shell accepts it.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `paramsubst` in `Src/subst.c` detects an opening parenthesis after an expansion brace `${(flags)name}`, parses flag tokens and bracketed arguments, and rewrites strings or arrays in memory across twenty-five deterministic pipeline phases.
- Rule: always include the `(@)` flag when transforming arrays in double quotes (for example `"${(@u)array}"`), or step 5 joins the array into a scalar string before uniqueness and sorting flags can execute at steps 18 and 19.
- Trap: applying the `(e)` flag, or the doubled prompt flag `(%%)` under `PROMPT_SUBST`, to untrusted user input triggers arbitrary command execution via dynamic evaluation (a single `(%)` expands only `%` escapes; measured in zsh 5.9).
- Portability fact: parameter expansion flags are specific to zsh; every other shell family, including bash, dash, ksh93, mksh, yash, posh, and BusyBox ash, rejects them with a bad substitution error, with exit status 1, 2, or 3 depending on the shell (measured in the shell matrix, as of 2026-11).
- When not to use it: never use expansion flags in scripts required to execute across multiple POSIX shell engines, and never use nested flag recursion as a substitute for structured data parsing in Python or Go.

## Mental model

```mermaid
flowchart TD
    Raw["Raw Parameter Value<br/>(Scalar or Array)"] --> S1["Rule 1-4: Subexpression Evaluation<br/>& Name Indirection (P)"]
    S1 --> S5{"Rule 5: Double Quotes<br/>without (@) Flag?"}
    S5 -- "Yes: Joined with $IFS" --> S5Join["Scalar String"]
    S5 -- "No: Elements Preserved" --> S7["Rule 6-9: Subscripts, Modifiers (:h/:t),<br/>Length (#), and Codepoint (#)"]
    S5Join --> S7
    S7 --> S10["Rule 10-11: Forced Joining (j/F)<br/>& String Splitting (s/f/0)"]
    S10 --> S12["Rule 12-16: Case (U/L/C), Prompt (%),<br/>Quoting (q/Q), and Named Dirs (D)"]
    S12 --> S17["Rule 17: Lexical Splitting (z/Z)"]
    S17 --> S18{"Is Value Still an Array?"}
    S18 -- "Yes" --> S19["Rule 18-19: Deduplication (u)<br/>& Sorting (o/O/i/n/a)"]
    S18 -- "No (Joined at Rule 5)" --> S21["Bypassed: No Array to Deduplicate"]
    S19 --> S20["Rule 20-22: RC Expansion (^),<br/>Evaluation (e), & Padding (l/r)"]
    S21 --> S20
    S20 --> Out["Final Expanded Arguments"]
```

The expansion engine begins at rules 1 through 4 by evaluating subexpressions and dereferencing indirect names via `(P)` before inspecting quote context.
At rule 5, if the parameter is an array inside double quotes and lacks the `(@)` flag, the engine immediately flattens all elements into a single scalar string separated by the first character of `$IFS`.
Modifiers, character codes, string splitting, case conversion, and quote escaping run through rules 7 to 17.
When the pipeline reaches uniqueness filtering `(u)` at rule 18 and sorting `(o)` at rule 19, operations execute only if the intermediate value remains an array.
Because rule 5 converted unflagged quoted arrays into scalars, array operations are bypassed entirely, flowing directly into re-evaluation `(e)` and field padding `(l/r)`.

## How it works

Parameter expansion flags are defined in the Zsh manual section `Parameter Expansion Flags` and implemented in the zsh source file `Src/subst.c` within the function `paramsubst()`.
In POSIX.1-2024 XCU 2.6.2, parameter expansion syntax specifies `${parameter}` with optional colon modifiers or pattern strippers such as `${parameter:-word}` and `${parameter%pattern}`.
POSIX specifies that parameter names consist of alphanumeric characters and underscores, or numeric and special parameters like `$1` and `$@`.
An opening parenthesis immediately following an opening brace, as in `${(flags)name}`, is a single-character symbol that is neither a digit nor a special parameter, and XCU 2.6.2 states that the behavior is then unspecified.
The shell matrix's non-zsh shells reject this syntax.
In `badflag.sh`, dash, mksh, posh, yash, and BusyBox ash abort the script when the expansion runs inside `eval`.
Bash in its default mode and ksh93 return control to the script after `eval` fails, as does Apple Bash 3.2.57 invoked as `/bin/sh`.
Starting with Bash 4.4, non-interactive Bash in POSIX mode treats the expansion error as fatal, including Bash 5.3.15 when invoked as `sh`.

```text
$ bash badflag.sh
after status=1
$ sh badflag.sh; echo "$?"
1
$ /bin/sh badflag.sh
after status=1
```

Here `bash` and `sh` on PATH refer to Nix Bash 5.3.15, and `/bin/sh` refers to Apple Bash 3.2.57.

When `paramsubst()` parses `${`, it checks whether the next token is an opening parenthesis `(` or internal token `Inpar`.
If present, the shell enters a flag-parsing loop that processes characters up to the matching closing parenthesis `)`.
Flags that take arguments, such as `(s:sep:)`, `(j:sep:)`, `(l:expr::pad:)`, `(I:expr:)`, and `(Z:opts:)`, invoke helper functions `get_strarg()` and `get_intarg()`.
The function `get_strarg()` checks the opening delimiter character: if it encounters `(`, `[`, `{`, or `<`, it expects the corresponding closing character `)`, `]`, `}`, or `>`; otherwise, it requires the exact same delimiter character to close the argument.
The function `get_intarg()` extracts the string argument, runs parameter substitution on it with `singsub()`, and calls `mathevali()` from `Src/math.c`, meaning numeric arguments to expansion flags can be full arithmetic expressions such as `${(l:2*4::0:)val}` (which pads `val` to `00000val`, measured in zsh 5.9).
It negates a negative result and returns it as a C `int`, although `mathevali()` computes a 64-bit `zlong` (`Src/subst.c` in zsh 5.9).

Zsh organizes the entire parameter expansion process into a documented sequence of twenty-five discrete rules (`zshexpn(1)`, section "Rules", zsh 5.9).
Understanding the exact sequence is essential to avoid subtle behavioral bugs:

1. **Nested substitution**: Inner `${...}` expressions are evaluated from the inside out, single-word expansions are performed, and array or scalar status is established.
2. **Internal parameter flags**: Parameter attributes assigned via `typeset` (such as `-u` for uppercase, `-l` for lowercase, `-L` for left justification, and `-Z` for zero fill) are applied to the parameter value.
3. **Parameter subscripting**: Raw subscripts such as `${var[1,3]}` or subscript flags such as `(k)` and `(v)` are applied directly to the variable.
4. **Parameter name replacement**: At the outermost nesting level, the `(P)` flag treats the value so far as a parameter name and fetches its value.
5. **Double-quoted joining**: If the value is an array, the expansion appears inside double quotes, and neither the `(@)` flag nor the `#` length operator is present, array elements are joined into a single string using the first character of `$IFS` (or the `(j)` delimiter if specified); a single-element array is left unchanged.
6. **Nested subscripting**: Subscripts on nested expressions are evaluated against the current array or scalar value.
7. **Modifiers**: History-style modifiers (`:h`, `:t`, `:r`, `:e`, `:l`, `:u`) and pattern strippers (`#`, `##`, `%`, `%%`, `/`, `//`) are applied.
8. **Character evaluation**: The `(#)` flag evaluates the current words as numeric expressions and replaces them with corresponding character codes.
9. **Length**: The `#` operator evaluates the length of the string or array.
10. **Forced joining**: If the `(j)` flag is present, or if simple word splitting `(s)` is active and joining did not take place at rule 5, array elements are joined into a single string.
11. **Simple word splitting**: The `(s:sep:)` flag, `(f)` newline flag, or `=` (`SH_WORD_SPLIT`) splits the scalar string into an array.
12. **Case modification**: The `(U)` uppercase, `(L)` lowercase, or `(C)` capitalization flags are applied across all words.
13. **Escape sequence replacement**: Escape sequence conversions from `(g:opts:)` run, followed by prompt escape expansions from the `(%)` flag.
14. **Quote application**: Shell quoting from `(q)`, `(q-)`, `(q+)`, `(qq)`, `(qqq)`, `(qqqq)`, and `(b)` or unquoting from `(Q)` is applied.
15. **Directory naming**: Directory path compression via `(D)` replaces home directories with `~name`.
16. **Visibility enhancement**: Control characters are transformed into visible caret or octal representations via `(V)`.
17. **Lexical word splitting**: Shell parsing splitting via `(z)` or `(Z:opts:)` parses the string into words using shell lexical grammar.
18. **Uniqueness**: If the value is an array, duplicate elements are eliminated by the `(u)` flag.
19. **Ordering**: If the value is an array, elements are sorted ascending `(o)` or descending `(O)`, modified by case-insensitivity `(i)`, numeric sorting `(n)`, signed numeric sorting `(-)`, or array index order `(a)`.
20. **RC expansion**: If `RC_EXPAND_PARAM` or `^` is active, array elements expand in cartesian combinations with adjacent text.
21. **Re-evaluation**: The `(e)` flag re-evaluates the resulting string for parameter expansions, command substitutions, and arithmetic expansions.
22. **Padding**: Left padding `(l:expr::str1::str2:)` and right padding `(r:expr::str1::str2:)` pad each word to the specified field width.
23. **Semantic joining**: In contexts requiring a single word, multiple words are joined with the first character of `$IFS`.
24. **Empty argument removal**: Unless double-quoted, zero-length elements are dropped from the resulting argument list.
25. **Nested parameter name replacement**: If `(P)` is present in a nested substitution and rule 4 did not execute, the value is dereferenced as a parameter name.

Expansion flags fall into twelve distinct functional families:

### 1. Case conversion flags

The `(U)` flag converts all characters in each word to uppercase.
The `(L)` flag converts all characters to lowercase.
The `(C)` flag capitalizes words, defining a word as a sequence of alphanumeric characters bounded by non-alphanumerics.
These flags modify strings in place without invoking external utilities like `tr` or `awk`.

### 2. Splitting and joining flags

The `(s:string:)` flag splits a scalar into an array on occurrences of `string`.
Unlike POSIX `$IFS` field splitting (POSIX.1-2024 XCU 2.6.5), where each character in `$IFS` is an individual delimiter, a multi-character string in `(s:string:)` requires the exact sequence to match.
The `(f)` flag is shorthand for `(ps:\n:)`, splitting the input string on newline characters.
The `(0)` flag splits on null bytes (`\0`), ideal for parsing outputs from `find -print0` or `git status -z`.
The `(j:string:)` flag joins an array into a single scalar string, separating each element with `string`.
The `(F)` flag is shorthand for `(pj:\n:)`, joining array elements with newline characters.

### 3. Array preservation and quoting flag

The `(@)` flag forces array elements to remain separate words when evaluated inside double quotes.
Writing `"${(@)array}"` preserves empty array elements and prevents rule 5 from flattening the array into a single scalar.
When combined with splitting flags, such as `"${(@s:,:)str}"`, `(@)` ensures that consecutive delimiters preserve empty fields rather than eliding them.

### 4. Lexical command line splitting flags

The `(z)` flag splits a scalar string into array elements using the zsh lexer (`bufferwords()` in `Src/hist.c`).
Unlike `(s: :)`, which splits on every space character, `(z)` respects shell quoting: single-quoted blocks, double-quoted blocks, and backslash-escaped characters are preserved as single tokens.
The extended `(Z:opts:)` flag accepts tuning options:
- `(Z+c+)` parses and preserves comments as separate array elements.
- `(Z+C+)` strips shell comments entirely.
- `(Z+n+)` treats unquoted newlines as ordinary whitespace instead of converting them into command-terminating semicolons.

### 5. Array sorting and deduplication flags

The `(u)` flag retains only the first occurrence of each unique word in an array; `paramsubst()` calls `zhuniqarray()`, which is defined in `Src/params.c` (zsh 5.9).
The `(o)` flag sorts array elements in ascending lexical order using `strmetasort()` from `Src/sort.c`.
The `(O)` flag sorts array elements in descending lexical order.
Sorting modifiers can be combined with `o` or `O`:
- `(i)` performs case-insensitive sorting.
- `(n)` sorts decimal numbers numerically instead of lexically (`file2` sorts before `file10`).
- `(-)` handles signed decimal integers, recognizing leading minus signs: `(-5 3 -10)` sorts to `-10 -5 3` under `(o-)` but to `-5 -10 3` under `(on)` (measured in zsh 5.9).
- `(a)` sorts by array index order; combined with `O` as `(Oa)`, it reverses an array in place without sorting alphabetically.

### 6. Quoting and unquoting flags

Zsh provides six quoting levels (`(q)`, `(q-)`, `(q+)`, `(qq)`, `(qqq)`, `(qqqq)`), plus the pattern quoting flag `(b)`, the unquoting flag `(Q)`, and the error reporting flag `(X)` (`zshexpn(1)`, "Parameter Expansion Flags"):
- `(q)` escapes shell metacharacters with backslashes and quotes unprintable bytes using `$'\NNN'` notation.
- `(q-)` applies minimal single quoting, wrapping the string in single quotes only if it contains special characters.
- `(q+)` applies extended minimal quoting, rendering unprintable characters with `$'\...'` escape sequences.
- `(qq)` wraps words unconditionally in single quotes `'...'`.
- `(qqq)` wraps words unconditionally in double quotes `"..."`.
- `(qqqq)` wraps words unconditionally in ANSI-C quoting `$'...'`.
- `(b)` quotes with backslashes only characters special to pattern matching (`*`, `?`, `[`, `]`, `^`, `~`, `#`, `(`, `)`), leaving spaces and quotes unescaped for use with glob substitution `${~pat}`.
- `(Q)` strips one layer of quotes from the string, reversing shell quoting.
- `(X)` makes parsing errors from `(Q)`, `(e)`, `(#)`, and the pattern matching forms such as `${name#pattern}` be reported instead of silently ignored.

### 7. String padding and alignment flags

The `(l:expr::str1::str2:)` flag left-pads words to a field width of `expr` characters.
The optional `str1` specifies the repeating fill string (defaulting to space).
The optional `str2` is inserted once immediately to the left of the word before `str1` fills any remaining width.
The `(r:expr::str1::str2:)` flag right-pads words, placing `str2` immediately to the right of the word.
Both flags also truncate a word longer than `expr`: `${(l:3:)${:-abcdef}}` yields `def`, keeping the right end, and `${(r:6::-::>:)${:-ab}}` yields `ab>---` (measured in zsh 5.9).
When combined with the `(m)` flag under `MULTIBYTE` mode, character widths reported by `wcwidth()` are used so full-width Asian characters occupy two units of field width.

### 8. Prompt and escape sequence expansion flags

The `(%)` flag expands prompt escape sequences such as `%n` (username), `%m` (hostname), and `%~` (directory path) via `promptexpand()` in `Src/prompt.c`.
The doubled `(%%)` flag performs full prompt expansion, respecting the `PROMPT_PERCENT`, `PROMPT_SUBST`, and `PROMPT_BANG` shell options (`zshexpn(1)`).
The difference matters for security: with `PROMPT_SUBST` set and `x='$(echo PWNED) %n'`, `${(%)x}` leaves `$(echo PWNED)` literal, while `${(%%)x}` runs the command substitution (measured in zsh 5.9).
The `(g:opts:)` flag interprets print and echo escape sequences: `(g:o:)` enables octal escapes without leading zeros, `(g:c:)` handles control sequences such as `^X`, and `(g:e:)` handles escape sequences like `\M-t`.

### 9. Substring and pattern matching flags

When used with pattern stripping `${var#pat}`, `${var%pat}`, or substitution `${var/orig/repl}`, pattern flags modify match behavior:
- `(S)` enables substring matching, finding matches not anchored to string boundaries; in substitutions, it switches matching from greedy to non-greedy.
- `(I:expr:)` selects the `expr`-th match instead of the first match.
- `(M)` retains the matched portion in the output.
- `(R)` retains the rest (unmatched portion) in the output.
- `(B)` returns the 1-based index where the match begins.
- `(E)` returns the index one character past the end of the match.
- `(N)` returns the character length of the matched portion.
- `(*)` enables `EXTENDED_GLOB` syntax for the pattern of a substitution `${.../...}` or `${...//...}`; for example `${(*)v//(#b)(a)/X}` turns `aab` into `XXb`, which the same expansion without `(*)` leaves unchanged under `zsh -f` (measured in zsh 5.9).

### 10. Indirection and introspection flags

The `(P)` flag treats the value of the parameter as the name of another parameter to dereference.
The `(t)` flag replaces the parameter value with a hyphen-delimited description of its internal type and attributes (for example `scalar-export`, `array-local`, `association`, or `integer-readonly`).

### 11. Unparenthesized expansion flags

Zsh also supports special single-character expansion flags placed outside parentheses:
- `${^array}` turns on `RC_EXPAND_PARAM` for that expansion (a doubled `${^^array}` turns it off), expanding arrays across Cartesian products with adjacent strings (for example `pre-${^array}-post`).
- `${=var}` forces field splitting on `$IFS` even when `SH_WORD_SPLIT` is unset, and even inside double quotes; a doubled `${==var}` turns it off.
- `${~var}` turns on `GLOB_SUBST`, treating the expanded value as an active pattern; a doubled `${~~var}` turns it off.
- `${+var}` evaluates to `1` if the parameter is set, and `0` if unset.

### 12. Association and word-count flags

For an associative array, `(k)` yields the keys and `(v)` the values; `(kv)` interleaves them as key, value pairs (`zshexpn(1)`, "Parameter Expansion Flags").
An association has no stable order, so sort when the order matters: with `typeset -A h; h=(a 1 b 2)`, `"${(@ok)h}"` gives `a b` and `"${(@ov)h}"` gives `1 2` (measured in zsh 5.9).
With the length operator, `(w)` counts words split on `$IFS` instead of counting characters, and `(W)` also counts the empty words between repeated separators: for `s="one two  three"`, `${(w)#s}` is `3` and `${(W)#s}` is `4` (measured in zsh 5.9; the lab test "association flags (k) and (v) and word-count flags (w) and (W) behave as documented" asserts all four values).

## Numbers and limits

| Metric / Boundary | Value | Unit / Behavior | Source / Verification |
|---|---|---|---|
| Pipeline rule count | 25 | Documented substitution steps | `zshexpn(1)` section "Rules", zsh 5.9 (as of 2026-11) |
| Max padding / index width | 2,147,483,647 | C `int` returned by `get_intarg()`; the 64-bit `zlong` from `mathevali()` is narrowed, so `${(l:4294967297:)s}` pads to width 1 | `Src/subst.c` `get_intarg()` in zsh 5.9; measured in zsh 5.9 on arm64 macOS |
| Quoting tiers | 6 | `(q)`, `(q-)`, `(q+)`, `(qq)`, `(qqq)`, `(qqqq)` | `quotetype` counter in `paramsubst()`, `Src/subst.c` (zsh 5.9) |
| Default array index base | 1 | 1-based indexing in native zsh | `Src/params.c` (0-based under `KSH_ARRAYS`) |
| In-process fork count | 0 | Child processes spawned | By construction: `pipeline.sh` calls only builtins (`printf`, `eval`, assignments); the lab does not count forks |
| Recursion limit | Thread stack bound | C stack frames (`RLIMIT_STACK`; `ulimit -s` is 8176 KiB on the arm64 macOS host, 8 MiB is the common Linux default) | Nested `${...}` recurse through `multsub()` and `paramsubst()` in `Src/subst.c` |
| Substring search modes | 2 | Shortest (`#`) vs Longest (`##`) with `(S)` | `zshexpn(1)` `(S)` flag; `SUB_SUBSTR` set in `paramsubst()`, `Src/subst.c` |
| Multi-byte width support | `wcwidth()` | Character glyph cells | `multi_width` counter set by `(m)` in `paramsubst()`, `Src/subst.c` |

## Portability

The table below contrasts parameter expansion capabilities across major shell families.
The zsh rows are proven by the test suite in `labs/06-zsh-expansion-flags/`, which runs every flag test under both native zsh and `zsh --emulate sh`.
The status in the syntax column is the exit status of `sh -c 'x=s; : "${(U)x}"'` for each shell, measured in the shell matrix (macOS host, Debian 13, Alpine 3.22); the other non-zsh cells (`${x^^}`, `${x@Q}`, `printf %q`, `${!name}`, `typeset -n`, `typeset -u`) were measured by hand in the same images (as of 2026-11).
The POSIX row cites XCU 2.6.2.

| Shell / Environment | `${(flags)x}` Syntax | Case Conversion | String Split `(s)` | Lexical Split `(z)` | Array Deduplication | Array Sorting | Shell Quoting | Name Indirection |
|---|---|---|---|---|---|---|---|---|
| POSIX.1-2024 `sh` | Unspecified (XCU 2.6.2) | None (needs `tr`) | `$IFS` only | None | None (needs `sort -u`) | None (needs `sort`) | None | None |
| macOS `/bin/bash` 3.2 | Rejected (status 1) | None (needs `tr`) | `$IFS` only | None | None | None | `printf %q` | `${!name}` |
| Current GNU bash 5.3 | Rejected (status 1) | `${x^^}` / `${x,,}` | `$IFS` only | None | None | None | `${x@Q}` / `printf %q` | `${!name}` / `declare -n` |
| Zsh 5.9 (native) | Full support | `${(U)x}` / `${(L)x}` | `${(s:sep:)x}` | `${(z)x}` | `${(u)arr}` | `${(o)arr}` / `${(on)arr}` | `${(q-)x}` / `${(qq)x}` | `${(P)name}` |
| Zsh (`--emulate sh`) | Full support | `${(U)x}` / `${(L)x}` | `${(s:sep:)x}` | `${(z)x}` | `${(u)arr}` | `${(o)arr}` / `${(on)arr}` | `${(q-)x}` / `${(qq)x}` | `${(P)name}` |
| dash 0.5.12 | Rejected (status 2) | None (needs `tr`) | `$IFS` only | None | None | None | None | None |
| ksh93u+m 1.0.10 | Rejected (status 3) | Typeset attributes | `$IFS` only | None | None | None | `printf %q` | `typeset -n` nameref (`${!name}` yields the name a nameref points to) |
| mksh R59 | Rejected (status 1) | Typeset attributes | `$IFS` only | None | None | None | `${x@Q}` (scalars) | `typeset -n` nameref |
| yash 2.58.1 | Rejected (status 2) | None (needs `tr`) | `$IFS` only | None | None | None | None | None |
| posh 0.14.1 | Rejected (status 1) | None (needs `tr`) | `$IFS` only | None | None | None | None | None |
| BusyBox ash 1.37.0 | Rejected (status 2) | None (needs `tr`) | `$IFS` only | None | None | None | None | None |

## Worked example

The test script in [lab](../labs/06-zsh-expansion-flags/) demonstrates an in-process data processing pipeline that cleans, deduplicates, sorts, zero-pads, and shell-quotes structured input records without executing external utility forks.

```sh
#!/bin/sh
# pipeline.sh: clean, deduplicate, sort, and quote structured records in-process.
# In zsh, parameter expansion flags perform this without forking external utilities.
# In POSIX shells, parameter expansion flags trigger a bad substitution error.
# Usage: pipeline.sh [INPUT_STRING]

default_data="alpha,10,needs quoting
BETA,5,plain
alpha,10,needs quoting
GAMMA,2,wild*card"

# shellcheck disable=SC2034 # raw_data is referenced inside the eval string below
raw_data="${1:-$default_data}"

if [ -n "${ZSH_VERSION-}" ]; then
  # Execute zsh in-process transformation pipeline
  # shellcheck disable=SC2016 # zsh expands these values inside eval
  eval '
    setopt localoptions noksharrays noshwordsplit
    lines=("${(@f)raw_data}")
    typeset -a processed=()
    for line in "${(@)lines}"; do
      fields=("${(@s:,:)line}")
      tag="${(U)fields[1]}"
      id="${(l:4::0:)fields[2]}"
      val="${(q-)fields[3]}"
      processed+=("${id}:${tag}:${val}")
    done
    unique_sorted=("${(@uon)processed}")
    result="${(F)unique_sorted}"
    printf "%s\n" "$result"
  '
else
  printf 'unsupported: %s requires zsh expansion flags\n' "${0##*/}" >&2
  exit 2
fi
```

When executed under `zsh`, `pipeline.sh` executes entirely in memory and prints:

```
0002:GAMMA:'wild*card'
0005:BETA:plain
0010:ALPHA:'needs quoting'
```

When executed under `dash`, `bash`, or any standard POSIX shell, the check branches safely to standard error:

```
unsupported: pipeline.sh requires zsh expansion flags
```

## Pitfalls

> [!warning] Double-quoted array flattening disables uniqueness and sorting
>
> Trigger: Expanding an array inside double quotes with uniqueness or sorting flags but omitting the `(@)` flag, such as `"${(u)array}"` or `"${(o)array}"`.
>
> Symptom: Duplicates are not removed, sorting does not occur, and all elements collapse into a single space-separated string.
>
> Fix: Always provide the `(@)` flag inside double quotes, writing `"${(@u)array}"` and `"${(@o)array}"`.
> In `Src/subst.c`, Rule 5 (double-quoted joining) flattens arrays into a scalar string before Rule 18 (uniqueness) or Rule 19 (sorting) executes.
> Once flattened to a scalar, the engine skips Rules 18 and 19 because the value is no longer an array.

> [!warning] Remote code execution via untrusted `(e)` re-evaluation
>
> Trigger: Applying the `(e)` flag to a variable containing untrusted user input, such as `sanitized="${(e)user_input}"`.
>
> Symptom: If `user_input` contains command substitution sequences such as `$(reboot)` or `` `rm -rf /` ``, the shell evaluates and executes them immediately.
>
> Fix: Never apply the `(e)` flag to external or unverified data; `(e)` is equivalent to `eval` and performs full arithmetic, command, and parameter evaluation.

> [!warning] Prompt expansion code injection under PROMPT_SUBST (CVE-2021-45444)
>
> Trigger: Expanding untrusted strings via the doubled `(%%)` flag when `PROMPT_SUBST` is active (a single `(%)` does not perform `PROMPT_SUBST` expansion), or embedding untrusted command output such as branch names into prompts.
>
> Symptom: In Zsh versions prior to 5.8.1, `parsecolorchar()` in `Src/prompt.c` re-ran `promptexpand()` on the argument of `%F{...}` and `%K{...}` with `PROMPT_SUBST` still on, so an attacker who controlled command output inside the prompt got a second round of expansion and arbitrary code execution ([NVD](https://nvd.nist.gov/vuln/detail/CVE-2021-45444)); since 5.8.1 that function clears `PROMPT_SUBST` and `PROMPT_BANG` around the recursive call (`Src/prompt.c` in zsh 5.8 versus 5.9).
>
> Fix: Upgrade to zsh 5.8.1 or later, disable `PROMPT_SUBST` when formatting untrusted prompt tokens, and either reference untrusted values by name in a single-quoted prompt string (`'${branch}'`, which expands once and is not re-scanned) or quote them with `${(q)var}` before prompt evaluation; both kept `$(echo PWNED)` literal under `(%%)` in zsh 5.9.

> [!warning] Null pointer dereference on empty array indirection (CVE-2018-7548)
>
> Trigger: Combining the `(P)` and `(A)` flags as `${(PA)name}` when the referenced parameter resolves to an empty array.
>
> Symptom: Zsh 5.4.2 and earlier crashed immediately with a segmentation fault due to an unvalidated NULL pointer in `Src/subst.c` ([NVD](https://nvd.nist.gov/vuln/detail/CVE-2018-7548): "in zsh through 5.4.2").
>
> Fix: Upgrade to zsh 5.5 or later, or check that the target array is non-empty before invoking `${(PA)...}`.

> [!warning] Silent elision of empty fields in split arrays
>
> Trigger: Splitting a string containing consecutive delimiters with `"${(s.:.)str}"` without the `(@)` flag.
>
> Symptom: A string such as `one::three` produces a two-element array `(one three)`, silently dropping the empty field between colons (the `zshexpn(1)` `(s)` entry documents this exact example; measured: two elements without `(@)`, three with it, in zsh 5.9).
>
> Fix: Include the `(@)` flag: `"${(@s.:.)str}"` forces retention of zero-length fields between repeated separators.

> [!warning] Unexpected arithmetic evaluation of delimiter width arguments
>
> Trigger: Using an unvalidated variable in field padding or match indexing, such as `${(l:$WIDTH:)str}`.
>
> Symptom: Zsh parses the argument with `get_intarg()`, which runs `mathevali()`; if `WIDTH` contains `2*4` or a variable name, mathematical evaluation executes, and a value above 2,147,483,647 is silently narrowed to a C `int` (`4294967297` becomes width 1, measured in zsh 5.9).
>
> Fix: Ensure integer arguments passed to flags are validated numeric literals or pre-sanitized integers; the same class of bug, arithmetic evaluation of imported integer values, was CVE-2014-10070 in zsh before 5.0.7 ([NVD](https://nvd.nist.gov/vuln/detail/CVE-2014-10070)).

## Security and robustness

Expansion flags alter the security surface of shell scripts by providing both powerful sanitization primitives and dangerous evaluation vectors.

The primary vulnerability vector is dynamic re-evaluation via the `(e)` flag.
The `(e)` flag forces the shell to run `subst_parse_str()` (`Src/subst.c`) on the value in memory.
If an attacker can control any substring passed through `(e)`, they can inject arbitrary command substitutions `$(command)` or arithmetic evaluations `$((1/0))`.
Similarly, the prompt expansion flags `(%)` and `(%%)` expand prompt directives, and the doubled `(%%)` form also performs `PROMPT_SUBST` command substitution when that option is set.
Historically, prompt expansion vectors (such as CVE-2021-45444) allowed attackers who controlled command output inside the prompt, such as git branch names or virtualenv identifiers, to inject command execution through `%F{...}` arguments while `PROMPT_SUBST` was active ([NVD](https://nvd.nist.gov/vuln/detail/CVE-2021-45444)).

Conversely, zsh expansion flags provide the most robust argument sanitization available in any Unix shell when used correctly.
The `(q-)` flag produces minimal single-quoted strings that can be safely embedded into command strings without shell injection.
The `(b)` flag specifically escapes pattern characters (`*`, `?`, `[`, `]`, `^`, `~`, `#`, `(`, `)`) while preserving literal spaces and punctuation, which is required when passing dynamic user strings into glob patterns with `${~var}`.
Using `${(q)var}` or `${(b)var}` eliminates the quoting errors common in POSIX scripts that attempt manual escaping with `sed 's/[&/\]/\\&/g'`.

For memory safety, nested expansions such as `${${(f)$(cat file)}...}` allocate memory on the zsh heap (`zhalloc()` in `Src/mem.c`).
Heap allocations are released by `freeheap()` at the top of each iteration of `loop()` in `Src/init.c`, that is, once the top-level command list has finished, and also on each iteration of the `for`, `select`, `while`, `until`, and `repeat` loops in `Src/loop.c` (zsh 5.9).
Inside one long-running function or compound command that is not such a loop, the heap only grows.
However, processing multi-gigabyte log files with `${(f)...}` will exhaust available process memory, as zsh attempts to buffer the entire file and its parsed array representation in RAM simultaneously.
Streaming tools like `awk` or `sed` remain mandatory for large data volumes.

## The principal's view

Staff-plus engineers establish clear architectural guardrails for shell features that diverge from POSIX.
Zsh expansion flags represent an extreme point on the power-versus-portability frontier.

From an engineering perspective, expansion flags solve the most severe performance bottleneck in shell automation: process fork overhead.
In a loop of 10,000 iterations, extracting substrings, lowercasing fields, and deduplicating records using POSIX shell and external utilities (`cut`, `tr`, `sort`, `uniq`) requires spawning tens of thousands of child processes.
Measured from zsh 5.9, one fork and exec of `true` costs about 0.25 milliseconds in a Debian 13 container and about 2.4 milliseconds on an arm64 macOS host (as of 2026-11), so a 10,000-item POSIX loop that spawns three utilities per item spends roughly 7 to 70 seconds on process creation alone.
In contrast, a zsh loop that splits, uppercases, and zero-pads 10,000 records, then deduplicates and sorts them with `(@uo)`, ran entirely in memory within the shell process in about 75 milliseconds on the same macOS host.
The win is per-record fork elimination, not bulk throughput: on 50,000 lines, `${(@uon)${(@f)"$(<file)"}}` took about 154 milliseconds where one external `sort -u -n` took about 12 milliseconds (same host).

The architectural trade-off is zero portability.
Code using `${(flags)name}` cannot run under `/bin/sh`, bash, dash, or Alpine BusyBox.
Therefore, the engineering standard must be:
1. **Interactive and host-pinned tooling**: Zsh expansion flags are first-class choices for macOS terminal tooling, Zsh Line Editor (ZLE) widgets, completion functions, and private automation repositories where `#!/bin/zsh` is explicitly pinned and guaranteed.
2. **Infrastructure and CI/CD scripts**: Strictly ban expansion flags in deployment pipelines, Docker container entrypoints, and cross-platform installation scripts.
Any script intended for `/bin/sh` must adhere to POSIX.1-2024.
3. **Complexity ceiling**: If a zsh script requires more than two levels of nested expansion flags (for example `${${(@u)${(@f)$(<file)}}%:*}`), refactor the component into Go or Python.
Deeply nested expansion flags are write-only code that imposes severe maintenance overhead on team members.

## Interview questions

> [!question] L5: What does the syntax `${(U)var}` accomplish, and what occurs if it is executed under standard `/bin/sh` on Ubuntu or Alpine?
>
> > [!success]- Answer
> > The `${(U)var}` syntax is a Zsh parameter expansion flag that converts the contents of `var` to uppercase entirely in memory within the shell process.
> > Under standard `/bin/sh` (which is dash on Ubuntu and BusyBox ash on Alpine), a parenthesis immediately following an opening expansion brace is a single-character symbol that is neither a digit nor a special parameter, which POSIX.1-2024 XCU 2.6.2 leaves unspecified, so neither shell implements it.
> > Both shells report `bad substitution` and the non-interactive shell exits with status 2, even when the expansion runs inside `eval` (measured in the shell matrix).
> >
> > Follow-up: How would you achieve identical in-process uppercase conversion in GNU bash 4.0 or later without spawning an external `tr` subprocess?

> [!question] L5: Predict the output: What does the following script print, and why?
> ```zsh
> arr=(apple banana apple cherry)
> printf '<%s> ' "${(u)arr}"
> printf '<%s> ' "${(@u)arr}"
> ```
>
> > [!success]- Answer
> > The script prints `<apple banana apple cherry> <apple> <banana> <cherry> ` (measured in zsh 5.9; the lab asserts the same ordering with a shorter array).
> > In the first expansion `"${(u)arr}"`, double quotes without the `(@)` flag invoke Rule 5 of the Zsh substitution pipeline, which immediately joins the array elements with the first character of `$IFS` into a single scalar string.
> > When Rule 18 (uniqueness) runs later in the pipeline, it operates only on arrays and skips scalars, leaving the duplicate `apple` intact.
> > In the second expansion `"${(@u)arr}"`, the `(@)` flag prevents Rule 5 from flattening the array, allowing Rule 18 to remove duplicates and output three distinct arguments.
> >
> > Follow-up: What happens if the expansion is unquoted as `${(u)arr}`?

> [!question] L6: Debug a script where `items=("${(s.:.)CONFIG_PATH}")` splits `CONFIG_PATH="dir1::dir2"` but silently drops the empty directory entry between the adjacent colons.
>
> > [!success]- Answer
> > Change the expansion to `items=("${(@s.:.)CONFIG_PATH}")`.
> > In `Src/subst.c`, arrays generated by splitting a scalar string receive an internal type marker `isarr = 2` (assigned as `isarr = nojoin ? 1 : 2` in `paramsubst()`, zsh 5.9).
> > For historical compatibility, Zsh explicitly disables the retention of empty elements inside double quotes for split arrays unless the `(@)` flag is present; the source comment next to `isarr` calls this "quite the wrong thing to do, but it looks like code may be relying on it".
> > Supplying the `(@)` flag overrides this heuristic and forces the shell to retain zero-length empty fields between adjacent delimiters.
> >
> > Follow-up: How does `(s:string:)` differ from POSIX `$IFS` field splitting when the delimiter consists of multiple characters like `::`?

> [!question] L6: Why is the pattern quoting flag `(b)` mandatory instead of `(q)` when preparing variables for glob pattern matching with `${~pattern}`?
>
> > [!success]- Answer
> > The `(q)` flag escapes all shell metacharacters with backslashes, including whitespace, while `(q-)` applies minimal single-quoting to strings containing special characters.
> > The `(b)` flag escapes only characters special to pattern matching (`*`, `?`, `[`, `]`, `^`, `~`, `#`, `(`, `)`), leaving spaces, tabs, and standard quotes unescaped.
> > When a variable is expanded with `${~pattern}` (forcing glob substitution), quotes or backslashes on non-pattern characters are not stripped by globbing.
> > If a filename contains spaces and was quoted with `(q)`, the backslashed space `\ ` will fail to match a literal space in the target file, whereas `(b)` leaves the space unescaped and only neutralizes wildcards.
> >
> > Follow-up: How do `(qq)` and `(qqqq)` differ in their quoting strategy?

> [!question] L6: How does the lexical splitting flag `(z)` differ from standard delimiter splitting `(s: :)`, and how can it be paired with `(Q)` to implement a command parser?
>
> > [!success]- Answer
> > The delimiter splitting flag `(s: :)` blindly cuts strings at every space character, splitting a quoted argument like `'hello world'` into two separate tokens `'hello` and `world'`.
> > The `(z)` flag passes the string through Zsh's lexical analyzer (`bufferwords()`), recognizing quotes, backslashes, and subshell boundaries so that `'hello world'` remains a single token.
> > Combining `(z)` with `(Q)` in nested expansion `${(Q)${(@z)cmd}}` first parses the string into quote-aware shell tokens, and then removes the enclosing quotes, producing exact argument arrays suitable for command dispatch.
> >
> > Follow-up: What option to `(Z:opts:)` allows comments to be stripped during lexical parsing?

> [!question] L7: Analyze the latency, memory footprint, and operating system interaction of transforming 50,000 records in Zsh via `${(uonf)"$(<file)"}` versus a POSIX pipeline `cat file | sort -u -n`.
>
> > [!success]- Answer
> > The POSIX pipeline requires creating one pipe (two file descriptors), a `fork()` and `execve()` for each of the two processes (`cat`, `sort`), and streaming data across the kernel pipe buffer (64 KiB on Linux, growing from 16 KiB to 64 KiB on macOS, measured in the shell matrix).
> > The `sort` utility buffers records, potentially spilling to temporary files in `/tmp` if memory limits are exceeded, and context switches between processes.
> > In Zsh, `${(uonf)"$(<file)"}` slurps the file into memory via heap allocation (`zshexpn(1)` calls `$(<file)` the faster form of `$(cat file)`; `getoutput()` in `Src/exec.c` recognizes it via `simple_redir_name()`, opens the file in the shell itself without a `fork()`, and `readoutput()` reads it with `read()` calls of 64 bytes into a heap buffer that doubles in size, zsh 5.9), splits lines with `(f)` into pointers, deduplicates with `zhuniqarray()`, and sorts in place with `strmetasort()` without context switches or IPC overhead.
> > Zsh avoids the process and IPC costs but not the per-element work: measured on an arm64 macOS host with zsh 5.9, `${(@uon)${(@f)"$(<file)"}}` on 50,000 lines took about 154 milliseconds against about 12 milliseconds for `sort -u -n file` (as of 2026-11), and zsh requires process virtual memory proportional to the entire file size, whereas the pipe stream operates in bounded memory buffers.
> >
> > Follow-up: What happens to shell memory if the input file size exceeds physical RAM?

> [!question] L7: Explain the root cause of CVE-2021-45444 and describe how parameter expansion flags interact with prompt evaluation vulnerabilities.
>
> > [!success]- Answer
> > CVE-2021-45444 arose in Zsh prior to 5.8.1 within `Src/prompt.c` (`parsecolorchar()`), where prompt color expansions like `%F{...}` recursively triggered prompt expansion on their arguments.
> > When `PROMPT_SUBST` was enabled, untrusted external text (such as a git branch or username) rendered in the prompt was evaluated a second time, executing embedded command substitutions `$(...)`.
> > The 5.8.1 fix clears `PROMPT_SUBST` and `PROMPT_BANG` around the recursive `promptexpand()` call in `parsecolorchar()` (`Src/prompt.c` in zsh 5.8 versus 5.9).
> > Parameter expansion flags expose the same expansion engine: a single `(%)` expands only `%` escapes, but applying `(%%)` to an untrusted string under `PROMPT_SUBST` evaluates all prompt sequences and command substitutions dynamically (measured in zsh 5.9).
> > Secure prompt authoring requires using `${(q)var}`, referencing untrusted values by name in a single-quoted prompt, or disabling `PROMPT_SUBST` to prevent attacker-controlled strings from entering the recursive evaluation stage.
> >
> > Follow-up: How does the `(e)` flag differ from `(%)` in its parsing pathway?

> [!question] L7+: Design a verification strategy and blast-radius containment architecture for an enterprise Zsh deployment engine utilizing expansion flags to prevent developer workstation failures from option leakage.
>
> > [!success]- Answer
> > First, pin the interpreter shebang strictly to `#!/usr/bin/env zsh` with `setopt NO_UNSET` and `emulate -L zsh` at the entry point of every script and function to guarantee native Zsh semantics regardless of user dotfiles or caller emulation.
> > Second, establish a CI test matrix using Bats that tests against clean environment flags (`zsh -f`) to ensure options like `KSH_ARRAYS`, `SH_WORD_SPLIT`, or custom `$IFS` do not silently alter rule 5 array flattening.
> > Third, create linting rules that flag any occurrence of `(e)` or `(%)` on variables not originating from trusted configuration constants to prevent command injection.
> > Finally, enforce architectural boundaries: scripts crossing network or container boundaries into Alpine or Debian runners must compile down to pure POSIX.1-2024 or be packaged as standalone Go binaries.
> >
> > Follow-up: How does `emulate -L zsh` protect local functions from parent option leakage?

## Related

Prerequisites: [[Zsh-versus-POSIX]]

Next: [[Zsh-Glob-Qualifiers]]

See also: [[Bash-Parameter-Transformations]], [[Field-Splitting-and-IFS]], [[Zsh-Emulation-Modes]]

## Further reading

- [Zsh Manual: Parameter Expansion](https://zsh.sourceforge.io/Doc/Release/Expansion.html) - Authoritative documentation on expansion flags and the twenty-five substitution rules.
- [POSIX.1-2024 XCU 2.6: Word Expansions](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html) - Standard specification for portable parameter expansion and field splitting.
- [Zsh Source Code: Src/subst.c](https://git.code.sf.net/p/zsh/code) - Primary implementation of `paramsubst()`, flag parsing, and the 25-step substitution pipeline.
- [CVE-2021-45444 Record](https://nvd.nist.gov/vuln/detail/CVE-2021-45444) - Vulnerability analysis of recursive prompt evaluation code execution in Zsh.
- [CVE-2018-7548 Record](https://nvd.nist.gov/vuln/detail/CVE-2018-7548) - Analysis of the NULL pointer dereference flaw in `subst.c` with `${(PA)...}`.
