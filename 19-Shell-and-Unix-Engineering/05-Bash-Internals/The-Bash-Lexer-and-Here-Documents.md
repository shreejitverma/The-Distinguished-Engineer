---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-5.2.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-5.1.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-5.0.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-4.4.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-4.3.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-4.2.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-4.1.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-4.0.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-3.2.57.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/lex.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/parse.c"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2000-1134"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2026-44115"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2026-34152"
---

# The Bash Lexer and Here Documents

> [!summary] Claim
> Bash has no separate lexer pass: `yylex` pulls characters one at a time from a single line buffer, and when it is about to return a newline token it drains the here-document bodies that the grammar queued (at most 16), by reading raw lines from the same input stream until one equals the delimiter, so the body is plain text stored in the syntax tree and expanded only if and when the redirection runs.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the grammar action for `<<word` calls `push_heredoc`; the lexer carries on to the end of the line; at the newline token `gather_here_documents` calls `make_here_document`, which reads raw lines through `read_a_line` (not through the line buffer) until a line is exactly the delimiter (bash-5.3 parse.y, `gather_here_documents`; make_cmd.c, `make_here_document`).
- Rule: the delimiter is the word after quote removal if any part was quoted, in which case the body is literal; otherwise the body is stored raw and expanded at redirection time like a double-quoted string, with backslash-newline joining lines and `<<-` stripping leading tabs while reading (POSIX.1-2024 XCU 2.7.4).
- Trap: the body is consumed whether or not the command runs, the terminator must be alone on its line (a trailing blank swallows the rest of the script), and bash caps pending bodies at 16 per line with exit status 2.
- Portability: the core rules agree everywhere, but bash differs from the other shells, and from itself across releases, on `EOF)` inside `$(...)`, `)` in a body, a body inside an alias value, a 0x01 byte, and the cap on pending operators (16 in bash, 10 in mksh and posh, while dash, BusyBox ash, ksh93, yash and zsh accept 17).
- When not to use it: for a large or binary payload, for a template filled from untrusted values, or when the shell has to be portable to macOS `/bin/sh` and to dash and the construct leans on a bash extension.

## Mental model

```mermaid
flowchart TD
  IN["Input getter<br/>st_stdin, st_stream, st_bstream, st_string"] --> YG["yy_getc"]
  YG --> SG["shell_getc<br/>one line in shell_input_line<br/>pushed_string_list holds alias text"]
  SG --> RT["read_token and read_token_word<br/>operators, quotes, words, aliases"]
  RT --> YL["yylex<br/>keeps last_read_token and token_before_that"]
  YL --> GR["yyparse action for LESS_LESS WORD<br/>make_redirection, push_heredoc"]
  GR --> RS["redir_stack<br/>at most 16 pending"]
  RT -->|"newline token or end of a comment"| GH["gather_here_documents"]
  RS --> GH
  GH --> MH["make_here_document<br/>quoted delimiter or not"]
  MH --> RA["read_secondary_line then read_a_line<br/>raw lines straight from yy_getc"]
  YG --> RA
  RA -->|"line equals delimiter"| DOC["body text stored in the REDIRECT word"]
  DOC --> EX["at execution: redir.c heredoc_expand<br/>then here_document_to_fd"]
  EX --> FD["pipe or unlinked temp file<br/>installed as the descriptor"]
```

Reading the arrows: bytes reach `shell_getc` through `yy_getc`, which calls whichever getter the current input source installed; `shell_getc` reads a whole physical line into `shell_input_line` and hands it out a character at a time to `read_token`, which classifies operators, comments, newlines and words and feeds `yylex`.
When the grammar reduces `LESS_LESS WORD`, the action only queues the redirection on `redir_stack`; nothing is read yet, because the rest of the line still has to be tokenized.
The next newline token, or the end of a comment that runs to the end of the line, triggers `gather_here_documents`, and at that moment the line buffer is exhausted, so the underlying stream is positioned exactly at the start of the next physical line.
`read_a_line` then calls `yy_getc` directly (the second arrow from `yy_getc`), bypassing the line buffer, and stops at the delimiter line; the text becomes part of the syntax tree, and only when the redirection is executed does `heredoc_expand` expand it and `here_document_to_fd` turn it into a descriptor.

## How it works

### The input layer: one getter, four sources

