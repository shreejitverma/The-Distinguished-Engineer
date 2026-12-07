---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/env.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://docs.brew.sh/Formula-Cookbook"
  - "https://docs.brew.sh/Bottles"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/bin/brew"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/formula.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/build.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/formula_installer.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/sandbox.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/extend/pathname.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/extend/ENV/sensitive.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/extend/ENV/super.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/shims/super/cc"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/utils/inreplace.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/cleaner.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/keg_relocate.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/cmd/shellenv.sh"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/docs/Tap-Trust.md"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/docs/Homebrew-Package-Policies.md"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/docs/Formula-Cookbook.md"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/formula_assertions.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/env_config.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/extend/os/mac/sandbox.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/extend/os/linux/sandbox.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/utils/path.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/utils/shebang.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/utils/string_inreplace_extension.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/utils/shell_completion.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/utils/git.rb"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/utils/os.sh"
  - "https://github.com/Homebrew/brew/blob/f6daa52483fad3cf7dc41da4401438bc49d08f69/Library/Homebrew/release_cooldown.rb"
---

# Homebrew Formulas

> [!summary] Claim
> A Homebrew formula is Ruby that drives a build through argv-vector `system` calls inside a sandboxed, environment-scrubbed child process and ships generated `#!/bin/bash` wrappers, so the shell touches a formula at only a few seams, and each seam has a precise quoting and environment contract that you can read and test.

## TL;DR

- Mechanism: `brew install` runs `nice ruby build.rb` in a sandbox with a filtered environment, `Formula#system` forks and `exec`s an argv vector with no shell, and helpers such as `write_env_script` emit `#!/bin/bash` text that the Cleaner makes executable.
- Rule: pass every command as separate arguments, change files with `inreplace` (which fails when nothing matched), and generate a wrapper only from values that cannot contain shell syntax, or single-quote them yourself.
- Trap: `write_env_script` interpolates each value raw between double quotes, so `$(...)`, a backtick, `$VAR`, a `"` or a `\` in the value is live shell syntax on every launch of the tool.
- Portability: the wrapper text is bash by name and relies on `VAR=x exec cmd` exporting `VAR`, which POSIX.1-2024 XCU 2.9.1.2 leaves unspecified for a special built-in; `bin/brew` itself is bash run with `-pu`, and every other shell is refused by a single-bracket guard.
- When not to use it: for a hermetic, pinned, reproducible toolchain use a Nix builder (see [[writeShellApplication]]); for a long shell program do not embed it in a Ruby heredoc, ship it as a file the formula installs.

## Mental model

```mermaid
flowchart LR
  A["bin/brew<br/>shebang bash -pu"] -->|"env -i allowlist<br/>HOMEBREW_ names kept"| B["brew.sh<br/>bash -p"]
  B --> C["nice ruby build.rb<br/>inside the sandbox"]
  C -->|"stage: HOME in buildpath<br/>TZ UTC0, SOURCE_DATE_EPOCH"| D["Formula#install"]
  D -->|"system: fork and exec argv<br/>output to a log file"| E["configure, make, cmake"]
  E -.->|"PATH shim"| F["shims/super/cc<br/>bash header, then ruby"]
  D -->|"write_env_script"| G["bin/tool<br/>bash wrapper text"]
  D --> H["Cleaner<br/>chmod 0555, shebang rewrite"]
  G --> H
  H --> I["Cellar keg<br/>brew link makes symlinks"]
```

`bin/brew` is the only part written as a hand-audited shell program: it filters the environment with `env -i` and re-executes `brew.sh` under `bash -p`.
Ruby takes over from there, and the build runs in a child that the sandbox confines, so a formula starts with a pristine `ENV`.
Inside `install`, each `system` call forks and `exec`s the program with the arguments you gave, writing its output to a numbered log file, and the compiler calls it makes land on a PATH shim that is a bash header over a Ruby program.
When the formula needs a launcher, `write_env_script` writes a small bash file into the keg, the Cleaner fixes its mode, and `brew link` exposes it through a symlink in `HOMEBREW_PREFIX/bin`.

## How it works

### The entry point is a bash program with a fixed shape

`bin/brew` starts with `#!/bin/bash -pu` (brew 7.0.17-35, `bin/brew`).
The first statements are written in POSIX syntax on purpose: `if [ -z "${BASH_VERSION:-}" ]` prints `Error: Bash is required to run brew.` and exits 1, so `sh bin/brew` or `zsh bin/brew` fails cleanly instead of hitting bash-only syntax later.
Only after that does it run `set +o posix`, check `EUID` against `UID`, and require a readable `PWD` and a non-empty `HOME`.

The `-p` in the shebang is the privileged mode.
Measured here, a plain bash sources the file named by `BASH_ENV` and imports an exported function, and `bash -p` does neither, on bash 3.2.57 and bash 5.3.20 (lab tests "a plain bash sources BASH_ENV", "bash -p ignores BASH_ENV", "bash -p does not import exported functions").
That removes the import path abused by CVE-2014-6271, which NVD describes as GNU Bash through 4.3 processing trailing strings after function definitions in environment variable values; I did not run its payload, only measured that the import is skipped.
Two bash details matter here.
The kernel hands the text after the interpreter to the program as one argument (`fs/binfmt_script.c` keeps `i_arg` as a single string and notes that truncating arguments is acceptable), so `-pu` reaches bash as one word and bash expands it into two flags, while `#!/usr/bin/env bash -p` would pass `bash -p` as one word to `env` on Linux (measured in the Debian 13 matrix image: `env: 'bash -p': No such file or directory`, status 127, with GNU `env` suggesting `-S`).
And `bin/brew` also loops over `compgen -A builtin`, unsets any function shadowing a builtin and re-enables the builtin, a second layer against a polluted shell.

Next it loads `brew.env` files with `export_homebrew_env_file`: `while read -r line`, keep only lines starting `HOMEBREW_`, `SUDO_ASKPASS=` or a proxy name, refuse the variables `bin/brew` itself computes, then `export "${line?}"`.
Because the value is never parsed by a shell, Homebrew's own docs say to write literal `NAME=value` lines "without `export` or surrounding shell quotes" (docs/Homebrew-Package-Policies.md).
The loop has the consequences you would predict from `read` in POSIX.1-2024: with `-r` backslashes survive, without `IFS=` the line is trimmed, and a final line with no newline is read with status 1 so the `while` stops before running the body (POSIX.1-2024 XCU read: "If end-of-file is detected before a terminating logical line delimiter is encountered, the variables ... shall be set ... and the exit status shall be 1").
The lab proves each of these (tests under "brew.env").

