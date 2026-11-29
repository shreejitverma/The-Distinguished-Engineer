---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/sh.h"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/syn.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/lex.c"
  - "https://raw.githubusercontent.com/magicant/yash/trunk/parser.c"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-7169"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-7186"
---

# The Bash Parser

> [!summary] Claim
> Bash parses one `inputunit` at a time with a Bison-generated LALR(1) grammar in `parse.y` that is steered by the lexer through `last_read_token`, builds a `COMMAND` tree, and hands it to the executor before it reads the next unit, so almost every surprising bash behavior (partial execution, same-line aliases, context-sensitive reserved words, here-document and nesting limits) is a direct consequence of that loop.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

All source citations are to the bash-5.3 release tarball (`bash-5.3/parse.y` is 7530 lines) read for this note (as of 2026-11).
Line numbers name the 5.3 files and will drift in later releases.

## TL;DR

- Mechanism: `reader_loop` in `eval.c` calls `parse_command`, which calls `yyparse` once (`eval.c:369`); `yyparse` returns one `inputunit` as `global_command`, which is executed and freed before the next `yyparse`.
- Rule: a command is parsed completely before any part of it runs, and a line (a `simple_list` ended by newline or EOF) is the smallest unit, so a syntax error later on the same line suppresses everything before it, while an error on a later line does not (POSIX.1-2024 XCU 2.3).
- Trap: the grammar alone does not decide what a word means; the lexer consults `last_read_token` to decide reserved words, assignments, `in`, `do`, `esac`, `{` and `}`, and aliases expand while reading, so same-line alias definitions and quoted reserved words behave in ways a pure grammar would not predict.
- Portability fact: POSIX requires a `complete_command` to execute before the next one is tokenized, and bash, dash, ksh93 and zsh (for script files) do; `zsh -c` and `posh -c` parse the whole string first, bash 5.2 and later parse command substitution bodies when the line is read, and the here-document count per command is 16 in bash and 10 in mksh and posh.
- When not to use it: do not use the bash parser's tolerance (`function f {`, `! !`, `;;&`, `((`, `[[`) in code that must run under POSIX `sh`, and do not use `bash -n` as a security or correctness gate; it checks grammar only.

## Mental model

```mermaid
flowchart TD
    A["input source<br/>file, stdin, -c string, eval text"] --> B["shell_getc<br/>one line at a time"]
    B --> C["yylex -> read_token<br/>read_token_word"]
    C --> D["token plus last_read_token<br/>reserved word? ASSIGNMENT_WORD? alias?"]
    D --> E["yyparse<br/>Bison LALR(1) tables in y.tab.c"]
    E --> F["make_cmd.c<br/>command_connect, make_simple_command"]
    F --> G["global_command<br/>one COMMAND tree"]
    G --> H["execute_command"]
    H --> I["dispose_command"]
    I --> E
    D -. "alias hit: push_string, re-read" .-> B
    E -. "syntax error: yyerror, report_syntax_error, reset_parser" .-> J["exit status 2<br/>non-interactive: stop reading"]
```

The reader pulls characters a line at a time into `shell_input_line`, and `read_token` turns them into tokens while looking at the previous token to decide what a bare word means.
A word that is a defined alias is pushed back as text and re-read, which is why the alias table is consulted before the parser ever sees the word.
`yyparse` consumes tokens until it can reduce an `inputunit`, then returns the tree in `global_command`; the executor runs it and frees it, and the loop starts over with the lexer state intact.
A syntax error takes the dotted path: `yyerror` prints a message, `reset_parser` clears the state, and a non-interactive shell stops reading input.

## How it works

### The driver loop

The parse-execute loop lives in `eval.c`, not in `parse.y` (`bash-5.3 eval.c, reader_loop`).
`reader_loop` repeats `read_command`, which sets `TMOUT` timers for interactive shells and calls `parse_command` (`eval.c`, `read_command`).
`parse_command` runs `PROMPT_COMMAND` for interactive shells, then `r = yyparse ();` at `eval.c:369`, and after the parse gathers any here-document bodies still pending (`eval.c`, `parse_command`).
If `read_command` returned 0 and `global_command` is set, `reader_loop` calls `execute_command (current_command)` and then `dispose_command`.
If it returned nonzero, a non-interactive shell sets `EOF_Reached = EOF` and stops reading, which matches POSIX.1-2024 XCU 2.8.1 (a shell language syntax error makes a non-interactive shell exit).

Other entry points reuse the same loop.
`bash -c` goes through `run_one_command`, which calls `parse_and_execute (savestring (command), "-c", SEVAL_NOHIST|SEVAL_RESETLINE)` (`bash-5.3 shell.c:1483`).
`eval` and `source` also run through `parse_and_execute` in `builtins/evalstring.c` (its `ignore_return` test names both builtins), whose body loops `parse_command` until the string is consumed and executes each command as it is produced.
Three flags change what happens after a successful parse:

- `set -n` (`read_but_dont_execute`, `flags.c:179`) makes `reader_loop` and `parse_and_execute` dispose of the tree instead of running it.
- `SEVAL_PARSEONLY` does the same for internal callers.
- `--pretty-print` (`shell.c:270`) selects `pretty_print_loop`, which prints each parsed command back with `make_command_string`.

### The grammar

`parse.y` is a Yacc grammar; the tarball ships the generated `y.tab.c`, produced by Bison 3.8.2, with 63 terminal symbols (counting `$end`, `error` and `$undefined`), 40 nonterminals, 180 rules and 358 states (`y.tab.c:1037-1051`).
The start symbol is `inputunit` (`parse.y:428`), and the grammar declares no `%expect`.
Precedence is declared at `parse.y:430-432`:

