---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://github.com/mvdan/sh"
  - "https://github.com/mvdan/sh/blob/v3.14.1/cmd/shfmt/main.go"
  - "https://github.com/mvdan/sh/blob/v3.14.1/cmd/shfmt/shfmt.1.scd"
  - "https://github.com/mvdan/sh/blob/v3.14.1/syntax/lexer.go"
  - "https://github.com/mvdan/sh/blob/v3.14.1/syntax/parser.go"
  - "https://github.com/mvdan/sh/blob/v3.14.1/syntax/simplify.go"
  - "https://github.com/mvdan/sh/blob/v3.14.1/syntax/printer.go"
  - "https://github.com/mvdan/sh/blob/v3.14.1/syntax/nodes.go"
  - "https://github.com/mvdan/sh/blob/v3.14.1/fileutil/file.go"
  - "https://github.com/mvdan/sh/blob/v3.14.1/CHANGELOG.md"
  - "https://github.com/mvdan/sh/issues/843"
  - "https://github.com/google/renameio/blob/v2.0.2/tempfile.go"
  - "https://github.com/google/renameio/tree/v2.0.2/maybe"
  - "https://editorconfig.org/"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://zsh.sourceforge.io/Doc/Release/Expansion.html#g_t_0060_003d_0027-expansion"
  - "https://repo.or.cz/dash.git/commit/776424a8f9158bfe9f53aa55f931af9f73437caf"
  - "https://github.com/mvdan/sh/blob/master/cmd/shfmt/main.go"
  - "https://github.com/mvdan/sh/blob/master/syntax/parser.go"
  - "https://github.com/google/renameio/blob/v2.0.2/maybe/maybe_windows.go"
  - "https://api.github.com/repos/mvdan/sh/releases/latest"
---

# shfmt

> [!summary] Claim
> shfmt is a deterministic formatter built on a Go parser that turns shell source into a syntax tree, prints it in one canonical layout, and statically rejects constructs outside a chosen dialect, so style converges across a repository without a shell ever executing the code.