Then the environment is filtered.
`bin/brew` sets `PATH` to `/usr/bin:/bin:/usr/sbin:/sbin`, copies a fixed list of 23 names plus every `HOMEBREW_*` name into `FILTERED_ENV`, skips empty values, and under `CI` also keeps `GITHUB_*` names unless the name contains `TOKEN`.
It ends with `exec /usr/bin/env -i "${FILTERED_ENV[@]}" /bin/bash -p "${HOMEBREW_LIBRARY}/Homebrew/brew.sh" "$@"`.
`env -i` is the POSIX mechanism: "Invoke utility with exactly the environment specified by the arguments; the inherited environment shall be ignored completely" (POSIX.1-2024 XCU env, OPTIONS).
`brew bundle exec`, `env` and `sh` skip the filter and exec `brew.sh` directly.
The effect is visible from outside: a probe that read `ENV.fetch("PROBE_DIR")` under `brew ruby` raised `key not found` here, because the variable never crossed `env -i`.

### The build runs in a sandboxed child

`FormulaInstaller#build` launches `["nice", *Sandbox.ruby_command("build.rb", formula_path, ...)]` through `Sandbox.run_or_fork`, with comments that explain why: formulae can modify `ENV`, so forking gives each build a pristine one.
The rules differ by phase (formula_installer.rb, `#build`): it denies reading `HOME` (`deny_read_home`, except in an interactive build, which may write `HOME` instead), allows writes to the formula's Cellar area (`allow_write_cellar`) and to the temp and cache locations (`allow_write_temp_and_cache`), or, after a separate fetch phase, to the staging path and system temp directories only, and calls `deny_all_network` unless the formula allows network for the build phase.
`DEFAULT_NETWORK_ACCESS_ALLOWED` is `true` for the three phases `:build`, `:test` and `:postinstall` (`SUPPORTED_NETWORK_ACCESS_PHASES` in formula.rb), and `HOMEBREW_FORMULA_BUILD_NETWORK`, `HOMEBREW_FORMULA_TEST_NETWORK` and `HOMEBREW_FORMULA_POSTINSTALL_NETWORK` override it (env_config.rb), where the value `allow` means online and anything else means offline (`Formula#network_access_allowed?`).
A formula that defines a `fetch` method gets a separate fetch phase and an offline `install`.
On failure the installer removes the keg ("any exceptions must leave us with nothing installed", `FileUtils.rm_r(formula.prefix)`), and a success with an empty prefix raises `Empty installation`.

The mechanism is the platform's.
On macOS the profile is Seatbelt text built from an ERB template in `extend/os/mac/sandbox.rb` and run through `/usr/bin/sandbox-exec -p`: a list of write rules, `(deny file-write*)`, a few `mach-lookup` rules, and a closing `(allow default)`.
The Cookbook describes the user-visible effect: a formula that writes outside its sandbox area gets `Operation not permitted`, "enforced on macOS by `sandbox-exec`".
On Linux (as of 2026-11) `extend/os/linux/sandbox.rb` requires `extend/os/linux/sandbox/landlock` and builds a Landlock ruleset from the same rule list.
`Sandbox` marks itself across `exec` with a read-only descriptor, `INHERITANCE_FD = 198`, "without trusting ENV".
This is also where one of the shell idioms lives: `Sandbox.run_command` runs `/bin/sh -c 'cd "$1" && shift && exec "$@"' brew-sandbox-exec WRITABLE_PATH COMMAND...`.
The `command_name` operand becomes `$0` (POSIX.1-2024 XCU sh, OPERANDS), the directory is `$1`, `shift` drops it, and `exec "$@"` replaces the shell with the command, so its exit status is the sandbox's status; if `cd` fails the `&&` stops the command from running (lab tests "the runner idiom ...").

### Staging, `ENV`, and what the build sees

`Formula#stage` creates `HOME` at `buildpath/.brew_home` (with a `.gitignore` containing `*`), merges `common_sandbox_env`, and calls `ENV.clear_sensitive_environment!` before yielding to the build.
`common_sandbox_env` pins `HOME`, `TMPDIR`, `TEMP` and `TMP`, sets `GIT_CONFIG_GLOBAL` (`Utils::Git.no_global_config_file`, which is `File::NULL`), `PIP_CONFIG_FILE` and `NPM_CONFIG_USERCONFIG` to `/dev/null`, `GIT_TERMINAL_PROMPT=0`, `GOENV=off`, `PYTHONDONTWRITEBYTECODE=1`, and cooldown settings for package managers (`RELEASE_COOLDOWN_DAYS` is 1, as of 2026-11).
`Build#install` adds `SOURCE_DATE_EPOCH` from the source's modified time, `HOMEBREW_FORMULA_BUILDPATH`, `HOMEBREW_FORMULA_PREFIX`, and `TZ=UTC0` with the comment "Avoid make getting confused about timestamps" and a link to homebrew-core pull 87470.

The second filter is name-based.
`EnvSensitive#sensitive?` is `key.match?(/(cookie|key|token|password|passphrase|auth)/i)` and `clear_sensitive_environment!` deletes every matching variable (or, for formula evaluation, swaps in a deferred placeholder that is resolved only at download time).
It is a substring heuristic: `AWS_SECRET_ACCESS_KEY` and `SSH_AUTH_SOCK` match, `MONKEY` matches by accident, and `DATABASE_URL` or `GITHUB_PAT` do not (lab test on the heuristic).
The Formula Cookbook states the two levels: the run environment is filtered by `bin/brew`, then sensitive variables are removed so that "malicious subprocesses" cannot obtain them.

`Superenv#setup_build_environment` then builds the toolchain view.
`PATH` becomes the superenv shim directory, the `opt_bin` of each dependency, extra paths, and `/usr/bin:/bin:/usr/sbin:/sbin`, in that order, with the `opt_bin` of a versioned GCC formula appended last when the chosen compiler is GNU GCC (`Superenv#setup_build_environment`), and entries that do not exist dropped; `MAKEFLAGS` defaults to `-j` plus the job count (`||=`, so an inherited `MAKEFLAGS` wins); `CMAKE_PREFIX_PATH`, `PKG_CONFIG_PATH` and `PKG_CONFIG_LIBDIR` are computed from the dependency graph rather than inherited.
`ENV.deparallelize` deletes `MAKEFLAGS` (and sets `HOMEBREW_MAKE_JOBS` to `1`) for makefiles with races.
`reset` deletes `as_nl`, because configure scripts generated by autoconf 2.61 or later export `as_nl` (per the comment in `Superenv#reset`), which the shim uses as its test for "I am running under configure" (see [[Autoconf-and-configure]]).