```text
%left '&' ';' '\n' yacc_EOF
%left AND_AND OR_OR
%right '|' BAR_AND
```

Listed later means binds tighter, so `|` binds tighter than `&&` and `||`, which bind tighter than `;`, `&` and newline.
`&&` and `||` share one `%left` line, which is how POSIX.1-2024 XCU 2.9.3 gets "equal precedence and left associativity" (the lab asserts this on every shell family).

An `inputunit` is one of seven forms (`parse.y:435-524`):

| Alternative | Meaning |
| --- | --- |
| `simple_list simple_list_terminator` | A regular command line; `YYACCEPT` after storing `global_command`. |
| `comsub`, `funsub` | Special entries used only by the recursive parse of `$(...)` and `${ ...; }` (see below). |
| `'\n'` | An empty line; `global_command` is NULL. |
| `error '\n'` | Recovery: interactive shells `YYACCEPT` and continue, others `YYABORT`. |
| `error yacc_EOF`, `error YYEOF` | EOF after an error: sets status to `EX_BADUSAGE` (2) if it was 0. |
| `yacc_EOF` | EOF by itself, handled by `handle_eof_input_unit` (interactive `ignoreeof` logic). |

`simple_list_terminator` is only `'\n'` or `yacc_EOF` (`parse.y:1310`), which is the whole reason a line is the unit.
`echo one; fi` reaches `fi` while `yyparse` is still inside one `inputunit`, so the error is raised before `echo one` is ever returned.

Inside compound commands the grammar is richer.
`compound_list` is `newline_list list0` or `newline_list list1`, and `list1` allows `&&`, `||`, `&`, `;` and newline between operands (`parse.y:1262-1308`).
There a newline becomes a `;` connector, except while parsing a command substitution, where `command_connect` keeps `'\n'` (`parse.y:1299-1305`).
The top-level `simple_list1` is stricter: no newline is allowed after `&` or `;` (`parse.y:1394-1402`), because a newline there ends the unit.

The shape of the main nonterminals is the POSIX grammar of XCU 2.10.2 plus extensions:

- `pipeline` is `pipeline '|' newline_list pipeline`, plus `|&` which the action rewrites into `2>&1 |` by appending a duplicating redirection to the left command (`parse.y:1471-1495`).
- `pipeline_command` adds `BANG pipeline_command`, which toggles `CMD_INVERT_RETURN` with `^=` (`parse.y:1410-1415`), so bash 5.3 accepts `! ! cmd` as a double negation, although the POSIX grammar has a single `Bang`; and `timespec pipeline_command` for `time`.
- A bare `!` or `time` is accepted as a null command and the action "cheats" by pushing the terminator back through `token_to_read`, with a comment citing POSIX interpretation 267 (`parse.y:1422-1468`).
- `command` is a `simple_command`, a `shell_command` with optional trailing `redirection_list`, a `function_def`, or a `coproc` (`parse.y:837-861`).
- `shell_command` covers `for`, `case`, `while`, `until`, `select`, `if`, subshell, group, `((...))`, `[[...]]` and arithmetic `for`.
- `for` and `select` accept a brace body (`FOR WORD newline_list '{' compound_list '}'`, `parse.y:898`), a bash extension.
- `case_clause_sequence` accepts `;;`, `;&` and `;;&`, which set `CASEPAT_FALLTHROUGH` or `CASEPAT_TESTNEXT` on the pattern list (`parse.y:1237-1248`); POSIX.1-2024 adds `;&` but not `;;&`.
- `function_def` has four forms: `name () body`, `function name () body`, `function name body`, and `function name <newline> body` (`parse.y:1054-1062`).

`redirection` has 44 alternatives (`parse.y:532-801`), because each operator exists in three forms: bare, `NUMBER op`, and `REDIR_WORD op` for `{var}>file`; POSIX.1-2024 spells the last one `IO_LOCATION` and makes it optional.

### The tree

The parser's output is a `COMMAND` (`command.h`): a `type` from the 15-valued `enum command_type` (`cm_for, cm_case, cm_while, cm_if, cm_simple, cm_select, cm_connection, cm_function_def, cm_until, cm_group, cm_arith, cm_cond, cm_arith_for, cm_subshell, cm_coproc`), a `flags` word (`CMD_WANT_SUBSHELL 0x01`, `CMD_INVERT_RETURN 0x04`, `CMD_TIME_PIPELINE 0x80`, and others), a `line`, trailing `redirects`, and a union holding the type-specific struct.

Lists and pipelines are `cm_connection` nodes built by `command_connect (com1, com2, connector)` in `make_cmd.c`, where the connector is `;`, `&`, `|`, `AND_AND` or `OR_OR`.
Because `&&` and `||` are left associative, `a && b || c` becomes `((a && b) || c)`, a left-heavy tree.
`parse_and_execute` relies on this: its comment says "the parser sets up commands as left-side heavy" when it decides which node may skip a fork (`builtins/evalstring.c`).

`a; b; c &` is special.
`connect_async_list` walks to the last `;`-connected command and wraps only that one in the `&` connection, so only `c` is asynchronous (`make_cmd.c`, `connect_async_list`); POSIX.1-2024 XCU 2.9.3.1 requires exactly this, and the lab's `async` probe checks it by assigning a variable in the earlier part of the list.

