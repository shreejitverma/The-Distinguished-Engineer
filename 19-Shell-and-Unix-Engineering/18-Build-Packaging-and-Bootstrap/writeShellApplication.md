---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/build-support/trivial-builders/default.nix"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/build-support/trivial-builders/test/writeShellApplication.nix"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/doc/build-helpers/trivial-build-helpers.chapter.md"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/lib/strings.nix"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/stdenv/generic/default.nix"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/top-level/all-packages.nix"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://github.com/NixOS/nixpkgs/archive/nixos-unstable.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/refs/tags"
  - "https://github.com/NixOS/nixpkgs/commit/89979c9c5b"
  - "https://github.com/NixOS/nixpkgs/commit/a64766913f"
  - "https://github.com/NixOS/nixpkgs/commit/ac20bcf449"
  - "https://github.com/NixOS/nixpkgs/commit/82b26280e3"
  - "https://github.com/NixOS/nixpkgs/commit/3c031f3f8a"
---

# writeShellApplication

> [!summary] Claim
> `pkgs.writeShellApplication` turns a body of bash into a store path whose first lines pin the interpreter, the `set -o` strictness options, the exported environment, and a `PATH` built from declared dependencies, and it refuses to build the result unless `bash -n` and ShellCheck pass.

Part of [Build, Packaging, and Bootstrap](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a Nix function that concatenates a generated header (shebang, `set -o errexit`, `set -o nounset`, `set -o pipefail`, `runtimeEnv` assignments, `export PATH=...`) and your `text`, writes it to `$out/bin/NAME`, and runs `bash -n -O extglob` plus ShellCheck during the build (nixpkgs master, as of 2026-11).
- Rule: list every external command in `runtimeInputs`, set `inheritPath = false` when the script must not depend on its caller's `PATH`, and treat a ShellCheck failure as a build failure to fix, not to exclude.
- Trap: the header makes `errexit` look like a safety net, but it is ignored in `if`, `&&`, `||` and function-in-`||` contexts, `x=$(cmd)` in bash does not inherit it, and `export V=$(cmd)` masks the failure.
- Portability fact: the generated shebang is the store's bash (5.3p20 in nixos-unstable on 2026-11-28), so `text` is bash, not POSIX `sh`; the same header is a fatal error under a `dash` without `pipefail` (macOS `/bin/dash`, measured).
- When not to use it: scripts that must run outside Nix with an unknown shell (use a POSIX `sh` script), and programs that outgrow glue (use a typed language and a proper package builder).

## Mental model

```mermaid
flowchart LR
  A["Nix expression<br/>name, text, runtimeInputs,<br/>runtimeEnv, bashOptions,<br/>inheritPath"] --> B["generated text<br/>shebang + set -o lines<br/>+ env + export PATH + text"]
  B --> C["writeTextFile builder<br/>printf to $out/bin/NAME<br/>chmod +x"]
  C --> D["checkPhase (eval)<br/>bash -n -O extglob<br/>shellcheck"]
  D -->|"pass"| E["store path<br/>read-only, references<br/>bash and each input"]
  D -->|"fail"| F["build error<br/>no output path"]
  E --> G["run time<br/>kernel execve reads #!<br/>bash runs header, then text"]
```

The Nix expression is evaluated to one string.
`writeTextFile` writes that string to `$out/bin/NAME` and marks it executable, then `eval`s the `checkPhase` string, which by default runs the shell dry run and ShellCheck over the file.
A failing check aborts the build, so no store path exists for a script that does not parse or does not lint clean.
At run time the kernel reads the `#!` line, starts the store's bash with the script path, and bash executes the header lines, which set options and `PATH`, before it reaches your text.

## How it works

### The function and the builder under it

`writeShellApplication` lives in `pkgs/build-support/trivial-builders/default.nix` (nixpkgs master, fetched 2026-11-28).
It takes `name`, `text`, `runtimeInputs` (default `[ ]`), `runtimeEnv` (default `null`), `meta`, `passthru`, `checkPhase` (default `null`), `excludeShellChecks` (default `[ ]`), `extraShellCheckFlags` (default `[ ]`), `bashOptions` (default `errexit`, `nounset`, `pipefail`), `derivationArgs` (default `{ }`), and `inheritPath` (default `true`).
It forwards to `writeTextFile` with `executable = true`, `destination = "/bin/${name}"`, `allowSubstitutes = true`, and `preferLocalBuild = false`, so the result can come from a binary cache and can build on a remote builder.

`writeTextFile` is itself a `stdenvNoCC.mkDerivation` extension with `__structuredAttrs = true` and `strictDeps = true`.
Its `buildCommand` is five steps: `target=$out$destination`, `mkdir -p "$(dirname "$target")"`, write the text with `printf "%s" "$text" > "$target"` (or move the file named by `$textPath`), `chmod +x "$target"` when `executable` is set, then `eval "$checkPhase"`.
The check is therefore ordinary shell evaluated inside the builder, with `$target` in scope, which is why a custom `checkPhase` receives `$target` (the chapter `trivial-build-helpers.chapter.md` documents this).

### The generated header

The `text` argument is a Nix indented string built from five pieces, and the lab's `wsa-gen.sh` re-implements each one and is compared byte for byte with what `nix eval` produced:

1. `#!` followed by `runtimeShell`.
   In `all-packages.nix`, `runtimeShell = "${runtimeShellPackage}${runtimeShellPackage.shellPath}"` and `runtimeShellPackage` is `bashNonInteractive` (or `rubash` on Windows hosts).
   The captured shebang on 2026-11-28 was `#!/nix/store/glmhn7dgp82whw0zb942w653g6di3p6j-bash-5.3p20/bin/bash`, 66 characters including `#!`.
2. One `set -o OPTION` line per `bashOptions` entry, joined by newlines.
   With `bashOptions = [ ]` the join is empty, which leaves a blank line (golden file `none.body`).
3. For `runtimeEnv`, one `NAME=VALUE` and one `export NAME` per attribute, in attribute-name order, using `lib.toShellVar`.
   Strings go through `lib.strings.escapeShellArg`: a non-empty value of only ASCII letters, digits, and the characters `,._+:@%/-` stays bare, anything else (including the empty string) is single-quoted with each `'` written as `'\''`.
   A Nix list becomes `declare -a NAME=(...)` and an attribute set becomes `declare -A NAME=([k]=v ...)`, each followed by `export NAME`.
   Booleans and integers go through `toString`, so `true` is `1` and `false` is the empty string (captured: `B=1`, `F=''`).
   `toShellVar` throws if the name is not a valid POSIX shell name.
4. A blank line, then `export PATH="..."`.
   The inside of the quotes is the colon join of two optional parts: `lib.makeBinPath runtimeInputs` when the list is non-empty, then the literal `$PATH` when `inheritPath` is true.
   `makeBinPath` is `makeSearchPathOutput "bin" "bin"`, so each derivation contributes its `bin` output (or `out`) plus `/bin`, and a plain string input contributes `STRING/bin`.
   The value is inserted without escaping, which is why a string input like `"/opt/my tools"` works (the double quotes protect the space) and `"$HOME/x"` would expand at run time.
5. A blank line, your `text`, and a final newline.

### The two checks

The default `checkPhase` is `runHook preCheck`, then `${stdenv.shellDryRun} "$target"`, then ShellCheck, then `runHook postCheck`.
`stdenv.shellDryRun` is `"${stdenv.shell} -n -O extglob"` (`pkgs/stdenv/generic/default.nix`).
The comment there explains the option: `-n` skips `shopt -s extglob` commands, and extglob changes how bash parses patterns, so the dry run enables it unconditionally.
The lab shows the effect: `case $1 in +(a|b))` after `shopt -s extglob` passes `bash -n -O extglob` and fails plain `bash -n` with ``syntax error near unexpected token `('`` (bash 3.2.57 and 5.3.20, measured; bash quotes the token with a backtick and an apostrophe).

POSIX defines `-n` in `set`: "The shell shall read commands but does not execute them; this can be used to check for shell script syntax errors" (POSIX.1-2024 XCU 2.15, `set`).
Bash implements it as `noexec` in `builtins/set.def` (bash-5.3 `builtins/set.def`, the `o_options` table maps `noexec` to `-n`).
Nothing runs, so the dry run cannot find a bug that needs execution; it finds only parse errors.

ShellCheck runs through `lib.getExe shellcheck-minimal` with `--exclude CODES` built from `excludeShellChecks` and the strings from `extraShellCheckFlags`, but only when `shellcheck-minimal.compiler.bootstrapAvailable` is true.
On a platform without a bootstrap GHC (the source comment names risc-v) the ShellCheck step is the empty string and only the dry run happens.
ShellCheck reads the shebang to choose a dialect, so it checks `text` as bash.
The nixos-unstable build on 2026-11-28 used ShellCheck 0.11.0.

A failing check prints the diagnostics in the build log.
Captured on 2026-11-28 for the text `f=$1` then `cat $f`:

```text
In /nix/store/sbzvyscix2x0d656jr6hf9xqcbjfkqns-bad/bin/bad line 9:
cat $f
    ^-- SC2086 (info): Double quote to prevent globbing and word splitting.
```

The line number counts the header: with no `runtimeEnv` the header is seven lines, so `cat $f` on line 2 of `text` is line 9 of the file.
Note that SC2086 is severity `info` and still failed the build, because ShellCheck exits nonzero on any finding.
A syntax error fails earlier with the shell's own message and exit code 2 (captured: ``line 9: syntax error: unexpected end of file from `if' command on line 8``; Homebrew bash 5.3.20 prints the same form and status 2 for `bash -n`, measured).

### What the header does at run time

`set -o errexit`, `nounset` and `pipefail` are the long names of `-e`, `-u` and the POSIX.1-2024 `pipefail` option; the chapter's doc text lists them as the defaults.
Their exact semantics are covered in other notes: [[errexit-Semantics-and-Exceptions]], [[pipefail-and-PIPESTATUS]] and [[inherit_errexit-and-errtrace]].
The parts that matter for this builder:

- `errexit` (POSIX.1-2024 XCU 2.15, `set -e`): the shell exits when a command fails, except that the setting is ignored "when executing the compound list following the `while`, `until`, `if`, or `elif` reserved word, a pipeline beginning with the `!` reserved word, or any command of an AND-OR list other than the last", and the failure of any individual command in a multi-command pipeline or of the subshell of a command substitution "shall not cause the shell to exit".
  The standard's own APPLICATION USAGE warns that the setting is ignored within a function that is itself the left side of `||`, and the lab asserts that output in every shell.
- `nounset`: expanding an unset parameter other than `@` and `*` is an expansion error, which for a non-interactive shell means exit (POSIX.1-2024 XCU 2.8.1 table, "Expansion error").
- `pipefail`: the pipeline's status is derived from all commands, not only the rightmost (POSIX.1-2024 XCU 2.9.2).
  Bash implements the derivation in `raw_job_exit_status` in `jobs.c`: when the job has the `J_PIPEFAIL` flag, which `stop_pipeline` sets from `pipefail_opt`, it scans every process and keeps the last nonzero status (bash-5.3 `jobs.c`, `raw_job_exit_status` and `stop_pipeline`).
  The option was added in bash 3.0 (bash-5.3 `NEWS`, section for bash-3.0), so even macOS's bash 3.2.57 has it.

The command substitution rule has a bash-specific twist.
In `command_substitute` bash saves and clears `errexit` when `inherit_errexit` is zero:
"When inherit_errexit option is not enabled, command substitution does not inherit the -e flag."
The next comment words say it "is enabled when Posix mode is enabled" (bash-5.3 `subst.c`, `command_substitute`, which sits next to the same comment in `function_substitute`).
`inherit_errexit` arrived in bash 4.4 (bash-5.3 `NEWS`, bash-4.4 section).
So `x=$(false; echo still)` leaves `x=still` in bash outside POSIX mode, while dash, zsh, ksh93, mksh, yash, posh, and bash in POSIX mode or with `shopt -s inherit_errexit` exit at `false`, and the failed substitution makes the assignment fail.
BusyBox ash 1.37.0 sides with default bash: it prints `x=still` (shell matrix, 2026-12).
The lab asserts exactly that split (`errexit inside a command substitution...`).

### PATH, in detail

At run time the header executes `export PATH="DECLARED:$PATH"` (or only one side).
Bash searches left to right, so declared directories shadow anything the caller had.
POSIX.1-2024 XBD 8.3 `PATH` says:
"A zero-length prefix is a legacy feature that indicates the current working directory."
The text lists three spellings: two adjacent colons, an initial colon, or a trailing colon.
It also says: "If PATH is unset or is set to null ... the path search is implementation-defined."
Two consequences follow from the template, both measured here:

- If the caller's `PATH` is empty and `inheritPath = true`, the header produces `DECLARED:` and the trailing empty prefix puts the current directory on the search path (lab test `an empty inherited PATH leaves a trailing colon...`).
- If `inheritPath = false` and `runtimeInputs = [ ]`, the header produces `export PATH=""`.
  Bash, zsh and dash then search the current directory (measured), while ksh93u+ 2012-08-01 searches nothing and reports `not found` (measured).
  The nixpkgs test `test-no-inherit-path-no-runtimeInputs` only asserts that `${#PATH}` is 0.

Before commit `3c031f3f8a` (authored 2026-03-13, committed 2026-03-17, "fix inheritPath without runtimeInputs") `inheritPath = false` was honored only when `runtimeInputs` was non-empty; the commit message says a script with no dependencies "was not possible" to run with a clean `PATH`.
`inheritPath` itself came in commit `82b26280e3` (2025-02-16, "optionally do not inherit PATH"; dates from the GitHub commits API, as of 2026-11).

### Store path and closure

The store path is read-only (`-r-xr-xr-x`, size 227 bytes for the demo script) and references the two store paths whose names appear in its text: `nix path-info --json` listed exactly `coreutils-9.12` and `bash-5.3p20` as references.
That is how a `runtimeInputs` entry becomes a run-time dependency without any manifest: Nix scans the output for the hash part of each input store path, so the shebang and the `PATH` line keep bash and the tools alive in the closure.
(Reference scanning is Nix core behavior; the measurement above is the evidence this note relies on.)

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Default `bashOptions` | `errexit`, `nounset`, `pipefail` | nixpkgs `default.nix` and the chapter, fetched 2026-11-28 |
| Header length with no `runtimeEnv` | 7 lines before `text` (shebang, 3 option lines, blank, `export PATH`, blank) | golden files in the lab, byte-compared with `nix eval` output (2026-11-28) |
| Captured shebang | 66 characters including `#!` | measured with `awk length` on the built demo script, 2026-11-28 |
| Kernel limit on the `#!` line | 255 characters since Linux 5.1, 127 before; `BINPRM_BUF_SIZE` is 256 | execve(2) man page "Interpreter scripts" and `include/uapi/linux/binfmts.h` |
| Kernel behavior on a too-long line | an interpreter path that is cut off is rejected with `ENOEXEC`; only arguments may be truncated | `fs/binfmt_script.c`, `load_script`, comment above `strnchr` |
| Demo script size | 227 bytes; `uppercase-file` 341 bytes | `ls -l` on the built outputs, 2026-11-28 |
| References of the demo script | 2 (`coreutils-9.12`, `bash-5.3p20`) | `nix path-info --json`, 2026-11-28 |
| Wall time to build a trivial script, ShellCheck on | 1.85 s | one run, Determinate Nix 3.21.1 (Nix 2.34.7), macOS arm64, store warm; one sample, not a benchmark |
| Same script with `checkPhase = ""` | 0.88 s | same machine and conditions, one run |
| `pipefail` introduced in bash | 3.0 | bash-5.3 `NEWS` |
| `inherit_errexit` introduced in bash | 4.4 | bash-5.3 `NEWS` |
| `writeShellApplication` added to nixpkgs | authored 2021-10-12, committed 2021-11-08, commit `89979c9c5b` ("writeShellApplication: init") | GitHub commits API for `trivial-builders.nix` |
| `runtimeEnv`, `bashOptions` | authored 2024-01-12, committed 2024-02-02 (`a64766913f`, `ac20bcf449`) | GitHub commits API for `trivial-builders/default.nix` |
| Lab | 24 bats tests, all passing under bash 5.3.20, bash 3.2.57, zsh 5.9 (native and `sh` emulation), `/bin/dash`, Homebrew dash 0.5.13.5, ksh93u+ 2012-08-01, and `/bin/sh` on the author's Mac | run once per shell on 2026-11-28 |

## Portability

The generated file is bash by construction, so "portability" here means two things: which shells accept the header if someone runs the text through a different interpreter, and which behaviors of the header's options differ.
Cells marked "lab" were measured by running the lab on the author's Mac on 2026-11-28; cells marked "lab arm" are asserted by the lab but could not be run here, so the integrator's matrix decides them.

| Shell | `set -o pipefail` accepted | Failing `x=$(false; echo still)` under `set -e` | Empty `PATH` searches cwd | Notes |
| --- | --- | --- | --- | --- |
| POSIX sh | yes, required by POSIX.1-2024 XCU 2.15 `set` | the substitution subshell failing does not by itself exit (XCU 2.15 `set`); the assignment status can still end the shell (lab) | implementation-defined (POSIX.1-2024 XBD 8.3) | trailing or leading colon is cwd by the legacy rule |
| macOS bash 3.2.57 (`/bin/bash`) | yes (lab) | prints `x=still`; exits in POSIX mode (lab) | yes (lab) | `shopt -s inherit_errexit` does not exist; an empty array under `nounset` is "unbound variable" (measured) |
| current bash (5.3.20) | yes (lab) | prints `x=still`; exits with `inherit_errexit` or in POSIX mode (lab) | yes (lab) | the shell the template targets |
| zsh 5.9 native | yes (lab) | exits (lab) | yes (lab) | unquoted `$var` does not field split, which broke the lab's first `wsa-check.sh` |
| zsh 5.9 `--emulate sh` | yes (lab) | exits (lab) | yes (lab) | field splitting returns |
| dash | macOS `/bin/dash`: no (`set: Illegal option -o pipefail`, status 2, measured); Homebrew dash 0.5.13.5: yes (lab); upstream 0.5.12 (2022-12-11): no, because dash gained `pipefail` with "jobs: Implement pipefail option" (2024-04-05), shipped from 0.5.13 (dash git history) | exits (lab) | yes (lab) | the unconditional `set -o pipefail` line is fatal where unsupported |
| ksh93 | yes (lab, ksh93u+ 2012-08-01) | exits (lab) | no on 93u+ 2012 (lab); 93u+m: lab arm accepts either | with `pipefail`, `false \| cat` sets status 1 but `set -e` does not fire (lab) |
| mksh R59 | yes (matrix) | exits (matrix) | not reached: the lab script ends at `printf` first | no `printf` built-in, so with an empty `PATH` the script dies at `printf` with `inaccessible or not found`, status 127 (matrix, 2026-12) |
| yash 2.58.1 | yes (yash 2.58.1 reports `pipefail` statuses, measured in the shell matrix) | exits (matrix, 2026-12) | not reached: the lab script ends at `printf` first | `echo`, `printf`, `test` and `[` are substitutive built-ins that run only when the external command is also on `PATH`, so with `inheritPath = false` even `echo` is `no such command` unless `runtimeInputs` provides it (matrix, 2026-12) |
| BusyBox ash 1.37.0 | yes (matrix) | prints `x=still`, as bash outside POSIX mode (matrix, 2026-12) | lab arm accepts either | |
| posh 0.14.1 | no (matrix) | exits (matrix, 2026-12) | not reached: the lab script ends at `printf` first | no `printf` built-in, so an empty `PATH` ends the script at `printf: not found`, status 127; `errexit` also ignores the last command of an AND-OR list, so `true && false` does not exit (matrix, 2026-12) |

Utilities: `runtimeInputs` exists so that the implementation behind `tr`, `grep` or `sed` is the one in the store (GNU coreutils 9.12 in the captured build), not whatever BSD, macOS, BusyBox or uutils binary the caller's `PATH` finds; with `inheritPath = true` the declared directories win only for names they contain.
One shell-level difference the lab hit by accident: `command -v` on a path containing a space prints the path single-quoted in ksh93u+ 2012-08-01 and bare in bash, dash and zsh (measured), so compare behavior (run the tool) rather than `command -v` output.

## Worked example

The lab is [lab](../labs/18-writeshellapplication/).
It has three layers: `wsa-gen.sh` re-implements the template in POSIX `sh` and is compared byte for byte with text produced by a real `nix eval` (golden files), `wsa-check.sh` re-implements the dry-run check, and `uppercase-file.sh` with `default.nix` is a real application that I built with Nix.

`uppercase-file.sh`, verbatim:

```sh
#!/bin/sh
if [ "$#" -ne 1 ]; then
  printf '%s\n' 'usage: uppercase-file FILE' >&2
  exit 64
fi

exec tr '[:lower:]' '[:upper:]' <"$1"
```

`default.nix`, verbatim:

```nix
{ nixpkgs }:
let
  pkgs = import nixpkgs { };
in
pkgs.writeShellApplication {
  name = "uppercase-file";
  runtimeInputs = [ pkgs.coreutils ];
  runtimeEnv = { LC_ALL = "C"; };
  inheritPath = false;
  text = pkgs.lib.removePrefix "#!/bin/sh\n" (
    builtins.readFile ./uppercase-file.sh
  );
}
```

Built on 2026-11-28 with `nix build --impure --expr 'import ./default.nix { nixpkgs = builtins.fetchTarball "https://github.com/NixOS/nixpkgs/archive/nixos-unstable.tar.gz"; }'`, the file `result/bin/uppercase-file` is:

```text
#!/nix/store/glmhn7dgp82whw0zb942w653g6di3p6j-bash-5.3p20/bin/bash
set -o errexit
set -o nounset
set -o pipefail
LC_ALL=C
export LC_ALL

export PATH="/nix/store/85xccc0wq2nqmp5ivaqbbb36mr5pkxxf-coreutils-9.12/bin"

if [ "$#" -ne 1 ]; then
  printf '%s\n' 'usage: uppercase-file FILE' >&2
  exit 64
fi

exec tr '[:lower:]' '[:upper:]' <"$1"
```

The file also ends with one empty line, because `builtins.readFile` keeps the source's final newline and the template appends another (341 bytes in all, `ls -l` on the store path).

Run with an empty environment (`env -i`), it printed the following, and the lab's last two tests assert the same behavior for `uppercase-file.sh` under the shell under test:

```text
$ printf 'build 42\n' > './-build label'
$ env -i result/bin/uppercase-file '-build label'
BUILD 42
$ env -i result/bin/uppercase-file; echo "rc=$?"
usage: uppercase-file FILE
rc=64
```

The generator and its golden comparison, simplified excerpt of the first test in `write-shell-application.bats`:

```bash
@test "default application: shebang line and body equal nixpkgs output" {
  generate 'echo "hi $(echo x | tr x y)"' -s "$bash_store" -p "$coreutils_bin"
  first=$(head -n 1 "$out")
  [ "$first" = "#!$bash_store" ]
  tail -n +2 "$out" >"$BATS_TEST_TMPDIR/body"
  cmp "$BATS_TEST_TMPDIR/body" "$BATS_TEST_DIRNAME/golden/default.body"
}
```

`golden/default.body` is the real `nix eval --raw` text minus its first line:

```text
set -o errexit
set -o nounset
set -o pipefail

export PATH="/nix/store/85xccc0wq2nqmp5ivaqbbb36mr5pkxxf-coreutils-9.12/bin:$PATH"

echo "hi $(echo x | tr x y)"
```

Captured with `LAB_SHELL=/opt/homebrew/bin/bash bats --tap write-shell-application.bats` (bash 5.3.20):

```text
1..24
ok 1 default application: shebang line and body equal nixpkgs output
ok 2 runtimeEnv entries, escapeShellArg quoting and inheritPath=false equal nixpkgs output
ok 3 a custom bashOptions list and an empty runtimeInputs list equal nixpkgs output
ok 4 bashOptions = [ ] with inheritPath = false leaves two blank lines and an empty PATH
ok 5 escapeShellArg leaves safe words bare and quotes everything else
ok 6 runtimeEnv values round-trip through the generated script and reach child processes
ok 7 a runtimeEnv name that is not a valid shell name is refused before anything is written
ok 8 runtimeInputs directories come before the inherited PATH
ok 9 inheritPath = true still finds a tool that only the inherited PATH has
ok 10 inheritPath = false hides the inherited PATH completely
ok 11 an empty inherited PATH leaves a trailing colon that searches the current directory
ok 12 inheritPath = false without runtimeInputs sets PATH to the empty string
ok 13 without pipefail a failing pipeline stage is ignored
ok 14 the default header aborts on a failed pipeline stage, or the shell rejects pipefail
ok 15 nounset aborts on an unset variable and its absence does not
ok 16 errexit is ignored in the places POSIX lists and fires on the last command of an AND-OR list
ok 17 export NAME=$(cmd) masks the failure that a bare assignment does not
ok 18 errexit inside a command substitution depends on the shell and on bash's mode
ok 19 the dry-run check reports a syntax error and executes nothing
ok 20 the dry-run check passes a valid script without running it
ok 21 -O extglob is what lets the dry run parse an extglob pattern
ok 22 an array in runtimeEnv is declared but not exported to children
ok 23 uppercase-file translates ASCII from an option-like filename with spaces
ok 24 uppercase-file rejects missing arguments before opening input
```

The generator is a model of the template, not nixpkgs itself: it takes string values only, takes `runtimeInputs` as an already-joined `makeBinPath` string, and does not sort `runtimeEnv` (Nix attribute sets iterate in name order).
The golden files are what tie it to the real thing, and a future nixpkgs change to the template will show up as a golden mismatch when someone regenerates them.

## Pitfalls

> [!warning] errexit is not a safety net
> Trigger: `f() { step1; step2; }; f || report` or `if f; then ...` with the default header.
> Symptom: `step1` fails and `step2` still runs, because `-e` is ignored inside the function when `f` is on the left of `||` (POSIX.1-2024 XCU 2.15 `set`, APPLICATION USAGE; the lab asserts `function-in-||: reached` in every shell).
> Fix: test explicitly (`step1 || return`), or restructure so the function is not a condition.

> [!warning] A failing command substitution aborts silently or not at all, depending on the form
> Trigger: `n=$(grep -c foo "$1")` where grep exits 1 for zero matches, versus `export N=$(grep -c foo "$1")`.
> Symptom: the first form exits the script with status 1 and no message (measured: `n=$(grep -c nomatch /dev/null)` gives rc=1 under `set -e`); the second continues because `export` returns 0 (lab test 17, all shells).
> Fix: assign first and export on the next line, and handle the status deliberately: `n=$(grep -c foo "$1" || true)`.

> [!warning] bash does not apply errexit inside `$(...)`
> Trigger: `x=$(cmd1; cmd2)` where `cmd1` fails and the substitution is not in POSIX mode.
> Symptom: `cmd2` runs, `x` holds its output, and the failure vanishes (measured: `x=still`); dash and zsh would have exited.
> Fix: put `shopt -s inherit_errexit` at the top of `text` (bash 4.4 and later, `subst.c` `command_substitute` honors it), or check the pieces separately.

> [!warning] pipefail turns SIGPIPE into a failure
> Trigger: `yes | head -n 1` or `producer | grep -q pattern` under the default header.
> Symptom: the producer is killed by SIGPIPE, `PIPESTATUS` is `141 0`, and `errexit` aborts the script (measured with bash 5.3.20: output `y`, rc=141).
> Fix: drop `pipefail` for that script through `bashOptions`, or capture the producer's output first.

> [!warning] The text is bash, and a shebang inside it is a comment
> Trigger: pasting a script that starts with `#!/bin/sh` or `#!/usr/bin/env bash` into `text`.
> Symptom: nothing fails, the line becomes a comment on line 8, and the script runs under the store's bash 5.3p20 anyway (measured: `echo "$BASH_VERSION"` printed `5.3.20(1)-release`).
> Fix: delete the shebang; if the code must be POSIX `sh`, do not use this builder, because ShellCheck would also lint it as bash and hide `sh` portability bugs.

> [!warning] `${...}` in `text` is Nix antiquotation
> Trigger: bash `${#PATH}` or `${var:-x}` written inside a Nix `''...''` string.
> Symptom: Nix reads `${...}` as interpolation at evaluation time; `${#PATH}` fails with a Nix syntax error (measured), and `${name}` is looked up as a Nix variable.
> Fix: escape as `''${...}`, exactly as the nixpkgs test `test-no-inherit-path-no-runtimeInputs` writes `''${#PATH}`; or read the body from a separate file with `builtins.readFile`, as this note's `default.nix` does.

> [!warning] Arrays in runtimeEnv are declared, not exported
> Trigger: `runtimeEnv = { LIST = [ "1" "2" ]; };`.
> Symptom: the generated header has `declare -a LIST=(1 2)` then `export LIST`, the script sees the array, and children see nothing (captured: `child sees L=[none]`; lab test 22 asserts that bash does not export arrays).
> Fix: pass a scalar (a joined string) when a child process needs the value.

> [!warning] ShellCheck makes style findings fatal, and the line numbers are shifted
> Trigger: `cat $f` or an unused variable in `text`.
> Symptom: the build fails with `SC2086` or `SC2034` at `line 9` for what is line 2 of your text, because the header counts.
> Fix: fix the code; use `excludeShellChecks = [ "SC2016" ]` only for a documented false positive; `checkPhase = ""` removes both checks and should be a last resort.

> [!warning] An empty or unset PATH reaches the current directory
> Trigger: `inheritPath = true` run by a caller whose `PATH` is empty, or `inheritPath = false` with no `runtimeInputs`.
> Symptom: `PATH="DECLARED:"` or `PATH=""` makes bash search the current directory (lab tests 11 and 12), so a file named like a command in an attacker-writable directory runs.
> Fix: give `runtimeInputs` at least one entry, and call external commands only by names that those inputs provide.

## Security and robustness

- The store path is world-readable (`-r-xr-xr-x`, owner root), so `text` and every `runtimeEnv` value are readable by every local user; never put a credential in either.
  Read secrets at run time from a file or the environment.
- `runtimeEnv` values are escaped by `escapeShellArg`, so a value containing `'`, `$` or a backtick round-trips as data (lab test 6 pushes a value containing all of them through the generated script and a child process).
  `runtimeInputs` strings are not escaped, because they are inserted inside double quotes, so a string input is trusted code: `"$HOME/x"` expands at run time and a `"` or backtick in it would change the script.
- `inheritPath = true` appends the caller's `PATH` after the declared directories.
  That is convenient and weakens the pin: a command not provided by `runtimeInputs` resolves to whatever the caller has.
  Set `inheritPath = false` for anything that runs privileged, in CI, or from a service manager, and list the tools.
  See [[PATH-Hijacking]] and [[Command-Search-and-PATH]] for the attack and the lookup rules.
- Because `checkPhase` is `eval`ed by the builder, anything you pass in a custom `checkPhase` runs at build time with the build user's privileges; it is part of the build, not of the script.
  `derivationArgs` are build-time only (the chapter says so), so a variable set there is absent when the script runs.
- The default checks are a supply-chain control for your own code: a script that does not parse never reaches the store.
  They do not make the script safe: ShellCheck does not know your data's trust boundary, and `set -u` does not quote anything.
  Quoting rules live in [[Quoting-Backslash-Single-and-Double]] and the lint families in [[ShellCheck-Warning-Families]].
- Robustness limits: the dry run only parses; `pipefail` plus `errexit` can abort on SIGPIPE; and the header forces `exit` semantics that interact with `trap ... EXIT` handlers, so cleanup belongs in a trap, not after the last command.

## The principal's view

The decision is whether a script is a deployment artifact or a program.
For glue that is a few dozen lines, calls five or six tools, and must run the same on a laptop, in CI, and in a NixOS service unit, `writeShellApplication` is the right default: the build proves it parses and lints, the closure proves which tool versions it uses, and the store path is immutable.
It beats `writeShellScriptBin` because that builder gives you only a shebang and the `stdenv.shellDryRun` check, `bash -n -O extglob` (the same file shows no options, no `PATH`, no ShellCheck).

The downside is that you buy bash and Nix together.
The text cannot run on a host without the store, ShellCheck's build cost rides on every rebuild (1.85 s versus 0.88 s in the one sample above, small but not free in a large closure), and the default options give a false sense of rigor that experienced shell authors know to doubt (see [[Unofficial-Strict-Mode-Critique]]).

My rule of thumb, which is judgment and not a measurement: once the text needs data structures, argument parsing beyond a `case`, retries, or tests of its own, move it to a language with types and a normal package builder, and keep a thin `writeShellApplication` wrapper only if you want a stable entry name.
For portable installers that must run before Nix or any package manager exists, write POSIX `sh` and treat bash as an enhancement, as [[Installer-Script-Design]] and [[Portable-sh-for-configure]] describe.
For consumers on macOS without Nix, the same program is shipped differently, which is the next note's subject ([[Homebrew-Formulas]]).

## Interview questions

> [!question] L5: What does `writeShellApplication` put in the file before your text, and why those lines?
>
> > [!success]- Answer
> > It writes the store bash's shebang, one `set -o` line per `bashOptions` entry (default `errexit`, `nounset`, `pipefail`), the `runtimeEnv` assignments with `export`, and an `export PATH=...` line.
> > The shebang pins the interpreter, the options make most failures stop the script, and the `PATH` line makes the declared tools resolvable and, optionally, exclusive.
> > The order matters because the options are active before `runtimeEnv` and `PATH` are touched.
> >
> > Follow-up: Which of those lines changes if `inheritPath = false`?

> [!question] L5: Predict the output and exit status of a `text` that is `false | cat; echo after` with the default `bashOptions`, and with `bashOptions = [ "errexit" "nounset" ]`.
>
> > [!success]- Answer
> > With the default options the script prints nothing and exits 1, because `pipefail` makes the pipeline status 1 and `errexit` aborts.
> > Without `pipefail` the pipeline status is `cat`'s 0, so it prints `after` and exits 0.
> > The lab's tests 13 and 14 assert both outcomes in each shell.
> >
> > Follow-up: What changes under ksh93u+ 2012-08-01?

> [!question] L5: What do `runtimeInputs` do at build time and at run time?
>
> > [!success]- Answer
> > At build time they are derivations whose `bin` directories are written into the `PATH` line as store paths.
> > At run time that line puts them first on `PATH`, and because their store paths appear in the file, Nix records them as references and keeps them in the closure.
> > A plain string entry is accepted and suffixed with `/bin`, but it is not tracked as a dependency.
> >
> > Follow-up: How would you prove a script uses no tool outside its declared inputs?

> [!question] L6: Debug this: the build passes, but at run time the script exits with status 1 and no message when a log file has no matches, and the text is `n=$(grep -c ERROR "$1")` followed by `echo "errors: $n"`.
>
> > [!success]- Answer
> > `grep -c` prints `0` but exits 1 when nothing matches, and under `errexit` a bare assignment takes the status of its command substitution, so the script exits at the assignment.
> > Measured: `n=$(grep -c nomatch /dev/null)` under `set -e` gives rc=1.
> > Fix with `n=$(grep -c ERROR "$1" || true)`, or test the status in an `if`.
> >
> > Follow-up: Why would `export N=$(grep -c ERROR "$1")` not have failed, and why is that worse?

> [!question] L6: The build fails with `SC2086 ... line 9` although your text has only two lines: explain why, and list the ways out in order of preference.
>
> > [!success]- Answer
> > The line number is in the generated file, whose header is seven lines when there is no `runtimeEnv`, so text line 2 is file line 9.
> > First fix the code (quote the expansion).
> > Second, if it is a documented false positive, add that code to `excludeShellChecks`.
> > Last, override `checkPhase`, which also drops the dry run and should be avoided.
> >
> > Follow-up: Why is an `info`-severity finding enough to fail the build?

> [!question] L6: A teammate sets `runtimeEnv = { HOSTS = [ "a" "b" ]; }` and a child process sees an empty `HOSTS`: why, and what is the fix?
>
> > [!success]- Answer
> > The builder emits `declare -a HOSTS=(a b)` then `export HOSTS`, and bash cannot export arrays, so only the shell itself sees the value.
> > Lab test 22 and the captured build both show the child environment has no `HOSTS`.
> > Pass a single string such as `"a b"` and split it in the script, or write the value to a file.
> >
> > Follow-up: How is a boolean `true` serialized, and what would `false` do to `set -u`?

> [!question] L7+: Why does `x=$(false; echo still)` print `x=still` in bash but exit in dash, and what does POSIX say?
>
> > [!success]- Answer
> > POSIX says the failure of a command substitution's subshell does not by itself make the parent exit, and the parent exits only if the resulting simple command fails.
> > In dash the substitution stops at `false` with status 1 (observed; I did not read dash source), the assignment takes that status, and the parent exits.
> > Bash clears `-e` in `command_substitute` unless `inherit_errexit` is set or POSIX mode is on, so the subshell runs to `echo` and succeeds.
> > The lab asserts this split, and it means a `set -e` script has two meanings across shells.
> >
> > Follow-up: What is your portable rewrite of a script that must behave the same in both?

> [!question] L7+: Design the `PATH` policy for a privileged maintenance tool built with `writeShellApplication`: what goes in `runtimeInputs`, what is `inheritPath`, and what can still go wrong?
>
> > [!success]- Answer
> > List every external command, set `inheritPath = false`, and avoid `command -v` on names the inputs do not provide.
> > With `inheritPath = false` and a non-empty list the header is `export PATH="STORE/bin:..."` with no trailing colon, so there is no cwd entry.
> > What can still go wrong: an empty `runtimeInputs` list gives `PATH=""`, which bash searches as the current directory; string inputs are unescaped; and absolute-path invocations bypass the policy.
> > Add a build-time test that runs the script with `env -i` and an empty working directory.
> >
> > Follow-up: How would you detect a command that is not covered by `runtimeInputs` before production?

> [!question] L7+: Argue for or against using `writeShellApplication` for a 600-line operational script.
>
> > [!success]- Answer
> > For: the build gate (parse, ShellCheck), pinned tools, and an immutable artifact are real value, and the script already exists.
> > Against: 600 lines of bash is past the point where the default options are a reliable safety net (`errexit` exemptions, SIGPIPE under `pipefail`, `$(...)` semantics), and the file cannot be unit tested without a harness.
> > My recommendation is to split it, move the logic into a typed program with tests, and keep a short generated wrapper for environment and `PATH`.
> > The decision is judgment, so state the trade-off: you pay a rewrite now to avoid a class of silent failures later.
> >
> > Follow-up: What would you measure to justify the rewrite?

## Related

Prerequisites: [[Nix-Builders-and-stdenv-Phases]]

Next: [[Homebrew-Formulas]]

See also: [[Make-Recipe-Execution]], [[ONESHELL-and-SHELLFLAGS]], [[Autoconf-and-configure]], [[Portable-sh-for-configure]], [[Debian-Maintainer-Scripts]], [[Installer-Script-Design]], [[errexit-Semantics-and-Exceptions]], [[inherit_errexit-and-errtrace]], [[pipefail-and-PIPESTATUS]], [[Command-Search-and-PATH]], [[PATH-Hijacking]], [[env-and-Shebang-Tricks]], [[Unofficial-Strict-Mode-Critique]], [[Hermetic-and-Reproducible-Builds]]

## Further reading

- nixpkgs `pkgs/build-support/trivial-builders/default.nix`: the whole builder, including `writeTextFile` and the default `checkPhase`.
- nixpkgs `pkgs/build-support/trivial-builders/test/writeShellApplication.nix`: the maintainers' own executable specification, including the `''${#PATH}` escape and the `bashOptions` tests.
- nixpkgs `doc/build-helpers/trivial-build-helpers.chapter.md`: the documented argument list and defaults.
- nixpkgs `lib/strings.nix`: `escapeShellArg`, `toShellVar`, `makeSearchPath`, and `makeBinPath`.
- nixpkgs `pkgs/stdenv/generic/default.nix`: `shellDryRun` and the reason it passes `-O extglob`.
- POSIX.1-2024 XCU chapter 2: `set` (`-e`, `-n`, `-u`, `pipefail`), 2.8.1 Consequences of Shell Errors, and 2.9.2 Pipelines.
- POSIX.1-2024 XBD 8.3: the `PATH` variable and the legacy meaning of an empty prefix.
- GNU bash 5.3 source: `subst.c` (`command_substitute`), `jobs.c` (`raw_job_exit_status`), `builtins/set.def`, and `NEWS` for when `pipefail` and `inherit_errexit` arrived.
- Linux `fs/binfmt_script.c` and `execve(2)`: how the kernel parses `#!` and the 255-character limit.
