---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/stdenv/generic/setup.sh"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/stdenv/generic/source-stdenv.sh"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/stdenv/generic/default-builder.sh"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/stdenv/generic/builder.sh"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/stdenv/generic/make-derivation.nix"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/pkgs/stdenv/generic/default.nix"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/doc/stdenv/stdenv.chapter.md"
  - "https://raw.githubusercontent.com/NixOS/nixpkgs/master/doc/stdenv/multiple-output.chapter.md"
  - "https://raw.githubusercontent.com/NixOS/nix/master/doc/manual/source/store/building.md"
  - "https://raw.githubusercontent.com/NixOS/nix/master/doc/manual/source/store/derivation/index.md"
  - "https://raw.githubusercontent.com/NixOS/nix/master/doc/manual/source/language/advanced-attributes.md"
  - "https://raw.githubusercontent.com/NixOS/nix/master/src/libstore/unix/build/unix-derivation-builder.cc"
  - "https://raw.githubusercontent.com/NixOS/nix/master/src/libstore/build/derivation-env-desugar.cc"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/NixOS/nix/master/doc/manual/source/language/derivations.md"
  - "https://github.com/NixOS/nixpkgs/commit/ab5bb3a4459118210758aa2c0608eae52cb66455"
---

# Nix Builders and stdenv Phases

> [!summary] Claim
> A Nix build is one `execve` of a builder in an emptied environment, and the nixpkgs `stdenv` turns that builder into a bash program (`setup.sh`) whose `genericBuild` loop evaluates named phases as text-or-function, so every override point is a string `eval` that you can break by forgetting `runHook`.