A simple command is built incrementally: each `simple_command_element` prepends to a word list, and `clean_simple_command` reverses both the word and redirect lists when the command is complete (`make_cmd.c`, `clean_simple_command`; `parse.y:838`).
Words keep their flags (`W_QUOTED`, `W_HASDOLLAR`, `W_ASSIGNMENT`, `W_NOSPLIT`) so that expansion, which happens only at execution time, knows how each word was written (`command.h`; POSIX.1-2024 XCU 2.10.1 requires that word expansion not occur at parse time).

You can see the tree through the printer.
`bash --pretty-print` on this input (measured here, bash 5.3.15)

```bash
f() { if a;then b;elif c; then d;fi; }
x=1 y=2 cmd arg >o 2>&1 <in &&  ! t | u || v;w &
```

prints the function as `if a; then b; else if c; then d; fi; fi` inside `f () { ... }` and the second line as `x=1 y=2 cmd arg > o 2>&1 < in && ! t | u || v; w &`.
Two facts follow from the output: `elif` is stored as an `else` whose body is a nested `if` (`elif_clause` calls `make_if_command` recursively, `parse.y:1214-1220`), and no original whitespace or comment survives, because `declare -f` and `--pretty-print` print the tree, not the source.

### The lexer feedback that makes the grammar work

An LALR(1) grammar cannot tell `if` the keyword from `if` the argument, so bash does not ask the grammar.
`read_token_word` decides, using the previous token (`last_read_token`) and the one before it (`token_before_that`), which `yylex` maintains (`parse.y:3055-3094`).
The central pieces:

- `reserved_word_acceptable (toksym)` returns 1 for the tokens after which a reserved word may appear: newline, `;`, `(`, `)`, `|`, `|&`, `&`, `{`, `}`, `&&`, `||`, `!`, `((...))` (`ARITH_CMD`), `]]` (`COND_END`), `do`, `done`, `elif`, `else`, `esac`, `fi`, `if`, `then`, `time` and its `-p` and `--` options (`TIMEOPT`, `TIMEIGN`), `until`, `while`, `;;`, `;&`, `;;&`, `coproc`, the synthetic `$(` and `${` tokens (`DOLPAREN`, `DOLBRACE`), and token 0 at the start of input; it also returns 1 for a `WORD` whose preceding token was `function` or `coproc` (`parse.y:5899-5947`).
- `command_token_position (token)` is true after an assignment word, inside a redirection list that has not yet seen a command name (`PST_REDIRLIST`), or when `reserved_word_acceptable` holds and the token is not a case terminator (`parse.y:3157`).
- `CHECK_FOR_RESERVED_WORD` scans `word_token_alist` only if the word has no `$` and no quoting and `reserved_word_acceptable (last_read_token)` holds (`parse.y:3168`).
  The table has 22 entries in a full build: `if then else elif fi case esac for select while until do done in function time { } ! [[ ]] coproc` (`parse.y:2355-2387`); POSIX.1-2024 XCU 2.4 requires 16 of them and lists `[[ ]] function namespace select time` as optionally reserved.
- `special_case_tokens` handles the words whose reserved status depends on two tokens of history (`parse.y:3366-3489`): `in` after `for`, `case` or `select NAME`; `do` after `for NAME` with or without `;`; `esac` only when `esacs_needed_count` says a `case` is open; `{` after `function NAME` or `NAME ( )` (`PST_ALLOWOPNBRC`); `}` only when `open_brace_count` is positive; `-p` and `--` after `time`; and `]]` while `PST_CONDEXPR` is set.
  These implement POSIX rule 6 (third word of `for` and `case`) and rule 4 (`esac` terminates the case), which XCU 2.10.2 spells out as context rules rather than grammar productions.
- `case` patterns suppress everything: with `PST_CASEPAT` set, the macro breaks out for every reserved word except `esac`, and not even `esac` is reserved right after `|` or `(` (`parse.y:3177-3184`, which comments "Posix grammar rule 4" and "phantom Posix grammar rule 4").

Assignments follow the same pattern.
At the end of `read_token_word` the word is tested with `assignment ()`; if it is an assignment and `assignment_acceptable (last_read_token)` holds (command position and not inside a case pattern list, `parse.y:3163`), it is flagged `W_ASSIGNMENT|W_NOSPLIT` and returned as `ASSIGNMENT_WORD`, otherwise as `WORD` (an assignment-shaped word in argument position, outside a compound assignment, keeps only `W_ASSIGNMENT`; `parse.y:5787-5800`, with the token chosen at `parse.y:5846-5847`).
That is POSIX rule 7: the same text `a=b` is an assignment before the command name and an argument after it.
The lexer also sets `PST_ASSIGNOK` after a declaration builtin (`ASSIGNMENT_BUILTIN`), `eval` or `let`, so their arguments may contain assignment syntax such as `x=(1 2)`.

Aliases are expanded here too, before the grammar sees the word.
`alias_expand_token` runs when `expand_aliases` is on, the word is unquoted, and either `PST_ALEXPNEXT` is set (the previous alias ended in a blank) or `assignment_acceptable (last_read_token)` holds; it looks the word up, refuses an alias that is already `AL_BEINGEXPANDED`, and otherwise calls `push_string` and returns `RE_READ_TOKEN`, so `read_token` jumps to `re_read_token` and tokenizes the alias text instead (`parse.y:3249-3282`, `parse.y:3608`).
In POSIX mode the reserved-word check runs before alias expansion, because the standard says reserved words are not aliased in the usual sense (`parse.y:5754-5771`); outside POSIX mode reserved words are checked after alias expansion, so an alias can expand to `if` or `{`.
`expand_aliases` is off in non-interactive bash unless `shopt -s expand_aliases` turns it on, so `alias ok='echo hello'; ok` in a script file fails for two independent reasons (see Pitfalls).

