---
type: paper
track: [sde, distinguished, low-latency, quant-dev]
level:
status: solid
last_reviewed:
sources:
  - "Chris Lamb, Stefano Zacchiroli, Reproducible Builds: Increasing the Integrity of Software Supply Chains, IEEE Software, Vol. 39, No. 2, pp. 62-70, 2022 (arXiv v1 early-access layout dated 2021), https://arxiv.org/abs/2104.06020"
  - "Crossref, Work record for DOI 10.1109/MS.2021.3073045 (volume, issue, pages, issue date 2022-03), api.crossref.org, retrieved 2026-11-26, https://api.crossref.org/works/10.1109/MS.2021.3073045"
  - "Chris Lamb, Ximin Luo, SOURCE_DATE_EPOCH specification, Revision 1.1 (November 2017), Reproducible Builds project, https://reproducible-builds.org/specs/source-date-epoch/"
  - "Reproducible Builds project, Definitions, reproducible-builds.org documentation, 2026, https://reproducible-builds.org/docs/definition/"
  - "Reproducible Builds project, History, reproducible-builds.org documentation, 2026, https://reproducible-builds.org/docs/history/"
  - "Reproducible Builds project, SOURCE_DATE_EPOCH (documentation and tool support list), reproducible-builds.org, 2026, https://reproducible-builds.org/docs/source-date-epoch/"
  - "Reproducible Builds project, Timestamps, Build path, Archive metadata, Stable order for inputs, Stable order for outputs, Randomness, Locales, Recording the build environment, Volatile inputs can disappear, Deterministic build systems, System images, and Cryptographic checksums, reproducible-builds.org documentation, 2026, https://reproducible-builds.org/docs/"
  - "Debian Reproducible Builds team, Variations introduced when testing Debian packages, tests.reproducible-builds.org, page updated 2026-11-26, https://tests.reproducible-builds.org/debian/index_variations.html"
  - "Debian Reproducible Builds team, Overview of various statistics about reproducible builds, tests.reproducible-builds.org, page updated 2026-11-26, https://tests.reproducible-builds.org/debian/reproducible.html"
  - "Debian dpkg developers, deb-buildinfo(5), dpkg-dev 1.23.12 (unstable), Debian manpages, 2026, https://manpages.debian.org/unstable/dpkg-dev/deb-buildinfo.5.en.html"
  - "Debian dpkg developers, dpkg-buildflags(1) (reproducible area: timeless, fixfilepath, fixdebugpath), dpkg-dev, Debian manpages, 2026, https://manpages.debian.org/unstable/dpkg-dev/dpkg-buildflags.1.en.html"
  - "Debian dpkg developers, dpkg-buildpackage(1) (SOURCE_DATE_EPOCH), dpkg-dev, Debian manpages, 2026, https://manpages.debian.org/unstable/dpkg-dev/dpkg-buildpackage.1.en.html"
  - "Reproducible Builds project, disorderfs(1) 0.7.0, Debian manpages, 2026, https://manpages.debian.org/unstable/disorderfs/disorderfs.1.en.html"
  - "Reproducible Builds project, diffoscope: in-depth comparison of files, archives, and directories (release 339, 2026-11-13), https://diffoscope.org/"
  - "Debian reproduce.debian.net maintainers, reproduce.debian.net (rebuilderd, debrebuild, debootsnap, mmdebstrap, sbuild), 2026, https://reproduce.debian.net/"
  - "Free Software Foundation, GCC online documentation: Environment Variables Affecting GCC (SOURCE_DATE_EPOCH), https://gcc.gnu.org/onlinedocs/gcc/Environment-Variables.html"
  - "Free Software Foundation, GCC online documentation: Overall Options (-ffile-prefix-map, -fcanon-prefix-map), https://gcc.gnu.org/onlinedocs/gcc/Overall-Options.html"
  - "Free Software Foundation, GCC online documentation: Debugging Options (-fdebug-prefix-map, -grecord-gcc-switches), https://gcc.gnu.org/onlinedocs/gcc/Debugging-Options.html"
  - "Free Software Foundation, GCC online documentation: Preprocessor Options (-fmacro-prefix-map) and Developer Options (-frandom-seed), https://gcc.gnu.org/onlinedocs/gcc/Preprocessor-Options.html"
  - "LLVM Project, Clang command line argument reference (-ffile-prefix-map, -fmacro-prefix-map, -fdebug-prefix-map), https://clang.llvm.org/docs/ClangCommandLineReference.html"
  - "CrowdStrike, SUNSPOT Malware: A Technical Analysis, CrowdStrike blog, 2021-01-11, https://www.crowdstrike.com/en-us/blog/sunspot-malware-technical-analysis/"
  - "Andres Freund, backdoor in upstream xz/liblzma leading to ssh server compromise, oss-security mailing list, 2024-03-29, https://www.openwall.com/lists/oss-security/2024/03/29/4"
  - "Marc Ohm, Henrik Plate, Arnold Sykosch, Michael Meier, Backstabber's Knife Collection: A Review of Open Source Software Supply Chain Attacks, DIMVA 2020, LNCS 12223, pp. 23-43, https://arxiv.org/abs/2005.09535"
  - "David A. Wheeler, Fully Countering Trusting Trust through Diverse Double-Compiling, ACSAC 2005 paper and PhD dissertation 2009, project page, https://dwheeler.com/trusting-trust/"
  - "Bootstrappable Builds project, Bootstrappable builds (overview), https://bootstrappable.org/"
  - "Russ Cox, Perfectly Reproducible, Verified Go Toolchains, The Go Blog, 2023-08-28, https://go.dev/blog/rebuild"
  - "Open Source Security Foundation, SLSA specification v1.0: Security levels (Build track), slsa.dev, https://slsa.dev/spec/v1.0/levels"
  - "Python Software Foundation, Command line and environment (PYTHONHASHSEED) and What's New In Python 3.7, Python 3 documentation, https://docs.python.org/3/using/cmdline.html"
  - "The Rust Project Developers, std::collections::HashMap, Rust standard library documentation, https://doc.rust-lang.org/std/collections/struct.HashMap.html"
  - "Debian dpkg developers, dpkg changelog (1.20.6, 2021-01-08: enable reproducible=fixfilepath by default; 1.19.1: add fixfilepath), https://metadata.ftp-master.debian.org/changelogs/main/d/dpkg/unstable_changelog"
  - "GNU Make maintainers, NEWS (3.82 and 4.3 wildcard sorting entries), GitHub mirror of the Savannah repository, https://raw.githubusercontent.com/mirror/make/master/NEWS"
  - "GNU Make maintainers, src/read.c (parse_file_seq: glob flags), src/main.c (setlocale), and src/misc.c (alpha_compare uses strcmp), GitHub mirror, https://raw.githubusercontent.com/mirror/make/master/src/read.c"
  - "GNU C Library and Gnulib maintainers, posix/glob.c and lib/glob.c (collated_compare uses strcoll), https://raw.githubusercontent.com/bminor/glibc/master/posix/glob.c"
  - "arXiv, API record for 2104.06020 (single version v1, journal reference IEEE Software, In press), https://export.arxiv.org/api/query?id_list=2104.06020"
  - "Python Software Foundation, compileall - Byte-compile Python libraries (-d, -s, -p), https://docs.python.org/3/library/compileall.html"
  - "The Rust Project Developers, The rustc book: Command-line arguments (--remap-path-prefix), https://doc.rust-lang.org/rustc/command-line-arguments.html"
  - "Bootstrappable Builds project, GNU Mes (Stage0 hex monitor size), https://bootstrappable.org/projects/mes.html"
---

# Paper: Reproducible Builds: Increasing the Integrity of Software Supply Chains (Lamb and Zacchiroli 2022)

> [!summary] Claim:
> A build is reproducible when the same designated source and build dependencies always yield bit-for-bit identical artifacts, whatever the environment; then anyone can rebuild a vendor's binary and compare checksums, so users need not trust the vendor's build farm.
> Lamb and Zacchiroli argue that the obstacles are two classes of leak, uncontrolled inputs (time, paths, environment, locale) and non-determinism (ordering, randomness, uninitialized memory), and that each has a known, small fix, of which `SOURCE_DATE_EPOCH` and compiler prefix maps are the best known.
> Debian's route to over 95% of 30,000+ packages was adversarial rebuilding under 30+ deliberately varied environments, a `.buildinfo` file recording the exact inputs, `disorderfs` to expose directory-order dependence, and `diffoscope` to find the first differing byte.
> The paper stops at the edge of its own guarantee: reproducibility proves the binary matches the source, not that the source is benign, and the compiler that builds both is a recursive trust problem it hands to Bootstrappable Builds.

