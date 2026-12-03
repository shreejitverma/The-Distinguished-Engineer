---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "Bazel Remote APIs Working Group, remote_execution.proto (Remote Execution API v2), bazelbuild/remote-apis, main branch read 2026-11, https://github.com/bazelbuild/remote-apis/blob/main/build/bazel/remote/execution/v2/remote_execution.proto"
  - "Bazel Remote APIs Working Group, platform.md (Platform Lexicon for Remote Execution), bazelbuild/remote-apis, 2026, https://github.com/bazelbuild/remote-apis/blob/main/build/bazel/remote/execution/v2/platform.md"
  - "Google, google/bytestream/bytestream.proto, googleapis repository, 2026, https://github.com/googleapis/googleapis/blob/master/google/bytestream/bytestream.proto"
  - "The Bazel Authors, Sandboxing (local, processwrapper-sandbox, linux-sandbox, darwin-sandbox), Bazel documentation, read 2026-11, https://bazel.build/docs/sandboxing"
  - "The Bazel Authors, Remote Caching, Bazel documentation, read 2026-11, https://bazel.build/remote/caching"
  - "The Bazel Authors, Build Event Protocol, Bazel documentation, read 2026-11, https://bazel.build/remote/bep"
  - "The Bazel Authors, Command-Line Reference (remote, sandbox, and action environment flags), Bazel documentation, read 2026-11, https://bazel.build/reference/command-line-reference"
  - "Containers Project, bubblewrap README and bwrap.xml manual source, GitHub, 2026, https://github.com/containers/bubblewrap"
  - "Michael Kerrisk et al., user_namespaces(7), Linux man-pages project, 2026, https://man7.org/linux/man-pages/man7/user_namespaces.7.html"
  - "Michael Kerrisk et al., unshare(1), Linux man-pages project, 2026, https://man7.org/linux/man-pages/man1/unshare.1.html"
  - "Free Software Foundation, GCC online documentation: Overall Options (-ffile-prefix-map), Developer Options (-frandom-seed), and the CPP Environment Variables page (SOURCE_DATE_EPOCH), 2026, https://gcc.gnu.org/onlinedocs/gcc/Overall-Options.html"
  - "The Rust Project Developers, The rustc book: Remap source paths (--remap-path-prefix, --remap-path-scope), 2026, https://doc.rust-lang.org/rustc/remap-source-paths.html"
  - "The Cargo Team, The Cargo Book: cargo build (--locked, --offline, --frozen), cargo vendor, and Build Scripts, 2026, https://doc.rust-lang.org/cargo/commands/cargo-build.html"
  - "Benjamin Peterson, PEP 552 - Deterministic pycs, Python Enhancement Proposals, 2017, https://peps.python.org/pep-0552/"
  - "Python Software Foundation, py_compile - Compile Python source files, Python 3 documentation, 2026, https://docs.python.org/3/library/py_compile.html"
  - "Python Software Foundation, zipfile - Work with ZIP archives, Python 3 documentation, 2026, https://docs.python.org/3/library/zipfile.html"
  - "Reproducible Builds Project, SOURCE_DATE_EPOCH specification, 2026, https://reproducible-builds.org/specs/source-date-epoch/"
  - "Reproducible Builds Project, Archive metadata (tar, zip, gzip, cpio, ar recipes), 2026, https://reproducible-builds.org/docs/archives/"
  - "Reproducible Builds Project, Stable inputs, 2026, https://reproducible-builds.org/docs/stable-inputs/"
  - "Diffoscope Developers, diffoscope(1) manual page (Debian, diffoscope 161) and project page, https://manpages.debian.org/unstable/diffoscope/diffoscope.1.en.html"
  - "SLSA Project, SLSA specification v1.0: Levels (Build track L0 to L3; page marked retired in favor of v1.2), OpenSSF, 2023, https://slsa.dev/spec/v1.0/levels"
  - "SLSA Project, SLSA specification v1.2: Build track basics (Build L0 to L3), OpenSSF, 2026, https://slsa.dev/spec/v1.2/build-track-basics"
  - "Michael Kerrisk et al., namespaces(7) (the /proc/sys/user limit files), Linux man-pages project, 2026, https://man7.org/linux/man-pages/man7/namespaces.7.html"
  - "Canonical, Restricted unprivileged user namespaces are coming to Ubuntu 23.10, Ubuntu blog, 2023, https://ubuntu.com/blog/ubuntu-23-10-restricted-unprivileged-user-namespaces"
  - "Diffoscope Developers, diffoscope project page (latest release line), https://diffoscope.org/"
  - "David A. Wheeler, Countering Trusting Trust through Diverse Double-Compiling, ACSAC 2005, https://dwheeler.com/trusting-trust/"
  - "Andrey Mokhov, Neil Mitchell, and Simon Peyton Jones, Build Systems a la Carte, Journal of Functional Programming, Cambridge University Press, 2020, https://doi.org/10.1017/S0956796820000088"
  - "Titus Winters, Tom Manshreck, and Hyrum Wright, Software Engineering at Google, O'Reilly Media, 2020, https://abseil.io/resources/swe-book"
  - "Free Software Foundation, GNU ld manual: Options (--build-id styles), read 2026-12, https://sourceware.org/binutils/docs/ld/Options.html"
  - "Free Software Foundation, GCC online documentation: Developer Options (-frandom-seed), read 2026-12, https://gcc.gnu.org/onlinedocs/gcc/Developer-Options.html"
  - "Free Software Foundation, GCC online documentation: Warning Options (-Wdate-time), read 2026-12, https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html"
  - "Free Software Foundation, The C Preprocessor: Environment Variables (SOURCE_DATE_EPOCH), read 2026-12, https://gcc.gnu.org/onlinedocs/cpp/Environment-Variables.html"
  - "The Linux kernel, include/uapi/linux/sched.h (CLONE_NEW* values), torvalds/linux master, read 2026-12, https://github.com/torvalds/linux/blob/master/include/uapi/linux/sched.h"
  - "Google, google/rpc/code.proto (gRPC status codes), googleapis repository, read 2026-12, https://github.com/googleapis/googleapis/blob/master/google/rpc/code.proto"
  - "The Cargo Team, The Cargo Book: cargo vendor, read 2026-12, https://doc.rust-lang.org/cargo/commands/cargo-vendor.html"
  - "The Cargo Team, The Cargo Book: Build Scripts (OUT_DIR, rerun-if-changed), read 2026-12, https://doc.rust-lang.org/cargo/reference/build-scripts.html"
  - "SLSA Project, SLSA specification v1.2: Build requirements, OpenSSF, read 2026-12, https://slsa.dev/spec/v1.2/build-requirements"
---

# Capstone: Hermetic Cached Monorepo Build for Polyglot Workspaces

> [!summary] Scope
> This capstone playbook documents the architecture and implementation of a hermetic, remotely cached multi-language build system spanning C++, Python, and Rust services.
> It implements content-addressable action inputs, strict sandboxing via Linux user namespaces or bubblewrap, and deterministic toolchain pinning.
> It integrates a distributed cache using the Remote Execution API (REAPI) and demonstrates strict build reproducibility verified by bitwise diffoscope comparisons across independent build runners.

The theory of build schedulers and incremental rebuilding is owned by [[Build-System-Theory-Schedulers-and-Rebuilders]].
Low-level Linux kernel namespace primitives and seccomp filters are owned by [[Sandboxing-and-Hermetic-Execution-Internals]].
The Remote Execution API protocol specification is owned by [[Remote-Execution-API-and-Remote-Caching]].
Compiler cache mechanics are owned by [[Compiler-Caches-ccache-and-sccache]].
Diagnosing a Bazel or Buck2 remote cache miss in depth is owned by [[Diagnose-Bazel-and-Buck2-Cache-Misses]], and moving a legacy tree onto these rules is owned by [[Migrate-a-Polyglot-Codebase-to-Hermetic-Builds]].
This capstone playbook synthesizes these subsystems into an end-to-end production architecture and operational rebuild procedure for enterprise polyglot monorepos.

Three claims in the scope are bounded by what was actually run, and the note says so where it matters:
- The lab (C++ and Python, run in a pinned Ubuntu 24.04 container) is a toy of the REAPI model: its digests are not wire compatible with a real server.
- The lab's scratch directory is the equivalent of Bazel's `processwrapper-sandbox`, not a namespace sandbox.
  Pass 4 measures where that boundary leaks.
- The Rust steps, the `bwrap` and `unshare` commands, the REAPI server operations, and `diffoscope` are documented here but were not executed in the lab container, which has none of them.
  Each such block says "not executed".

## Trigger and Symptoms

Activate this procedure when operating, migrating, or debugging a multi-language monorepo that exhibits cache thrashing, non-deterministic build outputs, or undeclared host contamination.

- The remote cache hit rate on a clean checkout of an unchanged commit is far below the rate on the machine that populated the cache.
- Compiling the same Git commit on developer laptops versus continuous integration workers yields divergent binary hashes or conflicting compiler errors.
- Unsandboxed build actions leak host dependencies from `/usr/include`, `/usr/local/lib`, `/opt/homebrew`, or the user home directory (`~/.cargo`, `~/.cache`, `~/.pip`).
- Build artifacts embed absolute host filesystem paths in ELF debug sections (`.debug_info`, `.debug_line`, `DW_AT_comp_dir`), so the same source built in two directories produces different bytes.
- Compilers or packaging steps leak non-deterministic timestamps via `__DATE__`, `__TIME__`, ZIP archive headers, TAR headers, or Python `.pyc` bytecode files.
- A flawed or malicious action result written by a developer workstation corrupts CI builds and staging deployments across the organization (cache poisoning).
- A security program asks for independent rebuild verification of release artifacts.
  SLSA does not make reproducible builds a requirement of any Build level (as of 2026-12): the v1.2 Build track basics page names L0 to L3 as no guarantees, provenance exists, hosted build platform, and hardened builds, and mentions an "after-the-fact reproducible build" only as one way to produce trustworthy provenance.
  So independent rebuild verification comes from your own policy or an auditor, not from the SLSA level itself.
  The v1.0 levels page is marked retired in favor of v1.2; the v1.2 build-requirements page does not contain the word "reproducible", and mentions "a system of multiple independent rebuilders" only as one possible shape of a build platform (read 2026-12).

## Decision Tree

```mermaid
flowchart TD
    Start["Monorepo build failure or cache anomaly<br/>cache thrash, non-determinism, or undeclared leak"] --> Classify{"Symptom classification"}

    Classify -->|Low cache hit rate| CacheMiss{"Compare action keys<br/>for the same commit on two machines"}
    Classify -->|Divergent binary hashes| NonDet{"cmp, then diffoscope<br/>on the two artifacts"}
    Classify -->|Undeclared dependency leak| SandboxCheck{"Filesystem sandbox<br/>isolation check"}
    Classify -->|Poisoned artifact in cache| Poison{"Action Cache corruption<br/>incident triage"}

    CacheMiss -->|Command or environment differs| PathLeak["Audit absolute paths and host variables<br/>in argv and env"]
    PathLeak --> Remap["Inject path remapping flags<br/>-ffile-prefix-map, --remap-path-prefix"]
    CacheMiss -->|Input root digest differs| MerkleDrift["Audit undeclared files or<br/>unfiltered Git metadata in the input tree"]
    MerkleDrift --> PruneInputs["Enforce strict declared input sets<br/>prune .git, build-tmp, and local caches"]
    CacheMiss -->|Toolchain differs| ToolDrift["Pin the compiler and sysroot<br/>and put them in the action key"]

    NonDet -->|Timestamps in binary| TimeCheck["Check __DATE__, __TIME__, or archive mtime"]
    TimeCheck --> EpochClamp["Set SOURCE_DATE_EPOCH<br/>and clamp zip, tar, ar mtimes"]
    NonDet -->|Path string in DWARF or code object| DfileCheck["Check DW_AT_comp_dir or co_filename"]
    DfileCheck --> FixDfile["Set -ffile-prefix-map and<br/>pass a canonical dfile to py_compile"]
    NonDet -->|Unordered members or symbols| OrderCheck["Audit directory iteration order"]
    OrderCheck --> SortEntries["Sort every archive and linker input list<br/>under LC_ALL=C"]

    SandboxCheck -->|Toolchain reads /usr/local| RootfsLeak["Mount namespace with a<br/>bwrap --ro-bind allowlist"]
    SandboxCheck -->|Action reaches the network| NetLeak["Enforce CLONE_NEWNET or<br/>bwrap --unshare-net"]
    SandboxCheck -->|Action reads an absolute host path| AbsLeak["A scratch directory is not enough:<br/>add a mount namespace"]

    Poison --> Quarantine["Step R1: revoke cache write ACLs on the server"]
    Quarantine --> PurgeAC["Step R2: move to a fresh cache namespace<br/>Action.salt or instance name"]
    PurgeAC --> DoubleExec["Step R3: require two matching builds<br/>before an ActionResult is promoted"]
```

## Prerequisites

Execute this procedure on a triage or build orchestration host equipped with Linux kernel isolation mechanisms and polyglot compilation toolchains.
On macOS the lab runs through the repository harness in a Linux container, and `bwrap` does not exist there; Bazel's macOS sandbox is `darwin-sandbox`, built on Apple's `sandbox-exec` (per the Bazel sandboxing page).

