---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "Daniel Holth, PEP 427: The Wheel Binary Package Format 1.0, Python Enhancement Proposals, 2012, https://peps.python.org/pep-0427/"
  - "Nathaniel J. Smith and Thomas Kluyver, PEP 600: Future manylinux Platform Tags for Portable Linux Built Distributions, Python Enhancement Proposals, 2019, https://peps.python.org/pep-0600/"
  - "Tzu-ping Chung, PEP 656: Platform Tag for Linux Distributions Using Musl, Python Enhancement Proposals, 2021, https://peps.python.org/pep-0656/"
  - "Martin von Loewis, PEP 384: Defining a Stable ABI, Python Enhancement Proposals, 2009, https://peps.python.org/pep-0384/"
  - "Petr Viktorin and Nathan Goldbaum, PEP 803: abi3t - Stable ABI for Free-Threaded Builds, Python Enhancement Proposals, 2026, https://peps.python.org/pep-0803/"
  - "Sam Gross, PEP 703: Making the Global Interpreter Lock Optional in CPython, Python Enhancement Proposals, 2023, https://peps.python.org/pep-0703/"
  - "Donald Stufft, PEP 592: Adding Yank Support to the Simple API, Python Enhancement Proposals, 2019, https://peps.python.org/pep-0592/"
  - "William Woodruff, Facundo Tuesca, and Dustin Ingram, PEP 740: Index support for digital attestations, Python Enhancement Proposals, 2024, https://peps.python.org/pep-0740/"
  - "Python Packaging Authority, PyPI Documentation: Trusted Publishers and Yanking a Release, docs.pypi.org, 2026, https://docs.pypi.org/trusted-publishers/"
  - "Rust Project, RFC 3691: Security Improvements for CI Publishing to crates.io, rust-lang/rfcs, 2024, https://rust-lang.github.io/rfcs/3691-trusted-publishing-cratesio.html"
  - "Rust Project, crates-io-auth-action README, rust-lang/crates-io-auth-action, 2026, https://github.com/rust-lang/crates-io-auth-action"
  - "Rust Project, The Cargo Book: Rust Version, cargo publish, cargo yank, 2026, https://doc.rust-lang.org/cargo/reference/rust-version.html"
  - "JFrog, Conan 2 Documentation: package_id and global.conf (core.package_id), docs.conan.io, 2026, https://docs.conan.io/2/reference/binary_model/package_id.html"
  - "Kitware, CMake Documentation: SOVERSION, CMP0042, GenerateExportHeader, CMakePackageConfigHelpers, 2026, https://cmake.org/cmake/help/latest/prop_tgt/SOVERSION.html"
  - "PyO3 Project, The PyO3 Guide 0.30.1: Building and Distribution (abi3, abi3t, extension-module), 2026, https://pyo3.rs/main/building-and-distribution.html"
  - "PyO3 Project, maturin User Guide: Bindings and Distribution, 2026, https://www.maturin.rs/distribution.html"
  - "Python Packaging Authority, cibuildwheel Documentation: Options and FAQ (Building Rust wheels), 2026, https://cibuildwheel.pypa.io/en/stable/faq/"
  - "Python Packaging Authority, auditwheel manylinux-policy.json, pypa/auditwheel, 2026, https://github.com/pypa/auditwheel/blob/main/src/auditwheel/policy/manylinux-policy.json"
  - "Python Packaging Authority, abi3audit README, pypa/abi3audit, 2026, https://github.com/pypa/abi3audit"
  - "Python Software Foundation, Status of Python Versions, Python Developer's Guide, 2026, https://devguide.python.org/versions/"
  - "Sigstore Project, Sigstore Documentation: Fulcio, Rekor, Bundle Format, and Cosign, Linux Foundation, 2026, https://docs.sigstore.dev/"
  - "Hayden Blauzvern, Rekor v2 GA - Cheaper to run, simpler to maintain, Sigstore Blog, 2025, https://blog.sigstore.dev/rekor-v2-ga/"
  - "Sigstore Project, Cosign Releases (v3.1.6), 2026, https://github.com/sigstore/cosign/releases"
  - "Sigstore Project, Cosign README and cosign verify-blob reference, 2026, https://github.com/sigstore/cosign"
  - "OpenVEX Project, OpenVEX Specification v0.2.0, 2023, https://github.com/openvex/spec/blob/main/OPENVEX-SPEC.md"
  - "OpenSSF, Supply-chain Levels for Software Artifacts (SLSA) v1.2 Build Requirements, 2026, https://slsa.dev/spec/v1.2/build-requirements"
  - "SLSA Framework, slsa-github-generator README and generic generator documentation, 2025, https://github.com/slsa-framework/slsa-github-generator"
  - "GitHub, Artifact attestations and actions/attest, 2026, https://docs.github.com/en/actions/concepts/security/artifact-attestations"
  - "GitHub, OpenID Connect reference for GitHub Actions, 2026, https://docs.github.com/en/actions/reference/security/oidc"
  - "CycloneDX Authoring Group and Ecma TC54, ECMA-424: CycloneDX Bill of Materials Specification, 2nd edition, 2025, https://ecma-international.org/publications-and-standards/standards/ecma-424/"
  - "SPDX Project, SPDX Specification 3.0.0 and Overview, Linux Foundation, 2024, https://spdx.dev/about/overview/"
  - "Anchore, Syft: Supported Packages and Catalogers, 2026, https://oss.anchore.com/docs/capabilities/all-packages/"
  - "Jussi Kukkonen, sigstore.dev and Rekor evolution, Sigstore Blog, 2026, https://blog.sigstore.dev/rekor-evolution/"
  - "Seth Larson, Ultralytics Attack Analysis, The Python Package Index Blog, 2024, https://blog.pypi.org/posts/2024-12-11-ultralytics-attack-analysis/"
  - "GitHub Advisory Database, GHSA-mrrh-fwg8-r2c3: tj-actions/changed-files supply chain compromise, GitHub, 2025, https://github.com/advisories/GHSA-mrrh-fwg8-r2c3"
  - "Python Packaging Authority, gh-action-pypi-publish README (trusted publishing, attestations), pypa/gh-action-pypi-publish, 2026, https://github.com/pypa/gh-action-pypi-publish"
  - "GitHub, actions/attest README (permissions, subject-path, subject-checksums), 2026, https://github.com/actions/attest"
  - "GitHub, GitHub-hosted runners reference, GitHub Docs, 2026, https://docs.github.com/en/actions/reference/runners/github-hosted-runners"
  - "PyO3 Project, maturin Changelog (universal2-apple-darwin target), 2026, https://github.com/PyO3/maturin/blob/main/Changelog.md"
  - "Python Packaging Authority, cibuildwheel Options (archs, enable, repair-wheel-command), 2026, https://cibuildwheel.pypa.io/en/stable/options/"
  - "GitHub CLI, gh attestation verify manual, cli/cli, 2026, https://cli.github.com/manual/gh_attestation_verify"
  - "GitHub, OpenID Connect (concepts, example token claims), GitHub Docs, 2026, https://docs.github.com/en/actions/concepts/security/openid-connect"
  - "Kitware, CMake Documentation: Policy CMP0042 (MACOSX_RPATH is enabled by default), 2026, https://cmake.org/cmake/help/latest/policy/CMP0042.html"
  - "JFrog, Conan 2 Documentation: global.conf core.package_id defaults, docs.conan.io, 2026, https://docs.conan.io/2/reference/config_files/global_conf.html"
  - "Sigstore Project, Certificate Authority Overview (Fulcio certificate validity), Linux Foundation, 2026, https://docs.sigstore.dev/certificate_authority/overview/"
  - "Sigstore Project, Sigstore Bundle Format, Linux Foundation, 2025, https://docs.sigstore.dev/about/bundle/"
  - "CycloneDX Project, CycloneDX Specification Overview (current version 1.7), OWASP Foundation, 2025, https://cyclonedx.org/specification/overview/"
  - "Python Packaging Authority, PyPI Documentation: Yanking, docs.pypi.org, 2026, https://docs.pypi.org/project-management/yanking/"
  - "Python Packaging Authority, PyPI Documentation: Adding a Trusted Publisher to an Existing PyPI Project, docs.pypi.org, 2026, https://docs.pypi.org/trusted-publishers/adding-a-publisher/"
  - "SLSA Framework, slsa-github-generator README (maintenance status), 2026, https://github.com/slsa-framework/slsa-github-generator/blob/main/README.md"
---

# Capstone: Polyglot Library Packaging and Release Pipeline

> [!summary] Scope
> This capstone playbook details the construction of a production-grade CI/CD release pipeline shipping a core C++ shared library, a Python extension module with PyO3/maturin, and a published Rust crate from a single Git repository.
> It configures Conan 2 and CMake for native distribution, cibuildwheel for manylinux/musllinux and macOS universal wheels, and dry-run cargo publishing with MSRV checks.
> It integrates end-to-end cryptographic provenance: SPDX/CycloneDX SBOM generation, Cosign keyless signing with Rekor transparency, and GitHub Actions OIDC trusted publishing.

The mechanics of single-architecture wheel construction and ABI boundary rules belong to [[Python-Cross-Platform-Wheel-Pipelines-with-cibuildwheel]] and [[Python-Wheels-Platform-Tags-Manylinux-and-ABI3]].
Crate registry authentication protocols belong to [[Rust-Publishing-Crates-io-Trusted-Publishing-and-Private-Registries]].
The Conan 2 package hash algorithm is detailed in [[Cpp-Conan-2-Architecture-and-Binary-Model]].
Keyless Fulcio certificate issuance is owned by [[Sigstore-Keyless-Signing-Cosign-Fulcio-and-Rekor]].
SBOM and VEX document semantics are owned by [[SBOM-Standards-SPDX-CycloneDX-and-VEX]].
This capstone playbook synthesizes those isolated mechanisms into an end-to-end release pipeline executed from a single polyglot Git repository.

Two boundaries keep this note honest.
The lab runs everything that works on a laptop: the C++ build and its install tree, a Conan package, a Rust crate package and dry-run publish, a PyO3 abi3 wheel with an import test, an SBOM and OpenVEX documents derived from those artifacts, and a key-based cosign bundle with a tamper check.
It cannot run what needs GitHub Actions identity: keyless signing, Rekor entries, SLSA provenance, and trusted publishing.
Those steps are specified here with their exact commands and are marked "not run here".

## Trigger and Symptoms

Activate this playbook when engineering a unified release pipeline for a repository containing native C++, Rust, and Python extension code, or when triaging a broken cross-language release in continuous integration.

Typical triggers:
- Pushing an annotated Git version tag (such as `refs/tags/v1.2.0`) to start multi-platform artifact builds, packaging, and registry publishing.
- Scheduling nightly builds to catch breakage from new compiler, operating system, or Python releases before a tag is cut.
- Executing an emergency security release where patches must reach the C++ library, the Cargo crate, and the PyPI wheels without version drift between them.

Observed symptoms of pipeline defects:
- Linux consumers hit loader failures such as `ImportError: ... version 'GLIBC_2.38' not found` because a wheel was built on a modern runner instead of inside a `manylinux` container.
- macOS consumers crash on startup with `dyld: Library not loaded: @rpath/libtensor_core.1.dylib` because no `LC_RPATH` entry in the loading binary resolves `@rpath`.
- `cargo publish` fails because the working tree is dirty, or because the toolchain is older than the crate's `rust-version`.
- crates.io or PyPI rejects a trusted-publishing token exchange because the workflow file name, repository, or environment in the OIDC claims does not match what was registered on the registry.
- A deployment gate rejects an artifact for a missing SBOM, a signature that does not match the expected workflow identity, or missing provenance.

