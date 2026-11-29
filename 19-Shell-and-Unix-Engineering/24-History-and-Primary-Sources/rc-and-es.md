---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://plan9.io/sys/doc/rc.html"
  - "https://9fans.github.io/plan9port/man/man1/rc.html"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/doc/usenix-w93.ps"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/doc/es.1"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/doc/ERRATA"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/doc/TODO"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/README.md"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/CHANGES"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/initial.es"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/eval.c"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/var.c"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/except.c"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/split.c"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/parse.y"
  - "https://raw.githubusercontent.com/wryun/es-shell/master/es.h"
  - "https://github.com/wryun/es-shell/releases/download/v0.10.0/es-0.10.0.tar.gz"
  - "https://api.github.com/repos/wryun/es-shell/releases/latest"
  - "https://github.com/rakitzis/rc/archive/refs/heads/master.tar.gz"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
---

# rc and es

> [!summary] Claim
> rc removed the Bourne shell's habit of re-reading a variable's value by making every value a list of strings, and es kept that and added closures, lexical scope, exceptions, and a parser that rewrites shell syntax into calls on user-replaceable hook functions, at the price of being a different language that no POSIX tool, `system()` call, or `#!/bin/sh` script can use.

Part of [History and Primary Sources](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: in rc a variable holds a list of strings that is never re-scanned after substitution; es adds closures (`@ x { ... }`), `let` (lexical) versus `local` (dynamic) binding, exceptions, and rewrites `ls > f` into `%create 1 f {ls}` so each piece of shell syntax is a function you can replace.
- Rule: use a list when you mean several words and quote only to protect a syntax character or the empty string; in es capture the old hook with `let` before you spoof it, never with `local`.
- Trap: `(a b c)^(1 2 3)` is pairwise in rc (`a1 b2 c3`) and a cross product in es (nine words), and es imports functions, including `%`-hooks, from its environment at startup unless it is run with `-p`.
- Portability fact: neither shell is in POSIX and no shell in the vault's matrix is rc or es; the ideas survive as arrays, as native zsh not splitting unquoted expansions, and as `"$@"`, but `sh -c`, `system()`, and `#!/bin/sh` all mean a Bourne-family shell.
- When not to use it: any script that must run on someone else's machine, any CI step, and any code that other people must maintain with shellcheck, bats, and POSIX documentation; study rc and es for the design, run them only as a personal interactive shell or under Plan 9 from User Space.

## Mental model

```mermaid
flowchart LR
  subgraph B["Bourne sh: values are strings"]
    B1["x='a b'"] --> B2["expansion yields<br/>the text a b"]
    B2 --> B3["rescan: IFS split,<br/>pathname expansion"]
    B3 --> B4["argv: a, b"]
  end
  subgraph R["rc: values are lists"]
    R1["x=(a b)"] --> R2["list of two strings"]
    R2 --> R4["argv: a, b<br/>no rescan"]
  end
  subgraph E["es: syntax is sugar for calls"]
    E1["ls > f"] --> E2["parser rewrites to<br/>%create 1 f {ls}"]
    E2 --> E3["fn-%create<br/>default or user hook"]
    E3 --> E4["primitive $&create<br/>cannot be replaced"]
  end
  B4 -.->|"Duff 1990: drop the rescan,<br/>make variables lists"| R1
  R4 -.->|"Haahr and Rakitzis 1993:<br/>closures, hooks, exceptions"| E1
```

The top row is the Bourne shell: a variable holds one string, and substituting it produces text that the shell then splits on `IFS` and matches against file names, so a list has to be smuggled through a string and re-parsed.
The middle row is rc: `x=(a b)` stores two strings, substitution produces those two strings, and nothing looks at them again, so the only places that still split are the explicit backquote substitution and `eval`.
The bottom row is es, which keeps rc's lists and replaces the evaluator: the parser turns every construct into a call to a `%`-prefixed hook, the evaluator finds that hook as an ordinary variable named `fn-%create`, and the hook's default value is a primitive written in C that is reachable as `$&create` and can never be reassigned.
The dotted arrows are the design steps the two papers argue for, and each one costs compatibility, which is why none of POSIX, the Bourne lineage, or the matrix shells adopted them.

## How it works

### Two papers, one reaction to the Bourne shell

Tom Duff's rc paper names its first principle: "The most important principle in rc's design is that it's not a macro processor" (Duff, rc paper, section 28).
Input is scanned once by the lexer and parser, and the paper makes `eval` the single stated exception.
The Bourne shell breaks that rule because it needs to keep a list of arguments in a variable whose value is a string, so it re-reads the string after substitution.
Duff's fix changes the type of a variable: rc values are lists, written `path=(. /bin)`, so no re-reading is needed (rc paper, sections 5 and 28).
The cost, in his words, is "some conceptual complications": a notation for lists, two kinds of concatenation (`$a^$b` and `($a $b)`), and the distinction between `()` and `''` that "is confusing to novices".

The rc paper dates from 1990: the es paper cites it as "Tom Duff, Rc - A Shell for Plan 9 and Unix Systems, in UKUUG Conference Proceedings, pp. 21-33, Summer 1990".
The same es paper says that "In the fall of 1990, one of us (Rakitzis) re-implemented the Plan 9 command interpreter, rc, for use as a UNIX shell" (es paper, abstract).
The es paper itself is Paul Haahr and Byron Rakitzis, "Es: A shell with higher-order functions", 1993 Winter USENIX, January 25-29, 1993, San Diego, pages 53-62 of the proceedings.
Today es is maintained at github.com/wryun/es-shell; its README says the language "was derived from the Plan 9 shell, rc, and was influenced by functional programming languages, such as Scheme, and the Tcl embeddable programming language", and that the implementation "is derived from Byron Rakitzis's public domain implementation of rc" (es README.md).
The latest release is v0.10.0, published 2026-02-16 by the GitHub releases API, and the built binary reports `es version 0.10.0 15-Feb-2026` (as of 2026-11).

### rc: the data model

**Lists, the empty list, and the null string.**
Every rc variable is a list of strings, and a variable that has never been set is `()` (rc paper, section 5).
`empty=()` is a list of no strings and `null=''` is a list of one empty string, so `echo $#empty` prints 0 and `echo $#null` prints 1.
The paper's own remark is that "in Bourne's shell, they are indistinguishable", and the lab's `rescan.sh empty` mode proves it for POSIX shells: an empty variable and an unset variable both produce zero arguments unquoted and one argument quoted, with no way to tell them apart by counting.
Subscripts are `$path(2)` and `$path(2 1 2)` with no space before the parenthesis; `$#x` counts; `$"x` joins a list into one string with spaces; `$*` is the argument list and `$1` is a synonym for `$*(1)`.
I built Byron Rakitzis's rc from the master tarball (as of 2026-11) and observed `x=(How now brown cow); s=$"x; echo $#x $#s` print `4 1`, which matches the paper.

**Concatenation and free carets.**
`^` joins strings and distributes over lists.
The rule is: if both operands are lists of the same non-zero length they are joined pairwise, otherwise one operand must be a single string and is joined to each element of the other, and "Any other combination of operands is an error" (rc paper, section 7).
Duff's example is `echo (a b c)^(1 2 3)`, which is `echo a1 b2 c3`, and `cc $src^.c` with `src=(main subr io)`, which is `cc main.c subr.c io.c`.
rc inserts a caret for you between a word and a following `$`, backquote, or quote, and "If an unquoted word immediately following a `$` contains a character other than an alphanumeric, underscore or `*`, a `^` is inserted before the first such character" (rc paper, section 8), which is why `$stems.c` means `$stems^.c`.
Observed with rakitzis/rc master: `echo (a b c)^(1 2 3)` prints `a1 b2 c3`, `echo $src^.c` prints `main.c subr.c io.c`, and `echo (a b c)^(1 2)` fails with `rc: line 0: bad concatenation` and status 1.

**Quoting.**
There is one quote character, the apostrophe, and an apostrophe inside quotes is doubled (`'How''s your father?'`).
Duff's rule is "you use quotation marks when you want a syntax character to appear in an argument, or an argument that is the empty string, and at no other time" (rc paper, section 28).
There is no double-quote, no backslash escaping, and no distinction between `$*` and `$@`, because there is nothing to protect from re-splitting.
The cost of the Bourne rules shows up in the lab: `nesting.sh quote` single-quotes the string `it's` repeatedly the way a shell script must when it passes code through `eval` or `sh -c`, and the number of quote characters goes 1, 5, 17, 53, 161 and the string grows from 4 to 9, 26, 79, 240 bytes, about a factor of three per level.

**Patterns, the `~` builtin, and command substitution.**
A word containing `*`, `?`, or `[` is a pattern, and a pattern that matches nothing "stands for itself" rather than the empty list (rc paper, section 4).
Pattern matching happens after all other operations, so `x=/tmp echo $x^/*.c` matches `/tmp/*.c` (plan9port rc(1), Arguments and Variables).
`~ subject pattern ...` matches without any file-name expansion of the patterns, so unlike `[ ]` or `case` there is nothing to quote.
Command substitution is a unary operator on a braced command, `` `{ls -tr|sed 10q} ``, whose output is split on the characters of `$ifs`, default space, tab, newline; Duff made the backquote an operator precisely so nesting needs no escapes, writing ``size=`{wc -l `{ls -t|sed 1q}}`` where the Bourne form needs backslashes "exponential in the nesting depth" (rc paper, sections 9 and 28).
The lab reproduces that count: `nesting.sh bt DEPTH` builds the nested backquote form and the number of backslashes needed is 0, 0, 2, 8, 22, 52 for depths 1 to 6, because each level-j backquote pair needs 2^(j-2)-1 backslashes before each of its two backquotes, while the `$(...)` form needs none at any depth (POSIX.1-2024 XCU 2.6.3: "To specify nesting within the backquoted version, the application shall precede the inner backquotes with `<backslash>` characters").

**Control flow, status, and signals.**
`if(list) command`, `if not command`, `for(i in list)`, `while(list)`, `switch(word){case ...}`, `fn name {list}`, and `{list}` replace Bourne's keyword forms (rc paper, sections 12 to 17).
`if not` exists because the grammar has no `fi`: after `if(test -f junk) echo junk found` an interactive parser cannot know whether to run the command or print the continuation prompt, so Duff made the else a separate statement "that must immediately follow an if" and named it `if not` "as a reminder that something odd is going on" (rc paper, section 28).
Exit status on Plan 9 is a string, empty on success; `$status` for a pipeline is the component statuses joined with `|`, and a status containing only `0` and `|` characters is true (rc paper, section 11).
A function named after a signal, `fn sigint {...}`, is the handler, and `sigexit` fires when rc is about to exit (rc paper, section 22).
A function call saves `$*` and restores it on return, and an assignment before a command, `a=local echo $a`, lasts for that command only (rc paper, sections 17 and 24).

**Pipeline branching.**
`cmp <{old} <{new}` runs each braced command with its output on a pipe and substitutes a `/dev/fd/N` name for it; the plan9port page notes this "depends on the underlying operating system providing a file descriptor device tree at /dev/fd" (plan9port rc(1), BUGS).
The rc paper's reason for limiting the topology is that "Pipeline topologies more general than trees can require arbitrarily large pipe buffers, or worse, can cause deadlock" (section 10); [[McIlroy-and-Pipes]] covers why pipes behave that way.

**What Duff deleted.**
The paper lists what it dropped as redundant or marginal: the `${a=b}`, `${c-d}`, and `${e?error}` expansions, and the builtins `export`, `readonly`, `break`, `continue`, `read`, `return`, `set`, `times`, and `unset` (rc paper, section 28).
Running those names today is a plain error: rakitzis/rc master prints ``rc: cannot find `export'`` for both `export x` and `x=1; export x`.

**Environment.**
On Plan 9 the environment is a file system, `#e`, mounted on `/env`, with one file per variable whose "components terminated by zero bytes", and functions appear as `fn#name` (rc paper, section 23).
On Unix, the plan9port page says rc "creates an environment entry for each variable whose value is non-empty, and for each function", separates list components with SOH (001), and writes a function as "just the rc input that defines the function", named with the prefix `fn#` (plan9port rc(1), Environment).
Observed with rakitzis/rc master: after `fn greet { echo hi }; x=(1 2 3)`, `env` shows `fn_greet={echo hi}` and `x=1\0012\0013`, so that implementation spells the function prefix `fn_` rather than `fn#`.

**The parser.**
rc's parser is generated by yacc, which Duff says lets him "say precisely what the grammar is"; of the Bourne shell he writes that "nobody really knows what the Bourne shell's grammar is" and notes that in "the four most recent editions of the UNIX system programmer's manual" the manual page's grammar "does not admit the command who|wc" (rc paper, section 28).
Dialects diverge on `else`: rc.1 in rakitzis/rc says "The Tenth Edition rc does not have the else keyword. Instead, if is optionally followed by an `if not` clause" (rc.1, INCOMPATIBILITIES), while rakitzis/rc master itself rejects `if not` (`rc: line 2: syntax error near not`, observed) and accepts `if(~ a b) {echo no} else echo yes`.

**The IFS argument.**
Duff's security case is the strongest single paragraph in the paper.
`system` and `popen` run `/bin/sh -c`, which splits the command with `IFS`, so "an attacker can just set IFS=/ in his environment and leave a Trojan horse named usr or bin in the current working directory before running the privileged program"; rc "fixes this by never rescanning input for any reason" (rc paper, section 28).
POSIX closed most of that door a different way: the shell must set `IFS` to space, tab, newline when it is invoked (POSIX.1-2024 XCU 2.5.3).
The lab's `rescan.sh ifsenv` mode starts a child shell with `IFS=:` in its environment and counts the fields of an unquoted `a:b`; the shell matrix found posh 0.14.1 is the exception that inherits `IFS` and splits into two fields, which is why the test asserts `fields=2` for posh and `fields=1` for everything else.
See [[Field-Splitting-and-IFS]] and [[IFS-Attacks]] for the POSIX field-splitting algorithm (XCU 2.6.5) and the attack class.

### es: what changes and how the evaluator works

**Values are lists of terms, and a term can be a closure.**
`{ ... }` is a program fragment, `@ params { ... }` is a lambda, and `fn name params { body }` is "rewritten as assignments of lambdas to shell variables" so that `fn echon args {echo -n $args}` and `fn-echon = @ args {echo -n $args}` are the same (es paper, Variables).
Parameters bind one-to-one and "any leftovers are assigned to the last parameter", and missing parameters are null; I observed `fn rev3 a b c { echo $c $b $a }; rev3 1 2 3 4 5` print `3 4 5 2 1` and `rev3 1` print `1`, matching the paper.
`bindargs` in eval.c implements this: for each parameter it takes one argument unless it is the last parameter or the arguments run out, and with no parameter list it binds the whole list to `*`.
Lists are flat: "lists may not contain lists as elements ... all lists are flattened, as in rc and csh" because lists must be exec-style argument vectors (es paper, Interactions With Unix).

**Name resolution is a variable lookup.**
`eval()` in eval.c looks up `fn-` plus the command name with `varlookup2("fn-", name, binding)`; if that variable exists its value replaces the name and evaluation restarts, which is how a function, a lambda, a thunk, or a primitive all run the same way.
Only if there is no such variable does it check for an absolute path (and run `%run`) or call `pathsearch()`, which evaluates the `fn-%pathsearch` hook.
`initial.es` describes the mechanism: "Functions in es are simply variables named fn-name. When es evaluates a command, if the first word is a string, es checks if an appropriately named fn- variable exists" and `fn-echo = $&echo` makes `echo foo bar` become `$&echo foo bar` (initial.es, Introduction).
The same comment block adds that primitives are written `$&name` and "may not be reassigned".
The 0.10.0 binary I built reports 50 primitives from `echo <=$&primitives | wc -w` (configured `--without-readline`, so the readline and history primitives are absent).

**`let`, `local`, and `for` bind differently.**
`let (x = bar) { fn lexical { echo $x } }` creates a `Binding` chain that closures capture (`letbindings` and the `nLet` case in `walk` in eval.c), so the function keeps seeing `bar` after the `let` ends.
`local (x = baz) { fn dynamic { echo $x } }` uses `localbind`, which calls `varpush` on the global variable, runs the body, and calls `varpop`, so after the block `$x` is back to `foo`.
I observed exactly the paper's example: with `x = foo` first, `lexical` prints `bar` and `dynamic` prints `foo`.
`for` binds its loop variable lexically, and with several bindings loops in parallel, padding the shorter lists with empty values (es.1, For Loops; `forloop` in eval.c).
Lexically bound variables "are not exported into the environment, and never cause the invocation of settor functions" (es.1, Lexically Scoped Variables).
`whatis` shows the captured scope: `let (a=b) fn foo {echo $a}` then `whatis foo` printed `%closure(a=b)@ *{echo $a}`, close to the paper's `%closure(a=b)@ * {echo $a}`.

**Syntax is rewritten into hook calls.**
The comment block in initial.es lists the rewrites: `cmd1; cmd2` to `%seq`, `&&` to `%and`, `||` to `%or`, `! cmd` to `%not`, `cmd &` to `%background`, `cmd < file` to `%open 0 file {cmd}`, `cmd > file` to `%create 1 file {cmd}`, `cmd >> file` to `%append`, `cmd | cmd` to `%pipe {cmd1} 1 0 {cmd2}`, `$#var` to `<={%count $var}`, `$^var` to `<={%flatten ' ' $var}`, backquote to `%backquote`, here documents to `%here`, and `<{cmd}` to `%readfrom` (initial.es, Syntactic sugar).
The yacc grammar does the first step: `cmd ANDAND nl cmd` builds `mkseq("%and", ...)`, `'!' caret cmd` builds `prefix("%not", ...)`, and `cmd '&'` builds `prefix("%background", ...)` (es parse.y, rules `cmd` and `cmdsa`).
Every hook is bound in initial.es by a line such as `fn-%create = %openfile w` or `fn-%pipe = $&pipe`; the redirection hooks all reduce to `%openfile`, which takes an `fopen(3)`-style mode.
The paper's noclobber spoof replaces `%create` with a function that throws `error $file exists` when `test -f $file` succeeds and otherwise calls the primitive.
"The latter form is preferable because it allows multiple redefinitions of a function", meaning the spoof captures the previous hook in a `let`-bound variable rather than calling `$&create` directly (es paper, Spoofing).
Other spoofs in the paper: timing every pipeline stage by redefining `%pipe`, caching path lookups by wrapping `%pathsearch`, and writing the interactive loop itself in es as `%interactive-loop`; since 0.10.0 es ships such spoofs as "canonical extension" scripts in `share/`: autoload, cdpath, interactive-init, path-cache, status (es CHANGES, 0.9.2 to 0.10.0; the five `.es` files are present in the 0.10.0 tarball's `share/`).

**Settor variables.**
A variable named `set-foo` is called whenever `foo` is assigned or `local`-bound, receives the new value as arguments with `$0` set to the variable's name, and its return value becomes the stored value (initial.es, Settor functions; `callsettor` in var.c, called from `vardef0` and `varpush`).
initial.es uses them to keep `path` (a list) and `PATH` (a colon string) in sync: `set-path = @ { local (set-PATH = ) PATH = <={%flatten : $*}; result $* }` and the mirror `set-PATH`, each disabling its twin during the assignment "because otherwise there would be an infinite recursion".

**Return values and exceptions.**
A command's value is a list, not a byte, and `<=` fetches it: `echo <={hello-world}`.
The paper wrote this operator `<>`; the ERRATA says it "has been renamed <= to avoid conflicting with the posix-compatible definition of <> as open for reading and writing" (es ERRATA).
A pipeline's value is the list of its stages' statuses, so `true | false | true` is the list `0 1 0` (observed) and is true only if every element is.
Exceptions are lists whose first element names them; `throw` raises, `catch @ e args { handler } { body }` handles, and `break`, `return`, `exit`, `eof`, `error`, `signal`, and `retry` are interpreter-level uses (es.1, Exceptions; es paper, Exceptions).
In except.c, `throw()` pops every dynamic binding pushed since the handler was installed (`while (pushlist != handler->pushlist) ... varpop(pushlist)`) and then calls `siglongjmp(handler->label, 1)`, so a `local` binding is always undone when an exception unwinds through it; `fail()` builds the three-element list `error from message`.
`forloop` catches `break`, and lambda invocation in `eval()` catches `return`, which is why `break` and `return` are `throw` calls in initial.es.

**Environment export and import.**
es exports every user variable and function unless it is in `noexport`, and imports them again at startup, which is why "it becomes superfluous for a new instance of es, such as one started by xterm(1), to run a configuration file" (es paper, The Environment).
Names are mangled so only C-identifier characters appear: `Fconv` in conv.c passes a leading letter, later letters and digits, and any underscore not followed by another underscore, and writes anything else as `__` plus two lowercase hex digits (`"__%02x"`), so `fn-greet` is exported as `fn__2dgreet`, and `Nconv` undoes it; list elements are joined with control-O (`ENV_SEPARATOR` in es.h) and a literal control-O or control-N is escaped with control-N.
Observed: `env` shows `fn__2dgreet=@ name{echo hello $name}` and `fn__2dfoo=%closure(a=b)@ *{echo $a}` and `x=1\0172\0173`, and a child `es -c 'greet world; foo'` printed `hello world` and `b`.
The manual admits the limit: "Woe betide the environment string set by some other program to contain either the character control-o or the sequence control-n followed by control-o or control-n" (es.1, BUGS).
The `-p` flag exists "to help make scripts that don't break unexpectedly when the environment contains functions that would override commands used in the script" (es.1, options); the same flag is the security boundary discussed under Security and robustness.

**Splitting still exists, in one place.**
`split.c` implements `startsplit`, `stepsplit`, `endsplit`, and `fsplit`: a 256-entry `isifs` table built from the separator string, a `coalesce` flag that decides whether runs of separators make empty fields, and a special case where, without coalescing, an empty separator string splits into one field per character (`splitchars = !coalesce && *sep == '\0'` in `startsplit`).
It is used by `` `{...} `` and `` ``  sep {...} `` (`bqinput` in prim-io.c, coalescing), by the `%split` (coalescing) and `%fsplit` (non-coalescing) primitives in prim-etc.c, and by `importvar` in var.c to split an imported value on control-O, never by variable substitution.
`$ifs` defaults to space, tab, newline (`ifs = ' ' \t \n` in initial.es).

**Memory and recursion.**
Because closures can reference themselves, the authors argue that arena allocation and reference counting are inadequate, so es has a copying garbage collector of about 250 lines that took "roughly 4% of the running time" in 1993, and GC is disabled while the yacc parser runs because the root set cannot be identified there (es paper, Garbage Collection).
In C this shows up as `Ref(...)`/`RefEnd(...)` pairs everywhere and `gcdisable()`/`gcenable()` around `bindargs`.
The paper states es "is implemented in about 8000 lines of C", of which about 1000 are portability code (es paper, Implementation).
es is not tail recursive, "all function calls cause the C stack to nest", and the guard is `max-eval-depth`: `eval()` increments `evaldepth` and calls `fail("es:eval", "max-eval-depth exceeded")` once it reaches `maxevaldepth`, and initial.es sets `max-eval-depth = 640` (es eval.c and initial.es; limits in es.h are `MINmaxevaldepth` 100 and `MAXmaxevaldepth` 0xffffffff).
I observed a recursive function that consumes one list element per call succeed on a 50-element list and fail on a 700-element list with `caught error es:eval max-eval-depth exceeded`, and succeed on 700 once `max-eval-depth = 100000` was set.

**What does not cross a process boundary.**
"rich return values make sense from shell functions ... but cannot be returned from shell scripts or other external programs, because the exit/wait interface only supports passing small integers", and an exception raised in a subshell "cannot be propagated as one would like it to be: instead, a message is printed on exit from the subshell and a false exit status is returned" (es paper, Interactions With Unix).
Observed: `fork { throw myexc x y }` printed `uncaught exception: myexc x y` and `<={fork {...}}` returned 1.
The paper adds that two functions defined in one lexical scope no longer share that scope once exported, because each is serialized into a separate environment string.

### Where the ideas landed in Bourne-family shells

The lab measures what the Bourne family kept and what it did not, because that is the part you can still run.
Each behavior below is a probe in the lab; the portability section lists which shell does what.

- **Rescanning is the default.**
  An unquoted `$x` is split and globbed: with `x='*.txt'` and two matching files, `set -- $x` yields two arguments, `set -- "$x"` one (POSIX.1-2024 XCU 2.6.5 and 2.6.6).
  Native zsh is the exception and behaves like rc here, with no splitting and no globbing of expansion results; `zsh --emulate sh` restores the Bourne behavior.
- **`$*` versus `"$@"` is the distinction rc removed.**
  Unquoted `$*` and `$@` both re-split (POSIX XCU 2.5.2: "each of the non-empty fields shall be further split"), `"$*"` joins to one field, and only `"$@"` keeps three fields for three parameters.
  The lab's `rescan.sh split` shows `star=5 qstar=1 at=5 qat=3` for the parameters `a b`, `c`, `d e`, and `star=3 at=3` in native zsh.
- **Empty versus unset is not countable.**
  With `rescan.sh empty`, `e=` and an unset `u` both give 0 unquoted and 1 quoted.
  rc's `$#` tells `()` from `''`; the nearest portable tools are `${u+set}` and `${u-}` tests (see [[Null-versus-Unset]]).
- **`eval` is the macro processor.**
  Duff's own example works unchanged in POSIX shells: with `x='$y'` and `y=Doody`, a plain expansion gives `Howdy, $y` and `eval` gives `Howdy, Doody` (lab `rescan.sh eval`; see [[The-eval-Builtin]]).
- **Functions share one namespace and have no lexical scope.**
  An assignment inside a function is visible after it returns (lab `scope.sh leak` prints `x=inner`), so there is no `let`; only the positional parameters are saved and restored (POSIX.1-2024 XCU 2.9.5: the positional parameters and the special parameter `#` "shall be restored"), the same thing rc does for `$*`.
  See [[Functions-and-Scope]].
- **Replacing a command with a function is allowed, with limits.**
  Command search tries special built-ins before functions (XCU 2.9.1.4), and "the application shall ensure that [a function name] is not the name of a special built-in utility" (XCU 2.9.5), so you cannot spoof `eval`, `set`, `export`, `.`, or `exit` portably, while regular built-ins such as `pwd` can be shadowed and `command pwd` reaches the real one (lab `scope.sh override`).
  es lets you replace nearly everything because its hooks sit beneath the syntax.
  See [[Special-Built-ins-versus-Utilities]].
- **Functions in the environment exist in bash and it was an incident.**
  bash 5.3.15 exports `f` as `BASH_FUNC_f%%=() { ...` (observed with `export -f`) and imports it in the child.
  CVE-2014-6271 (Shellshock) is described by NVD, published 2014-09-24, as "GNU Bash through 4.3 processes trailing strings after function definitions in the values of environment variables, which allows remote attackers to execute arbitrary code via a crafted environment".
  See [[Shellshock]].

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| es default `max-eval-depth` | 640 evaluations | es initial.es, master (as of 2026-11) |
| es `max-eval-depth` bounds | minimum 100, maximum 0xffffffff | es.h, `MINmaxevaldepth` and `MAXmaxevaldepth` (as of 2026-11) |
| Recursion over a list in es 0.10.0 | 50 elements pass, 700 fail at the default, 700 pass at 100000 | measured here, es 0.10.0 built `--without-readline`, macOS arm64 |
| es environment separator, escape | control-O (0x0f), control-N (0x0e) | es.h `ENV_SEPARATOR`, `ENV_ESCAPE` |
| es exported name for `fn-greet` | `fn__2dgreet` (non-alphanumerics become `__` plus two hex digits) | conv.c `Fconv`, observed in `env` here |
| es primitives | 50 | measured here: `echo <=$&primitives` word count, es 0.10.0 without readline |
| es C code in 1993 | about 8000 lines, about 1000 of them portability | es paper, Implementation (1993) |
| es copying collector | about 250 lines, about 4% of running time | es paper, Garbage Collection (1993) |
| es 0.10.0 release | published 2026-02-16, version string 15-Feb-2026 | GitHub releases API and `$&version`, fetched 2026-11 |
| es binary, `gcc -g -O2`, no readline | 327456 bytes | measured here, macOS arm64, unstripped |
| rakitzis/rc binary, default `make` | 164624 bytes | measured here, macOS arm64, `EDIT=null`, unstripped |
| rc list separator in the Unix environment | SOH (001) | plan9port rc(1); observed in rakitzis/rc master |
| Nested backquote backslashes, depth 1 to 6 | 0, 0, 2, 8, 22, 52 | lab `nesting.sh bt`, asserted in `rc-and-es.bats` |
| Nested `$(...)` backslashes, any depth | 0 | lab `nesting.sh dollar` |
| Single-quote count after 0 to 4 quotings of `it's` | 1, 5, 17, 53, 161 | lab `nesting.sh quote` |
| Byte length after 0 to 4 quotings | 4, 9, 26, 79, 240 | lab `nesting.sh quote` |
| `IFS` at shell startup | space, tab, newline | POSIX.1-2024 XCU 2.5.3 |
| posh 0.14.1 `IFS` from environment | inherited, `fields=2` | shell matrix, 2026-10 |

## Portability

rc and es are not part of any column below; the table is about the Bourne-family shells that are, for the behaviors the lab probes.
"Run here" means I ran the probe by hand under that shell on macOS 27.3 arm64 (zsh 5.9.2, dash 0.5.13.5, ksh93u+ 2012-08-01, bash 3.2.57 and 5.3.15) and it printed the cell's value; "lab asserts" means the bats file asserts that value for that family and I did not run it; the matrix decides.

| Shell | `split`: `star qstar at qat` | `glob`: unquoted `*.txt` with 2 files | `ifsenv`: fields from env `IFS=:` | `bt`, `dollar`, `quote`, `scope` modes |
|---|---|---|---|---|
| POSIX sh | `5 1 5 3` (XCU 2.5.2, 2.6.5) | expands (XCU 2.6.6) | 1 (XCU 2.5.3) | same everywhere (XCU 2.6.3, 2.9.5, 2.9.1.4) |
| macOS bash 3.2.57 | run here: `5 1 5 3` | run here: 2 | run here: 1 | run here: same |
| bash 5.3.15 | run here: `5 1 5 3` | run here: 2 | run here: 1 | run here: same |
| zsh 5.9.2 native | run here: `3 1 3 3` | run here: 1 (`*.txt` kept) | run here: 1 (zsh does not import `IFS`) | run here: same |
| zsh `--emulate sh` | run here: `5 1 5 3` | run here: 2 | run here: 1 | run here: same |
| dash 0.5.13.5 | run here: `5 1 5 3` | run here: 2 | run here: 1 | run here: same |
| ksh93 | run here (u+ 2012): `5 1 5 3`; u+m lab asserts | run here: 2 | run here: 1 | run here: same |
| mksh | lab asserts `5 1 5 3` | lab asserts 2 | lab asserts 1 | lab asserts same |
| yash | lab asserts `5 1 5 3` | lab asserts 2 | lab asserts 1 | lab asserts same |
| posh | lab asserts `5 1 5 3` | lab asserts 2 | shell matrix: inherits, 2 | lab asserts same |
| BusyBox ash | lab asserts `5 1 5 3` | lab asserts 2 | lab asserts 1 | lab asserts same |
| rc (rakitzis/rc master) | run here: `$#*` is 3 for the arguments `a b`, `c`, `d e`; there is no `$@` | run here: `x='*.txt'; echo $x` prints `*.txt`, a bare `*.txt` expands | run here: `IFS` in the environment is ignored, `ifs` is a separate variable | not applicable |
| es 0.10.0 | run here: `$#*` is 3 for the same arguments; there is no `$@` | run here: `x = '*.txt'; echo $x` prints `*.txt`, a bare `*.txt` expands | run here: `IFS` in the environment is ignored, `ifs` is a separate variable | not applicable |

Utilities the lab calls: `mktemp -d`, `tr -cd`, `wc -c`, `env`, and `printf`.
`wc -c` pads its output with spaces on BSD and macOS, so `count_bytes` adds zero in arithmetic to normalize it (run here on macOS only; GNU, BusyBox, and uutils are not run here).
`env IFS=: SHELL -c ...` relies on `env` passing the variable through, which every `env` does.

Differences between the rc family members that matter more than any Bourne-family difference:

| Behavior | Duff rc (paper, plan9port) | rakitzis/rc master | es 0.10.0 |
|---|---|---|---|
| `echo (a b c)^(1 2 3)` | `a1 b2 c3` (paper, section 7) | `a1 b2 c3` (observed) | `a1 a2 a3 b1 b2 b3 c1 c2 c3` (observed; es.1: cross product) |
| mismatched list lengths in `^` | error (paper, section 7) | `bad concatenation`, status 1 (observed) | no error, product |
| `echo rm $dir/$file` with `dir=/tmp` and `file=()` | not run here | `rm /tmp/` (observed) | `rm`, the word vanishes (observed) |
| else branch | `if not` (paper, section 14) | `else`; `if not` is a syntax error (observed) | `if {c1} {b1} {c2} {b2} {else}` chain (initial.es uses it) |
| double quote | not a quote | not a quote (observed: `echo "a b"` keeps the quotes) | not a quote (observed: `echo "a b"` prints `"a b"`) |
| exit status | string (paper, section 11) | list of statuses for a pipeline (observed) | list of statuses (observed) |
| function in environment | `fn#name` | `fn_name={...}` (observed) | `fn__2dname=@ ...` (observed) |
| list separator in environment | SOH (001) | SOH (observed) | control-O (observed) |

## Worked example

The lab is [lab](../labs/24-rc-and-es/).
It does not run rc or es, because the matrix images do not have them; it measures the Bourne-family behaviors that motivated them, using the same probes on every shell.
The first excerpt is the part of `rescan.sh` that counts arguments and shows the pattern-matching rescan:

```sh
  split)
    set -- 'a b' c 'd e'
    # shellcheck disable=SC2048,SC2068,SC2086,SC2248 # the unquoted forms are the subject of this probe
    star=$(count $*)
    qstar=$(count "$*")
    # shellcheck disable=SC2068,SC2086,SC2248 # the unquoted form is the subject of this probe
    at=$(count $@)
    qat=$(count "$@")
    printf 'star=%s qstar=%s at=%s qat=%s\n' "$star" "$qstar" "$at" "$qat"
    ;;
  glob)
    dir=$(mktemp -d) || exit 1
    cd "$dir" || exit 1
    : >a.txt
    : >b.txt
    x='*.txt'
    # shellcheck disable=SC2086,SC2248 # the unquoted expansion is the subject of this probe
    set -- $x
    unquoted=$#:$*
    set -- "$x"
    printf 'unquoted=%s quoted=%s\n' "$unquoted" "$*"
    cd / || exit 1
    rm -rf "$dir"
    ;;
```

The second is the part of `nesting.sh` that builds nested backquotes and counts the backslashes it needed (the function that escapes one more level is shown first, then the mode that uses it):

```sh
# wrap_bt STRING: print STRING escaped so it can sit inside one more pair of backquotes.
wrap_bt() {
  rest=$1
  esc=
  while :; do
    case $rest in
      *["$bs$bt"]*)
        pre=${rest%%["$bs$bt"]*}
        rest=${rest#"$pre"}
        ch=${rest%"${rest#?}"}
        esc=$esc$pre$bs$ch
        rest=${rest#?}
        ;;
      *)
        esc=$esc$rest
        break
        ;;
    esac
  done
  printf '%s' "$esc"
}
```

```sh
  bt)
    cmd='echo x'
    level=1
    while [ "$level" -lt "$depth" ]; do
      cmd="echo $bt$(wrap_bt "$cmd")$bt"
      level=$((level + 1))
    done
    result=$(eval "$cmd")
    # shellcheck disable=SC1003 # tr takes the two-character set backslash-backslash
    slashes=$(count_bytes '\\' "$cmd")
    printf 'depth=%s backslashes=%s result=%s\n' "$depth" "$slashes" "$result"
    ;;
```

Expected output of the probes (captured under dash 0.5.13.5 on macOS arm64, 2026-11; every Bourne-family shell I ran printed the same lines except native zsh, which prints `star=3 qstar=1 at=3 qat=3` and `unquoted=1:*.txt quoted=*.txt`):

```text
$ sh rescan.sh split
star=5 qstar=1 at=5 qat=3
$ sh rescan.sh glob
unquoted=2:a.txt b.txt quoted=*.txt
$ sh rescan.sh empty
empty-unquoted=0 empty-quoted=1 unset-unquoted=0 unset-quoted=1
$ sh rescan.sh eval
plain=Howdy, $y evaled=Howdy, Doody
$ sh rescan.sh ifsenv sh
fields=1
$ sh nesting.sh bt 1
depth=1 backslashes=0 result=x
$ sh nesting.sh bt 2
depth=2 backslashes=0 result=x
$ sh nesting.sh bt 3
depth=3 backslashes=2 result=x
$ sh nesting.sh bt 4
depth=4 backslashes=8 result=x
$ sh nesting.sh bt 5
depth=5 backslashes=22 result=x
$ sh nesting.sh bt 6
depth=6 backslashes=52 result=x
$ sh nesting.sh dollar 6
depth=6 backslashes=0 result=x
$ sh nesting.sh quote 4
level=0 bytes=4 quotes=1
level=1 bytes=9 quotes=5
level=2 bytes=26 quotes=17
level=3 bytes=79 quotes=53
level=4 bytes=240 quotes=161
roundtrip=it's
$ sh scope.sh leak
x=inner
$ sh scope.sh posparams
in=changed
after=orig1 orig2
$ sh scope.sh override
function=spoof bypass=directory
```

The bats suite asserts these lines, per shell family where they differ, and it passed 12 of 12 tests under `LAB_SHELL` set to dash (one run).

To see the same ideas in the languages themselves, build them in a scratch directory.
These are the observed results of such a build, not lab output.

```text
# es 0.10.0, built with ./configure --without-readline && make
es> let (x = bar) { fn lexical { echo $x } }
es> local (x = baz) { fn dynamic { echo $x } }
es> lexical
bar
es> dynamic
foo
es> echo (a b c)^(1 2 3)
a1 a2 a3 b1 b2 b3 c1 c2 c3
es> echo <={true | false | true}
0 1 0

# rakitzis/rc master, built with make
rc> echo (a b c)^(1 2 3)
a1 b2 c3
rc> echo (a b c)^(1 2)
rc: line 0: bad concatenation
```

## Pitfalls

> [!warning] Pairwise versus cross-product concatenation
> Trigger: porting `cc $src^.c` or `echo $dirs^/$files` between rc and es, or trusting a snippet from the rc paper in es.
> Symptom: rc joins equal-length lists pairwise and errors on a length mismatch; es joins every pair, so `(a b c)^(1 2 3)` becomes nine words, silently.
> Related symptom: in es an empty list on either side of `^` makes the whole word vanish, so `rm $dir/$file` with `file=()` runs `rm` with no operand, where sh and rakitzis/rc both pass `/tmp/` (all observed).
> Fix: make one side a single word before concatenating, or loop with `for`; the es manual documents the product (es.1, Concatenation) and the rc paper documents the pairwise rule (rc paper, section 7).

> [!warning] Spoofing a hook with local instead of let
> Trigger: `local (create = $fn-%create) fn %create fd file cmd { ... $create $fd $file $cmd }` in es.
> Symptom: the hook is defined globally but `$create` exists only inside the `local` block, so on the next redirection `$create $fd $file $cmd` expands to `1 /dev/null {...}` and es tries to run a command named `1`; observed: `spoof-called /dev/null` then `1: No such file or directory`.
> Fix: capture with `let (create = $fn-%create)`, which closes over the old hook and is not exported; this is the pattern in the es paper's Spoofing section.

> [!warning] es imports functions and hooks from its environment
> Trigger: running `es` with an environment you do not control, for example from a service manager, a CGI-like wrapper, or `sudo` configurations that keep variables.
> Symptom: a variable such as `fn__2dls=@ *{echo pwned}` replaces `ls` and a variable `fn__2d__25pathsearch=@ *{result /bin/echo}` replaces command search; I observed `env 'fn__2d__25pathsearch=@ *{result /bin/echo}' es -c 'ls pwned-args'` print `pwned-args`, and with `-p` the real `ls` ran.
> Fix: start scripts with `es -p`, which is documented as "Don't initialize functions from the environment" (es.1), or clear the environment first; never run es from a privilege boundary with an inherited environment.
> The class of bug is the same as CVE-2014-6271 in bash, though the mechanism differs: in my probe the injected es function ran only when its name was invoked, while the bash bug executed trailing text during import (NVD).

> [!warning] Exceptions and rich values stop at fork
> Trigger: `throw` inside `fork { ... }`, a pipeline stage, or a script run as a separate es process, expecting a `catch` in the parent to see it.
> Symptom: the child prints `uncaught exception: ...` and exits false; the parent sees status 1, not the exception (es paper, Interactions With Unix; observed).
> Fix: catch inside the child, convert to an exit status, or restructure so the throw and the catch are in one process.

> [!warning] Recursion instead of loops
> Trigger: a tail-recursive es function over a long list, the style the paper's `echo-nl` example invites.
> Symptom: `es:eval max-eval-depth exceeded` at the default 640 (observed at 700 elements), and C stack growth if you raise the limit far enough, because "all function calls cause the C stack to nest" (es paper, Garbage Collection and Implementation).
> Fix: use `for` and `while`, or raise `max-eval-depth` deliberately; the es TODO file lists "Make es tail recursive" as an open bug.

> [!warning] Line-by-line translation of a Bourne script
> Trigger: mechanically rewriting `export`, `read`, `set --`, `$@`, `[ -f x ]`, `${x:-d}` for rc.
> Symptom: ``rc: cannot find `export'`` (observed) and parse errors, because Duff removed those builtins and expansions (rc paper, section 28); rc also has no `[`-free test, so scripts call `test` as an external program.
> Fix: translate by semantics: lists for `"$@"`, `~` for `case`, `for(i)` for `for i`, and `` `{...} `` for command substitution; do not port by token.

> [!warning] Functions and here documents in plan9port rc
> Trigger: a here document inside an rc function under plan9port.
> Symptom: plan9port rc(1) lists it among known bugs: "Functions that use here documents don't work", and using `~` to check `$status` changes `$status`.
> Fix: write the data to a file or a variable, and save `$status` into a variable before testing it with `~`.

> [!warning] Unquoted expansion in a POSIX shell
> Trigger: `rm $file` or `set -- $x` where the value contains spaces or `*`.
> Symptom: the lab's `rescan.sh glob` shows `x='*.txt'` becoming two file names, and `rescan.sh split` shows `$*` turning three parameters into five words.
> Fix: quote every expansion, use `"$@"`, `set -f` when you want no globbing, or use an array in a shell that has them; the failure that rc was designed to avoid is the default in sh (see [[Field-Splitting-and-IFS]] and [[Pathname-Expansion]]).

> [!warning] Nested backquotes
> Trigger: composing command substitutions with backquotes, or generating them from another script.
> Symptom: the number of backslashes needed doubles per level (0, 0, 2, 8, 22, 52 for depths 1 to 6, from the lab), and a missed one changes which command runs.
> Fix: write `$(...)`, which POSIX requires every shell to nest without escapes (XCU 2.6.3); see [[Command-Substitution]].

> [!warning] Carrying code in strings
> Trigger: building a command string that is later passed to `eval`, `sh -c`, or `ssh host`.
> Symptom: each level of single-quoting roughly triples the quote count (1, 5, 17, 53, 161) and a missing level silently changes meaning; es avoids it by making `{ ... }` a first-class value that "can be stored or passed to a program with no fear of mangling" (es paper, Conclusions).
> Fix: pass data as arguments (`sh -c 'cmd "$@"' sh arg1 arg2`) instead of splicing it into code; see [[Quoting-Backslash-Single-and-Double]].

## Security and robustness

- **Rescanning is the injection surface.**
  Every place a Bourne-family shell re-reads a value (field splitting, pathname expansion, `eval`) is a place untrusted data can become syntax or extra arguments.
  rc and es close the first two by design (lists, no rescan) and keep `eval`, which in both shells joins its arguments into one string and parses it again.
  In POSIX shells, quote every expansion and treat `eval` as an interpreter for untrusted input.
  See [[Command-Injection]].
- **`IFS` in the environment.**
  Duff's `IFS=/` attack on `system` and `popen` is why rc has no general `IFS`.
  POSIX.1-2024 requires the shell to set `IFS` at invocation (XCU 2.5.3); the matrix shows posh 0.14.1 does not, so on a Debian system with posh as `/bin/sh` an inherited `IFS` splits unquoted expansions.
  Scripts that cannot trust the environment should set `IFS` themselves on the first line.
- **Function import is an environment-borne code channel.**
  es imports every `fn-` variable at startup unless started with `-p`, including `fn-%pathsearch`; bash imports `BASH_FUNC_name%%` variables, and bash's privileged mode (`bash -p`) did not import a `BASH_FUNC_ls%%` function in my probe on bash 5.3.15.
  Keep interpreters that import functions away from privilege boundaries with an inherited environment, and prefer an explicit allowlisted environment (`env -i` plus the variables you need).
- **Serialization collisions.**
  es's environment encoding breaks if a value contains control-O or the sequence control-N followed by control-O or control-N (es.1, BUGS); rc's SOH separator has the same weakness for values containing byte 1.
  Do not pass binary data through rc or es variables.
- **No privilege story.**
  Neither paper claims set-user-ID safety for scripts.
  The rc paper's concern is `system()` in set-user-ID programs calling `/bin/sh`; its fix is to not rescan, not to make rc scripts safe to set-ID.
- **Robustness of the implementations.**
  The es 0.10.0 CHANGES says "Bugfixes for many crashes. There are far fewer ways to creatively exit the shell than there were before." and adds an `--enable-strict` configure flag and an expanded test set.
  It also says "Settor functions are called at startup only after all variables are imported".
  Treat es as hobbyist-maintained software: pin the version you test.

## The principal's view

The decision is not rc versus es versus bash; it is where the language boundary goes.
Duff's argument is a correct diagnosis: most Bourne-shell script bugs are rescanning bugs, and a type that carries a list removes the class.
The prescriptions are a different matter, because the thing that makes `sh` valuable is not its design but that `system()`, `popen`, `ssh host cmd`, `docker run ... sh -c`, cron, `Makefile` recipes, and every `#!/bin/sh` line mean the same Bourne-family language everywhere.
An rc or es script can be run only where someone installed rc or es, cannot be linted with shellcheck, is not covered by bats, and cannot be handed to the next on-call engineer without a lesson.
That dominates the semantic gains for anything shared.

What I would decide, in order:

1. Shared automation under about a hundred lines that must run on stock macOS and Linux: POSIX sh written to the discipline the lab shows (quote every expansion, `"$@"`, no backquotes, `IFS` set on line one, `set -f` where globbing is unwanted), checked by shellcheck and tested on dash, bash, and BusyBox.
2. Anything with real data structures, error handling across process boundaries, or concurrency: a general-purpose language (Python, Go, Rust, or C++ per the problem), because the es authors themselves say exceptions and rich return values "do not interact as well with UNIX as we would like" (es paper, Conclusions) and a language with those features should have an ecosystem behind it.
3. Your own interactive shell: es or rc are fine choices, and es's `%`-hooks (a `%pathsearch` cache, a `%create` noclobber, a `%pipe` that times stages) are a cleaner extension mechanism than bash's `PROMPT_COMMAND`, `DEBUG` trap, and `command_not_found_handle`.
   The cost is that nothing you build there transfers.
4. Design lessons to import into a POSIX shell project: make list-valued variables first-class (bash and ksh93 arrays, zsh native splitting), parse each construct once, make hook points explicit, and never let an environment variable name become executable code.

The trade-off to state aloud: es's flexibility is its liability.
Anything can be spoofed, including `%pathsearch`, and an inherited environment can spoof it for you; correctness of a script then depends on knowing what the environment holds, which is what `-p` and `env -i` are for.

## Interview questions

> [!question] L5: In one paragraph, what problem did rc's list-valued variables solve compared with the Bourne shell?
>
> > [!success]- Answer
> > The Bourne shell stores a variable as a string, so to keep several arguments in one variable it must re-read the string after substitution, splitting on `IFS` and matching file names.
> > rc makes the value a list of strings, so substitution produces exactly those strings and nothing re-scans them.
> > That removes the need for `"$@"` versus `$*`, for most quoting, and for `IFS` outside backquote substitution (rc paper, section 28).
> >
> > Follow-up: What does rc do to tell "no argument" from "one empty argument", and how do you test that in sh?

> [!question] L5: Predict the output of a POSIX `sh` running `x='*.txt'; set -- $x; echo $#; set -- "$x"; echo $#` in a directory containing exactly `a.txt` and `b.txt`, and say what native zsh prints instead.
>
> > [!success]- Answer
> > A POSIX shell prints 2 and then 1, because the unquoted expansion is pathname-expanded and the quoted one is not (XCU 2.6.6).
> > Native zsh prints 1 and then 1, because it does not glob the result of a parameter expansion unless `GLOB_SUBST` is set, which `zsh --emulate sh` sets.
> > The lab's `rescan.sh glob` asserts both.
> >
> > Follow-up: What does `set -f` change, and why is it still not the same as rc's behavior?

> [!question] L5: Why do nested backquotes need backslashes but `$(...)` does not, and how bad does it get?
>
> > [!success]- Answer
> > In the backquote form the shell finds the end of the substitution by scanning for the first unescaped backquote, so an inner backquote must be escaped, and escaping an inner backquote inside an inner backquote doubles the backslashes again (XCU 2.6.3).
> > The lab counts 0, 0, 2, 8, 22, 52 backslashes for depths 1 to 6, while the `$(...)` form needs none because the parentheses nest.
> > rc's `` `{...} `` has the same property as `$(...)`.
> >
> > Follow-up: What is the per-level rule that produces 2, 8, 22, 52?

> [!question] L6: Explain the difference between es `let` and `local`, and show a case where picking the wrong one breaks a hook.
>
> > [!success]- Answer
> > `let` creates a lexical binding that closures capture and that is not exported; `local` is dynamic: it pushes a new value for a global variable, runs the body, and restores it.
> > A function defined inside `let (x = bar)` keeps seeing `bar` afterward, while one defined inside `local (x = baz)` sees whatever `x` is when it is called.
> > Capturing the old hook with `local (create = $fn-%create)` leaves `$create` unset after the block, so the spoofed `%create` runs a command named `1`; the fix is `let`.
> >
> > Follow-up: Why does throwing an exception through a `local` block not leak the binding?

> [!question] L6: Debug this es script, which is meant to refuse to overwrite existing files on redirection but fails with a strange error on every redirection afterward.
>
> ```text
> local (create = $fn-%create)
>   fn %create fd file cmd {
>     if {test -f $file} { throw error $file exists } { $create $fd $file $cmd }
>   }
> echo hi > newfile
> ```
>
> > [!success]- Answer
> > The `local` binding of `create` ends when the block ends, but the function `%create` is a global definition that still refers to `$create`.
> > When `echo hi > newfile` runs, `$create` is empty, so the command becomes `1 newfile {echo hi}` and es reports `1: No such file or directory` (observed with es 0.10.0).
> > Use `let (create = $fn-%create) fn %create ...` so the function closes over the previous hook, as in the es paper.
> >
> > Follow-up: How would you also make the spoof compose correctly if another spoof of `%create` is installed later?

> [!question] L6: Predict the output of `echo (a b c)^(1 2 3)` in rc and in es, and of `echo (a b c)^(1 2)` in rc.
>
> > [!success]- Answer
> > rc prints `a1 b2 c3`; es prints `a1 a2 a3 b1 b2 b3 c1 c2 c3`, the Cartesian product (es.1, Concatenation).
> > In rc, lists of different non-one lengths are an error: rakitzis/rc prints `rc: line 0: bad concatenation` and exits 1.
> > es has no mismatch error because every pair is produced.
> > For the follow-up, observed: sh and rakitzis/rc pass `/tmp/`, while es passes nothing at all, because the product with an empty list is empty and the whole word disappears.
> >
> > Follow-up: With `dir=/tmp` and `file` the empty list, what do sh, rakitzis/rc, and es pass to `rm $dir/$file`, and which of those is the dangerous one?

> [!question] L7+: A service starts es scripts with an environment that includes caller-controlled variables; walk through the risk and the mitigations, and compare with Shellshock.
>
> > [!success]- Answer
> > es imports every exported `fn-` variable at startup, including `fn-%pathsearch` and `%`-hooks, so a caller who can set `fn__2dls=...` or `fn__2d__25pathsearch=...` controls what `ls` and every external command resolve to; I observed this with es 0.10.0.
> > `es -p` skips the import; `env -i` with an allowlist removes the vector; running es across a privilege boundary at all is the real mistake.
> > CVE-2014-6271 is the same class (function definitions in environment values) but a different mechanism: bash executed text trailing the function body during import (NVD), while es runs injected code only when the function name is later invoked.
> > Bash's fix moved functions to `BASH_FUNC_name%%` variables, and `bash -p` did not import a `BASH_FUNC_ls%%` in my probe.
> >
> > Follow-up: What would you change in a shell's design so that environment-borne functions are impossible?

> [!question] L7+: The es authors say rich return values and exceptions "do not interact as well with UNIX as we would like", so explain the constraint precisely and describe how you would design around it in a new shell.
>
> > [!success]- Answer
> > The process boundary offers an 8-bit exit status through `wait` and nothing else, so a value that is a list, a closure, or an exception cannot cross `exec` or a subshell; es can return it from functions run inside one interpreter only (es paper, Interactions With Unix).
> > The observed consequence is `uncaught exception: ...` and exit status 1 when an exception is thrown in a `fork`.
> > A new design has three honest options: keep errors as statuses at process boundaries and use exceptions only within a process; define a serialization on a side channel (a pipe on a spare descriptor, as `%pipe |[m=n]` allows); or make everything a single process with a library interface, which is the "library version of es" the authors mention.
> > Each loses either POSIX-compatible exits or the simplicity of the exec model.
> >
> > Follow-up: Why can signals not carry this, per the paper?

> [!question] L7+: A team wants to replace its Bash-based deployment scripts with es because "lists fix quoting bugs", so make the recommendation.
>
> > [!success]- Answer
> > Do not, for shared tooling: the quoting bugs are real, but the replacement trades them for a runtime that is not installed by default, has no shellcheck-class analyzer or bats-class test framework, cannot be invoked as `sh -c` by other tools, and whose maintainers are a small volunteer group (es 0.10.0, as of 2026-11).
> > Fix the bugs with a discipline the lab proves: quote every expansion, `"$@"`, `$(...)`, `IFS` set first, arrays where the shell has them, and test on dash and BusyBox.
> > If lists and structured errors are the real need, move that code to Python or Go and keep the shell as a thin launcher.
> > Use es personally if it appeals, since its hook design is a good way to learn how a shell evaluator works.
> >
> > Follow-up: Which POSIX rule would stop you from spoofing `eval` in `sh` the way es spoofs `%pipe`?

> [!question] L7+: Why can a POSIX shell not offer es-style spoofing of redirection and pipes, and what is the closest portable analogue?
>
> > [!success]- Answer
> > Command search runs special built-ins before functions (XCU 2.9.1.4) and a function may not be named after a special built-in (XCU 2.9.5), so `eval`, `exec`, `.`, `set`, and `exit` cannot be replaced, and redirections and pipes are syntax, not commands, so there is no hook at all.
> > You can shadow regular built-ins such as `pwd` or `cd` with functions and reach the real one with `command`, which the lab's `scope.sh override` proves, and bash adds traps and `command_not_found_handle`.
> > es gets its hooks by making every syntactic form a call on a variable-named function, a decision made in the parser (initial.es "Syntactic sugar").
> >
> > Follow-up: What would a POSIX-compatible extension look like that exposes hooks without breaking existing scripts?

## Related

Prerequisites: [[KornShell-and-POSIX-Standardization]]

Next: [[Unix-Time-Sharing-System-Paper]]

See also: [[Bourne-Shell]], [[C-Shell-and-Its-Critique]], [[Thompson-and-PWB-Shells]], [[Modern-Shell-Language-Design]], [[McIlroy-and-Pipes]], [[Program-Design-in-the-UNIX-Environment]], [[Field-Splitting-and-IFS]], [[Functions-and-Scope]], [[Special-Built-ins-versus-Utilities]], [[The-eval-Builtin]], [[Command-Substitution]], [[Null-versus-Unset]], [[Shellshock]], [[IFS-Attacks]], [[Zsh-versus-POSIX]]

## Further reading

- Tom Duff, "Rc - The Plan 9 Shell", https://plan9.io/sys/doc/rc.html - the design rationale; section 28 is the argument against rescanning.
- rc(1) in Plan 9 from User Space, https://9fans.github.io/plan9port/man/man1/rc.html - the reference for the Unix port, including the environment encoding and known bugs.
- Paul Haahr and Byron Rakitzis, "Es: A shell with higher-order functions", USENIX Winter 1993, https://raw.githubusercontent.com/wryun/es-shell/master/doc/usenix-w93.ps - the original es paper (PostScript); read it with the ERRATA beside it.
- es manual page, https://raw.githubusercontent.com/wryun/es-shell/master/doc/es.1 - the current language reference, including concatenation, `let` versus `local`, and `-p`.
- es `initial.es`, https://raw.githubusercontent.com/wryun/es-shell/master/initial.es - the hook table and the rewrite rules in the shell's own words.
- es `eval.c`, `var.c`, `except.c`, `conv.c` in https://github.com/wryun/es-shell - how name resolution, binding, settors, exceptions, and environment encoding are implemented.
- rakitzis/rc, https://github.com/rakitzis/rc - Byron Rakitzis's Unix rc, with an INCOMPATIBILITIES section in rc.1 that lists where it differs from the Tenth Edition and Plan 9 rc.
- POSIX.1-2024 Shell Command Language, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the rules rc and es were written against: 2.5.2, 2.5.3, 2.6.3, 2.6.5, 2.9.1.4, 2.9.5.
- NVD, CVE-2014-6271, https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271 - the Shellshock record, for the exported-function comparison.