### `Formula#system`: argv, no shell, a log per command

`Formula#system(cmd, *args)` builds a pretty command line for display, opens `logs/NN.cmd.log` (the counter and the basename of `cmd`, behind an optional phase prefix from `active_log_prefix`), writes the time, the command and the arguments, then `fork`s.
The child calls `exec_cmd`, which sets `HOMEBREW_CC_LOG_PATH`, reopens both `$stdout` and `$stderr` onto the same log file (onto a pipe in verbose mode), converts every argument with `to_s`, and calls `Kernel.exec(cmd, *args)`.
If `exec` raises, it prints `Failed to execute: CMD` and does `exit! 1`.
The parent waits; on a non-zero status, and when output was not already shown verbosely, it tails the log with `/usr/bin/tail -n N` where `N` is `HOMEBREW_FAIL_LOG_LINES` (default 15), appends the system configuration and the build environment to the log, and raises `BuildError`.
In verbose mode the parent instead reads a pipe line by line and tees it to the log.

The vector form is the whole point.
Ruby's `Kernel#exec` with one string and no shell metacharacters runs the program directly, with metacharacters it hands the string to `sh -c`, and with several arguments it never involves a shell (checked here with `/usr/bin/ruby` 2.6.10: `system("echo a;echo b")` printed `a` and `b`, `system("echo", "a;echo b")` printed `a;echo b`).
The Formula Cookbook says the same thing from the formula author's side: "values *can* contain unescaped spaces if you use the multiple-argument form of `system`" and the `system` documentation in `formula.rb` prefers separate arguments "otherwise a subshell has to be opened first".
The lab shows the failure mode in shell terms: `sh -c "$path"` with a space in `path` exits 127 because the shell splits the path, while `sh -c 'exec "$1"' name "$path"` runs it.
`shell_output`, which `test do` blocks get from `Homebrew::Assertions` (`formula_assertions.rb`, not `formula.rb`), uses exactly that pair: a `Pathname` goes through `/bin/sh -c 'exec "$1"' shell_output PATH`, a `String` goes through `/bin/sh -c CMD`, and it asserts the exit status (default 0) before returning the output.
`std_configure_args` is `["--disable-debug", "--disable-dependency-tracking", "--prefix=PREFIX", "--libdir=LIBDIR"]`, so `system "./configure", *std_configure_args` hands each flag to `./configure` as its own argument (see [[Autoconf-and-configure]] for what `configure` does with them).

### The compiler shim is a shell header over Ruby