### Command substitution is a recursive parse

Before bash 5.2, `$(...)` was found by scanning for the matching `)` while tracking quotes and a few keywords, and the body was parsed later at expansion time.
The 5.2 change log records the rewrite: "Rewrote the command substitution parsing code to call the parser recursively and rebuild the command string from the parsed command.
This allows better syntax checking and catches errors much earlier" (`bash-5.3 CHANGES`, section bash-5.2-alpha vs bash-5.1-release, item 3.c).
The mechanism is `parse_comsub` (`parse.y:4451-4670`):

- It saves the whole parser with `save_parser_state` into an `sh_parser_state_t` (`parse.y:7221`).
- It clears the flags that must not leak in (`PST_REGEXP`, `PST_EXTPAT`, `PST_CONDCMD`, `PST_CONDEXPR`, `PST_COMPASSIGN`, `PST_CASEPAT`, `PST_ALEXPNEXT`, `PST_SUBSHELL`, `PST_REDIRLIST`), then sets `PST_CMDSUBST|PST_EOFTOKEN|PST_NOEXPAND`.
- It sets `shell_eof_token = close` so the closing `)` acts as end of input, and sets `token_to_read = DOLPAREN` (or `DOLBRACE`) so the very first token `yyparse` sees is the synthetic one that selects the `comsub` alternative of `inputunit`.
  The grammar comment says these tokens are "never created by yylex; only set by parse_comsub and xparse_dolparen" (`parse.y:403-406`).
- It calls `yyparse ()` recursively, restores the saved state, and then regenerates the text with `print_comsub (parsed_command)` instead of keeping the original characters.
  If the printed text starts with `(` it inserts a space so `$( (cmd) )` cannot turn into `$((` arithmetic.
- If here-documents remain unread when the closing token arrives, it prints "command substitution: N unterminated here-document" as a warning and reads the bodies from the current input (`parse.y`, `parse_comsub`).
- A parse error inside a non-interactive shell does `jump_to_top_level (FORCE_EOF)`.

Two consequences were measured here.
On bash 5.3.15, `echo ran >m; echo "$(if)"` as one `-c` string creates no `m`, because the nested parse fails while the line is being read; on bash 3.2.57 `m` exists and the string even exits 0, because the `$(` body is parsed only when the substitution runs and its error does not fail the outer `echo` (the lab asserts both by version).
And `declare -f` prints the substituted text normalized: the function body `echo "$(  echo x ;  )"` prints as `echo "$(echo x)"` on 5.3.15 and verbatim on 3.2.57.

### Errors and recovery

`yyerror (msg)` ignores the Bison message and calls `report_syntax_error (NULL)` unless `PST_NOERROR`, then `reset_parser ()` (`parse.y:6724-6730`).
So a Bison "memory exhausted" (stack overflow) shows up as an ordinary `syntax error near unexpected token`.
`report_syntax_error` chooses among six messages (`parse.y:6833-6918`):

1. With a message argument: `parser_error (line_number, "%s", message)`.
2. `syntax error near unexpected token `%s'` using the current token, with ` while looking for matching `%c'` when `shell_eof_token` is set; non-interactive shells then print the offending line.
3. `syntax error near `%s'` from `error_token_from_text`, scanning back from the input index.
4. At EOF while `shell_eof_token` is still awaited: `unexpected EOF while looking for matching `%c'`.
5. At EOF inside a compound command: `syntax error: unexpected end of file from `%s' command on line %d` (or `from command on line %d` when the token has no name), using the `compoundcmd_lineno` stack.
6. Plain `syntax error: unexpected end of file` at EOF, or plain `syntax error` otherwise.

The exit status is `EX_BADUSAGE`, which is 2 (`bash-5.3 shell.h:56`), or `EX_BADSYNTAX` (257) when the parse was called from a builtin such as `eval` (`parse.y:6916`).
Message 5 depends on `compoundcmd_lineno`, an array of `MAX_COMPOUND_NEST + 1` (257) `{lineno, token}` records pushed by `set_compoundcmd_top` for `case select for if while until { ( [[` and popped by the grammar actions (`parse.y:357-358`, `5872-5894`).
The push saturates at 256 instead of failing, so the line number in that message becomes wrong for deeper nesting; the hard limit is the Bison stack (see the table).

`reset_parser` clears `parser_state`, the here-document queue (`need_here_doc`, `redir_stack[0]`), `esacs_needed_count`, `expecting_in_token`, the pushed alias strings and the current input line, and sets `token_to_read = '\n'` so the next read starts clean (`parse.y:3494-3539`).

### Here-documents in the parser

A `<<` redirection calls `push_heredoc (r)` from its grammar action; `push_heredoc` stores the pointer in `redir_stack[need_here_doc++]`, and when the queue is full it prints "maximum here-document count exceeded", sets the status to `EX_BADUSAGE`, calls `reset_parser` and `exit_shell` (`parse.y:3106-3117`).
The queue is `static REDIRECT *redir_stack[HEREDOC_MAX]` with `#define HEREDOC_MAX 16` (`parse.y:295`, `shell.h:172`).
The bodies are read later by `gather_here_documents`, which runs when the lexer returns the newline that ends the line (`parse.y:3650`) or when a `compound_list` or `simple_list` reduces (`parse.y:1265`, `1344`).
The lexing of delimiters and bodies is the next note's subject: [[The-Bash-Lexer-and-Here-Documents]].

