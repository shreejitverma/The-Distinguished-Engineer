---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-5.2.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-5.1.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-5.0.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-4.4.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-4.3.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-4.2.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-4.3-patches/bash43-025"
  - "https://ftpmirror.gnu.org/bash/bash-4.3-patches/bash43-026"
  - "https://ftpmirror.gnu.org/bash/bash-4.3-patches/bash43-027"
  - "https://ftpmirror.gnu.org/bash/bash-4.3-patches/bash43-028"
  - "https://ftpmirror.gnu.org/bash/bash-4.3-patches/bash43-029"
  - "https://ftpmirror.gnu.org/bash/bash-4.3-patches/bash43-030"
  - "https://ftpmirror.gnu.org/bash/bash-4.2-patches/bash42-050"
  - "https://ftpmirror.gnu.org/bash/bash-4.1-patches/bash41-014"
  - "https://ftpmirror.gnu.org/bash/bash-4.0-patches/bash40-041"
  - "https://ftpmirror.gnu.org/bash/bash-3.2-patches/bash32-054"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-7169"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-7186"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-7187"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6277"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6278"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/var.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/main.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/var.c"
  - "https://raw.githubusercontent.com/magicant/yash/trunk/builtin.c"
  - "https://raw.githubusercontent.com/magicant/yash/trunk/variable.c"
  - "https://salsa.debian.org/clint/posh/-/raw/master/var.c"
  - "https://hub.docker.com/_/bash"
---

# Variable Contexts and Exported Functions

> [!summary] Claim
> Bash implements function scope as a stack of hash tables searched innermost first (dynamic scope), builds the environment of every external command from that stack plus the function table, and encodes each exported function as the variable `BASH_FUNC_name%%` that a child bash parses at startup, so both the scoping rule and the export rule are decisions about which table a name is found in, not about where the text appears.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `shell_variables` is a linked list of `VAR_CONTEXT` hash tables, one pushed per function call, and every lookup, assignment, `local`, and `unset` walks that list from the innermost context down to `global_variables` (bash-5.3 `variables.c`, `var_lookup`, `bind_variable`, `make_local_variable`).
- Rule: a name resolves to the nearest binding on the call stack, not the nearest in the source text, so a callee reads and writes its caller's `local` variable; `export -f` makes bash put `BASH_FUNC_name%%=() { ... }` in the environment and a child bash defines the function from it only while starting up.
- Trap: `local x` with no value hides `x` from the shell but, from bash 4.3 on, an exported global `x` of the same name still reaches child processes (measured in the lab), and an `unset` in a callee deletes the caller's local and exposes the global unless `localvar_unset` is set.
- Portability fact: POSIX.1-2024 specifies neither `local` nor exported functions, so `local`, `unset` of a caller's local, `V=1 f` persistence, and `export -f` all differ by shell, and bash, dash, zsh, and ksh93 each give a different answer to at least one of them in the lab.
- When not to use it: do not rely on exported functions across a trust boundary (CGI, `ssh` environment, `sudo`, setuid), and do not write library functions that depend on dynamic scope; pass values as arguments and results through `printf` or a named global instead.

## Mental model

```mermaid
flowchart TD
  A["Command: V=1 f arg"] --> B["assign_in_env<br/>temporary_env hash, 4 buckets"]
  B --> C["execute_function<br/>variable_context++"]
  C --> D["push_var_context VC_FUNCENV<br/>temporary_env becomes the new table"]
  D --> E["shell_variables list<br/>f context -> caller context -> global_variables"]
  E --> F["lookup and assignment<br/>walk vc->down, first hit wins"]
  F --> G["local: new SHELL_VAR<br/>in the innermost funcenv table"]
  E --> H["pop_context<br/>hash_flush push_func_var"]
  E --> I["maybe_make_export_env<br/>temp env, contexts, then shell_functions"]
  I --> J["environ: NAME=value<br/>and BASH_FUNC_name%%=() { ... }"]
  J --> K["execve of an external command"]
  K --> L["child bash: initialize_shell_variables<br/>parse_and_execute SEVAL_FUNCDEF"]
```

A prefix assignment such as `V=1 f` is evaluated first and stored in `temporary_env`, a four-bucket hash table that is not yet part of any scope.
`execute_function` increments `variable_context` and `push_var_context` makes that table the head of the function's own context, so `V` is a variable of the new innermost context, flagged as a temporary variable.
The contexts form a stack: every lookup and every assignment starts at the head and follows `down` until a table contains the name, which is why a callee finds the caller's `local`, and a name that no table contains is created in `global_variables`.
When the function returns, `pop_context` flushes the table through `push_func_var`, which disposes of the temporary variables (in bash 5.3 even in POSIX mode) and of the locals.
Independently of that stack, when bash is about to `execve` an external command it rebuilds the environment array by flattening `temporary_env`, then the contexts, then `shell_functions`, keeping only exported entries and encoding functions under the `BASH_FUNC_` prefix, and a child bash undoes the encoding in `initialize_shell_variables` before it reads any code.

## How it works

### The data structures

The symbol table is two global hash tables and one stack (bash-5.3 `variables.c`, `variables.h`).