## Decision Tree

```mermaid
flowchart TD
    Start["Trigger: tag v*.*.*<br/>or manual dispatch"] --> Gate{"Tag equals every<br/>manifest version?"}
    Gate -->|No| Abort["Abort: version drift<br/>between CMake, Cargo, pyproject"]
    Gate -->|Yes| Test["Test matrix<br/>cargo test, pytest, C++ tests"]
    Test --> Native["C++: cmake install,<br/>conan create"]
    Test --> Crate["Rust: cargo package --list,<br/>publish --dry-run"]
    Test --> Wheels["Python: cibuildwheel +<br/>auditwheel or delocate"]
    Native --> NativeOk{"SONAME, exports,<br/>package_id sane?"}
    Crate --> CrateOk{"include list and<br/>MSRV job green?"}
    Wheels --> WheelOk{"tag, RECORD, and<br/>link audit pass?"}
    NativeOk -->|No| FixNative["Fix visibility or SOVERSION"]
    CrateOk -->|No| FixCrate["Fix include list or bump rust-version"]
    WheelOk -->|No| FixWheel["Build in manylinux image<br/>or bundle the missing library"]
    NativeOk -->|Yes| Collect["Collect artifacts,<br/>write SHA256SUMS"]
    CrateOk -->|Yes| Collect
    WheelOk -->|Yes| Collect
    Collect --> Sbom["SBOM + OpenVEX"]
    Sbom --> Sign["Keyless cosign sign-blob<br/>of SHA256SUMS"]
    Sign --> Prov["Provenance:<br/>attestation or SLSA generator"]
    Prov --> Approve{"Protected environment<br/>approved?"}
    Approve -->|No| Halt["Halt: nothing published"]
    Approve -->|Yes| Publish["Publish: crates.io, PyPI,<br/>Conan remote, GitHub Release"]
```

## Prerequisites

Production runs need isolated CI runners for each target operating system, compiler toolchains, and container runtimes for the manylinux and musllinux images.

### Host and Runner CLI Tools

Verify the utilities the pipeline calls:

```bash
command -v cmake conan cargo rustc python3 maturin cosign git
```

On Linux build hosts, `readelf` and `patchelf` inspect and edit ELF files.
On macOS build hosts, `otool`, `install_name_tool`, and `lipo` do the same for Mach-O files.

```bash
command -v readelf patchelf        # Linux
command -v otool install_name_tool lipo   # macOS
```

On the machine that recorded this note (macOS `darwin-arm64`, as of 2026-11) the tools reported cmake 4.5.1, Conan 2.34.0, cargo 1.99.0, maturin 1.15.0, cosign v3.1.6, and Python 3.15.2.

### GitHub Actions Permissions

Grant permissions per job, not per workflow.
The signing and publishing jobs need `id-token: write`, because without it the OIDC ID token cannot be requested (GitHub OIDC reference).

```yaml
permissions:
  contents: read        # workflow default; each job raises only what it needs
```

- `id-token: write` lets a job request the OIDC token that Sigstore Fulcio, crates.io, and PyPI exchange for a short-lived credential.
- `contents: write` is needed only by the job that creates a GitHub Release.
- `attestations: write` (plus `artifact-metadata: write`) is needed only by the job that calls `actions/attest`.

### Registry Trusted Publishing Configuration

Register the publisher on each registry before the first automated release.
Both registries bind a token to the repository and the workflow file name, with the environment optional.