### Where other shells differ in structure

- dash is a hand-written recursive-descent parser: `parsecmd` resets state and calls `list (1)`, which reads tokens until a newline (`TNL`) or EOF, runs `parseheredoc ()`, and returns one list per line; keyword and alias recognition are flags in the global `checkkwd` (`CHKKWD`, `CHKALIAS`, `CHKNL`) (`dash src/parser.c`, `parsecmd`, `list`).
  The same "one line, one unit" rule falls out of a different design.
- BusyBox ash descends from dash and keeps the same here-document structure, a `heredoclist` linked list of `struct heredoc` (`busybox shell/ash.c`, `struct heredoc`).
- mksh is hand-written in `lex.c` and `syn.c`, with a fixed array `heres[HERES]` and `#define HERES 10  /* max number of << in line */` (`mksh sh.h`); `syn.c` raises `yyerror (Tf_toomany, "<<")` when `herep > &heres[HERES - 1]` (`mksh syn.c`, around the `ishere` branch).
  Its pdksh sibling posh 0.14.1 has the same limit of 10, failing the 11th with "too many redirections" (measured in the shell matrix; its source was not read).
- yash keeps pending here-documents in a `plist_T pending_heredocs` list in its parser state (`yash parser.c`), not in a fixed-size array; the lab asserts that 17 work.
- zsh parses a `-c` string completely before running any of it (measured, below); its parser sources were not read for this note.
  posh 0.14.1 does the same for `-c` while still running a script file a line at a time (measured in the shell matrix).

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Here-documents per command line, bash | 16 (17th fails with "maximum here-document count exceeded", exit 2) | `bash-5.3 shell.h:172`, `parse.y:3108`; lab asserts 16 ok, 17 fails on bash |
| Here-documents per command line, mksh and posh | 10 (11th fails: mksh "too many <<s", posh "too many redirections", exit 1) | `mksh sh.h` `HERES`, `syn.c` check (master, as of 2026-11); measured in the shell matrix on mksh R59 2020/10/31 and R59 2025/04/26 and posh 0.14.1; lab asserts the 10/11 boundary on both |
| Here-document count in dash, zsh, ksh93, BusyBox ash, yash | no fixed count; the lab asserts 17 work | lab test, plus `dash parser.c` and `ash.c` linked lists |
| Compound-command line-number stack | 256 entries, push saturates | `bash-5.3 parse.y:357` |
| Bison initial and maximum stack | 200 and 10000 entries | `bash-5.3 y.tab.c:1704, 1715` |
| Maximum nesting of `{ ...; }` or `( ... )` | 4997 levels, 4998 fails (measured once here, bash 5.3.15, aarch64 macOS; not in the lab) | ad hoc bisection; consistent with two stack entries per level against `YYMAXDEPTH` 10000 |
| Grammar size | 63 terminal symbols, 40 nonterminals, 180 rules, 358 states | `bash-5.3 y.tab.c:1037-1051` |
| Reserved words | 22 in bash (full build), 16 required by POSIX.1-2024 | `bash-5.3 parse.y:2355-2387`; POSIX.1-2024 XCU 2.4 |
| Parser-state flags | 28 `PST_*` bits, `PST_CASEPAT` 0x000001 to `PST_FORCMD` 0x8000000 | `bash-5.3 parser.h` |
| Syntax error exit status, bash | 2 | `bash-5.3 shell.h:56`; lab asserts on bash |
| `parse.y` size | 7530 lines | `bash-5.3` tarball |

## Portability

Cells marked "lab" are asserted by `the-bash-parser.bats` for that shell family; "source" cells cite the file named; "-" means the lab makes no claim for that shell.

| Behavior | POSIX sh | bash 3.2 | bash 5.3 | zsh | zsh `--emulate sh` | dash | ksh93 | mksh | yash | posh | BusyBox ash |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `&&` and `\|\|` group left (lab) | left (XCU 2.9.3) | left | left | left | left | left | left | left | left | left | left |
| `a; b &` backgrounds only `b` (lab) | yes (XCU 2.9.3.1) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Redirection after function body applies at call (lab) | yes (XCU 2.9.5) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Reserved word needs command position and no quotes (lab) | yes (XCU 2.4) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Script file: lines before a syntax error line run (lab) | yes (XCU 2.3) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Same-line syntax error stops earlier commands (lab) | yes (XCU 2.10.2) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| `-c` string with newline runs line 1 before the error (lab) | yes (XCU 2.3) | yes | yes | no, whole string parsed first | no | yes | yes | yes | yes | no, whole string parsed first | yes |
| `-n` parses without executing (lab) | yes (XCU, set -n) | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes |
| Here-documents allowed on one command (lab) | none stated in the grammar | 16 | 16 | 17 or more | 17 or more | 17 or more | 17 or more | 10 | 17 or more | 10 | 17 or more |
| Names `if` command and line on EOF error (lab) | not specified | plain message | yes (5.3) | error, text differs | error, text differs | error, text differs | error, text differs | error, text differs | error, text differs | error, text differs | error, text differs |
| `$(` body parsed when the line is read (lab) | not specified | no | yes (5.2 and later) | no | yes | yes | no on 93u+, - on 93u+m | - | - | - | - |

GNU, BSD, macOS, BusyBox and uutils utilities are not involved: the parser is a property of the shell, and no utility parses shell grammar.
The macOS `/bin/sh` is bash 3.2.57 in POSIX mode, so it follows the bash 3.2 column with POSIX-mode alias and reserved-word ordering.