```mermaid
flowchart LR
    UP["Upstream source<br/>(audited, or trusted by signature)"]
    subgraph VENDOR["Untrusted vendor build farm"]
        VB["Build<br/>source + deps + toolchain"]
        VA["Vendor artifact<br/>checksum 0xBAAD"]
        VB --> VA
    end
    subgraph INDEP["Independent rebuilders"]
        B1["Builder 1<br/>checksum 0x1337"]
        B2["Builder 2<br/>checksum 0x1337"]
        B3["Builder 3<br/>checksum 0x1337"]
    end
    BI[".buildinfo<br/>source version, build-deps, env,<br/>artifact checksums"]
    USER["End user<br/>compare, abort on mismatch"]
    UP --> VB
    UP --> B1
    UP --> B2
    UP --> B3
    VB -.-> BI
    BI -.->|"recreate environment"| B1
    VA --> USER
    B1 --> USER
    B2 --> USER
    B3 --> USER
```

In the diagram, the checksum values 0xBAAD and 0x1337 are the paper's Figure 1 labels, and the dashed edges are the `.buildinfo` path the paper describes for Debian.

## Bibliographic Metadata

- Authors: Chris Lamb (Reproducible Builds project; Debian Project Leader 2017 and 2018, per the author bios) and Stefano Zacchiroli (Universite de Paris, on leave at Inria; Software Heritage co-founder and CTO; Debian Project Leader 2010-2013).
- Title: "Reproducible Builds: Increasing the Integrity of Software Supply Chains".
- Venue: IEEE Software, Vol. 39, No. 2, pp. 62-70, issue date March 2022 (Crossref record, retrieved 2026-11-26).
- DOI: 10.1109/MS.2021.3073045.
- Preprint: arXiv:2104.06020, v1 submitted 2021-04-13, category cs.SE; the 10-page v1 carries the IEEE Software early-access layout with the header "May/June 2021".
- Provenance of this note: every statement attributed to "the paper" below was read in arXiv v1, not in the 2022 print version, so wording and figures in the final published text may differ (the arXiv listing shows a single version, v1, with the journal reference "IEEE Software, In press", and the print text is paywalled; IEEE Xplore, the DOI resolver, and the Computer Society page returned no article text when fetched on 2026-11-28, so Crossref confirms only volume, issue, pages, and date).
- Companion primary artifacts the paper cites: the `SOURCE_DATE_EPOCH` specification (Lamb and Luo, 2017), the Reproducible Builds project at `reproducible-builds.org`, and Debian's `.buildinfo` format.

The seed for this note describes the paper as a "case study and retrospective".
It is better read as a practitioner overview with one long case study (Debian) and an explicit hand-off, in its last section, to Bootstrappable Builds for the compiler-trust problem.
The paper never mentions Wheeler's Diverse Double-Compiling by name; the seed's phrase "complementing diverse double-compiling" is this note's framing, not the authors' (checked: no occurrence of "double", "Wheeler", or "DDC" in the arXiv v1 text).

## The Core Problem

The paper opens with Thompson's 1984 observation that no amount of source-level scrutiny protects you from untrusted code, and narrows it to Free and Open Source Software.
Anyone can read FOSS source, but almost all software is distributed as pre-built binaries, so an attacker can alter code during compilation or distribution rather than in the repository.
[[Paper-Reflections-on-Trusting-Trust]] owns Thompson's compiler-trojan attack and its mechanism; this note takes it as the premise.

The threat model the paper states, in its own terms:

| Vector | Paper's wording | Which control stops it |
| :--- | :--- | :--- |
| Compromised distribution build server | A distribution "might compile safe software on compromised servers" and spread malicious executables | Independent rebuild and comparison |
| Coerced engineers | Engineers "explicitly coerced into incorporating vulnerabilities" | Source review, not reproducibility (the coerced change is in the source everyone builds) |
| Compromised developer machine ("evil maid") | Developers unwittingly distribute tainted binaries via app stores and other channels | Independent rebuild, provided the tainted binary is not the only build anyone makes |
| Build-time injection | SolarWinds Orion (December 2020): malicious code injected into executables at build time | Independent rebuild from the published source |

The paper cites "174 similar attacks" detailed in the literature, citing Ohm et al.
That source's abstract describes a dataset of 174 malicious packages used in real attacks and distributed through npm, PyPI, and RubyGems, so most of those are malicious packages uploaded to registries, not build-time injections like SolarWinds (checked against the arXiv abstract of Ohm et al.).
The distinction matters for scoping: reproducible builds defend the source-to-binary step and do nothing against a malicious package that is simply the source.

Scope limit, stated by the authors: the approach "is only applicable if the software sources are widely available", because detecting malware directly in binaries is inefficient when source can be audited.

### The SolarWinds case in build-system terms

The paper uses SolarWinds as motivation and does not analyze it.
CrowdStrike's technical analysis of SUNSPOT, the implant used against the Orion build, shows exactly the shape reproducible builds target.
SUNSPOT monitored running processes for `MsBuild.exe`, found the Orion solution being built by reading the command line out of the process's memory, and replaced one source file in the solution directory (`InventoryManager.cs` in the analyzed sample) with a variant containing the SUNBURST backdoor, while the build ran.
It also verified a hash of the replacement code and took other precautions so that the build would not fail and alert developers.
Analysis, not a fact from the paper: the backdoored source existed only on the compromised build server, so any independent party building the published source would have produced a binary without SUNBURST, and the checksums would have diverged.
That conclusion assumes the Orion build was bit-reproducible in the first place, which neither the paper nor CrowdStrike establishes.

## Key Innovation

The paper's contribution is a framing plus a field-tested playbook, not a new algorithm.

1. **A property, stated so that it can be checked.** Definition 1: the build process of a software product is reproducible if, after designating a specific version of its source code and all of its build dependencies, every build produces bit-for-bit identical artifacts, no matter the environment in which the build is performed.
2. **A trust model built on that property.** Trust in a version is established at the top of the chain by auditing source or trusting its developers; the user then compares checksums of downloaded binaries with expected values for that version and aborts on mismatch.
3. **Two sources for the expected checksums.** Either a limited set of trusted parties publishes statements ("building this source release yields these executables"), or distributed consensus among loosely knit, semi-trusted builders, where the checksum reported by at least 50% of the builders "may be the one to trust".
4. **A taxonomy of why builds differ.** Uncontrolled inputs and build non-determinism, with the preferred fix being to make build code depend only on legitimate inputs rather than to "jail" the environment.
5. **An empirical case.** Debian's seven-year effort showed the approach scales to a distribution of 30,000+ packages.
6. **A QA argument.** Reproducibility testing is cheap, mechanical, and finds unrelated bugs, including a shared-secret security bug.

Two definitions are in circulation, and they differ in a way that matters.
The paper's Definition 1 says "no matter the environment".
The Reproducible Builds project's own definitions page says a build is reproducible if, "given the same source code, build environment and build instructions, any party can recreate bit-by-bit identical copies of all specified artifacts", and lists relevant environment attributes (dependencies and their versions, build flags, environment variables as far as the build uses them, for example the locale).
The first is environment-independent; the second is environment-recorded.
Russ Cox's Go post names the strongest form "perfectly reproducible", meaning the only relevant input is the source code, and reports that Go 1.21.0 is the first Go toolchain with that property.
Debian's practice sits in between: it records the environment in `.buildinfo` (the second definition) while testing against deliberately varied environments to shrink what has to be recorded (an attempt at the first).

## Mechanism Details

[[Hermetic-and-Reproducible-Builds]] owns the full mechanism catalog (variation taxonomy, `SOURCE_DATE_EPOCH` handling, prefix maps, archive metadata, hermeticity).
This section follows the paper's structure and adds only what the paper's claims need, with current details checked against primary documentation.

### 1. The two classes of unreproducibility

The paper splits the causes as follows.

- **Uncontrolled build inputs.** The toolchain lets the surrounding environment affect output: system time, environment variables, the build location on the filesystem.
  The paper compares this to breaking encapsulation: a tight coupling between a high-level process and low-level implementation details.
- **Build non-determinism.** Aspects of the build behave non-deterministically and the "random" behavior is encoded in artifacts: the state of a pseudorandom generator, the arbitrary order of process scheduling.

Jails (sanitized canonical build environments) are the approach "taken by early projects such as Bitcoin and Tor", per the paper.
Its objections: slower builds, technical and social restrictions on developers, and most jails "cannot address non-determinism issues either".
The history page dates Gitian's first versions to 2011, driven by Bitcoin's need to trust downloads, and Mike Perry's Tor Browser work to the post-2013 disclosures.

### 2. The causes, with the paper's examples and what has changed