- `SHELL_VAR` holds `name`, `value`, `exportstr` (the cached `NAME=value` string for the environment), `dynamic_value` and `assign_func` (hooks for special variables such as `SECONDS`), `attributes` (`att_exported`, `att_readonly`, `att_invisible`, `att_local`, `att_tempvar`, `att_function`, ...), and `context` (the `variable_context` number at which it was created).
- `VAR_CONTEXT` holds `name` (the function's name), `scope` (the `variable_context` value), `flags`, `up` and `down` links, and a `HASH_TABLE *table`.
- The flags are `VC_HASLOCAL`, `VC_HASTMPVAR`, `VC_FUNCENV` (a function call), `VC_BLTNENV` (the temporary environment of a builtin such as `eval`), `VC_TEMPENV`, and `VC_SPECTEMPENV` (`variables.h`).
- `global_variables` is the bottom of the stack, `shell_variables` is the head, and `shell_functions` is a separate hash table, so a function and a variable may share a name; POSIX requires the separate name spaces (POSIX.1-2024 XCU 2.9.5).
- `temporary_env` holds the prefix assignments of the command about to run, and `invalid_env` holds environment strings whose names are not valid identifiers so they can be passed through to children.
- Table sizes are `VARIABLES_HASH_BUCKETS` 1024, `FUNCTIONS_HASH_BUCKETS` 512, and `TEMPENV_HASH_BUCKETS` 4 (`variables.c`); local tables are created on demand with the small size (`make_local_variable`).

### Lookup is a walk down the stack

`find_variable_internal` first consults `temporary_env`, but only when the caller forces it or the shell is a subshell (`search_tempenv = force_tempenv || (expanding_redir == 0 && subshell_environment)`), which the source comment explains as what makes `foo=x eval 'echo $foo'` see `foo`.
Otherwise it calls `var_lookup`, whose entire body is `for (vc = vcontext; vc; vc = vc->down) if (v = hash_lookup (name, vc->table)) break;`.
The cost of a lookup is therefore proportional to the call depth, with one hash probe per active context, and a lookup that misses every context ends at `global_variables`.

### Assignment goes to the first context that has the name

`bind_variable` is the dynamic-scope rule in code (bash-5.3 `variables.c`, `bind_variable`).
It first updates `temporary_env` if the name is there, then loops over `shell_variables` and, for every context that is a function or builtin environment, looks the name up in that context's table and assigns there if it is found.
Only when no context has the name does it call `bind_variable_internal` on `global_variables->table`.
That is why `g() { x=changed; }` writes the caller's `local x` and, with no local anywhere, creates a global.
The bash manual describes the same rule in its Shell Functions section: a local variable is visible to the function and the functions it calls (bash-5.3 `doc/bashref.texi`, Shell Functions).

### Calling a function: `execute_function`

`execute_function` (bash-5.3 `execute_cmd.c`) does these things in order.

1. It refuses to recurse past `funcnest_max` when that is positive; the default is 0, meaning unlimited, and the `FUNCNEST` variable sets it through `sv_funcnest` (`variables.c`); the limit was added in bash 4.2 (4.2 `NEWS`).
2. It registers unwind-protect entries so that `pop_context` and the restoration of `FUNCNAME`, `BASH_SOURCE`, and `BASH_LINENO` run on `return`, on a `longjmp` out of the function, and on an error.
3. It calls `push_context (var->name, subshell, temporary_env)`, which saves the positional parameters (`push_dollar_vars`), increments `variable_context`, and calls `push_var_context (name, VC_FUNCENV, tempvars)` (`variables.c`).
4. It sets `temporary_env = NULL`, because the table now belongs to the function's context; `push_var_context` re-stamps each temporary variable with the new `variable_context` through `flatten (tempvars, set_context, ...)` and sets `VC_HASTMPVAR`.
5. It installs the function's positional parameters with `remember_args`, runs the body under a `setjmp` that `return` jumps to, runs the `RETURN` trap, and finally runs the unwind frame, which calls `pop_context`.

`pop_context` calls `pop_dollar_vars`, decrements `variable_context`, and calls `pop_var_context`, which unlinks the head context and does `hash_flush (vcxt->table, push_func_var)`.
`push_func_var` calls `push_posix_tempvar_internal (var, 0)`.
Because `posix_func_behavior` is hard-coded to 0 in `push_var_context` and `posix_var_behavior = posixly_correct && isbltin` is false for functions, a function's prefix assignment is simply disposed of on return in every mode of bash 5.3 (`variables.c`, `push_var_context` and `push_posix_tempvar_internal`).
The source comment cites Austin Group interpretation 654 (as of IEEE Std 1003.1-2017 such assignments "do not persist in the current shell environment") and adds "though nobody implements it yet", a remark older than the 5.1 change that made bash itself implement it (bash-5.3 `variables.c`, `push_var_context`).

### Why prefix assignments differ for functions and special built-ins

POSIX gives three cases (POSIX.1-2024 XCU 2.9.1.2).

- With no command name the assignments affect the current environment.
- For a special built-in the assignments "shall affect the current execution environment before the utility is executed and remain in effect when the command completes".
- For a function the assignments affect the environment during the call, and "it is unspecified" whether they persist afterwards.

Bash's default mode does not persist special-builtin prefix assignments: `execute_simple_command` calls `merge_temporary_env ()` after a special builtin only when `posixly_correct`, so `Q=1 :` leaves `Q` unset in default mode and set in POSIX mode (bash-5.3 `execute_cmd.c`, `execute_simple_command`; measured in the lab).
Bash 5.1 changed POSIX mode for functions: "Bash posix mode now treats assignment statements preceding shell function definitions the same as in its default mode" (5.1 `NEWS`, item o, and `COMPAT` item 62), so bash 3.2 through 5.0 in POSIX mode kept `T=temp f` assignments after the call and 5.1 and later do not (lab, measured on 3.2.57 and 5.3.20; also measured ad hoc in the official `bash` Docker images: 4.0.44 through 5.0.18 keep the change, 5.1.16 and 5.2.37 do not).
Builtins that run code (`source`, `eval`, `unset`, `mapfile`, and with readline `fc` and `read`) get a real scope: `execute_builtin` calls `push_scope (VC_BLTNENV, temporary_env)` and registers `pop_scope`, so assignments in the temporary environment are visible to the commands those builtins run (bash-5.3 `execute_cmd.c`, `execute_builtin`; `variables.c`, `pop_scope`).

### `local`: `make_local_variable`

`local` is `local_builtin` in `builtins/declare.def`; outside a function it prints "can only be used in a function" and fails (`variable_context == 0`).
Inside a function it calls `make_local_variable (name, flags)` (bash-5.3 `variables.c`), which does the following.

1. If `name` already has a local in this very context it returns that entry, so `local x; local x` is a no-op.
2. If the visible variable came from the function's own temporary environment (`x=4 local x`), it keeps that value.
3. It finds the innermost `VC_FUNCENV` context with `scope == variable_context` and creates `new_var` in that context's table.
4. It refuses when the visible variable is `noassign` or is a readonly variable at context 0, so a function cannot shadow a readonly global (the source comment calls this a possible security hole).
5. The new variable inherits only the export attribute unless `localvar_inherit` is on or the call used `-I`, in which case it also inherits the value and the attributes except `nameref`.
6. It sets `new_var->context = variable_context`, `att_local`, and, when there is no value, `att_invisible`.

Step 6 is why `local x` makes `${x-UNSET}` print `UNSET` in bash while the same statement in dash keeps the outer value (dash `var.c`, `mklocal`: the old text and flags are saved and the variable is left as it was) and BusyBox ash unsets it (BusyBox master `shell/ash.c`, `mklocal`, whose comment reads `"local VAR" unsets VAR`).
`local -` (bash 4.4 and later, 4.4 `NEWS` item s) makes `declare.def` create a local named `-` whose value is the saved option string; `push_posix_tempvar_internal` restores it with `set_current_options` when the context is popped.

### `unset` inside and across scopes

`unbind_variable` calls `makunbound (name, shell_variables)`, which walks the contexts and removes the first entry it finds.
When the entry is a local of the current context, `makunbound` does not remove it: it clears the value, sets `att_invisible` and keeps `att_local`, and reinserts it, so a later assignment in the same function stays local (the source comment says this is why).
The condition is `old_var->context == variable_context || (localvar_unset && old_var->context < variable_context)`.
Without `localvar_unset`, an `unset x` in a callee therefore removes the caller's local entirely and the caller then sees the next binding down, usually the global; with `shopt -s localvar_unset` the caller's local is marked invisible instead and stays unset until the caller returns (`bashref.texi`, `localvar_unset`; `localvar_unset` became visible and documented in 5.0, 5.0 `CHANGES`).
POSIX requires only that `unset` remove the variable and its attributes other than readonly (POSIX.1-2024 XCU 2.15, `unset`), so the three outcomes (bash reveals the global; dash and zsh leave the caller's local unset; a ksh93 `function c` callee unsets the global and leaves the caller's `typeset` value alone, measured ad hoc on ksh93u+ 2012 as `f-after=floc global=UNSET`) are all conforming.
The separate `unset-same` probe unsets and reassigns a variable from the function that declared it.
mksh R59 and yash 2.58.1 print `in=2` and `out=2` because the new assignment creates a global.
The other shells in the matrix print `in=2` and `out=UNSET`.


### Building the environment

External commands never see `shell_variables` directly.
`maybe_make_export_env` rebuilds the array `export_env` only when `array_needs_making` is set, which any export, unset, or assignment to an exported variable sets (bash-5.3 `variables.c`, `maybe_make_export_env`).

1. It makes a temporary context for `temporary_env` and one for `invalid_env`, chains them in front of `shell_variables`, and calls `make_var_export_array`, which is `map_over (export_environment_candidate, vcxt)`.
2. `map_over` calls `flatten` on each context from the head down; `flatten` applies the filter first and `vlist_add` then skips any name already in the list.
3. `export_environment_candidate` accepts a variable that is exported and either visible or imported.
4. For each chosen variable `make_env_array_from_var_list` uses the cached `exportstr` when there is one, otherwise `mk_env_string`.
5. Functions are appended by `make_func_export_array`, which maps `visible_and_exported` over `shell_functions`; a restricted shell passes `0` there, so it exports no functions.

Step 2 has a consequence that follows from the order of filter and de-duplication.
A valueless `local X` is invisible, so the filter rejects it, so the de-duplication never sees it, so the outer exported `X` is chosen and reaches the child, although `${X-UNSET}` in the shell says unset.
The invisible marking at the end of `make_local_variable` is present in the 4.3 sources and absent from the 4.2 sources, and the lab measures the leak on bash 5.3 and no leak on bash 3.2.57 (`scope_probe.sh leak`); the same probe run ad hoc in the official `bash` Docker images shows no leak on 4.0.44, 4.1.17, and 4.2.53 and a leak on 4.3.48 and every later image.
The leak is not bash-only: in the shell matrix mksh R59c, posh 0.14.1, and yash 2.58.1 also print `shell=UNSET child=global-exported`, while dash keeps the value in both views and zsh, ksh93, and BusyBox ash pass nothing.
Bash does not export arrays: the code that would encode them under `BASH_ARRAY_` and `BASH_ASSOC_` is compiled only with `ARRAY_EXPORT`, which `config-top.h` ships commented out.

### Encoding and importing a function

`mk_env_string` builds the string for a function as `BASH_FUNC_` (10 bytes, `BASHFUNC_PREFLEN`), the name, `%%` (`BASHFUNC_SUFFIX`), `=`, and the function text (bash-5.3 `variables.c`, `mk_env_string`).
The text comes from `make_env_array_from_var_list`, which calls `named_function_string (NULL, function_cell (var), 0)` and so reprints the parsed command tree, not the original source, so comments and spacing are normalized (the lab asserts that a comment in the body does not travel).
The plain name is not set: a child sees `BASH_FUNC_hello%%` and no variable `hello` (lab, `fn_env.sh encode`).

`initialize_shell_variables` runs once while the shell starts and handles each environment string (bash-5.3 `variables.c`, `initialize_shell_variables`).
It imports a function only if all of these hold.

- The shell was built with `FUNCTION_IMPORT`, which `configure` defines by default (`configure.ac`: `opt_function_import=yes`, option `--enable-function-import`).
- `privmode == 0`, which `shell.c` computes as `privileged_mode||running_setuid` (and, for a restricted shell, also `restricted||should_be_restricted`), and `read_but_dont_execute == 0` (not `-n`).
- The name starts with `BASH_FUNC_`, ends with `%%`, and the value starts with the four characters `() {`.

It then builds the string `name () { ... }`, refuses names that are absolute programs (contain a slash) and, in POSIX mode, names that are not valid identifiers, and runs `parse_and_execute (temp_string, tname, SEVAL_NONINT|SEVAL_NOHIST|SEVAL_FUNCDEF|SEVAL_ONECMD)`.
`SEVAL_FUNCDEF` makes `parse_and_execute` reject everything except exactly one function definition: it requires that the parse is a `cm_function_def`, that `parser_remaining_input ()` is empty, and that the parsed name equals the environment name, otherwise it warns "ignoring function definition attempt" and returns `EX_BADUSAGE` (bash-5.3 `builtins/evalstring.c`, `parse_and_execute`).
If no function results, bash binds the string as an invalid environment variable (so it still passes through to children), sets the exit status to failure, and prints "error importing function definition for `name'".
An imported function is marked `att_exported|att_imported`, so it is exported again to grandchildren.

Environment import happens only at startup.
A child bash that was already running does not see a function you export later, and `bash -c 'cmd'` imports before it runs `cmd`.
An import happens regardless of the name the shell was invoked under, so `sh` linked to bash imports too (ad hoc check with a symlink named `sh`, bash 5.3.15, not in the lab).

### How this entered bash: Shellshock

Before September 2014 bash encoded an exported function as an ordinary variable `name=() { ... }`, and a child treated every environment value that began with `() {` as a function: it built `name () { ... }` and passed the whole string to `parse_and_execute (temp_string, name, SEVAL_NONINT|SEVAL_NOHIST)` with no `SEVAL_FUNCDEF` restriction, so anything after the closing brace ran (bash-4.2 `variables.c`, `initialize_shell_variables`).
The sequence of official patches for bash 4.3 shows how the design was repaired (patch text, `ftpmirror.gnu.org/bash/bash-4.3-patches`).

| Patch | What the patch says it changes | CVE whose NVD text matches |
|---|---|---|
| bash43-025 | adds `SEVAL_FUNCDEF` and `SEVAL_ONECMD` so import evaluates only a function definition | CVE-2014-6271 |
| bash43-026 | resets a saved lookahead character (`eol_ungetc_lookahead`) when a new line is read | CVE-2014-7169 |
| bash43-027 | "changes the encoding bash uses for exported functions to avoid clashes with shell variables" (the `BASH_FUNC_name%%` form) | none named |
| bash43-028 | two local buffer overflows in `parse.y` (many here-documents, many nested loops) | CVE-2014-7186, CVE-2014-7187 |
| bash43-029 | uninitialized `here_doc_eof` in a function definition | CVE-2014-6277 |
| bash43-030 | strict single-definition check in `evalstring.c` for nested command substitution plus import | CVE-2014-6278 |

The mapping between patches and CVEs is my reading of the patch descriptions against the NVD descriptions, which name the patch level at which each bug remained ("through 4.3 bash43-025" for CVE-2014-7169, "bash43-026" for the others); the patches do not name CVEs.
The encoding change was backported as bash32-054, bash40-041, bash41-014, bash42-050, and bash43-027, so bash 3.2.54 and later, 4.0.41, 4.1.14, 4.2.50, and 4.3.27 use `BASH_FUNC_name%%`; macOS `/bin/bash` 3.2.57 shows the new encoding in this repository's measurements.
In the 4.4 development line the same change appears as "Changed the way bash encodes exported functions for inclusion in the environment to avoid name collisions with valid variable names and to indicate that they are exported functions" (4.4 `CHANGES`).
See [[Shellshock]] for the incident itself; this note covers the data path it exploited.

### What the other shells do

- dash keeps one variable table and an undo list: `mklocal` saves the previous text and flags in a `struct localvar` pushed on `localvar_stack`, "the saved values will be restored when the shell function returns", and `local` outside a function reports "not in a function" (dash `src/var.c`, `localcmd`, `mklocal`).
- BusyBox ash has the same design and an extra rule that a repeated `local VAR` in one function is a no-op and a first `local VAR` unsets an existing `VAR` (BusyBox master `shell/ash.c`, `mklocal`); the 1.37.0 tag could not be fetched, but BusyBox 1.37.0 ash in the shell matrix prints `inner=UNSET` for the lab's `bare-local` mode, so it behaves the same.
- yash registers `local` as an elective builtin that shares `typeset_builtin` with `typeset` (yash `builtin.c`), and `new_local` creates a scalar with no value in the current environment (yash `variable.c`).
- mksh defines `local` as the alias `\builtin typeset` (mksh `main.c`, `initcoms`).
- posh derives from pdksh code and has a `local()` lookup-or-create function in `var.c`; that file does not establish a `local` builtin, but posh 0.14.1 in the shell matrix accepts `local y` and runs every scoping mode of the lab, so it ships one.
- ksh93 has no `local` (ksh93u+m 1.0.10 in the shell matrix reports status 127 for it); `typeset` is local only inside functions defined with the `function name` keyword, and the scope a callee sees depends on how the callee was defined: measured ad hoc on ksh93u+ 2012-08-01 and on ksh93u+m 1.0.10, a POSIX-form callee `g() { ...; }` sees the caller's `typeset` variable (dynamic), and a `function g { ...; }` callee sees the global instead (static).
- zsh implements `local` as `typeset` inside a function with dynamic scope; native zsh makes a valueless `local y` an empty set variable, and `zsh --emulate sh` makes it unset (lab).

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Prefix and suffix of an exported function name | `BASH_FUNC_` (10 bytes) and `%%` (2 bytes) | bash-5.3 `variables.c`, `BASHFUNC_PREFLEN`, `BASHFUNC_SUFFLEN` |
| Bytes one exported function adds to the environment | 10 + name + 2 + 1 + function text + NUL | bash-5.3 `variables.c`, `mk_env_string` allocation `BASHFUNC_PREFLEN + name_len + BASHFUNC_SUFFLEN + value_len + 2` |
| Growth of `env` output for 200 trivial functions (`ffN() { echo N; }`, each followed by `export -f`) | +6784 bytes, about 34 bytes each; the baseline size depends on the caller's environment | ad hoc run, bash 5.3.20, macOS 27.3 arm64, repeated 2026-11-29 with the same growth; not produced by the lab |
| Variable hash buckets | 1024 | bash-5.3 `variables.c`, `VARIABLES_HASH_BUCKETS` |
| Function hash buckets | 512 | bash-5.3 `variables.c`, `FUNCTIONS_HASH_BUCKETS` |
| Temporary-environment and local hash buckets | 4 | bash-5.3 `variables.c`, `TEMPENV_HASH_BUCKETS` |
| Default function nesting limit | none (`funcnest_max` is 0) | bash-5.3 `execute_cmd.c`; `FUNCNEST` sets it, error text "maximum function nesting level exceeded (N)" |
| Cost of a variable lookup | one hash probe per active context, so linear in call depth | bash-5.3 `variables.c`, `var_lookup` |
| Linux limit on one environment string | 32 pages (131072 bytes with 4 KiB pages), the kernel constant `MAX_ARG_STRLEN` | execve(2) man page, "Limits on size of arguments and environment" |
| Linux limit on all arguments plus environment | 1/4 of the stack rlimit, floor 32 pages, cap 3/4 of 8 MiB | execve(2) man page |
| `ARG_MAX` on the macOS host | 1048576 | ad hoc `getconf ARG_MAX`, macOS 27.3, 2026-11-28 |
| Releases that use the `BASH_FUNC_name%%` encoding | 3.2.54, 4.0.41, 4.1.14, 4.2.50, 4.3.27, and all of 4.4 and later | patch files bash32-054, bash40-041, bash41-014, bash42-050, bash43-027 |
| Release that stopped persisting `V=1 f` in POSIX mode | 5.1 | bash-5.3 `COMPAT` item 62, 5.1 `NEWS` item o; lab measures 3.2.57 persisting and 5.3.20 not; ad hoc in Docker images, 5.0.18 persists and 5.1.16 does not |
| First release whose valueless `local` lets an exported global reach children | 4.3 | `make_local_variable` sets `att_invisible` in the 4.3 sources and not in 4.2; ad hoc in Docker images, 4.2.53 does not leak and 4.3.48 does |
| Releases with `localvar_inherit` and with `localvar_unset` documented | 5.0 | 5.0 `NEWS` items o and kk, and `CHANGES`; the lab asserts `shopt -s` fails on 3.x and 4.x, and ad hoc runs show it failing on 4.4.23 and succeeding on 5.0.18 |

An exported function that is large enough to push one string past the Linux per-string limit makes every `execve` from that shell fail with `E2BIG`, because the whole environment is passed each time; the man page says an environment string that is too long is an `E2BIG` error.
That interaction is derived from the two sources above, not run in the lab (the macOS host has no per-string limit to hit).

## Portability

All cells marked "lab" are asserted by `labs/05-variable-contexts-and-exported-functions/` (run here under bash 5.3.20, bash 3.2.57, dash 0.5.13.5, zsh 5.9.2 native and `--emulate sh`, and ksh93u+ 2012-08-01); "source" cells cite the file named in the row; "matrix" cells were measured by running the lab's probe scripts once, ad hoc, in the shell-matrix containers (Debian 13 and Alpine 3.22, 2026-11-28), not by the bats suite; "not measured" means neither was possible in this job.

| Shell | Has `local` | Valueless `local x` shadowing a set `x` | Callee `unset x` of the caller's local | `T=temp f` persists after the call | `Q=1 :` persists |
|---|---|---|---|---|---|
| POSIX sh | no, not specified | not specified | unspecified | unspecified (XCU 2.9.1.2) | yes (XCU 2.9.1.2) |
| macOS bash 3.2.57 | yes | unset (lab) | reveals the global (lab) | no by default; yes in POSIX mode (lab) | no by default; yes in POSIX mode (lab) |
| bash 5.3 | yes | unset (lab) | reveals the global; hidden with `localvar_unset` (lab) | no in every mode (lab) | no by default; yes in POSIX mode (lab) |
| zsh native | yes | set and empty (lab) | stays unset (lab) | no (lab) | no (lab) |
| zsh `--emulate sh` | yes | unset (lab) | stays unset (lab) | yes (lab) | yes (lab) |
| dash 0.5.13.5 | yes | keeps the outer value (lab; dash `var.c`; also dash 0.5.12 in the matrix) | stays unset (lab) | no (lab) | yes (lab) |
| ksh93u+ 2012 | no; `typeset` in `function f` | unset (lab) | stays unset (lab) | yes (lab) | yes (lab) |
| ksh93u+m 1.0.10 | no, `local` gives status 127; `typeset` in `function f` (matrix) | unset (matrix) | stays unset (matrix) | yes (matrix) | yes (matrix) |
| mksh R59c | `local` is `\builtin typeset` (source: `main.c`) | unset (matrix) | reveals the global (matrix) | no (matrix) | yes (matrix) |
| yash 2.58.1 | yes (source: `builtin.c`); no value (source: `variable.c`) | unset (matrix) | reveals the global (matrix) | yes (matrix) | yes (matrix) |
| posh 0.14.1 | yes (matrix) | unset (matrix) | stays unset (matrix) | no (matrix) | yes (matrix) |
| BusyBox ash 1.37.0 | yes; unsets (master source; matrix) | unset (matrix) | stays unset (matrix) | no (matrix) | yes (matrix) |

| Shell | `export -f` | Result of the lab's `command export -f hello` | Imports `BASH_FUNC_name%%` |
|---|---|---|---|
| POSIX sh | not specified | not applicable | not specified |
| bash 3.2.54 and later, 4.x patched, 5.x | exports as `BASH_FUNC_name%%` (lab) | status 0 (lab) | yes, not with `-p`, not in a restricted shell, in POSIX mode only for identifier names (lab; bash-5.3 `variables.c` and `shell.c`) |
| zsh native | no | status 127 (the `command` prefix finds no external `export`); plain `export -f` prints "invalid option(s)" and returns 1 (ad hoc) | no |
| zsh `--emulate sh` | no | status 1 (lab) | no |
| dash | no | status 2, "Illegal option -f" (lab) | no (a child dash sees no function) |
| ksh93u+ 2012 | no | status 2 (lab) | no |
| mksh, yash, BusyBox ash, posh, ksh93u+m | no `BASH_FUNC_` encoding exists in any of them | status 1 in mksh and posh, 2 in yash, BusyBox ash, and ksh93u+m (matrix); the lab asserts only that no `BASH_FUNC_hello%%` string appears | no: `env 'BASH_FUNC_hello%%=() { echo hi; }' SHELL -c hello` exits 127 in each (matrix) |

The probe helpers use `printenv NAME` and `env`; `printenv` is not a POSIX utility, and the lab fails loudly if it is missing.
BSD `printenv` on the macOS host was measured, and GNU coreutils, BusyBox, and uutils `printenv` were not.

## Worked example

The lab is [lab](../labs/05-variable-contexts-and-exported-functions/).
`scope_probe.sh` asserts the scoping rows of the table and `fn_env.sh` asserts the export rows; `test_variable_contexts.bats` runs both under the shell named by `LAB_SHELL`.

This is a simplified excerpt of `scope_probe.sh` (the non-ksh93 branch and three of the seven modes):

```sh
f_dynamic() {
  local x=f-local
  g_dynamic
  echo "g-sees=$seen f-after=$x"
}
g_dynamic() {
  seen=${x-UNSET}
  x=changed-by-g
}
c_unset() {
  unset x
}
f_leak() {
  local X
  c=$(printenv X) || c=NONE
  echo "shell=${X-UNSET} child=$c"
}
```

Output from the lab's own modes under bash 5.3.20 in its default mode:

```text
$ bash scope_probe.sh dynamic
g-sees=f-local f-after=changed-by-g
global-after=global
$ bash scope_probe.sh bare-local
inner=UNSET
global-after=outer
$ bash scope_probe.sh unset-callee
f-after=glob2
global=glob2
$ bash scope_probe.sh tempenv
inside=temp after=orig
$ bash scope_probe.sh special
Q=UNSET
$ sh scope_probe.sh special
Q=1
$ bash scope_probe.sh leak
shell=UNSET child=global-exported
```

On the macOS host, `sh` on PATH is Bash 5.3.15 and `/bin/sh` is Apple Bash 3.2.57.
Both enter POSIX mode when invoked as `sh` and print `Q=1`.
For `tempenv`, Apple Bash 3.2.57 in this mode prints `inside=temp after=inner`.
Nix Bash 5.3.15 prints `inside=temp after=orig`.
The function-name import probe uses default mode for the exporter so Bash can define the name before testing whether the child imports it.

The same script under dash 0.5.13.5 prints `inner=outer`, `f-after=UNSET`, and `Q=1` for `bare-local`, `unset-callee`, and `special`, which is the difference between a context stack that deletes entries and an undo list that restores them.

`fn_env.sh` exercises the export path.
Its `inject` mode builds the Shellshock-shaped value `BASH_FUNC_x%%=() { echo imported-x; }; echo INJECTED` and starts a child bash:

```text
$ bash fn_env.sh encode
export-status=0
first-line=[() {  echo "hi from hello"]
plain-name=NONE
$ bash fn_env.sh import
child-status=0 child-out=[hi from hello]
$ bash fn_env.sh privileged
privileged=ignored
$ bash fn_env.sh inject
injected=blocked
function=undefined
child=ran
```

`first-line` shows the two spaces that bash's function printer puts after the opening brace, `plain-name=NONE` shows that no variable named `hello` was exported, and `inject` shows that the whole value is refused (the function is not defined at all) while the child itself still runs.

## Pitfalls

> [!warning] Dynamic scope captures a caller's name
> Trigger: a helper function assigns to a name such as `i`, `out`, or `msg` that some caller declared `local`.
> Symptom: the helper silently changes the caller's variable, and the same helper called from a context with no such local changes a global instead (lab: `scope_probe.sh dynamic` prints `f-after=changed-by-g`).
> Fix: prefix helper-internal names (`_helper_i`), declare every working variable `local` in the helper before use, and return results through `printf` and command substitution rather than shared names; see [[Namerefs-and-Dynamic-Scope]] for the case where the colliding name arrives as an argument.

> [!warning] `local x` does not stop an exported `x` reaching children
> Trigger: `export TOKEN=...` at top level, then a function that does `local TOKEN` to "clear" it before running a program.
> Symptom: `${TOKEN-UNSET}` says unset, but the program still sees the exported value from bash 4.3 on (lab: `shell=UNSET child=global-exported`), because the invisible local is filtered out before name de-duplication in `maybe_make_export_env`; macOS `/bin/bash` 3.2.57 does not do this, so the same script behaves differently on a developer laptop and in CI; mksh, posh, and yash leak the same way (shell matrix), so switching to another `local` shell is not a fix.
> Fix: use `env -u TOKEN program` or `TOKEN= program` for the child, or `unset TOKEN` in a subshell, and never test secret removal by looking at the shell's own view.

> [!warning] `unset` in a callee deletes the caller's local
> Trigger: `cleanup() { unset tmp; }` called from a function that has its own `local tmp`.
> Symptom: in bash (and in mksh and yash, shell matrix) the caller's `tmp` then reads as the global `tmp` (lab: `f-after=glob2`), in dash and zsh it reads as unset, and either way the caller did not ask for it; with `shopt -s localvar_unset` bash matches dash.
> Fix: unset only names the same function declared, or pass the name to the function and document that it is mutated.

> [!warning] A `BASH_FUNC_` value from an untrusted environment
> Trigger: any bash older than the 2014 patches that runs with an attacker-controlled environment variable value, for example through CGI `HTTP_*` variables, a `ForceCommand` in `sshd`, or a DHCP client script.
> Symptom: the NVD descriptions of CVE-2014-6271 and CVE-2014-6278 record "arbitrary code" or "arbitrary commands" through "a crafted environment"; the patched encoding and `SEVAL_FUNCDEF` close that path (lab: `inject` prints `injected=blocked`).
> Fix: run a bash with patch level 3.2.54, 4.0.41, 4.1.14, 4.2.50, 4.3.27 or later, and see [[Shellshock]] for the incident timeline.

> [!warning] Assuming `export -f` works across shells and `sh`
> Trigger: `export -f deploy` in a bash script, then `sh -c deploy` or `xargs -I{} sh -c 'deploy {}'` where `sh` is dash or BusyBox ash.
> Symptom: `deploy: not found` because dash, BusyBox ash, and zsh neither export nor import functions (lab: a child dash sees no function; `command export -f` fails with status 2 in dash).
> Fix: use `xargs bash -c`, `bash -c` explicitly, or put the function in a sourced file; name `bash` as the interpreter when the script needs an exported function.

> [!warning] `local x=$(cmd)` hides the failure of `cmd`
> Trigger: `local out=$(false)` under `set -e` or with a later `$?` check.
> Symptom: the status is that of `local` (0), while the split form `local out; out=$(false)` returns 1 (ad hoc, bash 5.3.20: `local-assign-status=0`, `split-assign-status=1`); POSIX documents the same effect for `export X=$(false)` (POSIX.1-2024 XCU 2.15, `export`, application usage).
> Fix: declare first, assign on the next line, and test `$?` there.

> [!warning] An exported function shadows a command in every child bash
> Trigger: `ls() { ...; }; export -f ls`, or a hostile environment that defines `BASH_FUNC_ls%%`.
> Symptom: every bash child resolves `ls` to the function before it consults `PATH` (ad hoc: a child `bash -c 'ls /nonexistent-path-xyz'` printed `function ls`), and only `command ls` bypasses it.
> Fix: never export functions named like standard commands; scripts that must be immune start with `env -i` or use full paths and `command`.

> [!warning] Exporting many functions makes every `execve` bigger
> Trigger: a profile that runs `export -f` on dozens of helper functions.
> Symptom: the environment grows by about 34 bytes per trivial function and by the full reprinted text of real ones, every external command receives all of it, and a large enough function reaches the Linux per-string limit of 131072 bytes so that `execve` fails with `E2BIG`.
> Fix: source a library file in the scripts that need it instead of exporting, and keep exported text small.

## Security and robustness

- The import path is a parser fed by the environment, so its safety rests on the `SEVAL_FUNCDEF` single-definition check and the name equality check in `parse_and_execute`, not on any property of the data; the 2014 patches show how many separate parser bugs (lookahead, here-document markers, stack buffers) a hostile environment can reach.
- Bash refuses import in three situations: privileged mode (`-p`, or the real and effective user ids or group ids differ, `shell.c`, `uidget`), a restricted shell, and `-n`; it imports in POSIX mode only for names that are valid identifiers (`variables.c`, `initialize_shell_variables`; lab: `bash -p` ignores an exported function and `--posix` refuses `dashed-name`).
- A restricted shell neither imports nor exports functions (`maybe_make_export_env`: `restricted ? 0 : make_func_export_array ()`).
- Any boundary that copies caller-chosen variables into a bash environment (a web server, `sshd` `AcceptEnv`, `sudo` environment rules) must treat names beginning `BASH_FUNC_` as code, and drop them or reject them if the receiving bash may be old; the lab shows a patched bash discards a value with trailing commands as a whole.
- Environment variables with invalid names are retained and passed through by bash (`invalid_env`; `bad-name=1` reached a child in an ad hoc run), so a filter must work on the raw `envp`, not on the shell's view of variables.
- Dynamic scope is an integrity hazard in security-sensitive scripts: a callee can overwrite a caller's `local` variable such as a path or a command prefix, so security checks should read values passed as arguments and re-check them after any call into code the script does not own.
- `local` refuses to shadow a readonly global (`make_local_variable`), which keeps `readonly` meaningful inside functions; assign-and-`readonly` in the same statement for values that must not change.

## The principal's view

The decision is whether a piece of reuse belongs in a shell function at all and, if so, which of three contracts it follows: pure (arguments in, `printf` out, every working variable `local` and prefixed), stateful (documents the globals it reads and writes), or exported (a bash-only convenience for child shells under the same user).
The trade-off of dynamic scope is that it is cheap and gives callbacks and helpers shared context without ceremony, at the price that no function can be reasoned about from its own text; the price grows with every library the script sources.
Exported functions trade a one-line way to share code with child bash processes against portability (no other shell imports them), environment size on every `execve`, and an import parser that was a remote code execution surface for a decade; for a boundary you do not control, the right tool is an argument list, a file, or a real program.
When correctness across shells matters, write POSIX `sh` with no `local` (use a subshell `( ... )` or unique names), or use a language with lexical scope once the logic needs data structures, because a one-line `unset` in a callee has three answers: the lab and the shell matrix split the shells two ways (bash, mksh, and yash reveal the global; dash, zsh, ksh93, posh, and BusyBox ash leave the local unset), and a ksh93 `function` callee gives a third (it unsets the global instead).
When you write a shell, copy the data structure that makes the cost visible: a stack of tables gives cheap push and pop and a lookup linear in depth (bash), an undo list gives constant lookup and a restore step on return (dash), and either way decide up front whether `local x` inherits, whether a callee's `unset` exposes the outer binding, and whether a prefix assignment survives the call; [[How-to-Write-a-Shell]] returns to that choice.

## Interview questions

> [!question] L5: What is dynamic scope, and which shells in this note have it?
>
> > [!success]- Answer
> > A name resolves to the most recent binding on the call stack, not to the binding that is lexically nearest.
> > In bash a function that does `local x` makes `x` visible to every function it calls, and an assignment to `x` in a callee changes that local.
> > The lab shows the same `g-sees=f-local f-after=changed-by-g` result in bash, dash, and zsh.
> > ksh93 is dynamic only for POSIX-form callees; a `function name` callee sees the global.
> >
> > Follow-up: How would you write a helper that cannot be affected by a caller's variables?

> [!question] L5: What is the difference between `V=1 cmd` and `V=1; cmd`, and does POSIX say what happens to `V` after a function call?
>
> > [!success]- Answer
> > The first form gives `V` to `cmd` only, and `V=1; cmd` changes the shell's own variable and exports it only if `V` was already exported.
> > For a function, POSIX says the assignments affect the environment during the call and that whether they persist is unspecified (POSIX.1-2024 XCU 2.9.1.2).
> > Bash 5.1 and later discard them in every mode; ksh93 and `zsh --emulate sh` keep any change the function made.
> >
> > Follow-up: What does the same rule say for a special built-in such as `:`?

> [!question] L5: Predict the output.
>
> ```sh
> g() { x=$((x + 1)); }
> f() { local x=10; g; g; echo "f: $x"; }
> x=1
> f
> echo "global: $x"
> ```
>
> > [!success]- Answer
> > It prints `f: 12` and then `global: 1`.
> > Both `g` calls find `f`'s local `x` first and increment it from 10, so the global is never touched.
> > Without the `local`, the same two calls print `f: 3` and `global: 3`, because there is only one `x` (bash 5.3.20 and dash 0.5.13.5, ad hoc).
> > The point is that the callee's behavior depends on the caller's declarations.
> >
> > Follow-up: What does `unset x` inside `g` do to `f`'s next `echo` in bash and in dash?

> [!question] L6: How does bash pass a function to a child process, and what does the child do with it?
>
> > [!success]- Answer
> > `export -f name` sets `att_exported` on the function, and `maybe_make_export_env` appends it to the environment as `BASH_FUNC_name%%=() { ... }` using the reprinted function text.
> > A child bash, at startup, in `initialize_shell_variables`, recognizes the prefix, suffix, and leading `() {`, builds `name () { ... }`, and runs it through `parse_and_execute` with `SEVAL_FUNCDEF`.
> > That flag accepts exactly one function definition whose name equals the variable's name and rejects anything else with "ignoring function definition attempt".
> > Other shells do not import it, and `bash -p` and restricted shells skip the import.
> >
> > Follow-up: Why did the 2014 fix change the encoding instead of only adding the check?

> [!question] L6: Debug this script, which must call `curl` without the token but whose server still sees it
>
> ```bash
> export API_TOKEN=EXAMPLE-NOT-A-REAL-TOKEN
> fetch() {
>   local API_TOKEN
>   curl -sS "$1"
> }
> fetch https://example.invalid/
> ```
>
> > [!success]- Answer
> > `local API_TOKEN` hides the variable from the shell but, in bash 4.3 and later, `maybe_make_export_env` filters the invisible local out before de-duplicating names, so the exported global is still placed in `curl`'s environment.
> > The shell's own `${API_TOKEN-UNSET}` prints `UNSET`, which is why the bug passes a casual check.
> > The fix is `env -u API_TOKEN curl -sS "$1"`, or running `curl` in a subshell that first did `unset API_TOKEN`.
> >
> > Follow-up: Why does macOS `/bin/bash` 3.2.57 not show the bug?

> [!question] L6: Why is `local x` unset in bash but keeps its value in dash?
>
> > [!success]- Answer
> > Bash's `make_local_variable` creates a new entry in the function's table with no value and marks it invisible unless `localvar_inherit` or `-I` copies the old value.
> > Dash's `mklocal` saves the existing text and flags on an undo list and leaves the variable as it was, so the old value stays visible and is restored on return.
> > BusyBox ash chose the bash behavior and its source comment says `"local VAR" unsets VAR`.
> > Portable scripts always write `local x=` or `local x=value`.
> >
> > Follow-up: What would change in the answer for a `readonly` global `x`?

> [!question] L7: Compare bash's context stack with dash's undo list for implementing `local`, and say which you would build
>
> > [!success]- Answer
> > A stack of hash tables makes push and pop trivial and gives each function a natural place for `unset` markers and temporary variables, at the cost of a lookup that walks every active context and an export step that has to merge and de-duplicate tables (the leak above is a bug in that merge).
> > An undo list keeps one table, so lookup and export are direct, and `return` replays saved values, but nested temporary environments, `unset` of a shadowed name, and subshells need extra cases.
> > I would build the single table with an undo log if lookup speed and a simple export path mattered most, and the stack if I needed bash-compatible `localvar_unset`, temporary-environment scopes for `eval`, and `declare -g`.
> > Either way I would write down the answers to three questions first: does a valueless `local` inherit, does a callee's `unset` expose the outer binding, and does a prefix assignment survive a function call.
> >
> > Follow-up: How does each design deal with `local -` and with a subshell that unsets a local?

> [!question] L7: What controls would you require around exported functions when a service runs bash scripts with caller-supplied environment variables
>
> > [!success]- Answer
> > Require a bash with the 2014 encoding and `SEVAL_FUNCDEF` patches, and treat any name that begins `BASH_FUNC_` as code in the environment.
> > Strip those names and any name that is not a valid identifier at the boundary, from the raw `envp`, because bash passes invalid names through to children.
> > Start the scripts with an explicit environment (`env -i` plus an allowlist) or with `bash -p`, which skips function import, and never start them from a setuid wrapper without clearing the environment.
> > Also consider that a function in the environment shadows any command by name, so a hostile definition of `cd` or `ls` changes behavior even with a patched parser.
> >
> > Follow-up: How would you test the boundary, and what in the lab would you reuse?

> [!question] L7: Why can a callee's `unset` produce three different outcomes across bash, dash, and ksh93, and are all of them conforming?
>
> > [!success]- Answer
> > POSIX only requires that `unset` remove the variable and its non-readonly attributes, and it does not define `local`, so a shell that adds `local` defines what a caller's local means.
> > Bash removes the first entry it finds and reveals the next binding down; dash and zsh keep the local's slot but unset it; ksh93 with `function` callees never sees the caller's local at all.
> > All three conform because the standard does not mention locals.
> > A portable script avoids the question by not unsetting names it did not declare.
> >
> > Follow-up: What does `shopt -s localvar_unset` change, and since which release?

## Related

Prerequisites: [[Deferred-Traps-and-Signal-Safety]]

Next: [[Command-Hashing]]

See also: [[Functions-and-Scope]], [[Namerefs-and-Dynamic-Scope]], [[Simple-Commands-and-Assignment-Prefixes]], [[Special-Built-ins-versus-Utilities]], [[Environment-Variables-and-Inheritance]], [[Subshells-and-the-Execution-Environment]], [[Shellshock]], [[Bash-POSIX-Mode]], [[Command-Execution-in-execute_cmd-c]], [[Word-Expansion-in-subst-c]], [[Null-versus-Unset]], [[How-to-Write-a-Shell]]

## Further reading

- POSIX.1-2024 XCU 2.9.1.2 Variable Assignments and 2.9.5 Function Definition Command (`https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html`): the exact wording on special built-in persistence and the unspecified function case.
- POSIX.1-2024 XBD 8.1 Environment Variable Definition (`https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html`): what an environment name may contain, which is what bash's `invalid_env` passes around.
- GNU bash 5.3 `variables.c`, `execute_cmd.c` (`execute_function`, `execute_simple_command`, `execute_builtin`), `builtins/declare.def` and `builtins/evalstring.c` (`https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz`): the implementation this note cites by function name.
- GNU bash 5.3 `COMPAT`, `NEWS`, and `CHANGES` in the same tarball: the release-by-release record of the POSIX-mode and `local` changes.
- bash43-025 through bash43-030 (`https://ftpmirror.gnu.org/bash/bash-4.3-patches/`): the primary record of the Shellshock repairs, including the `BASH_FUNC_` encoding in bash43-027.
- NVD records for CVE-2014-6271, CVE-2014-7169, CVE-2014-7186, CVE-2014-7187, CVE-2014-6277, and CVE-2014-6278 (`https://nvd.nist.gov/`): the vendor-neutral descriptions and dates.
- Linux `execve(2)` (`https://man7.org/linux/man-pages/man2/execve.2.html`): `MAX_ARG_STRLEN` and the total environment limits that bound exported functions.
- dash `src/var.c` (`https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/var.c`): `localcmd` and `mklocal`, the undo-list alternative to bash's context stack.
