---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/cmdline-opts/proto.md"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/cmdline-opts/proto-redir.md"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/cmdline-opts/fail.md"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/cmdline-opts/fail-with-body.md"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/cmdline-opts/tlsv1.2.md"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/cmdline-opts/pinnedpubkey.md"
  - "https://raw.githubusercontent.com/gpg/gnupg/master/doc/gpgv.texi"
  - "https://raw.githubusercontent.com/gpg/gnupg/master/doc/gpg.texi"
  - "https://raw.githubusercontent.com/gpg/gnupg/master/doc/DETAILS"
  - "https://jedisct1.github.io/minisign/"
  - "https://man.openbsd.org/signify.1"
  - "https://raw.githubusercontent.com/sigstore/cosign/main/doc/cosign_verify-blob.md"
  - "https://slsa.dev/spec/v1.0/levels"
  - "https://reproducible-builds.org/docs/definition/"
  - "https://manpages.debian.org/bookworm/apt/apt-secure.8.en.html"
  - "https://raw.githubusercontent.com/pypa/pip/main/docs/html/topics/secure-installs.md"
  - "https://raw.githubusercontent.com/golang/website/master/_content/ref/mod.md"
  - "https://docs.npmjs.com/cli/v10/configuring-npm/package-lock-json"
  - "https://raw.githubusercontent.com/npm/cli/latest/docs/lib/content/configuring-npm/package-lock-json.md"
  - "https://raw.githubusercontent.com/opencontainers/image-spec/main/descriptor.md"
  - "https://raw.githubusercontent.com/opencontainers/distribution-spec/main/spec.md"
  - "https://raw.githubusercontent.com/github/docs/main/content/actions/reference/security/secure-use.md"
  - "https://raw.githubusercontent.com/github/docs/main/content/actions/how-tos/write-workflows/choose-what-workflows-do/find-and-customize-actions.md"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-30066"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094"
  - "https://about.codecov.io/security-update/"
  - "https://www.openwall.com/lists/oss-security/2024/03/29/4"
  - "https://man7.org/linux/man-pages/man3/fexecve.3.html"
---

# Supply Chain Pinning and Verification

> [!summary] Claim
> Pinning replaces a mutable name (a tag, a branch, `latest`, a URL) with an identifier that was decided once, out of band, and checked in code review, and the check only means something if the pin came over a channel the attacker does not control, the comparison fails closed on every malformed input, and the bytes you verified are the bytes you use.