```bash
command -v bwrap diffoscope sha256sum objdump readelf python3 "${CXX:-g++}" "${CC:-gcc}"
```

Tools and package dependencies on Ubuntu 24.04 (as of 2026-11, Linux):
- Bubblewrap: `bwrap` (package `bubblewrap`).
- Binary inspection and comparison: `diffoscope` (package `diffoscope`), `binutils` (`readelf`, `objdump`, `nm`, `ar`).
- Compilers: GCC or Clang, and Python 3.
  The lab container ran `g++ 13.3.0`, `clang 18.1.3`, `Python 3.12.3`, and `GNU ar 2.42` (all Ubuntu 24.04 packages, as of 2026-11, Linux).
- Rust compiler (when Rust targets are present): `rustc` and `cargo`.
- Remote Execution API endpoint: a gRPC service implementing `build.bazel.remote.execution.v2` (such as Buildbarn, Buildfarm, bazel-remote, or a commercial service).
  bazel-remote also serves Bazel's HTTP cache protocol, where blobs are `PUT` and `GET` under `/ac/<sha256>` and `/cas/<sha256>` (per the Bazel remote caching page).

Kernel capabilities and unprivileged namespaces:
- User namespaces: namespaces(7) documents `/proc/sys/user/max_user_namespaces` as a per-user limit on the number of user namespaces, so read it (`sysctl user.max_user_namespaces`) and expect creation to fail when it leaves no room.
  The user_namespaces(7) page documents a nesting limit of 32 levels (since Linux 3.11), where exceeding it fails with `EUSERS`.
  Distributions can add their own switches on top of the kernel limits; check your distribution's documentation, because this note verified none beyond the AppArmor one below.