## Worked example

The lab is [lab](../labs/05-the-bash-parser/).
The probe script is `parser-probe.sh`; this excerpt is verbatim from it (the `assoc` and `async` modes):

```sh
  assoc)
    # Left grouping: (false && A) || B prints B; (true || C) && D prints D.
    # Right grouping would give false && (A || B) -> nothing, and true || (C && D) -> nothing.
    r1=$(false && echo A || echo B)
    r2=$(true || echo C && echo D)
    printf 'assoc=%s,%s\n' "$r1" "$r2"
    ;;
  async)
    # The assignment is the first and-or list: it must run in this shell, not in the background job.
    # If the whole list were asynchronous, x would still be unset when echo runs here and the line would read "x=".
    # The eval string keeps `a; b &` on one line, because shfmt rewrites separator layout outside a string.
    # shellcheck disable=SC2016 # $x must expand inside the eval text, after the assignment ran
    eval 'x=set; /bin/sleep 1 & echo "x=$x"'
    wait
    ;;
```

The tests that show "a line is the unit" are in `the-bash-parser.bats`:

```bash
@test "a script file runs the commands before a syntax error line" {
  printf 'echo one\nfi\n' >"$BATS_TEST_TMPDIR/two-lines.sh"
  run_lab "$BATS_TEST_TMPDIR/two-lines.sh"
  [ "$status" -ne 0 ]
  [ "${lines[0]}" = "one" ]
}

@test "a syntax error later on the same line stops the earlier commands from running" {
  run_lab_c "echo ran >'$MARK'; fi"
  [ "$status" -ne 0 ]
  [ ! -e "$MARK" ]
}
```

Output captured from running the probe under bash 5.3.15 (one run; the bats suite passed 13 of 13 under `LAB_SHELL=bash` on the same shell):

```text
assoc=B,D
x=set
def=absent call=hi
if then fi done
quoted-if=127
if,then,fi,
```

The first probe line is the grammar rule, `x=set` shows the first list element ran in the parent, `def=absent call=hi` shows the function's redirection was attached to the call, and the last three lines show reserved words used as plain arguments, a quoted `"if"` failing as a missing command (127), and `if then fi` as a `for` word list.

To see the tree, run the pretty printer on a file as shown in How it works.

## Pitfalls

> [!warning] Partial execution before a late syntax error
> Trigger: a script file, or a stream piped into `sh`, with a syntax error on line N.
> Symptom: lines 1 to N-1 have already run (files, network calls, deletions) when the error is reported, because POSIX.1-2024 XCU 2.3 requires each `complete_command` to execute before the next is parsed; the lab shows `one` printed before the error.
> Fix: put the body in a function and call it on the last line (`main "$@"; exit`), so the shell must parse the whole definition before anything runs; check scripts with `shellcheck` and `sh -n` before shipping; never `curl | sh` a script without a trailing integrity marker.

> [!warning] Alias defined and used on one line
> Trigger: `alias ll='ls -l'; ll` in a script or `-c` string.
> Symptom: `ll: command not found`; in bash 5.3.15 and 3.2.57, even with `shopt -s expand_aliases` on an earlier line, the same-line use is not expanded while the next line's is (measured here: `ok: command not found` on line 2, `hello` on line 3).
> Cause: aliases are expanded while tokens are read, and POSIX.1-2024 XCU 2.3.1 lets a change take effect "no later than the completion of the currently executing complete_command"; non-interactive bash also has `expand_aliases` off.
> Fix: use a shell function, or define the alias on its own earlier line and enable `expand_aliases` explicitly.

> [!warning] A missing `;` before `}`
> Trigger: `{ ls }` instead of `{ ls; }`.
> Symptom: `unexpected end of file`, because `}` after the word `ls` is not in command position (`reserved_word_acceptable (WORD)` is 0) and is read as an argument.
> Fix: terminate the last command in a group with `;` or a newline; the same rule applies to `then`, `do`, `fi` and `done`.

> [!warning] More than 16 here-documents on one command
> Trigger: generated code that attaches 17 or more `<<` redirections to one command line.
> Symptom: bash prints "maximum here-document count exceeded" and exits with status 2 (the lab asserts this for 17 on bash); mksh and posh fail at the 11th; dash, ksh93, yash and BusyBox accept them.
> Cause: `redir_stack` is a fixed array of `HEREDOC_MAX` entries, and `push_heredoc` refuses to grow it; NVD records an "out-of-bounds array access" in the redirection implementation in `parse.y` through bash 4.3 bash43-026 as CVE-2014-7186 ("the redir_stack issue").
> Fix: put each here-document in its own command, or write the data to a temporary file.

> [!warning] Treating `bash -n` as validation
> Trigger: `bash -n script.sh` in CI as the only check.
> Symptom: the script passes and still fails at run time; `eval`, `trap` and `$(...)` text inside variables is not parsed at all, and unknown commands, unset variables and wrong arguments are invisible (the lab shows `-n` runs no commands and reports only grammar errors).
> Fix: add ShellCheck, and run the code in a test with real inputs.

> [!warning] Reading `declare -f` or `--pretty-print` as the source text
> Trigger: diffing `declare -f` output against the file to detect changes.
> Symptom: `elif` shows as nested `else if`, comments and original spacing vanish, and on bash 5.2 and later `$(...)` bodies are re-printed (`$(  echo x ;  )` becomes `$(echo x)`), so output changes between bash versions.
> Fix: compare the files, and use `declare -f` only to inspect the parsed shape.