Part of [Shell Security](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- **Mechanism**: a pin is a content digest (`sha256`, a container `@sha256:` digest, a Go `h1:` line, a pip `--hash`), a full-length commit SHA, or a signer identity, stored in your repository and compared against what the name resolves to today.
- **Rule**: fetch to a private file, check the fetcher's status, look the pin up by exact name, compare with a strict test that cannot pass on empty input, then publish or run that same verified copy.
- **Trap**: every step above has a version that looks right and verifies nothing: a digest from the same host as the artifact, a tag instead of a commit, `[ "$got" = "$want" ]` with both empty, a digest matched anywhere in the manifest, a verify-then-run-by-path race, or a `gpg` exit status taken as the verdict.
- **Portability fact**: `sha256sum` is not in POSIX.1-2024 (only `cksum` is), macOS ships both `sha256sum` (Apple, "Darwin 1.0") and `shasum -a 256`, and `set -o pipefail` entered POSIX.1-2024 (Austin Group Defect 789) so older `sh` binaries lack it; the lab hashes on stdin and avoids `-c` so no userland's manifest parser is involved.
- **When not to use it**: do not hand-roll pinning in shell where the package manager already has a hash mode (`pip --require-hashes`, `go.sum` with the checksum database, an npm lockfile `integrity`, a Nix fixed-output hash); shell pinning is for bootstrap, CI glue, and tools no package manager owns.

## Mental model

```mermaid
flowchart LR
  N["Mutable name<br/>tag, branch, latest, URL"] -->|"resolves today to"| B["Bytes from the network"]
  P["Pin in your repo<br/>sha256, commit SHA, signer fingerprint<br/>changed only by a reviewed diff"] --> V{"Strict verify<br/>exact name, one entry<br/>non-empty, 64 hex"}
  B -->|"fetcher status checked<br/>saved to a private file"| V
  V -->|"match"| C["Verified copy<br/>owned by the caller"]
  C --> U["Use that copy<br/>run, install, extract, rename into place"]
  V -->|"mismatch, no pin, empty,<br/>malformed pin file"| F["Fail closed<br/>distinct non-zero status"]
  S["Signature over a manifest<br/>pinned key or identity"] -. "authenticates where<br/>the pin came from" .-> P
  R["Reproducible build,<br/>provenance, transparency log"] -. "lets others check<br/>what the pin names" .-> P
```

A name is a pointer that someone else can move, so the pin sits on the other side of a review: the left column is what the network says today, the top right is what you decided earlier.
Bytes arrive over the network and are written to a private file only after the fetcher reported success, then they meet the pin at a strict comparison that has three failure exits (mismatch, no entry, unusable pin file) and no success path for empty values.
The verified copy, not the original path, is what runs or gets renamed into place, which closes the race between checking and using.
The dotted arrows are the two ways a pin stops being circular: a signature or a transparency log says who vouched for the pin, and a reproducible build says what it names, because otherwise a digest is only a promise that you got the same bytes as the first time.

## How it works

### Names versus identifiers

A pin is useful only because some references can be re-pointed and others cannot.
A Git tag or branch is a mutable ref: GitHub's own guidance says a tag "can be moved or deleted if a bad actor gains access to the repository storing the action", and that pinning to a commit SHA helps because an attacker "would need to generate a SHA-1 collision for a valid Git object payload" (GitHub docs, `secure-use`, as of 2026-11); the companion page puts it as "SHAs are immutable and therefore more reliable than tags or branches" (GitHub docs, `find-and-customize-actions`, as of 2026-11).
The pinned reference must be the full 40 hex digits; the docs say you "must use a commit's full SHA value, and not an abbreviated value" (GitHub docs, `find-and-customize-actions`, "Using SHAs").
The same docs name the cost: a SHA pin means "you will not automatically receive updates for an action, including important bug fixes and security updates", and Dependabot alerts are only created for actions that use semantic versioning, so SHA pinning trades alert coverage for immutability.
A SHA pin also covers only the action you name: GitHub's `secure-use` source says the strongest protection is a workflow dependency lockfile that records "the exact commit for every action your workflows depend on, including transitive dependencies", and that it "supersedes SHA pinning for repositories that adopt it"; that paragraph sits behind a docs feature flag (`actions-workflow-lockfiles`) in the source I read, so check that your GitHub plan offers it before relying on it (GitHub docs `secure-use`, as of 2026-11).

The tj-actions incident is the clean demonstration.
CVE-2025-30066 records that the tags `v1` through `v45.0.7` of `tj-actions/changed-files` "were modified by a threat actor to point at commit 0e58ed8, which contained malicious updateFeatures code" on 2025-03-14 and 2025-03-15, letting remote attackers "discover secrets by reading actions logs"; NVD scores it 8.6 HIGH and CISA added it to the Known Exploited Vulnerabilities catalog on 2025-03-18 (NVD record, as of 2026-11).
Every workflow that said `uses: tj-actions/changed-files@v45` picked up the malicious commit on its next run, and every workflow that named a full commit SHA kept running the old one.

Content-addressed formats make the same split in other ecosystems:

| Ecosystem | Mutable reference | Immutable pin | Verified by |
| --- | --- | --- | --- |
| Git, GitHub Actions | tag, branch | full 40-hex commit SHA | the object ID itself (SHA-1 unless the repository uses SHA-256) |
| Container image | `name:tag` | `name@sha256:<64 hex>` | the client recomputing the digest; OCI says retrieved content SHOULD be verified against the digest when it comes from untrusted sources |
| pip | `pkg>=1.2` | `pkg==1.2 --hash=sha256:...` | `--require-hashes`, all-or-nothing, local hashes only |
| Go modules | `@latest` | `go.sum` `h1:` line | the `go` command, backed by the checksum database |
| npm | semver range | lockfile `integrity` | a sha512 or sha1 Subresource Integrity string per artifact |
| Debian apt | repository URL | `Release` signed by the archive key | apt, down a chain of hashes |
| Shell scripts | URL, `latest` | a digest in a pin file or a signed manifest | your code, which is why this note exists |

The OCI image spec puts the principle in one sentence: "If the digest can be communicated in a secure manner, one can verify content from an insecure source by recalculating the digest independently" (OCI image-spec `descriptor.md`, Digests).
The digest grammar is `algorithm ":" encoded`, and implementations SHOULD let digests with unrecognized algorithms pass validation if they match that grammar.
The distribution spec adds that when the `<tag-or-digest>` of a manifest request is a digest, clients SHOULD verify that the returned manifest matches (OCI distribution-spec, pulling manifests), and the `<tag-or-digest>` of a manifest request MUST be either a digest or a tag of at most 128 characters matching the spec's pattern.

### Where the pin comes from: the trust root

A digest only moves trust.
If the artifact and its digest are fetched from the same place over the same channel, whoever can change one can change the other.
Codecov's Bash Uploader compromise is the textbook case, and also the textbook save: from 2021-01-31 until Codecov secured the script on 2021-04-01, "there were 108 windows of time while the malicious Bash Uploader was affected", and the modification was one added `curl` that posted `git remote -v` and `env` to a third-party server.
It was found because "a customer ... was using the shasum that is available on our Bash Uploader to confirm the integrity of the uploader fetched from https://codecov.io/bash" and saw a discrepancy against the checksum published on GitHub, a second channel.
Codecov's own notice says: "If you conducted a checksum comparison before using our Bash Uploaders as part of your CI processes, this issue may not impact you" (Codecov security update, dated April 15th, 2021 on the page, with page metadata `datePublished` 2021-04-14 and `dateModified` 2022-03-09).

The way to make the trust root explicit is a signature over a manifest, and the tools differ in what they bind:

| Tool | What it verifies | The pinned thing | Script-safe interface |
| --- | --- | --- | --- |
| `gpgv` | a detached or inline OpenPGP signature against a keyring | the keyring file you pass with `--keyring` | exit 0 all fine, 1 at least one bad signature, others fatal; `--status-fd` for machine output |
| `gpg --verify` | the same, with the web of trust | the key you imported plus its trust state | the manual says exit status alone "is thus not an appropriate way to verify a signature by a script" |
| `minisign -V` | an Ed25519 signature | a base64 public key on the command line (`-P`) or a file (`-p`) | `minisign -Vm file -P <pubkey>`; `-H` requires a prehashed input |
| `signify -C` | a signed checksum list, then each listed file | the `.pub` key | `signify -C -p key.pub -x SHA256.sig file` |
| `cosign verify-blob` | a Sigstore bundle | a key (`--key`) or a certificate identity plus OIDC issuer for keyless | `--bundle` is required; keyless needs `--certificate-identity` and `--certificate-oidc-issuer` |
| apt | the `Release` file, then a chain of hashes | the archive keyring, scoped with `Signed-By` in `sources.list(5)` | built in |

`gpgv` is the shell-friendly one, and the GnuPG manual is explicit about its trust model.
It says "`gpgv` assumes that all keys in the keyring are trustworthy", which "does also mean that it does not check for expired or revoked keys" (`gpgv.texi`).
So the keyring is the pin: give it a dedicated file holding exactly the keys you mean to trust, pass it with `--keyring`, and note that once any `--keyring` is given `gpgv` stops looking for its default `trustedkeys.kbx`.
When you use `gpg --verify` the manual warns that "signature verification requires exact knowledge of what has been signed and by whom it has been signed", so a script parses the status stream.
`DETAILS` defines the lines: "for each signature only one of the codes `GOODSIG`, `BADSIG`, `EXPSIG`, `EXPKEYSIG`, `REVKEYSIG` or `ERRSIG` will be emitted", `EXPKEYSIG` means "the signature is good, but the signature was made by an expired key", `REVKEYSIG` the same for a revoked key, and `VALIDSIG` carries the signing key's fingerprint and, as its last field, the primary key fingerprint "useful to get back to the primary key without running gpg again".
A script that wants "signed by this maintainer" matches the `VALIDSIG` fingerprint against a pinned fingerprint and rejects `EXPKEYSIG` and `REVKEYSIG` explicitly; `gpg` also has `--assert-signer FPR_OR_FILE`, which checks that "at least one valid signature on a file has been made with the specified key" and emits `ASSERT_SIGNER` (`gpg.texi`, `DETAILS`).

apt shows the whole pattern at distribution scale.
The maintainer's upload is signed, the archive computes "checksums of the package ... put in the Packages file", checksums of the `Packages` files go into the `Release` file, and "the `Release` file is then signed by the archive key", so one signature check authenticates every package hash below it (apt-secure(8), Debian bookworm).
The man page also states the limit of that design: it "does not defend against a compromise of the master server itself (which signs the packages) or against a compromise of the key used to sign the Release files", and "trusting an archive does not mean that you trust its packages not to contain malicious code, but means that you trust the archive maintainer".

A signature authenticates a signer, not an intention, and xz is the proof.
Andres Freund's disclosure says the first stage of the backdoor was "*solely in the distributed tarballs*", present in the 5.6.0 and 5.6.1 release tarballs but not in the git repository, because the malicious line in `m4/build-to-host.m4` "is *not* in the upstream source of build-to-host, nor is build-to-host used by xz in git" (oss-security, 2024-03-29), and NVD describes the build process extracting "a prebuilt object file from a disguised test file" (CVE-2024-3094).
A pin on a signed release tarball would have verified; a pin on a reviewed commit, with the tarball rebuilt from it, would not have included the extra line.
That story belongs to [[xz-Utils-Backdoor]]; the point here is that the thing you pin determines what a pin can catch.

### Strict comparison in shell

Most pinning bugs in shell are not cryptographic; they are string handling.
The lab's `pin.sh` is written to rule out each one, and `naive.sh` reproduces the versions that fail.

The pin file is one entry per line, `<64 hex digits>`, two spaces or a space and a star, then the name, which is the format `sha256sum` emits and `sha256sum -c` reads, so the file can also be produced with ordinary tools.
`pin.sh` does not use `-c`, because the `-c` modes of GNU, BusyBox, macOS, FreeBSD and uutils skip, tolerate, or misparse lines differently; [[Checksums-and-Integrity]] measures those differences and the lab there asserts that GNU `sha256sum -c` exits 0 while skipping lines it cannot parse unless `--strict` is given.
Instead it hashes the artifact on standard input, so the hash tool never parses a filename and never prints one, and takes only the first field.

```sh
# sha256_of FILE: print the lowercase hex SHA-256 of FILE. The file is read on stdin so its name
# is never parsed by the hash tool and never appears in the output.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    out=$(sha256sum <"$1") || return 1
  elif command -v shasum >/dev/null 2>&1; then
    out=$(shasum -a 256 <"$1") || return 1
  else
    return 1
  fi
  printf '%s\n' "${out%% *}"
}
```

The lookup is an `awk` program that must find exactly one entry whose name equals the requested name as a string.
It takes the name from the environment, because `awk -v name=...` processes backslash escape sequences in the value, and it treats any line that is not blank, not a comment, and not exactly `64 hex, space, space-or-star, name` as an error rather than skipping it.
A pin file that is an HTML 404 page, has CRLF line endings, or has one truncated digest therefore fails the run instead of silently shrinking to the entries that parsed.

```sh
# lookup_pin PINFILE NAME: print the pinned digest for NAME, lowercased.
# Status 0: exactly one entry. 1: no entry. 2: a duplicate entry or a malformed line.
# NAME travels in the environment because awk -v would interpret backslash escapes in it.
lookup_pin() {
  PIN_NAME=$2 awk '
    BEGIN { name = ENVIRON["PIN_NAME"] }
    /^[ \t]*(#|$)/ { next }
    {
      line = $0
      c65 = substr(line, 65, 1)
      c66 = substr(line, 66, 1)
      if (length(line) < 67 || c65 != " " || (c66 != " " && c66 != "*") ||
          substr(line, 1, 64) !~ /^[0-9a-fA-F]+$/ || line ~ /\r/) {
        printf "pin: %s:%d: malformed pin line\n", FILENAME, NR > "/dev/stderr"
        bad = 1
        next
      }
      if (substr(line, 67) == name) {
        n++
        digest = substr(line, 1, 64)
      }
    }
    END {
      if (bad) exit 2
      if (n > 1) {
        printf "pin: %d entries for %s\n", n, name > "/dev/stderr"
        exit 2
      }
      if (n == 0) exit 1
      print tolower(digest)
    }
  ' "$1"
}
```

The comparison is last, and it can only be reached with two values that are both exactly 64 lowercase hex digits, so the empty-equals-empty pass is unreachable:

```sh
# is_sha256 STRING: succeed only for exactly 64 lowercase hex digits (an empty string fails).
is_sha256() {
  case $1 in
    *[!0-9a-f]*) return 1 ;;
    *) ;;
  esac
  [ "${#1}" -eq 64 ]
}
```

```sh
# cmd_verify PINFILE NAME FILE
cmd_verify() {
  [ "$#" -eq 3 ] || die 2 'usage: pin.sh verify PINFILE NAME FILE'
  want=$(lookup_pin "$1" "$2")
  rc=$?
  case $rc in
    0) ;;
    1) die 2 "no pin for $2 in $1" ;;
    *) die 2 "unusable pin file $1" ;;
  esac
  got=$(sha256_of "$3") || die 2 "cannot hash $3"
  is_sha256 "$got" || die 2 "the hash tool returned a malformed digest for $3"
  if [ "$got" != "$want" ]; then
    die 1 "MISMATCH $2 want=$want got=$got"
  fi
  printf 'ok %s sha256:%s\n' "$2" "$got"
}
```

Four distinct exits matter to a caller: 0 match, 1 digest mismatch, 2 unusable input (no pin for the name, a duplicate, a malformed line, an unreadable file, a hash tool failure), and 3 the fetcher failed.
A mismatch is an attack or a stale pin and goes to a human; exit 2 is a configuration bug; exit 3 is the network.
Collapsing them to one non-zero status is acceptable for a one-line script, but a pipeline that retries on "failure" must never retry a mismatch, so keep them apart (see [[Exit-Code-Contracts]]).

### Fetching: status, protocol, and publication

The fetcher's exit status is part of the verification.
By default `curl` "does not consider HTTP response codes to indicate failure", so a 404 or 503 body is saved as if it were the artifact unless you pass `--fail`, which fails with exit 22 and "no response body output at all" for responses at 400 or above; the curl manual adds that this "is not fail-safe and there are occasions where non-successful response codes slip through, especially when authentication is involved (response codes 401 and 407)" (curl `fail.md`).
`--fail-with-body` (added in curl 7.76.0) returns the same exit 22 but still saves the error body, which helps a human debug and is the wrong choice for a verifier that writes straight to the artifact path, so use `--fail` there (curl `fail-with-body.md`, as of 2026-11).
Pin the transport as well as the content: `--proto '=https'` permits only HTTPS, `--proto-redir` "protocols denied by --proto are not overridden by this option", and without any restriction curl by default allows HTTP, HTTPS, FTP, and FTPS on redirects, so a bare `curl -L` will follow a redirect from HTTPS to plain HTTP (curl `proto.md`, `proto-redir.md`, as of 2026-11).
`--tlsv1.2` sets a floor of TLS 1.2 or later, not an exact version.
`--pinnedpubkey` pins the server's public key (a PEM or DER file, or `sha256//` followed by a base64 SHA-256 hash), and curl "aborts the connection before sending or receiving any data" on a mismatch; it is independent of `--insecure`, and not every TLS backend supports it (curl `pinnedpubkey.md`).
Key pinning protects the transport only, so it does not replace a digest: a compromised origin presents the right key and the wrong bytes.

Never feed the digest check from a pipe whose producer you cannot see failing.
POSIX says the exit status of a pipeline is that of the last command unless the `pipefail` option is on (POSIX.1-2024 XCU 2.9.2, Pipelines), and `pipefail` itself arrived through Austin Group Defect 789 (POSIX.1-2024 XCU 2.15, `set`, change history), so `curl ... | sha256sum` reports `sha256sum`'s success when `curl` died halfway.
Save to a file, test the fetcher's status, then hash the file; the lab's `fetch` subcommand does that and the shells' `pipefail` support is covered in [[pipefail-and-PIPESTATUS]].

`fetch` also decides where the bytes land.
It creates a scratch directory next to the destination, runs the fetcher with standard output going to a file inside it, verifies the file, and only then calls `mv` into place.
POSIX defines `mv` as "actions equivalent to the `rename()` function" and `rename()` as leaving "a directory entry named new" visible to other threads "throughout the renaming operation", referring "either to the file referred to by new or old before the operation began" (POSIX.1-2024 XCU `mv`, XSH `rename`), so a reader of the destination sees the old file or the verified new one, never a partial write.
That atomicity holds within one filesystem, which is why the scratch directory is a sibling of the destination and not under `/tmp` (see [[install-and-Atomic-Deployment]] and [[Atomic-Writes]]).

```sh
# cmd_fetch PINFILE NAME OUTFILE FETCHER [ARG...]
# The artifact lands in a scratch directory next to OUTFILE and is renamed into place only after
# the fetcher succeeded and the digest matched, so OUTFILE is either absent, old, or verified.
cmd_fetch() {
  [ "$#" -ge 4 ] || die 2 'usage: pin.sh fetch PINFILE NAME OUTFILE FETCHER [ARG...]'
  pins=$1
  name=$2
  out=$3
  shift 3
  outdir=$(dirname -- "$out")
  work=$(mktemp -d "$outdir/.pin.XXXXXX") || die 2 "cannot create a scratch directory in $outdir"
  if ! "$@" >"$work/artifact"; then
    die 3 "fetcher failed: $1"
  fi
  cmd_verify "$pins" "$name" "$work/artifact" >/dev/null
  mv -f "$work/artifact" "$out" || die 2 "cannot move the artifact to $out"
  printf 'ok %s fetched to %s\n' "$name" "$out"
}
```

### Using: the check-use race

Verifying a path and then executing the path is two operations on a name, and the name can be rebound between them.
The Linux `fexecve(3)` page states the problem in these terms: "Simply opening the file, checksumming the contents, and then doing an `execve(2)` would not suffice, since, between the two steps, the filename, or a directory prefix of the pathname, could have been exchanged (by, for example, modifying the target of a symbolic link)", and it adds that `fexecve()` "does not mitigate the problem that the contents of a file could be changed between the checksumming and the call to `fexecve()`; for that, the solution is to ensure that the permissions on the file prevent it from being modified by malicious users" (man7.org, as of 2026-11).
A shell has no `fexecve`, so the equivalent discipline is to copy the artifact into a directory only the current user can write (`mktemp -d` creates it with mode 0700; measured here as `drwx------` on Darwin 27.3.0), verify the copy, and run the copy.

```sh
# cmd_run PINFILE NAME FILE [ARG...]
# Copy first, verify the copy, run the copy: the bytes that were hashed are the bytes that run.
cmd_run() {
  [ "$#" -ge 3 ] || die 2 'usage: pin.sh run PINFILE NAME FILE [ARG...]'
  pins=$1
  name=$2
  src=$3
  shift 3
  work=$(mktemp -d "${TMPDIR:-/tmp}/pin.XXXXXX") || die 2 'cannot create a scratch directory'
  cp "$src" "$work/artifact" || die 2 "cannot copy $src"
  chmod 0500 "$work/artifact"
  cmd_verify "$pins" "$name" "$work/artifact" >/dev/null
  if [ -n "${PIN_TEST_BETWEEN-}" ]; then
    "$PIN_TEST_BETWEEN" "$src"
  fi
  sh "$work/artifact" ${1+"$@"}
  rc=$?
  rm -rf "$work"
  work=
  exit "$rc"
}
```

The copy is made first and hashed second, so the only race left is a writer who already has your uid, which no check in the same process can stop.
The lab's `PIN_TEST_BETWEEN` seam runs a program between verification and execution to stand for that attacker rewriting the original path: `naive.sh toctou` then executes the attacker's bytes and `pin.sh run` executes the verified ones.
That seam is an environment variable that runs a program, which is exactly the capability a production script must not expose; it exists only so the lab can show the window deterministically.

Streaming installers cannot do any of this.
`curl URL | sh` hands the interpreter bytes as they arrive, so there is no point at which a whole-file digest could have been checked; that case belongs to [[Piped-Installers]], and the fix is the same: download, verify, then run.

### Pin forms outside shell

Shell is rarely the right place for the pin itself, so it helps to know what the native mechanisms guarantee.

pip's hash-checking mode "uses local hashes, embedded in a requirements.txt file, to protect against remote tampering and network issues", and it "is an all-or-nothing proposition": a `--hash` on any requirement turns it on for all, every requirement and every dependency must be hashed and pinned with `==` or a URL, and md5, sha1, and sha224 are excluded "to avoid giving a false sense of security".
The hash PyPI puts in the download URL fragment does not count: "Since this hash originates remotely, it is not a useful guard against tampering and thus does not satisfy the `--require-hashes` demand".
The docs also warn that `python setup.py install` or `easy_install` "will happily go out and download, unchecked, anything you missed", so a verified top level plus an unverified build step is not a pin (pip `secure-installs`, as of 2026-11; `--no-require-hashes` is documented as new in pip 26.2).

Go authenticates modules by hashing each `.mod` and `.zip` and comparing with the main module's `go.sum`, whose lines are `module version h1:<base64 SHA-256>` and where SHA-256 is "the only supported hash algorithm".
When a hash is missing, the `go` command checks the checksum database at `sum.golang.org`, "a Transparent Log (or Merkle Tree) of go.sum line hashes", which "ensures that the bits associated with a specific version do not change from one day to the next, even if the module's author subsequently alters the tags in their repository".
The escape hatches are documented too: for modules matched by `GOPRIVATE` or `GONOSUMDB`, or with `GOSUMDB=off`, "the go command accepts the hash and adds the file to the module cache without verifying it" (Go modules reference, "Authenticating modules").

npm records an `integrity` field per package in the lockfile as "a `sha512` or `sha1` Standard Subresource Integrity string for the artifact that was unpacked in this location", and for git dependencies it is the `resolved` field that pins the source, holding "the full git url with commit sha" (npm `package-lock.json` docs, as of 2026-11).
Per-ecosystem lockfile mechanics and vendoring are the subject of [[Lockfiles-Vendoring-and-Offline-Mirrors]], and name-level attacks that a digest does not address (a different package with a similar name) belong to [[Dependency-Confusion-Typosquatting-and-Registry-Attacks]].

### Reproducibility and provenance: what the pin names

A digest says which bytes, not whether they correspond to the source you reviewed.
Reproducible Builds defines the property: "A build is reproducible if given the same source code, build environment and build instructions, any party can recreate bit-by-bit identical copies of all specified artifacts."
When a build is reproducible, a digest becomes checkable by anyone, so an independent rebuild turns the pin into a statement about source.
SLSA's build track states the levels in provenance terms: Build L1 requires "Provenance showing how the package was built", L2 "Signed provenance, generated by a hosted build platform" (focus: tampering after the build), and L3 a hardened build platform (focus: tampering during the build); version 1.0 removed the Source aspects "to focus on the Build track" (SLSA v1.0 levels).
`cosign verify-blob` is the consumer side for Sigstore: it needs a bundle, and for keyless signatures a certificate identity and OIDC issuer, and it offers `--insecure-ignore-tlog` and `--insecure-ignore-sct` flags whose names tell you what they switch off (cosign docs, as of 2026-11).

### Linting for unpinned references

Pins rot by omission: someone adds `uses: some/action@v2` or `FROM python:3.12` and nothing complains.
The lab's `lint-pins.sh` reads GitHub Actions workflow files and Dockerfiles and flags any `uses:` that does not end in a 40-digit lowercase SHA (or, for `docker://`, `@sha256:` plus 64 digits), skipping `./` local actions, and any `FROM` whose image lacks `@sha256:` plus 64 digits, skipping `scratch` and earlier stage names.
It prints `checked N, unpinned M` even when `M` is zero, so a run that read no references is distinguishable from a clean one, and exits 1 on any finding.
Its stated limitation is that a `uses:` line inside a `run: |` block scalar is read as a reference; a YAML parser is the right tool when that matters.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| SHA-256 digest as hex | 64 characters (32 bytes); a pin line is at least 67 characters (digest, space, space or star, name) | the lab's `lookup_pin` and `is_sha256` (lab-produced) |
| Git commit ID for an Actions pin | 40 hex digits, full length required, abbreviations rejected | GitHub docs `find-and-customize-actions` (as of 2026-11) |
| Container digest | `sha256:` plus 64 hex; a tag is at most 128 characters | OCI image-spec `descriptor.md`; distribution-spec (as of 2026-11) |
| `go.sum` hash | `h1:` plus base64 SHA-256, the only algorithm today | Go modules reference (as of 2026-11) |
| pip hash algorithms | sha256 recommended; md5, sha1, sha224 excluded; `--require-hashes` is all-or-nothing | pip `secure-installs` (as of 2026-11); hash-checking mode since pip 8.0 |
| `gpgv` exit status | 0 fine, 1 at least one bad signature, others fatal | `gpgv.texi` |
| curl `--fail` exit status | 22 for HTTP 400 or above, with 401 and 407 as known slips; `--fail-with-body` since 7.76.0 gives 22 and keeps the body | curl `fail.md`, `fail-with-body.md` |
| curl option floors | `--proto` and `--proto-redir` from 7.21.0, `--tlsv1.2` from 7.34.0, `--pinnedpubkey` from 7.39.0 (sha256 hashes from 7.44.0) | curl cmdline-opts docs (as of 2026-11) |
| curl default redirect protocols | HTTP, HTTPS, FTP, FTPS, since 7.65.2 | curl `proto-redir.md` |
| Codecov Bash Uploader exposure | 2021-01-31 to 2021-04-01, 108 windows; found by a customer's checksum comparison on 2021-04-01; notified 2021-04-15 | Codecov security update |
| tj-actions/changed-files | tags `v1` to `v45.0.7` re-pointed on 2025-03-14 and 2025-03-15; CVE published 2025-03-15; CVSS 3.1 base 8.6; CISA KEV 2025-03-18; fixed in v46 | NVD CVE-2025-30066 (as of 2026-11) |
| SLSA 1.0 build track | L0 none, L1 provenance exists, L2 signed provenance from a hosted platform, L3 hardened platform | SLSA v1.0 levels |
| Lab suite | 25 tests, all passed under bash 5.3.15 (the host `sh`), bash 3.2.57, zsh 5.9.2 (native and `--emulate sh`), dash 0.5.13.5, and ksh93u+ 2012 on Darwin 27.3.0, with awk 20200816 and gawk | the lab, one run per shell on 2026-11-21 |

## Portability

The lab's scripts use only POSIX constructs plus `awk`, `mktemp -d TEMPLATE`, `dirname`, `cp`, `mv`, `chmod`, and one hash tool.
They pass `"$@"` through `${1+"$@"}` where it may be empty, because posh aborts on an empty `"$@"` under `set -u` (measured in the shell matrix).
Native zsh makes `status` a read-only parameter, so the first draft of `die`, which assigned `status=`, failed there with `read-only variable: status`; the script now uses `code`, and any function that must run under zsh avoids `status`, `path`, `options`, and the other special parameter names.
The shell-matrix results below were measured on this macOS host on 2026-11-21 by running `pinning.bats` once per shell through `LAB_SHELL`; shells that are not installed here are marked, and the integrator's matrix is authoritative for them.

| Shell | Lab result here | `false \| cat` then `echo $?` | `set -o pipefail` then the same pipeline |
| --- | --- | --- | --- |
| POSIX sh | specification | last command's status (POSIX.1-2024 XCU 2.9.2) | required since POSIX.1-2024 (Austin Group Defect 789, XCU 2.15 `set`) |
| macOS bash 3.2.57 | 25 of 25 pass | 0 | 1 |
| bash 5.3.15 | 25 of 25 pass | 0 | 1 |
| zsh 5.9.2, native | 25 of 25 pass | 0 | 1 |
| zsh 5.9.2, `--emulate sh` | 25 of 25 pass | 0 | 1 |
| dash 0.5.13.5 (Homebrew) | 25 of 25 pass | 0 | 1; the lab accepts either 1 or unsupported, because a dash release without the option must still pass |
| ksh93u+ 2012-08-01 (`/bin/ksh`) | 25 of 25 pass | 0 | 1 |
| mksh, yash, posh, BusyBox ash | not installed here; matrix decides | the lab asserts 0 | the lab accepts either 1 or unsupported |

| Utility | GNU | macOS | BusyBox | uutils |
| --- | --- | --- | --- | --- |
| `sha256sum` present | yes (see [[Checksums-and-Integrity]]) | yes: Apple's `sha256sum` reports `sha256sum (Darwin) 1.0` and `shasum -a 256` also exists (measured here) | yes (see [[Checksums-and-Integrity]]) | yes, through `cksum` (see [[Checksums-and-Integrity]]) |
| Digest read on stdin prints `<digest>  -`, digest first | yes | yes (measured here) | see [[Checksums-and-Integrity]] | see [[Checksums-and-Integrity]] |
| `-c` is safe to rely on | not without `--strict` | no: exits 0 on a manifest with no valid lines (see [[Checksums-and-Integrity]]) | per that note | per that note |
| `awk` runs `lint-pins.sh` and `lookup_pin` with identical output | gawk: passes (lab) | awk 20200816: passes (lab) | not run here | not applicable |

`pin.sh` hashes on stdin, so none of the userland differences in `-c` parsing, escaping, or CRLF handling can reach it.

## Worked example

The [lab](../labs/17-supply-chain-pinning-and-verification/) has `pin.sh` (verify, fetch, run), `naive.sh` (the three broken checks), `lint-pins.sh`, and `pinning.bats` (25 tests).
Every excerpt above is the lab's own code, copied byte for byte.
The transcript below was captured from one run on Darwin 27.3.0 with `sh` being bash 5.3.15; the digests are the SHA-256 of the one-line scripts `echo GOOD` and `echo OLD`.

```
$ pin.sh verify pins app.sh app.sh
ok app.sh sha256:b713d515e67997fa457ffdbf9e5a87be86184effa2e09fc248a21ac1b856131b
status=0
$ pin.sh verify pins app.sh old.sh
pin: MISMATCH app.sh want=b713d515e67997fa457ffdbf9e5a87be86184effa2e09fc248a21ac1b856131b got=053131ee5a9955bda6f885f7a1939ab6413e5cd1640be406c06bd03e71680646
status=1
$ naive.sh any-line pins app.sh old.sh
OK
status=0
$ naive.sh empty-eq pins ghost missing
OK want=[] got=[]
status=0
$ pin.sh verify pins ghost missing
pin: no pin for ghost in pins
status=2
$ PIN_TEST_BETWEEN=./swap.sh naive.sh toctou pins app.sh app.sh
EVIL
status=0
$ PIN_TEST_BETWEEN=./swap.sh pin.sh run pins app.sh app.sh
GOOD
status=0
$ pin.sh fetch pins app.sh out/app.sh sh -c "printf echo GO"
pin: MISMATCH app.sh want=b713d515e67997fa457ffdbf9e5a87be86184effa2e09fc248a21ac1b856131b got=eca3f5011bc9b782c2cd64a392bbc67f4bf3c5fc83dc65384537a4c9251eef11
status=1
$ pin.sh fetch pins app.sh out/app.sh cat app.sh
ok app.sh fetched to out/app.sh
status=0
$ lint-pins.sh ci.yml
ci.yml:1: unpinned: actions/checkout@v4
checked 2, unpinned 1
status=1
```

Read the transcript as three pairs.
The first pair shows `old.sh` (a real, once-published, older script whose digest is also in the manifest) accepted by a check that asks only "is this digest anywhere in the file" and rejected by one that binds the digest to the name `app.sh`.
The second pair shows a lookup for a name that is not pinned and a file that does not exist: both sides of the naive comparison are empty strings, so it prints `OK`, while `pin.sh` stops with exit 2 before comparing anything.
The third pair is the race: the hook rewrites `app.sh` after verification, `naive.sh` runs the rewritten file and prints `EVIL`, and `pin.sh run` prints `GOOD` because it executes its private copy, after which `cat app.sh` shows the original path does hold the attacker's bytes.
The `fetch` lines show a truncated download that exited 0 being rejected by the digest, and the verified bytes being published, with `ls -A out` listing only the artifact and no scratch directory.

## Pitfalls

> [!warning] The digest comes from the same place as the artifact
> **Trigger**: a script downloads `tool.tar.gz` and `tool.tar.gz.sha256` from the same host, or the same release page, and compares them.
> **Symptom**: the check passes while the host is compromised, because whoever replaced the artifact replaced the digest.
> **Fix**: take the pin from a second channel the attacker does not control (a reviewed commit in your repository, a detached signature checked against a pinned key, a transparency log).
> Codecov's 2021 compromise ran for two months and was found by a customer comparing the downloaded script's `shasum` against the one published on GitHub (Codecov security update).

> [!warning] A mutable tag is not a pin
> **Trigger**: `uses: tj-actions/changed-files@v45`, `FROM node:20`, `go install tool@latest`, `curl .../releases/latest/download/...`.
> **Symptom**: the next run silently executes whatever the name points at; in March 2025 the `tj-actions/changed-files` tags `v1` through `v45.0.7` were moved to a malicious commit and workflows leaked secrets into their logs (CVE-2025-30066).
> **Fix**: pin the full commit SHA or `@sha256:` digest, keep the human-readable version in a trailing comment, run `lint-pins.sh` in CI, and accept that you now own the update (GitHub docs note that Dependabot alerts only cover semantic-versioned actions).

> [!warning] Empty equals empty
> **Trigger**: `want=$(grep "$name" pins | cut -d' ' -f1)` and `got=$(sha256sum < "$file" | cut -d' ' -f1)` followed by `[ "$got" = "$want" ]`, with a name missing from the pin file and a file that cannot be read, or a hash tool that is not installed.
> **Symptom**: both substitutions produce the empty string and the test passes; `naive.sh empty-eq` prints `OK want=[] got=[]`.
> **Fix**: validate both values as exactly 64 hex digits before comparing, treat "no entry" and "not exactly one entry" as errors, and keep the compare unreachable otherwise (`pin.sh` `is_sha256`).

> [!warning] A digest matched anywhere, or a name matched loosely
> **Trigger**: `grep -q "$got" SHA256SUMS`, or `grep "$name" SHA256SUMS` with `name=app.sh`.
> **Symptom**: an old, once-valid release whose digest is in the manifest passes as the current one (a rollback), the unreadable-file case makes `grep -q ""` match every line, and `app.sh` also finds `app.sh.sig`, while a regex dot in `a.sh` matches `aXsh`.
> **Fix**: bind digest to name, compare the name as a string field (`awk` with the name in `ENVIRON`), and require exactly one entry (`pin.sh lookup_pin`).

> [!warning] Verify the path, then run the path
> **Trigger**: `sha256sum -c` or a compare on `/tmp/installer.sh`, then `sh /tmp/installer.sh`, in a directory another user or process can write.
> **Symptom**: the bytes that run differ from the bytes that were checked, because the name was rebound in between; `naive.sh toctou` prints `EVIL`.
> **Fix**: copy into a 0700 directory you created, verify the copy, execute the copy (`pin.sh run`); the `fexecve(3)` page makes the same argument and says permissions are the remaining defense.
> Related: [[Temporary-File-Attacks]], [[PATH-Hijacking]] (call the hash tool by a path an attacker cannot shadow).

> [!warning] A pipeline hides the fetcher
> **Trigger**: `curl -sSL "$url" | tee file | sha256sum`, or `curl -o file` without `--fail`.
> **Symptom**: with the default pipeline status the failure of `curl` is invisible (`false | cat` reports 0, asserted by the lab); without `--fail` the saved file is an HTTP error page, which is then hashed, compared, and possibly installed.
> **Fix**: `curl --fail --proto '=https' --tlsv1.2 -o file URL`, check its status, then hash the file; or enable `pipefail` where it exists and still verify (see [[pipefail-and-PIPESTATUS]]).

> [!warning] A `gpg` exit status is not a verdict
> **Trigger**: `gpg --verify file.sig file && install file`.
> **Symptom**: the manual says "using only the return code is thus not an appropriate way to verify a signature by a script"; any key in your keyring, including an expired key (`EXPKEYSIG`) or a revoked key (`REVKEYSIG`), is a good signature in the sense of a zero status.
> **Fix**: use `gpgv --keyring ./pinned.kbx` with a keyring that holds only the keys you trust, or parse `--status-fd` and require a `VALIDSIG` whose fingerprint equals your pinned one, rejecting `EXPKEYSIG` and `REVKEYSIG`; remember that `gpgv` does not check expiry or revocation at all.

> [!warning] A valid signature on a malicious release
> **Trigger**: "we verify the maintainer's signature, so we are safe".
> **Symptom**: the xz 5.6.0 and 5.6.1 release tarballs carried part of the backdoor that was "solely in the distributed tarballs" and not in git (oss-security, 2024-03-29, CVE-2024-3094); a signature checks who published, not what is inside.
> **Fix**: pin what you can review (a commit, a source tree you rebuild), diff the release artifact against the source it claims to come from, and prefer reproducible builds with independent rebuilders; see [[xz-Utils-Backdoor]].

> [!warning] Partial coverage
> **Trigger**: a hashed top-level requirement whose build step or transitive dependency is fetched unchecked; `GOFLAGS=-mod=mod` or `GONOSUMDB`, `GOSUMDB=off` set globally; a composite action pinned by SHA that itself uses tags.
> **Symptom**: the pin is real for the part you hash and absent for the part that runs; pip says a partially hashed file "is of little use", Go "accepts the hash ... without verifying it" for private or unchecked modules, and GitHub notes that SHA pinning does not cover transitive dependencies (a workflow dependency lockfile does).
> **Fix**: enforce the all-or-nothing modes (`--require-hashes`, `-mod=readonly`, the checksum database), lint for gaps, and install your own project with `pip install --no-deps .`.

> [!warning] A lenient pin file
> **Trigger**: the pin file is itself downloaded (an HTML error page), has CRLF endings, or one digest is truncated, and the reader skips lines it cannot parse.
> **Symptom**: the file shrinks to the entries that parsed, or to nothing, and an absent entry is treated as "nothing to check" (the Checksums note records that macOS `sha256sum -c` exits 0 on a manifest with no valid lines at all).
> **Fix**: a malformed line anywhere makes the whole file unusable (`pin.sh` exits 2), and zero checked files is a failure, never a success.

> [!warning] First use is trust on first use
> **Trigger**: `sha256sum downloaded-file >> pins` as the way the pin is created or refreshed.
> **Symptom**: the pin records whatever the network served that day, including a compromised artifact, and a bot that auto-merges the new digest turns review into a rubber stamp.
> **Fix**: derive each pin from a signature check, a second fetch from an independent vantage point, or a reproducible rebuild, and make the bump a reviewed diff that shows the old and new digest (this is design guidance, not something the lab proves).

## Security and robustness

- **Fail closed, distinctly**: success requires a positive match of two validated digests, every other path exits non-zero, and the four statuses (0, 1, 2, 3) say whether to alert a human, fix configuration, or retry the network.
- **Verify the thing you use**: run the verified private copy, rename into place atomically, never re-open by name, and treat a same-uid attacker as outside what any in-process check can stop.
- **Scratch space is private**: `mktemp -d` creates a mode 0700 directory (measured here); in `fetch` it is a sibling of the destination so `rename` stays atomic, and the cleanup `trap` removes it on exit, with `HUP`, `INT` and `TERM` mapped to `exit 1` so the `EXIT` trap fires.
- **Data stays data**: the name goes to `awk` through `ENVIRON` (`-v` interprets backslash escapes), the artifact goes to the hash tool on standard input, and an unknown subcommand is an error, never an `eval`; see [[Command-Injection]] and [[Hostile-Filenames]].
- **No test seams in production**: `PIN_TEST_BETWEEN` runs an arbitrary program and exists for the lab only; an environment variable that runs code is a backdoor in a real tool (see [[Shell-Threat-Model]]).
- **Trust roots are explicit**: a pinned key or keyring, a pinned fingerprint, a pinned TLS public key (`--pinnedpubkey`), and the HTTPS-only protocol list are all configuration under review, not defaults inherited from the host; keep secrets out of fetch URLs and argv (see [[Secrets-in-argv-env-and-History]]).
- **Pins expire**: keys rotate and get revoked, so a verifier that accepts only one fingerprint needs a documented rotation path; a signature timestamp (`VALIDSIG` carries the creation time) lets you reject a replay of an old signed manifest that points at a vulnerable release, which a plain signature check does not.
- **Contain what you run**: verification says the bytes are the expected ones, not that they are safe; run unreviewed tools with the least privilege and the least network (see [[Sandboxing-Scripts]]), and in CI keep untrusted input out of the verifier (see [[Untrusted-Input-in-CI]], [[GitHub-Actions-Shells-and-Flags]]).
- **Prove the negative**: keep a test that feeds each failure (wrong bytes, no entry, duplicate entry, truncated pin line, fetcher exit nonzero) and asserts a non-zero status, because the usual regression is a refactor that makes a failure path return 0.

## The principal's view

The decision is where the trust boundary sits and who pays to move it.
Pin at the points where you cannot review what arrives: third-party CI actions, base images, bootstrap binaries, installer scripts, and anything fetched at build time.
Inside a package ecosystem use its own mechanism, because it also verifies transitive dependencies and updates cleanly: `pip --require-hashes`, `go.sum` with the checksum database left on, lockfile `integrity` for npm, a fixed-output hash in Nix, digest references in Kubernetes manifests and Dockerfiles.
Reach for shell only for the gaps between them, and when you do, keep it a small, tested verifier like `pin.sh` instead of per-repository one-liners, because the failures above come from re-deriving the check each time.

The trade-off is maintenance for immutability.
A pinned graph does not receive security fixes by itself, so pinning without an update path is a slow-motion vulnerability; the working model is automated proposals of new pins as reviewed diffs, a policy that a pin changes only with a visible old and new value, and a lint that fails CI on unpinned references.
Signatures add publisher authentication and cost key management; use them when the producer is outside your organization and you can pin a key or an identity, and treat transparency logs and reproducible builds as the answer to "who vouched for the first digest".
Vendoring or an internal mirror (see [[Lockfiles-Vendoring-and-Offline-Mirrors]]) removes the network from the trust path altogether and is the right call for regulated or air-gapped builds; the price is that you now patch the vendored copy.

Switch tools when the pin must outlive a shell script's strengths: use a package manager when there is one, a real language when you need to parse signatures or X.509, SLSA provenance and `cosign` when you need to prove how an artifact was built, and a hermetic builder (Nix, Bazel) when the goal is that nothing unpinned can be fetched at all.
Do not pin what you will not maintain: a pin nobody updates trades a supply-chain risk for a known-vulnerable one, and the honest position is to decide per dependency which risk you hold.

## Interview questions

> [!question] L5: Why is `uses: actions/checkout@v4` weaker than `uses: actions/checkout@<40-hex SHA>`, and what does the SHA cost?
>
> > [!success]- Answer
> > A tag is a mutable ref that whoever controls the repository can re-point, and a full commit SHA names one Git object.
> > GitHub's guidance says an attacker would need a SHA-1 collision to substitute content for a pinned SHA, while a tag "can be moved or deleted".
> > CVE-2025-30066 is the case: the `tj-actions/changed-files` tags `v1` to `v45.0.7` were moved to a malicious commit on 2025-03-14 and 2025-03-15.
> > The cost is that you stop receiving updates automatically, and Dependabot alerts only cover semantic-versioned actions, so you need your own bump process.
> >
> > Follow-up: Why must the SHA be the full 40 digits, and what does a lint have to check?

> [!question] L5: What is wrong with `curl -sSL "$url" | sha256sum` before you even look at the comparison?
>
> > [!success]- Answer
> > The pipeline's exit status is the last command's unless `pipefail` is on (POSIX.1-2024 XCU 2.9.2), so a `curl` that failed or was cut off is invisible.
> > Without `--fail`, curl saves an HTTP error body as if it were the artifact, because it does not treat HTTP error codes as failures by default.
> > Save to a file with `curl --fail --proto '=https'`, test the status, then hash the file.
> > The lab asserts `false | cat` reports 0 in every shell and 1 under `pipefail` where the option exists.
> >
> > Follow-up: Which shells in your fleet lack `pipefail`, and how would the script behave there?

> [!question] L5: Predict the output when `pins` has no line for `ghost` and no file named `missing` exists.
>
> ```sh
> want=$(grep ghost pins | cut -d' ' -f1)
> got=$(sha256sum 2>/dev/null < missing | cut -d' ' -f1)
> if [ "$got" = "$want" ]; then echo OK; else echo MISMATCH; fi
> ```
>
> > [!success]- Answer
> > It prints `OK`.
> > `grep` finds nothing so `want` is empty, the redirection fails so `sha256sum` never runs and `got` is empty, and `[ "" = "" ]` is true.
> > The fix is to require both values to be 64 lowercase hex digits and to treat a missing pin as exit 2 before any comparison.
> >
> > Follow-up: What changes if `missing` exists but `ghost` is still not pinned?

> [!question] L6: What is wrong with this installer, and how would you fix it?
>
> ```sh
> curl -fsSL "$URL/tool.tar.gz" -o tool.tar.gz
> curl -fsSL "$URL/SHA256SUMS" | grep tool.tar.gz | sha256sum -c
> tar -xzf tool.tar.gz
> ```
>
> > [!success]- Answer
> > First, the digest list comes from the same origin as the artifact, so one compromise changes both; pin the digest in your repository or verify a signature against a pinned key.
> > Second, `grep tool.tar.gz` also matches `tool.tar.gz.sig` and any longer name, and the pipeline's status is `sha256sum`'s, so a failed `curl` of `SHA256SUMS` leaves `sha256sum -c` reading nothing, which some userlands accept (see Checksums and Integrity).
> > Third, the script does not stop when verification fails unless `set -e` and `pipefail` are in effect.
> > Fourth, the artifact sits in a working directory that may be writable by others; verify and extract from a private directory.
> >
> > Follow-up: Rewrite it with `pin.sh fetch` and say what each exit status means.

> [!question] L6: Why is `gpg --verify f.sig f && install f` unsafe, and what is the minimal safer form?
>
> > [!success]- Answer
> > The GnuPG manual says the exit status alone is not an appropriate way to verify a signature in a script, because it does not say who signed or whether the key is expired or revoked.
> > Use `gpgv --keyring ./pinned.kbx f.sig f`, where the keyring holds only keys you pin, knowing `gpgv` trusts every key in it and does not check expiry or revocation.
> > Or run `gpg --status-fd` and require a `VALIDSIG` line whose fingerprint (or primary-key fingerprint) equals your pinned value, rejecting `EXPKEYSIG` and `REVKEYSIG`.
> > `gpg --assert-signer FPR` also checks a valid signature by a specific key.
> >
> > Follow-up: How does a signature timestamp help against a replayed old manifest?

> [!question] L6: Design the verification for a release binary your CI downloads on every run.
>
> > [!success]- Answer
> > Keep a pin file in the repository with one digest per name and version, changed only by reviewed diffs.
> > Fetch with `curl --fail --proto '=https' --tlsv1.2` into a scratch directory beside the destination, check the status, verify against the pin with a strict lookup, and `mv` into place.
> > Where the upstream signs releases, also verify a signature with a pinned key when you update the pin, so the pin has a stated source.
> > Fail closed with distinct statuses, lint the repository for unpinned references, and refresh pins through an automated pull request that shows old and new values.
> >
> > Follow-up: What would you change if the binary were fetched inside a container build instead?

> [!question] L6: Why is `grep -q "$digest" SHA256SUMS` an unsafe "is it pinned" test?
>
> > [!success]- Answer
> > It asks whether the digest appears anywhere in the file, not whether it belongs to the requested name, so an old release whose digest is in the manifest passes as the current one (a rollback).
> > An empty digest makes `grep -q ""` match every line, so an unreadable file also passes.
> > Bind the digest to the exact name with a field comparison, require exactly one entry, and validate the digest shape first.
> > The lab's `naive.sh any-line` accepts `old.sh` for `app.sh`, and `pin.sh verify` exits 1.
> >
> > Follow-up: How do you also stop a rollback when both versions are legitimately in the manifest?

> [!question] L7: What would pinning have caught in the xz 5.6.0 release, which carried a valid maintainer signature?
>
> > [!success]- Answer
> > A digest pin on the signed tarball would have verified, because the malicious tarball was the published one, so pinning the release artifact alone does not detect a malicious maintainer.
> > Part of the backdoor existed only in the distributed tarballs, in a modified `m4/build-to-host.m4` that the git tree lacked, so building from a reviewed commit, or diffing the tarball against the tree it claims to come from, removes that stage.
> > Reproducible builds with independent rebuilders and a build provenance statement (SLSA L2 or above) make such a difference detectable by others.
> > The principle is that you can pin only what you can review, and a signature tells you who, not whether it is benign.
> >
> > Follow-up: What review burden does "pin the commit and build from source" move onto you?

> [!question] L7: How would you roll out pinning across 400 repositories that use unpinned actions and base images?
>
> > [!success]- Answer
> > Start by measuring with a lint like `lint-pins.sh` run across all repositories, so the number of unpinned references and which are highest risk (secrets-bearing workflows, publishing jobs, base images of production services) is known.
> > Require full-SHA or digest pins for new references immediately, and backfill the high-risk set first, keeping the readable version in a comment.
> > Automate update proposals as reviewed pull requests, give one team ownership of the allowlist of third-party actions, and mirror critical actions and images internally so the pin names something you control.
> > Accept the cost explicitly: lost auto-updates and alert coverage, mitigated by scheduled bumps and a documented emergency override.
> > Track time-to-update for a published CVE as the metric that tells you whether pinning has become a liability.
> >
> > Follow-up: How do you stop pin bumps from becoming rubber-stamped merges?

> [!question] L7: How do you bootstrap trust for the first pin without trusting the first download?
>
> > [!success]- Answer
> > You cannot with a digest alone; you need an independent root.
> > Options are a signature checked against a key you obtained out of band, a signed manifest verified by `gpgv` or `signify -C`, a transparency log as Go's checksum database provides ("the bits ... do not change from one day to the next"), and a reproducible build that several parties rebuild and compare.
> > Fetching from two independent vantage points and comparing raises the cost of an attack but is weaker than a signature or a reproducible rebuild.
> > Whatever the root, record where each pin came from in the commit that introduced it, so a reviewer can re-derive it.
> >
> > Follow-up: What does the Codecov customer's `shasum` comparison tell you about the value of a second channel?

## Related

Prerequisites: [[Piped-Installers]]

Next: [[xz-Utils-Backdoor]]

See also: [[Lockfiles-Vendoring-and-Offline-Mirrors]], [[Dependency-Confusion-Typosquatting-and-Registry-Attacks]]

Across the vault: [[Sigstore-Keyless-Signing-Cosign-Fulcio-and-Rekor]], [[Chapter_05_Software_Supply_Chain_Security_SLSA_and_Sigstore]].

## Further reading

- POSIX.1-2024 XCU 2.9.2 Pipelines and 2.15 `set` (`-o pipefail`, Austin Group Defect 789): the status rule that makes `fetch | hash` unreliable.
- POSIX.1-2024 `mv` and `rename`: why rename-into-place is atomic within one filesystem.
- curl `--proto`, `--proto-redir`, `--fail`, `--tlsv1.2`, `--pinnedpubkey` (curl `docs/cmdline-opts`): the transport half of a verified fetch, including the documented limits of `--fail`.
- GnuPG `gpgv.texi`, `gpg.texi`, and `doc/DETAILS`: keyring trust, the "return code is not a verdict" warning, and the `VALIDSIG` and `EXPKEYSIG` status lines.
- minisign (jedisct1.github.io/minisign) and OpenBSD `signify(1)`: small Ed25519 signers and the signed-checksum-list model (`signify -C`).
- `cosign verify-blob` and SLSA v1.0 levels: keyless identity verification and provenance as the consumer-side checks.
- apt-secure(8): the `Release` to `Packages` to package hash chain and its stated limits.
- pip `secure-installs`, the Go modules reference "Authenticating modules", and npm `package-lock.json`: native hash pinning and where each documents its escape hatches.
- OCI image-spec `descriptor.md` and distribution-spec: the digest grammar and the client duty to verify.
- GitHub Actions `secure-use` and `find-and-customize-actions`: full-length SHA pinning, tag risk, and the Dependabot trade-off.
- NVD CVE-2025-30066 and CVE-2024-3094; Codecov "Bash Uploader Security Update"; Andres Freund's oss-security post of 2024-03-29: the primary records for the three incidents used here.
- `fexecve(3)` on man7.org: why checksum-then-execute by name is a race, in the kernel interface's own words.
- Reproducible Builds "Definitions": the property that lets anyone check what a digest names.