Part of [Build, Packaging, and Bootstrap](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: Nix `execve`s `builder` with `args` in a cleared environment (`PATH=/path-not-set`), and `stdenv.mkDerivation` points that at bash running `source-stdenv.sh` then `default-builder.sh`, whose single line `genericBuild` loops over `phases` and runs `eval "${!curPhase:-$curPhase}"` (nixpkgs `pkgs/stdenv/generic/setup.sh`, `runPhase`).
- Rule: an overridden phase must call `runHook preX` and `runHook postX` itself, and a `dontX` or `doX` switch means "non-empty", not "true".
- Trap: overriding `installPhase` without `runHook postInstall` silently drops every `postInstall` hook, including those that other packages and setup hooks added.
- Portability fact: the generic builder is bash 5 only by construction (it refuses bash 3.2 with a message and uses namerefs, `;&`, `inherit_errexit`, and `exec {fd}<`), so the POSIX-sh reasoning of [[Portable-sh-for-configure]] applies to the package's own `configure`, not to the builder.
- When not to use it: for a single script wrapped with its runtime dependencies use `writeShellApplication` or `runCommand`, and for a package whose build system already installs correctly set `dontConfigure`, `dontBuild` and a handful of hooks rather than rewriting phases.

## Mental model

```mermaid
flowchart TD
  A["Nix daemon<br/>initEnv: PATH=/path-not-set<br/>HOME=/homeless-shelter"] -->|"execve(builder, args, env)"| B["bash -e source-stdenv.sh<br/>default-builder.sh"]
  B -->|"source stdenv/setup"| C["setup.sh<br/>PATH from initialPath<br/>findInputs, setup hooks"]
  C -->|"source default-builder.sh"| D["genericBuild"]
  D --> E["for curPhase in phases"]
  E --> F["runPhase<br/>skip on dontX or no doX"]
  F -->|"eval variable text<br/>or call function"| G["phase body"]
  G -->|"runHook preX / postX"| H["hooks: function,<br/>text, or fooHooks list"]
  G -->|"after unpackPhase: cd sourceRoot"| E
  D -->|"exit"| I["EXIT trap: exitHandler<br/>failureHook or exitHook"]
  I --> J["Nix scans, canonicalises,<br/>registers outputs"]
```

The daemon (or a local build process) clears the environment, writes the derivation's attributes into it, changes into a fresh temporary directory, and calls `execve` on the builder.
For `stdenv.mkDerivation` the builder is bash invoked with `-e`, a tiny file that sources `$stdenv/setup` (the `setup.sh` text with a preamble prepended), and then the default builder file, which only calls `genericBuild`.
`setup.sh` first rebuilds `PATH` from `initialPath`, then walks the dependency graph and sources each dependency's `nix-support/setup-hook`, and `genericBuild` then iterates over the whitespace-separated `phases`.
Each `runPhase` either skips the phase because of a `dont*` or `do*` switch, or evaluates the phase's variable text (or the function of that name), and after `unpackPhase` it changes into `sourceRoot`, so every later phase runs in the source tree.
When the shell exits, the `EXIT` trap runs `failureHook` on a non-zero status and `exitHook` otherwise, and only then does Nix look at the outputs.

## How it works

### Layer 1: what Nix does before your code runs

The builder is spawned by `execve(drv.builder, args, envStrs)` (nix master `src/libstore/unix/build/unix-derivation-builder.cc`, `UnixDerivationBuilderImpl::execBuilder`).
The environment is built by `initEnv()` in the same file, which starts with `env.clear()` and then sets, in this order:

- `PATH=/path-not-set`, so that shells do not substitute their built-in default path (the source comment says exactly this);
- `HOME=/homeless-shelter`, a non-existent path, so tools that consult `/etc/passwd` when `HOME` is unset do not find a real home;
- `NIX_STORE`, `NIX_BUILD_CORES`, then every derivation attribute (after desugaring `passAsFile`, structured attributes and `exportReferencesGraph`, which is why the code writes `desugaredEnv.variables` and not `drv.env`);
- `NIX_BUILD_TOP`, `TMPDIR`, `TEMPDIR`, `TMP`, `TEMP` and `PWD`, all the build directory (`PWD` is set explicitly because, per the source comment, dietlibc cannot find the cwd inside a chroot);
- `NIX_OUTPUT_CHECKED=1` for fixed-output derivations, and `impureEnvVars` only for derivations that are not sandboxed;
- `NIX_LOG_FD=2` and `TERM=xterm-256color`.

The process also gets `chdir` into the build directory before the `execve`, and in build-users mode it drops to the allocated user with `setgroups`, `setgid`, `setuid` and checks each result (`UnixDerivationBuilderImpl::setUser`).
The Nix manual states the same contract from the builder's side (nix master `doc/manual/source/store/building.md`, "Environment of the builder process"): the working directory is a fresh temporary directory, sandboxed builds see a loopback-only network, and exit status 0 is success.
Nix detects exit by waiting for stdout and stderr to close, so a builder that closes them explicitly without exiting is killed and counts as failed.

I ran a derivation with `builder = "/bin/sh"` once on this machine (Nix 2.34.7, Determinate Nix 3.21.1, macOS, `--option sandbox false`, 2026-11-28) and printed the variables.
The build failed on the first external command, which is the real-life form of the `PATH` rule:

```text
PATH=/path-not-set
HOME=/homeless-shelter
NIX_STORE=/nix/store
NIX_BUILD_TOP=/nix/var/nix/builds/nix-62267-3369524350
TMPDIR=/nix/var/nix/builds/nix-62267-3369524350
PWD=/nix/var/nix/builds/nix-62267-3369524350
TERM=xterm-256color
NIX_LOG_FD=2
sh: env: command not found
sh: mkdir: command not found
error: Cannot build '...-env-probe.drv'.
       Reason: builder failed with exit code 127.
```

Status 127 is the shell's "command not found" status, and `sh` could only run builtins because `PATH` names no directory.
That is the whole reason `stdenv` exists: something has to build a usable `PATH` out of the store before any package build can run `make`.

### Layer 2: how `mkDerivation` picks the builder

`stdenv.mkDerivation` sets `builder = attrs.realBuilder or stdenvShell` and, unless the package sets `args` itself (`attrs.args or ...`), `args` to `defaultBuilderArgs`, which is `[ "-e" ./source-stdenv.sh ./default-builder.sh ]` (nixpkgs master `pkgs/stdenv/generic/make-derivation.nix`; as of 2026-11).
If the package sets its own `builder`, the arguments become `[ "-e" ./source-stdenv.sh attrs.builder ]`, so a custom builder script still gets the whole `stdenv` environment and may call `genericBuild` itself.
The three small files are:

```sh
# source-stdenv.sh (nixpkgs master, 3 lines)
if [ -e "$NIX_ATTRS_SH_FILE" ]; then . "$NIX_ATTRS_SH_FILE"; fi
source "$stdenv/setup"
source "$1"
```

```sh
# default-builder.sh (1 line)
genericBuild
```

`$stdenv/setup` is not a file in the nixpkgs tree.
It is produced when the stdenv itself is built, by `pkgs/stdenv/generic/builder.sh`, which writes `export SHELL=$shell`, the values of `initialPath`, `defaultNativeBuildInputs` and `defaultBuildInputs`, the `preHook`, and then `cat "$setup"` (the contents of `setup.sh`) into `$out/setup`.
The `-e` is on the bash command line, so errexit is on even before `setup.sh` runs; `setup.sh` itself then starts with `set -eu` and `set -o pipefail` and `shopt -s inherit_errexit`.
`inherit_errexit` matters because without it a command substitution does not inherit `-e`: measured on bash 5.3.20, `set -e; x=$(false; echo after)` leaves `x=after` and continues, while with `shopt -s inherit_errexit` the shell exits with status 1.

### Layer 3: `setup.sh` initialisation, in order

Reading nixpkgs master `pkgs/stdenv/generic/setup.sh` (1839 lines when fetched on 2026-11-28), the file does the following before `genericBuild` is ever called:

1. Refuses bash older than 5 (`BASH_VERSINFO < 5`) with "Detected Bash version that isn't supported by Nixpkgs" and `exit 1`.
2. Validates `NIX_DEBUG` as unset or a single digit 0 to 7, and enables `set -x` at 6 or higher.
3. Chooses the attribute mode: if `NIX_ATTRS_JSON_FILE` is set, `__structuredAttrs=1` and the outputs are exported from the `outputs` associative array; otherwise `outputs` defaults to `out` and `getAllOutputNames` echoes the string.
4. Defines logging (`nixLog`, `nixErrorLog` through `nixVomitLog`, levels 0 to 7 matching Nix's `Verbosity`), writing to `NIX_LOG_FD` only when it is set.
5. Defines `runHook`, `runOneHook`, `_callImplicitHook`, `_eval` (below), `exitHandler`, and installs `trap "exitHandler" EXIT`.
6. Defines search-path and variable helpers: `addToSearchPath`, `prependToVar`, `appendToVar`, `concatTo`, `concatStringsSep`, and the file-type probes `isELF`, `isMachO`, `isScript`, which read magic bytes through `exec {fd}< "$fn"` and `read -n`.
7. Exports `SOURCE_DATE_EPOCH` with a fallback of 315532800 (1980-01-01 12:00:00 by the source comment, chosen because python's wheel zip writer cannot represent 1970).
8. Runs `shopt -s nullglob`, so an unmatched glob expands to nothing instead of itself.
9. Sets `PATH=` empty and rebuilds it from `initialPath` (an entry equal to `/` is mapped to the empty string so it contributes `/bin`).
10. Requires `SHELL` to be set by the pre-hook, sets `BASH="$SHELL"` and exports `CONFIG_SHELL="$SHELL"`, which is the variable Autoconf-generated `configure` scripts honour to re-exec themselves (see [[Autoconf-and-configure]]).
11. Runs `preHook` and `addInputsHook` through `runHook`, then declares the package accumulators and propagated-dependency file names (see "Dependencies and setup hooks").
12. After activating dependencies, adds `-rpath $out/lib` to `NIX_LDFLAGS`, exports `TZ=UTC`, sets `prefix` to `$out` (or `$NIX_BUILD_TOP/tmp_prefix` when `useTempPrefix=1`), prepends the dependency `PATH`, normalises `NIX_BUILD_CORES` (unset becomes 1, and a value of 0 or less becomes the `nproc` count, or 1 when `nproc` fails), and points `NIX_SSL_CERT_FILE` and `SSL_CERT_FILE` at `/no-cert-file.crt` unless set or in an impure `nix-shell`.
13. Defines `substitute`, `substituteInPlace`, `substituteAll`, `stripHash`, `unpackFile`, and all the `*Phase` functions, then `genericBuild`, and finally runs `postHook` and `userHook` and `dumpVars`.
14. Restores the caller's `-e` and `-u` options at the very end (`__nixpkgs_setup_set_original`), because `nix-shell` sources this file into an interactive shell.

### Layer 4: hooks (`runHook`, `_eval`, and `return`)

`runHook NAME` iterates over the string `"_callImplicitHook 0 NAME"` followed by the elements of the array `${NAME%Hook}Hooks`, and calls `_eval` on each (`setup.sh`, `runHook`).
Two details are easy to get wrong.
First, the array name is derived by removing a trailing `Hook` only if present, so `postInstall` reads `postInstallHooks` and `failureHook` reads `failureHooks`, while `preBuild` has no suffix to remove and reads `preBuildHooks`.
Second, `_callImplicitHook` resolves the hook in three ways, in this order: a shell function named `NAME` (`declare -F`), a file found by `type -p` that gets sourced, then the text of the variable `NAME` evaluated with `eval`.

`_eval` is a wrapper that calls the argument as a command if it is a function (passing arguments) and otherwise `eval`s it.
The comment in the source says why it is a function: so that `return` inside hook text exits the hook and not the caller.
`runOneHook` is the same loop that stops at the first hook returning 0, used for `unpackCmd` and `setSourceRoot`.
`runHook` itself always returns 0, but because the shell runs with `-e`, a failing command inside a hook aborts the build unless the hook protects it.

### Layer 5: the phase loop

`definePhases` sets `phases` only if it is empty:

```text
prePhases unpackPhase patchPhase preConfigurePhases configurePhase preBuildPhases
buildPhase checkPhase preInstallPhases installPhase preFixupPhases fixupPhase
installCheckPhase preDistPhases distPhase postPhases
```

`genericBuild` first handles two bypasses: `buildCommandPath` (a file that is sourced, then return) and `buildCommand` (text that is `eval`ed, then return), which is how `runCommand`-style derivations skip phases entirely.
Otherwise it runs `for curPhase in ${phases[*]}; do runPhase "$curPhase"; done`, relying on phase names having no spaces because each is the name of a variable or function.

`runPhase` (in `setup.sh`) applies nine skip rules, each a string test:

| Phase | Skipped when (as written in the source) |
|-------|----------------------------------------|
| `unpackPhase` | `-n "${dontUnpack:-}"` |
| `patchPhase` | `-n "${dontPatch:-}"` |
| `configurePhase` | `-n "${dontConfigure:-}"` |
| `buildPhase` | `-n "${dontBuild:-}"` |
| `checkPhase` | `-z "${doCheck:-}"` |
| `installPhase` | `-n "${dontInstall:-}"` |
| `fixupPhase` | `-n "${dontFixup:-}"` |
| `installCheckPhase` | `-z "${doInstallCheck:-}"` |
| `distPhase` | `-z "${doDist:-}"` |

Then it prints `Running phase: NAME`, and if `NIX_LOG_FD` is set it also writes the structured message `@nix { "action": "setPhase", "phase": "NAME" }` there, which Nix's terminal UI uses to show the current phase.
`dumpVars` writes `export` output to `$NIX_BUILD_TOP/env-vars` before each phase (with `umask 0077`, so mode 0600), unless `noDumpEnvVars=1`; this is what you source after `nix-build --keep-failed` to reproduce the environment.
It records start and end times with `date +"%s"`, evaluates the phase, and prints `NAME completed in ...` only when the phase took 30 seconds or more.
The evaluation line is the heart of the design:

```bash
eval "${!curPhase:-$curPhase}"
```

`${!curPhase}` is bash indirect expansion, so this evaluates the text stored in the variable named by `curPhase`, and when that is unset or empty it evaluates the string `curPhase` itself, which is a command word that resolves to the function of that name.
That is why the manual says a phase can be overridden either by an environment variable `namePhase` (from the derivation) or by redefining the function (from a builder script), and why the variable wins when both exist.
After `unpackPhase`, `runPhase` itself does `chmod +x -- "${sourceRoot}"` (only when `sourceRoot` is non-empty) and `cd -- "${sourceRoot:-.}"`, so the working directory is the one piece of state that crosses phases implicitly.

### Layer 6: what each default phase does

- `unpackPhase`: records the directories present, unpacks every entry of `src` or `srcs` through `unpackFile` and `runOneHook unpackCmd`, then finds the one new directory as `sourceRoot` (failing with "unpacker produced multiple directories" or "unpacker appears to have produced no directories"), and runs `chmod -R u+w` on it unless `dontMakeSourcesWritable=1`.
  The default `_defaultUnpack` copies a store directory with `cp -r --preserve=timestamps --reflink=auto` (it does not preserve hard links, since store optimisation may have introduced them), and unpacks tarballs with `tar xf ... --mode=+w --warning=no-timestamp`, going through `xz -d` with `XZ_OPT=--threads=$NIX_BUILD_CORES` for `.tar.xz`.
- `patchPhase`: for each patch, picks a decompressor by suffix and runs `$uncompress < "$i" 2>&1 | patch "${flagsArray[@]}"` with `patchFlags` defaulting to `-p1`; the `2>&1` is there, per its comment, so that a failed decompressor makes the pipeline fail.
- `configurePhase`: runs `preConfigure`, then sets `configureScript` to `./configure` if executable, fixes `ltmain.sh` search paths (`fixLibtool`) and `/usr/bin/file` in vendored libtool code while restoring mtimes (so packages such as libidn2 do not re-run autoreconf), prepends `--prefix=$prefix` (or `prefixKey`), adds `--disable-dependency-tracking` only if the script text contains `dependency-tracking` and `--disable-static` only if it contains `enable-static` (both found with `grep -q`, and switched off by `dontAddDisableDepTrack` and `dontDisableStatic`), patches the script's own shebang with `patchShebangs --build`, and runs it with `echoCmd 'configure flags'` printing every argument with `%q`.
- `buildPhase`: if `Makefile`, `makefile` or `GNUmakefile` exists, or `makeFlags` or `makefile` is set, runs `make` with `-j$NIX_BUILD_CORES` only when `enableParallelBuilding` is set, always with `SHELL="$SHELL"`, then the concatenated `makeFlags`, `makeFlagsArray`, `buildFlags` and `buildFlagsArray`; otherwise prints "no Makefile or custom buildPhase, doing nothing".
- `checkPhase`: only reachable when `doCheck` is non-empty; if `checkTarget` is empty, probes with `make -n check` and then `make -n test` (sending output to `/dev/null`), then runs `make` with `checkFlags=VERBOSE=y` as the default flag.
  The manual adds that cross-compiled builds never run tests regardless of `doCheck` (the Nix-language side computes `doCheck && canExecuteHostOnBuild` in `make-derivation.nix`).
- `installPhase`: with the same Makefile test as `buildPhase` (otherwise "no Makefile or custom installPhase, doing nothing"), `mkdir -p "$prefix"` then `make install` (`installTargets` defaults to `install`), again passing `SHELL="$SHELL"`, with `-j` only when `enableParallelInstalling` is set.
- `fixupPhase`: first `chmod -R u+w,u-s,g-s` on every output (clearing setuid and setgid bits), then `runHook preFixup`, then `prefix="${!output}" runHook fixupOutput` per output (this is where setup hooks such as stripping, shebang patching and moving man pages attach), then writes propagated dependencies and the package's own `setupHook` into the development output's `nix-support`, then `postFixup`.
- `installCheckPhase` and `distPhase`: opt-in (`doInstallCheck`, `doDist`), same `make` pattern; `distPhase` copies tarballs into `$out/tarballs`.

How Make and `SHELL=` interact with these recipes is the subject of [[Make-Recipe-Execution]] and [[ONESHELL-and-SHELLFLAGS]]; here the relevant fact is only that `stdenv` forces the recipe shell to the same bash that runs the builder.

### Layer 7: dependencies and setup hooks

Dependency attributes map to platform offsets, with build = -1, host = 0, target = 1 (`allPlatOffsets=(-1 0 1)`).
A dependency list is identified by its (host offset, target offset) pair with host <= target, so there are six lists: `depsBuildBuild` (-1,-1), `nativeBuildInputs` (-1,0), `depsBuildTarget` (-1,1), `depsHostHost` (0,0), `buildInputs` (0,1) and `depsTargetTarget` (1,1), each with a `Propagated` twin.
`findInputs` is a recursive function that appends a package to the matching accumulator array (skipping duplicates by a `case " ${!varSlice-} "` substring test, which the source marks as an O(n) stand-in for an associative array), exits with "build input ... does not exist" if the path is missing, and then follows the package's `nix-support/propagated-*` files, mapping their offsets through the current package's offsets and discarding any that fall outside -1..1.
Default inputs are processed last.

`activatePackage` then does the work that gives builds their tools: it sources the package itself if it is a file, adds `$pkg/bin` to a temporary `_PATH` (all inputs when `strictDeps` is unset, only host offset <= -1 when set), adds `$pkg/share` to `XDG_DATA_DIRS` for build-side packages, and sources `$pkg/nix-support/setup-hook` if present.
Setup hooks are therefore arbitrary bash fragments sourced into the builder's shell, and they register behaviour by appending to the hook arrays (`preConfigureHooks`, `fixupOutputHooks`, `postUnpackHooks`, `unpackCmdHooks`, and so on), or by calling `addEnvHooks`, which `_addToEnv` later replays for each dependency.
This is the sense in which a Nix package is "a large shell program": the dependency set decides which bash code is sourced.
The manual's rule of thumb is `nativeBuildInputs` for things executed during the build and `buildInputs` for things linked or copied into the output, and `strictDeps = true` disables the native-build leniency that otherwise lets a mis-filed dependency work until someone cross-compiles.

### Layer 8: text substitution

`substituteStream` implements `--replace-fail`, `--replace-warn`, `--replace-quiet`, `--subst-var` and `--subst-var-by` using bash pattern substitution inside an `eval`: `eval "$var"'=${'"$var"'//"$pattern"/"$replacement"}'`.
`--replace` is deprecated and maps to warn mode, with fall-through done by `;&` (a syntax error in bash 3.2.57, measured).
`--replace-fail` returns 1 with "pattern ... doesn't match anything" when the substring is absent, which is the point of the mode: a patch that silently stops matching after a version bump becomes a build failure.
`--subst-var` requires a valid Bash identifier and a set variable, and replaces `@name@`.
`substitute` reads the whole input with `consumeEntire`, which relies on `read -r -d ''` returning non-zero at EOF and therefore rejects any input with a NUL byte ("Input null bytes, won't process"), and `substituteAll` substitutes every environment variable whose name matches `^[a-z][a-zA-Z0-9_]*$`, found by an `awk` over `ENVIRON`.

### Layer 9: structured attributes, outputs, and failure

Without `__structuredAttrs`, every attribute becomes an environment variable, so a list is a space-separated string, a boolean is `1` or the empty string (the Nix manual, "Derivations": `true` is passed as the string `1`, `false` and `null` as an empty string), and a shell array cannot be passed at all (the manual says `makeFlagsArray` cannot be set as a derivation attribute for exactly this reason).
Nix also caps how much can ride in the environment: the manual says "most operating systems impose a limit on the size of the process environment (typically a few hundred kilobytes)", which is what `passAsFile` works around.
With `__structuredAttrs = true` Nix writes `.attrs.json` and `.attrs.sh` into the build directory and sets `NIX_ATTRS_JSON_FILE` and `NIX_ATTRS_SH_FILE` (written by `derivation-env-desugar.cc` as `res.atFileEnvPair("NIX_ATTRS_SH_FILE", ".attrs.sh")`), `source-stdenv.sh` sources the `.sh` file first, lists become real bash arrays, and attributes meant for the environment must go through the `env` attribute, which `setup.sh` exports with `declare -x`.
`passAsFile` is disabled in that mode, and the manual says new top-level nixpkgs packages must enable it (as of 2026-11).

For multiple outputs, each name in `outputs` becomes a variable holding its store path, `getAllOutputNames` enumerates them in both attribute modes, and `fixupPhase` runs the fixup hooks once per output.
After the build Nix scans each output for the hash part of every input store path and records matches as references, so a path that appears only in a compiler flag or a `.pyc` still becomes a runtime dependency; the "Processing outputs" section of the manual describes the scan.

On failure, `exitHandler` (installed as the `EXIT` trap) captures `$?`, runs `failureHook`, and if `succeedOnFailure` is set writes `$out/nix-support/failed` and exits 0, which lets dependents inspect a failed build.
On success it runs `exitHook`, and with `showBuildStats` it prints `times`.
The POSIX rule behind this is that a trap on `EXIT` runs before the shell terminates, unless `exit` is called inside the trap action itself (POSIX.1-2024 XCU 2.15, `trap`).

### Debugging the same code outside the sandbox

The manual's recipe is to enter `nix-shell '<nixpkgs>' -A pkg`, set `out` to a writable directory, then run `phases="buildPhase" genericBuild` (or a longer phase list built from `${prePhases[*]:-}` and friends), which re-runs one phase at a time.
Its own caveats are that `TMP` and `TMPDIR` may point to non-empty directories, outputs are not writable, and other variables may differ from a sandboxed `nix-build`, so a build that fails differently in the shell should be reproduced with `nix-build --keep-failed` and the `env-vars` file instead.

### One real run of the unmodified `setup.sh`

To see the real phase loop without installing 256 MiB of stdenv closure, I sourced the fetched `setup.sh` under bash 5.3.20 in a scratch directory with `initialPath="/usr /"` and a hand-written environment, then ran `genericBuild` once (2026-11-28).
The environment set `dontUnpack=1`, `doCheck=1`, text for `buildPhase`, `checkPhase`, `installPhase`, and hooks `preBuild` and `postInstall`.
The `installPhase` text did not call `runHook postInstall`.
The captured output was:

```text
Running phase: patchPhase
Running phase: configurePhase
find: -executable: unknown primary or operator
no configure script, doing nothing
Running phase: buildPhase
preBuild-hook
in buildPhase PWD=real-8qqda1
Running phase: checkPhase
in-checkPhase
Running phase: installPhase
Running phase: fixupPhase
exit=0 out contains: x
unpackPhase patchPhase configurePhase buildPhase checkPhase installPhase fixupPhase installCheckPhase distPhase
```

Four facts are visible in that capture: `dontUnpack` prints no header at all (the skip happens before `showPhaseHeader`); the `postInstall-hook-never-runs` text never appears, which is the missing-`runHook` trap; `preBuild` ran because the `buildPhase` text called `runHook preBuild`; and BSD `find` on macOS rejects `-executable`, which `configurePhase` uses for its libtool fix (outside Nix this is the kind of GNU assumption the `stdenv` toolset exists to guarantee).
The error did not abort this run because the capture script sourced `setup.sh` from a bash started without `-e`, and the last lines of `setup.sh` restore the caller's options (`[[ $__nixpkgs_setup_set_original == *e* ]] || set +e`), so errexit was off by the time `genericBuild` ran.
Measured on bash 5.3.20: after sourcing `setup.sh`, `$-` is `hBc` from a plain `bash -c` and `ehBc` from `bash -e -c`; a real build starts bash with `-e`, so there the failing `find` would stop the build.

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| Default phases in `definePhases` | 9 named phases, plus 6 `pre*Phases` slots and `postPhases` | `setup.sh`, `definePhases` (fetched 2026-11-28) |
| Phases skipped by default | `checkPhase`, `installCheckPhase`, `distPhase` (need `doCheck`, `doInstallCheck`, `doDist`) | `setup.sh`, `runPhase` |
| Phase duration footer threshold | 30 seconds | `setup.sh`, `showPhaseFooter` |
| `NIX_DEBUG` range | 0 to 7; `set -x` at 6 or more | `setup.sh` and nixpkgs manual `NIX_DEBUG` |
| Minimum bash | 5 (refuses 3.2.57 with a message) | `setup.sh` header; refusal measured here on `/bin/bash` 3.2.57 |
| Default `SOURCE_DATE_EPOCH` | 315532800 (1980-01-01 12:00:00 by the source comment) | `setup.sh` |
| Dependency lists | 6 (host <= target pairs over offsets -1, 0, 1) | `setup.sh`, `findInputs` |
| Environment size | "a few hundred kilobytes" typical OS limit, worked around by `passAsFile` or structured attributes | Nix manual, derivation page |
| `setup.sh` size | 1839 lines, 58808 bytes | fetched 2026-11-28, `wc -l` and `curl` size |
| Exit status when `PATH` is unusable | 127 | measured here, Nix 2.34.7 |
| Model library tests | 24 of 24 pass under bash 5.3, bash 3.2.57, dash 0.5.13.5, ksh93u+ 2012-08-01, zsh 5.9.2 | lab run here, 2026-11-28 |
| `eval`, `return`, `trap`, `set -e` | special built-ins and options specified in one place | POSIX.1-2024 XCU 2.15 |

No benchmark is claimed: this note measures behavior, not speed.
The cost that matters in practice is that every phase is evaluated by a bash interpreter, so build time is dominated by `make`, the compiler, and the unpack and fixup passes over the output tree, not by the loop.

## Portability

The generic builder is a bash program; the portable part is the model of it in the lab (`minigeneric.sh`), which replaces `${!x}` with `eval`, `declare -F` with `command -v`, and arrays with word lists.

| Shell | Model library passes all 24 lab tests (as of 2026-11) | `${!name}` | `${v//a/b}` | Real `setup.sh` |
|-------|---------------------------------------|------------|-------------|-----------------|
| POSIX sh | Specified: only `eval`, `command -v`, `return`, `trap` and `set` are used (POSIX.1-2024 XCU 2.15) | not in POSIX | not in POSIX | not applicable |
| macOS bash 3.2.57 (`/bin/bash`) | yes, measured | value | substitutes | refuses: "Detected Bash version that isn't supported by Nixpkgs (3.2.57(1)-release)"; also `local -n` is "invalid option", `;&` is a syntax error, `shopt inherit_errexit` is "invalid shell option name", `exec {fd}<` fails, measured |
| bash 5.3 | yes, measured | value | substitutes | the supported shell |
| zsh 5.9.2 (native) | yes, measured; the library runs `setopt sh_word_split` because native zsh does not split unquoted parameters | "bad substitution" | substitutes | not supported |
| zsh `--emulate sh` 5.9.2; 5.9 in the matrix | yes, shell matrix (2026-12-03) | "bad substitution", measured | substitutes, measured | not supported |
| dash 0.5.13.5 (Homebrew); Debian dash 0.5.12 | yes, measured on 0.5.13.5 | "Bad substitution" (both, measured) | "Bad substitution" (both, measured) | fails at the first `[[`: `[[: not found` |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | yes, measured | the variable's name, not its value | substitutes | not supported |
| ksh93u+m 1.0.10 (Debian) | yes, shell matrix (2026-12-03) | the variable's name, not its value, measured | substitutes, measured | not supported |
| mksh R59 (Debian 2025/04/26, Alpine 2020/10/31) | yes, shell matrix (2026-12-03); Alpine's build has `cat` as a built-in, so `command -v cat` prints `cat` there | the variable's name, not its value, measured | substitutes, measured | not supported |
| yash 2.58.1 (Alpine) | yes, shell matrix (2026-12-03) | a syntax error ("invalid character" in the parameter expansion), measured | substitutes, measured | not supported |
| posh 0.14.1 (Debian) | yes, shell matrix (2026-12-03), with two posh-specific results: an empty `"$@"` under `set -u` aborts with `@: parameter not set` (so `runHook` loops with `for _rh_h; do`), and `set -e` does not apply to commands run by `eval`, so a failing phase text keeps going | "bad substitution", measured | "bad substitution", measured | not supported |
| BusyBox ash 1.37.0 (Alpine, Debian) | yes, shell matrix (2026-12-03) | "syntax error: bad substitution", measured | substitutes, measured | not supported |

Utility notes: inside a Nix build the toolset is the GNU one named in the manual's "Tools provided by stdenv" (GNU coreutils, findutils, diffutils, sed, grep, awk, tar, make, bash, patch), so GNU-only options are safe there; `find -executable` measured as unsupported by macOS `find`, `cp --reflink=auto` and `tar --warning=no-timestamp` are GNU options in the `setup.sh` text, and uutils and BusyBox are not part of the stdenv toolset.
The `${!name}` and `//` cells for the container shells were measured once with `sh -c` one-liners in the shell matrix's Debian 13 and Alpine 3.22 images (2026-11-28); the lab's per-family assertions for `${!name}` and `//` assert exactly these results, and ksh93u+m gives the same name-not-value answer as ksh93u+ 2012.
The full lab suite also passes under every shell of both matrix images (Debian 13 and Alpine 3.22, 2026-12-03), with the posh and Alpine mksh differences above asserted per family.

## Worked example

The lab ([lab](../labs/18-nix-builders-and-stdenv-phases/)) is a POSIX sh model of the loop, `minigeneric.sh`, a driver `demo.sh` that takes derivation attributes from the environment exactly as Nix delivers them, and `phases.bats` with 24 tests.
This is a simplified excerpt of `minigeneric.sh`: `runHook`, `runPhase`'s skip rules for two phases, and the evaluation line.

```sh
runHook() {
  eval "_rh_list=\${${1%Hook}Hooks-}"
  _rh_name=$1
  set -- $_rh_list
  _callImplicitHook "$_rh_name" || return $?
  for _rh_h; do
    _callHook "$_rh_h" || return $?
  done
  return 0
}

runPhase() {
  _rp_cur=$1
  case $_rp_cur in
    buildPhase) [ -z "${dontBuild-}" ] || return 0 ;;
    checkPhase) [ -n "${doCheck-}" ] || return 0 ;;
  esac
  echo "Running phase: $_rp_cur"
  eval "_rp_text=\${$_rp_cur-}"
  if [ -n "$_rp_text" ]; then
    eval "$_rp_text"
  else
    eval "$_rp_cur"
  fi
}
```

Run it with an overridden `buildPhase` that omits `runHook`, which is the trap from the real capture above:

```sh
buildPhase='echo custom-build' preBuild='echo pre-hook' postBuild='echo post-hook' sh demo.sh
```

Expected output (captured by running the lab's `demo.sh` once, trimmed to the build and install headers):

```text
Running phase: buildPhase
custom-build
Running phase: installPhase
```

`pre-hook` and `post-hook` never appear.
With `buildPhase='runHook preBuild; echo custom-build; runHook postBuild'` the test `an override that calls runHook keeps the pre and post hooks` asserts the order `pre-hook`, `custom-build`, `post-hook`.

A failing phase shows the exit trap and the status propagation (captured from `demo.sh` once):

```sh
buildPhase='echo about-to-fail; exit 3' failureHook='echo failure-hook-ran' sh demo.sh; echo "status=$?"
```

```text
Running phase: unpackPhase
default unpackPhase: sourceRoot=pkg-1.0
Running phase: patchPhase
default patchPhase
Running phase: configurePhase
default configurePhase
Running phase: buildPhase
about-to-fail
failure-hook-ran
status=3
```

The 24 tests cover: default order and the three off-by-default phases, `printPhases`, hook text and hook functions and the `fooHook` to `fooHooks` naming rule, a phase override with and without `runHook`, variable-over-function precedence, `dontBuild=0` still skipping and `dontBuild=` not skipping, `doCheck=0` enabling checks, `return` inside hook text, `cd` into `sourceRoot` and `dontUnpack`, `preBuildPhases` and `postPhases` insertion, `phases` splitting, rejection of a phase name containing `;`, `buildCommand`, failure and success exit hooks, `set -e` inside phase text (ignored by posh inside `eval`), `${!x}` and `${v//a/b}` per shell family, `command -v` output for functions, external commands and Alpine mksh's built-in `cat`, and that the library runs under whichever shell the matrix selects.

## Pitfalls

> [!warning] Overriding a phase without `runHook`
> Trigger: `installPhase = "mkdir -p $out; cp foo $out/"` with no `runHook preInstall` or `runHook postInstall`.
> Symptom: every `preInstall` and `postInstall` hook is skipped, including hooks added by other packages' setup hooks and by `overrideAttrs` users; the real run above printed no output from `postInstall`.
> Fix: start with `runHook preInstall` and end with `runHook postInstall` (the nixpkgs manual states this rule), or prefer a `postInstall` hook over replacing the phase.

> [!warning] Switches mean "non-empty", not "true"
> Trigger: a builder script or `nix-shell` session sets `dontBuild=0` or `doCheck=0` or `doCheck=false`.
> Symptom: `dontBuild=0` skips the build and `doCheck=0` runs the tests, because `runPhase` tests `-n` and `-z` on the string (lab tests `dontBuild skips by being non-empty` and `checkPhase is off by default and doCheck=0 turns it on`).
> Fix: from Nix use booleans (false becomes the empty string, per the Nix manual's "Derivations" page), and from shell use `unset` or an empty value to turn a switch off.

> [!warning] `PATH` is `/path-not-set` before `setup.sh` runs
> Trigger: a hand-written `builder = "/bin/sh"` or a script run before `source "$stdenv/setup"`.
> Symptom: `mkdir: command not found` and exit status 127 on the first external command (measured above).
> Fix: build with `stdenv`, or reference tools by store path (`${coreutils}/bin/mkdir`), or set `PATH` explicitly at the top of the builder.

> [!warning] Running `setup.sh` outside Nix on a stock macOS shell
> Trigger: sourcing a nixpkgs `setup.sh` from `/bin/bash` 3.2.57, or from `sh` or dash.
> Symptom: bash 3.2 exits with "Detected Bash version that isn't supported by Nixpkgs (3.2.57(1)-release)"; dash stops at `[[: not found` (both measured here).
> Fix: use bash 5 or later, which is what `stdenv.shell` provides inside a build; the check is deliberate and is the first thing `setup.sh` does.

> [!warning] Space-separated flags and `makeFlagsArray`
> Trigger: `makeFlags = [ "CFLAGS=-O0 -g" ]` or any flag containing a space, passed as a derivation attribute.
> Symptom: without structured attributes the list is a string split on whitespace, so `-g` becomes a separate `make` argument; and `makeFlagsArray` cannot be set as an attribute at all, because shell arrays cannot travel through environment variables (nixpkgs manual, `makeFlagsArray`).
> Fix: set the array in shell, for example `preBuild = "makeFlagsArray+=(CFLAGS=\"-O0 -g\")"`, or enable `__structuredAttrs` and use real lists.

> [!warning] Overriding `phases` drops hidden work
> Trigger: setting `phases = [ "buildPhase" "installPhase" ]` to "simplify" a package.
> Symptom: `fixupPhase` no longer runs, so shebangs are not patched to store paths and binaries are not stripped, and the package fails only at runtime (the manual warns it is easy to miss functionality hidden in less obvious phases).
> Fix: add phases with `preBuildPhases` and friends, or use `dontBuild` and `dontInstall` to skip individual ones.

> [!warning] A phase name or hook text is evaluated, not parsed
> Trigger: building a `phases` list or `unpackCmd` or `setSourceRoot` string from untrusted or computed input.
> Symptom: `eval "${!curPhase:-$curPhase}"` and `_eval` run whatever text they are given; the real `runPhase` does not validate the name (the lab's model does, and a test checks it).
> Fix: keep these attributes under package-author control and quote any interpolation in the Nix expression.

> [!warning] `nix-shell` is not the sandbox
> Trigger: reproducing a failure with `nix-shell` and `genericBuild`.
> Symptom: the build passes in the shell and fails in `nix-build` (or the reverse) because `TMPDIR` points at a non-empty directory, outputs are unwritable, or environment variables differ (the manual lists these).
> Fix: reproduce with `nix-build --keep-failed`, then source `$NIX_BUILD_TOP/env-vars` in the kept directory.

> [!warning] Declared-function dumps and raw bytes
> Trigger: using `$'\xfe'` style quoting in a function that `nix-shell` later dumps.
> Symptom: the `isMachO` function in `setup.sh` carries a comment that it uses `echo -ne` instead of `$'...'` because `declare` would print the raw characters and break Nix's `get-env.sh` (it cites NixOS/nixpkgs PR 138334 and NixOS/nix issue 5262, as quoted in the source; I did not open either).
> Fix: keep functions that Nix serialises free of raw non-ASCII bytes.

> [!warning] Hook auto-running was tried and reverted
> Trigger: assuming a future `stdenv` will call `runHook preX` and `runHook postX` for you.
> Symptom: the nixpkgs commit "Revert "stdenv: run pre/post hooks automatically"" (commit ab5bb3a4, 2026-10-18, the latest change to `setup.sh` as listed by the GitHub API when I fetched it) shows the behavior was attempted and rolled back; the commit message is only that title and gives no reason, so this note makes no claim about why.
> Fix: keep calling `runHook` explicitly in every phase override, which works under either behavior.

## Security and robustness

- The sandbox, not the shell, is the boundary: `initEnv` clears the environment, and `HOME` and `PATH` are set to non-existent values so a build cannot pick up ambient configuration (nix `unix-derivation-builder.cc`).
  In build-users mode the builder runs as an allocated user after `setgroups`, `setgid` and `setuid`, each checked.
- `stdenv` adds its own purity defaults: `TZ=UTC`, `SOURCE_DATE_EPOCH` fallback, `GZIP_NO_TIMESTAMPS=1` set in `genericBuild`, and `NIX_SSL_CERT_FILE` pointing at a non-existent file so libraries do not read `/etc/ssl` (`setup.sh`).
  Reproducibility itself is the subject of [[Hermetic-and-Reproducible-Builds]].
- `fixupPhase` clears setuid and setgid bits on outputs (`chmod -R u+w,u-s,g-s`), and Nix canonicalises permissions when registering outputs (nix manual, "Processing outputs").
- `eval` is everywhere by design: phase text, hook text, `buildCommand`, `setSourceRoot`, and the `substituteStream` assignment line are all evaluated.
  The trust boundary is "whoever wrote the derivation", which is why untrusted input must never reach those attributes.
- `dumpVars` writes the whole environment to `$NIX_BUILD_TOP/env-vars` with `umask 0077`; a fixed-output derivation that received credentials through `impureEnvVars` would have them in that file, so such secrets belong in the sandbox's lifetime only, and `noDumpEnvVars=1` turns the dump off.
- Robustness depends on `set -e`, `pipefail`, `inherit_errexit` and `nullglob`; hook text that relies on a failing command being ignored must say so explicitly, and POSIX lists the contexts where `-e` is suppressed (`if` conditions, non-final AND-OR list members, and `!` pipelines; POSIX.1-2024 XCU 2.15, `set`, option `-e`).
- Failure transparency: `succeedOnFailure` turns a failed build into a success with a `nix-support/failed` marker, which can hide failures from anything that only checks the build status.

## The principal's view

The decision is how much of your build to express as phases versus as a declarative build system.
Use `stdenv.mkDerivation` with hooks (`postPatch`, `preConfigure`, `postInstall`) when the upstream build is `configure`, CMake or Meson, because the phases give you cross-compilation offsets, shebang patching, multi-output splitting and reproducibility defaults for free, and a hook is a small and composable diff.
Replace a whole phase only when upstream has no usable install step, and then write `runHook` at both ends; replace `phases` almost never.
The downside is that the builder is a 1839-line bash program (as of 2026-11) whose contract is spread across `setup.sh`, hundreds of setup hooks, and a manual, and whose extension points are strings evaluated at run time, so mistakes show up as skipped behavior rather than errors.
Mitigate with `strictDeps = true` for new packages, `__structuredAttrs = true` (required for new top-level nixpkgs packages per the manual), `--replace-fail` in every `substituteInPlace`, and `installCheck` hooks such as `versionCheckHook`.

Choose a different tool when the artifact is one script: `writeShellApplication` ([[writeShellApplication]]) generates the wrapper, runs ShellCheck and fixes the runtime `PATH` without any phase.
Choose `runCommand` or `buildCommand` when there is no source to unpack, and move to a language-specific builder (`buildGoModule`, `buildPythonPackage`, and so on) when one exists, since they set `strictDeps` and their own phases.
For non-Nix ecosystems compare how Homebrew and Debian structure the same stages: [[Homebrew-Formulas]], [[Debian-Maintainer-Scripts]], and the general installer concerns in [[Installer-Script-Design]].
The language question is the same one the rest of this folder asks: bash is the right language for the glue because everything the build calls is already a command, but the moment logic needs data structures, parse the data in a real language and keep the shell as the thin caller.

## Interview questions

> [!question] L5: What does Nix pass to a builder, and why is `PATH` set to `/path-not-set`?
>
> > [!success]- Answer
> > Nix calls `execve` on the derivation's `builder` with its `args` and a cleared environment containing the derivation attributes plus `NIX_STORE`, `NIX_BUILD_TOP`, `TMPDIR` and related variables, `HOME=/homeless-shelter`, `TERM`, and `NIX_LOG_FD`.
> > `PATH` is a dummy because shells initialise an unset `PATH` to a default such as `/bin:/usr/bin`, which would let a build see host tools.
> > A builder that runs an external command before building its own `PATH` fails with status 127.
> >
> > Follow-up: What would you see if a plain `builder = "/bin/sh"` ran `mkdir`?

> [!question] L5: Which phases does `stdenv` run by default, and which are off?
>
> > [!success]- Answer
> > The default list is `unpackPhase`, `patchPhase`, `configurePhase`, `buildPhase`, `checkPhase`, `installPhase`, `fixupPhase`, `installCheckPhase`, `distPhase`, with the `pre*Phases` and `postPhases` lists inserted around them.
> > `checkPhase` runs only when `doCheck` is non-empty, `installCheckPhase` when `doInstallCheck` is, and `distPhase` when `doDist` is.
> > The rest are skipped with `dontUnpack`, `dontPatch`, `dontConfigure`, `dontBuild`, `dontInstall` and `dontFixup`.
> >
> > Follow-up: Cross-compiling with `doCheck = true`, does `checkPhase` run?

> [!question] L6: Predict the output: `installPhase = "mkdir -p $out; echo hi > $out/x"` with `postInstall = "echo post"`.
>
> > [!success]- Answer
> > The build installs `x` but prints no `post`.
> > The custom `installPhase` text replaces the default function, and the hook only runs when something calls `runHook postInstall`.
> > The unmodified `setup.sh` run captured above shows exactly this: `postInstall-hook-never-runs` is absent while `preBuild-hook` appears.
> >
> > Follow-up: Show the two-line change that makes both `preInstall` and `postInstall` run.

> [!question] L6: Debug this: `makeFlags = [ "CFLAGS=-O0 -g" ];` builds with `-g` as a stray argument; why does that happen, and what is the fix?
>
> > [!success]- Answer
> > Without structured attributes the list is flattened into a string and later split on whitespace, so the space inside `CFLAGS=-O0 -g` breaks the argument in two.
> > The manual's fix is `makeFlagsArray`, a bash array, which cannot be a derivation attribute because arrays cannot travel in the environment.
> > Set it in shell, for example `preBuild = "makeFlagsArray+=(CFLAGS=\"-O0 -g\")";`, or enable `__structuredAttrs` and use a real list.
> >
> > Follow-up: What does `concatTo` do with a variable that is a string versus an array?

> [!question] L6: Why does the phase loop use `eval "${!curPhase:-$curPhase}"`, and what does the variable-over-function order imply?
>
> > [!success]- Answer
> > `${!curPhase}` reads the variable whose name is in `curPhase`, so a derivation can override a phase by attribute; the fallback `curPhase` is a command word that resolves to the function.
> > Because the variable is tried first, a non-empty `buildPhase` attribute beats a `buildPhase` function defined by a builder script.
> > The lab test `the text of a phase variable wins over a function of the same name` proves the order in the POSIX model.
> >
> > Follow-up: How would you write this line in POSIX sh without `${!x}`?

> [!question] L6: Why must hook text use `return` and not `exit` to stop early, and how does `_eval` make that work?
>
> > [!success]- Answer
> > `exit` would terminate the whole builder shell and trigger the `EXIT` trap, while `return` is meant to leave only the hook.
> > `_eval` evaluates string hooks inside a function, so `eval 'return 0'` returns from that function and not from `runPhase`.
> > The lab test `a return in hook text leaves only the hook` checks that `after-return` is not printed and the phase body still runs.
> >
> > Follow-up: What happens to a `return` in a phase text itself, which `runPhase` evaluates directly?

> [!question] L7: Design the contract by which a dependency changes the builder's behavior, and name its risks.
>
> > [!success]- Answer
> > A dependency ships `nix-support/setup-hook`, a bash fragment that `activatePackage` sources into the builder shell, and it registers behavior by appending to hook arrays such as `preConfigureHooks` and `fixupOutputHooks` or by `addEnvHooks`.
> > Offsets -1, 0 and 1 decide which packages are on `PATH` and which hooks run, so cross builds do not mix build-platform and host-platform tools, and `strictDeps` enforces that split.
> > The risks are global mutable state in one shell, ordering dependence (default inputs are processed last), hooks that assume bash 5, and the fact that nothing validates a hook's side effects.
> >
> > Follow-up: How would you detect a mis-filed `buildInputs` versus `nativeBuildInputs` before someone cross-compiles?

> [!question] L7: A build passes in `nix-shell` with `genericBuild` but fails under `nix-build`; what are your ordered hypotheses, and which commands separate them?
>
> > [!success]- Answer
> > First suspect environment differences the manual names: `TMPDIR` and `TMP` pointing at existing directories, unwritable outputs overridden to writable ones, and unpurified variables when `--pure` was not used.
> > Then suspect sandbox facts: no network, loopback only, `HOME=/homeless-shelter`, a `PATH` made only of inputs.
> > Reproduce with `nix-build --keep-failed`, `cd` into the kept directory, `source env-vars`, and run `phases="buildPhase" genericBuild`.
> > Raise `NIX_DEBUG` to 6 to get `set -x` of `setup.sh`, or 1 to see the full compiler and linker command lines the wrappers run.
> >
> > Follow-up: Why does `env-vars` have mode 0600?

> [!question] L7: When is it right to stop using `stdenv` phases, and what do you move to?
>
> > [!success]- Answer
> > Stop when the work is a single script or a file transformation: use `writeShellApplication` for a checked script with a controlled `PATH`, or `runCommand` and `buildCommand` when there is no source tree to unpack.
> > Use a language-specific builder when the ecosystem has one, since it fixes `strictDeps` and its phases for you.
> > Keep `stdenv` for autotools, CMake and Meson style packages, because the phases, offsets, fixup and multi-output machinery are what you would otherwise reimplement.
> >
> > Follow-up: What does `writeShellApplication` add that a bare `runCommand` does not?

## Related

Prerequisites: [[Portable-sh-for-configure]]

Next: [[writeShellApplication]]

See also: [[Hermetic-and-Reproducible-Builds]], [[Cpp-Spack-and-Nix-for-Native-Dependencies]]

Across the vault: [[Nix-Store-Derivations-and-Flakes-Internals]].

## Further reading

- nixpkgs `pkgs/stdenv/generic/setup.sh` - the generic builder itself, including `runHook`, `runPhase`, `findInputs` and the phase functions; read it end to end once.
- nixpkgs `pkgs/stdenv/generic/make-derivation.nix` - how `mkDerivation` chooses the builder, `args`, `strictDeps` and `doCheck`.
- nixpkgs manual, "The Standard Environment" (`doc/stdenv/stdenv.chapter.md`) - the documented phase variables, dependency offsets, and setup hooks.
- nixpkgs manual, "Multiple-output packages" (`doc/stdenv/multiple-output.chapter.md`) - `outputs`, `outputDev` and the fixup-time output splitting.
- Nix manual, "Building" (`doc/manual/source/store/building.md`) - the builder-side contract: environment, working directory, output processing.
- Nix source `src/libstore/unix/build/unix-derivation-builder.cc` - `initEnv`, `setUser`, `execBuilder`: the actual `execve`.
- Nix manual, "Advanced Attributes" and the derivation page - `__structuredAttrs`, `passAsFile`, `outputChecks`.
- POSIX.1-2024 XCU 2.15 Special Built-In Utilities (`eval`, `return`, `set`, `trap`) at pubs.opengroup.org - the portable semantics the lab's model relies on.