> [!warning] `eval` of a multi-line string is not atomic
> Trigger: `eval "$(printf 'cmd1\nfi\n')"`.
> Symptom: on bash 5.3.15 and 3.2.57, `cmd1` runs and then the syntax error is reported (measured here, status 2 and 1); dash exits the whole shell at the error because `eval` is a special built-in (XCU 2.8.1), and zsh and ksh93u+ run nothing.
> Fix: never build `eval` strings from partial data; validate by parsing in a throwaway subshell first.

> [!warning] Extensions that only bash parses
> Trigger: `function f { ...; }`, `! ! cmd`, `;;&`, `((...))`, `[[ ... ]]`, `{ ...; }` as a `for` body, `|&`, `&>`, or `coproc` in a script with a `#!/bin/sh` line.
> Symptom: `Syntax error` under dash or BusyBox ash (the macOS `/bin/sh` is bash 3.2 in POSIX mode and accepts some of them).
> Fix: use the POSIX forms (`f() { ...; }`, `if [ ... ]`, `case` with `;;`), and test under dash.

## Security and robustness

- Parsing is a code-execution boundary.
  Any text that reaches `eval`, `bash -c`, `source`, `trap`, `PROMPT_COMMAND` or the `$(` of an unquoted variable is parsed by this grammar, so separators, newlines, backticks and `$(` in data become commands.
  Pass data as arguments, quote it, and use `--` and `printf %q` where text must be re-parsed.
- Shellshock is a parser-boundary bug.
  NVD describes CVE-2014-6271 as bash through 4.3 "processes trailing strings after function definitions in the values of environment variables", executing attacker text when the shell imported a function; CVE-2014-7169 (the incomplete fix; NVD lists bash through 4.3 bash43-025 as affected) and CVE-2014-7186 (the `redir_stack` here-document out-of-bounds access in `parse.y`) followed.
  In bash-5.3, `parse_and_execute` has an `SEVAL_FUNCDEF` mode that rejects the input unless it parses to exactly one `cm_function_def`, with no remaining input (`parser_remaining_input`) and a name equal to the expected one (`builtins/evalstring.c`, "ignoring function definition attempt"); that is a post-parse validation of the tree, which is the right place for such a check.
- Parser limits are a denial-of-service surface.
  The yacc stack allows about 4997 nested groups before a (misleadingly worded) syntax error, memory per `COMMAND` is allocated for the whole unit before execution, and an unterminated quote or here-document keeps reading input.
  Bound the size of any untrusted script, and run it with resource limits.
- A truncated download parses as a shorter valid program.
  Because the executor starts as soon as the first `inputunit` is complete, `curl ... | sh` can execute a prefix that ends on a line boundary; wrap the program in a function called on the last line, so a truncated file is a syntax error and nothing runs.
- Error exit statuses are not security signals.
  Syntax errors give 2 in bash, dash, BusyBox ash and yash but 1 in zsh, mksh and posh and 3 in ksh93u+ (measured here and in the shell matrix); test for nonzero, not a specific value.

## The principal's view

The decision is which grammar your code commits to.
If the program must run on any POSIX system, write to the POSIX grammar of XCU 2.10 and validate it under dash and BusyBox ash, because those are the shells whose parsers reject what bash's richer grammar silently accepts.
If it can require bash, pin a minimum version in the script header and test on the oldest version you support, because the parser changed observably between 3.2 and 5.3: command substitution parsing (5.2), here-document handling, `time` and `!` as null commands, and diagnostics.
Treat "one line is one unit" as an operational property: structure long scripts so the first complete unit is harmless (a `main` function), because the shell will execute everything before the first syntax error.

The cost of learning this is paid back whenever someone claims a behavior is a "bug in bash": reading `parse.y` for ten minutes usually settles it.
The trade-off is that the real parser is tangled with the lexer and the global `parser_state`, so you cannot reuse it as a library; for linting use ShellCheck or `tree-sitter-bash`, for transformations use a real parser that preserves comments, and for new tools do not write more shell.
Switch to Python or another language when the logic needs structured data, because no amount of parser knowledge makes quoting and word splitting safe in a language whose syntax is decided by the previous token.

## Interview questions

> [!question] L5: What does this print, and why? `false && echo A || echo B; true || echo C && echo D`
>
> > [!success]- Answer
> > It prints `B` and then `D`.
> > `&&` and `||` have equal precedence and group to the left, so the first is `(false && echo A) || echo B` and the second is `(true || echo C) && echo D`.
> > A right-associative grammar would print nothing for both.
> > POSIX.1-2024 XCU 2.9.3 requires left grouping; bash declares `%left AND_AND OR_OR` in `parse.y`.
> >
> > Follow-up: where does `|` rank relative to `&&` in the bash grammar, and what does `a | b && c` group as?

> [!question] L5: A script has `echo one` on line 1 and `fi` on line 2. Does `one` print?
>
> > [!success]- Answer
> > Yes, when it runs as a file or from stdin: each `complete_command` executes before the next is parsed (POSIX.1-2024 XCU 2.3), so `one` prints and then the syntax error is reported.
> > If both were on one line (`echo one; fi`), nothing prints, because the unit is the line.
> > For `-c` strings with a newline, bash, dash and ksh93 print `one`, and zsh and posh do not, because they parse the whole string first.
> >
> > Follow-up: how would you restructure the script so nothing runs if any line has a syntax error?