1. **crates.io** ([RFC 3691](https://rust-lang.github.io/rfcs/3691-trusted-publishing-cratesio.html)):
   - The crate owner configures GitHub owner, repository, workflow file name under `.github/workflows/`, and optionally an environment.
   - Per the RFC, a trusted publisher configuration can only be created after an initial manual publish of the crate, so the first release of a new crate still needs a user API token.
   - GitHub Actions is the first supported provider; other providers are listed as future work in the RFC.
   - The job exchanges its ID token with `rust-lang/crates-io-auth-action@v1`, which exposes the token as the `token` output and revokes it in its post step.
2. **PyPI** (docs.pypi.org, trusted publishers):
   - Provide owner, repository, and workflow file name; the environment is optional.
   - The minted API token is valid for 15 minutes.
   - `pypa/gh-action-pypi-publish@release/v1` is the documented action, and the job must have `id-token: write`.
3. **Sigstore:** the public-good instance needs no registration.
   Fulcio validates the GitHub-issued token and embeds the workflow identity in the certificate it issues.

**Verification:**

```bash
cmake --version | head -1
conan --version
cargo --version
maturin --version
cosign version 2>&1 | grep -i gitversion
```

## Commands and Numbers to Know

| Item | Platform | Value `(as of 2026-12)` | Why it matters |
| :--- | :--- | :--- | :--- |
| `manylinux_2_28` tag rule | Linux | wheel loads where host glibc is 2.28 or newer (PEP 600) | A tag claims a glibc floor; build inside the matching container so symbol versions cannot exceed it. |
| `musllinux_1_2` tag rule | Linux | musl 1.2 or newer (PEP 656) | Alpine and other musl systems use `musllinux_*` tags and never match `manylinux_*`. |
| `abi3` wheel tag | Both | measured here: `cp311-abi3-macosx_11_0_arm64` | One wheel per OS and architecture for all GIL-enabled CPython 3.11 and newer. |
| `abi3t` (PEP 803) | Both | Final, Python 3.15; combined tag `abi3.abi3t` | Free-threaded builds do not load `abi3` wheels, so `abi3t` is the stable-ABI route for them. |
| Oldest supported CPython | Both | 3.11 (3.10 reached end of life 2026-10-01) | Sets `requires-python` and the `abi3-py3NN` PyO3 feature. |
| Fulcio certificate lifetime | Both | 10 minutes | Short lifetime replaces revocation; verifiers check the signing time against it. |
| Rekor | Both | Rekor v2 GA 2025-10-10; the public-good instance still defaults to Rekor v1 | v2 logs no longer return signed entry timestamps; clients fetch a timestamp from a timestamp authority. |
| PyPI trusted-publishing token | Both | valid 15 minutes | Bounds the damage window of a leaked token. |
| GitHub OIDC ID token | Both | the example token in GitHub's OpenID Connect concepts page shows `exp` 300 s after `iat`; the OIDC reference states no lifetime | Request the token in the job that uses it. |
| Conan 2 `package_id` | Both | SHA-1 of `conaninfo.txt` (settings, options, requires); 40 hex digits | Measured here: matches `[0-9a-f]{40}`. |
| Conan 2 default id modes | Both | unknown `semver_mode`, non-embed `minor_mode`, embed `full_mode`, python `minor_mode`, build `None` | Governs when a dependency bump changes your `package_id`. |
| CMake `SOVERSION` | Both | Linux: SONAME plus symlinks; macOS: compatibility version, and part of the install name | Measured here on macOS: compatibility 1.0.0, current 1.2.0. |
| CMP0042 | macOS | `MACOSX_RPATH` on by default, so install names start with `@rpath/` | Consumers must supply an `LC_RPATH` that resolves it. |
| `cargo yank` | Both | new projects cannot depend on the version; existing lockfiles keep working | Yank is soft; nothing is deleted. |
| PyPI yank | Both | web UI only, whole releases only | No documented API; plan the incident runbook around the UI. |
| OpenVEX statuses | Both | `not_affected`, `affected`, `fixed`, `under_investigation` | `affected` must carry an action statement; `not_affected` needs a justification or impact statement. |
| SLSA | Both | v1.2 is current; Build track L1 to L3 | L3 is a hardened build platform with unforgeable provenance. |
| `slsa-github-generator` | Both | latest v2.1.0 (2025-02); README says it is no longer actively maintained | Check the project's status before adopting it for new pipelines. |
| CycloneDX | Both | 1.7 is current; ECMA-424 2nd edition (2025-12) | The lab emits 1.6, which is still valid input for most tools. |
| PyPI publish action attestations | Both | on by default for trusted-publishing flows; `attestations: false` disables | PEP 740 attestations ride along with every upload at no extra workflow step. |
| PyPI trusted publishing in reusable workflows | Both | not supported (action README) | Keep the publish job in the top-level workflow. |
| GitHub-hosted macOS runners | macOS | `macos-15` and `macos-26` arm64; `macos-15-intel` and `macos-26-intel` x86-64; `macos-14` not listed | Pick runner labels from the reference page, not from old workflows. |
| Rust compiler glibc floor | Linux | glibc 2.17 since Rust 1.64 (maturin guide) | `manylinux2014` is the oldest image a Rust wheel can build in. |
| `gh attestation verify` | Both | requires `--owner` or `--repo`; default predicate `https://slsa.dev/provenance/v1` | Add `--signer-workflow` for reusable workflows and to pin the identity. |

## Step-by-Step Execution

Follow these steps in order.
Each step ends with a verification whose result the lab reproduces unless marked "not run here".

### Step 1: Lay out the monorepo and fix the ABI boundary

The lab tree is the contract; the workflow file is added by the release pipeline.

```text
capstone_polyglot_packaging/
|-- conanfile.py
|-- run.sh
|-- pipeline.py
|-- core/
|   |-- CMakeLists.txt
|   |-- include/tensor_core.hpp
|   \-- src/tensor_core.cpp
|-- crates/tensor-core/
|   |-- Cargo.toml  README.md  LICENSE
|   \-- src/lib.rs
\-- python/
    |-- Cargo.toml  pyproject.toml
    \-- src/lib.rs
```

The three components deliberately carry independent versions (C++ 1.2.0, crate 0.1.0, wheel 0.1.0).
In a real repository decide the policy first: lockstep versions when the Rust and Python layers wrap the C++ library, per-component tags when they release independently.
Either way, make the first pipeline job fail when the pushed tag disagrees with the manifests it is supposed to release.

A minimal lockstep gate is a shell script that reads each manifest and compares it with the tag:

```bash
#!/usr/bin/env bash
# usage: version_gate.sh v1.2.0
set -euo pipefail
tag="${1#v}"
cmake_v=$(sed -n 's/^project(TensorCore VERSION \([0-9.]*\).*/\1/p' core/CMakeLists.txt)
conan_v=$(sed -n 's/^ *version = "\([0-9.]*\)".*/\1/p' conanfile.py | head -1)
crate_v=$(sed -n 's/^version = "\([0-9.]*\)"/\1/p' crates/tensor-core/Cargo.toml | head -1)
wheel_v=$(sed -n 's/^version = "\([0-9.]*\)"/\1/p' python/pyproject.toml | head -1)
status=0
for pair in "cmake=$cmake_v" "conan=$conan_v" "crate=$crate_v" "wheel=$wheel_v"; do
  name=${pair%%=*}; have=${pair#*=}
  if [ "$have" = "$tag" ]; then echo "ok    $name $have"; else echo "DRIFT $name $have (tag $tag)"; status=1; fi
done
exit $status
```

This script is not part of the lab and its output is not in `expected/`.
It was run once by hand on 2026-11-29 on `darwin-arm64` against the lab tree with the argument `v1.2.0`, and printed:

```text
ok    cmake 1.2.0
ok    conan 1.2.0
DRIFT crate 0.1.0 (tag 1.2.0)
DRIFT wheel 0.1.0 (tag 1.2.0)
```

It exited with status 1, which is the correct answer: the lab deliberately carries independent versions, so a lockstep gate must reject the tag `v1.2.0`.
Under the per-component policy the gate would instead take a component prefix in the tag (for example `core-v1.2.0`) and compare only that component.

`core/include/tensor_core.hpp` marks exactly the public C API:

```cpp
#pragma once

#if defined(_WIN32) || defined(__CYGWIN__)
  #if defined(TENSOR_CORE_EXPORTS)
    #define TENSOR_CORE_API __declspec(dllexport)
  #else
    #define TENSOR_CORE_API __declspec(dllimport)
  #endif
#else
  #if defined(TENSOR_CORE_EXPORTS)
    #define TENSOR_CORE_API __attribute__((visibility("default")))
  #else
    #define TENSOR_CORE_API
  #endif
#endif

extern "C" {
    TENSOR_CORE_API int tensor_core_version_major(void);
    TENSOR_CORE_API int tensor_core_version_minor(void);
    TENSOR_CORE_API int tensor_core_version_patch(void);
    TENSOR_CORE_API int tensor_core_add(int a, int b);
}
```

`core/src/tensor_core.cpp` defines `TENSOR_CORE_EXPORTS` itself and carries a probe: a helper that is not in the header and not marked.

```cpp
#define TENSOR_CORE_EXPORTS
#include "tensor_core.hpp"

// Deliberately absent from the header and not marked TENSOR_CORE_API.
// With CXX_VISIBILITY_PRESET hidden it must stay out of the dynamic symbol table;
// pipeline.py fails if it shows up there.
int tensor_core_internal_identity(int value) { return value; }

int tensor_core_version_major(void) { return 1; }
int tensor_core_version_minor(void) { return 2; }
int tensor_core_version_patch(void) { return 0; }
int tensor_core_add(int a, int b) { return tensor_core_internal_identity(a) + b; }
```

`core/CMakeLists.txt` sets the soname, hides everything by default, and installs an exported package:

```cmake
cmake_minimum_required(VERSION 3.15)
project(TensorCore VERSION 1.2.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_library(tensor_core SHARED src/tensor_core.cpp)

set_target_properties(tensor_core PROPERTIES
    VERSION ${PROJECT_VERSION}
    SOVERSION 1
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
)

target_include_directories(tensor_core PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<INSTALL_INTERFACE:include>
)

install(TARGETS tensor_core
    EXPORT TensorCoreTargets
    LIBRARY DESTINATION lib
    ARCHIVE DESTINATION lib
    RUNTIME DESTINATION bin
)

install(DIRECTORY include/ DESTINATION include)

install(EXPORT TensorCoreTargets
    FILE TensorCoreTargets.cmake
    NAMESPACE TensorCore::
    DESTINATION lib/cmake/TensorCore
)

include(CMakePackageConfigHelpers)
write_basic_package_version_file(
    "${CMAKE_CURRENT_BINARY_DIR}/TensorCoreConfigVersion.cmake"
    VERSION ${PROJECT_VERSION}
    COMPATIBILITY SameMajorVersion
)

file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/TensorCoreConfig.cmake"
"include(CMakeFindDependencyMacro)\n"
"include(\"\${CMAKE_CURRENT_LIST_DIR}/TensorCoreTargets.cmake\")\n"
)

install(FILES
    "${CMAKE_CURRENT_BINARY_DIR}/TensorCoreConfig.cmake"
    "${CMAKE_CURRENT_BINARY_DIR}/TensorCoreConfigVersion.cmake"
    DESTINATION lib/cmake/TensorCore
)
```

What each property does, per the CMake documentation:
- `VERSION` and `SOVERSION` create the versioned file and symlinks.
  On Linux `SOVERSION` becomes the SONAME, which is what the dynamic loader matches.
  On macOS `SOVERSION` is the compatibility version, `VERSION` is the current version, and `SOVERSION` also forms the install name.
- `CXX_VISIBILITY_PRESET hidden` compiles with hidden default visibility, so only symbols marked with the export macro reach the dynamic symbol table.
- `SameMajorVersion` makes `find_package(TensorCore 1.0)` accept any 1.x and reject 2.0.
- `$<BUILD_INTERFACE:...>` and `$<INSTALL_INTERFACE:...>` keep the include path correct both in the build tree and after install.

**Verification:** build, install, and inspect the artifacts rather than trusting the build log.

```bash
cmake -S core -B build_core -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PWD/prefix"
cmake --build build_core --target install
nm -gU prefix/lib/libtensor_core.1.2.0.dylib     # Linux: nm -D --defined-only prefix/lib/libtensor_core.so.1.2.0
otool -L prefix/lib/libtensor_core.1.2.0.dylib   # Linux: readelf -d ... | grep SONAME
```

The lab does this, loads the library through `ctypes`, and builds a separate consumer project with `find_package(TensorCore 1.0 CONFIG REQUIRED)`.
It then asks for `TensorCore 2.0` and requires the configure step to fail.

### Step 2: Package the C++ library with Conan 2

The root `conanfile.py` builds the `core/` tree with CMake and installs it into the package folder:

```python
from conan import ConanFile
from conan.tools.cmake import CMake, CMakeToolchain, cmake_layout

class TensorCoreConan(ConanFile):
    name = "tensor_core"
    version = "1.2.0"
    package_type = "shared-library"
    settings = "os", "arch", "compiler", "build_type"
    exports_sources = "core/*"

    def layout(self):
        cmake_layout(self, src_folder="core")

    def generate(self):
        tc = CMakeToolchain(self)
        tc.generate()

    def build(self):
        cmake = CMake(self)
        cmake.configure()
        cmake.build()

    def package(self):
        cmake = CMake(self)
        cmake.install()

    def package_info(self):
        self.cpp_info.libs = ["tensor_core"]
```

How the binary identity works (Conan 2 documentation):
- The `package_id` is the SHA-1 of `conaninfo.txt`, which lists the settings, the options, and, when the package has dependencies, a `requires` section.
- Which parts of a dependency's version feed into your `package_id` is set by the `core.package_id:default_*_mode` configuration entries; the defaults are listed in the table above.
  `semver_direct_mode` is a Conan 1 name and does not exist in Conan 2.
- The package's own recipe revision is not an input to its `package_id`.
  A full reference with revisions looks like `name/version#recipe_revision:package_id#package_revision`.

Run `conan create` in a throwaway Conan home so the experiment never touches the cache in `~/.conan2`, and use the JSON output to read the result:

```bash
export CONAN_HOME="$PWD/.conan_home"
conan profile detect --force
conan create . -s build_type=Release --format=json > conan_graph.json
```

**Verification:** the lab parses the JSON and checks the reference, the 40-digit `package_id`, and the package contents.

### Step 3: Validate and dry-run publish the Rust crate

`crates/tensor-core/Cargo.toml` declares an MSRV and an explicit `include` list:

```toml
[package]
name = "tensor-core"
version = "0.1.0"
edition = "2021"
rust-version = "1.75.0"
license = "MIT OR Apache-2.0"
description = "High-performance polyglot tensor compute engine"
repository = "https://github.com/example-org/polyglot-core"
readme = "README.md"
include = [
    "src/**/*",
    "Cargo.toml",
    "README.md",
    "LICENSE",
]

[dependencies]
```

Two different questions hide behind "MSRV check", and the lab answers only the first.
1. Does cargo enforce the field?
   Yes: the Cargo Book says that compiling on a toolchain older than `rust-version` is an error, and `--ignore-rust-version` overrides it.
   The lab proves this by copying the crate, setting `rust-version = "99.0.0"`, and requiring `cargo check` to fail.
2. Does the crate actually compile on the declared version?
   Running `cargo check` on a current toolchain says nothing about this, because a new compiler accepts a manifest that declares an old minimum.
   Verification needs the old compiler: `cargo +1.75.0 check` with that toolchain installed through rustup, or a tool such as `cargo-msrv`.
   This is the CI job to add; it is not run here.

Package and dry-run:

```bash
cargo package --list --manifest-path crates/tensor-core/Cargo.toml
cargo publish --dry-run --manifest-path crates/tensor-core/Cargo.toml
```

`cargo publish --dry-run` performs the packaging and verification build without uploading.
The lab runs it with `--allow-dirty` inside a throwaway git repository, because `cargo check` writes an untracked `Cargo.lock`.
In real CI keep the tree clean instead of passing `--allow-dirty`.

**Verification:** the lab plants `notes/internal-todo.txt` and `scratch.bin` in the crate directory and requires the package listing to exclude both, which proves the `include` list is doing its job.
Its listing is shown in the worked example below.

### Step 4: Build the Python wheel with PyO3, maturin, and cibuildwheel

`python/src/lib.rs` is a real PyO3 module:

```rust
#[pyo3::pymodule]
mod tensor_py {
    use pyo3::prelude::*;

    /// Add two integers, like `tensor_core_add` in the C++ library.
    #[pyfunction]
    fn add(a: i64, b: i64) -> i64 {
        a + b
    }

    /// The version of this crate, taken from Cargo.toml at compile time.
    #[pyfunction]
    fn version() -> &'static str {
        env!("CARGO_PKG_VERSION")
    }
}
```

`python/Cargo.toml` selects the stable ABI through a PyO3 feature:

```toml
[package]
name = "tensor-py"
version = "0.1.0"
edition = "2021"
rust-version = "1.85"
license = "MIT OR Apache-2.0"

[lib]
name = "tensor_py"
crate-type = ["cdylib"]

[dependencies]
pyo3 = { version = "0.30", features = ["abi3-py311"] }
```

`rust-version = "1.85"` matches the `rust-version` declared by `pyo3` 0.30.1, so the wheel crate cannot claim a lower MSRV than its dependency allows.
The recorded run includes this line.

`python/pyproject.toml` makes maturin the PEP 517 backend:

```toml
[build-system]
requires = ["maturin>=1.14,<2.0"]
build-backend = "maturin"

[project]
name = "tensor-py"
version = "0.1.0"
description = "Python bindings for polyglot tensor core"
requires-python = ">=3.11"
license = "MIT OR Apache-2.0"
classifiers = [
    "Programming Language :: Rust",
    "Programming Language :: Python :: Implementation :: CPython",
]
```

Notes that follow from the sources:
- The `abi3-py311` feature compiles against the limited API for Python 3.11, and maturin tags the wheel `abi3`.
  The lab's wheel is `cp311-abi3-macosx_11_0_arm64`.
- The PyO3 guide says `maturin >= 1.9.4` sets `PYO3_BUILD_EXTENSION_MODULE` for you, so the old `extension-module` Cargo feature is not needed, and on macOS maturin passes the extension-module linker arguments itself.
- `abi3` wheels are not loaded by free-threaded builds (PEP 803).
  For Python 3.15 and newer, enable PyO3's `abi3t` feature as well (the guide says `maturin >= 1.14` supports `abi3t`), or ship version-specific free-threaded wheels such as `cp314t`.
- maturin checks Linux wheels for manylinux compliance, and when you link other shared libraries it tries to bundle them, which requires `patchelf` (maturin distribution guide).
  A dedicated `auditwheel repair` step is still the usual gate in cibuildwheel.

For the CI matrix, `cibuildwheel` builds the wheels.
A manylinux container does not contain Rust, so install it in `before-all`; the cibuildwheel FAQ's Rust example does exactly this.

```yaml
      - name: Build wheels
        uses: pypa/cibuildwheel@v4.3.5
        with:
          package-dir: python
        env:
          CIBW_BUILD: "cp311-*"
          CIBW_MANYLINUX_X86_64_IMAGE: manylinux_2_28
          CIBW_MANYLINUX_AARCH64_IMAGE: manylinux_2_28
          CIBW_MUSLLINUX_X86_64_IMAGE: musllinux_1_2
          CIBW_ARCHS_MACOS: "native"
          CIBW_BEFORE_ALL_LINUX: curl -sSf https://sh.rustup.rs | sh -s -- -y
          CIBW_ENVIRONMENT_LINUX: "PATH=$HOME/.cargo/bin:$PATH"
          CIBW_REPAIR_WHEEL_COMMAND_LINUX: "auditwheel repair -w {dest_dir} {wheel}"
          CIBW_REPAIR_WHEEL_COMMAND_MACOS: "delocate-wheel --require-archs {delocate_archs} -w {dest_dir} -v {wheel}"
```

An `abi3` wheel needs one build per OS and architecture, not one per Python version, so `CIBW_BUILD` names only the oldest interpreter (`cp311-*`) and the tag covers the rest.
A project that ships version-specific wheels instead lists every interpreter it supports.
The cibuildwheel options page (as of 2026-12) lists free-threaded build identifiers such as `cp314t-manylinux_x86_64` and does not list a `cp313t` one, so a `cp311` abi3 build is the only identifier this note requests.
This workflow fragment is not run here; the cibuildwheel version and the Rust `before-all` example come from the cibuildwheel documentation.

macOS has two valid shapes, and the choice is a trade-off rather than a default:
- **One wheel per architecture** (what the matrix above does): the `macos-15` runner is arm64 and `macos-15-intel` is x86-64 (GitHub-hosted runners reference, as of 2026-12), and `CIBW_ARCHS_MACOS: native` builds the runner's own architecture.
  The tags take the form `macosx_<min>_arm64` and `macosx_<min>_x86_64` (the lab's arm64 wheel is `macosx_11_0_arm64`), each wheel carries one architecture's code only, and `delocate-wheel --require-archs {delocate_archs}` checks that every bundled library carries the architectures the wheel claims.
- **One `universal2` wheel**: cibuildwheel's `archs` option accepts `universal2` on macOS and `{delocate_archs}` then expands to both architectures.
  For a Rust extension, maturin's own switch is `--target universal2-apple-darwin` (the old `--universal2` flag was removed in favour of it, per the maturin Changelog), and both Rust targets must be installed with `rustup target add`.
  The cost is a fat binary with two copies of every library and a second compile of the whole crate graph in the same job.
  This note does not run either variant; the lab's wheel is a single-architecture `arm64` wheel built on the recording Mac.

Rust's own floor matters for the Linux image choice: the maturin distribution guide states that the Rust compiler since 1.64 requires at least glibc 2.17, so `manylinux_2_28` is comfortably above it and `manylinux2014` is the oldest image that works.

**Verification:** the lab builds the wheel with maturin and checks it as an artifact:
- the file name and `.dist-info` directory follow PEP 427,
- the `Tag` entries in `WHEEL` all have `abi3` as the ABI tag,
- every `RECORD` hash and size matches the archive contents, and every archive member is listed,
- the single native extension links only system libraries, which means there is nothing for auditwheel or delocate to relocate,
- the unpacked extension imports under the host interpreter and `add(40, 2)` returns 42.

The link audit is the honest version of "binary relocation audit".
The lab's extension does not depend on `libtensor_core`, so it needs no bundling.
A wheel that wraps the C++ library does, and that is where `auditwheel repair` copies the library into `<package>.libs/` and `delocate-wheel` copies it into the wheel and rewrites install names.

### Step 5: Build the SBOM and OpenVEX documents from the artifacts

Generate the SBOM from what was built, not from a hand-maintained list.
`syft` reads Rust (`Cargo.lock`), Conan (`conan.lock`, `conanfile.txt`, `conaninfo.txt`), and installed Python packages (`*dist-info/METADATA`) according to its catalogers list, and writes CycloneDX JSON with `-o cyclonedx-json=<file>`:

```bash
syft -q dir:. -o cyclonedx-json=dist/sbom.cdx.json
```

This command is not run here.
The lab instead derives the three components from the real build results (the Conan graph, the crate manifest, and the wheel's `METADATA`), adds a SHA-256 for the wheel and the SPDX license expression for the crate, and checks that every PURL is well formed and every `bom-ref` is unique.
That is a structural check, not validation against the CycloneDX JSON schema.

OpenVEX documents need these fields (OpenVEX v0.2.0): `@context`, `@id`, `author`, `timestamp`, `version`, and `statements`.
Status values are `not_affected`, `affected`, `fixed`, and `under_investigation`.
A `not_affected` statement needs a justification or an impact statement, and an `affected` statement must carry an action statement.
Valid justifications are `component_not_present`, `vulnerable_code_not_present`, `vulnerable_code_not_in_execute_path`, `vulnerable_code_cannot_be_controlled_by_adversary`, and `inline_mitigations_already_exist`.
Changing any content of a document means incrementing `version` (a MUST in the specification) and, when the optional `last_updated` field is used, setting it to the modification time.

```json
{
  "@context": "https://openvex.dev/ns/v0.2.0",
  "@id": "https://example.org/vex/tensor-polyglot-1.2.0",
  "author": "Release Engineering",
  "timestamp": "2026-11-29T00:00:00Z",
  "version": 1,
  "statements": [
    {
      "vulnerability": { "name": "CVE-2026-0001" },
      "products": [ { "@id": "pkg:conan/tensor_core@1.2.0" } ],
      "status": "not_affected",
      "justification": "vulnerable_code_not_present"
    }
  ]
}
```

The CVE identifier is an invented placeholder.
The lab validates both this document and an `affected` revocation document against the rules above, requires its validator to reject an `affected` statement without an action statement, and requires every product PURL to exist in the SBOM.

### Step 6: Sign the release with cosign

First collect the release files and write one checksum manifest:

```bash
cd dist
sha256sum ./*.whl ./*.cdx.json ./*.openvex.json > SHA256SUMS
```

The explicit globs matter: `sha256sum * > SHA256SUMS` would list the manifest inside itself, because the shell creates the redirect target before the glob expands.

Sign the manifest once, not every file.
Each keyless `sign-blob` call generates its own ephemeral key, obtains its own Fulcio certificate, and writes its own log entry, so signing 40 files costs 40 of each.
Verifiers check the manifest signature and then the per-file hashes.

**Keyless signing in GitHub Actions (not run here):**

```bash
cosign sign-blob --yes --bundle SHA256SUMS.sigstore.json SHA256SUMS
```

In Actions, cosign finds the ambient OIDC credentials, sends the ID token and the ephemeral public key to Fulcio, receives a certificate that is valid for 10 minutes, signs the digest, and records the signature in the transparency log.
The Sigstore bundle format carries the certificate (or public key), the signature, and the log entry with its inclusion proof.
With Rekor v1 the entry carries a signed entry timestamp; with Rekor v2 the log no longer returns signed timestamps and clients obtain one from a timestamp authority instead.
The public-good instance still defaults to Rekor v1 (Sigstore blog, 2026-06), so the log type depends on the cosign and signing-config version you use.

**Verification of a keyless bundle (not run here).**
Pin the identity exactly, not by a loose pattern.
The identity form `https://github.com/ORG/REPO/.github/workflows/release.yml@<ref>` appears in the cosign README, and the issuer `https://token.actions.githubusercontent.com` appears there and in `cosign verify-blob --help` (cosign v3.1.6, as of 2026-12); `--certificate-identity` and `--certificate-oidc-issuer` (or their `-regexp` variants) are mandatory for keyless verification.

```bash
cosign verify-blob SHA256SUMS \
  --bundle SHA256SUMS.sigstore.json \
  --certificate-identity "https://github.com/example-org/polyglot-core/.github/workflows/release.yml@refs/tags/v1.2.0" \
  --certificate-oidc-issuer "https://token.actions.githubusercontent.com"
```

**What the lab does instead.**
Keyless signing is impossible on a laptop, so the lab signs with a throwaway key pair, writes a bundle with `cosign sign-blob --key ... --bundle ...`, and verifies it with `cosign verify-blob --key ... --bundle ... --insecure-ignore-tlog`.
The bundle has no certificate and no log entry; the lab prints `Transparency log entries in bundle: 0`.
What it proves is narrower and real:
- the bundle's message digest equals the SHA-256 of the tarball,
- verification succeeds for the original tarball,
- verification fails for the same tarball with one byte appended.

### Step 7: Generate provenance (not run here)

SLSA v1.2 keeps the Build track levels: L1 provenance exists, L2 signed provenance from a hosted build platform, L3 a hardened build platform whose signing secrets are not accessible to user-defined build steps and whose provenance is strongly resistant to forgery by tenants.
Two practical routes on GitHub:
- **Artifact attestations.**
  GitHub's documentation says attestations alone provide SLSA v1.0 Build Level 2, and that calling the attestation step from a reusable workflow can meet Build Level 3.
  The step is `actions/attest@v4` with `subject-path` or a checksum file and the permissions `id-token: write` and `attestations: write` (the action's README also lists `artifact-metadata: write`).
  For public repositories the signing uses the Sigstore public-good instance.
  Verify with `gh attestation verify`.
- **`slsa-framework/slsa-github-generator`.**
  The generic workflow takes `base64-subjects` (the output of `sha256sum` piped through `base64 -w0`) and must be referenced by tag, for example `generator_generic_slsa3.yml@v2.1.0`, never by commit SHA.
  Its README states the project is no longer actively maintained and that its latest release is v2.1.0 from February 2025, so weigh that before choosing it for a new pipeline.

### Step 8: Publish through gated, per-registry jobs (not run here)

Publish jobs run only after a protected environment approves.
Use one job per registry with the narrowest permissions, so a compromise of one job does not yield the others' credentials.
The action references below were checked against the GitHub API on 2026-11-29 and re-checked unchanged (as of 2026-12): `actions/checkout` v7 (latest v7.0.1), `actions/upload-artifact` v7 (v7.0.2), `actions/download-artifact` v8 (v8.0.2), `actions/attest` v4 (v4.2.2), `pypa/cibuildwheel` v4.3.5, `sigstore/cosign-installer` v4.1.4, `rust-lang/crates-io-auth-action` v1 (a branch; latest tag v1.0.6), and `pypa/gh-action-pypi-publish` `release/v1` (latest v1.14.3).
Pin every action to a full commit SHA in production (see Failure Mode 9), and resolve the SHA from the tag with `gh api repos/OWNER/REPO/commits/TAG --jq .sha`, which returns the commit even when the tag is annotated.

```yaml
name: Release
on:
  push:
    tags: ['v*.*.*']

permissions:
  contents: read

jobs:
  build-wheels:
    strategy:
      matrix:
        os: [ubuntu-24.04, ubuntu-24.04-arm, macos-15, macos-15-intel]
    runs-on: ${{ matrix.os }}
    steps:
      - uses: actions/checkout@v7
      - uses: pypa/cibuildwheel@v4.3.5
        with:
          package-dir: python
      - uses: actions/upload-artifact@v7
        with:
          name: wheels-${{ matrix.os }}
          path: wheelhouse/*.whl

  sign:
    needs: [build-wheels]
    runs-on: ubuntu-24.04
    permissions:
      contents: read
      id-token: write
      attestations: write
    steps:
      - uses: actions/download-artifact@v8
        with: { path: dist, merge-multiple: true }
      - uses: sigstore/cosign-installer@v4.1.4
      - run: cd dist && sha256sum ./*.whl > SHA256SUMS
      - run: cosign sign-blob --yes --bundle dist/SHA256SUMS.sigstore.json dist/SHA256SUMS
      - uses: actions/attest@v4
        with:
          subject-path: 'dist/*.whl'
      - uses: actions/upload-artifact@v7
        with: { name: signed-dist, path: dist }

  publish-pypi:
    needs: [sign]
    runs-on: ubuntu-24.04
    environment: pypi
    permissions:
      id-token: write
    steps:
      - uses: actions/download-artifact@v8
        with: { name: signed-dist, path: dist }
      - uses: pypa/gh-action-pypi-publish@release/v1
        with:
          packages-dir: dist/

  publish-crate:
    needs: [sign]
    runs-on: ubuntu-24.04
    environment: crates-io
    permissions:
      id-token: write
      contents: read
    steps:
      - uses: actions/checkout@v7
      - uses: rust-lang/crates-io-auth-action@v1
        id: auth
      - run: cargo publish --manifest-path crates/tensor-core/Cargo.toml
        env:
          CARGO_REGISTRY_TOKEN: ${{ steps.auth.outputs.token }}
```

The skeleton shows the wheel path only.
The Conan job, the crate packaging job, and the SBOM and VEX step follow the same pattern as the commands in Steps 2, 3, and 5, and their outputs join the checksum manifest.

Registry notes:
- The environment names (`pypi`, `crates-io`) must equal the environment configured on the registry, when one was configured.
- PyPI's environment is optional on the registry side; if you set one there, the job must declare it, and if you set none, you may still use environments for approvals.
- `cargo publish` itself does not speak OIDC; the auth action produces the temporary token that `CARGO_REGISTRY_TOKEN` carries.
- Publish the crate from exactly one job.
  A matrix of `cargo publish` jobs would race to upload the same version.
- Trusted publishing cannot run inside a reusable workflow on PyPI (the `gh-action-pypi-publish` README, as of 2026-12).
  Its recommended shape is a non-reusable workflow whose job calls the reusable build workflow, with the publish step in a separate job of the non-reusable workflow.
  That is why `publish-pypi` above is a plain job, even when the build and attestation steps live in a reusable workflow to reach SLSA Build L3.
- The PyPI action generates and uploads PEP 740 digital attestations by default for trusted-publishing flows (set `attestations: false` to turn it off), signed through Sigstore with the same GitHub OIDC identity that authenticated the upload.
  These are separate from the GitHub artifact attestation made by `actions/attest`: the first lives on PyPI next to each file, the second in GitHub's attestation store and is checked with `gh attestation verify`.
  Shipping both adds a second set of Sigstore signatures and gives each consumer ecosystem a verification path it already understands.
- `cargo publish --locked` makes cargo fail when `Cargo.lock` would have to change, so the published crate is built from the dependency versions that CI tested (Cargo Book, `cargo publish`).
  The lab's `tensor-core` crate has no dependencies and no committed lock file, so the lab cannot exercise it.

### Step 9: Verify from the consumer side (not run here)

A release pipeline is finished only when someone who trusts nothing but the registry roots and the repository name can check it.
Do these checks from a clean machine, with no access to the release job's secrets.

1. **Download and check the manifest.**
   ```bash
   gh release download v1.2.0 --repo example-org/polyglot-core --dir verify
   cd verify
   cosign verify-blob SHA256SUMS \
     --bundle SHA256SUMS.sigstore.json \
     --certificate-identity "https://github.com/example-org/polyglot-core/.github/workflows/release.yml@refs/tags/v1.2.0" \
     --certificate-oidc-issuer "https://token.actions.githubusercontent.com"
   sha256sum --check SHA256SUMS
   ```
   The first command proves the manifest was signed by that workflow at that tag.
   The second proves each file has the hash the manifest lists; on macOS use `shasum -a 256 --check`.
2. **Check the GitHub attestation of one wheel.**
   ```bash
   gh attestation verify tensor_py-0.1.0-cp311-abi3-manylinux_2_28_x86_64.whl \
     --repo example-org/polyglot-core \
     --signer-workflow example-org/polyglot-core/.github/workflows/release.yml
   ```
   The `gh attestation verify` manual says it needs at least `--owner` or `--repo`, enforces the `https://slsa.dev/provenance/v1` predicate type by default, and that for an attestation made in a reusable workflow the reusable workflow is the signer, so `--signer-workflow` or `--signer-repo` is required there.
   `--bundle <file>` verifies offline against an attestation saved to disk.
3. **Pin the install to the verified bytes.**
   ```bash
   pip install --require-hashes -r requirements.lock   # lines like: tensor-py==0.1.0 --hash=sha256:<digest from SHA256SUMS>
   ```
   Hash-pinning turns the verification result into an installation constraint, so a later registry-side swap of the file fails the install instead of passing silently.
4. **Cross-check the SBOM and VEX.**
   Every `products` PURL in the VEX document must appear in the SBOM, which is the same rule the lab enforces in Phase 4.

Verification of the Sigstore log entry is part of `verify-blob` for a keyless bundle: the verifier checks the inclusion proof and the signing time, as described in Step 6.
Do not use `--insecure-ignore-tlog` on a real release; the lab uses it only because its key-based bundle has no log entry.

## Two Real Incidents That Shape This Design

The two failures below are why the pipeline separates build from publish, bans shared caches in the release path, and pins actions by SHA.
Both are documented by the parties who investigated them.
The tj-actions incident has its own write-up in [[Case-Study-Codecov-Bash-Uploader-and-TJ-Actions]], and the hardening checklist for a release workflow lives in [[Audit-and-Harden-a-GitHub-Actions-Release-Pipeline]]; this note only applies their conclusions.

**Ultralytics on PyPI (December 2024).**
The PyPI blog analysis (2024-12-11) says the project suffered a supply-chain attack through a compromise of its GitHub Actions workflows and then its PyPI API token, that no PyPI flaw was used, and that versions 8.3.41, 8.3.42, 8.3.45, and 8.3.46 were affected and removed.
Because the project used Trusted Publishing and the PyPA publish action, the Sigstore log and PyPI attestations showed that the first malicious uploads came through the project's own workflow, not through a token, and the investigation pointed at the GitHub Actions cache used during the build.
The second round came from an unrevoked PyPI API token still available to the workflow, detectable because no source repository activity and no publish attestations matched it.
Lessons the blog draws, and where this playbook applies them:
- Do not restore shared caches in the job that builds release artifacts (Step 8 builds wheels without a cache step).
- Revoke old API tokens after moving to Trusted Publishing; unused tokens beside a trusted publisher are a standing second door.
- Configure the registry-side environment requirement and declare the same environment in the job; PyPI neither fails nor warns when the job uses an environment that the publisher entry does not require.
- Audit workflows for insecure patterns such as `pull_request_target` and pin dependencies (the blog names `zizmor` as a starting point).

**tj-actions/changed-files (March 2025).**
The advisory GHSA-mrrh-fwg8-r2c3 says the action was modified to run a script that dumped secrets from the runner worker's memory into the workflow logs, that over 23,000 repositories were affected, and that the compromised window was 2025-03-14 to 2025-03-15.
Attackers retroactively re-pointed existing version tags (the advisory lists `v1.0.0`, `v35.7.7-sec`, and `v44.5.1` among them) to the malicious commit, so a workflow that said `@v44` or `@v44.5.1` ran attacker code without any change in the repository that used it.
The fix on the consumer side is a full commit SHA in `uses:`, because a SHA cannot be re-pointed; the action's own fix was `v46.0.1`.
In this pipeline the exposure is smaller because the signing and publishing jobs store no long-lived registry secrets: their credentials are OIDC-derived tokens (PyPI documents 15 minutes), so a log dump yields far less than a stored `PYPI_API_TOKEN` would.

## Worked Example: Polyglot Packaging and Release Lab

The lab at `code/11-Arena-and-Capstones/capstone_polyglot_packaging/` runs Steps 1 to 6 as far as a laptop allows, with `bash run.sh`.
It needs network access: `cargo publish --dry-run` updates the registry index, `maturin` downloads the `pyo3` crates, and `cosign signing-config create --with-default-services` fetches the public Sigstore configuration.
It does not use Docker, so its `requires` line is `network` only.
Every printed line below is a derived fact, and the `yes` lines come from checks that abort the lab when they fail.

What each phase can detect:
- Phase 1 fails if a non-API symbol is exported (the planted helper), if the install name or library layout changes, if the CMake package cannot be consumed by a separate project, or if `SameMajorVersion` stops rejecting 2.0.
- Phase 2 fails if cargo stops enforcing `rust-version`, if the `include` list leaks the planted files, or if the dry run fails.
- Phase 3 fails if the wheel loses its `abi3` tag, if `RECORD` disagrees with the archive, if the extension links something outside the system libraries, or if the import breaks.
- Phase 4 fails if the SBOM and the VEX documents disagree on product identifiers or if the VEX validator accepts an `affected` statement without an action.
- Phase 5 fails if the bundle digest is wrong or if a tampered tarball verifies.

### Verified Output

Recorded by `make record` on `darwin-arm64` on 2026-11-29; the file is `code/11-Arena-and-Capstones/capstone_polyglot_packaging/expected/darwin-arm64.txt`.
The lab was recorded with `TOOLCHAIN_LABS_NETWORK=1 python3 -m _harness.verify --record` after the obsolete `python/.cargo/config.toml` (macOS `-undefined dynamic_lookup` rustflags from an older raw-FFI version of the lab) had been deleted, and the recording is byte-identical to the earlier one that was made with the file present.
PyO3 0.30 with maturin passes the extension-module link arguments itself, so the file was never needed.
The confirming `verify` re-run was skipped because lab checks are paused.

```text
=== Phase 1: C++ Library, CMake Package, and Conan 2 ===
CMake package files: TensorCoreConfig.cmake, TensorCoreConfigVersion.cmake, TensorCoreTargets-release.cmake, TensorCoreTargets.cmake
CMake package is complete: yes
Installed library file: libtensor_core.1.2.0.dylib (file)
Installed library file: libtensor_core.1.dylib (symlink)
Installed library file: libtensor_core.dylib (symlink)
Exactly one real library file behind the symlinks: yes
install name: @rpath/libtensor_core.1.dylib
compatibility version: 1.0.0
current version: 1.2.0
Exported symbols: tensor_core_add, tensor_core_version_major, tensor_core_version_minor, tensor_core_version_patch
Exports are exactly the C API (hidden helper not exported): yes
Library loads through ctypes and answers add(40, 2) == 42, version 1.2.0: yes
Consumer found TensorCore 1.0 via find_package and printed 42: yes
find_package(TensorCore 2.0) is rejected by SameMajorVersion: yes
Conan reference: tensor_core/1.2.0
Conan binary status: Build
Conan package_type: shared-library
Conan package_id is a 40 hex digit SHA-1: yes
Conan package contains the CMake config and the shared library: yes

=== Phase 2: Rust Crate ===
Declared rust-version: 1.75.0
Active rustc satisfies the declared rust-version: yes
Cargo refuses to build when rust-version 99.0.0 exceeds the toolchain: yes
Crate unit test passes: yes
cargo package --list:
  .cargo_vcs_info.json
  Cargo.lock
  Cargo.toml
  Cargo.toml.orig
  LICENSE
  README.md
  src/lib.rs
Package contains manifest, license, readme, and sources: yes
Files outside the include list are excluded from the package: yes
cargo publish --dry-run: ok

=== Phase 3: PyO3 abi3 Wheel ===
maturin produced exactly one wheel: yes
Wheel tags: cp311-abi3-macosx_11_0_arm64
Root-Is-Purelib: false
Core metadata: Name=tensor-py Version=0.1.0 Requires-Python=>=3.11
Wheel file name and dist-info directory follow PEP 427: yes
Wheel is tagged abi3: yes
RECORD hashes and sizes match the archive contents: yes
Wheel bundles exactly one native extension: yes
Native extension dependencies: /usr/lib/libSystem.B.dylib, /usr/lib/libiconv.2.dylib
Native extension links only system libraries (nothing to relocate): yes
Extension imports and add(40, 2) == 42, version 0.1.0: yes

=== Phase 4: SBOM and OpenVEX ===
CycloneDX specVersion: 1.6
Component PURLs: pkg:conan/tensor_core@1.2.0, pkg:cargo/tensor-core@0.1.0, pkg:pypi/tensor-py@0.1.0
Component bom-refs are unique and every PURL is well formed: yes
OpenVEX documents satisfy the required-field rules: yes
Validator rejects an affected statement without action_statement: yes
Every OpenVEX product PURL appears in the SBOM: yes

=== Phase 5: Cosign Bundle (key-based) ===
Bundle media type: application/vnd.dev.sigstore.bundle.v0.3+json
Verification material: publicKey, timestampVerificationData
Bundle digest algorithm: SHA2_256
Bundle digest equals the SHA-256 of the tarball: yes
Transparency log entries in bundle: 0
cosign verify-blob accepts the original tarball: yes
cosign verify-blob rejects a tampered tarball: yes
Not exercised here (needs GitHub Actions OIDC): keyless signing, Rekor entry, SLSA provenance, trusted publishing
```

Reading the output:
- `install name: @rpath/libtensor_core.1.dylib` is the CMP0042 default.
  A consumer that links the dylib gets an `LC_RPATH` entry from CMake's build rpath; a hand-made consumer that does not will fail with the `dyld: Library not loaded: @rpath/...` symptom above.
- `compatibility version: 1.0.0` comes from `SOVERSION 1`, and `current version: 1.2.0` from `VERSION`.
- The crate package list shows what cargo adds on its own (`Cargo.toml.orig`, `Cargo.lock`, `.cargo_vcs_info.json`) on top of the four files named in `include`.
  Both planted files are absent.
- `libiconv.2.dylib` in the extension's dependencies is a Rust standard library link on macOS, and it lives under `/usr/lib/`, so it counts as a system library.
- The bundle for key-based signing has `publicKey` material and a timestamp-data field but no certificate and no log entries.
  A keyless bundle would also carry a Fulcio certificate and, for Rekor v1, log entries.

## Rollback Procedure

Public registries do not allow replacing a published version.
If a release is defective or vulnerable, do these in order.

1. **Yank the crate on crates.io.**
   Per the Cargo Book, yanking prevents new projects from depending on the version while existing lockfiles keep working, and it deletes nothing:
   ```bash
   cargo yank --version 0.1.0 tensor-core
   cargo yank --undo --version 0.1.0 tensor-core    # to reverse
   ```
2. **Yank the wheels on PyPI.**
   PyPI documents yanking only through the web UI: open the project's releases page, choose `Options` next to the release, then `Yank`, and give a reason.
   PyPI yanks whole releases, not individual files.
   No API call for yanking is documented, so the runbook step is a person with the right project role.
   Under PEP 592, an installer must ignore a yanked release when a non-yanked version satisfies the constraint, and the suggested rule is to use a yanked file only when it is the only match for an exact `==` pin.
3. **Remove or supersede private Conan packages** where you own the remote:
   ```bash
   conan remove "tensor_core/1.2.0" -r internal-conan -c
   ```
4. **Publish an OpenVEX document marking the artifacts `affected`** with an action statement, increment `version`, sign it, and attach it to the advisory.
   Do not try to delete transparency log entries; the log is append-only by design.
   ```json
   {
     "@context": "https://openvex.dev/ns/v0.2.0",
     "@id": "https://example.org/vex/tensor-polyglot-1.2.0",
     "author": "Security Incident Response",
     "timestamp": "2026-11-29T16:00:00Z",
     "last_updated": "2026-11-29T16:00:00Z",
     "version": 2,
     "statements": [
       {
         "vulnerability": { "name": "CVE-2026-9999" },
         "products": [
           { "@id": "pkg:conan/tensor_core@1.2.0" },
           { "@id": "pkg:cargo/tensor-core@0.1.0" },
           { "@id": "pkg:pypi/tensor-py@0.1.0" }
         ],
         "status": "affected",
         "action_statement": "Upgrade to the next patch release of each component."
       }
     ]
   }
   ```
   The CVE identifier is an invented placeholder.
5. **Release a patch version of every affected component** and re-run the pipeline: C++ 1.2.1, crate 0.1.1, wheel 0.1.1 in this repository, because the three versions are independent.

## Failure Modes of the Procedure

### 1. Glibc symbol version leakage in Linux wheels

- **Mechanism:** the extension was built on a runner with a newer glibc, so the ELF carries versioned symbol requirements such as `GLIBC_2.38`, and `dlopen` fails on an older host.
- **Diagnosis:** `readelf -sW <extension>.so | grep GLIBC_` lists the versions it needs, and `auditwheel show <wheel>` prints the lowest policy the wheel satisfies.
- **Recovery:** build inside the `manylinux_2_28` image, and run `auditwheel repair`, which refuses to tag a wheel with a policy its symbols violate.

### 2. Rust is missing inside the manylinux container

- **Mechanism:** cibuildwheel builds inside a container image that carries Python and a C toolchain but no Rust, so the maturin build cannot compile the crate.
- **Diagnosis:** the build log shows that `cargo` or `rustc` was not found.
- **Recovery:** install Rust in `CIBW_BEFORE_ALL_LINUX` and extend `PATH` through `CIBW_ENVIRONMENT_LINUX`, as in Step 4.

### 3. Trusted-publishing claims do not match the registry configuration

- **Mechanism:** the registry compares the token's repository and workflow identity (and the environment, when configured) with the trusted publisher entry, and refuses the exchange on any mismatch.
  Typical causes are a renamed workflow file, a publish job moved into a reusable workflow, or an `environment:` missing on the job.
- **Diagnosis:** compare the job's `repository`, `workflow_ref`, and `environment` claims (GitHub OIDC reference) with the registry settings.
- **Recovery:** make the registry entry match the workflow, not the other way around, and keep the workflow file name stable.
  For crates.io remember that the first release of a new crate cannot use trusted publishing at all.

### 4. Mach-O install name does not resolve

- **Mechanism:** the consumer's `LC_RPATH` entries do not cover the directory that holds the dylib, so `@rpath/libtensor_core.1.dylib` is not found.
  CMake's default install name is `@rpath/...` (CMP0042), so a failure here is a consumer or packaging problem, not CMake choosing an absolute path.
- **Diagnosis:** `otool -D` on the dylib shows its install name, `otool -l <binary> | grep -A2 LC_RPATH` shows the consumer's search paths, and `otool -L` shows what the consumer asked for.
- **Recovery:** set an install-time rpath such as `@loader_path/../lib` on consumers (`INSTALL_RPATH`), or let `delocate-wheel` copy the library into the wheel and rewrite the references.

### 5. Dirty tree or MSRV failure during `cargo publish`

- **Mechanism:** an earlier job step left untracked or modified files, so cargo refuses to package without `--allow-dirty`, or the active toolchain is older than `rust-version`.
- **Diagnosis:** `git status --porcelain` in the publish job, and `rustc --version` against `rust-version`.
- **Recovery:** generate files outside the source tree or ignore them, never pass `--allow-dirty` in the release job, and add a separate job that runs `cargo +<msrv> check`.

### 6. `abi3` wheel on a free-threaded interpreter

- **Mechanism:** a `cp311-abi3` wheel is a GIL-build artifact.
  PEP 803 says free-threaded builds do not load `abi3` extensions, and PEP 703 changed the object header (it carries `ob_tid`, `ob_ref_local`, and `ob_ref_shared`).
- **Diagnosis:** `python -VV` and `sysconfig.get_config_var("Py_GIL_DISABLED")` on the failing interpreter, and the wheel tag list.
- **Recovery:** ship `abi3t` (Python 3.15 and newer) or version-specific free-threaded wheels, and list them in the build matrix.

### 7. Version drift between components

- **Mechanism:** the tag says 1.2.1 while a manifest still says 1.2.0, so one registry receives a build that is mislabeled or rejected as already published.
- **Diagnosis:** compare the tag with `CMakeLists.txt`, `conanfile.py`, `Cargo.toml`, and `pyproject.toml`.
- **Recovery:** fail the pipeline's first job on a mismatch, and keep one source of truth for the version where the build systems allow it.

### 8. Shared build cache poisoning in the release job

- **Mechanism:** a release job restores a cache that a less-trusted workflow (a pull request build, for example) could write to, so attacker-controlled bytes enter the build before signing.
  The Ultralytics investigation pointed at exactly this: the build used the GitHub Actions cache.
- **Diagnosis:** compare the cache keys and the workflows allowed to write them; check whether provenance names a build that restored a cache.
- **Recovery:** build release artifacts from a clean checkout with no restored caches, accept the slower build, and keep caches for pull request and nightly jobs only.

### 9. Mutable action tags in the workflow

- **Mechanism:** `uses: owner/action@v1` resolves a tag or branch at run time, and a compromised maintainer account or action repository can move it.
  tj-actions/changed-files showed this with retroactively re-pointed version tags.
- **Diagnosis:** `grep -n "uses:" .github/workflows/*.yml` and look for references that are not 40-hex commit SHAs.
- **Recovery:** pin every third-party action to a full commit SHA with the version in a comment, resolve SHAs with `gh api repos/OWNER/REPO/commits/TAG --jq .sha`, and let a dependency bot propose bumps for review.
  Note that `rust-lang/crates-io-auth-action@v1` is a branch, not a tag, which makes pinning more important there.

### 10. Trusted publishing from a reusable workflow

- **Mechanism:** the PyPI publish action documents that trusted publishing cannot be used from within a reusable workflow, so the token exchange fails or the identity does not match the registered workflow.
- **Diagnosis:** the registry's error names the claims it saw; compare `workflow_ref` and `job_workflow_ref` with the registered workflow file.
- **Recovery:** keep the publish job in the top-level (non-reusable) workflow and call reusable workflows only for build and attestation.

### 11. Stale tokens left beside a trusted publisher

- **Mechanism:** the project migrated to trusted publishing but kept an old API token in repository secrets, so an attacker who runs code in the workflow publishes with the token and leaves no publish attestation.
- **Diagnosis:** the registry's token list shows tokens unused for months while releases continue; releases without matching source activity or attestations are the signal the PyPI analysis used.
- **Recovery:** revoke the tokens, delete the secrets, and make the verification step in Step 9 a release gate.

## Pitfalls

> [!warning] Pitfalls:
> 1. **Long-lived registry tokens in repository secrets.**
>    A stolen `PYPI_API_TOKEN` or `CARGO_REGISTRY_TOKEN` works from anywhere until someone rotates it.
>    Trusted publishing exchanges the workflow's identity for a credential that PyPI documents as valid for 15 minutes.
>    Use it everywhere it is supported, and remember that crates.io needs one manual first publish.
>
> 2. **Exporting every symbol from a shared library that lives in a plugin ecosystem.**
>    Hidden visibility keeps your private symbols out of the dynamic symbol table, so another library in the same process cannot interpose them and your calls cannot be redirected.
>    The lab measures the effect: only the four C API functions are exported, and the planted helper is not.
>    On ELF, `-Wl,--exclude-libs,ALL` additionally hides symbols from static libraries you link.
>    `-Wl,-Bsymbolic-functions` binds calls inside the library to its own definitions, but it is an ELF linker option and does not hide anything.
>
> 3. **Hardcoded or missing runtime search paths.**
>    A library that needs a sibling library must say where it is relative to itself: `$ORIGIN` in `DT_RUNPATH` on Linux and `@loader_path` in an `LC_RPATH` entry on macOS.
>    Build-directory paths baked into the binary work on the build machine and nowhere else.
>
> 4. **Assuming auditwheel never bundles OpenSSL.**
>    The manylinux_2_28 whitelist in auditwheel's policy file lists glibc and a few other system libraries (for example `libc.so.6`, `libm.so.6`, `libstdc++.so.6`, `libgcc_s.so.1`), and does not list `libssl` or `libcrypto`.
>    A wheel that links OpenSSL dynamically therefore gets its own copy bundled into `<package>.libs/`, next to whatever OpenSSL the interpreter's `ssl` module uses.
>    Avoid linking OpenSSL into extensions, or accept and test the two-copy situation.
>
> 5. **Treating a version-controlled SBOM as a build record.**
>    A list written by hand drifts from what was built.
>    Derive components from the build outputs (a Conan graph, `cargo metadata`, the wheel's `METADATA`, or `syft` on the release directory) and sign the SBOM with the artifacts.
>
> 6. **Publishing from a matrix.**
>    Crates.io does not accept the same version twice, so parallel jobs that all run `cargo publish` race.
>    Run `cargo publish --dry-run` in the matrix if you want, and publish from a single job.
>
> 7. **Believing the PyPI attestation and the GitHub attestation are the same object.**
>    The first is a PEP 740 attestation stored by PyPI for each uploaded file; the second is stored by GitHub and checked with `gh attestation verify`.
>    Verifying one says nothing about the other, so write down which one your consumers are told to check.
>
> 8. **Calling a clean `cargo check` an MSRV check.**
>    A modern compiler accepts a manifest that declares an old minimum.
>    The lab proves that cargo enforces the field, not that the crate builds on the declared version.

## At Scale

```text
Team Scale:        1 Engineer              1,000 Engineers                50,000 Engineers
                   ----------              ---------------                ----------------
Repo Strategy:     One polyglot repo       Polyglot monorepo              Federated monorepo or many repos
Release Trigger:   Manual tag push         Merge queue, release branches  Release trains, automated drift scans
Build Cache:       Local compiler cache    Shared sccache, Conan remote   Remote execution and CAS (Bazel/Buck2)
Provenance Gate:   Optional manual verify  Signed bundles + attestations  Admission control on provenance
Registry Topology: Public registries       Internal mirror or proxy       Regional mirrors with promotion gates
```

Decision rules:

1. **Pick the version policy before the pipeline.**
   Lockstep versions make the release a single event and make the version gate trivial; per-component tags let teams ship independently but need a compatibility table between the C++ ABI version and the wheels that wrap it.
   Choose lockstep until a component needs a different cadence.
2. **Filter by path, but never skip the packaging checks that protect consumers.**
   Path filters (for example `git diff --name-only <base> <head>`) decide which build jobs run; the version gate, the symbol-export check, and the include-list check should run on every pull request, because they fail cheaply.
3. **Cache compilation, not trust.**
   Shared compiler caches such as `sccache` cut CI minutes; a content-addressed remote execution system goes further and is the subject of [[Capstone-Hermetic-Cached-Monorepo-Build]].
   Neither changes what a release must prove about its outputs.
4. **Mirror the registries you depend on and publish through a promotion path.**
   Builds that read only from an internal proxy keep working during a public outage and let you block a malicious or yanked upstream version once for the whole fleet.
5. **Enforce at the deployment boundary.**
   Admission controllers such as the Sigstore policy controller, Kyverno, or OPA Gatekeeper can require a valid signature from an expected workflow identity and an attached attestation before an artifact runs.
   Write the policy against the exact identity strings the pipeline produces, and test it with a deliberately wrong identity.
6. **Choose provenance tooling by maintenance status.**
   GitHub artifact attestations are a maintained path to SLSA Build L2, and L3 when run from a reusable workflow, according to GitHub's documentation.
   `slsa-github-generator` states that it is no longer actively maintained, so adopt it only with a plan for its replacement.

## Practice Drill

Run this drill to practice binary auditing and release verification:

1. Copy `code/11-Arena-and-Capstones/capstone_polyglot_packaging/` to a scratch directory and run `bash run.sh` once to see the baseline.
2. In `core/CMakeLists.txt`, remove the `CXX_VISIBILITY_PRESET hidden` line and predict the Phase 1 failure before running.
   (The exported-symbols check should fail because the C++ helper in `tensor_core.cpp` becomes visible.)
3. In `python/Cargo.toml`, remove the `abi3-py311` feature and predict the Phase 3 failure.
   (The wheel tag should no longer be `abi3`.)
4. In `crates/tensor-core/Cargo.toml`, delete the `include` list and predict whether Phase 2 fails.
   (Look at what the planted files do.)
5. Add a dependency on a system library to `python/Cargo.toml` through a build script, and predict how the link audit reports it.
6. Write down the one-line `cargo +1.75.0 check` job you would add for the MSRV and where it belongs in the decision tree.
7. Time the whole exercise; a practiced engineer should finish steps 2 to 5 in under 20 minutes.

## Interview Questions

### L5: Predict the output of a manylinux install

**Question:**
A wheel named `tensor_py-0.1.0-cp311-cp311-manylinux_2_28_x86_64.whl` is installed with `pip` on three x86-64 systems, each with Python 3.11:
1. Ubuntu 20.04 (glibc 2.31).
2. Debian 10 (glibc 2.28).
3. Alpine Linux 3.19 (musl 1.2.4).

Predict success or failure on each and name the check pip performs.

> [!success]- Answer
> 1. Ubuntu 20.04 succeeds, because 2.31 is not older than 2.28.
> 2. Debian 10 succeeds, because 2.28 equals the floor.
> 3. Alpine fails with an error that the wheel is not a supported wheel on this platform.
>
> The check is on the filename tags, before any archive is unpacked.
> The installer builds the list of tags the running interpreter supports.
> PEP 600 defines `manylinux_${GLIBCMAJOR}_${GLIBCMINOR}_${ARCH}` as valid where the host glibc is that version or newer, so a glibc 2.31 host supports `manylinux_2_31` and every lower minor version.
> On a musl system the interpreter generates `musllinux_*` tags (PEP 656) and no `manylinux_*` tags, so none of them matches the wheel.

---

### L5: What `abi3` promises and what it does not

**Question:**
Explain the difference between a `cp311-cp311` wheel and a `cp311-abi3` wheel.
Then say what happens to an extension that uses `PyTuple_GET_ITEM` when you define `Py_LIMITED_API`, and what a tool such as `abi3audit` can and cannot catch.

> [!success]- Answer
> A `cp311-cp311` wheel is built against the full C API of one CPython minor version and is loaded only by that version.
> An `abi3` wheel is built against the limited API (PEP 384), which is meant to be stable across later 3.x releases, so one wheel loads on 3.11 and newer GIL-enabled builds.
> `Py_LIMITED_API` set to a version value tells `Python.h` to expose only the API compatible with that stable ABI version.
> The Python documentation notes that the macro variants of accessors, such as `PyList_GET_ITEM`, are not part of that API while the function forms, such as `PyList_GetItem`, are.
> So code using `PyTuple_GET_ITEM` stops compiling under `Py_LIMITED_API`; the right fix is the function form.
> PyO3's `abi3-py311` feature does this for you by compiling only against the limited API.
>
> `abi3audit` inspects symbols: it flags symbols starting with `Py_` or `_Py_` that are not on the stable list, including inlined helpers such as `_Py_DECREF` when they appear in the symbol table.
> It works from the symbol table, so a macro or struct-offset use that leaves no symbol is invisible to it, a stripped symbol table can hide inlined helpers, and its README says it cannot catch dynamic violations such as a `dlsym` call at run time.
> The same README explains why the tool exists: nothing enforces `abi3` at install or run time, so a wheel tagged `abi3` is simply assumed to be `abi3`.
> Free-threaded builds do not load `abi3` wheels at all (PEP 803); `abi3t` exists for them.

---

### L6: Debug this: segfault after importing two native packages

**Question:**
A Python process imports `oldanalytics`, then `pyorder`, then calls into `liborder.so`.
It crashes inside `std::string::_M_assign` in `libstdc++.so.6`, called from `OrderBook::add_order()` in `liborder.so`.
`oldanalytics` ships its own copy of `libstdc++.so.6`.
Give two mechanisms that can produce this, how you would tell them apart, and what you change in the build.

> [!success]- Answer
> **Mechanism A: soname reuse.**
> The dynamic loader treats a library with the same SONAME as already loaded and reuses it.
> If `oldanalytics` caused an old `libstdc++.so.6` to be mapped first, `liborder.so` binds to it instead of the system library.
> A version requirement such as `GLIBCXX_3.4.30` that the old copy lacks normally produces a load error rather than a crash, but a copy that satisfies the symbol names with a different layout or ABI flag (for example `_GLIBCXX_USE_CXX11_ABI`) can produce corruption.
>
> **Mechanism B: symbol interposition.**
> If a library is loaded with global scope (`RTLD_GLOBAL`) or injected, its exported symbols such as `operator new` or `std::string` members are found first by later libraries whose own references are not bound locally.
> Python loads extension modules with `RTLD_LOCAL` by default on Linux, so check whether something changed the flags (`sys.getdlopenflags()`).
>
> **Telling them apart:**
> - `cat /proc/<pid>/maps` shows which `libstdc++` files are mapped, and from where.
> - `LD_DEBUG=bindings` shows which library each symbol binds to.
> - `readelf -d` on each extension shows the NEEDED and SONAME entries.
>
> **Build changes:**
> - Compile with `CXX_VISIBILITY_PRESET hidden` and mark only the C API, so nothing else can be interposed.
> - On ELF add `-Wl,--exclude-libs,ALL` to hide static dependencies' symbols.
> - Expose a C API across the module boundary instead of `std::string` and other standard library types.
> - Let `auditwheel repair` rename bundled libraries with a hash so two wheels that bundle the same library name can coexist.
> - Never rely on `-Bsymbolic-functions` alone: it affects how the library binds its own function calls and does not protect data symbols or hide anything.

---

### L6: Keyless signing, step by step

**Question:**
How does Sigstore sign without long-lived keys?
List the steps between the CI job, Fulcio, the log, and a verifier, and say why an expired certificate does not let an attacker forge signatures.

> [!success]- Answer
> 1. The signer generates an ephemeral key pair in memory.
> 2. The CI job obtains an OIDC ID token from GitHub (this needs `id-token: write`).
> 3. The signer sends the token and the public key to Fulcio, which verifies the token with the identity provider and issues a certificate that binds the public key to the identity in the token, for example the workflow reference.
>    The certificate is valid for 10 minutes (Sigstore documentation).
> 4. The signer signs the artifact digest, discards the private key, and records the signature and certificate in a transparency log.
> 5. The signer writes a bundle: the certificate (or public key), the signature, and log entry material with an inclusion proof.
>    The bundle format requires at least one transparency log signed entry timestamp or an RFC 3161 timestamp.
>
> A verifier checks the certificate chain against the trusted root, checks that the identity and issuer match what it expects, checks the signature, and checks that the signing time proven by the log entry or timestamp falls inside the certificate's validity window.
> After expiry, the certificate alone proves nothing new: a signature made later has no valid timestamp inside the window, and the private key was never stored.
> With Rekor v2 the log no longer returns signed timestamps, and clients obtain a timestamp from a timestamp authority instead (Sigstore blog, 2025-10).

---

### L6: Conan `package_id` versus Cargo caching

**Question:**
Compare how Conan 2 decides that a prebuilt binary matches with how Cargo decides what to rebuild.

> [!success]- Answer
> **Conan 2.**
> Binary identity is the `package_id`, a SHA-1 of `conaninfo.txt`, which lists the settings, the options, and the requirements (and how each requirement's version enters the hash depends on the `core.package_id` modes).
> A client computes the id locally and asks the remote for exactly that binary.
> A hit downloads it; a miss builds it when `--build=missing` is set.
> The recipe revision and package revision are part of the full reference, not of the hash input.
>
> **Cargo.**
> crates.io serves source packages, not binaries, so there is nothing to download and match.
> Cargo decides what to rebuild inside `target/` with fingerprints of the inputs: the source file state, the compiler version and flags, features, and the resolved dependency graph in `Cargo.lock`.
> Sharing build results across machines is done by external tools such as `sccache`, which hash compiler inputs themselves.
>
> The practical consequence for this pipeline: the C++ ABI choices (compiler, standard library, `build_type`) must appear in Conan settings, while Rust needs no equivalent because every consumer rebuilds from source.

---

### L7: Design an enterprise release architecture

**Question:**
You own releases for a monorepo with 5,000 engineers: a C++ simulation engine, Rust sensor pipelines, and Python evaluation tools.
Requirements: no long-lived credentials on runners, SLSA Build L3 provenance with automated vulnerability gating, a 15-minute P95 for the build critical path, and protection against dependency confusion.
Describe the design and its trade-offs.

> [!success]- Answer
> **Credentials.**
> Use OIDC everywhere a workflow authenticates: trusted publishing for PyPI and crates.io, the identity broker's OIDC federation for the internal registry, and Fulcio for signatures.
> Scope each token to a repository, workflow file, and environment, and give each publish job its own environment and narrow permissions.
> Residual risk: the identity is only as strong as the workflow file's protection, so require review on `.github/workflows` and protect release tags.
>
> **Provenance and gating.**
> Build on hosted, ephemeral runners, produce provenance from a reusable workflow so the caller cannot alter it (GitHub attestations or a generator), and sign a checksum manifest.
> Generate the SBOM from build outputs, gate on vulnerabilities, and let a signed VEX statement with a justification waive a finding rather than editing the scanner's configuration.
> Trade-off: SLSA L3 constrains how builds are structured; it does not make the source trustworthy, which is a separate track.
>
> **Speed.**
> Path-filter jobs, share compiler caches, prebuild toolchain images, and cross-compile on fast x86-64 runners where the target allows it rather than emulating.
> Move the hot subtree to remote execution (see [[Capstone-Hermetic-Cached-Monorepo-Build]]) when the cache hit rate justifies the migration.
> A P95 number needs measurement per job before and after each change; do not promise it from design alone.
>
> **Dependency confusion.**
> Route all package traffic through an internal proxy with explicit namespace-to-source routing, block direct egress from runners, commit lockfiles with hashes, and reserve your internal names on public registries.
> Review new dependencies with an allow-list or an audit tool and keep an SBOM per release so a later advisory can be matched to shipped artifacts.

---

### L7: A critical flaw in a published release

**Question:**
A remotely exploitable flaw is found in the C++ parser shipped in 1.2.0.
Registries are immutable, and customers pin exact versions.
Describe the first four hours.

> [!success]- Answer
> 1. **Do not delete.**
>    Deleting breaks every build that pins the version and removes the evidence.
> 2. **Publish a VEX statement.**
>    Mark the three artifacts (`pkg:conan/tensor_core@1.2.0`, `pkg:cargo/tensor-core@0.1.0`, `pkg:pypi/tensor-py@0.1.0`) `affected` with an action statement, increment the document `version`, sign it, and attach it to a security advisory.
> 3. **Patch from the tagged commit.**
>    Branch from the release tag, apply only the root-cause fix, and bump each package's own patch version (C++ 1.2.1, crate 0.1.1, wheel 0.1.1 here, unless you chose lockstep versions).
>    Run the normal pipeline, because a hotfix path that skips the gates is how the next incident starts.
> 4. **Yank, softly.**
>    `cargo yank` stops new dependents and leaves lockfiles working.
>    On PyPI a person yanks the release in the web UI, because no yank API is documented; installers then ignore it unless an exact pin selects it (PEP 592).
> 5. **Help pinned consumers.**
>    Offer a mitigation they can apply without upgrading (a configuration switch that disables the vulnerable parser path), and a patched build in a private remote under your own governance.
> 6. **Close the loop.**
>    Publish the advisory with affected and fixed ranges, then hold a blameless review of why tests and fuzzing missed the flaw.

---

### L6: Debug this: malicious version published despite trusted publishing

**Question:**
A project publishes with PyPI trusted publishing from a protected GitHub environment.
Versions 2.4.1 and 2.4.2 turn out to contain malware.
The registry shows publish attestations for 2.4.1 but none for 2.4.2, and the repository has no commit or workflow run for either version.
What happened, what separates the two versions, and what do you change?

> [!success]- Answer
> 2.4.1 was published by the project's own workflow, because it carries an attestation signed with that workflow's identity.
> Malicious bytes therefore entered the build or the source: the repository history shows no commit, so look at the build inputs, with a poisoned shared cache and an injected workflow step as the first suspects.
> 2.4.2 has no attestation and no workflow run, so it was uploaded with a credential that does not go through trusted publishing: a leftover long-lived API token.
> This is the shape of the Ultralytics incident in December 2024 as the PyPI blog describes it.
>
> Changes:
> - revoke and delete every API token for the project and rotate any secret the workflow could read,
> - stop restoring caches in the release build and build from a clean checkout,
> - require the GitHub environment on the registry-side publisher entry, since PyPI neither fails nor warns when the job declares an environment that the entry does not require,
> - add the consumer-side verification of Step 9 so that an unattested file is rejected by policy.

---

### L7: Mutable action references

**Question:**
Your release workflow uses `actions/checkout@v7` and a third-party `owner/changed-files@v44`.
Explain how the second can run attacker code without any change to your repository, which control closes it, and why the first is also not fully closed by the same control.

> [!success]- Answer
> A tag is a movable ref.
> In the tj-actions/changed-files compromise (2025-03-14 to 2025-03-15) the attacker re-pointed existing version tags to a malicious commit, so every workflow referencing those tags ran the new code at its next run.
> The control is pinning `uses:` to a full commit SHA, which cannot be re-pointed, with a bot that proposes reviewed bumps.
> It also applies to first-party actions, because the trust question is the same: a SHA is an exact byte-for-byte statement, a tag is a promise.
> Pinning does not by itself make the pinned code safe, since the commit you pin may already be bad, so it must be paired with review of bumps, the least-privilege `permissions:` blocks used here, no long-lived secrets in the runner, and egress monitoring.

---

### L7+: SLSA provenance from a hosted build versus a developer's signature

**Question:**
Compare an artifact signed with a developer's long-lived hardware-backed key against one with SLSA Build L3 provenance and a keyless signature from a hosted workflow.
Which gives stronger guarantees against a compromised workstation, an insider, and malicious source?

> [!success]- Answer
> **Developer key.**
> The signature says that the holder of the key signed these bytes.
> It does not say what source or toolchain produced them, so a compromised workstation yields a perfectly valid signature over bad output.
> A long-lived key also needs rotation and revocation and can be coerced or stolen.
>
> **Hosted build with L3 provenance.**
> SLSA v1.2 Build L3 requires a hardened build platform: runs are isolated from one another, signing secrets are not accessible to user-defined build steps, and provenance is strongly resistant to forgery by tenants.
> The provenance names the repository, commit, workflow, and trigger, and the keyless signature binds those identities to a short-lived certificate recorded in a log.
> That defeats workstation compromise and unilateral insider tampering with the artifact, because producing a valid signature requires running the approved workflow on the platform.
>
> **What it does not cover.**
> Malicious source that passes review builds and signs cleanly, and a compromised build platform is outside the guarantee.
> The source track and code review controls cover the first; the platform's own security covers the second.
> So the hosted build is stronger on the build-integrity question, and neither signs for the trustworthiness of the code itself.

## Further Reading

- PEP 427: The Wheel Binary Package Format 1.0 - wheel layout, `METADATA`, `WHEEL`, and the `RECORD` hash rules the lab verifies.
- PEP 600 and PEP 656 - the exact tag-generation rules for `manylinux_*` and `musllinux_*`.
- PEP 384 and PEP 803 - the stable ABI for GIL builds and the `abi3t` extension for free-threaded builds.
- PEP 592 - how installers must treat yanked releases.
- The PyO3 guide, Building and Distribution - the `abi3`, `abi3t`, and `PYO3_BUILD_EXTENSION_MODULE` rules in one place.
- cibuildwheel FAQ, Building Rust wheels - the supported way to get Rust into a manylinux container.
- auditwheel `manylinux-policy.json` - the exact whitelist that decides which libraries are bundled.
- RFC 3691 and the `crates-io-auth-action` README - the trusted-publishing design and its action.
- PyPI documentation, Trusted Publishers and Yanking - the 15-minute token and the web-only yank.
- Sigstore documentation and the Rekor v2 GA post - the keyless flow, the bundle format, and what changed in the log.
- OpenVEX specification v0.2.0 - the document fields, statuses, and justifications.
- SLSA v1.2 Build requirements and GitHub's artifact attestations documentation - what each level requires and what GitHub claims.
- PyPI blog, Ultralytics Attack Analysis - the best public walkthrough of a trusted-publishing project being attacked and how attestations narrowed the investigation.
- GitHub Advisory GHSA-mrrh-fwg8-r2c3 - the tj-actions/changed-files compromise and why tags are not immutable references.
- `pypa/gh-action-pypi-publish` and `actions/attest` READMEs - the exact permissions, defaults, and the reusable-workflow restriction.
- `gh attestation verify` manual - how a consumer pins a signer workflow.
- Sigstore blog, sigstore.dev and Rekor evolution - why the public-good instance stays on Rekor v1 by default.

## Related

- Prerequisites: [[Python-Cross-Platform-Wheel-Pipelines-with-cibuildwheel]], [[Rust-Publishing-Crates-io-Trusted-Publishing-and-Private-Registries]], [[Cpp-Conan-2-Architecture-and-Binary-Model]], [[Sigstore-Keyless-Signing-Cosign-Fulcio-and-Rekor]], [[SBOM-Standards-SPDX-CycloneDX-and-VEX]]
- Next: [[Capstone-Hermetic-Cached-Monorepo-Build]]
- See also: [[Python-Wheels-Platform-Tags-Manylinux-and-ABI3]], [[Ship-a-Rust-Extension-in-a-Python-Wheel]], [[Drill-Packaging-Manylinux-GLIBC-Symbol-Leak]], [[Contain-and-Roll-Back-a-Bad-Production-Release]], [[Audit-and-Harden-a-GitHub-Actions-Release-Pipeline]], [[Case-Study-Codecov-Bash-Uploader-and-TJ-Actions]], [[10-Development-Practices/README|README]], [[17-Cloud-AI-Engineering/Volume_08_Security_Identity_and_the_Data_Perimeter/Chapter_05_Software_Supply_Chain_Security_SLSA_and_Sigstore|Chapter_05_Software_Supply_Chain_Security_SLSA_and_Sigstore]]
- Lab: `code/11-Arena-and-Capstones/capstone_polyglot_packaging/` (requires: network)