| Cause | Paper's example | Paper's fix | Detail verified against primary docs |
| :--- | :--- | :--- | :--- |
| Timestamps | C `__DATE__` in a usage string; `help2man` embeds the current date by default; TeX `\date` | Avoid embedded timestamps; otherwise use `SOURCE_DATE_EPOCH` | GCC documents `SOURCE_DATE_EPOCH` as replacing the current date and time in `__DATE__` and `__TIME__` |
| Build paths | `__FILE__` in `fprintf`; assertions; logs; detached debug symbol locations; ELF `RPATH` | `-ffile-prefix-map` and `-fdebug-prefix-map` | Details in the path section below |
| Filesystem ordering | PikePDF located sources with Python `glob`, which inherits `readdir(3)` order, so objects were linked in arbitrary order | Impose a deterministic order, for example an explicit `sort()` | `readdir` order is unspecified; the project docs add that sort order itself depends on locale |
| Archive metadata | `.tar` stores user ownership and times from the build user | `tar --owner=0 --clamp-mtime=T`, or normalize with `touch` and `SOURCE_DATE_EPOCH` | Documented flags in the archive section below |
| Randomness | Perl hash iteration; Python `dict` "in Python < 3.7"; parallel completion order | Sort results, seed randomness to fixed values | Corrected for Python in the randomness section below |
| Uninitialized memory | FAT filesystem unused regions; alignment padding; GNU mtools `direntry_t` | `memset` the struct (Listing 4, a patch to `initializeDirentry`) | Same class MemorySanitizer finds, see [[Paper-MemorySanitizer]] |

#### Time

The paper calls timestamps "by far, the biggest source of unreproducibility", and the project docs repeat that timestamps make the biggest source of reproducibility issues.
It argues that embedded build timestamps carry little value because they do not say which source version was built, and "older software can always be built later".

The `SOURCE_DATE_EPOCH` specification (revision 1.1, November 2017; revision 1.0 was September 2015) defines the contract precisely:

- The value is a UNIX timestamp, seconds excluding leap seconds since 1970-01-01 00:00:00 UTC.
- It MUST be exported through the usual environment mechanism and MUST be an ASCII integer with no fractional part, "identical to the output format of `date +%s`".
- It MUST be reproducible across executions, depending only on the source, and SHOULD be the last modification time of the source including packaging changes.
- Build processes MUST use it in place of the "current" time for embedded timestamps.
- Where a build embeds a timestamp that is not "current" but is specific to one execution, it MUST use a timestamp no later than the variable's value; this is "timestamp clamping".
- A build process MUST NOT unset the variable for child processes if it is already present.
- Formatting MUST be deferred to runtime when an end user should see the value in their own locale or timezone.
- If the value is malformed, the build process SHOULD exit with a non-zero code.

The paper summarizes it as the last modification time of the source tree "as extracted from the software's changelog file".
Debian's `dpkg-buildpackage(1)` sets it to the timestamp of the latest `debian/changelog` entry if it is not already defined (as of 2026-11, Debian unstable, dpkg-dev 1.23.12).
For upstream developers the specification recommends the date of the last version-control commit, and warns that Git does not update source file timestamps by itself, so old working-tree timestamps can leak into output unless they are also updated.
The project docs give `export SOURCE_DATE_EPOCH=$(git log -1 --pretty=%ct)` as the example.

Clamping is the design idea that lets one number serve two needs.
All source timestamps are assumed to be at or before the variable and all builds to take place after it, so rewriting any timestamp newer than the variable back to the variable preserves source-derived times and erases build-derived ones, at no cost for files that were not touched by the build.
GNU tar's `--clamp-mtime` is the specification's own example.

The spec's motivation also records an objection the authors anticipated: why not just set the system clock.
The project docs answer that a clock set once is not enough for long-running builds, because a tool running near the end would still see a later time, and that a tool honoring the variable respects the user's choice of what "now" means.
The docs add that `libfaketime` (an `LD_PRELOAD` shim for the time functions) is an alternative, and that it breaks when any part of the build relies on time differences; they cite a bad interaction with parallel compilation as a reproducibility issue in Tor Browser.

#### Paths

The paper names `-ffile-prefix-map` and `-fdebug-prefix-map` as options the project introduced with the GCC developers, to embed relative instead of absolute paths.
What the compiler documentation says today:

- `-fdebug-prefix-map=old=new` records debugging information for files in `old` as if they were in `new`, and the GCC manual notes it can change an absolute path to a relative one using `.` for `new`, at the cost of possibly needing to tell GDB where the sources are.
- `-fmacro-prefix-map=old=new` does the same for `__FILE__`, `__BASE_FILE__`, and `__builtin_FILE()` during preprocessing.
- `-ffile-prefix-map=old=new` is documented as equivalent to specifying all the individual `-f*-prefix-map` options, and the same GCC page documents `-fcanon-prefix-map`, which compares canonicalized paths instead of text.
- The project docs date the options: `-fdebug-prefix-map` in all GCC versions and Clang 3.8, `-fmacro-prefix-map` and `-ffile-prefix-map` since GCC 8 and Clang 10.
- Clang's command line reference (as of 2026-11) lists `-ffile-prefix-map` as remapping paths in debug info, coverage mapping, predefined macros, and `__builtin_FILE()`.
- GCC's `-grecord-gcc-switches` is documented as enabled by default and stores the invocation options in `DW_AT_producer`, so the prefix-map flag itself, with its absolute `old` path, can land in the debug info it was meant to scrub; the History page records this as the reason the first attempt had to be paired with `-gno-record-gcc-switches`.

The project docs also document a limit the paper omits: some packages save compile options in the build output, which makes a fixed prefix map insufficient when intermediate files get random names, and `debugedit` rewrites path strings in place without reordering the string hash table, so its output still depends on the original path.
`dpkg-buildflags(1)` carries the Debian wiring: the `reproducible` area has `timeless` (adds `-Wdate-time`, warns on `__TIME__`, `__DATE__`, `__TIMESTAMP__`), `fixfilepath` (adds `-ffile-prefix-map=BUILDPATH=.`, since dpkg 1.19.1), and `fixdebugpath` (adds `-fdebug-prefix-map=BUILDPATH=.`, since dpkg 1.18.5).
The manual says all three are enabled by default (as of 2026-11, dpkg-dev unstable); the project docs written for Debian Buster show `fixfilepath` as an opt-in feature, and the dpkg changelog dates the change: dpkg 1.20.6 (2021-01-08) has "dpkg-buildflags: Enable reproducible=fixfilepath by default", so Debian 11 bullseye, the first stable release with the 1.20 series, is the first with it on by default.

Debian's CI also stopped varying the build path: the 2026-11-26 variations page lists the path as `/build/reproducible-path/$pkg-$ver (not varied anymore)`, and the `.buildinfo` format has a `Build-Path` field that is only emitted for paths starting with `/build/` on Debian and derivatives.
The History page records that Debian decided on a canonical build path after the prefix-map and `debugedit` attempts proved hard, and that a canonical path also eases use of debug packages.
This is a real divergence from Definition 1's "no matter the environment": for paths, Debian chose to fix the environment rather than eliminate the dependence.

#### Order