- Ubuntu introduced an AppArmor restriction on unprivileged user namespaces with the 23.10 release (Canonical's announcement names the sysctls `kernel.apparmor_restrict_unprivileged_userns` and `kernel.apparmor_restrict_unprivileged_unconfined`, each switchable with `sysctl -w` to 1 or 0): read `/proc/sys/kernel/apparmor_restrict_unprivileged_userns` and inspect the profiles under `/etc/apparmor.d/`.
  Which later releases ship it enabled was not checked here.
- Network namespaces: `unshare --user --map-root-user --net true` must succeed.
- A process that creates a user namespace starts with a full capability set inside it and none in the parent, and capabilities are recomputed on `execve`, so a non-root uid inside the namespace loses them unless the executable grants them (user_namespaces(7)).

Environment configuration:
```bash
export LC_ALL=C
export TZ=UTC
export SOURCE_DATE_EPOCH=1700000000
export PYTHONHASHSEED=0
```

**Verification (not executed in the lab container, which has no `bwrap` and drops all capabilities):**

```bash
bwrap --ro-bind / / --tmpfs /tmp --unshare-all --clearenv --setenv PATH /bin:/usr/bin /bin/sh -c 'echo sandbox-ok'
diffoscope --version | head -n 1
python3 -c 'import py_compile; print("pep552-ready" if hasattr(py_compile, "PycInvalidationMode") else "legacy")'
```

Expected output:
```text
sandbox-ok
diffoscope <release number>
pep552-ready
```

The `diffoscope` release number depends on the distribution package; the project page lists the latest upstream release as 340 (27 Nov 2026), read on 2026-11-29.
The exit-status and `--max-report-size` rows below come from the Debian manual page for an older release (161), so confirm them on your version.

## Commands and Numbers to Know

Reference bounds, protocol constants, compiler flags, and environment defaults.
Rows marked "measured" were checked in the lab container; the rest are quoted from the cited primary source.
Every Bazel row was read from the command-line reference, whose page does not show a Bazel release number, so treat Bazel defaults as `(as of 2026-12)` for the current docs rather than for a pinned release.

### Protocol and storage constants

| Parameter or Flag | Value or Default | Target Platform | Description and Impact |
| :--- | :--- | :--- | :--- |
| `Digest` message | `hash` = 1 (lowercase hex string), `size_bytes` = 2 | Both | A REAPI digest is a pair, not a bare hash; a protobuf message digest covers its canonical binary encoding `(as of 2026-12)`. |
| Empty blob | Always available | Both | The proto says servers MUST behave as though empty blobs are always available, and clients MAY skip uploading or downloading them `(as of 2026-12)`. |
| `DigestFunction.Value` | `SHA256`=1, `SHA1`=2, `MD5`=3, `VSO`=4, `SHA384`=5, `SHA512`=6, `MURMUR3`=7, `SHA256TREE`=8, `BLAKE3`=9, `GITSHA1`=10 | Both | The server advertises its supported functions in `CacheCapabilities.digest_functions` (field 1) `(as of 2026-12)`. |
| `Directory` fields | `files`=1, `directories`=2, `symlinks`=3, `node_properties`=5 (4 reserved) | Both | Each child path is one segment and unique; files, directories, and symlinks are each sorted lexicographically by path (by code point), and node properties by name `(as of 2026-12)`. |
| `Action` fields | `command_digest`=1, `input_root_digest`=2, `timeout`=6, `do_not_cache`=7, `salt`=9, `platform`=10 | Both | `do_not_cache` means the result cannot be cached and in-flight identical requests may not be merged; `platform` is "New in version 2.2" and clients SHOULD set it as well as the `Command` platform `(as of 2026-12)`. |
| `Command` fields | `arguments`=1, `environment_variables`=2, `working_directory`=6, `output_paths`=7 | Both | The environment MUST be sorted by name; `output_paths` MUST be deduplicated and sorted by code point; `working_directory` must exist in the input tree `(as of 2026-12)`. |
| `Command.output_paths` | Replaces `output_files` (3) and `output_directories` (4) | Both | New in v2.1; the proto marks the old fields deprecated since v2.1 and UNSUPPORTED since v2.13, and `Command.platform` (5) deprecated as of v2.2 and unsupported since v2.13, so a v2.13 server need not honor them `(as of 2026-12)`. |
| `ExecuteRequest.skip_cache_lookup` | bool, field 3 | Both | Forces execution even when the Action Cache holds a result, and the new result SHOULD overwrite the old entry; the proto names replacing entries that point at lost or poisoned outputs as the use `(as of 2026-12)`. |
| `ExecuteResponse` | `cached_result` = 2, `status` = 3 | Both | `cached_result` is true when the result came from the cache; a `status` other than `OK` means the action did not finish, and servers MUST use it for execution errors instead of `Operation.error` `(as of 2026-12)`. |
| `ExecutionStage.Value` | `UNKNOWN`=0, `CACHE_CHECK`=1, `QUEUED`=2, `EXECUTING`=3, `COMPLETED`=4 | Both | The stages reported in `ExecuteOperationMetadata` while an `Execute` stream is open `(as of 2026-12)`. |
| Services | `Execution` (`Execute`, `WaitExecution`), `ActionCache` (`GetActionResult`, `UpdateActionResult`), `ContentAddressableStorage`, `Capabilities` (`GetCapabilities`) | Both | The CAS service has `FindMissingBlobs`, `BatchUpdateBlobs`, `BatchReadBlobs`, `GetTree`, and the chunking calls `GetChunkMapping` and `RegisterChunkMapping`, which servers advertising `split_blob_support` MUST implement starting in v2.13; their unary predecessors `SplitBlob` and `SpliceBlob` are each marked "New in v2.12 and UNSUPPORTED since v2.13" `(as of 2026-12)`. |
| `ActionResult` fields | `output_files`=2, `output_directories`=3, `exit_code`=4, `stdout_raw`=5, `stdout_digest`=6, `stderr_raw`=7, `stderr_digest`=8, `execution_metadata`=9, `output_symlinks`=12 | Both | The action cache stores exit code and output streams alongside output digests `(as of 2026-12)`. |
| Do-not-cache rule | `ExecuteResponse.status` other than `OK` MUST NOT be cached | Both | The proto states no rule about nonzero exit codes; the lab simply chooses never to cache them `(as of 2026-12)`. |
| `Action.salt` | `bytes`, field 9 | Both | Places an `Action` in a separate cache namespace; the proto names disowning poisoned results as a use `(as of 2026-12)`. |
| `GetActionResult` | `NOT_FOUND` when absent | Both | Servers SHOULD keep referenced blobs available when returning a result and for some time after, and SHOULD extend lifetimes if needed `(as of 2026-12)`. |
| `UpdateActionResult` | Client MUST first upload the `Action` and its `Command` to CAS | Both | Errors include `INVALID_ARGUMENT`, `FAILED_PRECONDITION`, and `RESOURCE_EXHAUSTED` `(as of 2026-12)`. |
| `max_batch_total_size_bytes` | `0` means no limit set | Both | The proto notes a message-size limit applies in practice, so large blobs go through ByteStream `(as of 2026-12)`. |
| ByteStream write name | `{instance_name}/uploads/{uuid}/blobs/{digest_function/}{hash}/{size}` | Both | Compressed form: `.../uploads/{uuid}/compressed-blobs/{compressor}/{digest_function/}{hash}/{size}`, with the hash and size of the uncompressed blob `(as of 2026-12)`. |
| ByteStream read name | `{instance_name}/blobs/{digest_function/}{hash}/{size}` | Both | For `compressed-blobs` reads a nonzero `read_limit` MUST be answered with `INVALID_ARGUMENT` `(as of 2026-12)`. |
| ByteStream chunk size | Not specified by the API | Both | The client chooses each `WriteRequest` size; keep it well under the gRPC message limit `(as of 2026-12)`. |
| `FastCdc2020Params.avg_chunk_size_bytes` | `524288` (512 KiB) recommended, 1 KiB to 8 MiB allowed | Both | Content-defined chunking in newer REAPI; min is avg/4, max is avg*4, and blobs under max need no chunking `(as of 2026-12)`. |

### Bazel flags that govern hermeticity and remote caching

| Parameter or Flag | Value or Default | Target Platform | Description and Impact |
| :--- | :--- | :--- | :--- |
| `--[no]incompatible_strict_action_env` | `true` | Both | Actions get a static `PATH` and do not inherit `LD_LIBRARY_PATH` `(as of 2026-12)`. |
| `--action_env`, `--host_action_env` | none | Both | Environment variables available to actions in the target configuration and in execution configurations; only variables allowlisted this way enter the key `(as of 2026-12)`. |
| `--[no]sandbox_default_allow_network` | `true` | Both | Actions may use the network by default in a sandbox; set it false to enforce what this note's decision tree calls `NetLeak` `(as of 2026-12)`. |
| `--[no]experimental_use_hermetic_linux_sandbox` | `false` | Linux | When true, root is not mounted and only what `--sandbox_add_mount_pair` provides is visible; input files are hardlinked into the sandbox instead of symlinked, and copied when they sit on a different filesystem `(as of 2026-12)`. |
| `--sandbox_add_mount_pair`, `--sandbox_block_path` | repeatable | Linux | Add a path pair to the sandbox, or disallow a path for sandboxed actions `(as of 2026-12)`. |
| `--[no]sandbox_fake_hostname`, `--[no]sandbox_fake_username` | `false`, `false` | Both | Make a sandboxed action see hostname `localhost` and user name `nobody`, removing two machine-specific inputs; both are off by default `(as of 2026-12)`. |
| `--[no]reuse_sandbox_directories` | `true` | Both | Lets sandboxed non-worker actions reuse sandbox directories to avoid setup cost; `--sandbox_base` can point the sandbox at a tmpfs path `(as of 2026-12)`. |
| `--[no]sandbox_debug` | `false` | Both | Keeps the sandbox root after a failure; the sandboxing page warns it fills the disk over time `(as of 2026-12)`. |
| `--spawn_strategy` | comma list, documented default `remote,worker,sandboxed,local` | Both | Per the sandboxing page, `--spawn_strategy=sandboxed` forbids falling back to `local` but still falls back to `processwrapper-sandbox` when OS namespaces are unsupported; naming `linux-sandbox` makes Bazel error out at the start of the build instead `(as of 2026-12)`. |
| `--[no]remote_upload_local_results` | `true` | Both | Client-side only, so it is advice, not enforcement `(as of 2026-12)`. |
| `--[no]remote_cache_async` | `true` | Both | Uploads of action results run in the background instead of blocking action completion, though some actions still block; an upload can still be in flight when the action is reported finished `(as of 2026-12)`. |
| `--[no]remote_verify_downloads` | `true` | Both | Bazel hashes remote downloads and discards cached values that fail the check, which is the client half of the CAS self-verification property `(as of 2026-12)`. |
| `--[no]remote_local_fallback` | `false` | Both | Whether to fall back to standalone local execution when remote execution fails `(as of 2026-12)`. |
| `--[no]rewind_lost_inputs` | `true` | Both | Documented as using action rewinding to recover from lost inputs `(as of 2026-12)`. |
| `--experimental_remote_cache_eviction_retries` | `5` | Both | Maximum attempts when a transient remote cache error such as evicted artifacts would otherwise fail the build; each attempt gets a new invocation id `(as of 2026-12)`. |
| `--[no]experimental_remote_cache_lease_extension` | `false` | Both | When true, Bazel extends the lease of remote action outputs during the build by periodically sending `FindMissingBlobs` calls, at a frequency based on `--experimental_remote_cache_ttl` (default `3h`) `(as of 2026-12)`. |
| `--[no]guard_against_concurrent_changes` | `lite` | Both | `full` checks the ctime of all input files before an upload; `lite` checks only source files in the main repository `(as of 2026-12)`. |
| `--[no]remote_accept_cached` | `true` | Both | Whether to accept remotely cached action results `(as of 2026-12)`. |
| `--remote_download_outputs` | `toplevel` (default), `minimal`, `all` | Both | Controls Build without the Bytes; `toplevel` is already the default `(as of 2026-12)`. |
| `--remote_download_regex` | none, repeatable | Both | Forces download of outputs whose path matches a Java regex `(as of 2026-12)`. |
| `--remote_instance_name` | string | Both | Bazel passes it as `instance_name`, a separate cache namespace on most servers `(as of 2026-12)`. |
| `--remote_default_exec_properties` | repeatable | Both | Default exec properties of the remote platform; changing one changes every key `(as of 2026-12)`. |
| `--remote_timeout`, `--remote_retries` | `60s`, `5` | Both | Maximum wait for remote calls, and attempts for a transient error; `0` retries disables retrying `(as of 2026-12)`. |
| `--[no]remote_cache_compression` | `false` | Both | zstd for blobs at or above `--experimental_remote_cache_compression_threshold` (default 100) `(as of 2026-12)`. |
| `--tls_certificate`, `--tls_client_certificate`, `--tls_client_key` | paths | Both | Trust anchor, and a client certificate and key pair for mTLS to the cache `(as of 2026-12)`. |
| `--disk_cache` | path or none | Both | A local directory cache; bare `--disk_cache` uses a default under the output user root `(as of 2026-12)`. |
| `--execution_log_compact_file`, `--execution_log_json_file` | path | Both | Log executed spawns as length-delimited protos (zstd) or newline-delimited JSON; the diffable record for Step 7 `(as of 2026-12)`. |
| `no-remote-cache` | target tag | Both | The documented way to keep a non-hermetic target out of the remote cache `(as of 2026-12)`. |

### Compiler, language, and kernel constants

| Parameter or Flag | Value or Default | Target Platform | Description and Impact |
| :--- | :--- | :--- | :--- |
| `SOURCE_DATE_EPOCH` | Integer Unix time | Both | Reproducible Builds convention, not POSIX; the spec says consumers MUST use it in place of the current time and MUST NOT unset it for children. GCC 13.3.0 and Clang 18.1.3 both print `Nov 14 2023 22:13:20` for `1700000000` (measured, Linux) `(as of 2026-11)`. |
| `PYTHONHASHSEED` | `0` | Both | Fixes str and bytes hash randomization, so the iteration order of sets of strings is stable across runs `(as of 2026-11)`. |
| `-ffile-prefix-map` | `OLD=NEW` | Both | GCC documents it as equivalent to all the individual `-f*-prefix-map` options and as usable to make builds location independent `(as of 2026-12)`. |
| `-frandom-seed` | number or string | Both | Replaces random numbers in generated symbol names and coverage stamps; a string is turned into a number by CRC32, and it should differ for every file you compile `(as of 2026-12)`. |
| `-Wdate-time` | warning | Both | GCC documents it as warning on `__TIME__`, `__DATE__`, and `__TIMESTAMP__`; Clang 18.1.3 printed it as measured (Linux) `(as of 2026-11)`. |
| `--remap-path-prefix` | `FROM=TO` | Both | Purely textual replacement; when several prefixes match, the last matching one is applied `(as of 2026-12)`. |
| `--remap-path-scope` | `macro`, `diagnostics`, `debuginfo`, `coverage`, `object`, `all` | Both | `object` is an alias for `macro,coverage,debuginfo`; `all` is the default; only `all` remaps metadata, best effort `(as of 2026-12)`. |
| `cargo build --frozen` | equals `--locked` plus `--offline` | Both | `--locked` asserts the exact dependency versions of the existing `Cargo.lock`; `--offline` prevents any network access `(as of 2026-12)`. |
| PEP 552 flags word | bit 0 hash-based, bit 1 check_source | Both | Header is magic(4), flags(4), hash(8); `0b11` is checked-hash and the hash equals `importlib.util.source_hash` (measured, Python 3.12.3, Linux) `(as of 2026-11)`. |
| `py_compile` default mode | `CHECKED_HASH` when `SOURCE_DATE_EPOCH` is set, else `TIMESTAMP` | Both | The docs state this; measured on Python 3.15 on macOS and 3.12.3 on Linux `(as of 2026-11)`. |
| `zipfile.ZipInfo.date_time` | year at least 1980, default `(1980, 1, 1, 0, 0, 0)` | Both | `ZipFile.writestr` respects `SOURCE_DATE_EPOCH` since Python 3.14 per the docs, so Python 3.12 archives need an explicit clamp `(as of 2026-12)`. |
| `ar` deterministic mode | `D` is the default in Ubuntu binutils 2.42 | Linux | `ar --help` shows `[D] - use zero for timestamps and uids/gids (default)`; upstream's default is a configure option `(as of 2026-11)`. |
| `diffoscope` exit status | 0 same, 1 different, 2 trouble | Both | From the Debian manual page for diffoscope 161 (Oct 2020), so confirm with `diffoscope --help` on your version `(as of 2026-12)`. |
| `--max-report-size` (diffoscope) | `41943040` bytes, `0` disables | Both | Same manual page `(as of 2026-12)`. |
| User namespace depth | 32 levels | Linux | Since Linux 3.11; excess `clone` or `unshare` fails with `EUSERS` `(as of 2026-12)`. |
| `uid_map` and `gid_map` | write once, at most 340 lines since Linux 4.16 | Linux | A second write fails with `EPERM`. An unprivileged `gid_map` write needs `deny` written to `/proc/PID/setgroups` first, and once `gid_map` is written the `setgroups` file can no longer be changed (user_namespaces(7)) `(as of 2026-12)`. |
| `CLONE_NEWUSER` | `0x10000000` | Linux | Matches `/usr/include/linux/sched.h` in the container (measured) and upstream `include/uapi/linux/sched.h`, as do the next two rows `(as of 2026-12)`. |
| `CLONE_NEWNS` | `0x00020000` | Linux | Mount namespace (measured in the same header) `(as of 2026-12)`. |
| `CLONE_NEWNET` | `0x40000000` | Linux | Network namespace (measured in the same header) `(as of 2026-12)`. |

## Mechanism: What an Action Key Must Cover

A remote cache is a function from an action key to a result.
It is correct only if every input that can change the output is inside the key, and every input in the key is stable across machines.
The first property is hermeticity, and the second is key stability.
They fail in opposite directions: a missing input causes a wrong hit (an incorrect build), and an unstable input causes a spurious miss (a slow build).

```mermaid
flowchart LR
    Src["Declared sources<br/>and headers"] --> Tree["Input root<br/>Merkle tree digest"]
    Tool["Compiler, linker,<br/>sysroot, interpreter"] --> Tree
    Argv["argv with canonical paths"] --> Cmd["Command digest"]
    Env["Sanitized environment<br/>sorted by name"] --> Cmd
    Out["Sorted output_paths<br/>working_directory"] --> Cmd
    Cmd --> Act["Action digest"]
    Tree --> Act
    Salt["salt, platform,<br/>timeout, do_not_cache"] --> Act
    Act --> AC{"ActionCache<br/>GetActionResult"}
    AC -->|NOT_FOUND| Run["Run in sandbox"]
    Run --> CAS["CAS: output blobs<br/>by digest"]
    CAS --> Upd["UpdateActionResult"]
    AC -->|hit| Fetch["Fetch blobs from CAS<br/>or skip them (BwoB)"]
```

The table maps each REAPI field to what leaks if it is wrong, using only behavior shown in this note's lab or documented by the cited sources.

| Key component | REAPI home | If it is missing or unstable | Where this note fixes it |
| :--- | :--- | :--- | :--- |
| Source and header bytes | `Action.input_root_digest` | Missing: stale hit after an edit. Unstable: spurious miss | Step 1, plus pruning `.git` and temp files |
| Compiler, linker, sysroot, interpreter | Input tree, or platform properties | Missing: a compiler upgrade serves old objects (Failure Modes) | Step 3 and the lab's toolchain fingerprint |
| argv | `Command.arguments` | Absolute paths in argv make keys differ per checkout | Step 3 prefix maps, canonical `{SANDBOX_DIR}` |
| Environment | `Command.environment_variables`, sorted | A leaked `HOME` or `PATH` splits keys and can change output | Step 5 allowlist and Bazel's strict action env |
| Declared outputs | `Command.output_paths`, sorted | An unsorted list gives equal actions different digests | Step 4 |
| Execution platform | `Action.platform` (v2.2+) and `Command.platform` (deprecated) | A different OS or arch shares a key with the wrong output | Step 6 pitfall on architectures |
| Cache namespace | `Action.salt`, `instance_name` | No way to disown poisoned results | Rollback R2 |

Two properties of the protocol are easy to miss and matter in a capstone.
First, the proto requires canonical ordering (sorted environment, sorted `output_paths`, sorted directory children) precisely because the digest is over serialized bytes, so two clients that disagree about order disagree about the key.
Second, the key does not include what the action does at run time: a tool that reads an undeclared file or the network produces output that depends on bytes outside the key.
Only sandboxing, discussed next, closes that gap, and it can only close it for reads that the sandbox blocks.

### Canonicalization is a client duty that the server may not check

The `Execute` documentation in the proto says the input `Action` MUST meet the canonicalization requirements of its types so that logically equivalent actions share a digest.
It also says the server MAY enforce them and return errors, and MAY proceed without verifying some or all of them for performance.
If the server does not verify, it simply treats two logically equivalent actions with different hashes as distinct.
The practical consequence is that a canonicalization bug never raises an error: it shows up as a hit rate that is lower than it should be.
The same documentation says a server need not guarantee at most one execution of an action, and may run it several times, possibly in parallel, so an action must be safe to run twice.

Three distinct cache failures follow from the model, and each needs a different fix:

| Failure | What the client sees | Cause | Fix |
| :--- | :--- | :--- | :--- |
| Wrong hit | A stale or foreign output served with a correct-looking digest | An input that changes the output is not in the key | Declare it, or pin it in the platform or input tree |
| Spurious miss | `NOT_FOUND` for an action that ran before on the same commit | An input in the key is unstable across machines | Canonicalize paths, environment, and ordering |
| Dangling result | A hit whose output blobs are gone from the CAS | CAS retention is shorter than Action Cache retention | Align retention, rewind lost inputs, or force a re-execution with `skip_cache_lookup` |

## Step-by-Step Execution

This procedure builds a polyglot monorepo containing native C++ libraries, a Python analytics service, and a native worker executable.
It models content-addressable action trees, executes in isolated scratch directories (and, in production, Linux sandboxes), uses an Action Cache and CAS, and audits bitwise reproducibility across runner paths.

```text
workspace/
+-- pkg/
    +-- core_math/
    |   +-- include/matrix.h
    |   \-- src/matrix.cpp
    +-- analytics_service/
    |   \-- app/
    |       +-- __init__.py
    |       +-- calculator.py
    |       \-- __main__.py
    \-- worker_node/
        \-- src/main.cpp
```

### Step 1: Compute Content-Addressable Merkle Input Trees

In a hermetic build system, an action must never read the ambient workspace filesystem directly.
Every action declares an exact list of input files.
The engine builds a Merkle tree of directory nodes: each file is stored in the CAS under its SHA-256 digest, and each directory node references its files and child directories by digest.
The root digest identifies the whole input state, so changing one byte of one file changes the root and the digests of its ancestors, and no other node.
That locality is what makes a one-line edit invalidate only the actions whose input trees contain that file, and it lets a client upload only the nodes the server lacks (`FindMissingBlobs`).

The real REAPI `Directory` is a protobuf message with `files`, `directories`, `symlinks`, and `node_properties`, and a digest of it covers the canonical binary encoding with fields in tag order.
The proto requires each child to be a single path segment with a unique name and requires each list to be sorted by path.
The snippet below uses canonical JSON with sorted keys as a stand-in, which keeps the structure and the bottom-up hashing but is not wire compatible.

```bash
python3 -I - <<'EOF'
import hashlib, json
from pathlib import Path

def compute_merkle_root(files_dict):
    dirs = {"": {"files": [], "directories": []}}
    for rel_path, data in sorted(files_dict.items()):
        parent = str(Path(rel_path).parent)
        if parent == ".":
            parent = ""
        cur = parent
        while cur != "":
            up = str(Path(cur).parent)
            if up == ".":
                up = ""
            dirs.setdefault(cur, {"files": [], "directories": []})
            cur = up
        dirs[parent]["files"].append({
            "name": Path(rel_path).name,
            "digest": hashlib.sha256(data).hexdigest(),
            "size_bytes": len(data),
            "is_executable": False,
        })
    dir_digests = {}
    for d in sorted(dirs, key=lambda d: len(Path(d).parts) if d else 0, reverse=True):
        node = dirs[d]
        for child_d, child_dig in dir_digests.items():
            child_parent = str(Path(child_d).parent)
            if child_parent == ".":
                child_parent = ""
            if child_parent == d:
                node["directories"].append({"name": Path(child_d).name, "digest": child_dig})
        node["files"].sort(key=lambda x: x["name"])
        node["directories"].sort(key=lambda x: x["name"])
        dir_digests[d] = hashlib.sha256(json.dumps(node, sort_keys=True).encode("utf-8")).hexdigest()
    return dir_digests[""]

inputs = {
    "pkg/core_math/include/matrix.h": b"#pragma once\nstruct Mat { int x; };\n",
    "pkg/core_math/src/matrix.cpp": b"#include \"matrix.h\"\n",
}
print("Input root digest:", compute_merkle_root(inputs))
inputs["pkg/core_math/src/matrix.cpp"] += b"// edit\n"
print("After one-line edit:", compute_merkle_root(inputs))
EOF
```

**Verification:** the two digests differ, and re-running prints the same pair.
Recorded on macOS arm64 with `python3 -I` in an earlier run, and reproduced byte for byte with Python 3.15.2 on macOS arm64 in 2026-12; the digests do not depend on the platform.

```text
Input root digest: f8f77c671b774bc6a8c1e5420ffb36d6b4370b8b3a419f9623d74af9e7f78980
After one-line edit: 4c0fa623b697ab7dde4863d075bf409e6270a707f63709c8ea6cb2efe2632c0e
```

### Step 2: Establish Hermetic Linux Sandbox Isolation

Every compile, link, or packaging process executes inside an unprivileged sandbox built with Bubblewrap (`bwrap`) or the native namespace system calls (`unshare`).
Bazel documents these tiers of the same idea:
- `local`: no sandbox; the command runs with the execroot as its working directory.
- `processwrapper-sandbox`: a directory of symlinks to the declared inputs, which works on any POSIX system; the lab implements this tier by copying.
- `linux-sandbox`: adds user, mount, PID, network, and IPC namespaces so the filesystem is read-only except the sandbox directory, with network blocking optional, and PID namespaces to kill leftover daemons.
- `darwin-sandbox`: uses `sandbox-exec`.
- A nested sandbox (inside Docker, or `sandbox-exec` inside a sandbox) falls back to `processwrapper-sandbox`, or to `local` if nothing else is supported.
  `--spawn_strategy=sandboxed` refuses only the `local` fallback: per the sandboxing page it still falls back to `processwrapper-sandbox` when OS namespaces are unsupported.
  Naming the tier, as in `--spawn_strategy=linux-sandbox`, is the setting that turns a silent weakening into an error at the start of the build.

This step is the `linux-sandbox` tier built by hand.

The sandbox provides:
1. Filesystem isolation: the host root filesystem is visible only through read-only bind mounts.
2. Private scratch root: the working directory is a fresh `tmpfs` (`--tmpfs /workspace`; `--size` before `--tmpfs` caps its size).
3. Private `/tmp`: an isolated `tmpfs` preventing inter-process scratchpad collisions.
4. Strict input staging: only declared input files are materialized inside `/workspace`.
5. Network severing: `--unshare-all` includes a fresh network namespace, which has no interface except a loopback; `--share-net` would re-enable the host network.
6. Environment scrubbing: `--clearenv` unsets every inherited variable except `PWD` and the ones you set after it with `--setenv`.
7. Lifetime control: `--die-with-parent` kills the command with `SIGKILL` (via `PR_SET_PDEATHSIG`) if bwrap's parent dies, so a crashed builder leaves no orphan.

What `--unshare-all` means, from the bubblewrap manual source: it is currently equivalent to `--unshare-user-try --unshare-ipc --unshare-pid --unshare-net --unshare-uts --unshare-cgroup-try`.
The user and cgroup namespaces are "try" variants, so a host that cannot create them still runs the command; the network namespace is not a try variant, so failing to create it is an error.
Read that carefully when you audit a host: a missing user namespace silently downgrades isolation, so test with a command that proves the property rather than trusting the exit code.

Bubblewrap is a tool, not a policy.
Its README says it is "not a complete, ready-made sandbox with a specific security policy", that protection "is entirely determined by the arguments passed", and that everything mounted into the sandbox can potentially be used to escalate privileges (the README's example is a bound D-Bus socket).
It removed its setuid mode, so it depends on unprivileged user namespaces, and it uses `PR_SET_NO_NEW_PRIVS` to turn off setuid binaries.
If you do not filter `TIOCSTI` with seccomp, the README says `--new-session` is needed against CVE-2017-5226, so interactive runs add it.

**Not executed in the lab container.**
`--ro-bind-try` is used for `/lib64` and `/lib` because they do not exist on every distribution or architecture.

```bash
bwrap \
  --ro-bind /usr /usr \
  --ro-bind-try /lib /lib \
  --ro-bind-try /lib64 /lib64 \
  --ro-bind /bin /bin \
  --proc /proc \
  --dev /dev \
  --tmpfs /tmp \
  --tmpfs /workspace \
  --chdir /workspace \
  --unshare-all \
  --die-with-parent \
  --new-session \
  --clearenv \
  --setenv PATH /usr/bin:/bin \
  --setenv LC_ALL C \
  --setenv TZ UTC \
  --setenv SOURCE_DATE_EPOCH 1700000000 \
  -- /bin/sh -c 'echo "uid=$(id -u) pwd=$(pwd)"; awk -F: "NR>2 {gsub(/ /, \"\", \$1); print \$1}" /proc/net/dev'
```

Without Bubblewrap, `unshare` reaches the same kernel primitives.
A new user namespace is what lets an unprivileged user create the others, so `--user` comes first; without it, `unshare` needs root.
Per unshare(1), `--map-root-user` maps the current effective user and group IDs to the superuser IDs inside the new user namespace (equivalent to `--map-user=0 --map-group=0`), and `--mount-proc` mounts a fresh `/proc` and implies a new mount namespace.
Under the hood the `uid_map` file can be written once, and an unprivileged `gid_map` write requires `deny` in `/proc/PID/setgroups` first (user_namespaces(7)).

```bash
unshare --user --map-root-user --mount --uts --ipc --net --pid --fork --mount-proc /bin/sh -c '
  export LC_ALL=C TZ=UTC SOURCE_DATE_EPOCH=1700000000 PATH=/usr/bin:/bin
  echo "native unshare isolation active"
'
```

A raw `unshare` command gives you namespaces but no filesystem allowlist: the host root is still the root.
That is exactly the Pass 4 lesson, one layer down, so a production sandbox needs the bind-mount allowlist that `bwrap` or `linux-sandbox` builds.
Bazel's `--experimental_use_hermetic_linux_sandbox` (default false) with `--sandbox_add_mount_pair` expresses the same allowlist, and `--sandbox_block_path` blocks named paths.

**Verification (not executed):** a process inside the sandbox cannot write to the host and sees only a loopback interface.
```bash
bwrap --ro-bind / / --tmpfs /tmp --unshare-all --clearenv /bin/sh -c 'touch /etc/test_write 2>&1 || echo "Write blocked: pass"'
```

Expected output (the first line is `touch` reporting `EROFS`):
```text
touch: cannot touch '/etc/test_write': Read-only file system
Write blocked: pass
```

### Step 3: Pin Polyglot Toolchains with Deterministic Flags

Non-determinism arises from four vectors: absolute filesystem paths embedded in binaries, system timestamps, iteration order, and non-deterministic archive formats.
A flag only matters when the artifact carries the thing it removes, so each flag below is paired with the measurement that shows it.

| Language | Path vector | Flag or call | Evidence in this note |
| :--- | :--- | :--- | :--- |
| C and C++ | `DW_AT_comp_dir`, `__FILE__`, `.debug_line` | `-ffile-prefix-map=OLD=NEW` | Run in the lab and below |
| Python | `co_filename` in the code object | `py_compile.compile(..., dfile="app/x.py")` | Run in the lab and below |
| Rust | panic paths and debug info | `--remap-path-prefix=FROM=TO` | Documented, not run (no Rust toolchain in the container) |

#### 1. C and C++ (GCC and Clang)

- Path remapping: `-ffile-prefix-map=OLD=NEW` is documented by GCC as equivalent to specifying all the individual `-f*-prefix-map` options, so the `-fdebug-prefix-map`, `-fmacro-prefix-map`, and `-fprofile-prefix-map` flags need not be repeated.
  It covers `__FILE__` and the DWARF directory and file tables.
  GCC also documents `-fcanon-prefix-map`, which compares `OLD` against canonicalized paths.
- Anonymous symbol seeds: `-frandom-seed=42` replaces random numbers in generated symbol names.
  GCC accepts a number or an arbitrary string, which it hashes with CRC32, and says the seed should differ for every file you compile, so a build system should derive it from the output path or the source digest rather than reusing one constant.
  The lab uses one constant for brevity.
- Build ID: `-Wl,--build-id=sha1` writes a `.note.gnu.build-id` section whose value is a SHA1 hash of the normative parts of the output, and the ld manual says the `md5`, `sha1`, and `xx` styles give the same identifier for an identical output file (the `uuid` style is random), so it is deterministic exactly when the contents are.
  It does not make anything deterministic by itself.
- Timestamps: `SOURCE_DATE_EPOCH=1700000000` replaces the current time in `__DATE__` and `__TIME__`.
  Both GCC 13.3.0 and Clang 18.1.3 printed `Nov 14 2023 22:13:20` under it; the version in which each compiler first honored it was not checked.
  `-Wdate-time` warns on `__DATE__`, `__TIME__`, and `__TIMESTAMP__` (GCC Warning Options), and `-Werror=date-time` makes the warning fatal.
  `__TIMESTAMP__` is the source file's modification time, which a fresh checkout resets, so the same flag bans it too.

The measurement, run in two directories with the lab's `matrix.cpp` and `-g` (the flag that makes paths visible):

```bash
for r in runner_a runner_b; do
  cd "/tmp/$r"
  g++ -std=c++17 -O2 -g -fPIC -frandom-seed=42 -I pkg/core_math/include \
      -c pkg/core_math/src/matrix.cpp -o plain.o
  g++ -std=c++17 -O2 -g -fPIC -frandom-seed=42 -I pkg/core_math/include \
      -ffile-prefix-map="$(pwd)=/workspace" -c pkg/core_math/src/matrix.cpp -o mapped.o
done
cmp /tmp/runner_a/plain.o  /tmp/runner_b/plain.o  && echo identical || echo DIFFER
cmp /tmp/runner_a/mapped.o /tmp/runner_b/mapped.o && echo identical || echo DIFFER
strings -a /tmp/runner_a/plain.o  | grep -c /tmp/runner_a
strings -a /tmp/runner_a/mapped.o | grep -c /tmp/runner_a
readelf --debug-dump=info /tmp/runner_a/mapped.o | grep -E 'DW_AT_(name|comp_dir)' | head -2
```

Measured output (Ubuntu 24.04, `g++ 13.3.0`, linux-aarch64, as of 2026-11; recorded in an earlier run of this job, not re-run for this revision):

```text
/tmp/runner_a/plain.o /tmp/runner_b/plain.o differ: char 3263, line 6
DIFFER
2
identical
0
    <12>   DW_AT_name        : (indirect line string, offset: 0xb): pkg/core_math/src/matrix.cpp
    <16>   DW_AT_comp_dir    : (indirect line string, offset: 0): /workspace
```

Two further measurements from the same earlier run bound the claim:
- Without `-g`, the objects built in `/tmp/p/a` and `/tmp/p/b` with no prefix map at all were byte-identical, and `strings` found no host path: `readelf -s` showed the `FILE` symbol as the basename `d.cpp`.
  A remap flag is only observable in builds that carry paths, which is why the lab compiles with `-g`.
- Objects built with `-g` and no map differed, as above.

#### 2. Python (PEP 552 bytecode and deterministic archives)

- Bytecode: compile with `py_compile.PycInvalidationMode.CHECKED_HASH`.
  The 16-byte `.pyc` header is magic (4 bytes), a flags word (4 bytes), and an 8-byte hash of the source.
  Per PEP 552, bit 0 of the flags word marks a hash-based pyc and bit 1 is `check_source`; when `check_source` is set Python hashes the source and compares, and when it is clear it loads the pyc without checking.
  The hash is SipHash (`importlib.util.source_hash`), not SHA-256, and the flags value is `0b11` for checked-hash and `0b01` for unchecked-hash.
- Default mode: the `py_compile` docs say the default is `CHECKED_HASH` if `SOURCE_DATE_EPOCH` is set, otherwise `TIMESTAMP`.
  Since Python 3.7.2 that variable determines the default instead of overriding an explicit argument.
  The lab passes the mode explicitly instead of relying on that.
- Code object filename: `co_filename` is the path as passed to `py_compile.compile`, unless `dfile` overrides it.
  The docs describe `dfile` as the name used for source lines in tracebacks, which is why it also fixes what is stored.
  A build tool that passes an absolute scratch path embeds that path; one that passes a relative path does not.
- Archives: sort members, fix `date_time`, fix `external_attr`, and fix the compression.
  `ZipInfo.date_time` has a minimum year of 1980 and a default of `(1980, 1, 1, 0, 0, 0)`.
  `ZipFile.writestr` respects `SOURCE_DATE_EPOCH` only since Python 3.14, so on older interpreters the build must set `date_time` itself, as the lab does.
  The lab stores members uncompressed (`ZIP_STORED` is the default in `zipfile`), so the output does not depend on the zlib implementation; that is a design choice and its effect was not measured.
- Hash seed: `PYTHONHASHSEED=0` matters for code generators that iterate sets or dicts of strings.

```bash
python3 -I - <<'EOF'
import importlib.util, py_compile
from pathlib import Path

src_path = Path("pkg/analytics_service/app/calculator.py")
src = src_path.read_bytes()
cases = (
    ("canonical dfile", str(src_path.resolve()), {"dfile": "app/calculator.py"}),
    ("absolute path, no dfile", str(src_path.resolve()), {}),
    ("relative path, no dfile", str(src_path), {}),
)
for tag, arg, kw in cases:
    py_compile.compile(arg, cfile="/tmp/calculator.pyc",
        invalidation_mode=py_compile.PycInvalidationMode.CHECKED_HASH, optimize=1, **kw)
    data = Path("/tmp/calculator.pyc").read_bytes()
    flags = int.from_bytes(data[4:8], "little")
    ok = data[8:16] == importlib.util.source_hash(src)
    print(f"{tag}: flags=0b{flags:02b} siphash_ok={ok} host_path_in_pyc={b'/tmp/runner_a' in data}")
EOF
```

Measured output from `/tmp/runner_a` (Python 3.12.3, Linux, as of 2026-11; recorded in an earlier run of this job, not re-run for this revision):

```text
canonical dfile: flags=0b11 siphash_ok=True host_path_in_pyc=False
absolute path, no dfile: flags=0b11 siphash_ok=True host_path_in_pyc=True
relative path, no dfile: flags=0b11 siphash_ok=True host_path_in_pyc=False
```

A `.pyc` is also tied to the interpreter: the magic number changes with the bytecode format.
The lab therefore puts `importlib.util.MAGIC_NUMBER` and the Python version into the action key.

#### 3. Rust (rustc and Cargo)

Not executed: the lab container has no Rust toolchain.
- Path remapping: `RUSTFLAGS="--remap-path-prefix=$(pwd)=/workspace"`.
  The replacement is purely textual and the last matching prefix wins, so put the most specific mapping last.
  The default `--remap-path-scope` is `all`.
  Narrower scopes are `macro` (the `file!()` expansion and so embedded panic paths), `diagnostics`, `debuginfo`, `coverage`, and the alias `object`, which is `macro,coverage,debuginfo`.
  The rustc book says the scopes do not apply to metadata (`.rmeta`, `.rlib`) except under `all`, on a best-effort basis, and that linker-generated paths such as Apple OSO entries are not remapped.
  So an `rlib` that crosses runners can still carry a path even when the object code does not, which is why a Rust target belongs in the same two-runner digest test as the C++ one.
- Offline and lockfile enforcement: `cargo build --frozen`, which the Cargo book defines as `--locked` plus `--offline`.
  `--locked` asserts the dependency versions in the existing `Cargo.lock` and `--offline` prevents any network access.
  Vendor the dependencies with `cargo vendor <path>` (it prints the configuration needed to use the vendored sources on stdout) and declare the vendor directory as an action input.
- Build scripts: Cargo's build-script docs say `OUT_DIR` is not cleaned or reset between builds and that, without a `rerun-if-changed` instruction, Cargo scans the whole package.
  Neither is hermetic by itself; both depend on a stateful directory that a sandbox must make fresh for every action.

#### 4. Deterministic archives and archive formats

Archives are where timestamps and ordering hide.
The Reproducible Builds archive guidance gives these recipes, and the `SOURCE_DATE_EPOCH` spec itself names `--clamp-mtime` in GNU tar as the clamping example:
- tar: `tar --sort=name --mtime="@${SOURCE_DATE_EPOCH}" --owner=0 --group=0 --numeric-owner --pax-option=exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime -cf product.tar build`.
  `--sort=name` needs GNU tar 1.28 and `--clamp-mtime` needs 1.29; the fallback is `find build -print0 | LC_ALL=C sort -z | tar --no-recursion --null -T - -cf product.tar`.
- zip: use `-X` (`--no-extra`) and first `touch --no-dereference --date="@${SOURCE_DATE_EPOCH}"` every file.
- gzip: pass `-n` so the name and time are not stored (the guidance shows it in a `git archive | gzip -6 -n` pipeline).
- ar: deterministic mode (`D`), or `objcopy --enable-deterministic-archives` for an existing archive.
- Ordering: the stable-inputs guidance says to sort with `LC_ALL=C` and to make any order-dependent step see the same order on every build.

### Step 4: Query and Update the Remote Action Cache

The Remote Execution API defines two storage subsystems:
1. Content-Addressed Storage (CAS): immutable blobs keyed by digest (`hash` and `size_bytes`).
   CAS is self-verifying: a client recomputes the digest of what it received.
2. Action Cache (AC): a mutable map from an `Action` digest to an `ActionResult`.
   The `Action` message holds the `command_digest`, the `input_root_digest`, a `timeout`, `do_not_cache`, an optional `salt`, and platform properties.
   The `Command` it points to holds the arguments, the environment variables (sorted by name), the sorted `output_paths`, the working directory, and the platform.
   The AC is not self-verifying: the server trusts that the result was produced by running that action.

A digest of a protobuf message covers its canonical binary encoding, which the proto fixes as fields in tag order with no unknown or duplicate fields.
The snippet uses sorted-key JSON as a stand-in, so its numbers are illustrative and will not match a real server.
It shows the property that matters: any field that changes the key, including the salt, moves the action to a different cache entry.

```bash
python3 -I - <<'EOF'
import hashlib, json

command = {
    "arguments": ["g++", "-std=c++17", "-c", "matrix.cpp", "-o", "matrix.o"],
    "environment_variables": [{"name": "LC_ALL", "value": "C"}, {"name": "SOURCE_DATE_EPOCH", "value": "1700000000"}],
    "output_paths": ["matrix.o"],
    "working_directory": "/workspace",
}
command_bytes = json.dumps(command, sort_keys=True).encode("utf-8")
command_digest = hashlib.sha256(command_bytes).hexdigest()

def action_key(salt):
    action = {
        "command_digest": {"hash": command_digest, "size_bytes": len(command_bytes)},
        "input_root_digest": {"hash": hashlib.sha256(b"").hexdigest(), "size_bytes": 0},
        "timeout": "300s",
        "do_not_cache": False,
        "salt": salt,
    }
    return hashlib.sha256(json.dumps(action, sort_keys=True).encode("utf-8")).hexdigest()

print("Command digest:", command_digest, len(command_bytes))
print("Action key, salt v1:", action_key("v1"))
print("Action key, salt v2:", action_key("v2"))
EOF
```

**Verification:** the two action keys differ, and the empty input root is the SHA-256 of zero bytes (`e3b0c442...`) with size 0.
Recorded on macOS arm64 with `python3 -I` in an earlier run, and reproduced byte for byte with Python 3.15.2 on macOS arm64 in 2026-12.

```text
Command digest: a08fe64c75a1dc538c6259b4e67614a14e1a53438b606b865345b793e6d9d3c4 254
Action key, salt v1: f7c66c91b832dcaf2e1dd8d9445b23da5807da40acd8b35ea8437fffae2d5b7e
Action key, salt v2: 077fa743c9ac792b3152f5715a8ce4f484cfd6fcc9d4d68b7daa24ee34f58c3f
```

The protocol sequence for one action against a real server, as the proto documents it:
1. The client builds the input tree and uploads the blobs the server lacks (`FindMissingBlobs`, then `BatchUpdateBlobs` for small blobs or ByteStream for large ones).
2. It calls `GetActionResult` with the action digest.
   `NOT_FOUND` means no entry.
3. On a hit, it fetches the outputs from the CAS, or skips them under Build without the Bytes.
4. On a miss, it executes (locally, or through the `Execution` service), stores the outputs in the CAS, uploads the `Action` and its `Command` to the CAS, and then calls `UpdateActionResult`; the proto says the client MUST upload the `Action` and `Command` first.
5. A server SHOULD keep every blob referenced by a returned `ActionResult` available for some time after returning it, and extend lifetimes if necessary.
   The proto says SHOULD, not MUST.
6. A result whose `ExecuteResponse.status` is not `OK` MUST NOT be cached.
   The proto is silent on a nonzero `exit_code` inside an `OK` response, so whether a failing compile is cached is a policy of your client or server, and the lab's policy is never.

### Step 5: Execute Actions and Store Their Outputs

On a miss, the lab engine does the following in a new scratch directory:
1. Copies only the declared inputs into it.
2. Rebuilds the environment from a fixed allowlist (`LC_ALL`, `TZ`, `SOURCE_DATE_EPOCH`, `PYTHONHASHSEED`, and a fixed `PATH`) and puts that whole environment into the action key.
3. Rewrites the `{SANDBOX_DIR}` placeholder in argv, runs the command with the scratch directory as its working directory, and captures stdout and stderr.
4. Treats any nonzero exit code as failure and caches nothing.
5. Reads every declared output, stores it in the CAS, and records its digest, size, and executable bit.
6. Writes the `ActionResult` into the Action Cache.

In production you add resource limits (for example `ulimit -t` and `ulimit -v`, or cgroup limits) and a sandbox from Step 2 around step 3.
Bazel's own equivalent of step 2 is `--incompatible_strict_action_env` (default true: static `PATH`, no inherited `LD_LIBRARY_PATH`) plus an explicit `--action_env` allowlist.

With Build without the Bytes, intermediate outputs stay in the remote CAS and the client downloads only what the chosen `--remote_download_outputs` mode requires.

**Verification:** the first lines of the lab output show three misses on a cold cache.

```bash
cd code/11-Arena-and-Capstones/capstone_hermetic_monorepo && bash run.sh | sed -n 1,5p
```

Recorded output (`linux-aarch64`, pinned container):

```text
=== Pass 1: Cold Monorepo Build (Action Cache Misses) ===
Action: core_math.compile -> CACHE MISS
Action: analytics_service.package -> CACHE MISS
Action: worker_node.link -> CACHE MISS
Outputs cached: 3 artifacts
```

### Step 6: Verify Multi-Runner Bitwise Reproducibility

Build the whole monorepo on two runners, or in two directory trees with different names, and compare the artifacts.
Compare SHA-256 digests first, since that is the cheap, decisive test.
Reach for `diffoscope` only when they differ, to find out why.

Not executed (the lab container has no diffoscope):

```bash
cmp runner_A/worker_node runner_B/worker_node && echo "worker_node: identical"
diffoscope --text diffoscope_report.txt runner_A/worker_node runner_B/worker_node || head -n 25 diffoscope_report.txt
```

`diffoscope` unpacks archives (the project page lists tar, ZIP, gzip, bzip2, XZ, ar, cpio, and others) and compares members recursively, and handles ELF and `.pyc` files, so a difference is reported at the member, section, or instruction where it lives.
Per its Debian manual page (diffoscope 161), the exit status is 0 when the inputs are the same, 1 when they differ, and 2 on trouble, so `|| head` above runs for both 1 and 2; check `$?` explicitly in CI.
Useful options from the same page: `--html FILE` and `--text FILE` write reports (`-` for stdout), `--max-report-size BYTES` caps a report (default 41943040, 0 disables), `--exclude GLOB` skips matching names, and `--new-file` treats absent files as empty.
Two runners are comparable only if they used the same architecture and the same pinned toolchain (see Pitfalls).

### Step 7: Diagnose a Cache Miss by Diffing Action Inputs

When a clean checkout of an unchanged commit misses, do not guess at the cache server.
Obtain the same action's key components from two machines and diff them.
With Bazel, run both builds with `--execution_log_json_file=PATH` (newline-delimited JSON, one executed spawn per line) or `--execution_log_compact_file=PATH` (length-delimited protos, zstd compressed), then compare the entries for the missed target.
The caching page warns that stdout and stderr are not a good signal for estimating cache hits.

Not executed (no Bazel in the lab container):

```bash
bazel build //pkg/core_math:matrix --execution_log_json_file=/tmp/exec_A.json
# repeat on the second machine as /tmp/exec_B.json, then diff the spawn for the same target
```

Read the diff in this order, because each layer explains the next:
1. `argv`: an absolute path or a machine name points to a missing prefix map (Step 3).
2. Environment: any variable that is present on one side only is a leak; fix the allowlist (Step 5).
3. Input digests: a differing file means undeclared or generated input, or line-ending and mode differences from Git configuration.
4. Platform and toolchain: a different compiler path or version means the toolchain is not pinned as an input.

The full diagnostic procedure for Bazel and Buck2 is owned by [[Diagnose-Bazel-and-Buck2-Cache-Misses]]; this step only shows where it plugs into the capstone.

## Worked Example: Capstone Hermetic Monorepo Lab

The capstone lab in `code/11-Arena-and-Capstones/capstone_hermetic_monorepo/` is a toy build engine with four verification passes.
It runs in the pinned container (`toolchain-labs:1192e7ee37dc`, Ubuntu 24.04, `g++ 13.3.0`, Python 3.12.3) because its `run.sh` declares `# requires: linux`.

What the engine does:
- An action key is the SHA-256 of the action name, argv, the full sanitized environment, the sorted declared outputs, the input root digest, and a toolchain fingerprint.
  The fingerprint is the hash and `--version` banner of the compiler driver binary, or the Python version and pyc magic number.
- Nonzero exits are never cached, and every output is hashed into the CAS.
- The CAS verifies a blob's digest on every read, and the Action Cache writes through a temporary file and a rename, so a crash cannot leave a half-written entry that later reads as a hit.

The four passes:
1. `Pass 1: Cold Monorepo Build` runs three actions against an empty cache: compile `matrix.o`, package `analytics_service.pyz`, and link `worker_node`.
   All three miss.
2. `Pass 2: Warm Monorepo Build` repeats the build.
   The lab counts the hits and compares the output digests, and prints `3/3 actions hit, output digests identical`.
   Counting hits matters because a digest comparison alone would also pass with zero cache hits.
3. `Pass 3: Multi-Runner Bitwise Reproducibility Verification` builds in two separate directory trees with separate caches and compares the digests.
   A negative control repeats both builds with the prefix map and the canonical `dfile` turned off, and all three artifacts diverge.
   The control is what shows the flags are doing the work.
4. `Pass 4: Hermetic Sandboxing Fault Injection` compiles a small program that opens a file the build never declared, then runs it three ways: beside the file (control), inside the scratch directory with a relative path, and inside the scratch directory with an absolute path to the same file.
   The exit codes come from the processes, not from the script.

### Verified output

Recorded by `make record` on `linux-aarch64` inside the pinned Linux container `toolchain-labs:1192e7ee37dc` in an earlier run of this job; the file is `code/11-Arena-and-Capstones/capstone_hermetic_monorepo/expected/linux-aarch64.txt`.
It was not re-run for this revision, because lab re-verification is paused; the block below is a copy of that file.

```text
=== Pass 1: Cold Monorepo Build (Action Cache Misses) ===
Action: core_math.compile -> CACHE MISS
Action: analytics_service.package -> CACHE MISS
Action: worker_node.link -> CACHE MISS
Outputs cached: 3 artifacts

=== Pass 2: Warm Monorepo Build (Remote Action Cache Hits) ===
Action: core_math.compile -> CACHE HIT
Action: analytics_service.package -> CACHE HIT
Action: worker_node.link -> CACHE HIT
Action Cache hit verification: 3/3 actions hit, output digests identical

=== Pass 3: Multi-Runner Bitwise Reproducibility Verification ===
Action: core_math.compile -> CACHE MISS
Action: analytics_service.package -> CACHE MISS
Action: worker_node.link -> CACHE MISS
Action: core_math.compile -> CACHE MISS
Action: analytics_service.package -> CACHE MISS
Action: worker_node.link -> CACHE MISS
Cross-runner digest comparison:
  matrix.o: Runner-A == Runner-B (MATCH)
  analytics_service.pyz: Runner-A == Runner-B (MATCH)
  worker_node: Runner-A == Runner-B (MATCH)
Negative control (prefix maps and canonical dfile off):
  matrix.o: Runner-A vs Runner-B (DIVERGE)
  analytics_service.pyz: Runner-A vs Runner-B (DIVERGE)
  worker_node: Runner-A vs Runner-B (DIVERGE)

=== Pass 4: Hermetic Sandboxing Fault Injection ===
Control, run beside the undeclared file: exit 0
Relative read inside the scratch sandbox: exit 42 (blocked: file never materialized)
Absolute read inside the scratch sandbox: exit 0 (NOT blocked: a scratch directory is not a mount namespace)
```

### What the lab proves and what it does not

| Claim | Status |
| :--- | :--- |
| Same inputs, flags, and toolchain give the same output digests across directories | Proven for C++ and the Python archive on one toolchain: Pass 3 plus its control |
| A second build is served entirely from the cache | Proven: `3/3 actions hit` |
| Declared inputs hide undeclared files from relative lookups | Proven: exit 42 against a control of exit 0 |
| The scratch directory stops absolute-path reads | Disproven: exit 0. Use a mount namespace (Step 2) for that |
| The key covers the whole toolchain | No. Only the compiler driver binary and banner are covered; `cc1plus`, `as`, `ld`, libstdc++, and system headers are not. A hermetic toolchain declares a sysroot as inputs |
| Digests and the AC format match REAPI | No. Canonical JSON stands in for protobuf, and digests carry no `size_bytes` |
| `Outputs cached: 3 artifacts` means 3 stored artifacts | No. The line counts output digests, not Action Cache entries |
| The negative control is enforced by the lab | Only through the expected-file diff. A control that failed to diverge would not append to `failures`, so `make verify` would catch it only as an output mismatch |
| Builds are identical across compiler versions or machines | Not tested: both runners used one container and one toolchain |
| Rust is reproducible in this workspace | Not tested: the container has no Rust toolchain |

## Rollback Procedure

When an unverified build, a compromised developer workstation, or a non-hermetic action writes bad entries into the shared Action Cache, quarantine and invalidate as follows.
No step here was executed in the lab; they are the REAPI-level procedure.

### Step R1: Revoke Remote Cache Write Privileges

Enforcement belongs on the server or its proxy.
A client flag such as Bazel's `--noremote_upload_local_results` (the flag defaults to `true`) is advice from the machine you are worried about, so use it for ergonomics and never as the control.
The Bazel caching page tells you to take care who can write to the remote cache and says you may want only your CI system to be able to write.
Block `build.bazel.remote.execution.v2.ActionCache/UpdateActionResult` and the CAS write methods for every identity except the audited CI workers.
Authenticate those identities with client certificates (Bazel takes `--tls_client_certificate` and `--tls_client_key`).

```bash
# Client side, in .bazelrc, for developer and pull-request configurations:
build:dev --noremote_upload_local_results
```

**Check:** an unprivileged identity that calls `UpdateActionResult` receives gRPC status `PERMISSION_DENIED` (code 7).

### Step R2: Move to a Fresh Cache Namespace

Deleting millions of records from a distributed store is slow and races with writers.
Changing what goes into every key is fast.
The Remote Execution API has two purpose-built knobs:
- `Action.salt`: the proto describes it as placing an `Action` in a separate cache namespace, and names disowning results poisoned by buggy software or tool failures as a use.
  Whether your client exposes it is a client and server question; check it before an incident.
- The instance name: Bazel's `--remote_instance_name` sets `instance_name`, and most servers keep a separate cache per instance.

```bash
# Bazel client, if your server partitions its caches by instance name:
build --remote_instance_name=main-rev2
# Bazel can also add a platform property to every action, which changes every key.
# The property name is a convention between you and your server, not part of the API:
build --remote_default_exec_properties=cache-silo-key=rev2
```

For one entry rather than a namespace, the REAPI has a targeted tool: `ExecuteRequest.skip_cache_lookup` forces a fresh execution and the new result SHOULD overwrite the cached entry, which the proto names as a way to replace entries that reference lost outputs or are poisoned.
Use it to repair a known set of bad actions, and use the namespace rotation when you cannot enumerate them.

Do not rely on `--action_env=CACHE_BUSTER=...` for a cache-wide flush.
Bazel documents `--action_env` as the environment available to actions in the target configuration, so actions in other configurations and actions that do not use the environment are not necessarily affected.
The Bazel caching page itself says to "create a clean cache after a cache was poisoned", which is the intent of rotating the namespace.
**Check:** after the change, a clean build reports no remote hits for the first build of each action and then fills the new namespace.

### Step R3: Purge Corrupted Blobs and Results

REAPI defines no delete call: the `ActionCache` service has `GetActionResult` and `UpdateActionResult`, and the CAS has find, read, update, and tree operations.
Removal and eviction are implementation features, so use your server's administrative interface, and record the Action and blob digests from the incident log before you start.
Because a poisoned `ActionResult` points at poisoned blobs, rotate the namespace (R2) first and purge afterward as housekeeping.

**Check:** `GetActionResult` for a purged digest returns `NOT_FOUND` (code 5).

### Step R4: Reset Local Runner Scratch State

A scratch directory outlives its process; a mount namespace does not.
Remove only your own stale scratch directories, with an age bound, so you cannot hit a live build on a shared host.

```bash
find /tmp -maxdepth 1 -name 'sandbox_*' -user "$(id -un)" -mmin +120 -exec rm -rf -- {} +
```

**Check:** `ls -d /tmp/sandbox_* 2>/dev/null | wc -l` prints the number of live builds, usually 0 on an idle runner.
Namespace mounts disappear with the last process in the namespace, so an empty `findmnt | grep sandbox` is expected for `bwrap`; a persistent entry means a mount was made in the host namespace and needs `umount`.
If Bazel's `--sandbox_debug` was left on, its kept sandbox roots also accumulate and fill the disk, per the sandboxing page.

## Failure Modes of the Procedure

| Failure | How it shows up | Root cause | Recovery |
| :--- | :--- | :--- | :--- |
| `Cache hit rate collapses on a new machine or directory` | Every action misses despite an identical commit | Absolute paths or host variables in argv or environment, or a different compiler in the key | Diff the two action keys' inputs (Step 7): command, environment, input root, toolchain. Add `-ffile-prefix-map`, fix `PATH`, pin the toolchain |
| `Stale hit after a compiler change` | The cache serves objects built by the old compiler | The action key did not include the toolchain | Put the compiler and sysroot in the input tree or platform, and rotate the namespace (R2) |
| `Undeclared header compilation failure` | Builds on the host, fails in the sandbox with `fatal error: foo.h: No such file or directory` | A header is missing from the declared inputs | Declare it in the rule; never disable the sandbox |
| `Bitwise diff in Python .pyc files` | Two runners differ in `.pyc` members | `py_compile` got an absolute scratch path and no `dfile` | Pass a canonical `dfile` (measured above) |
| `Bitwise diff in archives` | Member headers differ in time, uid, gid, or order | Archiver ran in a mode that records them, or members were not sorted | Use `ar` deterministic mode, fixed mtimes (`SOURCE_DATE_EPOCH`), and sorted member lists (Step 3.4) |
| `Unshare operation not permitted` | `unshare: unshare failed: Operation not permitted` | User namespaces are disabled or restricted by sysctl or AppArmor | Check `user.max_user_namespaces` and the AppArmor restriction in Prerequisites |
| `EUSERS from clone or unshare` | Sandbox creation fails inside a sandbox | The 32-level user namespace nesting limit | Flatten the nesting: do not run a sandboxing build tool inside another namespace sandbox |
| `gRPC RESOURCE_EXHAUSTED: message too large` | Upload fails on a large blob | A blob or batch exceeds the gRPC message limit | Send large blobs through ByteStream, and honor `max_batch_total_size_bytes` from `GetCapabilities` |
| `Action Cache poisoning incident` | A wrong binary is served to the fleet | A workstation or compromised node could write to the cache | R1 to R3; restrict writes to audited CI workers |
| `Network access timeout in sandbox` | A build script hangs fetching a package | The action tries an undeclared fetch inside an unshared network namespace | Vendor dependencies and pass `--frozen` and `--offline` |
| `Network access succeeds in the sandbox` | A fetch works in CI but fails in a stricter environment | Bazel's `--sandbox_default_allow_network` is `true` by default | Set it to false (or use `bwrap --unshare-net`) and vendor the dependencies |
| `Absolute path escapes the sandbox` | An action reads a host file that no input declares and the build still succeeds | The sandbox is a scratch directory, not a mount namespace (Pass 4, exit 0) | Run actions under `linux-sandbox` or `bwrap` with an allowlist of bind mounts |
| `Silent downgrade to an unsandboxed run` | Sandbox errors disappear and builds get faster | A nested or unsupported environment made the build tool fall back to `processwrapper-sandbox` or `local` | `--spawn_strategy=sandboxed` makes the fallback to `local` an error; `--spawn_strategy=linux-sandbox` also rules out the `processwrapper-sandbox` fallback (sandboxing page) |
| `Cache poisoning by a concurrent edit` | A stored result does not match its inputs | A source file changed while the action ran | The caching page names `--experimental_guard_against_concurrent_changes` and says it will be on by default in a future release; the reference lists `--guard_against_concurrent_changes` (default `lite`), so use the name your version accepts, and avoid editing sources during a build |

## Pitfalls

> [!warning] Dynamic paths in Python code objects
> `py_compile.compile` records `co_filename` as the path you pass, unless `dfile` overrides it.
> A build tool that passes an absolute scratch path therefore embeds that path, and two runners at `/tmp/runner_A` and `/tmp/runner_B` produce different `.pyc` bytes even under PEP 552 checked-hash mode.
> Measured above: `host_path_in_pyc=True` for the absolute-path case and `False` with a canonical `dfile`.

> [!warning] A remap flag that nothing exercises
> Without `-g`, the lab's object files were byte-identical across directories with no prefix map at all, because the objects carried no path.
> A reproducibility test that only builds such objects passes whether or not the flag is present, so a flag can be dropped from a build file without any test noticing.
> Keep a negative control, as Pass 3 does, or compile with `-g` in the check.

> [!warning] A cache hit can hide non-determinism
> A warm cache returns the stored bytes, so Pass 2 passes even if the build is non-deterministic.
> The defect surfaces when a second runner with its own cache builds the same action, which is why the reproducibility check (Pass 3) uses separate caches.

> [!warning] Asymmetric caching and developer write access
> Allowing developer laptops or pull-request runners to write to the shared Action Cache lets one compromised machine publish a result under the action key of a trusted commit.
> Every later build of that action then downloads the bad output.
> Make developer and pull-request identities read-only on the server, and let only protected CI builders on merged commits write.

> [!warning] Leaking `__DATE__` and `__TIME__`
> The macros expand to the wall-clock time at compile time, so two builds a second apart differ.
> `SOURCE_DATE_EPOCH` fixes them in GCC 13.3.0 and Clang 18.1.3 (measured).
> To forbid them instead, use `-Werror=date-time`.
> Redefining them with `-D__DATE__=...` triggers a builtin-macro redefinition warning unless you add `-Wno-builtin-macro-redefined`.

> [!warning] Directory iteration order in archive creation
> The order in which `readdir` returns names is unspecified by POSIX and differs by filesystem.
> Sort file lists explicitly (`LC_ALL=C sort`) before giving them to `tar`, `zip`, or `ar`, or use tooling that sorts internally.

> [!warning] Build without the Bytes and blob eviction
> Build without the Bytes keeps intermediate outputs only in the CAS.
> If the CAS evicts a blob while the `ActionResult` that references it stays in the Action Cache, a consumer finds a result that points at nothing.
> The REAPI proto asks servers to keep referenced blobs available (SHOULD), so align the two retention policies.
> Bazel documents `--rewind_lost_inputs` (default true, action rewinding to recover from lost inputs) and `--experimental_remote_cache_eviction_retries` (default 5, each retry under a new invocation id), and `--experimental_remote_cache_lease_extension` (default false) to extend output leases with `FindMissingBlobs`; none of these was exercised here, so test a deliberate eviction on your version before depending on them.

> [!warning] Cross-architecture comparison
> Two runners compare only if they build the same target on the same pinned toolchain.
> An AMD64 build and an ARM64 build of one source differ in every instruction, so their digests never match and prove nothing.

> [!warning] A sandbox that is a policy, not a boundary
> Bubblewrap's own README says protection is determined entirely by the arguments you pass.
> A bound D-Bus socket, a writable bind of the home directory, or a missing `--unshare-net` each turn a sandbox into a decoration.
> Review the argument list as a security artifact, and keep it in version control next to the toolchain pin.

> [!warning] Non-hermetic targets that stay cached
> Bazel does not track tools outside the workspace (per its caching page), so a target that shells out to a system binary produces a result keyed on nothing about that binary.
> Tag such targets `no-remote-cache` until they are made hermetic, rather than leaving a wrong-hit hazard in the shared cache.

## At Scale

At 1,000 to 50,000 engineers, hermeticity and remote caching shift from a developer convenience to shared infrastructure with an attack surface.

```mermaid
flowchart TD
    Dev["Developer workstations<br/>read-only identities"] -->|read| Proxy["Authenticating gRPC proxy<br/>mTLS, per-method access control"]
    CI["Protected CI cluster<br/>write identities"] -->|read and write| Proxy

    Proxy --> Auth{"Identity and ACL<br/>write authorized?"}
    Auth -->|Read-only| AC_Read["Action Cache<br/>GetActionResult"]
    Auth -->|Read-only| CAS_Read["CAS<br/>BatchReadBlobs, ByteStream"]
    Auth -->|Write authorized| AC_Write["Action Cache<br/>UpdateActionResult"]
    Auth -->|Write authorized| CAS_Write["CAS<br/>BatchUpdateBlobs, ByteStream"]

    subgraph DualRunner["Two-runner double-execution gate"]
        Runner1["Build cluster 1<br/>pinned toolchain, operator A"] --> DigestA["Output digest A"]
        Runner2["Build cluster 2<br/>same pinned toolchain, operator B"] --> DigestB["Output digest B"]
        DigestA --> Compare{"Digest A == Digest B?"}
        DigestB --> Compare
        Compare -->|Match| Promote["Promote ActionResult to the trusted cache"]
        Compare -->|Mismatch| Quarantine["Quarantine the action and alert"]
    end
```

### Remote execution and caching architecture

A production REAPI deployment usually splits into two tiers:
1. Regional caching proxies near developers, which keep hot CAS blobs on fast local disks and cut cross-region traffic.
   The reduction is workload dependent, so measure your own hit rate and bytes served before sizing them.
2. A central storage and execution cluster, such as Buildbarn, Buildfarm, bazel-remote, or a commercial service, holding the CAS on object or block storage and the Action Cache in a low-latency key-value store.

Capacity levers the protocol gives you: blob compression (`supported_compressors` in `CacheCapabilities`, and Bazel's `--remote_cache_compression` with zstd), content-defined chunking for large blobs (`FastCdc2020Params`, recommended average chunk 512 KiB), and `max_cas_blob_size_bytes` to bound what a server accepts.
Each has a client and server compatibility requirement, so read `GetCapabilities` before enabling one.

### Action Cache poisoning and asymmetric trust

- Developer workstations are untrusted for writes: they read the cache and never publish.
- Pull-request runners are untrusted for writes, since they build code that has not been reviewed.
- Release runners on merged commits are trusted, authenticated with client certificates, and are the only writers.
- Enforcement lives in the proxy or server, because a client flag is controlled by the client.
- The Bazel docs state the stake directly: a bad entry in a shared cache affects every developer on the project.

### Bandwidth economics of Build without the Bytes

Intermediate objects stay in the CAS, remote workers read them over the datacenter network, and developers download only the top-level outputs or test logs.
Bazel's default `--remote_download_outputs=toplevel` already does this for top-level targets, and `minimal` goes further.
The savings depend on the graph, so measure bytes downloaded per build before and after rather than quoting a percentage.
The costs are a hard dependency on CAS retention, and local fallback or IDE tooling that suddenly needs the bytes (`--remote_download_regex` selects files to fetch).

### Sandboxing overheads and filesystem virtualization

- Per-action sandbox setup costs process creation, mount setup, and teardown; for tiny actions it can rival the compiler's own time.
  Measure it on your hardware with a trivial action before choosing a sandbox tier.
  The Bazel sandboxing page itself offers `--reuse_sandbox_directories` to mitigate setup and teardown cost.
- The Bazel sandboxing page says that on Linux sandboxed builds are rarely more than a few percent slower, that the cost depends on the shape of the build and the host OS, and that sandboxing effectively disables any cache the tool itself keeps.
  Persistent workers amortize start-up for long-lived tools, at the price of a weaker isolation boundary between requests; the page notes workers run in a generic sandbox only when `--worker_sandboxing` is passed.
- Populating a sandbox with thousands of inputs by copy or symlink is metadata heavy; overlay or FUSE based population exists to avoid it, with its own failure modes.

### Two-runner double-execution auditing

For high-integrity releases, build each release action on two independently operated clusters with the same pinned toolchain content, and promote the result only if the digests are equal.
This detects non-determinism and a compromise that affects only one cluster or one operator.
It does not detect a compromise present in the pinned toolchain itself; the technique for that is diverse double-compiling (Wheeler), which compares the output of an independent compiler's build of the compiler.
Compare the policy against [[Reproducible-Builds-as-a-Security-Control]] and the provenance levels in [[SLSA-Framework-Build-and-Source-Tracks]].

### Decision rules

| Situation | Choose |
| :--- | :--- |
| A few hundred actions, one language, trusted developers | Scratch-directory sandbox plus a read-write cache on CI only |
| Untrusted code or third-party build scripts | Namespace sandbox with no network (`linux-sandbox`, `bwrap`) |
| Compliance asks for independent rebuilds | Two-runner gate on release actions only, not on every developer build |
| Hit rate falls on new machines | Diff action keys first; fix paths and toolchain before buying more cache |
| Cache write credentials may have leaked | R1, then rotate the namespace (R2), then purge |
| Cross-compiling or several target architectures | Declare a sysroot per target ([[Cross-Compilation-and-Sysroots]]) and compare only like with like |
| Tree not yet hermetic | Tag offenders `no-remote-cache`, migrate target by target ([[Migrate-a-Polyglot-Codebase-to-Hermetic-Builds]]) |

## Practice Drill

> [!tip] Practice Drill: Break the hermetic seal and detect the leak
> Copy `code/11-Arena-and-Capstones/capstone_hermetic_monorepo/` to a scratch directory on a host with docker, or on a Linux host.
> Run `bash run.sh` on Linux, or `make verify LAB=11-Arena-and-Capstones/capstone_hermetic_monorepo/` from `code/` elsewhere, and confirm that every pass prints as in the verified output.
> Then predict each symptom before you make each change (the predictions below come from reading `runner.py`, not from runs):
> 1. Break path remapping: in `run_pipeline`, make `remap_flags` always an empty list.
>    Passes 1 and 2 still succeed, because one runner is always self-consistent.
>    Pass 3 prints `MISMATCH` for `matrix.o` and `worker_node` but not for `analytics_service.pyz`, and the script ends with `FAILED` and a nonzero exit.
>    Locate the leaked path with the `strings -a` and `readelf --debug-dump=info` commands from Step 3.
> 2. Break the canonical dfile: in `make_zipapp_handler`, make `kwargs` always `{}`.
>    Only `analytics_service.pyz` mismatches.
>    Compare the two archives' `.pyc` members and find the host path in `co_filename`.
> 3. Break timestamp clamping: add `import time` (the runner does not import it), replace `fixed_time` with `time.gmtime()[:6]`, and add `time.sleep(3)` between the two runners in `run_cross_runner`, since ZIP times have a 2-second resolution.
>    The archive digests now differ, because the member times differ between runners.
>    Pass 2 still passes: the warm cache returns the stored bytes, which is the "cache hides non-determinism" pitfall.
> 4. Break input declaration: remove `pkg/core_math/include/matrix.h` from the `worker_node.link` inputs while the file stays on disk.
>    The run dies with `KeyError: 'output_files'`, because a failed action returns its exit code and stderr instead of outputs.
>    Print `res_3["stderr"]` to see `matrix.h: No such file or directory`.
> 5. Predict the Pass 4 result for an action that reads `/etc/hostname` by absolute path.
>    It will succeed, for the same reason the absolute-path run in Pass 4 exits 0.
>    Then run the same binary under the `bwrap` command in Step 2, with `/etc` not bound, and explain the difference.
> 6. Put the toolchain into the key: change the compiler fingerprint to a constant, upgrade or swap the compiler, and predict whether Pass 2 notices.
>    It will not, which is the "Stale hit after a compiler change" failure; restore the fingerprint and confirm the key changes.
> 7. Revert every change and confirm the output matches the recording again.
> Target completion time: 45 minutes.

## Interview Questions

> [!question] L5
> What is the architectural difference between the CAS and the Action Cache in the Remote Execution API?
>
> > [!success]- Answer
> > The CAS is an immutable blob store addressed by digest, where a digest is a hash plus a size, and the server advertises which hash functions it supports (SHA-256 and BLAKE3 are two of the enum values).
> > A client that downloads a blob recomputes its digest and so proves the content is what was named.
> > The Action Cache is a mutable map from the digest of an `Action` message to an `ActionResult`.
> > The `Action` message holds the command digest, the input root digest, a timeout, `do_not_cache`, an optional salt, and platform properties; the `Command` holds the arguments, environment, and output paths.
> > Nothing lets a reader verify that an `ActionResult` came from running that action, so the AC needs write authorization and trust, while the CAS needs only digest checks.
> > Cache poisoning is therefore an Action Cache problem, and the result's blobs are poisoned only by reference.

> [!question] L5
> Why does `SOURCE_DATE_EPOCH` exist, and which tools honor it?
>
> > [!success]- Answer
> > It is a convention from the Reproducible Builds project: an integer Unix time that tools use instead of the current time.
> > The spec says consumers MUST use it for embedded timestamps in place of the current time, MUST use a timestamp no later than it for build-specific timestamps that are not the current time (clamping), and MUST NOT unset it for child processes.
> > In this lab GCC 13.3.0 and Clang 18.1.3 both replaced `__DATE__` and `__TIME__` with the given epoch, and Python's `py_compile` switches its default from timestamp to checked-hash mode when it is set.
> > Many packaging tools read it too, but tools such as GNU `tar` and `zip` do not read it themselves: you pass the value explicitly (for example `tar --mtime=@$SOURCE_DATE_EPOCH --sort=name`).
> > The variable is not part of POSIX.

> [!question] L5
> What does `bwrap --unshare-all` do, and what is easy to misread about it?
>
> > [!success]- Answer
> > It is currently equivalent to `--unshare-user-try --unshare-ipc --unshare-pid --unshare-net --unshare-uts --unshare-cgroup-try`.
> > The easy misreads are two.
> > First, the user and cgroup namespaces are "try" variants, so on a host that cannot create them the command still runs with less isolation, while a failure to create the network namespace is an error.
> > Second, unsharing namespaces gives no filesystem policy: you still have to bind-mount an allowlist, since bubblewrap's protection is determined entirely by the arguments you pass.

> [!question] L6
> Predict the output: a build compiles `calculator.py` with `py_compile.compile(path, invalidation_mode=PycInvalidationMode.CHECKED_HASH)` and passes the absolute path of the file.
> Runner A builds under `/home/ci/runner1/workspace`, and Runner B under `/home/ci/runner2/workspace`.
> Will `cmp` report the two `.pyc` files as identical?
>
> > [!success]- Answer
> > No: `cmp` reports a difference and exits with status 1.
> > Checked-hash mode replaces the source mtime with a SipHash of the source in the 16-byte header, so the header is identical on both runners.
> > The marshalled code object still holds `co_filename`, which `py_compile` sets to the path it was given, so Runner A's file contains `/home/ci/runner1/...` and Runner B's contains `/home/ci/runner2/...`.
> > The measurement above shows `host_path_in_pyc=True` for this case and `False` once `dfile="app/calculator.py"` is passed.
> > If the tool passed a relative path, `co_filename` would be that relative path and the files would match, which is why the bug appears only when the build system changes how it invokes the compiler.

> [!question] L6
> Debug this scenario: a C++ monorepo compiles with `-O2 -g -ffile-prefix-map=$(pwd)=/workspace`.
> A laptop and a CI container build `app.o` from the same commit, and the hashes differ.
> `diffoscope` shows identical `.text` and differences only in `.debug_info`.
> What do you check, and how do you fix it?
>
> > [!success]- Answer
> > `-ffile-prefix-map` already covers the compilation directory (the lab shows `DW_AT_comp_dir` as `/workspace`), so a leaked working directory is not the first suspect.
> > Dump the differing attributes with `readelf --debug-dump=info app.o | grep -E 'DW_AT_(name|comp_dir|producer)'` on both objects and diff them.
> > The usual causes are:
> > 1. Paths outside `$(pwd)`: headers or sources under a home directory, a package cache, or a different sysroot.
> >    A prefix map rewrites only paths that start with its `OLD`, so add another `-ffile-prefix-map` for each such root, or declare those files inside the workspace.
> > 2. A different compiler build: `DW_AT_producer` carries the compiler version string, and `.comment` carries it too.
> >    Pin the toolchain so both environments run the same binary, and put its identity in the action key.
> > 3. Different command-line spelling: some compilers record switches in `DW_AT_producer`, so two spellings of one flag set can differ.
> > The fix is a pinned toolchain and sysroot as declared inputs, a prefix map per external root, and the diff check above as a CI step.

> [!question] L6
> Why must a build system isolate the network namespace during action execution, and what breaks without it?
>
> > [!success]- Answer
> > Without it, an action can open sockets to the Internet or internal services.
> > A `setup.py`, `build.rs`, or CMake script that downloads a dependency then pulls undeclared bytes.
> > That breaks reproducibility, since the registry can change or disappear.
> > It also poisons the cache: the key covers only the declared inputs, while the output depends on the downloaded bytes, so one cache entry can be wrong for another machine.
> > And it exposes the environment and credentials to any code the build runs.
> > A fresh network namespace has no interface but a loopback, so every dependency must be declared and staged as an input.
> > Note that Bazel's `--sandbox_default_allow_network` defaults to `true`, so "sandboxed" in Bazel does not by itself mean "offline".

> [!question] L7
> Design an Action Cache for 20,000 engineers that prevents cache poisoning and keeps the hit rate high on clean checkouts.
>
> > [!success]- Answer
> > 1. Identity-based writes, enforced on the server: developers and pull requests read, only protected CI on merged commits writes, with the check in the proxy by method (`UpdateActionResult`, CAS writes) and by certificate identity.
> >    Client flags such as `--noremote_upload_local_results` are a convenience.
> > 2. Keys that include everything that affects the output: command, full sanitized environment, input root, and a pinned toolchain and sysroot, so a hit is correct and machines agree on keys.
> > 3. Regional caching proxies in front of a central CAS and Action Cache, sized from measured hit rates rather than assumed ones.
> > 4. Build without the Bytes with `--remote_download_outputs=toplevel` or `minimal`, plus retention policies that keep referenced blobs as long as their results.
> > 5. A namespace-rotation procedure rehearsed in advance (`Action.salt` or instance name), so an incident needs a configuration change instead of a database purge.
> > 6. A reproducibility monitor: rebuild a sample of released actions on a second cluster and alert on digest mismatch.
> > Hit rate then comes from key stability, so the first diagnostic for a drop is a diff of two actions' keys.

> [!question] L7
> Explain how Build without the Bytes works in Bazel and REAPI, and what failure modes it introduces.
>
> > [!success]- Answer
> > In a standard remote build the client downloads every output.
> > With Build without the Bytes, the client receives the `ActionResult` metadata (paths, sizes, digests) and downloads only what `--remote_download_outputs` requires: `toplevel` fetches the outputs of the requested targets, `minimal` fetches only what local actions need, and `all` fetches everything.
> > Downstream remote actions read intermediate blobs directly from the datacenter CAS.
> > Failure modes:
> > 1. Retention: if the CAS evicts a blob that a cached `ActionResult` still references, a consumer finds a dangling result.
> >    The REAPI proto says servers SHOULD keep referenced blobs available; Bazel's lost-input rewinding is the client-side recovery, and you should test it on your version.
> > 2. Local fallback: when remote capacity runs out and an action runs locally, its inputs must be downloaded first, which causes a burst of traffic.
> > 3. Tooling that needs files on disk, such as language servers and debuggers, needs `--remote_download_regex` or a separate target that materializes the files.

> [!question] L7
> Debug this: a team adds Rust crates and finds that two CI runners agree on every C++ object but disagree on a Rust `.rlib`, even with `--remap-path-prefix=$(pwd)=/workspace`.
> What do you suspect, and how do you narrow it?
>
> > [!success]- Answer
> > Suspect scope and metadata.
> > The rustc book says the narrower `--remap-path-scope` values do not apply to metadata, that only `all` remaps metadata and only on a best-effort basis, and that the replacement is textual with the last matching prefix winning.
> > So check that the scope is `all` (the default) and that no earlier `RUSTFLAGS` or `--remap-path-scope` setting narrowed it, and check that registry and vendored-source paths outside `$(pwd)` have their own prefix mapping.
> > Narrow it with diffoscope on the two `.rlib` files: it unpacks the `ar` archive, so the differing member and then the differing section name the leaked path.
> > Also confirm `--frozen` was passed and the crates were vendored: a different resolved version is a content difference no flag can remove.

> [!question] L8+
> How would you give strong evidence, to an auditor, that production binaries were not altered by a compromised compiler or build host, without giving up remote caching?
>
> > [!success]- Answer
> > Absence of a backdoor cannot be proven by this method; the goal is to raise the cost of an attack and make a successful one detectable.
> > 1. Pin the toolchain by content and declare it as an input, so the key and the build depend on exactly one compiler binary and sysroot.
> > 2. Rebuild every release action on a second cluster with different operators, hardware, and kernel, and promote only when the digests are equal.
> >    Do not compare across architectures: different instruction sets always produce different bytes.
> > 3. For the compiler itself, use diverse double-compiling (Wheeler): build the compiler's source with an independent compiler and check the result against the shipped binary, which is the technique aimed at the "trusting trust" attack.
> > 4. Publish signed provenance for each release action (in-toto or SLSA attestations, signed with keyless Sigstore or a managed key) recording the input root digest, the command, the toolchain digest, and the output digest.
> > 5. Keep caching for development, and let only the gated release path write the trusted cache.
> > What this establishes: independent builders agreed on the bytes.
> > What it does not establish: that the shared source, the pinned toolchain, or the build recipe is free of a defect or backdoor.
> > SLSA (v1.0 and v1.2 both) has Build levels 0 to 3 and does not make reproducible builds a requirement of any of them, so reproducibility is an additional control rather than a SLSA level.

> [!question] L8+
> Your organization's hit rate is 40 percent, and leadership proposes doubling the cache cluster.
> What is your response, and what evidence would change your mind?
>
> > [!success]- Answer
> > Do not buy capacity before establishing whether the misses are capacity misses or key misses.
> > A key miss is an action whose key differs between two machines for the same commit, and no amount of storage fixes it.
> > Run Step 7 on a sample of missing targets from two machines: if the diffs show absolute paths, host environment variables, or unpinned toolchains, the fix is hermeticity work, and it is cheaper than the cluster and also improves correctness.
> > A capacity miss shows up as a `NOT_FOUND` for a key that was uploaded earlier, so compare upload history to lookups and check the eviction policy and blob retention.
> > Evidence that would change my mind: a high share of lookups for keys that existed and were evicted, or growth in the working set faster than retention.
> > Either way, state the hit rate per action class and per configuration, since a pooled number hides a single non-hermetic rule that dominates the misses.

## Further Reading

- Bazel Remote APIs Working Group, remote_execution.proto, https://github.com/bazelbuild/remote-apis/blob/main/build/bazel/remote/execution/v2/remote_execution.proto.
  The authority on `Action`, `Command`, `Directory`, `Digest` encoding rules, `salt`, chunking, the digest function numbers, and the cache-lifetime wording.
- Google, google/bytestream/bytestream.proto, https://github.com/googleapis/googleapis/blob/master/google/bytestream/bytestream.proto.
  The streaming protocol REAPI uses for blobs too large for a batch call.
- The Bazel Authors, Sandboxing, https://bazel.build/docs/sandboxing.
  The sandbox tiers and the fallback rule this note maps the lab and the `bwrap` step onto.
- The Bazel Authors, Remote Caching, https://bazel.build/remote/caching.
  What is cached, read-only caches, the `no-remote-cache` tag, and the HTTP protocol shape.
- The Bazel Authors, Command-Line Reference, https://bazel.build/reference/command-line-reference.
  Defaults for the remote cache and sandbox flags quoted in this note.
- Containers Project, bubblewrap, https://github.com/containers/bubblewrap.
  The unprivileged sandbox builder; its README and manual source are the source for the flags used in Step 2 and for its security caveats.
- Michael Kerrisk et al., user_namespaces(7), https://man7.org/linux/man-pages/man7/user_namespaces.7.html.
  Capabilities, mapping files, the nesting limit, and the rules that make unprivileged sandboxes possible.
- Reproducible Builds Project, SOURCE_DATE_EPOCH specification, https://reproducible-builds.org/specs/source-date-epoch/.
  The definition of the variable and its rules for producers and consumers.
- Reproducible Builds Project, Archive metadata, https://reproducible-builds.org/docs/archives/.
  Deterministic tar, zip, gzip, cpio, and ar recipes.
- Benjamin Peterson, PEP 552 - Deterministic pycs, https://peps.python.org/pep-0552/.
  The hash-based `.pyc` header format and its flag bits.
- GCC documentation, https://gcc.gnu.org/onlinedocs/gcc/.
  `-ffile-prefix-map`, `-frandom-seed`, `-Wdate-time`, and the `SOURCE_DATE_EPOCH` behavior.
- The Rust Project Developers, The rustc book: Remap source paths, https://doc.rust-lang.org/rustc/remap-source-paths.html.
  The `--remap-path-prefix` and `--remap-path-scope` semantics, including the metadata limits.
- Diffoscope, https://diffoscope.org/.
  Recursive comparison of archives, ELF files, and `.pyc` files, for diagnosing a mismatch.
- SLSA Project, SLSA v1.2 Build track basics, https://slsa.dev/spec/v1.2/build-track-basics.
  What each Build level promises, and where reproducible rebuilds appear in the text.
- SLSA Project, SLSA v1.0 Levels, https://slsa.dev/spec/v1.0/levels.
  The earlier levels page that sibling notes cite (marked retired in favor of v1.2).
- David A. Wheeler, Countering Trusting Trust through Diverse Double-Compiling, https://dwheeler.com/trusting-trust/.
  The technique for checking a compiler binary against its source.
- Andrey Mokhov, Neil Mitchell, and Simon Peyton Jones, Build Systems a la Carte, Journal of Functional Programming, 2020.
  The scheduler and rebuilder taxonomy behind content-addressed caching.
- Titus Winters, Tom Manshreck, and Hyrum Wright, Software Engineering at Google, O'Reilly Media, 2020.
  Build hermeticity and distributed builds at scale.

## Related

- Prerequisites: [[Hermetic-and-Reproducible-Builds]], [[Sandboxing-and-Hermetic-Execution-Internals]], [[Remote-Execution-API-and-Remote-Caching]], [[Bazel-Skyframe-Bzlmod-and-Execution-Model]], [[Compiler-Caches-ccache-and-sccache]]
- Next: [[Capstone-PubGrub-Dependency-Resolver]]
- See also: [[Drill-Build-Systems-Hunt-Non-Determinism-with-Diffoscope]], [[Diagnose-Bazel-and-Buck2-Cache-Misses]], [[Reproducible-Builds-as-a-Security-Control]], [[SLSA-Framework-Build-and-Source-Tracks]], [[Cross-Compilation-and-Sysroots]], [[Migrate-a-Polyglot-Codebase-to-Hermetic-Builds]], [[Build-System-Theory-Schedulers-and-Rebuilders]], [[Capstone-Polyglot-Packaging-and-Release-Pipeline]], [[02-Programming-Languages/C++/CPP_Zero_to_Godhood/manuscript/10-part-compilation/39_build_systems_and_modules|39_build_systems_and_modules]]
- Lab: `code/11-Arena-and-Capstones/capstone_hermetic_monorepo/` (requires: linux)