`yy_getc` calls `bash_input.getter`, a function pointer that the current source installs with `init_yy_io` (bash-5.3 parse.y, `yy_getc`, `init_yy_io`).
There are four sources: `st_stdin` (an interactive shell reading through readline, `yy_readline_get`), `st_stream` (a stdio stream), `st_bstream` (a script file or standard input read through bash's own buffered stream in input.c) and `st_string` (`-c`, `eval`, `source` of a string, command substitution reparse).
For a non-interactive shell the script is read with `with_input_from_buffered_stream` (bash-5.3 shell.c, `set_bash_input`, and input.c, `with_input_from_buffered_stream`).
`fd_to_buffered_stream` sizes the buffer as the smaller of the file size and `MAX_INPUT_BUFFER_SIZE` (8192, or 8172 with bash's own malloc) when the descriptor is seekable, and as a single byte when it is not (bash-5.3 input.c, `fd_to_buffered_stream`).
A one-byte buffer is how bash meets the requirement that a shell reading a script from a pipe must not read ahead of a command that shares the descriptor (POSIX.1-2024 XCU `sh`, STDIN); for a seekable descriptor bash reads a block and, before it forks a child in `make_child` (except an asynchronous child whose standard input is already `/dev/null`), seeks back over the unread part with `sync_buffered_stream` (bash-5.3 jobs.c, `make_child`; input.c, `sync_buffered_stream`).
BusyBox ash and dash up to 0.5.12 do not do this and read ahead, which the lab shows with `cat` followed by a data line (lab `a script on standard input is not read ahead ...`).
dash 0.5.13 stopped reading ahead: it reads standard input byte-wise, seeks back when the descriptor is seekable, and uses tee(2) on a pipe (dash git, commits 5f094d0 "input: Read standard input byte-wise", b1864ee "input: Use lseek on stdin when possible" and 44b15ea "input: Use tee(2) for stdin pipe", all first released in v0.5.13).
dash has no version variable, so the lab tells the releases apart by `$'...'`, which arrived in the same release (776424a "parser: Add dollar single quote"); `set -o pipefail` is no marker, because Debian's 0.5.12-12 has it and still reads ahead (measured in the Debian image).

### The line buffer: `shell_getc`

`shell_getc` is the only function that turns the input into characters for the tokenizer, and it works one line at a time (bash-5.3 parse.y, `shell_getc`).
When `shell_input_line` is exhausted and no alias text is pending, it increments `line_number`, reads characters through `yy_getc` until a newline or end of file, and stores them in a buffer that grows in 256-byte steps; a buffer of 32768 bytes or more is freed before the next line so that one huge line does not pin memory.
It skips NUL bytes in file and stream input (`if (c == '\0') continue`; for string input a NUL ends the line as end of file), runs history expansion and history saving on the line when history is on, echoes the line to standard error for `set -v` (`echo_input_at_read`), and then appends the newline back to the stored line.
The one exception to the appended newline is a script that ends in a backslash at end of input, where bash adds a second backslash instead, because a newline would be eaten by the continuation logic.
Each call then returns the next character of `shell_input_line`.
If the caller passed `remove_quoted_newline` and the character is a backslash followed by a newline, `shell_getc` prints the PS2 prompt if needed, bumps `line_number`, and restarts the read, so a line continuation disappears before the tokenizer sees it (POSIX.1-2024 XCU 2.2.1 says the pair is removed before the input is split into tokens).
`shell_ungetc` writes the character back into the buffer, and `eol_ungetc_lookahead` holds a single character pushed back across a line boundary.
Two facts follow for here-documents.
First, because the buffer always holds exactly one line, the tokenizer can never have consumed anything of the next line when it returns a newline, so the stream is at a line boundary and `read_a_line` can take over without any bookkeeping.
Second, the buffer is also where alias text is spliced in, through `push_string` and `pop_string`, and that is why a here-document inside an alias value needed special code (see below).

### The token loop: `yylex`, `read_token`, `read_token_word`

`yylex` keeps a three-token history (`two_tokens_ago`, `token_before_that`, `last_read_token`) and calls `read_token` (bash-5.3 parse.y, `yylex`).
That history is the lexer's only memory of the grammar, and it is what makes bash's lexer context sensitive: `command_token_position`, `reserved_word_acceptable` and `assignment_acceptable` look at `last_read_token` and at the `PST_*` bits in `parser_state` (bash-5.3 parser.h) to decide whether a word may be a reserved word, an alias, or an assignment.
The grammar itself, and the reasons for the bits, belong to [[The-Bash-Parser]]; here only what the lexer reads from them matters.

`read_token` first returns a pushed-back token (`token_to_read`), handles a pending `[[ ... ]]` body, and then skips blanks with `shell_getc (1)`.
A `#` begins a comment unless the shell is interactive without `interactive_comments`; the comment is discarded up to the newline with `discard_until`, the newline is consumed, and control falls into the newline case.
A newline calls `gather_here_documents` if `need_here_doc` is non-zero, clears `PST_ALEXPNEXT`, `PST_ASSIGNOK` and `PST_CMDBLTIN`, and returns `'\n'` (bash-5.3 parse.y, `read_token`).
Because a comment goes through the same newline case, `cat <<EOF # note` reads its body correctly, and because comment text is discarded before any operator logic, a `<<` inside a comment queues nothing (lab `a pair of angle brackets inside a comment or a quoted string starts no here-document`).

A shell metacharacter starts operator recognition by peeking one character with `shell_getc (1)`; a doubled character forms `<<`, `>>`, `&&`, `||`, `;;`, `((`; `<` followed by `<` peeks once more for `-` (`LESS_LESS_MINUS`) or `<` (`LESS_LESS_LESS`, the here-string); `<&`, `>&`, `<>`, `>|`, `&>`, `&>>`, `|&`, `;&` and `;;&` are the other operators in `other_token_alist`.
Because the peek uses `shell_getc (1)`, a backslash-newline between the two angle brackets is removed first and `<\` newline `<EOF` is the operator `<<` followed by `EOF`; this matches POSIX.1-2024 XCU 2.2.1 ("The <backslash> and <newline> shall be removed before splitting the input into tokens"), dash and BusyBox ash (which use `pgetc_eatbnl` for the same step in their `parseredir`), mksh, yash and posh, while zsh and both ksh93 lines (u+ 2012 and u+m 1.0.10, which reports ``syntax error at line 2: `<' unexpected``) reject it with a syntax error (lab `a backslash-newline between the two angle brackets ...`; measured in the shell matrix, 2026-11).
Everything else goes to `read_token_word`.

`read_token_word` accumulates one word in the `token` buffer (496 bytes at first, growing by 512), tracking three flags that matter for here-documents: `quoted` (a backslash, single quote or double quote was seen), `dollar_present` and `all_digit_token` (bash-5.3 parse.y, `read_token_word`).
Quoted spans are read by `parse_matched_pair`, which counts nesting, handles `$(`, `${`, `$((`, `$[` and `$'` and `$"` recursively, and pushes the open quote on `dstack` so that nested code knows which quote it is in.
The result of a word is classified in this order: an all-digit word whose terminating character is `<` or `>` (or that follows `<&` or `>&`) is a `NUMBER` (the `IO_NUMBER` of POSIX.1-2024 XCU 2.10.1); `special_case_tokens` handles `in`, `do`, `esac`, `{`, `}`, `time -p` and `]]` by position; in POSIX mode reserved words are checked next, and then aliases are expanded (only for unquoted words, `expand_aliases` on, and a command-name position or `PST_ALEXPNEXT`); outside POSIX mode the reserved word check runs after alias expansion; a word of the form `{name}` followed by `<` or `>` becomes `REDIR_WORD` (the `IO_LOCATION` of POSIX.1-2024); everything else is `WORD` or `ASSIGNMENT_WORD`.
The `NUMBER` rule is why `echo 3<<EOF` redirects descriptor 3 and prints an empty line while `echo 3 <<EOF` prints `3` (lab `digits next to the operator ...`).
For a word that ends up as the delimiter, the `quoted` flag becomes `W_QUOTED` on the `WORD_DESC` (`the_word->flags |= W_QUOTED`), and that single bit is the whole "is any part of the delimiter quoted" decision.
Backquotes are the exception: the quoted span is read with `parse_matched_pair` but `quoted` is not set for `` ` `` (`if (character != '`') quoted = 1`), so a backquote in a delimiter does not turn expansion off; this was a bug fixed in bash 5.0 (bash-5.3 CHANGES, 5.0-alpha section, entry ssss).

### Aliases: the other user of the line buffer

When `alias_expand_token` finds an alias for an eligible word, it calls `push_string` with the alias value and returns `RE_READ_TOKEN`, so `read_token` jumps back to `re_read_token` and reads from the alias text (bash-5.3 parse.y, `alias_expand_token`, `push_string`).
`push_string` saves `shell_input_line` and its size, length and index in a `STRING_SAVER` on `pushed_string_list` and installs the alias text as the new line; `pop_string` restores them when `shell_getc` reaches the end of the alias text.
The alias being expanded carries `AL_BEINGEXPANDED` so that `alias ls='ls -l'` cannot recurse.
At the end of an alias value that does not end in a blank or metacharacter, `shell_getc` returns one extra space and sets `PST_ENDALIAS`, so the alias stays marked in use while its last word is tokenized; the condition list includes `heredoc_string == 0`, `(parser_state & PST_COMMENT) == 0` and no open quote, because this space must never be injected into a here-document body or a comment (POSIX.1-2024 XCU 2.3.1 allows but does not require the extra space).
A here-document whose body sits inside the alias value (`alias hd='cat <<EOF` newline `text` newline `EOF` newline `'`) has to read the body from the alias text, not from the input stream.
`gather_here_documents` sets `heredoc_string = expanding_alias () && (shell_input_line_index < shell_input_line_len)`, and `read_a_line` then calls `shell_getc (0)` instead of `yy_getc ()` when it is set (bash-5.3 parse.y, `gather_here_documents`, `read_a_line`).
That path was added in bash 5.3 (bash-5.3 CHANGES, 5.3-alpha section, entry xxxxx: "Fix parser to read here-document body from the current alias, if that's where input is being read from"); before it, the body was taken from the input stream after the alias use, which is what bash 3.2.57, 5.1 and 5.2 did when run by hand (bash 5.2.37 in the Debian image too: the line after the alias use became the body, and the alias's own body lines then ran as commands and the script exited 127; the lab asserts it in its bash arm, lab `a here-document written inside an alias value ...`).

### Queueing a here-document: the grammar action

The redirection productions in parse.y create a `REDIRECT` with `make_redirection (source, r_reading_until, redir, 0)` for `<<` and `r_deblank_reading_until` for `<<-` and then call `push_heredoc` (bash-5.3 parse.y, the `redirection` rules).
`push_heredoc` appends the pointer to the static array `redir_stack[HEREDOC_MAX]`; at the seventeenth pending entry it sets the exit status to `EX_BADUSAGE` (2), sets `need_here_doc` to 0, reports `maximum here-document count exceeded`, resets the parser and calls `exit_shell` (bash-5.3 parse.y, `push_heredoc`; shell.h `HEREDOC_MAX 16`; the same constant is in bash 3.2.57 parse.y).
That is an exit of the whole shell, not an error for one command, which the lab shows with 16 and 17 operators on a line (lab `a seventeenth pending here-document stops bash with status 2 ...`).
The count is of pending bodies, and `gather_here_documents` zeroes it, so two lines of 16 are fine in bash (lab `sixteen operators on one line work except in mksh and posh ...`).
mksh R59 and posh 0.14.1, both descended from pdksh, have a smaller cap: two commands on one line with ten operators between them run, and an eleventh stops the script with `too many <<s` (posh: `too many <<'s`) and status 1; Debian's mksh and posh also refuse more than ten redirections on one command (`too many redirections`) (measured in the shell matrix, 2026-11).
At this point the `REDIRECT` holds only the delimiter word and the `W_QUOTED` flag; the body is attached later.

### When the body is read: `gather_here_documents`

The standard fixes the moment: the lines after "the next NEWLINE token" are the body, and "any non-NEWLINE tokens (including more io_here tokens) that are recognized while searching for the next NEWLINE token shall be saved for processing after the here-document has been parsed" (POSIX.1-2024 XCU 2.3).
Bash implements "the next NEWLINE token" in the places where it can return one: the newline case of `read_token`, the grammar actions that finish a `simple_list`, a `compound_list` or a list inside a compound command (the `if (need_here_doc) gather_here_documents ()` lines in parse.y, for example in the `simple_list` and `compound_list` rules), and the end of input in `parse_command` (bash-5.3 eval.c, `parse_command`, which gathers after `yyparse` returns if anything is still pending).
The last case is why a script whose last line is `cat <<EOF` with no newline still runs the command with an empty body, with a warning in bash 4.0 and later and silently in bash 3.2.57, dash, ksh93u+ and zsh (hand-measured).
`gather_here_documents` loops over `redir_stack` in order, setting `PST_HEREDOC` and `here_doc_first_line = 1` around each call to `make_here_document`; the order is the order of the operators on the line, which is the POSIX requirement and the lab's `order` mode (lab `two operators on one line take their bodies ...`).
On a syntax error, `reset_parser` clears `need_here_doc` and `redir_stack[0]`, so a body whose command failed to parse is no longer collected as a body (bash-5.3 parse.y, `reset_parser`; what the shell then does with those lines is not exercised here).

### Reading the body: `make_here_document`, `read_secondary_line`, `read_a_line`

`make_here_document` works in four steps (bash-5.3 make_cmd.c, `make_here_document`).
It first decides `delim_unquoted = (temp->redirectee.filename->flags & W_QUOTED) == 0`.
It then forms the delimiter: if the word was quoted, `string_quote_removal` produces the text to compare; if not, the word is used as it is.
The code comment quotes the standard: "If any part of word is quoted, the delimiter shall be formed by performing quote removal on word".
Since bash 5.2 the quote removal is applied only when the word is marked quoted, which fixed a case where quote characters produced by a command substitution in the delimiter were removed (bash-5.3 CHANGES, 5.2-beta section, entry i).
Next it loops `read_secondary_line (delim_unquoted)`.
Finally it stores the accumulated text in `temp->redirectee.filename->word`, replacing the delimiter word, and keeps the delimiter in `here_doc_eof`.

`read_secondary_line` switches the prompt to PS2 and calls `read_a_line`; in an interactive shell with history on it adds each body line to the history list when `PST_HEREDOC` is set, which is how a pasted here-document stays one history entry (bash-5.3 parse.y, `read_secondary_line`, and bashhist.c, which uses `here_doc_first_line`).
`read_a_line` reads one line a character at a time and has four behaviours worth knowing (bash-5.3 parse.y, `read_a_line`):

- It reads with `yy_getc ()` (or `shell_getc (0)` when `heredoc_string` is set), so the body bypasses `shell_input_line`, history expansion, and the line buffer's NUL skip logic; it skips NUL bytes itself (`if (c == 0) continue`).
- When the delimiter was unquoted (`remove_quoted_newline` non-zero), a backslash followed by a newline is dropped, joining two physical lines into one logical line before the delimiter comparison; any other backslash is kept with the following character (`pass_next`), so the expansion code sees `\$`, `\\` and the rest later.
  This is POSIX.1-2024 XCU 2.7.4: the removal "shall be performed during the search for the trailing delimiter" and "the trailing delimiter is not recognized immediately after a `<newline>` that was removed by line continuation" (lab `a backslash-newline in an unquoted body joins lines ...`).
  With a quoted delimiter nothing is removed and the lines are verbatim.
- When the delimiter was unquoted, a CTLESC (0x01) or CTLNUL (0x7f) byte in the input is prefixed with CTLESC so that the later expansion treats it as data (`if (remove_quoted_newline && (c == CTLESC || c == CTLNUL)) line_buffer[indx++] = CTLESC`).
  These are bash's internal quoting bytes, and the quoting was added in bash 5.0 (bash-5.3 CHANGES, 5.0-alpha section, entry zzzz, "Fixed a bug with expanding 0x01 in an unquoted here-document"); the 3.2.57, 4.0, 4.1, 4.2, 4.3 and 4.4 sources have no such line in `read_a_line`, and bash 3.2.57 run by hand lost a 0x01 byte while keeping 0x7f (the lab asserts this in its bash arm, lab `a 0x01 byte in an unquoted body is lost by bash before 5.0 ...`).
- At end of file with characters already read, it appends a newline and returns the partial line, so a delimiter on the last line without a final newline still matches; with nothing read it returns NULL.

Back in `make_here_document`, each line is echoed to standard error if `set -v` is on (the delimiter line too, because the echo happens before the comparison), `line_number` is incremented unless the text came from an alias, and the line is compared with the delimiter.
For `<<-` the code first tests the line against the delimiter without stripping, because "to be compatible with some Bourne shells" a delimiter with no leading tab must match, then strips leading tabs (and only tabs) and compares again; stripped text is what goes into the document, so the tabs never reach the syntax tree (and `declare -f` shows the body without them).
A line matches when `STREQN (line, redir_word, redir_len) && line[redir_len] == '\n'`, that is, when it is the delimiter followed immediately by the newline: a trailing blank, or a trailing carriage return, makes it a different line (lab `a terminator line with a trailing blank is not a terminator ...`).
The comparison is on the physical line after continuation removal, so a script saved with CRLF line endings still terminates, because the carriage return is part of the delimiter word as well (measured by hand with bash 5.3.20, dash and zsh: the body and a following `echo` each carry a trailing carriage return).
If the loop ends because `read_secondary_line` returned NULL, `make_here_document` prints `here-document at line N delimited by end-of-file (wanted 'EOF')` through `internal_warning` and delivers what it has; the standard says "should, but need not" treat this as an error and its rationale records that historical shells treated end of input as the delimiter silently, and that "some shell implementations have changed to reporting an undelimited here-document as a syntax error" (POSIX.1-2024 XCU 2.7.4 and XRAT C.2.7.4).
Bash 3.2.57 has no such warning; bash 4.0 and later do (the 4.0, 4.1, 4.2, 4.3, 4.4 and 5.0 make_cmd.c all contain the message, 3.2.57 does not, and the bash-4.0-alpha CHANGES entry aaaa reads "Bash now prints better error messages for here documents terminated by EOF"; checked in the source trees, 2026-11).

There is one deliberate leniency in this loop: if the line starts with the delimiter, the parser is inside a command substitution (`PST_EOFTOKEN` with `shell_eof_token` set) and the rest of the line contains that closing character, bash pushes the rest back with `shell_ungets` and ends the document, with the same warning (the "Backwards compatibility here" branch).
So `$(cat <<EOF` newline `hi` newline `EOF)` works in bash, warns in 5.1 and later, is accepted silently by ksh93, mksh and posh, and is a syntax error in dash, BusyBox ash, yash and zsh (lab `a delimiter glued to the closing parenthesis ...`; the non-bash shells measured in the shell matrix, 2026-11).

### Inside `$(...)`: the history of a hard problem

POSIX.1-2024 XCU 2.3 says that for `$(` and the backquote form "if instances of io_here tokens are found nested within the substitution, they shall be parsed according to the rules of 2.7.4 Here-Document; if the terminating ')' or '`' of the substitution occurs before the NEWLINE token marking the start of the here-document, the behavior is unspecified".
The difficulty is that the shell must find the closing parenthesis while a body, which may contain unbalanced parentheses, sits in the middle.
Bash 3.2.57 found the end of `$(...)` with `parse_matched_pair`, a character scanner that counts parentheses and knows about quotes but not about here-documents, so a `)` inside the body ends the substitution early (lab `a close parenthesis inside a body inside a command substitution ...`: bash 3.2.57 and posh fail, everything else treats it as data).
The bash-4.1 NEWS entry reads "Here-documents within `$(...)` command substitutions may once more be delimited by the closing right paren, instead of requiring a newline", which implies an earlier release had dropped that form (which one was not checked), and bash 5.1 CHANGES lists "Changed here-document parsing to no longer allow the end of the here document to delimit a command substitution" (bash-5.3 CHANGES, 5.1-alpha section, entry ddd), although the 5.1 build measured here still accepts it with a warning.
The 4.4 and 5.1 sources contain a here-document-aware scanner in `parse_matched_pair` and `parse_comsub` (the `LEX_INHEREDOC`, `LEX_HEREDELIM`, `LEX_STRIPDOC` and `LEX_QUOTEDDOC` state bits, 14 occurrences of `LEX_INHEREDOC` in each parse.y), which 3.2.57 does not have.
Bash 5.2 rewrote the scanner: `parse_comsub` saves the parser state (`save_parser_state`, which includes `need_here_doc` and `redir_stack`), sets `PST_CMDSUBST|PST_EOFTOKEN|PST_NOEXPAND`, sets `shell_eof_token` to the closing character, zeroes the here-document state, and calls `yyparse` recursively; when it returns, it rebuilds the text with `print_comsub` and restores the state (bash-5.3 parse.y, `parse_comsub`; bash-5.3 NEWS, 5.2 section, entry c: "Rewrote the command substitution parsing code to call the parser recursively and rebuild the command string from the parsed command").
Any bodies still pending when the recursive parse returns produce `command substitution: N unterminated here-document(s)` and are then read from the current input stream, which is the 5.2 compromise for `EOF)`.
Those state bits are still defined (and printed by a debug helper) in the 5.2 and 5.3 parse.y, but nothing sets them any more; the recursive parser replaced the scanner.
A consequence of the rebuild is that the command substitution text stored in the word is the printed form of the parsed command, not the original characters.

### Delivery: expansion and the descriptor

Nothing so far has expanded the body.
At execution the redirection code in redir.c calls `heredoc_expand`, which returns the stored text unchanged if the word is marked `W_QUOTED`, and otherwise calls `expand_string_to_string (word, Q_HERE_DOCUMENT)` with `expanding_redir` set (bash-5.3 redir.c, `heredoc_expand`); the expansion rules themselves, including how `Q_HERE_DOCUMENT` differs from double quotes, are [[Word-Expansion-in-subst-c]]'s subject.
Because the text is stored raw, a here-document in a function body is expanded on every call (lab `a body inside a function is stored raw and expanded on every call`), and a here-document attached to a command that never runs is never expanded (lab `a body is read but not expanded when its command never runs ...`), which POSIX.1-2024 XCU 2.7.4 requires: "If the redirection operator is never evaluated ..., the here-document shall be read without performing any expansions".
`here_document_to_fd` then chooses the descriptor (bash-5.3 redir.c, `here_document_to_fd`):

1. An empty document opens `/dev/null`.
2. If the compatibility level is 50 or lower (`BASH_COMPAT=50`, `shopt -s compat50`), it goes to step 4; this check arrived in bash 5.2-rc1 (bash-5.3 CHANGES, 5.2-rc1 section, entry d).
3. If `document_len <= HEREDOC_PIPESIZE`, it creates a pipe, and on Linux (`F_GETPIPE_SZ`) falls back to step 4 if the pipe's capacity is smaller than the document; otherwise it writes the whole document into the pipe, closes the write end and returns the read end.
   `HEREDOC_PIPESIZE` defaults to `PIPESIZE`, which the build computes with `psize.c` by writing 128-byte chunks into a pipe until `SIGPIPE`, falling back to `PIPE_BUF` or 4096; FreeBSD builds are pinned to 4096, and a build that defines `HEREDOC_PIPEMAX` caps the value there (bash-5.3 redir.c, builtins/psize.c).
   Writing before any reader exists is safe only because the document fits in the pipe, so the shell cannot block.
4. Otherwise `sh_mktmpfd ("sh-thd", MT_USERANDOM|MT_USETMPDIR, ...)` creates a file with `O_CREAT|O_TRUNC|O_EXCL` and mode 0600 in `$TMPDIR` or the system temporary directory, the document is written, the file is reopened read-only, and then unlinked, so the descriptor is the only name left (bash-5.3 lib/sh/tmpfile.c, `sh_mktmpfd`).

Pipes for small documents came in bash 5.1 (bash-5.3 CHANGES, 5.1-alpha section, entry c: "Here documents and here strings now use pipes for the expanded document if it's smaller than the pipe buffer size, reverting to temporary files if it's larger"); bash 3.2.57 always uses a temporary file.
On the host used here the switch is exact: Homebrew bash 5.3.20 on macOS (arm64) delivered a body of 65536 bytes on a pipe and 65537 bytes on a file, and `BASH_COMPAT=50` forced a file for a five-byte body on bash 5.2 and 5.3 but not on bash 5.1, which has the pipe but not the compatibility check (hand-measured with `[ -p /dev/stdin ]`; the compatibility result is also lab `BASH_COMPAT=50 sends a small body ...`).
What the standard promises is only that it is "unspecified whether the file descriptor is opened as a regular file or some other type of file", and that portable applications "cannot rely on the file descriptor being seekable" (POSIX.1-2024 XCU 2.7.4); the descriptor-type comparison across shells is in [[Here-Documents]].

### How other shells place the same pieces

All the shells read here-documents with the same two-phase design that POSIX describes, and differ only in where they put the hook.
dash and BusyBox ash keep a linked list `heredoclist` (no cap on its length), `parsefname` appends to it after reading the delimiter word and sets the node type `NXHERE` when no part of the word was quoted, and `parseheredoc` runs when the parser sees a newline token (dash parser.c, `parsefname`, `parseheredoc`, `list`; BusyBox ash.c, `parseheredoc`); `parseheredoc` calls `readtoken1` with the delimiter and the strip-tabs flag in either single-quote syntax (`NHERE`) or double-quote syntax (`NXHERE`), and the delimiter check lives in a `checkend` label inside `readtoken1`.
dash and BusyBox ash save and restore `heredoclist` around a command substitution (`saveheredoclist` in the `parsebackq` block of `readtoken1` in dash parser.c), and call `parseheredoc` after the inner list, which is why `)` in a body is data there and `EOF)` is not accepted.
zsh queues `hdocs` records and, in `zshlex`, runs `gethere` for each when the token is a newline or end of input (zsh Src/lex.c, `zshlex`), which is why an unterminated body at end of input is accepted silently.
Bash's distinguishing choices are the fixed array of 16, the separate raw reader that bypasses the line buffer, and the `EOF)` leniency; mksh and posh also cap the queue (at 10, measured), and ksh93, mksh and posh share the `EOF)` leniency (measured in the shell matrix, 2026-11).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Pending here-documents per command line | 16; the 17th exits the shell with status 2 and the message `maximum here-document count exceeded`; mksh R59 and posh 0.14.1 stop at the 11th with `too many <<s` and status 1 | bash-5.3 shell.h `HEREDOC_MAX`, parse.y `push_heredoc`; bash 3.2.57 parse.y has the same constant and the same `push_heredoc`; lab `a seventeenth pending here-document stops bash ...`; mksh and posh measured in the shell matrix (2026-11) |
| Exit status for that error | 2 (`EX_BADUSAGE`) | bash-5.3 shell.h; lab |
| Bash script read buffer | smaller of file size and 8192 bytes (8172 with bash malloc) for a seekable script; 1 byte for a pipe | bash-5.3 input.c, `fd_to_buffered_stream`, `MAX_INPUT_BUFFER_SIZE` |
| Line buffer growth and shrink | grows in 256-byte steps; a buffer of 32768 bytes or more is freed before the next line | bash-5.3 parse.y, `shell_getc` |
| Here-document line buffer (`read_a_line`) | static, grows in 128-byte steps, never freed | bash-5.3 parse.y, `read_a_line` |
| Word token buffer | 496 bytes initially, grows by 512 | bash-5.3 parse.y, `TOKEN_DEFAULT_INITIAL_SIZE`, `TOKEN_DEFAULT_GROW_SIZE` |
| Pipe versus temporary file switch | `HEREDOC_PIPESIZE`, the build-time pipe capacity (4096 pinned on FreeBSD); pipe only if the Linux `F_GETPIPE_SZ` capacity also fits | bash-5.3 redir.c, builtins/psize.c |
| Switch point measured here | pipe at 65536 bytes, file at 65537 (macOS arm64, Homebrew bash 5.3.20, as of 2026-11) | hand-measured with `[ -p /dev/stdin ]`, not asserted by the lab |
| Linux default pipe capacity | 16 pages, 65536 bytes with 4096-byte pages | pipe(7) (as of 2026-11) |
| Compatibility level that forces a file | 50 or lower, bash 5.2 and later | bash-5.3 redir.c; lab `BASH_COMPAT=50 sends a small body ...` |
| Cost of a 50,000,000-byte body (1,000,000 lines of 49 characters) with output to `/dev/null`, quoted delimiter | bash 5.3.20 0.31 s, 244 MiB peak RSS; bash 3.2.57 0.24 to 0.25 s, 242 MiB; dash 0.5.13.5 0.32 to 0.33 s, 52 MiB; zsh 5.9.2 1.07 to 1.24 s, 482 MiB (3 runs each, one script file per row) | hand-measured with `/usr/bin/time -l`, macOS arm64 (as of 2026-11), not in the lab; wall time varies by about 2x between runs of the same shell, peak RSS does not |
| Same body, unquoted delimiter | bash 5.3.20 1.60 to 1.84 s, 244 MiB; bash 3.2.57 2.47 to 3.22 s, 242 MiB; dash 0.41 to 0.53 s, 115 MiB; zsh 1.33 to 1.57 s, 530 MiB (3 runs each) | same; bash's peak is the same with either delimiter, which is consistent with it being set while `make_here_document` accumulates the body in a buffer that grows by doubling; the extra time is consistent with `heredoc_expand` building an expanded copy; neither was profiled |
| Nesting of compound commands tracked by the lexer | 256 (`MAX_COMPOUND_NEST`) | bash-5.3 parse.y |

The memory figure is the number to remember when a script embeds a large here-document: bash peaked at about five times the body size with either delimiter, because the whole body is accumulated in a doubling buffer and held as raw text in the syntax tree before any command runs; a quoted delimiter saved about two thirds of the time in these runs, not peak memory.

## Portability

Two tables.
Every cell was either run on the macOS host (bash 3.2.57, 5.1, 5.2 and 5.3.20 builds, dash, ksh93u+ 2012, zsh 5.9.2), measured in the shell matrix images (Debian 13: dash 0.5.12, bash 5.2.37, mksh R59 2025/04/26, posh 0.14.1, ksh93u+m 1.0.10, BusyBox 1.37.0 ash; Alpine 3.22: yash 2.58.1, mksh R59 2020/10/31, BusyBox 1.37.0 ash, bash 5.2.37) by running the lab's scripts by hand (2026-11), or comes from the shell matrix that checked the sibling note on 2026-10-28, which is stated in the caption.

Lexer and reader behavior (lab file `heredoc-lexer.bats`):

| Shell | `<\` newline `<EOF` | 17 pending operators | 0x01 byte in an unquoted body | Here-document inside an alias value | Script on stdin read ahead |
|---|---|---|---|---|---|
| POSIX sh | joined (XCU 2.2.1) | no limit stated | not stated | alias value processed as if read from input (XCU 2.3.1) | must not (XCU `sh`, STDIN) |
| bash 3.2.57 (macOS `/bin/sh`, `/bin/bash`) | joined | status 2, message | lost; 0x7f kept | body taken from the input stream, not the alias | no |
| bash 5.1, 5.2 | joined | status 2, message | kept | same as 3.2.57 (hand-measured on source builds and Debian's 5.2.37) | no |
| bash 5.3 | joined | status 2, message | kept | works | no |
| zsh native and `--emulate sh` | syntax error | accepted | kept | works | no |
| dash | joined | accepted | kept | works | yes up to 0.5.12 (Debian, Alpine), no from 0.5.13 (macOS host, 0.5.13.6) |
| ksh93 | syntax error (u+ 2012 and u+m 1.0.10) | accepted | kept | works | no |
| mksh | joined | error at the 11th, `too many <<s`, status 1 | kept | works | no |
| yash | joined | accepted | kept | works | no |
| posh | joined | error at the 11th, `too many <<'s`, status 1 | kept | no alias builtin, so no alias | no |
| BusyBox ash | joined | accepted | kept | works | yes |

Command substitutions, unterminated bodies, and descriptor type (the last two columns and the unterminated column are from the sibling note's matrix run of 2026-10-28; the first two columns are lab `heredoc-lexer.bats`):

| Shell | `EOF)` closes a body in `$(...)` | `)` in a body in `$(...)` | Unterminated body at end of input | Descriptor at 400 B and 300000 B |
|---|---|---|---|---|
| POSIX sh | unspecified (XCU 2.3) | unspecified if the `)` precedes the body's newline (XCU 2.3) | "should, but need not" report an error (XCU 2.7.4) | unspecified (XCU 2.7.4) |
| bash 3.2.57 | accepted, silent | parse error | accepted, silent | file, file |
| bash 5.1, 5.2, 5.3 | accepted, warns | works | accepted, warns | pipe, file |
| zsh native and `--emulate sh` | syntax error | works | accepted, silent | file, file |
| dash | syntax error | works | accepted, silent | pipe, pipe (0.5.12) |
| ksh93 | accepted, silent (u+ 2012 and u+m 1.0.10) | works | accepted, silent | file, file |
| mksh | accepted, silent | works | error, status 1 | file, file |
| yash | syntax error, status 2 | works | error, status 2 | pipe, file |
| posh | accepted, silent | parse error | error, status 1 | file, file |
| BusyBox ash | syntax error, status 2 | works | accepted, silent | pipe, pipe |

Utilities: a here-document is shell syntax and no utility changes it; the lab uses `cat`, `wc`, `tr`, `od` and `awk` only as consumers or generators (`wc -c` pads its count on macOS and BSD, so the lab strips blanks before comparing), and GNU, BSD and macOS, BusyBox and uutils variants need no column.

## Worked example

Lab: [lab](../labs/05-the-bash-lexer-and-here-documents/).
The lab has a probe script and a bats file.
The probe's five modes are small, and each prints lines computed from what the shell did; here is the `lazy` mode, which shows that the body is read when the command is not executed and expanded only when it is.

```sh
  lazy)
    dir=$(mktemp -d) || exit 1
    marker=$dir/ran
    # shellcheck disable=SC2312 # touch is the observable side effect; its status is not used
    false && cat <<EOF
$(touch "$marker")
EOF
    if [ -e "$marker" ]; then echo "unexecuted: marker=present"; else echo "unexecuted: marker=absent"; fi
    # shellcheck disable=SC2312 # same side effect as above
    true && cat <<EOF >/dev/null
$(touch "$marker")
EOF
    if [ -e "$marker" ]; then echo "executed: marker=present"; else echo "executed: marker=absent"; fi
    rm -rf "$dir"
    ;;
```

Run the probe, here under bash 5.3.20 on macOS, once per mode:

```sh
for m in order lazy late delims nested; do echo "--- $m"; ./heredoc-lexer-probe.sh "$m"; done
```

Output captured from that run:

```text
--- order
first
second
--- lazy
unexecuted: marker=absent
executed: marker=present
--- late
x=1
x=2
--- delims
<<EOF -> expanded
<<\EOF -> literal
<<"EOF" -> literal
<<'EOF' -> literal
<<E"O"F -> literal
<<EO\F -> literal
--- nested
inner
outer
```

The bats file asserts those outputs and adds the per-family tests: the 16 and 17 operator limit, `EOF)` and `)` in a command substitution, the 0x01 byte, the alias body, the no-read-ahead rule, the unterminated body, and the descriptor type with and without `BASH_COMPAT=50`.
The suite was run only under `LAB_SHELL=/opt/homebrew/bin/bash` (bash 5.3.20), and all 21 tests passed; the arms for other shells were built from the hand measurements in the Portability section and from the sibling note's matrix, then corrected where running the same scripts by hand in the matrix images disagreed (ksh93u+m, the mksh and posh cap, `EOF)` in mksh, yash and posh), and the full suite has not yet been run under those shells.

## Pitfalls

> [!warning] A terminator that is not alone on its line swallows the script
> Trigger: `EOF ` with a trailing blank, an indented `EOF` under plain `<<`, or a delimiter followed by anything.
> Symptom: the commands after the here-document become body text, nothing after it runs, and bash 4.0 and later prints `here-document at line N delimited by end-of-file (wanted 'EOF')` on stderr while exiting 0 (lab `a terminator line with a trailing blank ...`).
> Fix: write the delimiter at column 0 with nothing after it, use `<<-` with tab indentation if indentation is wanted, and run `bash -n` and ShellCheck on generated scripts.

> [!warning] More than sixteen operators on a line kill the shell
> Trigger: generated code (a deployment tool, a heredoc-per-file installer) that writes seventeen or more `<<` operators before a newline.
> Symptom: `maximum here-document count exceeded` and exit status 2 from the whole shell, not from one command, in bash 3.2.57 through 5.3 (lab); dash, BusyBox ash, yash, zsh and ksh93 accept the same script, while mksh and posh already stop at the eleventh with `too many <<s` and status 1 (measured in the shell matrix).
> Fix: put at most 10 operators between newlines if mksh or posh may run the script (16 for bash alone), or write the payloads to files, or generate one command per line.

> [!warning] `EOF)` works in bash and fails in dash
> Trigger: `x=$(cat <<EOF` newline `body` newline `EOF)` written on macOS or with bash and run on Debian or Alpine.
> Symptom: dash reports `end of file unexpected (expecting ")")`, BusyBox ash `unexpected end of file (expecting ")")`, yash ``the here-document content is not closed by `EOF'``, and zsh a parse error, while bash accepts it (with a warning since 5.1, from the "Backwards compatibility here" branch of `make_here_document`) and so do ksh93, mksh and posh (measured in the shell matrix); POSIX leaves it unspecified (XCU 2.3).
> Fix: put the closing parenthesis on its own line after the delimiter line.

> [!warning] A `)` in a body breaks macOS `/bin/bash`
> Trigger: a body containing an unmatched `)` inside `$(...)`, for example a `case` pattern or a smiley, run with bash 3.2.57.
> Symptom: `syntax error near unexpected token ')'` and `EOF: command not found`, because the character scanner `parse_matched_pair` closes the substitution at the first unmatched `)` (lab `a close parenthesis inside a body ...`; bash 5.2 replaced the scanner, bash-5.3 NEWS, 5.2 section, entry c).
> Fix: move the body out of the substitution, quote the delimiter, or require a newer bash.

> [!warning] A here-document inside an alias value is mis-read before bash 5.3
> Trigger: `alias hd='cat <<EOF` newline `text` newline `EOF` newline `'`.
> Symptom: bash 3.2.57, 5.1 and 5.2 read the body from the script after the alias use, so the lines after `hd` become the body and the real body runs as commands (`inside: command not found`); bash 5.3 fixed it with `heredoc_string` (bash-5.3 CHANGES, 5.3-alpha section).
> Fix: use a function, which stores the body in the syntax tree, instead of an alias that contains a here-document.

> [!warning] Bash before 5.0 loses a 0x01 byte in an unquoted body
> Trigger: an unquoted here-document that carries a control-A byte, for example generated binary-ish text, on bash 3.2.57 or any 4.x release.
> Symptom: the byte disappears (the lab's `a 0x01 byte in an unquoted body ...` shows `a`, `b`, 0x7f, `c` with no 0x01); with a quoted delimiter nothing is lost.
> Fix: quote the delimiter, or avoid control bytes in text templates; bash 5.0 fixed it (bash-5.3 CHANGES, 5.0-alpha section, entry zzzz).

> [!warning] A script on standard input is read ahead by BusyBox ash and dash before 0.5.13
> Trigger: `curl ... | sh` or `sh < script` where a command in the script, for example `cat`, `read` or `ssh`, also reads standard input.
> Symptom: under bash, zsh, ksh93, mksh, yash, posh and dash 0.5.13 or later the command sees the following script lines; under BusyBox ash and dash 0.5.12 (the Debian 13 and Alpine 3.22 packages) it sees nothing and the shell then runs those lines as commands (lab `a script on standard input is not read ahead ...`); POSIX forbids the read-ahead (XCU `sh`, STDIN).
> Fix: give commands an explicit input (`</dev/null`, a file), and do not rely on a command consuming the script.

> [!warning] A large body costs about five times its size in memory, and an unquoted one several times the time
> Trigger: a 50 MB template embedded in a script, with `<<EOF` instead of `<<'EOF'` for the time cost.
> Symptom: bash 5.3.20 peaked at 244 MiB with either delimiter, and ran about five times longer with `<<EOF` (1.60 to 1.84 s) than with `<<'EOF'` (0.31 s) (hand-measured, Numbers and limits); the unquoted body is expanded into a new string before it is written.
> Fix: put large payloads in files, and quote the delimiter when no expansion is wanted.

## Security and robustness

An unquoted body is code: `$(...)`, backquotes and `${...}` inside it run when the redirection is evaluated.
Interpolating untrusted text into an unquoted here-document is command injection, and the 2026 advisories show the shape: CVE-2026-44115 (OpenClaw before 2026.4.22, published 2026-05-06) is an exec allowlist bypass in which "shell expansion hiding in unquoted heredoc bodies" runs unapproved commands, and CVE-2026-34152 (Coolify before 4.0.0-beta.471, published 2026-07-07) injects shell statements into deployment commands that are single-quote escaped but then sent "through SSH heredoc transport that preserves newlines" (both from the NVD records, retrieved 2026-11).
The defense is the same for both: a quoted delimiter for any body that must be literal, and data passed as arguments or files, never spliced into a template.
The parser is also a boundary: a tool that decides whether a command is safe by scanning for words must handle here-document bodies, which are separate lines that the line-oriented scan does not treat as commands, and which are code when the delimiter is unquoted.

Temporary files are the other risk.
CVE-2000-1134 records the original failure: several shells, including `sh` and `bash`, "follow symlinks when processing << redirects", so a local user could overwrite another user's file through a symlink attack (NVD record, retrieved 2026-11).
Current bash creates the file with `sh_mktmpfd`, which opens with `O_CREAT|O_EXCL` and a random suffix, `fchmod`s it to 0600, reopens it read-only and unlinks it immediately (bash-5.3 redir.c, `here_document_to_fd`; lib/sh/tmpfile.c, `sh_mktmpfd`), but it takes the directory from `$TMPDIR`, so a script that runs with an attacker-controlled `TMPDIR` writes its here-document there.
A body that carries a secret lands on disk in bash 3.2.57, in bash 5.2 or later with `BASH_COMPAT=50`, and in any bash once it exceeds the pipe capacity (64 KiB here), and stays in kernel pipe memory in bash 5.1 and later for small bodies; neither route puts the secret in `argv`, so a here-document is better than a command-line argument for a password but not a substitute for a pipe from a secret store.

Robustness comes down to four habits.
Quote the delimiter unless expansion is the point.
Keep the terminator at column 0 (or tab-indented with `<<-`) and the line otherwise empty; editors that strip or add trailing whitespace are the usual cause of a swallowed script.
Stay at 10 or fewer operators per line (bash stops at 17, mksh and posh at 11) and avoid bash-only leniencies (`EOF)`, here-documents in aliases) when the script has to run under dash or macOS `/bin/sh`.
Run `bash -n` (it reads here-documents the same way) and ShellCheck, which understands here-documents, before shipping generated shell.

## The principal's view

The decision is how much to ask of a here-document.
For a fixed text that has a few interpolated values, a quoted-delimiter template with explicit `printf` or `sed` substitution for the values is the robust choice, because it cannot become code.
For a configuration file, a SQL script, or a message that the shell must produce once, an unquoted here-document is the right tool, and its cost is reading the script with the awareness that every `$` in the body is live.
The trade-off is portability against convenience: the features that make here-documents pleasant in bash (the `EOF)` form, a body in an alias, 17 or more on a line, `<<<`) are exactly the ones that macOS `/bin/sh`, dash and BusyBox ash reject or break on, and the rules that all shells share are narrow enough to write down and test.
The recommendation is to write to the intersection (delimiter alone on its line, at most a handful per line, no body in an alias, no `)` or `EOF)` games inside `$(...)`), keep one lab per fact, and run the suite under dash and bash 3.2 as well as the current bash.
Change tools when the document is large (use a file or a stream, because bash held about five times the body size in memory with either delimiter), when it is binary (a here-document is text, NUL bytes are dropped by bash and the delimiter scan is line-oriented), or when the template needs logic (use a real template engine or a language with a library for it).
Studying the bash lexer is worthwhile for a further reason: it shows that "the parser reads the input" is not one pass, because here-documents force a second reader into the first, and the mistakes in implementing that coupling (the 16 cap, the alias bug, the `)` scanner, the 0x01 byte) are the same mistakes a new shell would make; [[How-to-Write-a-Shell]] takes the design side.

## Interview questions

> [!question] L5: What does this script print, and in what order?
>
> ```sh
> cat <<A; cat <<B
> one
> A
> two
> B
> ```
>
> > [!success]- Answer
> > It prints `one` and then `two`.
> > Both operators are on the first line, so the lexer queues two `REDIRECT`s on `redir_stack` and gathers their bodies, in order, when it reaches the newline.
> > The first body ends at the line `A`, and the second starts on the next line and ends at `B` (POSIX.1-2024 XCU 2.3 and 2.7.4).
> >
> > Follow-up: What changes if there are seventeen operators on that line?

> [!question] L5: Why does `false && cat <<EOF` still consume the lines up to `EOF`?
>
> > [!success]- Answer
> > Reading the body is a lexing step that happens at the newline token, long before any command runs.
> > The parser must find where the command ends, and that depends on finding the delimiter line.
> > Expansion is a separate step that happens only when the redirection is evaluated, so with `false &&` the body is read but never expanded.
> >
> > Follow-up: Where is the body stored between those two steps, and what does that mean for a function that contains a here-document?

> [!question] L6: Predict the output of `echo 3<<EOF` followed by a body line and `EOF`, then of `echo 3 <<EOF` with its own body and `EOF`.
>
> > [!success]- Answer
> > The first prints an empty line and the second prints `3`.
> > With the digit next to the operator, `read_token_word` ends the word at `<` while `all_digit_token` is true and returns `NUMBER`, so `3<<EOF` is a redirection of descriptor 3 and `echo` gets no argument.
> > With a blank between them the word `3` ends at the blank and is an argument, and `<<EOF` redirects standard input, which `echo` ignores.
> > This is POSIX.1-2024 XCU 2.10.1, rule 2, and the lab asserts it.
> >
> > Follow-up: What does bash do with `echo 3<<EOF` if the digits are quoted, as in `echo "3"<<EOF`?

> [!question] L6: Debug this script: the last command never runs and bash prints a warning on stderr. Why?
>
> ```sh
> cat <<EOF
> config
> EOF 
> run-job
> ```
>
> > [!success]- Answer
> > The terminator line is `EOF` followed by a blank, which is not a line that is only the delimiter, so `make_here_document` keeps reading and takes `run-job` as part of the body.
> > At end of input bash prints `here-document at line 1 delimited by end-of-file (wanted 'EOF')` and delivers the text, exiting 0, so nothing looks wrong except that `run-job` was printed by `cat` and never executed.
> > The fix is to remove the trailing blank; the comparison in `make_here_document` is a string compare of the delimiter followed by a newline.
> >
> > Follow-up: Why does a CRLF script not have this problem for the terminator, while still corrupting the data?

> [!question] L6: Why can the body of a here-document not be read by `shell_getc` like every other line?
>
> > [!success]- Answer
> > `shell_getc` serves the tokenizer: it removes backslash-newline pairs on request, feeds history expansion, skips NULs and splices alias text, none of which is correct for a body whose delimiter is quoted.
> > The body needs raw lines with different continuation rules (only for an unquoted delimiter) and a CTLESC and CTLNUL protection pass, so `read_a_line` calls `yy_getc` directly and tracks `line_number` itself.
> > The two layers line up because `shell_getc` holds exactly one line, so at a newline token the stream is at the start of the next line.
> >
> > Follow-up: When bash reads a body from an alias, which of those two paths does it use, and since which release?

> [!question] L6: Why does bash cap pending here-documents at 16, and what happens at 17?
>
> > [!success]- Answer
> > `redir_stack` is a fixed array of `HEREDOC_MAX` (16) pointers, a static allocation chosen for simplicity.
> > `push_heredoc` checks the count before adding, and on overflow sets the status to 2, reports `maximum here-document count exceeded`, resets the parser and calls `exit_shell`, so the whole shell exits.
> > dash and BusyBox ash use a linked list and zsh a linked list of `heredocs`, so they have no such cap; mksh and posh are stricter than bash and stop at the eleventh with `too many <<s` (measured in the shell matrix).
> >
> > Follow-up: How would you generate code that has to configure 40 files from one shell script without hitting it?

> [!question] L7: Why is `$(cat <<EOF` newline `x` newline `EOF)` accepted by bash, warned about since 5.1, and rejected by dash?
>
> > [!success]- Answer
> > POSIX leaves a `)` that precedes the newline of the here-document unspecified (XCU 2.3), so both choices are conforming.
> > Bash accepted it (the 4.1 NEWS says it was restored); since 5.2 the substitution is parsed recursively with `PST_EOFTOKEN`, and `make_here_document` has an explicit "Backwards compatibility here" branch that, when the delimiter is followed by the closing character, pushes the rest back with `shell_ungets` and ends the document, with the end-of-file warning.
> > dash's `parsebackq` saves `heredoclist`, parses the inner list and calls `parseheredoc` only on a newline, so the line `EOF)` is not a delimiter and the `)` is never reached.
> >
> > Follow-up: What would a portable rewrite look like, and what does bash 3.2.57 do with a `)` inside the body?

> [!question] L7: A 0x01 byte vanishes from an unquoted here-document on macOS but not on Linux with bash 5. Explain from the source.
>
> > [!success]- Answer
> > Bash uses 0x01 (CTLESC) and 0x7f (CTLNUL) internally to mark quoted characters during expansion, so any literal 0x01 or 0x7f in text that goes through expansion must be escaped first.
> > `read_a_line` in bash 5.0 and later does that for an unquoted delimiter by prefixing CTLESC; bash 3.2.57 and every 4.x release have no such code, so the expansion consumed the 0x01 as an escape marker.
> > The 0x7f byte survived in a hand run of 3.2.57, so the bug is specific to CTLESC, and it was fixed in 5.0 (CHANGES, 5.0-alpha section, entry zzzz).
> >
> > Follow-up: Which other path into the expansion code had to be fixed for the same reason, and how would you test for it?

> [!question] L7+: You are writing a new shell. Design its here-document support and list the failure modes you must handle.
>
> > [!success]- Answer
> > Queue the redirection at the operator, remember the delimiter and whether it was quoted, and read bodies only when the lexer is about to return a newline token; process queued bodies in order.
> > Read the body with a reader that bypasses the tokenizer's continuation handling, apply continuation only for an unquoted delimiter, strip leading tabs for `<<-` as lines are read and test the delimiter before and after stripping if you want to match Bourne shells, and store the body raw so that a function expands it per call.
> > Handle end of input with a diagnostic (the POSIX rationale recommends an error), a cap or no cap on the queue, nested substitutions with their own queue saved and restored, an alias value that contains a body, NUL and control bytes, and delivery through a pipe for small documents and an unlinked temporary file for large ones so the shell never blocks writing.
> >
> > Follow-up: Which of these does bash get wrong in some release, and what is the evidence in its CHANGES file?

> [!question] L7+: A script must run on macOS `/bin/sh`, Debian dash and Alpine BusyBox ash and also embed a 20 MB template. What do you do?
>
> > [!success]- Answer
> > Do not embed it: ship it as a file next to the script, or generate it, because the shells disagree on descriptor type, on reading ahead, and on how the body interacts with `$(...)`, and a 20 MB body costs about five times its size in memory in bash with either delimiter (hand-measured at 50 MB).
> > If it must stay inline, use a quoted delimiter, keep at most a few operators per line, avoid `EOF)` and aliases, and test under bash 3.2.57, dash and BusyBox ash.
> > Pass values with `sed` or `printf` against the literal template rather than expanding it.
> >
> > Follow-up: How would you check for a body that the unquoted form would have turned into code?

## Related

Prerequisites: [[The-Bash-Parser]]

Next: [[Word-Expansion-in-subst-c]]

See also: [[Here-Documents]], [[Token-Recognition]], [[Aliases]], [[Shell-Grammar]], [[Command-Substitution]], [[Bash-3-2-on-macOS]], [[Bash-Version-History]], [[How-to-Write-a-Shell]], [[Building-Bash-from-Source]], [[Command-Execution-in-execute_cmd-c]], [[Pipes-and-FIFOs]]

## Further reading

- POSIX.1-2024 XCU 2.3 Token Recognition and 2.7.4 Here-Document - https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the normative two-mode description of tokenizing and body parsing, with the `$(` clause that leaves `)` before the body's newline unspecified.
- POSIX.1-2024 XCU `sh`, STDIN - https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html - the no-read-ahead requirement that explains bash's one-byte pipe buffer.
- POSIX.1-2024 Rationale C.2.7.4 - https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html - why an undelimited here-document should be an error and what historical shells did.
- GNU bash 5.3 source: parse.y, make_cmd.c, redir.c, input.c, eval.c, CHANGES and NEWS - https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz - the implementation this note cites function by function, and the dated record of every here-document fix.
- GNU bash 3.2.57 source - https://ftpmirror.gnu.org/bash/bash-3.2.57.tar.gz - what macOS ships; the baseline for the `)` scanner, the missing warning and the tempfile-only delivery.
- dash parser.c - https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c - `heredoclist`, `parsefname`, `parseheredoc` and `checkend`, the linked-list design with no cap.
- BusyBox ash.c - https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c - the same design in the shell most containers use as `sh`.
- zsh Src/lex.c - https://raw.githubusercontent.com/zsh-users/zsh/master/Src/lex.c - `zshlex` and its `hdocs` gathering at newline and end of input.
- pipe(7) - https://man7.org/linux/man-pages/man7/pipe.7.html - the capacity that bounds the pipe delivery path.
- NVD CVE-2000-1134, CVE-2026-44115, CVE-2026-34152 - https://nvd.nist.gov/vuln/detail/CVE-2000-1134 - the symlink attack on here-document temporary files and two injection cases through unquoted bodies.