> [!question] L5: Why is `{ ls }` a syntax error but `{ ls; }` is fine?
>
> > [!success]- Answer
> > Reserved words are recognized only in command position, and `}` after the word `ls` is not in command position, so it is an argument and the group never closes.
> > After `;` the previous token is `;`, for which `reserved_word_acceptable` returns 1.
> >
> > Follow-up: does `echo }` work, and why?

> [!question] L6: Predict the output (bash 5.3, a script file, `expand_aliases` on): line 1 `alias ok='echo hello'; ok`, line 2 `ok`.
>
> > [!success]- Answer
> > Line 1 prints `ok: command not found`, and line 2 prints `hello`.
> > The first line is parsed completely before `alias` runs, so the second `ok` is read as a plain word; line 2 is parsed after line 1 executed.
> > This follows from alias expansion happening in `read_token_word` (`alias_expand_token`) and from POSIX.1-2024 XCU 2.3.1.
> >
> > Follow-up: what changes if both lines are inside one function body?

> [!question] L6: Debug this script, `#!/bin/bash` then `shopt -s expand_aliases; alias gs='git status'; gs`, which fails: why, and what are two fixes?
>
> > [!success]- Answer
> > The `shopt` takes effect when it runs, but the line was parsed before it ran, and the alias definition and use are also on one line, so `gs` is never expanded.
> > Fix 1: put `shopt -s expand_aliases` and the `alias` on separate earlier lines, and use `gs` after them.
> > Fix 2: replace the alias with a function `gs() { git status; }`, which works on one line and in non-interactive shells.
> >
> > Follow-up: how would you tell which of the two causes you are hitting?

> [!question] L6: How does bash know that `in` is a keyword in `for x in a b` but an argument in `echo in`?
>
> > [!success]- Answer
> > The grammar does not decide it; `special_case_tokens` returns `IN` only when the last token was a `WORD` and the token before that was `FOR`, `CASE` or `SELECT`, or when `expecting_in_token` is set.
> > `echo in` has `WORD` before `in`, but the token before that is not `for`, `case` or `select`.
> > The same lexer feedback decides `do`, `esac`, `{`, `}` and `]]`.
> >
> > Follow-up: what breaks if the lexer returns `IN` for any unquoted `in`?

> [!question] L7: Explain what changed in bash 5.2 for command substitution and name one observable consequence.
>
> > [!success]- Answer
> > Bash stopped scanning for the matching `)` and began parsing the body with the real grammar via `parse_comsub`, which saves parser state, sets `shell_eof_token`, injects a `DOLPAREN` token and calls `yyparse` recursively, then re-prints the tree with `print_comsub`.
> > Consequences: syntax errors in `$(...)` are found when the line is read (earlier commands on the same line do not run), `declare -f` shows normalized substitution text, and leftover here-documents produce a warning.
> > The 5.2 change log records the rewrite.
> >
> > Follow-up: why does `parse_comsub` insert a space when the printed body starts with `(`?

> [!question] L7: Why is a here-document limit of 16 in bash a security-relevant number, and how would you test it?
>
> > [!success]- Answer
> > `redir_stack` is a fixed array; without a bounds check an input with more here-documents writes past it, which is the class of bug NVD records as CVE-2014-7186.
> > In 5.3 `push_heredoc` checks `need_here_doc >= HEREDOC_MAX`, reports the error, resets the parser and exits.
> > Test with generated input of 16, 17 and 100 here-documents, check that 17 gives status 2 and the message, and run the same generator under dash and mksh, whose limits differ (no fixed limit, and 10).
> >
> > Follow-up: what is the failure mode if a parser limit check calls `exit_shell` in an interactive shell?

> [!question] L7: A colleague wants to ship `curl https://example.com/install.sh | sh`; what does the parser's execution model imply, and what do you require?
>
> > [!success]- Answer
> > The shell executes each complete command as soon as it is parsed, so a connection that drops after any full line runs a prefix of the script; an error or kill at that point leaves a half-installed system.
> > Require the script to define `main` and call it as its last line, so a truncated file is a syntax error and nothing executes, and prefer download-then-verify-then-run.
> >
> > Follow-up: does `set -e` or a `trap` help if the truncation falls inside a function definition?

## Related

Prerequisites: [[Building-Bash-from-Source]]

Next: [[The-Bash-Lexer-and-Here-Documents]]

See also: [[Shell-Grammar]], [[Word-Expansion-in-subst-c]], [[Command-Execution-in-execute_cmd-c]], [[How-to-Write-a-Shell]], [[Debugging-Bash-with-lldb]], [[Aliases]], [[Pipelines-and-And-Or-Lists]], [[Compound-Commands]]

## Further reading

- POSIX.1-2024 XCU 2.3 Token Recognition, 2.4 Reserved Words, 2.8.1 Consequences of Shell Errors, 2.9 Shell Commands, 2.10 Shell Grammar: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the formal grammar and the nine context rules the bash lexer implements.
- GNU bash 5.3 source, `parse.y`, `eval.c`, `make_cmd.c`, `command.h`, `builtins/evalstring.c`, and `CHANGES`: https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz - the code this note cites; read `inputunit`, `read_token`, `special_case_tokens` and `parse_comsub` first.
- dash `src/parser.c`: https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c - the smallest complete shell parser in C, hand-written, one list per line.
- mksh `syn.c` and `lex.c`: https://raw.githubusercontent.com/MirBSD/mksh/master/syn.c - a third design with a different here-document limit.
- NVD CVE-2014-6271, CVE-2014-7169, CVE-2014-7186: https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271 - the parser-boundary vulnerabilities (function import and the `redir_stack` here-document bound).