The shim directory holds many names (`gcc-14`, `clang++`, `ld`, ...), and the Ruby code dispatches on `arg0`, so one program serves them all.
Its first lines are bash: if `HOMEBREW_RUBY_PATH` is empty it prints `The build tool has reset ENV; --env=std required.` and exits 1; it moves `LD_LIBRARY_PATH` to `HOMEBREW_LD_LIBRARY_PATH`, unsets `RUBYLIB`, and runs `exec "${HOMEBREW_RUBY_PATH}" --enable-frozen-string-literal --disable=gems,did_you_mean,rubyopt -x "$0" "$@"`.
Ruby's `-x` skips text until a `#!` line that contains `ruby`, so the same file is valid bash on the way in and valid Ruby after the `exec`.
The Ruby part classifies the call by `arg0` and the arguments (`mode` returns `:cc`, `:cxx`, `:ccld`, `:cxxld`, `:ccE`, `:cpp` or `:ld`), splits at `--`, and when refurbishing is enabled drops flags such as `-march=...`, `-O2`, `-g` and most `-W` warnings and filters `-I` and `-L` paths through `keep?`, which rejects Cellar and `opt` paths of undeclared dependencies and `/opt/local`, `/opt/boxen/homebrew`, `/opt/X11`, `/sw` and `/usr/X11` (MacPorts, Boxen, X11 and Fink, per the shim's comment).
When `as_nl` is in the environment (`configure?`), it skips the argument rewriting, so the flags configure's own compile tests pass are not stripped.

### Generated wrappers

`Pathname#write_exec_script` and `#write_env_script` (`extend/pathname.rb`) write these texts, captured here from the installed `brew ruby` (brew 7.0.17-35):

```text
#!/bin/bash
exec "/opt/x/bin/tool" "$@"

#!/bin/bash
FOO="a b" BAR="$HOME" exec "/opt/x/bin/tool"  "$@"

#!/bin/bash
FOO="1" exec "/opt/x/bin/tool" --flag "$@"
```

The first is `write_exec_script`, the second is `write_env_script` with a hash (two spaces where the empty `args` string sits), the third is `write_env_script` with a string `args`.
Nothing is escaped: the template is `#{key}="#{value}" ` and `exec "#{target}" ...`.
Modes differ: `write_env_script` ends with `chmod 0555`, `write_exec_script` does a plain write, so its mode follows the umask (re-measured 0555 and 0644 under umask 022 in a bare directory, 2026-11), and `Cleaner#clean` later sets `0555` on every file under `bin`, `sbin` and `lib` that `executable_path?` accepts, which is `Utils::Path.text_executable?` (the regexp `\A#!\s*\S+` on the first 1024 bytes) or the execute bit, and `0444` on the rest.
`write_jar_script` writes `export JAVA_HOME="..."` and `exec "${JAVA_HOME}/bin/java" OPTS -jar "JAR" "$@"`; `env_script_all_files` moves every file of a directory to a destination and leaves a `write_env_script` wrapper in its place and raises `Errno::EEXIST` rather than overwrite.

Why `exec`: the wrapper process is replaced, so signals, the exit status, `ps` and the process tree belong to the real program, and there is no extra process to leak.
Why `"$@"`: it forwards each argument as its own word, including empty ones (lab test "an exec wrapper passes arguments through intact").
Why the assignment prefix works: POSIX.1-2024 XCU 2.9.1.2 says that for a special built-in "variable assignments shall affect the current execution environment before the utility is executed" and that, unless `set -a` is on, "it is unspecified" whether the variables gain the export attribute; `exec` is a special built-in, so the wrapper depends on bash exporting it.
The lab asserts the export in every family (a test with a per-family `case`), and the macOS host measured it for bash 3.2.57, bash 5.3.20, dash, zsh and ksh93u+.

### `inreplace` and shebang rewriting

`Utils::Inreplace.inreplace` reads each file with `File.binread`, wraps it in a `StringInreplaceExtension`, runs `gsub!` or `sub!` (or your block), collects `errors` when `audit_result` is true and a substitution changed nothing ("expected replacement of ..."), writes the result with `Pathname#atomic_write`, and finally raises `Utils::Inreplace::Error` for the whole set.
`atomic_write` writes a temporary file and renames it, then restores owner, group and mode on a best effort.
`Formula#inreplace` rescues the error, prints it, and raises a `BuildError`, so a stale `inreplace` after an upstream change fails the build instead of silently doing nothing.
`change_make_var!` matches `^FLAG[ \t]*[\\?+:!]?=[ \t]*((?:.*\\\n)*.*)$`, which covers `=`, `?=`, `+=`, `:=` and `!=` assignments and backslash-continued values.

The replacement string is Ruby's, not literal: measured with `/usr/bin/ruby` 2.6.10, `"a.b".gsub!("a", 'x\0y')` gives `xay.b` (`\0` is the match) and `"a".gsub!("a", '\\\\')` gives one backslash.
Pass a block, or escape backslashes, when the replacement holds a backslash.
The shell analogue in the lab, `inreplace.sh`, treats both sides as literals and fails with status 1 and an untouched file when nothing matched; it carries the values in the environment because `awk -v` processes escape sequences in the assignment.

`Cleaner#rewrite_shebangs` runs detectors for Node and Perl and rewrites the interpreter line with `Utils::Shebang.rewrite_shebang`, which reads at most `max_length` bytes, tests the regexp, and calls `inreplace` with `#!REPLACEMENT`.
The Linux kernel's own limits shape this: `BINPRM_BUF_SIZE` is 256 (`include/uapi/linux/binfmts.h`), and `load_script` in `fs/binfmt_script.c` refuses with `-ENOEXEC` when the interpreter path would be truncated, while a truncated argument tail is accepted.

### Bottles, relocation, and the shell tools Ruby shells out to

A bottle is built under the Cellar of the build machine, so text files hold absolute paths.
`Keg#prepare_relocation_to_placeholders` maps the prefix, Cellar, repository, library, Perl and Java paths to `@@HOMEBREW_PREFIX@@`, `@@HOMEBREW_CELLAR@@`, `@@HOMEBREW_REPOSITORY@@`, `@@HOMEBREW_LIBRARY@@`, `@@HOMEBREW_PERL@@` and `@@HOMEBREW_JAVA@@` when the bottle is made, and the reverse mapping when it is poured (keg_relocate.rb).
The Bottles documentation explains the `cellar` field: `:any` or `:any_skip_relocation` means the bottle "did not contain any references to the Cellar in which it was originally built".
`Keg#text_files` finds the files to rewrite with a shell pipeline, `Open3.capture2("xargs -0 file --no-dereference --print0", stdin_data: ...)`, keeps those whose `file` description contains `text`, and adds every file `text_executable?` accepts; its first check, right after `text_files = []`, is `return text_files if !which("file") || !which("xargs")`, so a PATH without `file` or `xargs` relocates no text files at all and says nothing.
`replace_text_in_files` groups hard links by inode, rewrites the first with `atomic_write`, and re-links the rest.

### Services, tests, completions, and `post_install`

`brew test` calls `Formula#run_test`: it sets `TERM=dumb`, appends `HOMEBREW_PREFIX/bin` to `PATH`, clears sensitive variables, creates a `testpath` temporary directory with a `.gitconfig` (name `Homebrew`), and runs the `test do` block under `common_sandbox_env`.
The Cookbook's advice on shell output is to redirect when stderr is the thing under test: `shell_output("#{bin}/formula-program 2>&1", 2)`, because `shell_output` leaves stderr on the terminal and checks the status.

`generate_completions_from_executable` runs the freshly built program once per shell and writes the output under `bash_completion`, `zsh_completion` and `fish_completion` (and `pwsh` for the frameworks that support it).
`Utils::ShellCompletion.completion_shell_parameter` maps the framework to its convention: `:cobra` to `completion SHELL`, `:arg` to `--shell=SHELL`, `:flag` to `--SHELL`, `:clap` to the environment variable `COMPLETE=SHELL`, `:click` to `_PROG_COMPLETE=SHELL_source`, and `:typer` to `--show-completion SHELL`.
Each call also sets `SHELL` in the child environment.

A formula that supplies a service uses `service do ... end` (or ships a plist or unit), and `brew services` installs it for launchd or systemd.
The Cookbook is explicit that the service file decides what runs and with which privileges: `sudo brew services start` installs a system service whose commands run as root unless the service names another user.

`post_install` is deprecated in this release (as of 2026-11).
The Cookbook says new `post_install` methods are rejected and that a `post_install_steps` block "may only contain the supported step calls with literal arguments", stored in the JSON API and rerunnable with `brew postinstall`.
`Formula#run_post_install` still runs under the sandbox with a fresh temporary `HOME`, sensitive variables cleared and `PATH` restored to the original.
The declarative design is the opposite choice from a maintainer script that runs arbitrary shell as root (see [[Debian-Maintainer-Scripts]]); Homebrew runs as the prefix owner, not root.

### `brew shellenv`

`brew shellenv bash` prints these lines (brew 7.0.17-35):

```sh
export HOMEBREW_PREFIX="/opt/homebrew";
export HOMEBREW_CELLAR="/opt/homebrew/Cellar";
export HOMEBREW_REPOSITORY="/opt/homebrew";
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin${PATH+:$PATH}";
[ -z "${MANPATH-}" ] || { export MANPATH="${MANPATH%"${MANPATH##*[!:]}"}"; export MANPATH=":${MANPATH#"${MANPATH%%[!:]*}"}"; };
export INFOPATH="/opt/homebrew/share/info:${INFOPATH:-}";
```

`${PATH+:$PATH}` appends `:PATH` only when `PATH` is set, so an unset `PATH` does not end in an empty entry that means the current directory.
The `MANPATH` line strips trailing then leading colons with nested quoted pattern removal and re-adds exactly one leading colon, which `man` reads as "also search the default path"; the shell chosen comes from the argument, else `ps -p $PPID`, else `$SHELL`, with separate output for fish, csh and PowerShell.
The installer script that calls this is the subject of [[Installer-Script-Design]].

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Fixed names `bin/brew` copies into the filtered environment | 23, plus every `HOMEBREW_*` name | brew 7.0.17-35 `bin/brew`, `ENV_VAR_NAMES` (as of 2026-11) |
| Words in the sensitive-name test | 6 (`cookie`, `key`, `token`, `password`, `passphrase`, `auth`), case-insensitive substring | `extend/ENV/sensitive.rb`, `EnvSensitive#sensitive?` |
| Lines of a failed `system` log shown | 15 by default (`HOMEBREW_FAIL_LOG_LINES`) | `env_config.rb` |
| Mode `Cleaner` sets on executables and others under `bin`, `sbin`, `lib` | 0555 and 0444 | `cleaner.rb`, `Cleaner#clean` |
| Bytes of a file scanned for a shebang | first 1024, regexp `\A#!\s*\S+` | `utils/path.rb`, `Utils::Path.text_executable?` |
| Linux shebang buffer | `BINPRM_BUF_SIZE` 256 bytes | `include/uapi/linux/binfmts.h`, master fetched 2026-11 |
| Sandbox marker descriptor | `INHERITANCE_FD = 198` | `sandbox.rb` |
| macOS Unix-socket path limit quoted by the Cookbook | 104 bytes (103 for a C client that terminates it, 102 for libassuan) | docs.brew.sh Formula-Cookbook, "Superenv notes" |
| Package-manager release cooldown | `RELEASE_COOLDOWN_DAYS = 1` | `release_cooldown.rb` (as of 2026-11) |
| Default Linux prefix length | `/home/linuxbrew/.linuxbrew` is 26 bytes | `utils/os.sh`, counted here with `wc -c` |
| Wrapper modes in a bare directory | `write_env_script` 0555, `write_exec_script` 0644 | measured here with `brew ruby`, brew 7.0.17-35 |
| Lab tests | 36; all passed on `sh` (bash 3.2.57), dash, zsh, `zsh --emulate sh` and `ksh` (ksh93u+) on the macOS host, and 35 plus a probe on bash 5.3.20 | this lab, 2026-11 |

## Portability

The generated wrappers always run under bash; the table is about the shells that must run, parse or evaluate the surrounding code.
"Measured" means run on the macOS host in 2026-11 with the lab; "probed" means a one-off script with the same guard, loader, `shellenv` lines and `FOO=x exec /usr/bin/env`, run in the Debian 13 and Alpine 3.22 matrix images in 2026-11 (the loader read `HOMEBREW_A=x\y` plus an unterminated `HOMEBREW_LAST=z`; the `MANPATH` line got `::/a:/b::` and `/a`); the full lab has not yet run there.

| Shell | `bin/brew` guard | `brew.env` loader (`read -r`, `export "${line?}"`) | `shellenv` PATH and MANPATH lines | `FOO=x exec cmd` exports `FOO` |
| --- | --- | --- | --- | --- |
| POSIX sh (the standard) | single-bracket test is portable | `read` at EOF without newline: status 1 and variables set (XCU read) | pattern removal and quoting are standard (XCU 2.6.2) | unspecified for special built-ins (XCU 2.9.1.2) |
| macOS bash 3.2.57 (`/bin/sh`, POSIX mode) | measured: passes | measured: last unterminated line dropped | measured: `:/a:/b` from `::/a:/b::` | measured: exported |
| bash 5.3.20 (macOS), 5.2.37 (Debian) | measured and probed: passes | measured and probed | measured and probed | measured and probed: exported |
| zsh native | measured and probed: refused, status 1 | measured, but `status` is read-only: scripts must not assign `status` | measured; `MANPATH` is tied to `manpath` and never unset, so an unset `MANPATH` prints `<>` | measured and probed: exported |
| `zsh --emulate sh` | measured: refused | measured | measured; `MANPATH` can be unset | measured: exported |
| dash | measured and probed: refused | measured and probed: backslash kept, last line dropped | measured and probed: `:/a:/b` and `:/a` | measured and probed: exported |
| ksh93 | measured with macOS ksh93u+ 2012, probed with Debian ksh93u+m 1.0.10: refused | measured and probed | measured and probed | measured and probed: exported |
| mksh | probed (Debian and Alpine): refused | probed: backslash kept, last line dropped | probed: `:/a:/b` and `:/a` | probed: exported |
| yash | probed (Alpine; Debian's image has no yash): refused | probed: backslash kept, last line dropped | probed: `:/a:/b` and `:/a` | probed: exported |
| posh | probed (Debian): refused | the matrix has seen `export` not treated as a declaration utility and `IFS` inherited from the environment; the loader quotes `"${line?}"`, which avoids the first, and with the default `IFS` the probe kept the backslash and dropped the last line | the matrix has seen a mis-parse of a quoted segment inside a double-quoted `${x%pattern}`; this line has the pattern fully quoted, and the probe gave `:/a:/b` and `:/a` | probed: exported |
| BusyBox ash | probed (Alpine `sh` and Debian `busybox sh`): refused | probed: backslash kept, last line dropped | probed: `:/a:/b` and `:/a` | probed: exported |

| Utility | Fact | Evidence |
| --- | --- | --- |
| awk (one true awk 20200816 on macOS; gawk, mawk, BusyBox elsewhere) | `index`, `substr` and `ENVIRON` carry a pattern and a replacement byte for byte; `-v` is avoided because the assignment value is read as an awk string literal, escapes included (POSIX.1-2024 XCU awk, OPERANDS, assignment) | measured on macOS awk (`-v 'a=x\ny'` printed two lines); the lab loops over every installed single-word awk |
| sed | `s/BEFORE/AFTER/g` treats `BEFORE` as a BRE, so `.` matches any character | lab test of the naive form (measured) |
| `env -i` | POSIX; exits 126 when found but not invocable and 127 when not found | POSIX.1-2024 XCU env |
| `file`, `xargs` | Homebrew needs both on PATH to relocate text files | `keg_relocate.rb`, `Keg#text_files` |
| `sed -i` | macOS `sed -i EXPR FILE` fails (it reads the next word as the suffix) and needs `-i ''`; GNU sed and BusyBox sed accept `sed -i EXPR FILE` and edit in place | macOS measured with `sed -i 's/a/b/' file`: error, file unchanged; GNU sed 4.9 (Debian 13) and BusyBox (Alpine 3.22) measured in the matrix images: status 0, file rewritten |

## Worked example

The lab is [lab](../labs/18-homebrew-formulas/).
Its `wrapper.sh` reproduces Homebrew's two wrapper templates (its `exec` and `env` text matches the Ruby output captured above, and the tests assert that text) and adds the hardened `env-quoted` mode; `wrapper-demo.sh` generates a wrapper, runs it and reports.

Simplified excerpt of `wrapper.sh` (the real file also parses its arguments):

```sh
# sq: print $1 in single quotes, writing each embedded single quote as the four characters '\''.
sq() {
  escaped=$(printf '%s' "$1" | sed "s/'/'\\\\''/g")
  printf "'%s'" "$escaped"
}

case $mode in
  exec)
    printf '%s\n' "$shebang"
    printf 'exec "%s" "$@"\n' "$target"
    ;;
  env)
    printf '%s\n' "$shebang"
    for pair in ${1+"$@"}; do
      printf '%s="%s" ' "${pair%%=*}" "${pair#*=}"
    done
    printf 'exec "%s"  "$@"\n' "$target"
    ;;
  env-quoted)
    printf '%s\n' "$shebang"
    for pair in ${1+"$@"}; do
      value=$(sq "${pair#*=}")
      printf '%s=%s ' "${pair%%=*}" "$value"
    done
    quoted_target=$(sq "$target")
    printf 'exec %s "$@"\n' "$quoted_target"
    ;;
esac
```

Output the lab asserts (each line is an assertion in `homebrew-formulas.bats`):

```text
$ wrapper.sh env /opt/x/bin/tool 'FOO=a b' 'BAR=$HOME'
#!/bin/bash
FOO="a b" BAR="$HOME" exec "/opt/x/bin/tool"  "$@"

$ wrapper-demo.sh args WORK            # exec wrapper, arguments a, "b c", and an empty one
3 args: <a> <b c> <>
FOO=<unset>

$ wrapper-demo.sh env WORK             # wrapper bakes in FOO and beats an inherited FOO=outer
1 args: <x>
FOO=<a b>

$ wrapper-demo.sh inject-raw WORK      # value was written as $(printf INJECTED)
0 args:
FOO=<INJECTED>

$ wrapper-demo.sh inject-quoted WORK   # same value through the hardened form
0 args:
FOO=<$(printf INJECTED)>

$ wrapper-demo.sh quote-break WORK     # value is a"b
raw wrapper failed, target did not run
0 args:
FOO=<a"b>
quoted wrapper status=0
```

The other scripts cover the `sh -c` idioms (`sh-c-idioms.sh` prints `string form status=127`, `prog-ran`, `argv form status=0`), the environment filters (`env-scrub.sh`), the `brew.env` loader (`env-file.sh`), `inreplace` (`inreplace.sh`), the bash startup (`bash-p-probe.sh`), the guard (`brew-guard.sh`) and the `shellenv` lines (`shellenv-lines.sh`).
On the macOS host the 36 tests passed under `sh` (bash 3.2.57 in POSIX mode), dash, zsh, `zsh --emulate sh` and `ksh` (ksh93u+ 2012); under bash 5.3.20 the first 35 passed and a one-line probe showed the same result for the last.
The full Alpine and Debian matrix run of the lab is still to come; the Portability cells for those shells come from a one-off probe in the same images.

## Pitfalls

> [!warning] Raw values in `write_env_script`
> Trigger: a formula passes a value that contains `$`, a backtick, `"`, `\` or a newline, for example a path from `ENV` or a user-supplied option.
> Symptom: the wrapper runs a command substitution on every launch (the lab prints `FOO=<INJECTED>`), expands a variable at run time, or is a syntax error before the target runs (the lab's `a"b` case).
> Fix: write the launcher yourself with single quotes and the standard `'\''` escape for an embedded quote, as `env-quoted` does, or keep values to plain paths that cannot contain shell syntax.

> [!warning] A string command in `system`
> Trigger: `system "make PREFIX=#{prefix}"` or `system "#{bin}/tool --flag"` where an interpolated value holds a space or a metacharacter.
> Symptom: the string reaches `sh -c`, splits at the space (exit 127 in the lab) or runs the text after a `;`.
> Fix: one argument per word, `system "make", "PREFIX=#{prefix}"`; the Cookbook states that values with spaces are fine in the multiple-argument form.

> [!warning] A stale `inreplace` that stops matching
> Trigger: upstream renames a variable and the formula keeps `inreplace "Makefile", "/usr/local", prefix`.
> Symptom: with `audit_result` true the build fails with `inreplace failed` and `expected replacement of ...`; with `audit_result: false` or a bare `sed -i` the build installs into the wrong prefix and nothing says so.
> Fix: keep the audit on, prefer a build-system option over a text edit, and remember the replacement string is Ruby's (`\0` is the whole match, measured above).

> [!warning] `sed` as a literal-string replacer
> Trigger: `sed "s/$before/$after/g"` with `before=1.2`.
> Symptom: the dot matches any character, so `1x2` is rewritten too (the lab's `x X X y`), and a `/` in either value ends the expression.
> Fix: use a fixed-string tool (the lab's `inreplace.sh` uses `index` and `substr`) or Homebrew's `inreplace`, and pass values through the environment, not through `awk -v`.

> [!warning] A `brew.env` with no trailing newline
> Trigger: a file written without a final newline, by a management tool or an editor that omits it.
> Symptom: `while read -r line` returns status 1 on the last line, so the body never runs for it and that setting is silently ignored (the lab shows `HOMEBREW_LAST unset`); a CRLF file keeps the `\r` in every value.
> Fix: end the file with a newline, use LF endings, write literal `NAME=value` lines with no quotes, and check the result with `brew config`.

> [!warning] Secrets whose names the heuristic does not match
> Trigger: a build host exports `DATABASE_URL` or `GITHUB_PAT`.
> Symptom: `sensitive?` is a substring test on six words, so these survive `clear_sensitive_environment!`; under `CI` the `bin/brew` filter keeps every `GITHUB_*` name except those containing the uppercase text `TOKEN`, so `GITHUB_PAT` passes (the lab shows both).
> Fix: do not export secrets into the environment of `brew`; name them with one of the six words, or scope them to the one command that needs them.

> [!warning] Wrapper shebang without `-p` and the shell options a wrapper inherits
> Trigger: a wrapper or helper is started with `BASH_ENV` set, or inherits an exported function, from a hostile or merely polluted caller.
> Symptom: the plain bash sources `BASH_ENV` and imports the function (the lab shows `BASH_ENV-ran` and `function imported`), which is the import path of CVE-2014-6271.
> Fix: use `#!/bin/bash -p` for privileged helpers as `bin/brew` does (`-pu`), and never rely on `#!/usr/bin/env bash -p` on Linux, where the text after the interpreter is one argument.

> [!warning] `file` or `xargs` missing from PATH during relocation
> Trigger: a minimal container or a stripped PATH when a bottle is poured.
> Symptom: `Keg#text_files` returns an empty list on its first line, so text files still hold `@@HOMEBREW_PREFIX@@`-style placeholders and the tools fail at run time with paths that do not exist.
> Fix: install `file` and `findutils` in the image and keep the standard directories on PATH.

> [!warning] A shell variable named `status` in zsh
> Trigger: a helper script that assigns `status=$?` runs under native zsh.
> Symptom: `read-only variable: status`, a non-zero exit and wrong control flow (it broke two lab scripts here before they were renamed to `rc`).
> Fix: use another name, or avoid zsh-special names (`status`, `path`, `manpath`, `MANPATH` ties) in portable scripts.

## Security and robustness

- A formula is code.
  Loading a tap can run its Ruby with your privileges, which is why non-official taps need explicit trust by default (docs/Tap-Trust.md, "since Homebrew 6.0.0"); trust a formula or command, not a whole tap, when you can.
- The sandbox is a write fence, not a read fence or a network fence by default.
  The macOS profile ends in `(allow default)`; the build denies reading `HOME`, but network is allowed unless the formula sets it off or defines a separate `fetch` phase.
- Run Homebrew as the prefix owner, never as root: the Cookbook warns that running `brew` with `sudo` "trusts the Homebrew prefix owner to run arbitrary code as root".
- Keep the environment boundary in two layers: `env -i` plus allowlist in `bin/brew`, then name-based removal in Ruby.
  Both are heuristics about names; neither inspects values.
- A generated wrapper is executed by users, often from `PATH`, so it must use absolute paths for the target and for `bash`, forward `"$@"`, and quote what it embeds.
  `exec` also closes the window in which a wrapper process outlives its target.
- A silent fallback is a defect: `Keg#text_files` returning `[]` when `file` or `xargs` is missing, and an `inreplace` with `audit_result: false`, both hide failure.
  After a bottle pour or an install, grep the keg for `@@HOMEBREW` and for the build prefix.
- Failure logs contain the build environment (`BuildEnvironment.dump`), after sensitive names were cleared in `Formula#stage`; do not attach logs from a host that exports secrets under other names.
- Do not hand-write a `brew.env` that a less-privileged user can edit: the loader trusts every line that matches its prefix test, and Homebrew's own guidance installs the system file root-owned.

## The principal's view

The decision is how much shell a package definition should contain, and the answer Homebrew has settled on is as little as possible: argv vectors in place of command strings, a declarative `post_install_steps` in place of a post-install script, a sandbox and a filtered environment instead of trust, and a handful of generated launchers.
Follow that bias.
A formula that needs more than a few lines of shell is a signal to ship the script as a file in the source or `bin.install` it, so it can be linted and tested on its own, and to keep the formula a thin description.

The trade-off is control against uniformity.
Superenv and the sandbox make builds repeatable on a developer machine without containers, at the cost of rewriting compiler flags and denying paths; a build that fights them is a build that should use `ENV.deparallelize`, an upstream patch, or `inreplace` with the audit on, not an `--env=std` escape.
Wrappers pin an environment at install time, so they go stale when the dependency moves; prefer a build option or a relative `rpath` when the program can find its libraries, and a wrapper only when it cannot.

Use a different tool when the property you need is not "install this on a developer Mac or Linux box".
For hermetic, bit-for-bit pinned toolchains and per-project environments use Nix (see [[writeShellApplication]] and [[Nix-Builders-and-stdenv-Phases]]); for system packages with maintainer scripts and a root-owned database use `.deb` or `.rpm` (see [[Debian-Maintainer-Scripts]] and [[Cpp-System-Packaging-Deb-RPM-and-Homebrew]]); for a fleet, manage `brew.env` and Brewfiles centrally and treat the Homebrew prefix owner as an administrator.
For the first shell your users run, the bootstrap script that installs Homebrew itself belongs to [[Installer-Script-Design]].

## Interview questions

> [!question] L5: Why does a formula write `system "./configure", "--prefix=#{prefix}"` and not `system "./configure --prefix=#{prefix}"`?
>
> > [!success]- Answer
> > The multi-argument form is `fork` plus `exec` of the program with exactly those arguments, so no shell parses anything.
> > The single string goes to `sh -c` if it holds metacharacters, so a space or `;` in an interpolated path splits or injects.
> > The lab shows the failure: `sh -c "$path"` with a space in the path exits 127, `sh -c 'exec "$1"' name "$path"` runs it.
> >
> > Follow-up: What does `shell_output` do with a `Pathname` versus a `String`?

> [!question] L5: What do `exec` and `"$@"` buy in a Homebrew wrapper script?
>
> > [!success]- Answer
> > `exec` replaces the wrapper process with the target, so the exit status, signals and `ps` entry are the target's and no extra process remains.
> > `"$@"` forwards every argument as its own word, including empty ones and ones with spaces.
> > The lab's `args` case prints `3 args: <a> <b c> <>`.
> >
> > Follow-up: Which POSIX rule makes `FOO="x" exec "/bin/tool"` export `FOO`, and what does it say?

> [!question] L6: Predict the output.
> The formula calls `write_env_script "/usr/bin/printenv", {MSG: "$(printf hi)"}`, which writes the text below, and the user runs `./w MSG`.
> ```sh
> #!/bin/bash
> MSG="$(printf hi)" exec "/usr/bin/printenv"  "$@"
> ```
>
> > [!success]- Answer
> > It prints `hi`.
> > The template wrote the value between double quotes with no escaping, so bash runs the command substitution at launch and exports its output as `MSG`.
> > Through the hardened single-quoted form it would print `$(printf hi)` instead.
> >
> > Follow-up: What would you change in the generator, and what happens to a value that holds a single quote?

> [!question] L6: Debug this loader. It is meant to read `brew.env`, but `HOMEBREW_PROXY_HOST` on the last line is never set and a value with a space breaks.
> ```sh
> while read line; do
>   export $line
> done < brew.env
> ```
>
> > [!success]- Answer
> > Four faults.
> > Without `-r` a backslash in a value is consumed.
> > An unquoted `$line` is split at spaces (`HOMEBREW_X=a b` exports `HOMEBREW_X=a` and then tries to export `b`) and is subject to pathname expansion.
> > It exports every line, with no allowlist and no guard for variables the caller computed, so `PATH=/evil` or `LD_PRELOAD=...` would be accepted.
> > `read` returns 1 for an unterminated final line, so the body never runs for it.
> > Homebrew's version is `while read -r line`, a `case` or regexp allowlist, a guard list, and `export "${line?}"`.
> >
> > Follow-up: Why does posh need the quotes around `${line?}` even if the data never has spaces?

> [!question] L6: What does `#!/bin/bash -pu` do, and why not `#!/usr/bin/env bash -pu`?
>
> > [!success]- Answer
> > `-p` is bash's privileged mode: it does not source `BASH_ENV` or `ENV` and does not import functions from the environment (measured on 3.2.57 and 5.3.20), and `-u` makes an unset variable an error.
> > The kernel passes everything after the interpreter as one argument, so `#!/bin/bash -pu` reaches bash as `-pu`, which bash parses as two flags.
> > With `env`, Linux would pass `bash -pu` to `env` as one word and fail to find a program of that name.
> >
> > Follow-up: What does the first `if [ -z "${BASH_VERSION:-}" ]` guard protect against, and why is it single-bracket?

> [!question] L6: How does Homebrew keep your credentials away from a formula's build, and where does it fail?
>
> > [!success]- Answer
> > Two filters.
> > `bin/brew` re-executes with `env -i` and an allowlist of 23 names plus `HOMEBREW_*`.
> > Ruby then deletes names matching `cookie|key|token|password|passphrase|auth` case-insensitively before it evaluates a formula or stages a build.
> > Both are name heuristics: `DATABASE_URL` passes, `MONKEY` is removed by accident, and under `CI` a `GITHUB_PAT` passes because the CI rule excludes only names containing `TOKEN`.
> > Values are never inspected.
> >
> > Follow-up: How would you design the boundary so it does not depend on names?

> [!question] L7+: Design a safe generator for launcher scripts that a package manager writes at install time, using what Homebrew's templates teach.
>
> > [!success]- Answer
> > Use an absolute `#!` line to a known shell and give it `-p` if it runs privileged or in a hostile environment.
> > Single-quote every embedded value and target with the `'\''` escape, so no byte of a value is shell syntax, and reject newlines or encode them with `$'...'` only where the shell is fixed.
> > End with `exec "$target" "$@"`, with the assignments as prefixes only if the shell is known to export them (POSIX leaves it unspecified for `exec`, so name bash or `export` first).
> > Set the mode at write time, not later, and write atomically with a temporary file and a rename.
> > Test it with values that hold a quote, `$(...)`, a backslash and a space, as the lab does.
> >
> > Follow-up: When is a symlink plus an `rpath` better than any wrapper?

> [!question] L7+: A security review says "Homebrew builds are sandboxed, so a malicious formula is harmless." Assess the claim.
>
> > [!success]- Answer
> > It is too strong.
> > The sandbox fences writes (macOS Seatbelt `(deny file-write*)` with an allowlist, Landlock on Linux) and denies reading `HOME` for the build, but the macOS profile ends in `(allow default)`, so reads outside `HOME` and, by default, the network are open for the build phase unless the formula or `HOMEBREW_FORMULA_BUILD_NETWORK` turns it off or the formula has a separate `fetch` phase.
> > Loading the formula's Ruby happens before the sandboxed child and is the reason for tap trust.
> > The installed program is not sandboxed at all when you run it.
> >
> > Follow-up: Which controls would you add for a fleet that must restrict third-party taps?

> [!question] L7+: Explain the `MANPATH` line in `brew shellenv` and predict its result for `MANPATH=::/a:/b::`, `MANPATH=/a`, an empty `MANPATH` and an unset one.
>
> > [!success]- Answer
> > The `-z` guard skips empty or unset values.
> > `${MANPATH%"${MANPATH##*[!:]}"}` removes the longest run of trailing colons, then `${MANPATH#"${MANPATH%%[!:]*}"}` removes the leading run, and the assignment prepends a single colon, which `man` reads as an empty entry meaning "search the default path too".
> > The results are `:/a:/b`, `:/a`, empty (unchanged) and unset (unchanged); native zsh ties `MANPATH` to `manpath`, so there "unset" prints as empty.
> >
> > Follow-up: Why is `${PATH+:$PATH}` used on the `PATH` line and not `:$PATH`?

## Related

Prerequisites: [[writeShellApplication]]

Next: [[Debian-Maintainer-Scripts]]

See also: [[Cpp-System-Packaging-Deb-RPM-and-Homebrew]]

See also: [[Autoconf-and-configure]], [[Nix-Builders-and-stdenv-Phases]], [[Installer-Script-Design]]

## Further reading

- Homebrew Formula Cookbook (docs.brew.sh): the author-facing contract for `system`, `inreplace`, `test do`, environment filtering, `post_install_steps` and the sandbox notes.
- Homebrew Bottles (docs.brew.sh): the `cellar` field and what relocation means.
- Homebrew source, `bin/brew`: the shape of a security-sensitive bash entry point, with the env filter and the `brew.env` loader.
- Homebrew source, `Library/Homebrew/extend/pathname.rb`: the exact text of `write_exec_script` and `write_env_script`.
- Homebrew source, `Library/Homebrew/formula.rb` and `formula_installer.rb`: `system`, `exec_cmd`, `stage`, `run_test` and the sandboxed `build`.
- Homebrew source, `Library/Homebrew/sandbox.rb` and `extend/os/mac/sandbox.rb`: the Seatbelt profile and the `sh -c 'cd "$1" && shift && exec "$@"'` runner.
- Homebrew source, `Library/Homebrew/shims/super/cc`: a polyglot bash and Ruby shim that rewrites compiler flags.
- POSIX.1-2024 XCU 2.9.1.2 Variable Assignments: why `VAR=x exec cmd` is unspecified for a special built-in.
- POSIX.1-2024 XCU `sh`, `env`, `read`, `awk`: `-c command_name`, `env -i` and exit 126 and 127, EOF in `read`, and the awk assignment rules.
- Linux `fs/binfmt_script.c` and `include/uapi/linux/binfmts.h`: how the kernel parses `#!` and the 256-byte buffer.
- NVD record CVE-2014-6271: the bash function-import flaw that `-p` and unset-before-use habits avoid.