The paper's `readdir` point: POSIX does not specify the order of results returned by the underlying `readdir(3)`, and some filesystems return different orders "more often" than others, which makes the bug pernicious.
The project docs add the second half of the problem: sorting itself must not depend on locale, so use `LC_ALL=C` with `sort` and note that GNU Make's `$(wildcard *.c)` "sorts according to the current locale" in the docs' words.
GNU Make's own NEWS gives the version history: 3.82 (2010) stopped sorting wildcard results ("the results have been sorted up until this release"), and 4.3 (2020-01-19) restored it ("All wildcard expansion within GNU Make, including $(wildcard ...), will sort the results"); NEWS does not say whether that sort follows the locale, but the source does: GNU Make's `parse_file_seq` calls `glob(name, GLOB_ALTDIRFUNC, ...)` without `GLOB_NOSORT`, `main` calls `setlocale(LC_ALL, "")`, and both glibc's and gnulib's `glob` sort the result with `qsort` and a `collated_compare` that returns `strcoll(s1, s2)`, so the order follows `LC_COLLATE` (read in the mirrored sources, as of 2026-11); use `$(sort $(wildcard *.c))` regardless, since `$(sort ...)` compares bytewise.
The locales page demonstrates the effect: `echo B a c | tr ' ' '\n' | LC_ALL=fr_FR.UTF-8 sort` gives `a`, `B`, `c`, while `LC_ALL=C sort` gives `B`, `a`, `c` (re-run 2026-11-28 on macOS with `sort` 2.3-Apple, same output).
That page also says the time-format variable is `LC_CTIME`; the category is `LC_TIME` (this note's correction: `locale` on macOS lists `LC_TIME` and no `LC_CTIME`, matching the POSIX locale categories).

#### Randomness

The paper says hash iteration is arbitrary in Perl and in "the `dict` type in Python < 3.7".
Checked against the Python documentation, this is loose.
Python 3.7 made insertion order an official part of the language for `dict`, and the standard-types reference says "Dictionary order is guaranteed to be insertion order" (changed in 3.7), so `dict` iteration is deterministic from 3.7 on.
Hash randomization still applies to `str` and `bytes` hashes by default, and `PYTHONHASHSEED` set to an integer fixes the seed, so iteration over a `set` of strings can still vary between runs unless the seed is fixed or the elements are sorted (the `set` consequence follows from the documented hash salting and is not stated verbatim).
Rust's `HashMap` documentation states that it is randomly seeded by default for HashDoS resistance and that iteration order is arbitrary; the project docs name `build.rs` iteration as a reproducibility hazard and suggest `BTreeMap`.
Perl offers `PERL_HASH_SEED=0` for the same effect as Python's seed, per the project docs.
For GCC with Link-Time Optimization the docs say `-frandom-seed` should be used and, per the GCC manual, it replaces the random numbers GCC uses for symbol names "that have to be different in every compiled file" and for coverage stamps, so the string should be file-specific (a number, or any string, which GCC reduces with CRC32).
Fixing a seed makes output stable but does not make it correct; sorting is the paper's fix because it removes the dependence rather than pinning one random draw.

#### Archive metadata and uninitialized data

For `.tar` the paper's flags are `--owner=0` and `--clamp-mtime=T`.
The project docs document the longer recipe, each element of which closes a distinct leak (GNU tar 1.28 or later for `--sort=name`, 1.29 or later for `--clamp-mtime`; as of 2026-11, Linux GNU tar):

```bash
tar --sort=name \
    --mtime="@${SOURCE_DATE_EPOCH}" --clamp-mtime \
    --owner=0 --group=0 --numeric-owner \
    --pax-option=exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime \
    -cf product.tar build
```

The docs call out PAX headers (GNU tar's pax format adds ctime and atime), zip "extra file attributes" (use `-X` / `--no-extra`), `ar` static libraries (binutils deterministic mode, `D` in `ARFLAGS`), `git archive` (the internal gzip is not guaranteed stable; `gzip -6 -n` on the tar output is more reliable), and cpio initramfs device and inode numbers.
Uninitialized memory is the leak that archive flags and sorting cannot fix: the paper's Listing 4 adds `memset(entry, 0, sizeof(direntry_t))` in GNU mtools so generated FAT directory entries stop embedding uninitialized bytes.

### 3. Adversarial rebuilding: how Debian proved it at scale

The Reproducible Builds project started, in the paper's words, in 2014, "with the aim of making the Debian operating system completely reproducible".
The project's own history dates the DebConf13 discussion to July 2013 and the first dpkg patches to August 2013, so the paper's 2014 is the date of the sustained project and not of the first work.

The history page records the early trajectory, which is the best available evidence of how much of the problem was toolchain rather than packages:

| Date | Rebuild | Reproducible |
| :--- | :--- | :--- |
| 2013-09-07 | David Suarez, variations: time, build path | 24% of 5,240 source packages |
| 2014-01-26 | David Suarez, variations: time, build path | 67% of 6,887 source packages |
| 2014-09-19 | Lunar, 172 core packages, variations: time, file order | 30% |
| 2014-11-11 | jenkins.debian.net, daily since 2014-09-28 | 13,213 (61.4%) of 21,448 packages |

The history page also records that before toolchain fixes it was "not possible to even get a single package to be reproducible", and that the first `hello` build became reproducible only after dpkg patches in August 2013.

#### The CI design

Debian "realized they would need a programmatic way to test for reproducibility".
The paper's CI builds every package in the archive twice in a row, in two independent build environments "deliberately configured to differ as much as possible": the clock of the second build set 18 months in the future, and hostname, language, kernel, and more varied, with 30+ variations applied.
The live variations page (as of 2026-11-26, Linux, Debian CI nodes) shows what the current design is; selected rows:

| Variation | First build | Second build |
| :--- | :--- | :--- |
| `TZ` | `Etc/GMT+12` | `Etc/GMT-14` |
| `LANG` | `C.UTF-8` | `et_EE.UTF-8` on amd64, `nl_BE.UTF-8` on arm64 |
| `LC_ALL` | not set | same value as the second `LANG` |
| uid / gid | 1111 | 2222 |
| `umask` | 0022 | 0002 |
| `/bin/sh` | dash | bash |
| `DEB_BUILD_OPTIONS` | `parallel=N` | `nocheck parallel=M`, M differs from N on amd64 |
| Date | today | 398 days later on amd64 and arm64, plus 6 h 23 min |
| Kernel | one of the host kernels | systematically varied on amd64, not on arm64 |
| Build path | fixed canonical path | not varied anymore |
| Filesystem | `tmpfs` | `disorderfs` temporarily not varied |

Two observations about the paper versus the live page.
The paper's "18 months in the future" is now 398 days, and the paper's "30+" variations is not a number the live page states.
The page also says its set is "just about the potential of reproducible builds of Debian - there will be more variations in the wild", which is the honest framing of any variation set.

#### Exposing directory order: `disorderfs`

The paper says the project built a FUSE filesystem, `disorderfs`, that presents a view of a directory with configurable ordering, and that the CI reverses the filesystem ordering between builds.
`disorderfs(1)` describes it as an overlay FUSE filesystem that introduces non-determinism into filesystem metadata; options include `--shuffle-dirents` (default no, reshuffled on every read), `--reverse-dirents` (default yes), `--sort-dirents` (default no), and `--pad-blocks=N` (adds N to `st_blocks`, default 1) (as of 2026-11, disorderfs 0.7.0, Linux).
The live page says the build-time filesystem for CI runs is `tmpfs` and that `disorderfs` is "temporarily not varied", so the shipped CI no longer exercises directory-order dependence on every run; running it yourself is the way to cover that gap.

#### Recording inputs: `.buildinfo`

Definition 1 needs the inputs to be designated; Debian devised the `.buildinfo` file to record them.
The paper's account: after a build, the exact source version and the versions of all build dependencies are recorded together with checksums of the generated `.deb` files; a second build environment is reconstructed from it and the build repeated; mismatching checksums mean either that the build is unreproducible or that a build host was tampered with.
`deb-buildinfo(5)` (dpkg-dev 1.23.12) defines the format as a `deb822` control file, optionally enclosed in an OpenPGP ASCII-armored signature (RFC 9580), with these fields among others:

| Field | Meaning | Note |
| :--- | :--- | :--- |
| `Format` | Format version, currently 1.0 | Required |
| `Source`, `Binary`, `Architecture`, `Version` | What was built | `Binary` omitted for source-only builds since dpkg 1.20.0 |
| `Checksums-Md5`, `Checksums-Sha1`, `Checksums-Sha256` | `checksum size filename` per file | MD5 and SHA-1 are called weak; SHA-256 is the strong one |
| `Build-Origin`, `Build-Architecture`, `Build-Date` | Where and when | `Build-Date` is information, not an input |
| `Build-Kernel-Version`, `Build-Path` | Only if requested or allowed by vendor pattern | Path emitted only under `/build/` on Debian |
| `Build-Tainted-By` | Reason tags such as `usr-local-has-programs` | Since dpkg 1.19.5 |
| `Installed-Build-Depends` | Exact versions of essential and build-dependency packages, recursively | Required |
| `Environment` | Environment variables known to affect the build, quoted | Multiline |

Listing 5 of the paper excerpts the `.buildinfo` for Debian's `black` package.
The file name rule is `source-name_binary-version_arch.buildinfo` (or `_all.buildinfo` or `_source.buildinfo`).
The History page explains the design choice: `.changes` files are transient by design and not kept in the archive, so a new file, uploaded by reference in `.changes` and added to the archive next to the binaries, was introduced; Arch Linux later chose embedded `.BUILDINFO` files in the package itself, signed as part of the package signature, and the Recording page notes Debian's separately signed files as the contrast.

The paper's attestation example is worth reading as a protocol: "I, Alice, given source X and environment Y, have built a package with checksum K", with Bob verifying that Alice made the claim and comparing her K with his downloaded file.
Debian then hosted "over 20 million `.buildinfo` files in a number of experimental services", and the paper says centralized distribution "inherits many of the issues of the SSL certificate authority ecosystem", citing certificate transparency.
Decentralized distribution and a practical consensus mechanism are named as future challenges.
The current reality (as of 2026-11): `reproduce.debian.net` attempts to rebuild each distributed binary package bit-for-bit using the original `.buildinfo`, with `rebuilderd` calling `debrebuild`, which calls `debootsnap`, `mmdebstrap`, and `sbuild` in a user namespace, and `debootsnap` retrieving exact dependency versions from `snapshot.debian.org` and `metasnap.debian.net`.
The site states the goal is to replicate the build used at publication, not to hunt for variance, which stays with `tests.reproducible-builds.org`.

### 4. Root cause analysis: `diffoscope`

Detecting a mismatch is trivial (compare checksums); the paper says understanding why is hard, and presents `diffoscope` as the answer.
It recursively unpacks archive formats and transforms binary formats into human-readable form, so differences inside a `.class` inside a tarball inside an `.xz` inside a `.deb` inside an `.iso` can be shown.
The paper's worked example is the `dolfinx-doc` package: `diffoscope` shows `CMakeLists.txt` entries in a different order between two builds, which looks like a filesystem-ordering issue fixed by an explicit sort.
The authors immediately note that the same problem might affect all software using CMake and be better fixed there, "alas, diffoscope cannot entirely replace a software engineer's judgement".
Current release: diffoscope 339, 2026-11-13 (as of 2026-11); install with `pip install diffoscope` or `apt install diffoscope`, and `diffoscope --list-tools` lists optional helper tools whose absence reduces output quality.
The hands-on drill is [[Drill-Build-Systems-Hunt-Non-Determinism-with-Diffoscope]].

### 5. Quality assurance as a side effect

The paper's QA argument is the part most often skipped in summaries and the most useful when selling the work internally.
Reproducibility testing implies systematic build testing, and extreme environments flush out latent bugs:

| Finding | What the variation revealed | Reference |
| :--- | :--- | :--- |
| Hardcoded certificate expiry | Builds fail in the future-clock environment | The 18-month clock |
| Timezone assumption | Ruby Timecop test suite failed in rarely used timezones | bugs.debian.org/795663 |
| Wrong hyperlinks | Doxygen links pointed at the build-time location (`/tmp/build/foo/usage.html`) instead of the run-time one | bugs.debian.org/970431 |
| Error text in docs | Manual pages generated by running a program shipped error messages; varied languages made them visible | bugs.debian.org/972635 |
| Shared secret | GBrowse's `ConfigData.pm` held an `OpenIDConsumerSecret` generated at build time, so every user of the package shared one secret; the fix was to generate it at install time | bugs.debian.org/833885 |

The GBrowse case is the strongest argument in the paper: a securely generated secret was created in the wrong phase, and the paper says reproducibility testing is how it was found ("would not have been readily discovered another way").
That is a claim of the authors, who were involved; it is evidence for the technique's side benefits, not a controlled comparison against other detection methods.

### 6. Community, ecosystem, and open problems

The paper lists projects that joined: Arch Linux, coreboot, F-Droid, Fedora, FreeBSD, Guix, NixOS, openSUSE, and Qubes, with Tails shipping reproducible ISO images from 2017, and says the project contributed to hundreds of FOSS projects and to toolchains including GCC, Rust, and OCaml.
Its social point is that fixes belong upstream rather than in distribution patch sets, even though centralized testing in a distribution is the efficient way to find them because of uniform build interfaces.

Open problems the authors name:

- **Signed artifacts.** They cannot be made reproducible without distributing signing keys to builders; detached signatures are one answer, but they need parallel distribution channels for unreproducible files.
- **Mobile apps.** Apart from F-Droid, major app-store build processes are unreproducible or not FOSS, and artifact checksums are hidden from users, which makes distributed validation impossible.
- **Remaining Debian packages.** The residual 5% need fixes "similar in kind", but regressions of previously reproducible packages and volunteer capacity keep it from 100%.
- **The compiler.** "Whether we can trust even reproducible binaries without trusting where our compilers and other toolchain components come from."
  The Bootstrappable Builds answer, as the paper reports it, is that at the time of publication a binary as small as 6 KB was enough to start a chain from TCC to GCC (the figure is in the arXiv v1 text; bootstrappable.org's Mes project page now says Stage0 "starts with just a 280 byte Hex monitor", an undated figure).

## Evaluation and Limitations

### What the paper measures

The paper's quantitative evidence is thin by design: "over 95% of the 30,000+ packages in Debian's development branch" build reproducibly after seven years, a CI that builds each package twice under varied environments, and over 20 million `.buildinfo` files hosted experimentally.
There is no controlled experiment, no cost accounting, no effort-per-package figure, and no measurement of how many users verify anything.
The success measure is "builds twice the same under the test's variations", which is a necessary but not sufficient condition for "a third party can reproduce a vendor's published binary".

### What the live numbers say (as of 2026-11-26)

From the Debian statistics page (Linux, Debian CI, counts of source packages, build host variations as above):

| Suite / arch | Sources | Reproducible | Unreproducible | Fail to build |
| :--- | :--- | :--- | :--- | :--- |
| unstable / amd64 | 41,876 | 39,844 (95.1%) | 1,082 (2.6%) | 652 (1.6%) |
| unstable / arm64 | 41,876 | 39,633 (94.6%) | 1,027 (2.5%) | 752 (1.8%) |
| forky / amd64 | 40,061 | 38,466 (96.0%) | 1,042 (2.6%) | 327 (0.8%) |
| forky / arm64 | 40,061 | 38,238 (95.5%) | 976 (2.4%) | 514 (1.3%) |

The remaining columns (timeouts, dependency waits, not for this architecture, blacklisted) are small.
The same page tests amd64 and arm64 only (the History page records armhf dropped after August 2025), and lists coreboot, OpenWrt, NetBSD, and FreeBSD as tested there, Arch Linux, openSUSE, NixOS, Guix, and F-Droid as tested elsewhere, and Fedora testing as suspended.
Reading these numbers: the percentage barely moved from the paper's "over 95%" to 95.1% on unstable and 96.0% on the forky suite roughly five years later, while the archive grew from "30,000+" to 41,876 source packages, so the ratio has held through substantial growth rather than climbing to 100%.
A source package counts as reproducible only under this CI's variation set, which is not the same as verified by independent rebuilders on diverse infrastructure.

### Limitations: the paper's, and this note's

Limitations the paper states: signing, mobile ecosystems, residual Debian packages and regressions, and the compiler bootstrapping problem.
Limitations of reasoning the paper does not state, flagged as this note's analysis:

1. **Source is the trust root.** Reproducibility says the binary matches the source; it says nothing about whether the source is malicious.
   The 2024 xz backdoor is the cleanest counterexample for the source step: Andres Freund's disclosure states that one portion was "solely in the distributed tarballs", an obfuscated script injected through `m4/build-to-host.m4` that is not in the upstream Git source, and that GitHub's generated "source code" links did not contain it.
   Builders who reproduce from the release tarball would deterministically reproduce the backdoor.
   Closing that gap needs a binding between VCS commit and release tarball, which [[Drill-Supply-Chain-Detect-Tarball-vs-Git-Tag-Backdoor]] drills and [[Paper-in-toto-Supply-Chain-Guarantees]] formalizes as a layout of attested steps.
2. **Independence is assumed, not provided.** The 50% consensus rule is only as strong as the independence of builders.
   If they share a toolchain binary, a mirror, or an operator, one compromise can move many votes.
   The paper says a practical consensus mechanism is future work.
3. **A shared bad compiler passes.** Every builder using the same compromised compiler binary produces identical bad output.
   That is Thompson's attack, owned by [[Paper-Reflections-on-Trusting-Trust]], and the countermeasures are Wheeler's Diverse Double-Compiling (rebuild the compiler with a second, independent compiler and compare) and the bootstrappable-builds work of shrinking the opaque binary seed.
   Reproducible builds complement both and substitute for neither.
4. **Cost of verification falls on someone.** Debian runs rebuilders; most users do not rebuild.
   The control is only as good as the number of parties actually comparing, which is why `reproduce.debian.net` and the `debian-repro-status` tool (mentioned in the Debian 13 release notes, per the History page) matter more than the percentage.
5. **Determinism is not hermeticity.** Rebuilding with the same network-fetched inputs can reproduce a wrong dependency.
   The project docs on volatile inputs call network inputs "volatile" and recommend lockfiles, vendored dependencies, and snapshot services, which [[Lockfiles-Vendoring-and-Offline-Mirrors]] owns.

## Industry Impact

Verified, dated adoptions (each with its source in the list above):

- **Standards and tool support.** `SOURCE_DATE_EPOCH` is honored by GCC for `__DATE__` and `__TIME__`, by Clang from 16.0.0, by CMake from 3.8.0, by Qt 5.13 and later (the build systems page also lists the older `QT_RCC_SOURCE_DATE_OVERRIDE` from 5.11), by Maven through the `project.build.outputTimestamp` property, and the JDK 19 `jar` and `jmod` tools gained a `--date` option (project docs, as of 2026-11).
- **Debian.** Reproducible builds were first mentioned in Debian Policy 4.1.0 (2017-08-21, History page), `reproduce.debian.net` was announced in November 2024, and the Debian 13 release notes explicitly mention reproducible builds, `reproduce.debian.net`, and `debian-repro-status` (August 2025).
- **Arch Linux.** `.BUILDINFO` files from pacman 5.0.0 (early 2016), official reproducibility support in pacman 5.1.0 (May 2018), the first `archlinux-repro` release in November 2019, and an official `rebuilderd` instance announced in April 2020; Arch reported a 100% reproducible container userland in March 2024.
- **Go.** Go 1.21.0 (August 2023) is the first "perfectly reproducible" Go toolchain; Go builds all distributions on a trusted Linux/x86-64 system and a Windows/x86-64 system and requires bit-for-bit identical archives before release, and publishes `gorebuild` so anyone can rebuild current Go versions from Git and compare with `go.dev/dl`.
   The post names the exceptions where a relaxed check is used: the macOS `tar.gz` (contents compared with code signatures stripped), the macOS PKG, and the Windows MSI, which are not rebuilt but are unpacked and compared.
- **Not a requirement of SLSA.** SLSA v1.0 says each ecosystem (or organization) defines exactly how the Build track is implemented, including whether reproducible builds are used; the track is about verifying provenance against expectations. [[SLSA-Framework-Build-and-Source-Tracks]] owns the levels.
- **A different route to the same property.** Nix and Guix make inputs explicit by construction; [[Nix-Store-Derivations-and-Flakes-Internals]] covers how, and the paper lists both as members of the effort.

The Go post is the best independent confirmation of the paper's taxonomy: its list of unintentional inputs (current time via file mtimes into tar and zip, uid and gid, directory names appearing in debug info, compiler version) maps onto the paper's causes almost one to one, and its fix for time is the same idea as `SOURCE_DATE_EPOCH`, putting a timestamp into the source tree (`go/VERSION` carries it) and copying that into archives instead of file mtimes.

## Concept Grounding

| Concept note | What it takes from this paper |
| :--- | :--- |
| [[Hermetic-and-Reproducible-Builds]] | The two-class taxonomy (uncontrolled inputs, non-determinism), `SOURCE_DATE_EPOCH`, prefix maps, archive normalization, and the variation-testing method |
| [[Reproducible-Builds-as-a-Security-Control]] | The verification model: independent rebuilders, checksum comparison, and the compiler-trust boundary the paper hands to Bootstrappable Builds |
| [[Drill-Build-Systems-Hunt-Non-Determinism-with-Diffoscope]] | The `diffoscope` root-cause workflow the paper presents with the `dolfinx-doc` example |
| [[Drill-Supply-Chain-Detect-Tarball-vs-Git-Tag-Backdoor]] | The limit of the guarantee: reproducibility starts from a source artifact, so the source-artifact binding needs its own check |
| [[SLSA-Framework-Build-and-Source-Tracks]] | Provenance as the alternative or complement when a build cannot be independently rebuilt |
| [[Paper-in-toto-Supply-Chain-Guarantees]] | Attestations for steps before and after the build, which reproducibility does not cover |
| [[Paper-Reflections-on-Trusting-Trust]] | The compiler trojan that motivates the paper and bounds what a matching checksum proves |
| [[Nix-Store-Derivations-and-Flakes-Internals]] | Making build inputs explicit by construction, the other route to Definition 1 |

## Commands and Numbers to Know

| Item | Value | Platform |
| :--- | :--- | :--- |
| `SOURCE_DATE_EPOCH` format | ASCII integer seconds since the epoch, same as `date +%s` (as of 2026-11, spec revision 1.1) | Both |
| Debian default source of the value | Timestamp of the latest `debian/changelog` entry, if unset (as of 2026-11, dpkg-dev 1.23.12) | Linux |
| Upstream value from Git | `git log -1 --pretty=%ct` (as of 2026-11) | Both |
| `__DATE__` and `__TIME__` | Replaced by GCC when `SOURCE_DATE_EPOCH` is set (as of 2026-11, GCC docs); Clang 16.0.0 and later per the project's tool list | Both |
| Path remap flags | `-ffile-prefix-map` (GCC 8 and Clang 10 onward per project docs), `-fdebug-prefix-map`, `-fmacro-prefix-map` (as of 2026-11) | Both |
| LTO random names | `-frandom-seed=string`, file-specific so generated symbol names stay distinct per file (as of 2026-11, GCC) | Both |
| Deterministic tar | `--sort=name` (GNU tar 1.28+), `--clamp-mtime` (1.29+), `--owner=0 --group=0 --numeric-owner`, PAX atime and ctime deleted (as of 2026-11) | Linux |
| Deterministic `ar` | `D` modifier, `--enable-deterministic-archives` at configure time; default in Debian binutils since 2.25-6 (as of 2026-11) | Linux |
| Hash seeds | `PYTHONHASHSEED=<int>`, `PERL_HASH_SEED=0` (as of 2026-11) | Both |
| `disorderfs` defaults | `--reverse-dirents=yes`, `--shuffle-dirents=no`, `--sort-dirents=no`, `--pad-blocks=1` (as of 2026-11, 0.7.0) | Linux |
| `.buildinfo` format version | 1.0; `Installed-Build-Depends` and `Build-Architecture` required (as of 2026-11, dpkg-dev 1.23.12) | Linux |
| Debian CI clock offset | 398 days ahead, plus 6 h 23 min, on the second build (as of 2026-11-26) | Linux |
| Debian reproducible share | 39,844 of 41,876 sources, 95.1%, unstable amd64 (as of 2026-11-26) | Linux |
| Paper's claimed share | over 95% of 30,000+ packages in Debian's development branch (paper, 2021) | Linux |
| diffoscope | Release 339, 2026-11-13 (as of 2026-11) | Both |
| Go toolchains | Perfectly reproducible from Go 1.21.0 (2023-08) | Both |

## Multi-Language Comparison

The paper's causes recur in every language; what differs is the idiom.

| Concern | C / C++ | Python | Rust |
| :--- | :--- | :--- | :--- |
| Embedded time | `__DATE__`, `__TIME__`; honors `SOURCE_DATE_EPOCH` in GCC and Clang 16+ | `datetime.utcfromtimestamp(int(os.environ.get("SOURCE_DATE_EPOCH", time.time())))` style, per the project docs | Read the variable yourself (the project docs show a `chrono`-based snippet) |
| Paths in output | `__FILE__`, debug info; `-ffile-prefix-map` | The source path is compiled into each `.pyc` and used in tracebacks (`compileall` docs); `compileall -s`/`-p` (3.9+) strip or prepend it (the paper does not cover this) | `--remap-path-prefix FROM=TO` rewrites path prefixes in all output, including diagnostics, debug info, and macro expansions (rustc book); the drill [[Drill-Build-Systems-Hunt-Non-Determinism-with-Diffoscope]] covers it |
| Iteration order | `readdir`, `glob`, unordered containers | `dict` insertion-ordered since 3.7; `set` of `str` salted unless `PYTHONHASHSEED` | `HashMap` randomly seeded; use `BTreeMap` in `build.rs` |
| Archive building | `tar`, `ar`, `zip` flags above | `zipfile.ZipInfo(date_time=...)` with a fixed time, per the project docs | Per crate packaging (not covered by the paper) |

## Worked Lab Example

This note has no lab; the property is shown by a one-file experiment you can run in a scratch directory.
I ran it once on macOS arm64 with Apple clang 21.0.0 (`/usr/bin/cc`, as of 2026-11) and show that output below; it is not a recorded lab, so there is no expected file and the hash values change with the date and your path.
Compile the same `hello.c` from two different directories by absolute path, compare the object hashes, then add `SOURCE_DATE_EPOCH` and `-ffile-prefix-map`:

```bash
mkdir -p rb/a rb/b && cd rb
cat > a/hello.c <<'EOF'
#include <stdio.h>
int main(void) {
    printf("built %s %s from %s\n", __DATE__, __TIME__, __FILE__);
    return 0;
}
EOF
cp a/hello.c b/hello.c

# 1. plain: expect different hashes (time and path both leak)
for d in a b; do (cd $d && "${CC:-cc}" -c "$PWD/hello.c" -o hello.o -g0 && shasum -a 256 hello.o); sleep 2; done

# 2. fix time only: expect different hashes (the path still differs)
export SOURCE_DATE_EPOCH=1700000000
for d in a b; do (cd $d && "${CC:-cc}" -c "$PWD/hello.c" -o hello.o -g0 && shasum -a 256 hello.o); done

# 3. fix time and path: expect identical hashes
for d in a b; do (cd $d && "${CC:-cc}" -c "$PWD/hello.c" -o hello.o -g0 -ffile-prefix-map="$PWD"=. && shasum -a 256 hello.o); done
```

Observed output of that run (first 16 hex digits of each SHA-256; directories `a` then `b`):

```text
== step1
aca06077af0243de
5a9b99465c8c4f86
== step2
ce2646a3950279a3
36174fbb3f560a62
== step3
7543e6e3af41d3ff
7543e6e3af41d3ff
```

Step 1 differs because both `__TIME__` (two seconds apart) and `__FILE__` differ.
Step 2 still differs because only time was fixed and `__FILE__` carries the absolute directory.
Step 3 is identical because the prefix map rewrites each directory to `.` in `__FILE__`.
An independent re-run (2026-11-28, same compiler, a different parent directory under `/tmp`) gave different digests in steps 1 and 2 and the same `7543e6e3af41d3ff` in step 3, and `strings a/hello.o` showed `Nov 14 2023`, the UTC date of epoch 1700000000, so the compiler did honor the variable.
No step isolates the time leak by itself (step 1 varies time and path together); compiling twice in the same directory two seconds apart without the variable would.
Two traps in the setup: compiling with the relative path `hello.c` from inside each directory makes `__FILE__` identical and hides the path leak, and `-g0` keeps debug info out of the comparison so that only the macros are tested.
This requires a compiler that honors `SOURCE_DATE_EPOCH` in the preprocessor (GCC, or Clang 16.0.0 and later, per the project's tool list).
The full mechanism catalog and a lab on this ground live in [[Hermetic-and-Reproducible-Builds]].

## Pitfalls

> [!warning] Pitfalls:
> - **Treating "reproducible" as "safe".** A bit-identical build of a backdoored tarball is still backdoored; verify the VCS-to-tarball step separately (xz, 2024).
> - **Testing with one environment.** Rebuilding twice in the same container, same user, same clock, same locale proves nothing about unrecorded inputs; Debian varies time zone, locale, uid and gid, umask, shell, parallelism, kernel, and date for exactly this reason.
> - **Setting `SOURCE_DATE_EPOCH` from `date`.** The spec requires the value to be reproducible and to depend only on the source; taking the current time defeats the whole point.
> - **Forgetting source mtimes.** Git does not update source file timestamps, so working-tree times can leak even with the variable set; the spec recommends updating them, and clamping handles the rest.
> - **Pinning instead of removing.** A fixed `PYTHONHASHSEED` or `PERL_HASH_SEED=0` hides order dependence; sorting removes it.
> - **Locale in the sort.** `sort` and `$(wildcard ...)` change order with the locale; force `LC_ALL=C` when order feeds an artifact.
> - **Scrubbing paths but recording the flags.** If compile options are stored in the output, the prefix-map argument itself carries the path; `dpkg-buildflags` says the ideal fix is to stop capturing build flags.
> - **`libfaketime` with parallel builds.** The project docs record a Tor Browser reproducibility issue from this interaction.
> - **Signed artifacts.** An embedded signature makes the artifact unreproducible unless builders hold the key; Go's verifier compares macOS binaries after stripping code signatures.
> - **Quoting percentages without the variation set.** "95% reproducible" is relative to the CI's variations, not to the world's builders.

## At Scale

From one developer to a 1,000-50,000 engineer organization, what changes is who verifies and who pays.

| Scale | Dominant concern | Decision rule |
| :--- | :--- | :--- |
| One developer or small team | Release integrity of one artifact | Pin inputs with a lockfile, set `SOURCE_DATE_EPOCH` from the tag, and build the release twice in two environments before publishing; fix leaks upstream |
| A few hundred engineers | Many services, many build recipes | Put the determinism fix in the shared build rules (prefix maps, archive flags, clamping), not in each recipe, and add a nightly double build with variation |
| 1,000 to 50,000 engineers | Build farm is a high-value target; many languages | Run an independent rebuild lane on separate infrastructure with separate credentials, compare digests before release, and publish a `.buildinfo`-style record per artifact |
| Distribution or platform vendor | Verifiability by outsiders | Publish the inputs record, operate or fund independent rebuilders, and treat a rebuilder mismatch as a release-blocking incident |

Decision rules:

- Use reproducibility as a security control when you ship binaries to parties who cannot read your build farm; use it as a cache and QA signal internally, where its payoff is fewer flaky builds and exact remote-cache hits (see [[Build-System-Theory-Schedulers-and-Rebuilders]] and [[Paper-Build-Systems-a-la-Carte]] for why deterministic outputs enable content-addressed rebuild decisions).
- Prefer removing the dependence on an input over recording it, and record only what you cannot remove, as Debian did with the canonical build path.
- Decide the signing story first: either builders can sign, or signatures are detached and distributed on a separate channel, because a signature inside the artifact ends reproducibility for everyone without the key.
- Independence is the product: two rebuilders sharing your toolchain mirror and your credentials add confidence only against accidents.
- Do not wait for 100%: the live Debian numbers show a long tail of 2% to 3% that has persisted for years; gate on "no regressions" and a tracked burn-down instead.
- Pair with provenance when you cannot rebuild (closed dependencies, proprietary toolchains); [[SLSA-Framework-Build-and-Source-Tracks]] and [[Paper-in-toto-Supply-Chain-Guarantees]] describe attestations that cover what rebuilding cannot.
- When a rebuild mismatches, start with `diffoscope`, not with `cmp`; the first differing byte is rarely the cause.

## Practice Drill

> [!tip] Practice Drill:
> Take any C project you build, and run the double-build experiment in the Worked Lab Example against its real build.
> Build twice in two different directories with `LC_ALL`, `TZ`, user name, and umask varied, with `SOURCE_DATE_EPOCH` set from `git log -1 --pretty=%ct`.
> Predict the first leak before you run `diffoscope a/out b/out`, then fix it at the source of the leak rather than by post-processing, and rebuild until the digests match.
> For a Debian package, do the same with `dpkg-buildpackage`, then compare against a `.buildinfo` you generate, and list which of its fields you would have to record if you could not eliminate that input.
> Stretch: write down the smallest consensus rule that would stop one compromised builder out of three from poisoning a user, and name the shared dependency that would defeat it.

## Interview Questions

> [!question] L5: State the paper's Definition 1 and explain why it says "no matter the environment".
>
> > [!success]- Answer
> > A build is reproducible if, after designating a specific source version and all build dependencies, every build produces bit-for-bit identical artifacts regardless of where it runs.
> > "No matter the environment" is the strong form: it means time, hostname, user, locale, path, and scheduling must not affect output, so a verifier needs no environment record.
> > The project's own definitions page is weaker: given the same source, build environment, and instructions, any party can recreate identical artifacts, which allows recorded environment attributes.
> > Debian is a hybrid: it records inputs in `.buildinfo` and varies the rest in CI to see what the record still leaves out.
> > Go calls the strong form "perfectly reproducible" and reached it in Go 1.21.0.

> [!question] L5: Predict the output of `printf 'B\na\nc\n' | LC_ALL=fr_FR.UTF-8 sort` versus the same command with `LC_ALL=C`; why does it matter for a build?
>
> > [!success]- Answer
> > Per the Reproducible Builds Locales page, the `fr_FR` locale sorts independently of case and prints `a`, `B`, `c`, while the `C` locale sorts by byte value and prints `B`, `a`, `c`.
> > It matters because a build that sorts file names to fix `readdir` order, or that uses `$(wildcard ...)`, produces different link order and archive member order under different locales, so the sort itself becomes an uncontrolled input.
> > The fix is `LC_ALL=C sort`, `$(sort $(wildcard ...))`, or an explicit file list.
> > (Output is from the published page and matched a re-run on macOS on 2026-11-28; the `fr_FR.UTF-8` locale must be installed to reproduce it.)

> [!question] L5: What does `SOURCE_DATE_EPOCH` promise a build tool, and what must a tool do with timestamps that are not "now"?
>
> > [!success]- Answer
> > The variable holds an ASCII integer of seconds since 1970-01-01 UTC, and tools MUST use it instead of the current time for any embedded timestamp.
> > For a timestamp that is not "current" but is specific to one build run, such as a file mtime in an archive, the tool MUST use a time no later than the variable, which is clamping: older source times are kept, newer build times are rewritten to the variable.
> > Tools MUST NOT unset it for children and SHOULD fail on a malformed value.
> > The value itself should depend only on the source, for example the latest changelog entry or the last commit time.

> [!question] L6: Debug this: a release tarball built as user `lamby` and as user `zack` from identical sources has different SHA-256 digests, so what do you check and which flags fix it?
>
> > [!success]- Answer
> > Compare with `diffoscope`, or at minimum `tar -tvf` on both: per the paper, a tar stores each member's owner and times from the build user's environment, and per the project docs also member order, group, permissions, and PAX atime and ctime.
> > The `lamby` versus `zack` difference is the paper's own example of user ownership leaking.
> > Fix with `--owner=0 --group=0 --numeric-owner`, `--sort=name` for order, `--mtime=@$SOURCE_DATE_EPOCH --clamp-mtime` for times, and `--pax-option=exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime` for PAX data; with gzip use `-n`, which the project docs use (`gzip -6 -n`) so the compressor does not write the original file name.
> > Then rebuild under a second user and umask to confirm, because a fix that works for one pair of users can still leak a third attribute.

> [!question] L6: Why does Debian build every package twice under deliberately varied environments instead of simply rebuilding from the `.buildinfo`?
>
> > [!success]- Answer
> > The two activities answer different questions.
> > Variance testing finds unrecorded inputs: if the clock, locale, uid, or hostname leaks into an artifact, two builds under different values differ, and the maintainers can fix the source rather than record more state.
> > Rebuilding from `.buildinfo` verifies that a particular published artifact can be reproduced in the recorded environment, which is what `reproduce.debian.net` does with `rebuilderd`, `debrebuild`, `debootsnap`, `mmdebstrap`, and `sbuild`.
> > Doing only the second leaves the record large and fragile; doing only the first proves the property in the lab but not for a specific shipped binary.
> > The reproduce site says its goal is to replicate the publication build, not to seek out extra variance, which stays with the CI.

> [!question] L6: The paper says the checksum reported by at least 50% of builders may be the one to trust; what does an attacker need, and where does the model break?
>
> > [!success]- Answer
> > Under the paper's model, to make users accept a malicious binary the attacker must take over at least 50% of the builder community.
> > The model breaks where builders are not independent: a shared compiler binary, package mirror, base image, or operator moves all of them together, and builder identity must resist fake builders (the paper does not address this).
> > Exact 50% is also a tie, so a real deployment needs an explicit rule for ties and for builders that simply do not report.
> > The paper itself lists a practical consensus mechanism and decentralized `.buildinfo` distribution as future challenges, noting that centralized distribution inherits the problems of the certificate authority ecosystem.

> [!question] L7: Would reproducible builds have caught the xz backdoor (CVE-2024-3094), and how do you know from the mechanism?
>
> > [!success]- Answer
> > Not by themselves.
> > Freund's report says part of the backdoor was solely in the release tarballs: an obfuscated script added through `m4/build-to-host.m4`, absent from upstream Git, that runs at the end of `configure`.
> > A builder who builds the release tarball reproduces the backdoor bit for bit, so independent builds all agree.
> > Reproducibility guards the source-to-binary step; the tarball-to-commit step needs its own control: compare tarball contents to the tagged commit, build from Git or from `git archive` output, or attest the step with in-toto style links.
> > Reproducible builds still help afterward: once the diff is known, a deterministic build makes the binary delta attributable and the attack easier to confirm.
> > See [[Drill-Supply-Chain-Detect-Tarball-vs-Git-Tag-Backdoor]].

> [!question] L7: A vendor says "we rebuilt, and the checksums match, so the toolchain is trustworthy"; critique this claim.
>
> > [!success]- Answer
> > A match shows that two builds of the same source with the same toolchain agree; it says nothing about whether that toolchain was honest.
> > A compromised compiler that always reinserts its payload makes every build agree, which is Thompson's attack, covered by [[Paper-Reflections-on-Trusting-Trust]].
> > The paper's own answer is to hand the problem to Bootstrappable Builds: minimize the opaque binary seed, citing a 6 KB binary chain from TCC to GCC at publication.
> > Wheeler's Diverse Double-Compiling is the complementary check: rebuild the compiler's source with an independently obtained compiler and compare against the distributed compiler binary.
> > The evidence a rebuild adds depends on the diversity of the toolchains, not on the number of rebuilders.

> [!question] L8+: You own the release infrastructure for a company shipping signed binaries to customers; design a reproducibility program, including signing.
>
> > [!success]- Answer
> > Start with the control objective: a customer or auditor should be able to confirm that a published binary corresponds to a named source commit without trusting the primary build farm.
> > Phase 1 is determinism in the shared build rules: fix time with a source-derived `SOURCE_DATE_EPOCH`, remap paths, normalize archives, pin dependencies with lockfiles or a snapshot mirror, and put the fix in the toolchain wrappers.
> > Phase 2 is a second, independent build lane on separate infrastructure and credentials, comparing digests before release, with variation in CI (clock, user, locale, path, core count) and `diffoscope` on any mismatch.
> > Phase 3 is the signing design: sign detached or sign after comparison, because an embedded signature differs per signer; publish a `.buildinfo`-style record (inputs, environment, digests) alongside each artifact.
> > Phase 4 is external verification: publish the recipe or a verifier, as Go did with `gorebuild`, and accept that relaxed comparisons (such as stripping code signatures on macOS) must be written down.
> > Pair it with provenance (SLSA, in-toto) for steps you cannot rebuild, and track a mismatch as an incident with an owner, not as a warning.
> > Success criteria: zero unexplained mismatches over a quarter, bounded time-to-explain, and an external party reproducing a release.

> [!question] L8+: Argue for or against making bit-for-bit reproducibility a release requirement for every internal service at a 10,000-engineer company.
>
> > [!success]- Answer
> > Against as a blanket rule, for as a tiered policy.
> > The security value is highest for artifacts that leave your control or sit at privileged trust roots (signing services, agents on customer machines, base images, build tools themselves) because there, independent verification changes the threat model.
> > For ordinary internal services the main payoffs are cache hit rate, flaky-build reduction, and the QA side effects the paper reports, which you can buy with a nightly double build and a determinism lint without blocking releases.
> > The cost is long-tail work (Debian has held a 2% to 3% tail unreproducible for years) and constant regression risk (the paper names regressions as one reason it did not reach 100%), so a hard gate on everything converts a security control into a velocity tax.
> > The tiering rule: gate releases for external or privileged artifacts; track a reproducibility score with regression alerts for the rest.

> [!question] L8+: The paper's definition says "no matter the environment", yet Debian fixed the build path rather than eliminating it; is that a violation, and how should a team decide?
>
> > [!success]- Answer
> > Under the paper's strong definition, yes, it is a retreat; under the project's recorded-environment definition, no.
> > Debian's History page records the reasoning: prefix maps and `debugedit` each failed in practice (flags captured into `DW_AT_producer`, string tables not reordered by `debugedit`), a canonical path was easier, and debug packages also benefit because source unpacks in the expected place; `Build-Path` is in `.buildinfo` so a change can be reproduced.
> > The decision rule: eliminate an input when the elimination is cheap and complete (time via `SOURCE_DATE_EPOCH`, ownership via flags); fix the input when elimination keeps leaking (paths in debug information for some toolchains) and the fixed value is recorded; never leave an input both varying and unrecorded.
> > The cost of fixing is that outsiders must replicate the fixed value, for example by building in a container with the same path.

## Further Reading

- Lamb and Zacchiroli, "Reproducible Builds: Increasing the Integrity of Software Supply Chains" (arXiv:2104.06020): the ten-page overview this note summarizes, with the `.buildinfo` and `diffoscope` examples.
- `SOURCE_DATE_EPOCH` specification, revision 1.1: the normative text for the variable and for timestamp clamping, short enough to read in full.
- reproducible-builds.org Documentation: per-topic fixes (timestamps, build path, archives, locales, system images) that this note summarizes and the [[Hermetic-and-Reproducible-Builds]] note expands.
- Debian `deb-buildinfo(5)` and `dpkg-buildflags(1)`: the exact `.buildinfo` fields and the `reproducible` build-flag area.
- `tests.reproducible-builds.org/debian`: the live variations, the live statistics, and the history of the effort.
- `reproduce.debian.net`: how independent verification is wired today (`rebuilderd`, `debrebuild`, `debootsnap`, `mmdebstrap`, `sbuild`).
- diffoscope documentation at diffoscope.org: the root-cause tool, with an online instance.
- Russ Cox, "Perfectly Reproducible, Verified Go Toolchains": an independent worked example of eliminating every relevant input, with a published verifier.
- CrowdStrike, "SUNSPOT Malware: A Technical Analysis" (2021-01-11): a build-server compromise described mechanically, the case reproducible builds are designed against.
- Andres Freund, oss-security post of 2024-03-29: the primary report of the tarball-only portion of the xz backdoor.
- David A. Wheeler, Diverse Double-Compiling: the compiler-trust countermeasure the paper does not name; and bootstrappable.org for the seed-minimization project it does.
- SLSA v1.0 Build track: where reproducibility sits relative to provenance in current supply-chain frameworks.

## Related

- Prerequisites: [[Paper-Reflections-on-Trusting-Trust]], [[Paper-in-toto-Supply-Chain-Guarantees]]
- Mechanism owner: [[Hermetic-and-Reproducible-Builds]]
- See also: [[Reproducible-Builds-as-a-Security-Control]], [[Drill-Build-Systems-Hunt-Non-Determinism-with-Diffoscope]], [[Drill-Supply-Chain-Detect-Tarball-vs-Git-Tag-Backdoor]], [[SLSA-Framework-Build-and-Source-Tracks]], [[Nix-Store-Derivations-and-Flakes-Internals]], [[Lockfiles-Vendoring-and-Offline-Mirrors]], [[Build-System-Theory-Schedulers-and-Rebuilders]], [[Paper-Build-Systems-a-la-Carte]], [[Paper-MemorySanitizer]]
- Lab: none