Part of [Testing and Static Analysis](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: shfmt lexes and parses shell into a typed syntax tree (`mvdan.cc/sh/v3`), optionally simplifies it (`-s`), and prints it from the tree, so output depends on the tree and the printer options and not on the original whitespace.
- Rule: keep layout policy in one root `.editorconfig` (keys `indent_style`, `indent_size`, `switch_case_indent`, `binary_next_line`, `space_redirects`, `shell_variant`) and gate CI with `shfmt -d .`, which exits 1 and prints a diff when any file differs.
- Trap: any parser or printer flag on the command line (`-i`, `-ci`, `-p`, `-ln`, `-s`, `-bn`, `-sr`, `-kp`, `-fn`, `-mn`) switches EditorConfig off for the whole run, so `shfmt -i 2 -d .` silently stops honoring `indent_size`, `shell_variant`, and every other layout key.
- Portability fact: `shfmt -p` rejects arrays, here-strings, the `function` keyword, `&>`, `|&`, C-style `for`, and `${a//b/c}`, but it accepts `[[ ... ]]` (it parses `[[` as an ordinary command word), and a `.sh` file with no shebang is parsed as bash, so shfmt alone is not a POSIX conformance check (measured with shfmt 3.14.1, as of 2026-11).
  shfmt 3.15.0 (released 2026-12-01) rejects `[[`, `select`, and the `function` keyword by name under `-p` (changelog entry #1092), but `[ a == a ]` and `$'a\tb'` still pass, so the conclusion holds (measured 2026-12-04).
- When not to use it: shfmt fails on files that are not valid shell (for example a `${{ ... }}` template placeholder) and it is not a linter; it finds no quoting, scope, or logic bugs, which is ShellCheck's job.

## Mental model

```mermaid
flowchart TD
  Src["Shell source<br/>(file or stdin)"] --> Dial["Dialect choice<br/>(-ln / -p, shell_variant,<br/>extension, shebang, else bash)"]
  Dial --> Lex["Lexer + parser<br/>(syntax/lexer.go, parser.go)<br/>UTF-8 only, errors carry line:col"]
  Lex --> Tree["Syntax tree<br/>(syntax/nodes.go: File, Stmt,<br/>Word, Redirect, CmdSubst)"]
  Tree --> Simp{"-s or simplify=true?"}
  Simp -- yes --> Simplify["syntax.Simplify<br/>(syntax/simplify.go)"]
  Simp -- no --> Print["Printer<br/>(syntax/printer.go)"]
  Simplify --> Print
  EC[".editorconfig<br/>(only when no parser or<br/>printer flag was given)"] -. printer options .-> Print
  Print --> Out{"Mode"}
  Out -- "default" --> Stdout["Formatted text on stdout"]
  Out -- "-d" --> Diff["Unified diff on stdout<br/>exit 1 if different"]
  Out -- "-l" --> List["Names of differing files<br/>exit 1 if any"]
  Out -- "-w" --> Write["Temp file + rename(2)<br/>over the original"]
```

Source enters the dialect step first: the dialect decides which constructs the parser accepts, and the parser is the only gate on validity, because shfmt never runs anything.
The tree is the single source of truth: comments, here-document bodies, and positions are attached to nodes, and the printer re-emits every layout choice (indentation, spacing, line breaks) from the printer options.
The dotted arrow is the EditorConfig link: it feeds printer options (and the dialect) only when the command line carries no parser or printer flag, which is the trap in the TL;DR.
The four exits differ in side effects: stdout is pure, `-d` and `-l` are read-only gates that signal through the exit status, and `-w` is the only mode that touches the filesystem.

## How it works

### 1. Parsing into a syntax tree

shfmt is the command in `cmd/shfmt` of Daniel Marti's `mvdan.cc/sh/v3` Go module; this note is written against v3.14.1, released 2026-09-06 (`gh api repos/mvdan/sh/releases/latest` reports `published_at` 2026-09-06 and the 3.14.1 changelog heading agrees, as of 2026-11-29).
The `syntax` package has three pieces that matter here:

1. `syntax/lexer.go` decodes the input as UTF-8 and tracks position.
   A byte that is not valid UTF-8 is a lexer error: `printf 'echo \377\n' | shfmt` prints `<standard input>:1:6: invalid UTF-8 encoding` and exits 1 (lexer.go:144; lab test "rejects bytes that are not valid UTF-8").
   `bash -n` accepts the same input with status 0 (measured, macOS bash 3.2.57), and the shfmt manual says its checker "requires valid UTF-8" for exactly this reason.
   The lexer also folds `\r\n` and `\\\r\n` into `\n` and `\\\n` (lexer.go:92-107) and silently drops NUL bytes (`\x00`) while still advancing the column counter to match Bash (`lexer.go:87-90`).
2. `syntax/parser.go` is a hand-written recursive-descent parser with precedence climbing for arithmetic and test expressions.
   It builds `*syntax.File`, a list of `*syntax.Stmt`, and it is a real parser, not a tokenizer plus regexes: a here-document body, a nested `$( ... )`, and a `case` pattern are all nodes with positions.
   `shfmt --to-json` dumps that typed syntax tree as JSON from standard input, and `shfmt --from-json` reads a JSON tree back from standard input and formats it (`syntax/typedjson`, `main.go:257-264`, `528-555`).
3. `syntax/printer.go` walks the tree and writes text; it owns every whitespace decision.

Every node reports `Pos()` and `End()`.
A `syntax.Pos` packs offset, line, and column into two `uint32` fields: the line takes the upper 18 bits of `lineCol` (`lineMax` = 262,143) and the column the lower 14 bits (`colMax` = 16,383), with the byte offset capped at `math.MaxUint32 - 11` (`syntax/nodes.go:81-90`).
Past those limits a line or column is stored as 0 and printed as `?`: a single 30,000-column line reports `nest.sh:1:?: reached EOF ...` in a diagnostic (measured, shfmt 3.14.1).
Neither limit stops formatting; they only blur error locations on pathological files.

> [!note] Recursion depth
> The main branch of `mvdan/sh` (fetched 2026-11-21) has `const maxNesting = 10_000` and a `nesting is deeper than 10000 levels` error, but the v3.14.1 tag does not contain `maxNesting` or that message.
> Measured with the 3.14.1 binary: 20,000 nested subshells, command substitutions, arithmetic groupings, brace groups, and `if` statements all format without error.
> A depth limit therefore protects only builds from main until the next release; do not rely on it for hostile input (as of 2026-11).

### 2. Dialects and static validation

`syntax.LangVariant` has five values in v3.14.1 (`syntax/parser.go`): `LangBash`, `LangPOSIX`, `LangMirBSDKorn`, `LangBats`, and `LangZsh` (zsh support arrived in 3.13.0 and was extended in 3.14.0 with `${=name}`, `${~name}`, `${^name}`, and the `;|` case terminator, per the changelog).
The flags and the EditorConfig key accept `bash`, `posix` (also `sh` and `dash`), `mksh`, `bats`, `zsh`, and `auto` (`LangVariant.Set`).

The dialect is chosen in this order:

1. An explicit `-ln=NAME` or `-p`.
2. The EditorConfig key `shell_variant` (only when no parser or printer flag was given).
3. With `auto`, the extension or file name: `.bash`, `.mksh`, `.bats`, `.zsh` select that dialect; the dotfiles `.bashrc`, `.bash_profile`, `.bash_logout` select bash and `.zshrc`, `.zshenv`, `.zprofile`, `.zlogin`, `.zlogout` select zsh (`langFromFilename`).
4. Otherwise the shebang, read with `^#![ \t]*/(usr/)?bin/(env[ \t]+)?(sh|dash|bash|mksh|bats|zsh)(\s|$)` from the first 32 bytes (`fileutil.Shebang`, `formatPath`).
   Because that regular expression only accepts `/bin/` or `/usr/bin/`, an optional `env` without flags, and those six shell names, a shebang such as `#!/bin/ash`, `#!/usr/bin/env -S bash`, or `#!/opt/homebrew/bin/bash` returns an empty dialect string (`fileutil/file.go:15`; measured).
5. Otherwise bash.

> [!warning] A `.sh` file without a shebang is bash, not POSIX
> The shfmt manual says the extension `.sh` "implies posix, but may be overridden by a valid shell shebang".
> The v3.14.1 code does not do that: `langFromFilename` returns `auto` for `.sh`, the shebang lookup then finds nothing, and `formatPath` falls back to bash.
> Measured with 3.14.1: a file `ns.sh` containing only `a=(1 2)` formats cleanly, while the same content behind `#!/bin/sh` fails with `arrays are a bash/mksh/zsh feature; tried parsing as posix`.
> Not found in the changelog as of 2026-11, so treat it as a documentation-versus-code mismatch: a validation gate must pass `-p` (or `shell_variant = posix`) explicitly, and a shebang is not optional for a script that must stay POSIX.

Under `-p` the parser rejects a construct with a position and a reason (`checkLang` in `parser.go`), or lexes it under POSIX rules (`regToken` in `lexer.go`).
Measured with 3.14.1: the arrays, here-string, `function`, C-style `for`, `[[`, and `$'it\'s'` rows are lab tests 4 to 9, and the `&>`, `${a//b/c}`, `|&`, `((`, and `$'a\nb'` rows are direct runs of the binary (2026-11-29):

| Input under `-p` | Result |
| :--- | :--- |
| `a=(1 2)` | `1:3: arrays are a bash/mksh/zsh feature; tried parsing as posix` |
| `echo <<< x` | `1:6: herestrings are a bash/mksh/zsh feature; tried parsing as posix` |
| `function f { :; }` | `1:12: the "function" builtin is a bash feature; tried parsing as posix` |
| `ls &> f` | ``1:4: `&>` redirects are a bash/mksh/zsh feature; tried parsing as posix`` |
| `for ((i=0; i<3; i++)); do :; done` | `1:5: c-style fors are a bash/zsh feature; tried parsing as posix` |
| `x=${a//b/c}` | `1:6: search and replace is a bash/mksh/zsh feature; tried parsing as posix` |
| `echo a \|& echo b` | ``1:8: `\|` must be followed by a statement`` (`\|&` is lexed as `\|` then `&` under `-p`, `lexer.go:531`) |
| `[[ $a == b && -n $c ]]` | accepted and printed back unchanged |
| `(( 1 + 2 ))` | accepted and printed as `( (1 + 2) )`, two nested subshells, which is how a POSIX shell reads it |
| `echo $'a\nb'` | accepted and printed back unchanged (lexed as literal `$` plus `'a\nb'`, `lexer.go:541`) |
| `echo $'it\'s'` | ``1:13: reached EOF without closing quote `'` `` (accepted under `-ln=bash`) |

The v3.14.1 manual's own example still prints `1:5: arrays are a bash feature` for `foo=(1 2)`.
The 3.14.1 binary prints `1:5: arrays are a bash/mksh/zsh feature; tried parsing as posix` (measured).
The column in that example is right; the reason text in the manual is stale, same class of documentation mismatch as the `.sh` rule above.
Notice why `function f { :; }` reports column `1:12` and calls `"function"` a `bash` feature even though `mksh` and `zsh` also support the `function` keyword: `gotStmtPipe` (`syntax/parser.go:2237-2240`) recognizes `function` as a reserved word only in `langBashLike | LangMirBSDKorn | LangZsh`, so under `LangPOSIX` it parses `function f` as a simple command (`*syntax.CallExpr`) and only fails when `callExpr` hits `{` at column 12 and triggers a special heuristic (`p.checkLang(p.pos, langBashLike, 'the "function" builtin')`, `syntax/parser.go:2921-2923`; with `function f() { :; }`, `callExpr` hits `(` at `1:11` and `unexpectedInCallExpr` emits the same `langBashLike` check at `parser.go:2894-2896`, worded with backticks through `%#q`: ``1:11: the `function` builtin is a bash feature; tried parsing as posix``, measured with 3.14.1).

The `[[` and `$'...'` rows are the two that surprise people.
POSIX has no `[[`, so a POSIX shell looks for a command named `[[` (dash: `[[: not found`, status 127, measured).
shfmt models that faithfully: `[[`, `$a`, `==`, `b`, `&&`, `-n`, `$c`, `]]` all parse as ordinary words and an and-list, so nothing is wrong at the grammar level and nothing is reported.
Detecting `[[` in a script meant for `/bin/sh` is a ShellCheck job (see [[ShellCheck-Warning-Families]]).

> [!note] Changed in shfmt 3.15.0
> The 3.15.0 changelog (released 2026-12-01) lists "Reject `[[`, `select`, and `function` with `LangPOSIX`" (#1092).
> Measured with the 3.15.0 binary on 2026-12-04: `[[ $a == b && -n $c ]]` fails with ``1:1: `[[ ]]` tests are a bash/mksh/zsh feature; tried parsing as posix``, `function f { :; }` fails with ``1:1: `function` declarations are a bash/mksh/zsh feature; tried parsing as posix``, and `select x in a b; do :; done` fails with ``1:1: `select` loops are a bash/mksh/zsh feature; tried parsing as posix`` (3.14.1 reports ``1:18: `do` can only be used in a loop`` for that line).
> Lab tests 6 and 8 read `shfmt --version` and assert each version's actual output.

For `$'...'`, POSIX.1-2024 XCU 2.2.4 added dollar-single-quotes, but `LangPOSIX` in shfmt v3.14.1 still cites POSIX.1-2017 (`syntax/parser.go:47`) and `regToken('$')` only emits `dollSglQuote` for `langBashLike | LangMirBSDKorn | LangZsh` (`syntax/lexer.go:541`).
Under `-p`, `$` before `'` is emitted as a `dollar` token that `wordPart` turns into a literal `$` (`*syntax.Lit`), followed by an ordinary single-quoted string (`*syntax.SglQuoted` with `Dollar: false`, `syntax/parser.go:1269-1305`).
When the string has no escaped single quote (`echo $'a\nb'`), the two adjacent word parts are valid syntax and print back as `echo $'a\nb'`; when it has `\'` (`echo $'it\'s'`), the ordinary single-quoted string closes at the second `'` and fails on the third `'` (lab test 9).
`echo a |& echo b` shows the other dialect split: `-p` lexes `|&` as `|` followed by `&` and fails with `` `|` must be followed by a statement ``, `-ln=bash` and `-ln=zsh` parse it as a pipe of stdout and stderr (`BinaryCmd`), and `-ln=mksh` parses `|&` as a postfix coprocess terminator (`Stmt.Coprocess = true`, `parser.go:2164`, `2341`), printing `echo a |&` and `echo b` on separate lines (measured).

The shfmt manual presents `shfmt` as a replacement for `bash -n` ("more exhaustive, as it parses all syntax statically and requires valid UTF-8").
Be precise about what that buys.
`bash -n` also parses the whole file without running it, including branches that never execute (`if false; then echo ( ; fi` fails under `bash -n`, status 2, measured), so the real differences are that shfmt needs no particular shell installed, it can target a dialect other than the running bash (`bash --posix -n` accepts `foo=(1 2)`, per the shfmt manual), and it rejects invalid UTF-8.

### 3. Printing: layout rules that preserve meaning

The printer is a state machine over the tree (`syntax/printer.go`).
Its state includes `wroteSemi`, `wantNewline`, and `mustNewline`; `mustNewline` marks places where a newline is required to keep the program valid, so the optional line-break logic cannot undo it.

Default layout (all printer options off): tab indentation, no space after a redirect operator, `then` and `do` on the same line as `if` and `for`, binary operators (`&&`, `||`, `|`) ending a line, and `case` patterns at the same indent as `case`.
The options are `-i N` (spaces), `-bn` (operators start the next line), `-ci` (indent `case` patterns), `-sr` (space after a redirect operator, except `>&`, `<&`, `>(`, and `<(`, so `cat<input.txt>&2` becomes `cat < input.txt >&2`; the redirect loop in `printer.go:1138` and `1182` checks `r.Op != DplIn && r.Op != DplOut`, while `>(` and `<(` are parsed as `*syntax.ProcSubst` word parts rather than `*syntax.Redirect` nodes, `printer.go:45-46`, `727-735`), `-kp` (keep column padding, deprecated), `-fn` (function brace on its own line), and `-mn` (minify, implies `-s`).
EditorConfig spellings are `indent_style`, `indent_size` (when `indent_style = space` is set without a positive `indent_size`, `propsOptions` defaults to 8 spaces, `main.go:420-424`), `binary_next_line`, `switch_case_indent`, `space_redirects`, `keep_padding`, `function_next_line`, `minify`, `simplify`, and `shell_variant` (`propsOptions` in `main.go`).

#### Here-documents

POSIX.1-2024 XCU 2.7.4 fixes the grammar: the body starts after the next newline following the operator line, and with more than one here-document on a line the bodies appear in operator order.
`cat <<A && cat <<B` therefore needs `a`, `A`, `b`, `B` on the following lines.
The printer queues each here-document redirect in `p.pendingHdocs` and `flushHeredocs` writes the bodies when the physical line ends, which is also why a `;` cannot be inserted after a pending here-document on `if true; then cat <<EOF` (fixed in 3.14.0, issue #1047, the changelog entry "Don't join `then` or `do` with a semicolon when heredocs are pending").

For `<<-`, POSIX strips only leading `<tab>` characters from body lines and from the delimiter line (XCU 2.7.4); spaces are data.
Internally, `Printer.Print` wraps its output writer in Go's `text/tabwriter.Writer` (`tabwriter.DiscardEmptyColumns | tabwriter.StripEscape`, plus `tabwriter.TabIndent` when `indentSpaces == 0`, `printer.go:129-139`), which normally expands unescaped tabs into space-padded columns, so `writeLit` and `extraIndenter.writeEscapingTabs` bracket literal tabs with `tabwriter.Escape` (`0xff`, `printer.go:385-393`, `1635-1654`).
What shfmt does on `<<-` is narrower than "always tabs":

- With tab indentation (the default) it re-indents a `<<-` body to follow the block depth, using tabs, through a nested printer (`tabsPrinter` writing to `extraIndenter`, active only when `r.Op == DashHdoc && p.indentSpaces == 0 && !p.minify`, `printer.go:477-501`, `1586-1633`).
  When an unindented `<<EOF` here-document is nested inside a `<<-` body (for example inside `$(...)`), `flushHeredocs` unwraps `p.w.(*extraIndenter)` via `e.sink()` so the inner body and closing delimiter are written directly to the outer writer without receiving leading tabs (`printer.go:504-510`, `1660-1665`, fixed in 3.14.1).
- With `-i N` (spaces) it prints the body and delimiter exactly as written, so the author's tabs survive.
- It never turns a tab into a space in a `<<-` body; 3.14.1 added "Keep literal tabs in `<<-` heredoc bodies rather than replacing them with spaces" and fixed nested-heredoc indentation (#1403) in the same release.

The lab shows both modes: the same source indents the body one level deeper under tabs (`\t\t\tbody`, delimiter `\t\tEOT`) and leaves it untouched under `-i 2` (`\t\tbody`, delimiter `\tEOT`).

#### Comments

A `#` comment runs to the end of the line, so a comment attached to a statement is held in `p.pendingComments` and flushed after the statement's tokens; printing it immediately would swallow whatever follows on that line.

#### Command substitution

Backticks are rewritten to `$(...)` (`printf '%s\n' 'x=`echo hi`' | shfmt` prints `x=$(echo hi)`), because backticks need a backslash for each nesting level while `$(...)` nests freely.
One exception exists in `cmdSubst`: a backquoted substitution whose only content is a comment (`` `# note` ``) is kept as written, so "always canonicalizes" is true except for that case.

The other special case is `$( (cmd) )`.
POSIX.1-2024 XCU 2.6.3 describes the ambiguity: for an expansion that begins with `$((`, "arithmetic expansion has precedence", the shell tries it first, and a conforming application "shall ensure that it separates the `$(` and `(` into two tokens (that is, separate them with white space)" for a command substitution that starts with a subshell.
The printer applies that rule: when the first statement starts with a subshell or an arithmetic command (`startsWithLparen`, printer.go:1681) it keeps the space after `$(`.
The reverse also holds: `x=$((cmd))` is parsed and printed as arithmetic, because that is what a POSIX shell does with it.

### 4. Simplification (`-s`)

`syntax.Simplify` (`syntax/simplify.go`) rewrites the tree before printing and reports whether it changed anything.
The rewrites are exactly the ones the source header lists, plus two behaviors that matter in review:

1. Redundant parentheses around a whole arithmetic expression: `$(( (1 + $x) ))` becomes `$((1 + x))`.
2. A `$` on a plain variable inside arithmetic: `(( $i + 1 ))` becomes `((i + 1))`; names such as `$3` or complex expansions are left alone (`ValidName` and `pe.simple()` checks).
   Inside an array subscript the `$` stays: `markIndex` marks subscripts because `x[$i]` and `x[i]` differ for an associative array, where the first uses the value of `i` as the key and the second the string `i`.
   Measured: `(( a[$i] ))` becomes `((a[$i]))` and `echo $(( x[$i] + $j ))` becomes `echo $((x[$i] + j))`.
3. A duplicated subshell: `$( (date) )` becomes `$(date)`, and `( (cmd) )` becomes `(cmd)`; the inner subshell is kept when the statement is negated, backgrounded, a coprocess, disowned, or has redirections (`inlineSubshell`).
4. Quotes in `[[ ... ]]`: the left operand loses its quotes when it is exactly one quoted parameter expansion (`[[ "$a" == x ]]` becomes `[[ $a == x ]]`), because `[[` does not split or glob its operands.
   The right operand is unquoted only for operators where it is not a pattern or regex: `-eq`, `<`, and similar lose the quotes, while `==`, `!=`, and `=~` keep them, since `[[ $a == $b ]]` treats `$b` as a glob pattern and `[[ $a =~ $b ]]` as a regex (`BinaryTest` case in `visit`).
   The old single `=` is rewritten to `==`.
5. Negation merging: `[[ ! -n $v ]]` becomes `[[ -z $v ]]`, `[[ ! -z $v ]]` becomes `[[ -n $v ]]`, `[[ ! a == b ]]` becomes `[[ a != b ]]`, and `[[ ! ! e ]]` becomes `[[ e ]]` (`removeNegateTest`).
6. Shorter literals: a double-quoted string that is one literal and only escapes `$`, `"`, `` ` ``, or `\` becomes single-quoted: `"\$foo"` becomes `'$foo'` and `"\"\$foo\""` becomes `'"$foo"'` (measured); a string containing a single quote is left alone.

The rewrites are designed to preserve meaning, but that is the maintainers' intent and not a proof; `-s` is opt-in because it edits the tree and not just the whitespace.

### 5. Finding files, EditorConfig, and ignore rules

For a directory argument shfmt calls `filepath.WalkDir` and decides per entry (`main`, `fileutil.CouldBeScript2`):

- Directories named `.git`, `.svn`, or `.hg` are skipped (`vcsDir`).
- Hidden files (leading `.`), symbolic links, and other non-regular files are skipped during directory walks (`CouldBeScript2`), so `shfmt -l dir` lists the real file and not a link pointing at it (measured).
  When a symbolic link is named explicitly on the command line (`explicit == true`), the `WalkDir` callback calls `os.Stat(path)` (`main.go:303-309`) to replace the directory entry with the target's `FileInfo`, so read-only modes (`shfmt link.sh`, `-l`, `-d`, `-f`) follow the link while `-w` later refuses it at `os.Lstat(path)` in `formatBytes` (`main.go:568-574`).
- Regular files ending in `.sh`, `.bash`, `.mksh`, `.bats`, or `.zsh` are formatted.
- Extensionless regular files are formatted only if their shebang matches.
- A file with any other extension (`foo.py`) is skipped under `--detect=default`; `--detect=exec` also reads the shebang of executable non-hidden files with other extensions, and `--detect=all` reads the shebang of every non-hidden regular file (added in 3.14.0, #944; measured: an executable `tool` with a shebang is already found by default, a non-executable `tool2.txt` with a shebang appears only under `all`).
- A path named explicitly on the command line skips this filtering: `shfmt -l e.py` formats a Python file, parsing it as bash.

EditorConfig lookup (`mvdan.cc/editorconfig`) walks up from the file to a `root = true` file.
The section headers `[[shell]]`, `[[bash]]`, and `[[zsh]]` match scripts by dialect regardless of extension (`editorConfigLangs` in `main.go:498-513` maps `bash` and `bats` to `shell` and `bash`, `zsh` to `shell` and `zsh`, and `posix` and `mksh` to `shell`; the manual calls this "outside of the EditorConfig spec").
The `ignore = true` key skips matching paths during directory walks, and for an explicitly named file or stdin only when `--apply-ignore` is given (with stdin, add `--filename` so the path can be matched).
Because the walk checks `ignore` with `ecQuery.Find(path, []string{"shell"})` before resolving the file's dialect (`main.go:288`, `362`), `ignore = true` works in path globs (`[third_party/**]`) and in `[[shell]]`, but an `ignore = true` inside `[[bash]]` or `[[zsh]]` is never matched (noted by a `TODO` in `main.go:282-283`; measured).
Measured: `shfmt -l third_party/b.sh` lists the ignored file, while `shfmt --apply-ignore -l third_party/b.sh` does not.

> [!note] What a flag disables
> `flag.Visit` in `main` sets `useEditorConfig = false` when any of `-ln`, `-p`, `-s`, `-i`, `-bn`, `-ci`, `-sr`, `-kp`, `-fn`, `-mn` was given (main.go:189-203).
> That variable gates only the per-file printer and dialect options (`formatBytes`).
> The `ignore` check in the directory walk uses the EditorConfig query directly, so `shfmt -i 2 -l .` still skips an ignored `third_party/` (measured).
> There is no way to pass one flag and keep EditorConfig for the rest; the manual documents a default such as `-i=0` as the way to switch EditorConfig off on purpose.

### 6. Writing files and exit status

`-w` formats in place and `-d` prints a diff; the two can be combined (`shfmt -w -d` writes and still exits 1 when it changed something, measured).
Neither writes a file whose formatted output already equals its content, so a formatted tree is never touched.
`-w` cannot be used with standard input (`-w cannot be used on standard input`, status 1).

The write path in `formatBytes` is:

1. Compare the printed bytes with the source; if equal, do nothing (this includes the symlink check below).
2. Otherwise `os.Lstat(path)`; a non-regular file is refused with `refusing to atomically replace "PATH" with a regular file as it is not one already` and status 1 (main.go:568-573).
3. Otherwise `maybeio.WriteFile` from `github.com/google/renameio/v2/maybe`: on Unix this is `renameio.WriteFile`, on Windows a plain `os.WriteFile` that is not atomic (`maybe_unix.go`, `maybe_windows.go`, renameio v2.0.2).

`renameio.WriteFile` creates a temporary file named `.` plus the target's base name and a random suffix, applies the existing file's permission bits, writes, calls `fsync(2)` on it, closes it, and `rename(2)`s it over the target (`tempfile.go`: `NewPendingFile`, `CloseAtomicallyReplace`).
The temporary directory is not simply the target's directory: `tempDir` uses `os.TempDir()` when a probe rename from there into the target's directory succeeds, and the target's directory otherwise, so the rename never crosses a filesystem.
The `fsync` before the `rename` is what makes the replacement crash-safe: renameio's comment cites the ext4 case where, without it, "a zero-length file is a valid and possible outcome after the rename".
A reader that opens the path sees the old inode or the new one, never a half-written file.

The consequences of replacing the inode are the usual `rename(2)` ones: hard links to the script are broken, and ownership, ACLs, and extended attributes are those of the new file (permission bits are copied).
That is also why symlinks are refused: replacing the path would replace the link, not its target (issue #843, "cmd/shfmt: replaces symlinks with regular files").
The check runs only when the content would change, so `shfmt -w link.sh` on an already formatted target succeeds silently (lab test "on a symbolic link to an already formatted file succeeds").

Exit status in v3.14.1: 0 when formatting succeeded or nothing differed, 1 for a parse error, a write error, a difference under `-d`, or a difference under `-l` without `-w`, and 2 for a command-line flag error from Go's `flag` package.
There is no exit status 2 for "no arguments on a terminal" in 3.14.1: with no arguments shfmt reads stdin even from a terminal (a `TODO(v4)` comment in `main.go` plans to change that), whereas the main branch already prints usage and exits 2.

> [!note] Unreleased changes on main
> The main branch fetched 2026-11-21 differs from v3.14.1: the EditorConfig key `language_dialect` (v3.14.1 reads only `shell_variant`), the key `case_indent` (v3.14.1 reads `switch_case_indent`), a `-bl` flag and `block_next_line` key, a per-user fallback file at `os.UserConfigDir()/shfmt/editorconfig`, the `maxNesting` limit, and the usage-on-terminal exit 2.
> Main keeps the older key spellings, so `shell_variant` and `switch_case_indent` work on both; write those until a release carries the new names (as of 2026-11-29 the latest release is still v3.14.1, and main's `cmd/shfmt/main.go` reads `propGet(props, "language_dialect", "shell_variant")` and `propGet(props, "case_indent", "switch_case_indent")`).

## Numbers and limits

All values are from shfmt v3.14.1 (released 2026-09-06) unless a row says otherwise; "lab" means a test in `labs/14-shfmt/` produced it.

| Parameter | Value | Source | Meaning |
| :--- | :--- | :--- | :--- |
| Line limit in `Pos` | 262,143 (18 bits) | `syntax/nodes.go:86-87` | Larger line numbers print as `?` |
| Column limit in `Pos` | 16,383 (14 bits) | `syntax/nodes.go:89-90` | Larger columns print as `?` (measured: `1:?:`) |
| Byte offset cap | 4,294,967,284 | `syntax/nodes.go:81` | `math.MaxUint32 - 11` |
| Parser read buffer | 1,024 bytes | `syntax/parser.go:561` | `bufSize` for the rune and literal buffers |
| Shebang window | 32 bytes read, 9 minimum | `cmd/shfmt/main.go:461` | `io.ReadAtLeast(f, copyBuf[:32], len("#!/bin/sh"))`; a shorter file cannot carry a shebang |
| File copy buffer | 32 KiB | `cmd/shfmt/main.go:107` | `copyBuf` |
| Recognized extensions | 5 | `fileutil/file.go:16` | `.sh .bash .mksh .bats .zsh` |
| Recognized shebang shells | 6 | `fileutil/file.go:15` | `sh dash bash mksh bats zsh` after `/bin/` or `/usr/bin/`, with optional `env` |
| Dialects | 5 | `syntax/parser.go:44-77` | `bash posix mksh bats zsh` (as of 2026-11) |
| Skipped VCS directories | 3 | `cmd/shfmt/main.go:352` | `.git .svn .hg` |
| EditorConfig fallback space indent | 8 spaces | `cmd/shfmt/main.go:420-424` | Used when `indent_style = space` has no positive `indent_size` |
| Exit status 0 / 1 / 2 | clean / error or diff / unknown flag | `cmd/shfmt/main.go`, Go `flag` | 2 is only Go's unknown-flag exit (`shfmt --bogus`, measured); `--detect=nope` and `-p -ln=bash` exit 1 |
| Nesting limit | none in v3.14.1; 10,000 on main | measured; main `syntax/parser.go` | 20,000 nested constructs format without error on 3.14.1 |
| Lab tests | 19 | `labs/14-shfmt/test_shfmt.bats` | All passed on macOS and under every matrix shell with shfmt 3.14.1 |

## Portability

shfmt is one Go binary, so its own behavior does not depend on the shell that runs it; the portability question is how each shell treats the constructs shfmt parses, and what `-p` says about them.
Rows below were measured on 2026-11-26 with each shell's `-c` on this host, and every shell cell was re-run with the same result on 2026-11-29: `/bin/sh` and `/bin/bash` are bash 3.2.57 (POSIX mode and native agreed on every row), bash 5.3.20 agreed with 3.2 on every row, zsh is 5.9.2, `/bin/ksh` is ksh93u+ 2012-08-01, and `dash` is 0.5.13.5.
bash 3.2 POSIX mode, bash 3.2 native, and bash 5.3.20 are one column because they did not differ.
The shfmt column is lab output or a direct run of 3.14.1.
mksh, yash, posh, BusyBox ash, and ksh93u+m 1.0.10 were not run for this table; the dollar-quote paragraph cites the shell matrix for those.

| Construct | POSIX.1-2024 | bash 3.2 and 5.3, including POSIX mode | zsh 5.9.2 native | `zsh --emulate sh` | ksh93u+ 2012-08-01 | dash 0.5.13.5 | `shfmt -p` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `[ a == a ]` | no `==` primary; string equality is `s1 = s2` (XCU `test`) | runs (status 0) | `= not found` (status 1) | runs (status 0) | runs (status 0) | `[: a: unexpected operator` (status 2) | printed back unchanged |
| `[[ x == x ]]` | absent; the `[[` command was rejected for Issue 8 (XCU `test` rationale) | runs | runs | runs | runs | `[[: not found` (status 127) | accepted, parsed as words (3.14.1); rejected from 3.15.0 |
| `a=(1 2)` | absent | runs | runs | runs | runs | `Syntax error: "(" unexpected` (status 2) | rejected |
| `cat <<< x` | absent | prints `x` | prints `x` | prints `x` | prints `x` | `Syntax error: redirection unexpected` (status 2) | rejected |
| `function f { :; }` | absent | runs | runs | runs | runs | `Syntax error: "}" unexpected` (status 2) | rejected |
| `(( 1 + 2 ))` | no `((` command | arithmetic, status 0 | arithmetic, status 0 | arithmetic, status 0 | arithmetic, status 0 | tries to run `1` (`1: not found`, status 127) | printed as `( (1 + 2) )` |
| `echo hi &> f` | `&` ends the command (XCU 2.9.3.1), then `> f` | both streams go to `f`; stdout is empty | both streams go to `f` | both streams go to `f` | `hi` on stdout, `f` created empty | `hi` on stdout, `f` created empty | rejected |
| `printf %s $'a\tb'` | `\t` is a tab (XCU 2.2.4) | byte `a`, tab, `b` | byte `a`, tab, `b` | byte `a`, tab, `b` | byte `a`, tab, `b` | byte `a`, tab, `b` | accepted (lexed as literal `$` plus `'a\tb'`, `lexer.go:541`) |
| `echo $'it\'s'` | `\'` is a single quote (XCU 2.2.4) | prints `it's` | prints `it's` | prints `it's` | prints `it's` | prints `it's` | rejected (`1:13: reached EOF without closing quote`) |

`[ a == a ]` is the row that splits zsh from itself.
Native zsh has the `EQUALS` option on, so a word that begins with `=` is a command-path lookup (zsh manual, section 14.7.3); `==` looks up a command named `=` and the shell reports `= not found` before `[` runs.
`zsh --emulate sh` turns `EQUALS` off (measured, `[[ -o equals ]]` is false), so `[` sees `==` and accepts it, the same documented extension bash and ksh93u+ provide.
dash 0.5.13.5 follows POSIX here: `==` is not a `test` primary, and an error from `test` exits greater than 1, which is the status 2 above.
POSIX allows an implementation to add primaries only in the form `-operator` (XCU `test`), so `==` is not a conforming extension.

`zsh --emulate sh` does not remove `[[`, arrays, here-strings, `function`, `((`, or `&>`.
Neither does bash POSIX mode.
"It runs under `sh` emulation" is the same non-proof as "it runs on macOS `/bin/sh`".

`&>` is the row that corrupts a file.
On dash 0.5.13.5 and ksh93u+ 2012-08-01 the shell does what XCU 2.9.3.1 says: `echo hi` is started asynchronously, and `> f` is a redirection with no command, which creates or truncates `f` and leaves it empty while `hi` is written to the original stdout.
bash and zsh, including both emulation modes above, treat `&>` as one redirection operator, which is why shfmt's POSIX parser rejects it as a bash/mksh/zsh feature.
Not measured on ksh93u+m 1.0.10.

Dollar-single-quotes are required by POSIX.1-2024 XCU 2.2.4, yet neither `shfmt -p` nor older POSIX shells implement them completely.
In shfmt v3.14.1, `LangPOSIX` still targets POSIX.1-2017 (`syntax/parser.go:47`) and `regToken('$')` gates `dollSglQuote` to `langBashLike | LangMirBSDKorn | LangZsh` (`syntax/lexer.go:541`), so `-p` tokenizes `$'...'` as a literal `$` followed by an ordinary single-quoted string: `$'a\tb'` passes by accident and `$'it\'s'` fails with an unclosed-quote error (lab test 9).
dash gained `$'...'` in commit 776424a8 (`parser: Add dollar single quote`, Herbert Xu, committed 2024-06-22, `src/parser.c`); dash 0.5.13.5 expands `\t` and `\'` (measured) and dash 0.5.12 does not have the feature.
dash 0.5.12 and posh 0.14.1 leave the `$` as a literal character in front of a single-quoted word (shell matrix), the same pre-POSIX.1-2024 tokenization that `shfmt -p` uses.
BusyBox 1.37.0 ash implements `$'...'` but not `\c`, `\e`, `\E`, `\u`, or `\U` (it keeps the backslash), and yash 2.58.1 turns an unknown `\u` escape such as `\u03b1` into `?u03b1` (shell matrix).
Inside `"${v:-$'a\nb'}"`, shfmt's double-quote lexer switches to `paramExpExp` (`syntax/lexer.go:226-235`) and calls `regToken('$')`, so it parses `$'a\nb'` as a dollar-single-quoted string under `bash`, `mksh`, `bats`, and `zsh` (and as literal `$` plus `'a\nb'` under `-p`), whereas at runtime only `mksh`, `bash 3.2`, and non-POSIX `bash 4.4+` expand `$'...'` inside a double-quoted `${v:-...}`, `dash`, `BusyBox ash`, `yash`, `zsh`, and `ksh93` keep the `$` and single quotes literal, and `posh 0.14.1` drops the `\n` backslash to produce `$'anb'` (shell matrix).
`-s` can rewrite `"\$foo"` to `'$foo'`, which is safe everywhere, whereas `$"foo"` (locale translation, `dollDblQuote` in `lexer.go:546-551`) is recognized only in `bash` and `mksh` and lexed under `-p` and `-ln=zsh` as a literal `$` plus `"foo"`.
Process substitution `<(cmd)` and `>(cmd)` is lexed by shfmt only in `bash`, `bats`, and `zsh` (`lexer.go:619-624`, `675-680`, rejected under `-p` and `-ln=mksh` with `` `<` must be followed by a word ``); in `yash` `<(cmd)` is process redirection rather than process substitution (`cat <(echo a) <(echo b)` prints only `b`) and is rejected in POSIX mode, while native `zsh` does not field-split unquoted parameter expansions unless running under `zsh --emulate sh` (shell matrix).
Valueless command substitution `${ cmd; }` and `${|cmd; }` is accepted by shfmt in `bash`, `bats`, and `mksh` (`parser.go:1216-1220`, matching `mksh` and `bash 5.3+`) and rejected under `-p` and `-ln=zsh` at the column after `${` (``1:3: `${ stmts;}` is a bash/mksh feature; tried parsing as posix`` for `x=${ echo; }`, and `tried parsing as zsh` under `-ln=zsh`, measured with 3.14.1).

Utilities: shfmt itself has no GNU, BSD, BusyBox, or uutils variants; the `diff` it prints is built in (`rogpeppe/go-internal/diff`) and does not call `diff(1)`.

## Worked example

The lab is in [lab](../labs/14-shfmt/): `shfmt_probe.sh` drives one shfmt feature per mode and `test_shfmt.bats` asserts each mode's complete output.
The probe is POSIX `sh` and runs under any shell in the matrix (`LAB_SHELL`); shfmt itself is the thing under test, so no `lab_shell_family` branch is needed.
The tests require `shfmt` on PATH.
Use v3.14.1 to reproduce the gate.
The excerpts below are simplified from `shfmt_probe.sh` and `test_shfmt.bats`; the files hold the full set of 11 probe modes and 19 tests.

```sh
probe_canonicalize() {
  input='f() {
    x=`echo "val"`
    cat<input.txt>&2
}'
  printf '%s\n' "$input" | shfmt -i 2 -sr
}

probe_simplify_keeps() {
  input='[[ "$a" == "$b" ]]
[[ "$a" =~ "$b" ]]
[[ "$a" = x ]]
(( a[$i] ))
echo $(( x[$i] + $j ))'
  printf '%s\n' "$input" | shfmt -s
}

probe_posix_validate() {
  case $1 in
    arrays) src='a=(1 2)' ;;
    dbracket) src='[[ $a == b && -n $c ]]' ;;
    dollar_squote_plain) src="echo \$'a\\tb'" ;;
    dollar_squote_escaped) src="echo \$'it\\'s'" ;;
  esac
  printf '%s\n' "$src" | shfmt -p 2>&1
}

probe_symlink_guard() {
  shfmt -w "$1" 2>&1
}
```

Each test compares the whole output, never one fragment among alternatives.
For example, the EditorConfig test writes this `.editorconfig` and asserts the exact result:

```sh
cat <<'EOF' >"$tdir/.editorconfig"
root = true

[*.sh]
indent_style = space
indent_size = 2
switch_case_indent = true
space_redirects = true
EOF
printf 'case $v in\nopt)\necho a>out\n;;\nesac\n' >"$tdir/test.sh"
```

```text
case $v in
  opt)
    echo a > out
    ;;
esac
```

Captured on 2026-11-26 (macOS, shfmt 3.14.1), `shfmt_probe.sh canonicalize` printed (the same outputs are asserted verbatim by tests 1 to 3, which passed again on 2026-11-29):

```text
f() {
  x=$(echo "val")
  cat < input.txt >&2
}
```

`shfmt_probe.sh simplify` printed:

```text
if [[ -z $var ]]; then
  echo $((1 + x))
  out=$(date)
fi
```

`shfmt_probe.sh simplify-keeps` printed:

```text
[[ $a == "$b" ]]
[[ $a =~ "$b" ]]
[[ $a == x ]]
((a[$i]))
echo $((x[$i] + j))
```

and `bats test_shfmt.bats` printed on 2026-12-04:

```text
1..19
ok 1 shfmt canonicalizes backticks to dollar-paren, re-indents, and spaces redirects
ok 2 shfmt -s removes redundant parentheses, dollar signs in arithmetic, subshells, and test negation
ok 3 shfmt -s keeps the quoted pattern operand and the dollar in array subscripts
ok 4 shfmt -p rejects bash array assignments with a dialect error
ok 5 shfmt -p rejects bash here-strings with a dialect error
ok 6 shfmt -p rejects the function keyword with a dialect error
ok 7 shfmt -p rejects C-style for loops with a dialect error
ok 8 shfmt -p parses [[ as an ordinary command before 3.15 and rejects it from 3.15
ok 9 shfmt -p tokenizes dollar-single-quotes as literal dollar plus single-quoted word
ok 10 shfmt picks the posix dialect from a sh shebang and rejects arrays
ok 11 shfmt picks the bash dialect from a bash shebang and accepts arrays
ok 12 shfmt falls back to bash when there is no extension and no shebang
ok 13 shfmt resolves .editorconfig: indent, switch_case_indent, and space_redirects all apply
ok 14 any printer flag on the command line switches EditorConfig off entirely
ok 15 shfmt keeps tabs in a <<- here-document: re-indented with tabs, or left verbatim with space indent
ok 16 shfmt rejects bytes that are not valid UTF-8
ok 17 shfmt -d prints a unified diff and exits 1 when formatting differs
ok 18 shfmt -w refuses to replace a symbolic link whose target needs formatting
ok 19 shfmt -w on a symbolic link to an already formatted file succeeds and writes nothing
```

On this macOS host, an unset `LAB_SHELL` selects `sh` from PATH, which invokes Nix Bash 5.3.15 in POSIX mode.
All 19 tests passed with the pinned shfmt 3.14.1 on PATH.
Both matrix images ship shfmt 3.14.1, and all 19 tests passed under all 13 Alpine shells and all 9 Debian shells.
The lab's `.editorconfig` test uses `switch_case_indent` because shfmt 3.14.1 does not read `case_indent`: with that key the case body would be indented but the patterns would not (measured), and the earlier version of this test passed anyway because it matched only the substring `  echo a > out`.

## Pitfalls

> [!warning] A printer or parser flag silently turns EditorConfig off
> Trigger: a Makefile, hook, or CI step runs `shfmt -i 2 -d .` (or adds `-ci`, `-bn`, `-p`, `-s`) in a repository whose `.editorconfig` also sets `indent_size`, `shell_variant`, or `space_redirects`.
> Symptom: `useEditorConfig` becomes false for the whole run (main.go:189-203), so `.editorconfig` changes have no effect in CI while editors that read it disagree with the gate, and every developer sees a different diff than the one CI prints.
> The `ignore = true` rules in directory walks still apply (measured), which makes the failure look partial.
> Fix: put every layout and dialect choice in `.editorconfig` and run `shfmt -d .` with no formatting flags; if you must use flags, put all of them in the flags and keep `.editorconfig` for editors only, and say so in the file.

> [!warning] `.sh` without a shebang is formatted as bash and never fails `-p`-style validation
> Trigger: a script named `deploy.sh` has no shebang, uses `a=(1 2)`, and is run on an Alpine or Debian `/bin/sh`.
> Symptom: `shfmt -d deploy.sh` passes (the file is parsed as bash), then dash fails at runtime with `Syntax error: "(" unexpected`.
> Fix: add `shell_variant = posix` to the `[*.sh]` section for repositories whose scripts target `/bin/sh`, or add a shebang to every script; check with `shfmt -p -d` before trusting the result.

> [!warning] `shfmt -p` is not a POSIX linter
> Trigger: a CI step treats a clean `shfmt -p` as proof that a script is portable to dash, posh, or BusyBox ash.
> Symptom: `[[ $a == b ]]` (before 3.15.0) and `[ a == a ]` (every version) pass `-p` and are printed back unchanged, and dash 0.5.13.5 then reports `[[: not found` (status 127) and `[: a: unexpected operator` (status 2), measured.
> `echo $'a\tb'` also passes `-p` only because `LangPOSIX` lexes it as a literal `$` followed by `'a\tb'` (`syntax/lexer.go:541`), which dash 0.5.12 and posh 0.14.1 then execute with a literal `$` (shell matrix), while valid POSIX.1-2024 `echo $'it\'s'` fails `-p` with ``1:13: reached EOF without closing quote `'` `` (lab test 9).
> Fix: pair `shfmt -p` with ShellCheck (`shellcheck -s sh`, see [[ShellCheck-Warning-Families]]) and with a run under the real target shell (see [[Cross-Shell-CI-Matrices]]).

> [!warning] `&>` backgrounds the command and truncates the file
> Trigger: a script uses `cmd &> file` to capture stdout and stderr, and dash or ksh93 runs it.
> Symptom: POSIX.1-2024 XCU 2.9.3.1 treats `&` as the end of an asynchronous command, so `> file` is a separate redirection with no command.
> Measured on dash 0.5.13.5 and ksh93u+ 2012-08-01: `echo hi &> f` printed `hi` on stdout and left `f` empty, which means the file was created or truncated.
> bash 3.2, bash 5.3 (including POSIX mode), and zsh 5.9.2 (native and `--emulate sh`) send both streams to the file instead.
> shfmt `-p` rejects `&>` as a bash/mksh/zsh feature, which is the useful failure.
> Fix: write `cmd > file 2>&1`.

> [!warning] `shfmt -w` on a symbolic link refuses, but only when the file needs changes
> Trigger: `shfmt -w bin/tool` where `bin/tool` is a symlink to `../scripts/tool.sh` that is not yet formatted.
> Symptom: `refusing to atomically replace "bin/tool" with a regular file as it is not one already` and exit 1 (issue #843); once the target is formatted the same command exits 0 and prints nothing, so the failure looks intermittent.
> A directory walk never reaches the link, because `CouldBeScript2` skips symbolic links.
> Fix: format the real file (`shfmt -w scripts/tool.sh`) and let the walk skip links; do not resolve links in a wrapper that then writes the target through a second path with different EditorConfig sections.

> [!warning] Hand-converting `<<-` bodies from tabs to spaces changes the data
> Trigger: an editor, an `expand` pipeline, or a "tabs to spaces" commit rewrites the leading tabs inside a `<<-` here-document.
> Symptom: POSIX.1-2024 XCU 2.7.4 strips only leading `<tab>` characters, so the spaces become part of the payload and the closing delimiter line, which must also have only tabs before it, may no longer match, leaving the here-document unterminated.
> Fix: format with shfmt, which never converts tabs in a `<<-` body (3.14.1 changelog) and re-indents it with tabs under tab indentation; with `-i N` it leaves the body untouched, so do not hand-edit it either.

> [!warning] `-s` is opt-in because it edits the tree
> Trigger: enabling `-s` or `simplify = true` repository-wide and merging the result without review.
> Symptom: the diff contains non-whitespace changes: `=` becomes `==` in `[[ ]]`, quotes disappear from the left operand, `$` disappears inside arithmetic, `"\$foo"` becomes `'$foo'`, and `[[ ! -n $v ]]` becomes `[[ -z $v ]]`.
> These are intended to preserve meaning (the simplifier keeps the pattern operand quoted and the `$` in array subscripts, lab test 3), but a reviewer sees a behavior-looking diff.
> Fix: land `-s` as its own commit, run the tests before and after, and keep it on only if the team wants it; do not mix it into a feature change.

> [!warning] A template placeholder that is not valid shell makes the file unparseable
> Trigger: a `.sh` file (or a path named on the command line) contains a template expression such as `echo ${{ matrix.x }}`.
> Symptom: shfmt prints `<standard input>:1:8: invalid parameter name` and exits 1; it neither skips nor passes the file through (measured, 3.14.1).
> A bare `{{ cmd }}` is different: it parses as three ordinary words and is printed back unchanged, so a file can pass the gate and still be wrong once rendered.
> Fix: render the template first and format the output; templates with a non-shell extension such as `.j2` are skipped by directory walks, so only explicitly named paths and `.sh` templates need an `ignore = true` section.

## Security and robustness

- shfmt never executes the input: `cmd/shfmt/main.go` imports the `syntax`, `fileutil`, and `typedjson` packages and no `os/exec` or `interp` package, so the formatter path is parse and print only.
  Running it on an untrusted script reads and parses it only, so a formatting hook in an editor or CI is not a code-execution path of the kind a linter that sources or evaluates files would be.
  It does read the files you point it at and the `.editorconfig` files above them.
- `-w` is crash-safe where renameio is used (Unix): temp file, `fsync(2)`, `rename(2)`, so a concurrent reader or a power loss yields the old script or the new one (renameio's `CloseAtomicallyReplace`).
  On Windows `maybe` falls back to a non-atomic `os.WriteFile`.
- Hard links and ownership are not preserved on a rewrite, because the inode changes; permission bits are copied from the old file.
- Invalid UTF-8 is a hard error, so a script that mixes encodings cannot pass a formatting gate that other tools read differently (lab test 16; `bash -n` accepts the same bytes).
  This catches malformed bytes; it is not a defense against valid-UTF-8 look-alike characters, which need a separate check.
- Depth: the v3.14.1 tag has no parser nesting limit (measured to 20,000 levels), and main adds a 10,000-level limit that is not released as of 2026-11; do not feed unbounded attacker-controlled input to shfmt in a service and assume it is bounded.
- A diff of what `-d` prints is the review artifact: it can be attached to a pull request without applying any change.

## The principal's view

Formatting is a coordination cost, not an aesthetic: the goal is zero review comments about layout and diffs that contain only intent.
The decision is where the single source of truth lives and what gates it.

1. Put policy in `.editorconfig` and nowhere else, using the keys that the released tool reads (`indent_style`, `indent_size`, `switch_case_indent`, `binary_next_line`, `space_redirects`, `shell_variant`), and pin the shfmt version, because the output is a function of the version: 3.14.1 changed `<<-` and nested-heredoc handling, and 3.14.0 changed the spacing of `!` in arithmetic and of nested closing parentheses (#987, #876).
   The trade-off is that a version bump produces a repository-wide diff, so bump it in its own change.
2. Gate with `shfmt -d .` in CI and a pre-commit hook that runs `shfmt -w` on staged files; the diff output is the failure message.
   Do not pass formatting flags (see the trap), and decide once whether `-s` is on.
3. Treat shfmt as the layout layer under ShellCheck and tests, never instead of them: shfmt proves the file parses in a dialect and has one layout, ShellCheck finds quoting and logic faults ([[ShellCheck-Warning-Families]], [[ShellCheck-Internals]]), and [[bats-core]] proves behavior.
   For a `/bin/sh` target, add `shell_variant = posix`, `shellcheck -s sh`, and a run under the dash you actually ship: dash 0.5.12 and dash 0.5.13 disagree on `$'...'`, and bash POSIX mode plus `zsh --emulate sh` still accept `[[`, arrays, and `&>`.
4. Know the boundary: shfmt cannot fix a script that is too large or too stateful for shell, so the language decision is separate from the formatter decision.
   When a script needs associative data structures, structured errors, or concurrency control, rewrite it in a language with a type checker rather than formatting it harder; see [[Reviewing-Shell-at-Staff-Level]] for the review rubric.

## Interview questions

> [!question] L5: Your CI runs `shfmt -i 2 -d .`, but `indent_size = 4` in `.editorconfig` is not honored. Why, and what is the fix?
>
> > [!success]- Answer
> > Any parser or printer flag on the command line sets `useEditorConfig = false` (`flag.Visit` in `main.go`), so the `-i 2` replaces EditorConfig for the whole run.
> > The fix is to remove the flags and run `shfmt -d .`, so `.editorconfig` is the only policy; `-i=0` is the documented way to turn EditorConfig off deliberately.
> > Directory-walk `ignore = true` rules still apply with flags, which is why this failure is easy to miss.
> >
> > Follow-up: How would you keep a flag-based gate and an EditorConfig-based editor in sync?

> [!question] L5: Does a clean `shfmt -p` mean the script is POSIX-portable?
>
> > [!success]- Answer
> > No.
> > `-p` rejects arrays, here-strings, the `function` keyword, `&>`, and C-style `for`, but it accepts `[[ ... ]]` (parsed as ordinary words) and `[ a == a ]`, both of which fail on dash 0.5.13.5 (`[[: not found`, `[: a: unexpected operator`).
> > For `$'...'`, `LangPOSIX` in v3.14.1 still targets POSIX.1-2017 (`syntax/parser.go:47`) and lexes `$` before `'` as a literal `$` plus an ordinary single-quoted word (`syntax/lexer.go:541`), so `$'a\tb'` passes while dash 0.5.12 and posh 0.14.1 print a literal `$`, and valid POSIX.1-2024 `$'it\'s'` fails `-p` with an unclosed quote error.
> > It only applies when the dialect is actually `posix`: a `.sh` file with no shebang is parsed as bash.
> > Use ShellCheck with `-s sh` plus a run under the real shell for portability claims.
> >
> > Follow-up: Which of those constructs does POSIX.1-2024 actually allow that older POSIX did not?

> [!question] L6: Predict the output of `shfmt -s` on a three-line input and say what is preserved on purpose.
> The input lines are, in order:
> `[[ "$a" = "$b" ]]`
> `(( $i + 1 ))`
> `echo $(( x[$i] + $j ))`
>
> > [!success]- Answer
> > The three output lines are, in order (measured, shfmt 3.14.1):
> > `[[ $a == "$b" ]]`
> > `((i + 1))`
> > `echo $((x[$i] + j))`
> > The left operand loses its quotes (`[[` does not split or glob), `=` becomes `==`, and the right operand keeps its quotes because for `==`, `!=`, and `=~` unquoting would turn a literal comparison into a pattern or regex match.
> > The `$` in `x[$i]` stays because with an associative array `x[$i]` and `x[i]` use different keys; the plain `$j` outside a subscript loses its `$`.
> >
> > Follow-up: Why does `-s` leave `[[ "$a$c" == x ]]` alone?

> [!question] L6: Debug this: `shfmt -w bin/tool` fails with `refusing to atomically replace`, but the same command succeeded yesterday.
>
> > [!success]- Answer
> > `bin/tool` is a symbolic link.
> > shfmt `Lstat`s the target only when the formatted output differs from the source, and a non-regular file is refused because `rename(2)` over the path would replace the link, not its target (issue #843).
> > Yesterday the target was already formatted, so no write was attempted and the command exited 0.
> > Format the real file, and rely on directory walks skipping symlinks.
> >
> > Follow-up: What else does replacing the inode change for a script with a hard link or non-default ownership?

> [!question] L6: Why does shfmt use a temporary file and `rename(2)`, and why does the file get an `fsync(2)` first?
>
> > [!success]- Answer
> > `rename(2)` is atomic for path lookup, so a concurrent reader sees the old script or the new one, never a truncated file.
> > Without `fsync(2)` on the temporary file, a crash after the rename can leave a zero-length file on ext4 (renameio cites this in `CloseAtomicallyReplace`), so renameio syncs before it renames.
> > The temporary file must be on the same filesystem as the target or `rename(2)` fails with `EXDEV`; renameio probes this and falls back to the target's directory.
> > On Windows the `maybe` package uses a plain `os.WriteFile`, which is not atomic.
> >
> > Follow-up: Which file attributes of the original are lost by this scheme?

> [!question] L6: Why does shfmt keep tabs in `<<-` here-documents, and what does it do when you ask for space indentation?
>
> > [!success]- Answer
> > POSIX.1-2024 XCU 2.7.4 strips only leading `<tab>` characters from body lines and from the delimiter line; leading spaces are data.
> > Under tab indentation shfmt re-indents the body to follow the block depth using tabs (`tabsPrinter`).
> > Under `-i N` it prints the body and delimiter exactly as written, so the author's tabs survive; it never converts a tab to a space in a `<<-` body.
> > The lab shows both: `\t\t\tbody` re-indented under tabs, `\t\tbody` untouched under `-i 2`.
> >
> > Follow-up: What happens to a `<<-` here-document nested inside a `$( ... )`?

> [!question] L7: Why does shfmt print `$( (cmd) )` with a space, and what does it do with `$((cmd))`?
>
> > [!success]- Answer
> > POSIX.1-2024 XCU 2.6.3 says an expansion beginning with `$((` is parsed as arithmetic first, and only if that fails as a command substitution containing a subshell; a conforming application must separate `$(` and `(` with white space for the subshell case.
> > The printer keeps that space when the first statement starts with `(` (`startsWithLparen`).
> > `$((cmd))` is arithmetic by the same rule, so shfmt parses and prints it as arithmetic and does not insert a space; `-s` removes the redundant inner subshell in `$( (cmd) )` altogether.
> >
> > Follow-up: What does a POSIX shell do with `$((cmd))` when `cmd` is not a valid arithmetic expression?

> [!question] L7: How does shfmt avoid changing the meaning of `[[ $a == "$b" ]]` and `x[$i]` under `-s`?
>
> > [!success]- Answer
> > The simplifier is a tree rewrite with per-node rules, not a text substitution.
> > `unquoteParams` drops the quotes only when the operand is one double-quoted parameter expansion, so `[[ "$a" == x ]]` becomes `[[ $a == x ]]` and `[[ "$a$c" == x ]]` is left alone.
> > The right operand is unquoted only when the operator is not `==`, `!=`, or `=~` (`simplify.go`), because the right side of those is a pattern or a regex unless quoted.
> > For arithmetic it records array subscripts with `markIndex` and does not inline `$name` inside them, since `x[$i]` and `x[i]` differ for an associative array.
> > It leaves a subshell alone when the statement is negated, backgrounded, a coprocess, disowned, or redirected.
> >
> > Follow-up: What kind of change would the simplifier have to avoid to remain safe for `[[ -v name ]]`?

> [!question] L7: A teammate proposes `shfmt --detect=all -w .` in a hook. What do you check first?
>
> > [!success]- Answer
> > `--detect` (added in 3.14.0) only widens which non-hidden regular files get their shebang read during a walk: `default` reads extensionless files, `exec` adds executable files with other extensions, and `all` reads every non-hidden regular file.
> > The risks are cost (one read per skipped file under `all`) and parsing non-shell text that happens to start with a shell shebang, so check the file set with `shfmt -f --detect=all .` first, and add `ignore = true` sections for vendored trees.
> > Hidden files and symbolic links are still skipped in every mode, and a path named explicitly on the command line bypasses these rules entirely.
> >
> > Follow-up: How would you enforce the same file set in the editor save hook and in CI?

## Related

Prerequisites: [[ShellCheck-Warning-Families]]

Next: [[bats-core]]

See also: [[ShellCheck-Internals]], [[Golden-Output-Tests]], [[Cross-Shell-CI-Matrices]], [[Reviewing-Shell-at-Staff-Level]]

## Further reading

- [shfmt manual, v3.14.1](https://github.com/mvdan/sh/blob/v3.14.1/cmd/shfmt/shfmt.1.scd): the authoritative option list, the `bash -n` comparison, and the EditorConfig key names that this release reads.
- [cmd/shfmt/main.go, v3.14.1](https://github.com/mvdan/sh/blob/v3.14.1/cmd/shfmt/main.go): flag handling, the walk, dialect fallback, and the write path with the symlink refusal.
- [syntax/lexer.go, v3.14.1](https://github.com/mvdan/sh/blob/v3.14.1/syntax/lexer.go): UTF-8 validation, NUL and CRLF handling, and the dialect bitsets gating `dollSglQuote` and `orAnd`.
- [syntax/parser.go, v3.14.1](https://github.com/mvdan/sh/blob/v3.14.1/syntax/parser.go): the five `LangVariant` values, `checkLang` diagnostics, and recursive-descent grammar rules.
- [syntax/simplify.go, v3.14.1](https://github.com/mvdan/sh/blob/v3.14.1/syntax/simplify.go): the complete list of `-s` rewrites and what each one deliberately leaves alone.
- [syntax/printer.go, v3.14.1](https://github.com/mvdan/sh/blob/v3.14.1/syntax/printer.go): here-document queues, `tabsPrinter`, comment handling, and the `$( (` rule.
- [shfmt changelog](https://github.com/mvdan/sh/blob/v3.14.1/CHANGELOG.md): what changed per release, including 3.14.0 `--detect` and 3.14.1 `<<-` handling.
- [renameio v2.0.2 tempfile.go](https://github.com/google/renameio/blob/v2.0.2/tempfile.go): the `fsync` then `rename` sequence and the temp-directory probe behind `-w`.
- [POSIX.1-2024 Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): XCU 2.2.4 dollar-single-quotes, 2.6.3 command substitution and the `$((` rule, 2.7.4 here-documents, and 2.9.3.1 asynchronous lists (`&`).
- [POSIX.1-2024 test](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html): string equality is `=`, not `==`, and the rationale records why `[[` stayed out of the standard.
- [dash commit 776424a8](https://repo.or.cz/dash.git/commit/776424a8f9158bfe9f53aa55f931af9f73437caf): the change that added `$'...'` to dash, present in 0.5.13 and absent in the matrix's dash 0.5.12.
- [zsh manual, section 14.7.3](https://zsh.sourceforge.io/Doc/Release/Expansion.html#g_t_0060_003d_0027-expansion): `EQUALS` turns a leading `=` into a command-path lookup, which is why native zsh rejects `[ a == a ]`.
- [mvdan/sh issue 843](https://github.com/mvdan/sh/issues/843): why `-w` refuses symbolic links.
- [EditorConfig](https://editorconfig.org/): the file format; shfmt's `[[shell]]` sections are an extension outside it.
